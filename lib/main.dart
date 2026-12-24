import 'dart:async';

import 'package:flutter/material.dart';
import 'package:zero_inspector_kit/zero_inspector_kit.dart';
import 'package:imh/services/current_user_service.dart';
import 'package:imh/services/llm_service.dart';
import 'package:imh/services/notification_service.dart';
import 'package:imh/services/sleep_audio/sleep_audio_service.dart';
import 'package:imh/services/theme_service.dart';
import 'package:imh/services/version_update_service.dart';
import 'package:imh/theme/app_page_route.dart';
import 'package:imh/theme/app_theme.dart';
import 'package:imh/pages/create_user_page.dart';
import 'package:imh/pages/index_page.dart';
import 'package:imh/pages/settings/sleep_audio/sleep_record_list_page.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CurrentUserService.instance.init();
  await LlmService.instance.init();
  await ThemeService.instance.init();
  await VersionUpdateService.instance.init();

  // 初始化通知服务
  NotificationService.instance.initForegroundTask();
  await NotificationService.instance.init();

  // 开发调试控制台：debug 构建启用悬浮按钮，release 构建自动禁用
  ZeroInspectorKit.runAppWithInspector(const MyApp());

  // App 启动后：若通知开关开启则启动服务并推送数据
  if (NotificationService.instance.enabled) {
    await NotificationService.instance.startService();
    await NotificationService.instance.pushCurrentStatus();
  }

  // 睡眠录音启动收尾：收尾上次异常退出的残留会话并清理孤儿音频目录。
  // 异步执行不阻塞启动；失败仅记日志，不影响 App 其他功能。
  unawaited(SleepAudioService.instance.recoverOnStartup());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  bool _sleepRecordPageOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 原生常驻通知/锁屏卡片桥：点通知回到睡眠录音页面
    SleepAudioService.instance.bindNativeBridge(
      onOpenRecordPage: _openSleepRecordPage,
    );
  }

  /// 点常驻通知（或锁屏卡片）回到睡眠录音页面
  void _openSleepRecordPage() {
    if (CurrentUserService.instance.currentUser == null) return;
    final navigator = _navigatorKey.currentState;
    if (navigator == null || _sleepRecordPageOpen) return;
    _sleepRecordPageOpen = true;
    navigator
        .push(AppPageRoute(builder: (_) => const SleepRecordListPage()))
        .whenComplete(() => _sleepRecordPageOpen = false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    // App 生命周期结束（进程销毁）时释放睡眠录音底层资源
    if (state == AppLifecycleState.detached) {
      SleepAudioService.instance.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ThemeService.instance,
      builder: (context, _) {
        return MaterialApp(
          title: 'IMH',
          navigatorKey: _navigatorKey,
          navigatorObservers: [InspectorRouteObserver()],
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeService.instance.themeMode,
          home: ListenableBuilder(
            listenable: CurrentUserService.instance,
            builder: (context, child) {
              return AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: CurrentUserService.instance.currentUser == null
                    ? const CreateUserPage(key: ValueKey('create'))
                    : const IndexPage(key: ValueKey('home')),
              );
            },
          ),
        );
      },
    );
  }
}
