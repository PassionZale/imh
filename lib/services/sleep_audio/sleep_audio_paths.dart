/// 睡眠录音音频路径拼接：数据库存相对路径，读取时拼接存储根目录。
///
/// 与录音会话管理器落盘时的拼法保持一致（根目录不带结尾斜杠时补一个），
/// 相对路径固定使用 / 分隔。
String joinSleepAudioPath(String root, String relativePath) {
  return root.endsWith('/') ? '$root$relativePath' : '$root/$relativePath';
}
