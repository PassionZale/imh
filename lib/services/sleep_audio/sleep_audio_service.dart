import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/services/sleep_audio/record_recorder_gateway.dart';
import 'package:imh/services/sleep_audio/sleep_audio_storage.dart';
import 'package:imh/services/sleep_audio/sleep_recorder_gateway.dart';
import 'package:imh/services/sleep_audio/sleep_recording_session_manager.dart';

/// 睡眠录音应用级服务：UI 与会话管理器之间的接线层。
///
/// 持有录音 gateway（麦克风权限请求、资源释放）与会话管理器（开始/停止
/// 状态机），录音状态变化经 [ChangeNotifier] 广播给监听的页面。
/// 单例为 Dart static final 惰性初始化，首次访问才构造，main() 无需阻塞等待。
class SleepAudioService extends ChangeNotifier {
  final SleepAudioRecorderGateway _gateway;
  late final SleepRecordingSessionManager _manager;

  /// 默认单例。
  /// [gateway] / [manager] 仅供测试注入；省略时使用 record gateway 与
  /// 外部 App 专属存储根目录（resolveRoot 在首次开始录音时才解析）。
  SleepAudioService({
    SleepAudioRecorderGateway? gateway,
    SleepRecordingSessionManager? manager,
  }) : _gateway = gateway ?? RecordSleepAudioRecorderGateway() {
    _manager =
        manager ??
        SleepRecordingSessionManager(
          gateway: _gateway,
          resolveRoot: resolveSleepAudioRoot,
        );
  }

  static final SleepAudioService instance = SleepAudioService();

  /// 当前是否正在录音
  bool get isRecording => _manager.isRecording;

  /// 检查麦克风录音权限，未授权时弹系统运行时授权框；返回是否已授权。
  /// 时序约定：授权成功后才允许调用 [start] 开始录音。
  Future<bool> requestPermission() => _gateway.hasPermission();

  /// 开始睡眠录音（录音中再次调用会被会话管理器以 [StateError] 拒绝）。
  Future<SleepRecord> start() async {
    final record = await _manager.start();
    notifyListeners();
    return record;
  }

  /// 停止睡眠录音并完成整夜记录（未在录音时抛 [StateError]）。
  Future<SleepRecord> stop() async {
    final record = await _manager.stop();
    notifyListeners();
    return record;
  }

  @override
  void dispose() {
    unawaited(_gateway.dispose());
    super.dispose();
  }
}
