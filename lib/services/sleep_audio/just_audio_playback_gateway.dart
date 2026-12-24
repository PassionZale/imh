import 'dart:async';

import 'package:imh/services/sleep_audio/sleep_audio_playback_gateway.dart';
import 'package:just_audio/just_audio.dart';

/// [SleepAudioPlaybackGateway] 的 just_audio 实现：本地文件播放。
///
/// just_audio 与录音用的 record 走不同底层、无共享状态，
/// 录音进行中回放互不干扰。
class JustAudioSleepPlaybackGateway implements SleepAudioPlaybackGateway {
  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<ProcessingState>? _stateSubscription;
  final StreamController<void> _completions =
      StreamController<void>.broadcast();

  JustAudioSleepPlaybackGateway() {
    _stateSubscription = _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed && !_completions.isClosed) {
        _completions.add(null);
      }
    });
  }

  @override
  Future<Duration?> load(String absolutePath) {
    return _player.setFilePath(absolutePath);
  }

  @override
  Future<void> play() {
    return _player.play();
  }

  @override
  Future<void> pause() {
    return _player.pause();
  }

  @override
  Stream<void> get onCompleted => _completions.stream;

  @override
  Future<void> dispose() async {
    await _stateSubscription?.cancel();
    await _completions.close();
    await _player.dispose();
  }
}
