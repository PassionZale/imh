/// 睡眠录音回放 gateway：分段播放器与底层音频播放能力之间的注入接口。
///
/// 生产环境用 just_audio 实现（[JustAudioSleepPlaybackGateway]），
/// 测试注入 fake 替身，只验证状态编排与路径解析，不打真实音频。
abstract class SleepAudioPlaybackGateway {
  /// 装载本地音频文件（绝对路径），返回媒体时长；装载失败时抛出异常。
  /// 重复装载会替换当前源。
  Future<Duration?> load(String absolutePath);

  /// 播放已装载的源（装载后首次播放或暂停后恢复）。
  Future<void> play();

  /// 暂停播放，保留装载的源以便恢复。
  Future<void> pause();

  /// 当前装载的源播放完毕时触发（每次装载后至多一次）。
  Stream<void> get onCompleted;

  /// 释放底层资源，释放后不可再使用。
  Future<void> dispose();
}
