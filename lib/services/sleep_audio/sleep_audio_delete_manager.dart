import 'dart:io';

import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/database/models/sleep_segment.dart';
import 'package:imh/repositories/sleep_record_repository.dart';
import 'package:imh/services/sleep_audio/sleep_audio_paths.dart';
import 'package:imh/services/sleep_audio/sleep_audio_storage.dart';

/// 文件删除函数：入参为绝对路径。生产环境删除真实文件，测试注入可失败的替身。
typedef SleepAudioFileDeleter = Future<void> Function(String absolutePath);

Future<void> _defaultDeleteFile(String absolutePath) {
  return File(absolutePath).delete();
}

/// 睡眠录音删除编排：spec 决策「先删文件再删行」。
///
/// 文件系统操作与 SQL 分层——文件删除经根目录解析拼接绝对路径后执行，
/// 成功后才调 repository 删行；整夜删除先删全部段文件，再由 repository
/// 级联删两表行。根目录解析、repository 与文件删除函数均可注入，可单测。
///
/// 删除失败语义：
/// - 录音中的会话（ended_at 为 null）拒绝删除，抛 [StateError]，不碰任何数据；
/// - 文件不存在视为已删除（可能被系统或用户提前清理），继续删行，幂等；
/// - 其他文件删除异常向上抛出，保留行与聚合不动（可重试）；整夜删除中途
///   失败时已删的段文件不回滚，残留孤儿文件由启动时的孤儿清理兜底。
class SleepAudioDeleteManager {
  SleepAudioDeleteManager({
    Future<String> Function()? resolveRoot,
    SleepRecordRepository? repository,
    SleepAudioFileDeleter? deleteFile,
  }) : _resolveRoot = resolveRoot ?? resolveSleepAudioRoot,
       _repository = repository ?? SleepRecordRepository(),
       _deleteFile = deleteFile ?? _defaultDeleteFile;

  final Future<String> Function() _resolveRoot;
  final SleepRecordRepository _repository;
  final SleepAudioFileDeleter _deleteFile;

  /// 删除单个分段：先删段文件再删分段行，repository 内同步更新所属夜间
  /// 记录的聚合（分段数/总大小，已完成会话的总时长一并重算）。
  Future<void> deleteSegment({
    required SleepRecord record,
    required SleepSegment segment,
  }) async {
    _ensureRecordFinished(record);

    final root = await _resolveRoot();
    await _deleteFileOrSkip(joinSleepAudioPath(root, segment.filePath));

    await _repository.deleteSegment(segment.id!);
  }

  /// 删除整夜记录：先删该夜全部段文件，再由 repository 级联删除
  /// 分段行与夜间记录行。
  Future<void> deleteRecord({required SleepRecord record}) async {
    _ensureRecordFinished(record);

    final root = await _resolveRoot();
    final segments = await _repository.getSegments(record.id!);
    for (final segment in segments) {
      await _deleteFileOrSkip(joinSleepAudioPath(root, segment.filePath));
    }

    await _repository.deleteRecord(record.id!);
  }

  /// 录音中的会话不允许删除（防误删进行中的录音，删除入口仅在完成后提供）
  void _ensureRecordFinished(SleepRecord record) {
    if (record.endedAt == null) {
      throw StateError('录音进行中的睡眠录音不能删除');
    }
  }

  /// 删除单个音频文件；文件不存在视为已删除，其余异常向上抛出
  Future<void> _deleteFileOrSkip(String absolutePath) async {
    if (!File(absolutePath).existsSync()) return;
    await _deleteFile(absolutePath);
  }
}
