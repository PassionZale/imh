/// 平台录音能力注入接口。
///
/// 睡眠录音会话管理器只经此接口驱动录音，不直接依赖具体录音插件实现。
abstract interface class SleepAudioRecorderGateway {
  /// 检查麦克风录音权限，未授权时发起系统运行时权限请求；返回是否已授权。
  /// true 表示可以开始录音。
  Future<bool> hasPermission();

  /// 开始录制一段音频，写入指定绝对路径的文件。
  Future<void> start(String absoluteFilePath);

  /// 停止当前录制并关闭文件（文件自此落盘完整）。
  Future<void> stop();

  /// 释放底层录音资源（App 生命周期结束时调用）。
  Future<void> dispose();
}
