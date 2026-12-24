import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/services/sleep_audio/record_recorder_gateway.dart';
import 'package:imh/services/sleep_audio/sleep_audio_orphan_cleaner.dart';
import 'package:imh/services/sleep_audio/sleep_audio_storage.dart';
import 'package:imh/services/sleep_audio/sleep_recorder_gateway.dart';
import 'package:imh/services/sleep_audio/sleep_recording_session_manager.dart';

/// 睡眠录音应用级服务：UI 与会话管理器之间的接线层。
///
/// 持有录音 gateway（麦克风权限请求、资源释放）与会话管理器（开始/停止
/// 状态机），录音状态变化经 [ChangeNotifier] 广播给监听的页面；
/// 录音写失败（磁盘写满等）被优雅收尾后经 [lastWriteFailure] 暴露给 UI。
/// 单例为 Dart static final 惰性初始化，首次访问才构造，main() 无需阻塞等待。
class SleepAudioService extends ChangeNotifier {
  final SleepAudioRecorderGateway _gateway;
  late final SleepRecordingSessionManager _manager;
  late final SleepAudioOrphanCleaner _orphanCleaner;

  SleepRecordingFailure? _lastWriteFailure;

  /// 默认单例。
  /// [gateway] / [manager] / [orphanCleaner] 仅供测试注入；省略时使用
  /// record gateway、外部 App 专属存储根目录（resolveRoot 在首次使用时
  /// 才解析）与默认清理器。
  SleepAudioService({
    SleepAudioRecorderGateway? gateway,
    SleepRecordingSessionManager? manager,
    SleepAudioOrphanCleaner? orphanCleaner,
  }) : _gateway = gateway ?? RecordSleepAudioRecorderGateway() {
    _manager =
        manager ??
        SleepRecordingSessionManager(
          gateway: _gateway,
          resolveRoot: resolveSleepAudioRoot,
        );
    // 录音异常收尾上报 → 暴露给 UI（注入的 manager 也统一接线）
    _manager.onAbnormalFinish = _onAbnormalFinish;
    _orphanCleaner =
        orphanCleaner ??
        SleepAudioOrphanCleaner(resolveRoot: resolveSleepAudioRoot);
  }

  static final SleepAudioService instance = SleepAudioService();

  /// 当前是否正在录音
  bool get isRecording => _manager.isRecording;

  /// 最近一次录音异常收尾（磁盘写满等写失败导致录音被强制终止）。
  /// UI 展示提示后调用 [consumeWriteFailure] 清除；null 表示无待处理异常。
  SleepRecordingFailure? get lastWriteFailure => _lastWriteFailure;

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
  /// 停止收尾失败（磁盘写满等）时返回异常收尾完成的记录，
  /// 并经 [lastWriteFailure] 暴露异常状态。
  Future<SleepRecord> stop() async {
    final record = await _manager.stop();
    notifyListeners();
    return record;
  }

  /// App 启动异常收尾：先收尾上次异常退出的残留会话，再清理孤儿音频目录
  /// （先收尾保证其音频目录被记录引用，不会被清理误删）。
  /// 异步执行不阻塞启动；失败仅记日志，不影响 App 其他功能。
  Future<void> recoverOnStartup() async {
    try {
      await _manager.recoverInterruptedSessions();
    } catch (error, stackTrace) {
      debugPrint('睡眠录音残留会话收尾失败: $error\n$stackTrace');
    }
    try {
      await _orphanCleaner.cleanOrphanDirectories();
    } catch (error, stackTrace) {
      debugPrint('睡眠录音孤儿音频目录清理失败: $error\n$stackTrace');
    }
    notifyListeners();
  }

  /// 清除已展示的录音异常收尾状态（不触发监听通知）
  void consumeWriteFailure() {
    _lastWriteFailure = null;
  }

  void _onAbnormalFinish(SleepRecordingFailure failure) {
    debugPrint('睡眠录音异常收尾: ${failure.cause}');
    _lastWriteFailure = failure;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_gateway.dispose());
    super.dispose();
  }
}
