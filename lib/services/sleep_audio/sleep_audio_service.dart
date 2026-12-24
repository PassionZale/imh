import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
/// 同时接线原生前台服务（Android）：录音期间启动 mic 型前台服务保活并
/// 承载锁屏媒体卡片，每秒上报已录时长刷新进度；单测在宿主机运行时
/// （非 Android）自动跳过通道交互。
/// 单例为 Dart static final 惰性初始化，首次访问才构造，main() 无需阻塞等待。
class SleepAudioService extends ChangeNotifier {
  final SleepAudioRecorderGateway _gateway;
  late final SleepRecordingSessionManager _manager;
  late final SleepAudioOrphanCleaner _orphanCleaner;

  SleepRecordingFailure? _lastWriteFailure;

  /// 与原生 SleepRecordService 通信的通道（接口面见 SleepRecordMethodChannel.kt）
  static const MethodChannel _nativeChannel = MethodChannel('imh/sleep_record');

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

  /// 每秒上报已录时长的定时器（录音期间持有，停止后取消）
  Timer? _elapsedReportTimer;

  /// 原生「回到录音页面」请求的导航回调（main.dart 启动时注入）
  void Function()? onOpenRecordPage;

  /// 当前是否正在录音
  bool get isRecording => _manager.isRecording;

  /// 最近一次录音异常收尾（磁盘写满等写失败导致录音被强制终止）。
  /// UI 展示提示后调用 [consumeWriteFailure] 清除；null 表示无待处理异常。
  SleepRecordingFailure? get lastWriteFailure => _lastWriteFailure;

  /// 原生前台服务仅在 Android 上可用（单测在宿主机运行，不触碰通道）
  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  /// 检查麦克风录音权限，未授权时弹系统运行时授权框；返回是否已授权。
  /// 时序约定：授权成功后才允许调用 [start] 开始录音。
  Future<bool> requestPermission() => _gateway.hasPermission();

  /// 启动时接线原生桥（main.dart 调用）：注册原生回调、注入通知导航回调，
  /// 并拉取冷启动时点常驻通知进入 App 携带的「回到录音页面」待处理请求。
  /// 通道注册放在此处而非构造函数：构造可能早于 binding 初始化（单测注入）。
  Future<void> bindNativeBridge({void Function()? onOpenRecordPage}) async {
    this.onOpenRecordPage = onOpenRecordPage;
    if (!_isAndroid) return;
    _nativeChannel.setMethodCallHandler(_onNativeCall);
    try {
      final pending = await _nativeChannel.invokeMethod<bool>(
        'consumeOpenRequest',
      );
      if (pending == true) {
        this.onOpenRecordPage?.call();
      }
    } catch (error) {
      debugPrint('睡眠录音原生桥初始化失败: $error');
    }
  }

  /// 开始睡眠录音（录音中再次调用会被会话管理器以 [StateError] 拒绝）。
  Future<SleepRecord> start() async {
    final record = await _manager.start();
    // 权限时序：走到这里意味着 RECORD_AUDIO 已授权（record 录音已成功启动），
    // 此后才启动 mic 型前台服务（Android 14+ 要求授权在前）。
    unawaited(_startNativeForeground(record));
    notifyListeners();
    return record;
  }

  /// 停止睡眠录音并完成整夜记录（未在录音时抛 [StateError]）。
  /// 停止收尾失败（磁盘写满等）时返回异常收尾完成的记录，
  /// 并经 [lastWriteFailure] 暴露异常状态。
  Future<SleepRecord> stop() async {
    try {
      final record = await _manager.stop();
      notifyListeners();
      return record;
    } finally {
      // 落库收尾完成后才停原生前台服务（通知与锁屏卡片随之消失）
      _elapsedReportTimer?.cancel();
      _elapsedReportTimer = null;
      unawaited(_stopNativeForeground());
    }
  }

  /// 原生 → Dart：通知/锁屏卡片「停止」走完整收尾，点通知回到录音页面。
  Future<dynamic> _onNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onStopRequested':
        // [stop] 的 finally 已包含停原生服务；未在录音（StateError）或
        // 落库失败时同样会停服，返回 false 供原生侧记录兜底行为
        try {
          await stop();
          return true;
        } on StateError {
          return false;
        } catch (error) {
          debugPrint('睡眠录音收尾失败: $error');
          return false;
        }
      case 'onOpenAppRequested':
        onOpenRecordPage?.call();
        return true;
      default:
        throw MissingPluginException(call.method);
    }
  }

  /// 启动 mic 型前台服务并开始每秒上报已录时长。
  /// 前台服务启动失败不中断录音：仅失去锁屏保活与媒体卡片。
  Future<void> _startNativeForeground(SleepRecord record) async {
    if (!_isAndroid) return;
    try {
      await _nativeChannel.invokeMethod('startService');
      // 等待期间录音已被停止（如立刻点停止）：原生服务已收停，不再开上报
      if (!_manager.isRecording) return;
      final startedAtMs = record.startedAt;
      _elapsedReportTimer?.cancel();
      _elapsedReportTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        final elapsedMs = DateTime.now().millisecondsSinceEpoch - startedAtMs;
        final elapsedSeconds = elapsedMs > 0 ? elapsedMs ~/ 1000 : 0;
        unawaited(_reportElapsed(elapsedSeconds));
      });
    } catch (error) {
      debugPrint('睡眠录音前台服务启动失败: $error');
    }
  }

  Future<void> _reportElapsed(int elapsedSeconds) async {
    try {
      await _nativeChannel.invokeMethod('updateElapsed', {
        'elapsedSeconds': elapsedSeconds,
      });
    } catch (_) {
      // 前台服务已被系统终止等场景：跳过本次上报，不打扰录音
    }
  }

  Future<void> _stopNativeForeground() async {
    if (!_isAndroid) return;
    try {
      await _nativeChannel.invokeMethod('stopService');
    } catch (error) {
      debugPrint('睡眠录音前台服务停止失败: $error');
    }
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
    _elapsedReportTimer?.cancel();
    unawaited(_gateway.dispose());
    super.dispose();
  }
}
