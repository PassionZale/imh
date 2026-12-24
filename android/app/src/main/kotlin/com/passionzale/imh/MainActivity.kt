package com.passionzale.imh

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        SleepRecordMethodChannel.configure(
            applicationContext,
            flutterEngine.dartExecutor.binaryMessenger,
        )
        // 冷启动时 Dart 尚未就绪：点常驻通知进入的导航请求先挂起，由 Dart 就绪后拉取
        SleepRecordMethodChannel.onLaunchIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // 热启动时 Dart 桥已就绪：直接通知 Dart 导航到睡眠录音页面
        SleepRecordMethodChannel.onNewIntent(intent)
    }
}
