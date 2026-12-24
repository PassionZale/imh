/// 睡眠录音音频路径拼接：数据库存相对路径，读取时拼接存储根目录。
/// 相对路径固定使用 / 分隔。
String joinSleepAudioPath(String root, String relativePath) {
  return root.endsWith('/') ? '$root$relativePath' : '$root/$relativePath';
}
