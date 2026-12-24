import 'package:imh/services/sleep_audio/sleep_recorder_gateway.dart';
import 'package:record/record.dart';

/// 基于 record 包的录音 gateway 适配器（薄壳）。
///
/// 录音参数按 spec 固定：AAC-LC / 32 kbps / 16 kHz / 单声道 / 输出 .m4a；
/// autoGain、echoCancel、noiseSuppress 全部关闭（录音效果会压低夜间声音）。
/// record 7.x 要求 Dart >=3.12，与项目 SDK ^3.11.4 不符，pubspec 精确 pin 6.2.1。
class RecordSleepAudioRecorderGateway implements SleepAudioRecorderGateway {
  final AudioRecorder _recorder = AudioRecorder();

  @override
  Future<void> start(String absoluteFilePath) {
    return _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 32000,
        sampleRate: 16000,
        numChannels: 1,
        autoGain: false,
        echoCancel: false,
        noiseSuppress: false,
      ),
      path: absoluteFilePath,
    );
  }

  @override
  Future<void> stop() async {
    await _recorder.stop();
  }

  /// 释放底层录音资源（App 生命周期结束时调用）
  Future<void> dispose() {
    return _recorder.dispose();
  }
}
