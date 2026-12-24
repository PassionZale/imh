import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:imh/database/database_helper.dart';
import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/database/models/sleep_segment.dart';
import 'package:imh/repositories/sleep_record_repository.dart';
import 'package:imh/services/sleep_audio/sleep_recorder_gateway.dart';
import 'package:imh/services/sleep_audio/sleep_recording_session_manager.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 睡眠录音会话管理器单元测试。
///
/// seam 为 manager 公开方法 + 注入接口（recorder gateway / 可控时钟 / 定时器工厂）：
/// 断言落库结果（真 SQLite）与 gateway 调用记录，不探测内部私有方法。
/// 文件系统走真实临时目录：fake gateway 模拟真实录音在 stop 后落盘出带内容的文件。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // 独立数据库，避免与其他测试文件并发共享 imh.db 时互相清表/锁库
    DatabaseHelper.databaseName = 'imh-test-sleep-session.db';
  });

  final repository = SleepRecordRepository();
  final db = DatabaseHelper.instance;

  late Directory tempRoot;
  late _FakeRecorderGateway gateway;
  late _CapturingTimers timers;
  late DateTime current;
  late SleepRecordingSessionManager manager;
  late List<SleepRecordingFailure> failures;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('imh-sleep-session-test');
    gateway = _FakeRecorderGateway(bytesPerSegmentFile: 4096);
    timers = _CapturingTimers();
    current = DateTime(2026, 12, 23, 23, 0);
    manager = SleepRecordingSessionManager(
      gateway: gateway,
      resolveRoot: () async => tempRoot.path,
      repository: repository,
      clock: () => current,
      scheduleTimer: timers.schedule,
    );
    failures = [];
    manager.onAbnormalFinish = failures.add;
  });

  tearDown(() async {
    await tempRoot.delete(recursive: true);
    final d = await db.db;
    await d.delete('sleep_segment');
    await d.delete('sleep_record');
  });

  /// 把可控时钟拨到 [at] 并手动触发已调度的轮转回调
  Future<void> fireRotation(DateTime at) async {
    current = at;
    final tick = timers.tick;
    expect(tick, isNotNull, reason: '当前没有已调度的轮转回调');
    timers.tick = null;
    await tick!();
  }

  /// 直接经 repository 造一条 ended_at 为 null 的残留会话（模拟崩溃现场）
  Future<SleepRecord> seedOpenSession({
    required String audioDir,
    required DateTime startedAt,
  }) {
    return repository.create(
      SleepRecord(
        date:
            '${startedAt.year}-${startedAt.month.toString().padLeft(2, '0')}'
            '-${startedAt.day.toString().padLeft(2, '0')}',
        startedAt: startedAt.millisecondsSinceEpoch,
        audioDir: audioDir,
        createdAt: startedAt.millisecondsSinceEpoch,
        updatedAt: startedAt.millisecondsSinceEpoch,
      ),
    );
  }

  /// 造一个已关闭分段：行 + 磁盘上的实际文件
  Future<void> seedClosedSegment({
    required int recordId,
    required String audioDir,
    required int seq,
    required DateTime startedAt,
    required int bytes,
    required int durationSeconds,
  }) async {
    final fileName = 'seg_${seq.toString().padLeft(3, '0')}.m4a';
    File('${tempRoot.path}/$audioDir/$fileName')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(List.filled(bytes, 0xCD));
    await repository.addSegment(
      SleepSegment(
        sleepRecordId: recordId,
        seq: seq,
        filePath: '$audioDir/$fileName',
        fileSizeBytes: bytes,
        durationSeconds: durationSeconds,
        startedAt: startedAt.millisecondsSinceEpoch,
        createdAt: startedAt
            .add(const Duration(minutes: 15))
            .millisecondsSinceEpoch,
      ),
    );
  }

  group('start 开始录音', () {
    test('创建 ended_at 为 null 的记录行并启动首段录音', () async {
      final record = await manager.start();

      expect(manager.isRecording, isTrue);
      expect(record.id, isNotNull);
      expect(record.date, '2026-12-23');
      expect(record.startedAt, current.millisecondsSinceEpoch);
      expect(record.endedAt, isNull);
      expect(record.audioDir, 'sleep_audio/20261223_2300');

      final stored = await repository.getAll();
      expect(stored, hasLength(1));
      expect(stored.first.id, record.id);
      expect(stored.first.endedAt, isNull);

      expect(gateway.startCalls, [
        '${tempRoot.path}/sleep_audio/20261223_2300/seg_000.m4a',
      ]);
    });

    test('录音中再次 start 被拒绝，不重复建行也不重复启动录音', () async {
      await manager.start();

      expect(() => manager.start(), throwsA(isA<StateError>()));
      expect(gateway.startCalls, hasLength(1));

      final stored = await repository.getAll();
      expect(stored, hasLength(1));
    });
  });

  group('分段轮转', () {
    test('到 15 分钟结束当前段补行并开启下一段', () async {
      final record = await manager.start();
      final startedAtMs = current.millisecondsSinceEpoch;

      await fireRotation(current.add(const Duration(minutes: 15)));

      // 当前段关闭、下一段文件开启
      expect(gateway.stopCalls, 1);
      expect(gateway.startCalls, [
        '${tempRoot.path}/sleep_audio/20261223_2300/seg_000.m4a',
        '${tempRoot.path}/sleep_audio/20261223_2300/seg_001.m4a',
      ]);

      // 关闭段按实际文件大小落行，时长取时钟差
      final segments = await repository.getSegments(record.id!);
      expect(segments, hasLength(1));
      expect(segments.first.seq, 0);
      expect(segments.first.filePath, 'sleep_audio/20261223_2300/seg_000.m4a');
      expect(segments.first.fileSizeBytes, 4096);
      expect(segments.first.durationSeconds, 900);
      expect(segments.first.startedAt, startedAtMs);

      // 记录聚合同步，仍为录音中
      final stored = await repository.getAll();
      final updated = stored.firstWhere((r) => r.id == record.id);
      expect(updated.segmentCount, 1);
      expect(updated.totalSizeBytes, 4096);
      expect(updated.endedAt, isNull);
    });
  });

  group('stop 停止录音', () {
    test('收尾最后一段并聚合完成整夜记录', () async {
      await manager.start();
      // 转一轮：seg_000 在 +15 分钟关闭
      await fireRotation(current.add(const Duration(minutes: 15)));
      // 在 +20 分钟手动停止：seg_001 时长 5 分钟
      current = current.add(const Duration(minutes: 5));

      final finished = await manager.stop();

      expect(manager.isRecording, isFalse);
      expect(gateway.stopCalls, 2);
      expect(gateway.startCalls, hasLength(2));

      expect(finished.endedAt, current.millisecondsSinceEpoch);
      expect(finished.durationSeconds, 900 + 300);
      expect(finished.segmentCount, 2);
      expect(finished.totalSizeBytes, 4096 * 2);

      final segments = await repository.getSegments(finished.id!);
      expect(segments.map((s) => s.seq), [0, 1]);
      expect(segments[1].durationSeconds, 300);
      expect(segments[1].filePath, 'sleep_audio/20261223_2300/seg_001.m4a');

      // 落库结果与返回值一致
      final stored = await repository.getAll();
      final updated = stored.firstWhere((r) => r.id == finished.id);
      expect(updated.endedAt, isNotNull);
      expect(updated.durationSeconds, 900 + 300);
    });

    test('未在录音时 stop 抛出 StateError', () async {
      expect(() => manager.stop(), throwsA(isA<StateError>()));
    });

    test('8 小时整夜录音产生 32 个分段，路径与聚合正确', () async {
      final record = await manager.start();
      final startedAtMs = current.millisecondsSinceEpoch;

      // 31 次分段轮转：seg_000..seg_030 逐一关闭，seg_031 正在录制
      final startedAt = current;
      for (var i = 1; i <= 31; i++) {
        await fireRotation(startedAt.add(Duration(minutes: 15 * i)));
      }
      // 恰好 8 小时停止：seg_031 也满 15 分钟
      current = startedAt.add(const Duration(hours: 8));
      final finished = await manager.stop();

      // 32 个分段行，seq 从 0 连续编号
      final segments = await repository.getSegments(record.id!);
      expect(segments, hasLength(32));
      expect(segments.map((s) => s.seq).toList(), List.generate(32, (i) => i));

      // 文件路径落在会话目录下、按序号命名（首两段与末段抽查）
      expect(segments.first.filePath, 'sleep_audio/20261223_2300/seg_000.m4a');
      expect(segments[1].filePath, 'sleep_audio/20261223_2300/seg_001.m4a');
      expect(segments.last.filePath, 'sleep_audio/20261223_2300/seg_031.m4a');

      // 每段满 15 分钟、实际落盘大小，起始时间逐段顺延 15 分钟
      for (final segment in segments) {
        expect(segment.durationSeconds, 900);
        expect(segment.fileSizeBytes, 4096);
      }
      expect(segments.first.startedAt, startedAtMs);
      expect(segments.last.startedAt, startedAtMs + 31 * 900 * 1000);

      // 整夜聚合：8 小时 = 32 × 900s，总大小 32 段之和
      expect(finished.durationSeconds, 32 * 900);
      expect(finished.segmentCount, 32);
      expect(finished.totalSizeBytes, 32 * 4096);

      expect(gateway.stopCalls, 32);
      expect(gateway.startCalls, hasLength(32));
      expect(
        gateway.startCalls.last,
        '${tempRoot.path}/sleep_audio/20261223_2300/seg_031.m4a',
      );
    });
  });

  group('recoverInterruptedSessions 残留会话收尾', () {
    test('最后一段文件存在时按实际文件状态补行并完成记录', () async {
      final t0 = DateTime(2026, 12, 23, 23, 0);
      final record = await seedOpenSession(
        audioDir: 'sleep_audio/20261223_2300',
        startedAt: t0,
      );
      await seedClosedSegment(
        recordId: record.id!,
        audioDir: 'sleep_audio/20261223_2300',
        seq: 0,
        startedAt: t0,
        bytes: 4096,
        durationSeconds: 900,
      );
      // 崩溃现场：seg_001 已录出实际内容但尚未关闭、无行
      File('${tempRoot.path}/sleep_audio/20261223_2300/seg_001.m4a')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(List.filled(12000, 0xEF));

      final recovered = await manager.recoverInterruptedSessions();

      expect(recovered, 1);

      // 补出 seg_001 行：实际大小 + 按大小推算时长（32 kbps ≈ 4000 B/s → 3s）
      final segments = await repository.getSegments(record.id!);
      expect(segments, hasLength(2));
      final lastSegment = segments.last;
      expect(lastSegment.seq, 1);
      expect(lastSegment.filePath, 'sleep_audio/20261223_2300/seg_001.m4a');
      expect(lastSegment.fileSizeBytes, 12000);
      expect(lastSegment.durationSeconds, 3);
      expect(
        lastSegment.startedAt,
        t0.add(const Duration(minutes: 15)).millisecondsSinceEpoch,
      );

      // 记录收尾：按分段聚合
      final stored = await repository.getAll();
      final updated = stored.firstWhere((r) => r.id == record.id);
      expect(updated.endedAt, current.millisecondsSinceEpoch);
      expect(updated.durationSeconds, 900 + 3);
      expect(updated.segmentCount, 2);
      expect(updated.totalSizeBytes, 4096 + 12000);
    });

    test('最后一段文件缺失时不补行，按已有分段完成记录', () async {
      final t0 = DateTime(2026, 12, 23, 23, 0);
      final record = await seedOpenSession(
        audioDir: 'sleep_audio/20261223_2300',
        startedAt: t0,
      );
      await seedClosedSegment(
        recordId: record.id!,
        audioDir: 'sleep_audio/20261223_2300',
        seq: 0,
        startedAt: t0,
        bytes: 4096,
        durationSeconds: 900,
      );
      // 磁盘上没有 seg_001

      final recovered = await manager.recoverInterruptedSessions();

      expect(recovered, 1);

      final segments = await repository.getSegments(record.id!);
      expect(segments, hasLength(1));

      final stored = await repository.getAll();
      final updated = stored.firstWhere((r) => r.id == record.id);
      expect(updated.endedAt, isNotNull);
      expect(updated.durationSeconds, 900);
      expect(updated.segmentCount, 1);
      expect(updated.totalSizeBytes, 4096);
    });

    test('最后一段文件为空（0 字节）时不补行', () async {
      final t0 = DateTime(2026, 12, 23, 23, 0);
      final record = await seedOpenSession(
        audioDir: 'sleep_audio/20261223_2300',
        startedAt: t0,
      );
      await seedClosedSegment(
        recordId: record.id!,
        audioDir: 'sleep_audio/20261223_2300',
        seq: 0,
        startedAt: t0,
        bytes: 4096,
        durationSeconds: 900,
      );
      // seg_001 存在但没有任何内容
      File('${tempRoot.path}/sleep_audio/20261223_2300/seg_001.m4a')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(const []);

      await manager.recoverInterruptedSessions();

      final segments = await repository.getSegments(record.id!);
      expect(segments, hasLength(1));
    });

    test('没有任何残留会话时返回 0', () async {
      final recovered = await manager.recoverInterruptedSessions();
      expect(recovered, 0);
    });

    test('崩溃现场端到端：收尾后 getAll 返回已完成记录，各分段行与磁盘文件一致', () async {
      final t0 = DateTime(2026, 12, 23, 23, 0);
      final record = await seedOpenSession(
        audioDir: 'sleep_audio/20261223_2300',
        startedAt: t0,
      );
      await seedClosedSegment(
        recordId: record.id!,
        audioDir: 'sleep_audio/20261223_2300',
        seq: 0,
        startedAt: t0,
        bytes: 4096,
        durationSeconds: 900,
      );
      // 崩溃时 seg_001 正在录制，进程被杀后留下未关闭的部分文件
      File('${tempRoot.path}/sleep_audio/20261223_2300/seg_001.m4a')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(List.filled(12000, 0xEF));

      expect(await manager.recoverInterruptedSessions(), 1);

      // 列表可见：getAll 返回唯一的已完成记录，聚合正确
      final stored = await repository.getAll();
      expect(stored, hasLength(1));
      final finished = stored.first;
      expect(finished.id, record.id);
      expect(finished.endedAt, isNotNull);
      expect(finished.segmentCount, 2);
      expect(finished.totalSizeBytes, 4096 + 12000);
      expect(finished.durationSeconds, 900 + 3);

      // 已落盘段可回放的数据前提：每个分段行对应的文件都在磁盘上且大小一致
      final segments = await repository.getSegments(record.id!);
      expect(segments, hasLength(2));
      for (final segment in segments) {
        final file = File('${tempRoot.path}/${segment.filePath}');
        expect(file.existsSync(), isTrue, reason: '${segment.filePath} 缺失');
        expect(file.lengthSync(), segment.fileSizeBytes);
      }
    });
  });

  group('异常收尾（磁盘写满等写失败）', () {
    test('轮转时关闭当前段失败：失败段不补行，会话按已成功段完成，状态归位', () async {
      final record = await manager.start();
      gateway.stopError = Exception('模拟磁盘写满');

      await fireRotation(current.add(const Duration(minutes: 15)));

      expect(manager.isRecording, isFalse);

      // 失败段文件缺失：不补行；记录按已成功段（无）完成
      final stored = await repository.getAll();
      final updated = stored.firstWhere((r) => r.id == record.id);
      expect(updated.endedAt, isNotNull);
      expect(updated.segmentCount, 0);
      expect(updated.totalSizeBytes, 0);
      expect(updated.durationSeconds, 0);

      // 异常收尾经回调上报：原始错误与收尾完成的记录
      expect(failures, hasLength(1));
      expect(failures.first.cause, same(gateway.stopError));
      expect(failures.first.record?.id, record.id);
    });

    test('轮转时关闭失败但磁盘上有部分内容：收编失败段，时长按时钟差', () async {
      final record = await manager.start();
      final startedAtMs = current.millisecondsSinceEpoch;
      gateway.stopError = Exception('模拟磁盘写满');
      gateway.partialBytesBeforeStopError = 2048;

      await fireRotation(current.add(const Duration(minutes: 15)));

      expect(manager.isRecording, isFalse);

      final segments = await repository.getSegments(record.id!);
      expect(segments, hasLength(1));
      expect(segments.first.seq, 0);
      expect(segments.first.filePath, 'sleep_audio/20261223_2300/seg_000.m4a');
      expect(segments.first.fileSizeBytes, 2048);
      expect(segments.first.durationSeconds, 900);
      expect(segments.first.startedAt, startedAtMs);

      final stored = await repository.getAll();
      final updated = stored.firstWhere((r) => r.id == record.id);
      expect(updated.endedAt, isNotNull);
      expect(updated.segmentCount, 1);
      expect(updated.totalSizeBytes, 2048);
      expect(updated.durationSeconds, 900);
    });

    test('轮转时开启下一段失败：当前段保留，不再调度新的轮转定时器', () async {
      final record = await manager.start();
      expect(timers.scheduleCount, 1);
      gateway.startError = Exception('模拟磁盘写满');

      await fireRotation(current.add(const Duration(minutes: 15)));

      expect(manager.isRecording, isFalse);

      // 当前段在失败前已成功关闭并补行
      final segments = await repository.getSegments(record.id!);
      expect(segments, hasLength(1));
      expect(segments.first.filePath, 'sleep_audio/20261223_2300/seg_000.m4a');

      final stored = await repository.getAll();
      final updated = stored.firstWhere((r) => r.id == record.id);
      expect(updated.endedAt, isNotNull);
      expect(updated.segmentCount, 1);

      // 异常收尾后不再调度新的轮转定时器
      expect(timers.scheduleCount, 1);
      expect(failures, hasLength(1));
      expect(failures.first.cause, same(gateway.startError));
    });

    test('stop 时关闭当前段失败：返回收尾记录而不抛出，失败段按时钟差收编', () async {
      final record = await manager.start();
      gateway.stopError = Exception('模拟磁盘写满');
      gateway.partialBytesBeforeStopError = 3000;
      current = current.add(const Duration(minutes: 5));

      final finished = await manager.stop();

      expect(manager.isRecording, isFalse);
      expect(finished.id, record.id);
      expect(finished.endedAt, current.millisecondsSinceEpoch);
      expect(finished.segmentCount, 1);
      expect(finished.totalSizeBytes, 3000);
      expect(finished.durationSeconds, 300);

      final segments = await repository.getSegments(record.id!);
      expect(segments, hasLength(1));
      expect(segments.first.fileSizeBytes, 3000);
      expect(failures, hasLength(1));
    });

    test('轮转失败且收尾落库也失败：记录保持未完成待下次启动恢复，状态归位', () async {
      final stubRepository = _RepositoryStub(repository);
      final failingManager = SleepRecordingSessionManager(
        gateway: gateway,
        resolveRoot: () async => tempRoot.path,
        repository: stubRepository,
        clock: () => current,
        scheduleTimer: timers.schedule,
      );
      failingManager.onAbnormalFinish = failures.add;
      final record = await failingManager.start();
      gateway.stopError = Exception('模拟磁盘写满');
      stubRepository.finishSessionError = Exception('模拟数据库写入失败');

      await fireRotation(current.add(const Duration(minutes: 15)));

      expect(failingManager.isRecording, isFalse);
      expect(failures, hasLength(1));
      expect(failures.first.record, isNull);

      // 残留行仍为录音中：交由下次启动的恢复收尾兜底
      final stored = await repository.getAll();
      final updated = stored.firstWhere((r) => r.id == record.id);
      expect(updated.endedAt, isNull);

      // 下次启动（新的 manager，落库恢复正常）能收尾该残留会话
      final recoveryManager = SleepRecordingSessionManager(
        gateway: gateway,
        resolveRoot: () async => tempRoot.path,
        repository: repository,
        clock: () => current,
        scheduleTimer: timers.schedule,
      );
      expect(await recoveryManager.recoverInterruptedSessions(), 1);

      final healed = await repository.getAll();
      expect(healed.firstWhere((r) => r.id == record.id).endedAt, isNotNull);
    });

    test('stop 失败且收尾落库也失败：原样抛出原始错误', () async {
      final stubRepository = _RepositoryStub(repository);
      final failingManager = SleepRecordingSessionManager(
        gateway: gateway,
        resolveRoot: () async => tempRoot.path,
        repository: stubRepository,
        clock: () => current,
        scheduleTimer: timers.schedule,
      );
      failingManager.onAbnormalFinish = failures.add;
      await failingManager.start();
      final stopError = Exception('模拟磁盘写满');
      gateway.stopError = stopError;
      stubRepository.finishSessionError = Exception('模拟数据库写入失败');

      await expectLater(failingManager.stop(), throwsA(same(stopError)));

      expect(failingManager.isRecording, isFalse);
      expect(failures, hasLength(1));
      expect(failures.first.record, isNull);
    });
  });

  group('跨零点录音', () {
    test('整夜归属就寝日期，轮转沿用开始时的会话目录', () async {
      current = DateTime(2026, 12, 23, 23, 50);
      final record = await manager.start();

      expect(record.date, '2026-12-23');
      expect(record.audioDir, 'sleep_audio/20261223_2350');

      // 零点后 15 分钟轮转，仍归属就寝夜
      await fireRotation(DateTime(2026, 12, 24, 0, 5));

      expect(
        gateway.startCalls.last,
        '${tempRoot.path}/sleep_audio/20261223_2350/seg_001.m4a',
      );
      final segments = await repository.getSegments(record.id!);
      expect(segments, hasLength(1));
      expect(segments.first.filePath, 'sleep_audio/20261223_2350/seg_000.m4a');

      final stored = await repository.getAll();
      final updated = stored.firstWhere((r) => r.id == record.id);
      expect(updated.date, '2026-12-23');
    });
  });
}

/// fake recorder gateway：模拟真实录音的对外契约——
/// start 记录路径；stop 后在路径上落盘出带内容的真实文件。
/// stopError 非 null 时模拟磁盘写满等写失败，可指定抛错前已落盘的部分字节。
class _FakeRecorderGateway implements SleepAudioRecorderGateway {
  _FakeRecorderGateway({required int bytesPerSegmentFile})
    : _bytesPerSegmentFile = bytesPerSegmentFile;

  final int _bytesPerSegmentFile;
  final List<String> startCalls = [];
  int stopCalls = 0;
  Object? startError;
  Object? stopError;
  int partialBytesBeforeStopError = 0;
  String? _activePath;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<void> start(String absoluteFilePath) async {
    if (startError != null) throw startError!;
    if (_activePath != null) {
      throw StateError('gateway: 上一段尚未停止，不能开始新一段');
    }
    _activePath = absoluteFilePath;
    startCalls.add(absoluteFilePath);
  }

  @override
  Future<void> stop() async {
    if (stopError != null) {
      if (partialBytesBeforeStopError > 0 && _activePath != null) {
        File(
          _activePath!,
        ).writeAsBytesSync(List.filled(partialBytesBeforeStopError, 0x5A));
      }
      throw stopError!;
    }
    if (_activePath == null) throw StateError('gateway: 当前没有正在进行的录音');
    File(
      _activePath!,
    ).writeAsBytesSync(List.filled(_bytesPerSegmentFile, 0xAB));
    _activePath = null;
    stopCalls++;
  }

  @override
  Future<void> dispose() async {}
}

/// 定时器工厂桩：记录调度参数，由测试手动触发回调（配合可控时钟）。
class _CapturingTimers {
  Duration? scheduledDuration;
  Future<void> Function()? tick;
  int scheduleCount = 0;

  Timer schedule(Duration duration, Future<void> Function() onTick) {
    scheduledDuration = duration;
    tick = onTick;
    scheduleCount++;
    return _NoOpTimer();
  }
}

/// repository 桩：可注入 finishSession 失败（模拟收尾落库失败），其余委托真实 repository
class _RepositoryStub implements SleepRecordRepository {
  _RepositoryStub(this._delegate);

  final SleepRecordRepository _delegate;
  Object? finishSessionError;

  @override
  Future<SleepRecord> create(SleepRecord record) => _delegate.create(record);

  @override
  Future<SleepSegment> addSegment(SleepSegment segment) =>
      _delegate.addSegment(segment);

  @override
  Future<SleepRecord?> finishSession(
    int recordId, {
    required int endedAt,
  }) async {
    if (finishSessionError != null) throw finishSessionError!;
    return _delegate.finishSession(recordId, endedAt: endedAt);
  }

  @override
  Future<List<SleepSegment>> getSegments(int recordId) =>
      _delegate.getSegments(recordId);

  @override
  Future<List<SleepRecord>> getAll() => _delegate.getAll();

  @override
  Future<SleepRecord?> getById(int id) => _delegate.getById(id);

  @override
  Future<void> deleteSegment(int segmentId) =>
      _delegate.deleteSegment(segmentId);

  @override
  Future<void> deleteRecord(int recordId) => _delegate.deleteRecord(recordId);
}

class _NoOpTimer implements Timer {
  @override
  void cancel() {}

  @override
  bool get isActive => false;

  @override
  int get tick => 0;
}
