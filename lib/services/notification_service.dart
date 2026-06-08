import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:imh/repositories/check_in_task_repository.dart';
import 'package:imh/repositories/check_in_record_repository.dart';

/// 通知服务：管理 Android 前台服务常驻通知
///
/// 使用 flutter_foreground_task 实现，在通知栏常驻一条通知
/// 展示当日签到任务的完成状态。
class NotificationService extends ChangeNotifier {
  NotificationService._internal();
  static final NotificationService instance = NotificationService._internal();

  static const _keyEnabled = 'notification_enabled';

  bool _enabled = false;
  bool get enabled => _enabled;

  /// 初始化：从 SharedPreferences 读取开关状态
  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_keyEnabled) ?? false;
  }

  /// 设置开关状态并持久化
  Future<void> setEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyEnabled, value);
    _enabled = value;
    notifyListeners();
  }

  /// 初始化 flutter_foreground_task 配置
  void initForegroundTask() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'imh_persistent_notification',
        channelName: '签到状态通知',
        channelDescription: '常驻通知，展示当日签到任务的完成状态',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        onlyAlertOnce: true,
        showBadge: false,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: true,
        autoRunOnMyPackageReplaced: true,
      ),
    );
  }

  /// 启动前台服务
  Future<void> startService() async {
    final result = await FlutterForegroundTask.startService(
      serviceId: 256,
      notificationTitle: 'IMH 正在运行',
      notificationText: '',
      callback: startCallback,
    );
    switch (result) {
      case ServiceRequestSuccess():
        break;
      case ServiceRequestFailure(:final error):
        debugPrint('Failed to start foreground service: $error');
    }
  }

  /// 停止前台服务
  Future<void> stopService() async {
    final result = await FlutterForegroundTask.stopService();
    switch (result) {
      case ServiceRequestSuccess():
        break;
      case ServiceRequestFailure(:final error):
        debugPrint('Failed to stop foreground service: $error');
    }
  }

  /// 更新通知内容
  ///
  /// 直接从主 isolate 调用 updateService() 更新通知，
  /// 走原生 Android 路径，绕过后台 isolate 的 MethodChannel 限制。
  Future<void> pushNotificationData({
    required String title,
    required String content,
  }) async {
    if (!_enabled) return;

    final result = await FlutterForegroundTask.updateService(
      notificationTitle: title,
      notificationText: content,
    );
    switch (result) {
      case ServiceRequestSuccess():
        break;
      case ServiceRequestFailure(:final error):
        debugPrint('Failed to update notification: $error');
    }
  }

  /// 查询当日签到任务状态并推送通知
  ///
  /// 业务逻辑：
  /// - 有未完成任务 → 标题"今日未签到"，内容为任务名以"/"分隔
  /// - 全部完成 → 标题"今日已签到"，内容为空
  /// - 无任何任务 → 标题"暂无签到任务"，内容为空
  Future<void> pushCurrentStatus() async {
    if (!_enabled) return;

    final taskRepo = CheckInTaskRepository();
    final recordRepo = CheckInRecordRepository();

    final now = DateTime.now();
    final today =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';

    // 查询所有已启用的任务
    final tasks = await taskRepo.getEnabled();
    if (tasks.isEmpty) {
      await pushNotificationData(title: '暂无签到任务', content: '');
      return;
    }

    // 查询今日打卡记录
    final todayRecords = await recordRepo.getByDate(today);

    // 找出未完成的任务
    final incompleteTasks = <String>[];
    for (final task in tasks) {
      if (task.id == null) continue;
      final taskRecords =
          todayRecords.where((r) => r.taskId == task.id).length;
      if (taskRecords < task.frequency) {
        incompleteTasks.add(task.title);
      }
    }

    if (incompleteTasks.isEmpty) {
      await pushNotificationData(title: '今日已签到', content: '');
    } else {
      await pushNotificationData(
        title: '今日未签到',
        content: incompleteTasks.join('/'),
      );
    }
  }
}

/// 后台 TaskHandler 的 startCallback
/// 必须是顶级函数或静态函数，且标注 @pragma('vm:entry-point')
@pragma('vm:entry-point')
void startCallback() {
  FlutterForegroundTask.setTaskHandler(_NotificationTaskHandler());
}

/// 后台 isolate 的 TaskHandler
///
/// 通知内容由主 isolate 通过 FlutterForegroundTask.updateService() 直接更新，
/// 后台 isolate 仅负责生命周期管理和通知点击跳转。
class _NotificationTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    // 服务启动时显示占位文本，主 isolate 会立即通过 updateService 更新
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    // 不需要定时任务，空实现
  }

  @override
  void onReceiveData(Object data) {
    // 通知内容由主 isolate 直接通过 updateService() 更新，无需通过后台 isolate
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    // 服务被销毁时的清理
  }

  @override
  void onNotificationPressed() {
    // 点击通知时打开 App 首页
    FlutterForegroundTask.launchApp('/');
  }
}
