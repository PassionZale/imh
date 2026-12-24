import 'dart:async';
import 'dart:io';

import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/database/models/sleep_segment.dart';
import 'package:imh/repositories/sleep_record_repository.dart';
import 'package:imh/services/sleep_audio/sleep_audio_paths.dart';
import 'package:imh/services/sleep_audio/sleep_audio_storage.dart';
import 'package:imh/services/sleep_audio/sleep_recorder_gateway.dart';

/// 会话管理器使用的时钟：返回当前时间。
/// 生产环境默认系统时钟，测试注入可控时钟。
typedef SleepRecordingClock = DateTime Function();

/// 定时器工厂：会话管理器经此调度分段轮转。
/// 生产环境默认 dart:async [Timer]，测试注入可手动触发的定时器。
typedef SleepRecordingTimerFactory =
    Timer Function(Duration duration, Future<void> Function() onTick);

/// 录音异常收尾结果：分段轮转或停止过程中写文件失败（磁盘写满等）导致录音
/// 被强制终止时，按「已成功段全部保留、整夜聚合成完整记录」收尾后上报。
/// [record] 为收尾完成的夜间记录；收尾落库也失败时为 null
/// （残留的 ended_at 为 null 行由下次启动的恢复收尾兜底）。
class SleepRecordingFailure {
  const SleepRecordingFailure({required this.cause, this.record});

  /// 触发异常收尾的原始错误
  final Object cause;

  /// 收尾完成的夜间记录（收尾落库失败时为 null）
  final SleepRecord? record;
}

/// 睡眠录音会话管理器。
///
/// 持有「开始 → 15 分钟分段轮转 → 停止收尾」的会话状态机：
/// 开始时创建 ended_at 为 null 的夜间记录并启动首段录音，每到分段时长结束当前
/// 文件、补分段行并开新文件；停止时收尾最后一段并聚合整夜记录。
/// 录音能力（gateway）、根目录解析、时间与定时调度全部注入，保证可单测。
class SleepRecordingSessionManager {
  SleepRecordingSessionManager({
    required SleepAudioRecorderGateway gateway,
    required Future<String> Function() resolveRoot,
    SleepRecordRepository? repository,
    SleepRecordingClock? clock,
    SleepRecordingTimerFactory? scheduleTimer,
  }) : _gateway = gateway,
       _resolveRoot = resolveRoot,
       _repository = repository ?? SleepRecordRepository(),
       _clock = clock ?? DateTime.now,
       _scheduleTimer = scheduleTimer ?? _defaultScheduleTimer;

  /// 生产默认调度：dart:async 一次性定时器，到点触发分段轮转
  static Timer _defaultScheduleTimer(
    Duration duration,
    Future<void> Function() onTick,
  ) {
    return Timer(duration, () {
      unawaited(onTick());
    });
  }

  /// 单段录音固定时长（spec：15 分钟固定轮转）
  static const Duration _segmentDuration = Duration(minutes: 15);

  /// AAC 32 kbps 单声道下的字节速率估算（32000 bit/s ÷ 8），
  /// 仅用于恢复残留会话时按实际文件大小推算分段时长。
  static const int _estimatedBytesPerSecond = 4000;

  final SleepAudioRecorderGateway _gateway;
  final Future<String> Function() _resolveRoot;
  final SleepRecordRepository _repository;
  final SleepRecordingClock _clock;
  final SleepRecordingTimerFactory _scheduleTimer;

  /// 录音异常收尾回调：轮转/停止失败被优雅收尾时触发（供上层暴露错误状态）。
  /// 构造后可随时设置，便于注入的 manager 与上层服务接线。
  void Function(SleepRecordingFailure failure)? onAbnormalFinish;

  bool _recording = false;
  Timer? _rotationTimer;
  int? _recordId;
  int _segmentSeq = 0;
  DateTime _segmentStartedAt = DateTime.fromMillisecondsSinceEpoch(0);
  String _rootPath = '';
  String _relativeDir = '';
  String _currentRelativePath = '';

  /// 当前是否正在录音
  bool get isRecording => _recording;

  /// 开始一次睡眠录音：启动首段录音并创建 ended_at 为 null 的夜间记录。
  /// 录音进行中再次调用会抛出 [StateError]。
  Future<SleepRecord> start() async {
    if (_recording) {
      throw StateError('睡眠录音已在进行中，不能重复开始');
    }

    final startedAt = _clock();
    final root = await _resolveRoot();
    final relativeDir = '$sleepAudioRootDirName/${_dirStamp(startedAt)}';
    Directory(
      joinSleepAudioPath(root, relativeDir),
    ).createSync(recursive: true);

    const firstSeq = 0;
    final relativePath = '$relativeDir/seg_${_seqName(firstSeq)}.m4a';
    await _gateway.start(joinSleepAudioPath(root, relativePath));

    final record = await _repository.create(
      SleepRecord(
        date: _sleepDate(startedAt),
        startedAt: startedAt.millisecondsSinceEpoch,
        audioDir: relativeDir,
        createdAt: startedAt.millisecondsSinceEpoch,
        updatedAt: startedAt.millisecondsSinceEpoch,
      ),
    );

    _recording = true;
    _recordId = record.id;
    _segmentSeq = firstSeq;
    _segmentStartedAt = startedAt;
    _rootPath = root;
    _relativeDir = relativeDir;
    _currentRelativePath = relativePath;
    _rotationTimer = _scheduleTimer(_segmentDuration, _rotate);

    return record;
  }

  /// 停止当前睡眠录音：收尾最后一段并按分段聚合完成整夜记录。
  /// 未在录音时调用会抛出 [StateError]。
  /// 收尾最后一段失败（磁盘写满等写失败）时按异常收尾处理：
  /// 返回已完成的记录（经 [onAbnormalFinish] 上报）；收尾落库也失败时
  /// 原样抛出原始错误，残留行由下次启动的恢复收尾兜底。
  Future<SleepRecord> stop() async {
    if (!_recording) {
      throw StateError('当前没有正在进行的睡眠录音');
    }

    _rotationTimer?.cancel();
    _rotationTimer = null;
    try {
      await _closeCurrentSegment();
    } catch (error) {
      final failure = await _abandonAndFinish(error);
      if (failure.record == null) rethrow;
      return failure.record!;
    }

    final endedAt = _clock();
    final recordId = _recordId!;
    _resetSessionState();
    final finished = await _repository.finishSession(
      recordId,
      endedAt: endedAt.millisecondsSinceEpoch,
    );
    if (finished == null) {
      throw StateError('录音记录不存在，无法完成会话');
    }
    return finished;
  }

  /// 收尾 App 异常退出残留的会话：所有 ended_at 为 null 的夜间记录
  /// 按最后一段的实际文件状态补行（文件存在且非空则补出该段，时长按实际
  /// 文件大小推算）后聚合完成。返回收尾的会话数。
  /// 供 App 启动时调用；与录音状态互不影响。
  Future<int> recoverInterruptedSessions() async {
    final root = await _resolveRoot();
    final recoveredAt = _clock();

    final records = await _repository.getAll();
    var recovered = 0;
    for (final record in records) {
      if (record.endedAt != null) continue;

      final segments = await _repository.getSegments(record.id!);
      final nextSeq = segments.length;
      final relativePath = '${record.audioDir}/seg_${_seqName(nextSeq)}.m4a';
      final fileSizeBytes = _fileSizeOrNull(
        joinSleepAudioPath(root, relativePath),
      );

      // 段起始时间按既有分段时长累加推算（正常录音时各段首尾相接）
      final priorDurationSeconds = segments.fold<int>(
        0,
        (total, segment) => total + (segment.durationSeconds ?? 0),
      );

      if (fileSizeBytes != null && fileSizeBytes > 0) {
        await _repository.addSegment(
          SleepSegment(
            sleepRecordId: record.id!,
            seq: nextSeq,
            filePath: relativePath,
            fileSizeBytes: fileSizeBytes,
            durationSeconds: fileSizeBytes ~/ _estimatedBytesPerSecond,
            startedAt: record.startedAt + priorDurationSeconds * 1000,
            createdAt: recoveredAt.millisecondsSinceEpoch,
          ),
        );
      }

      await _repository.finishSession(
        record.id!,
        endedAt: recoveredAt.millisecondsSinceEpoch,
      );
      recovered++;
    }
    return recovered;
  }

  /// 分段轮转定时回调：结束当前段（补分段行）并开启下一段。
  /// 轮转过程失败（磁盘写满等写失败）时按异常收尾处理，
  /// 不作为未处理异步错误抛出。
  Future<void> _rotate() async {
    if (!_recording) return;

    try {
      await _closeCurrentSegment();

      _segmentSeq += 1;
      _segmentStartedAt = _clock();
      _currentRelativePath = '$_relativeDir/seg_${_seqName(_segmentSeq)}.m4a';
      await _gateway.start(joinSleepAudioPath(_rootPath, _currentRelativePath));
      _rotationTimer = _scheduleTimer(_segmentDuration, _rotate);
    } catch (error) {
      await _abandonAndFinish(error);
    }
  }

  /// 异常收尾：录音写入失败时保留已成功的段并尽力聚合成完整记录，
  /// 状态归位后经 [onAbnormalFinish] 上报。各步尽力而为：
  /// 单步失败不影响后续步骤，也不产生未处理异步错误。
  Future<SleepRecordingFailure> _abandonAndFinish(Object cause) async {
    _rotationTimer?.cancel();
    _rotationTimer = null;

    // gateway 尽力收尾：当前段可能仍在录制；再次失败（如磁盘写满导致
    // stop 重复失败）不影响后续收尾步骤
    try {
      await _gateway.stop();
    } catch (_) {}

    final recordId = _recordId;
    SleepRecord? finished;
    if (recordId != null) {
      try {
        await _salvageOpenSegment(recordId);
      } catch (_) {}

      try {
        finished = await _repository.finishSession(
          recordId,
          endedAt: _clock().millisecondsSinceEpoch,
        );
      } catch (_) {}
    }

    _resetSessionState();

    final failure = SleepRecordingFailure(cause: cause, record: finished);
    onAbnormalFinish?.call(failure);
    return failure;
  }

  /// 尽力收编当前打开的段：磁盘上有非空文件且尚无对应分段行时，
  /// 按实际文件大小与时钟差补行（与残留会话恢复的收编规则保持一致）
  Future<void> _salvageOpenSegment(int recordId) async {
    if (_currentRelativePath.isEmpty) return;

    final segments = await _repository.getSegments(recordId);
    final alreadySaved = segments.any((segment) => segment.seq == _segmentSeq);
    if (alreadySaved) return;

    final fileSizeBytes = _fileSizeOrNull(
      joinSleepAudioPath(_rootPath, _currentRelativePath),
    );
    if (fileSizeBytes == null || fileSizeBytes <= 0) return;

    final closedAt = _clock();
    await _repository.addSegment(
      SleepSegment(
        sleepRecordId: recordId,
        seq: _segmentSeq,
        filePath: _currentRelativePath,
        fileSizeBytes: fileSizeBytes,
        durationSeconds: closedAt.difference(_segmentStartedAt).inSeconds,
        startedAt: _segmentStartedAt.millisecondsSinceEpoch,
        createdAt: closedAt.millisecondsSinceEpoch,
      ),
    );
  }

  /// 清空会话状态，回到空闲
  void _resetSessionState() {
    _recording = false;
    _recordId = null;
    _segmentSeq = 0;
    _segmentStartedAt = DateTime.fromMillisecondsSinceEpoch(0);
    _rootPath = '';
    _relativeDir = '';
    _currentRelativePath = '';
  }

  /// 结束当前段：停止录音，按实际文件大小与时钟差补分段行
  Future<void> _closeCurrentSegment() async {
    await _gateway.stop();

    final closedAt = _clock();
    await _repository.addSegment(
      SleepSegment(
        sleepRecordId: _recordId!,
        seq: _segmentSeq,
        filePath: _currentRelativePath,
        fileSizeBytes: _fileSizeOrNull(
          joinSleepAudioPath(_rootPath, _currentRelativePath),
        ),
        durationSeconds: closedAt.difference(_segmentStartedAt).inSeconds,
        startedAt: _segmentStartedAt.millisecondsSinceEpoch,
        createdAt: closedAt.millisecondsSinceEpoch,
      ),
    );
  }

  /// 读取已关闭分段文件的实际大小；文件缺失或不可读时返回 null
  int? _fileSizeOrNull(String absolutePath) {
    try {
      return File(absolutePath).lengthSync();
    } on FileSystemException {
      return null;
    }
  }

  /// 目录名时间戳：yyyyMMdd_HHmm
  String _dirStamp(DateTime time) {
    return '${time.year}${_two(time.month)}${_two(time.day)}'
        '_${_two(time.hour)}${_two(time.minute)}';
  }

  /// 就寝日期：YYYY-MM-DD
  String _sleepDate(DateTime time) {
    return '${time.year}-${_two(time.month)}-${_two(time.day)}';
  }

  /// 分段序号文件名：三位数字（seq 0 起）
  String _seqName(int seq) {
    return seq.toString().padLeft(3, '0');
  }

  String _two(int value) {
    return value.toString().padLeft(2, '0');
  }
}
