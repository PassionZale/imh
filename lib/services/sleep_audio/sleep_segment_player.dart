import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:imh/database/models/sleep_segment.dart';
import 'package:imh/services/sleep_audio/just_audio_playback_gateway.dart';
import 'package:imh/services/sleep_audio/sleep_audio_paths.dart';
import 'package:imh/services/sleep_audio/sleep_audio_playback_gateway.dart';
import 'package:imh/services/sleep_audio/sleep_audio_storage.dart';

/// 睡眠录音分段播放器：单段音频「播放/暂停/恢复/切换/停止」的编排。
///
/// 一次只播放一个分段：切换分段会装载新源，播放完成自动回到空闲。
/// 状态变化经 [ChangeNotifier] 广播给监听的页面。播放 gateway 与根目录
/// 解析均可注入，单测不打真实音频。
/// 与录音链路（会话管理器）无共享状态，录音进行中回放互不干扰。
class SleepSegmentPlayer extends ChangeNotifier {
  SleepSegmentPlayer({
    SleepAudioPlaybackGateway? gateway,
    Future<String> Function()? resolveRoot,
  }) : _gateway = gateway ?? JustAudioSleepPlaybackGateway(),
       _resolveRoot = resolveRoot ?? resolveSleepAudioRoot {
    _completionSubscription = _gateway.onCompleted.listen((_) {
      _playing = false;
      _activeSegmentId = null;
      notifyListeners();
    });
  }

  final SleepAudioPlaybackGateway _gateway;
  final Future<String> Function() _resolveRoot;

  StreamSubscription<void>? _completionSubscription;
  int? _activeSegmentId;
  bool _playing = false;

  /// 当前装载/播放的分段 id，空闲时为 null
  int? get activeSegmentId => _activeSegmentId;

  /// 是否正在播放（暂停或空闲时为 false）
  bool get isPlaying => _playing;

  /// 指定分段是否是当前段（正在播放或已暂停待恢复）
  bool isSegmentActive(int segmentId) => _activeSegmentId == segmentId;

  /// 切换指定分段的播放状态：
  /// - 点当前播放中的段 → 暂停（保留为当前段，可恢复）；
  /// - 点当前已暂停的段 → 恢复播放（不重新装载）；
  /// - 点其他段 → 停掉当前段，装载并播放新段。
  /// 装载失败时异常上抛，播放器回到空闲。
  Future<void> toggle(SleepSegment segment) async {
    if (segment.id != null && _activeSegmentId == segment.id) {
      if (_playing) {
        await _gateway.pause();
        _playing = false;
      } else {
        await _gateway.play();
        _playing = true;
      }
      notifyListeners();
      return;
    }

    // 切换到其他段：先停掉当前段的播放，装载失败则回到空闲
    if (_playing) {
      await _gateway.pause();
    }
    _playing = false;
    _activeSegmentId = null;
    notifyListeners();

    final root = await _resolveRoot();
    await _gateway.load(joinSleepAudioPath(root, segment.filePath));
    await _gateway.play();
    _activeSegmentId = segment.id;
    _playing = true;
    notifyListeners();
  }

  /// 停止播放：暂停当前段并清空当前段（如删除段文件前调用，避免播放已删文件）
  Future<void> stop() async {
    if (_activeSegmentId == null) return;
    if (_playing) {
      await _gateway.pause();
    }
    _playing = false;
    _activeSegmentId = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _completionSubscription?.cancel();
    unawaited(_gateway.dispose());
    super.dispose();
  }
}
