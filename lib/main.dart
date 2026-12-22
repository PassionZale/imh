import 'package:flutter/material.dart';
import 'package:zero_inspector_kit/zero_inspector_kit.dart';
import 'package:imh/services/current_user_service.dart';
import 'package:imh/services/llm_service.dart';
import 'package:imh/services/notification_service.dart';
import 'package:imh/services/theme_service.dart';
import 'package:imh/services/version_update_service.dart';
import 'package:imh/theme/app_theme.dart';
import 'package:imh/pages/create_user_page.dart';
import 'package:imh/pages/index_page.dart';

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
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ThemeService.instance,
      builder: (context, _) {
        return MaterialApp(
          title: 'IMH',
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
