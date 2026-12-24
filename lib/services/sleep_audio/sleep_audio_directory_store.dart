import 'dart:io';

/// 睡眠录音目录操作注入接口：孤儿音频目录清理经此列举与删除会话目录，
/// 不直接依赖 dart:io，保证清理逻辑可用 fake 文件系统单测。
abstract interface class SleepAudioDirectoryStore {
  /// 列出指定目录下的子目录名（不含文件；目录不存在时返回空列表）
  Future<List<String>> listDirectories(String path);

  /// 递归删除指定目录及其全部内容（目录不存在时不做任何事）
  Future<void> deleteDirectory(String path);
}

/// dart:io 实现的目录操作（生产环境默认注入）
class IoSleepAudioDirectoryStore implements SleepAudioDirectoryStore {
  @override
  Future<List<String>> listDirectories(String path) async {
    final directory = Directory(path);
    if (!directory.existsSync()) return const [];

    return directory
        .listSync()
        .whereType<Directory>()
        .map((child) => child.path.substring(child.path.lastIndexOf('/') + 1))
        .toList();
  }

  @override
  Future<void> deleteDirectory(String path) async {
    final directory = Directory(path);
    if (directory.existsSync()) {
      await directory.delete(recursive: true);
    }
  }
}
