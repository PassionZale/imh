import 'package:path_provider/path_provider.dart';

/// 音频相对路径的顶层目录名：数据库存相对路径（sleep_audio/<会话目录>/seg_NNN.m4a），
/// 读取时拼接根目录；会话管理器与孤儿清理共用此常量，保证目录命名一致。
const String sleepAudioRootDirName = 'sleep_audio';

/// 睡眠录音音频的存储根目录解析：外部 App 专属存储（`Android/data/<package>/files/`）。
///
/// 数据库只存相对路径（如 sleep_audio/20261223_2350/seg_000.m4a），
/// 读取时拼接此根目录；生产环境把本函数作为 resolveRoot 注入会话管理器。
///
/// 经 path_provider 当前推荐的 [getExternalStorageDirectories] 获取
/// （对应 Android getExternalFilesDirs(null)，取第一项即主外部存储）：
/// 用户可经 USB（MTP）或文件管理器直接拷贝录音，卸载 App 时系统自动清理，
/// 且无需任何存储权限。
///
/// 仅支持 Android（spec 范围）；其他平台会抛出 UnsupportedError。
Future<String> resolveSleepAudioRoot() async {
  final directories = await getExternalStorageDirectories();
  if (directories == null || directories.isEmpty) {
    throw StateError('无法获取外部 App 专属存储目录');
  }
  return directories.first.path;
}
