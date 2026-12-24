import 'package:imh/repositories/sleep_record_repository.dart';
import 'package:imh/services/sleep_audio/sleep_audio_directory_store.dart';
import 'package:imh/services/sleep_audio/sleep_audio_paths.dart';
import 'package:imh/services/sleep_audio/sleep_audio_storage.dart';

/// 睡眠录音孤儿音频目录清理：App 启动时扫描音频根目录下的会话目录，
/// 凡 sleep_record 表中没有对应 audio_dir 行的目录整目录递归删除，
/// 防止无记录引用的音频文件慢慢占满存储。
///
/// DB 有行但目录缺失属数据不一致，只如实保留（不做投机修复）。
/// 目录列举/删除经 [SleepAudioDirectoryStore] 注入隔离，可 fake 文件系统单测。
class SleepAudioOrphanCleaner {
  SleepAudioOrphanCleaner({
    required Future<String> Function() resolveRoot,
    SleepRecordRepository? repository,
    SleepAudioDirectoryStore? directories,
  }) : _resolveRoot = resolveRoot,
       _repository = repository ?? SleepRecordRepository(),
       _directories = directories ?? IoSleepAudioDirectoryStore();

  final Future<String> Function() _resolveRoot;
  final SleepRecordRepository _repository;
  final SleepAudioDirectoryStore _directories;

  /// 清理音频根目录下没有被任何夜间记录引用的会话目录。
  /// 返回删除的目录数。
  Future<int> cleanOrphanDirectories() async {
    final root = await _resolveRoot();
    final baseDir = joinSleepAudioPath(root, sleepAudioRootDirName);

    final records = await _repository.getAll();
    final referencedDirs = records.map((record) => record.audioDir).toSet();

    final sessionDirNames = await _directories.listDirectories(baseDir);
    var deletedCount = 0;
    for (final name in sessionDirNames) {
      final relativeDir = '$sleepAudioRootDirName/$name';
      if (referencedDirs.contains(relativeDir)) continue;

      await _directories.deleteDirectory('$baseDir/$name');
      deletedCount++;
    }
    return deletedCount;
  }
}
