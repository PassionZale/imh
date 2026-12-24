package com.passionzale.imh

import android.content.Context
import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Dart 侧与原生 [SleepRecordService] 之间的 method channel。
 *
 * Dart → 原生：
 * - startService        启动 mic 型前台服务（RECORD_AUDIO 已授权后由 Dart 调用）
 * - updateElapsed       每秒上报已录时长（参数 elapsedSeconds），刷新通知与锁屏卡片进度
 * - stopService         录音收尾（落库）完成后停前台服务
 * - consumeOpenRequest  拉取冷启动时点常驻通知进入 App 的「回到录音页面」待处理请求
 *
 * 原生 → Dart：
 * - onStopRequested     通知/锁屏卡片「停止」→ Dart 完整收尾后回发 stopService
 * - onOpenAppRequested  热启动时点常驻通知 → Dart 导航到睡眠录音页面
 */
object SleepRecordMethodChannel {

    private const val CHANNEL_NAME = "imh/sleep_record"

    @Volatile
    private var channel: MethodChannel? = null

    @Volatile
    private var appContext: Context? = null

    /** 冷启动时点常驻通知进入 App：Dart 尚未就绪，先挂起待其拉取 */
    @Volatile
    private var pendingOpenRecordPage = false

    /** 在 MainActivity.configureFlutterEngine 中调用一次 */
    fun configure(context: Context, messenger: BinaryMessenger) {
        appContext = context.applicationContext
        val methodChannel = MethodChannel(messenger, CHANNEL_NAME)
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeOpenRequest" -> {
                    result.success(pendingOpenRecordPage)
                    pendingOpenRecordPage = false
                }
                "startService" -> {
                    SleepRecordService.start(applicationContext())
                    result.success(null)
                }
                "updateElapsed" -> {
                    val elapsedSeconds = call.argument<Int>("elapsedSeconds") ?: 0
                    SleepRecordService.updateElapsed(applicationContext(), elapsedSeconds)
                    result.success(null)
                }
                "stopService" -> {
                    SleepRecordService.stop(applicationContext())
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        channel = methodChannel
    }

    /** Activity 冷启动（onCreate 的 intent）：记录点通知进入的导航待处理请求 */
    fun onLaunchIntent(intent: Intent?) {
        if (isSleepRecordOpenIntent(intent)) {
            pendingOpenRecordPage = true
        }
    }

    /** Activity 热启动（singleTop onNewIntent）：直接通知 Dart 导航到录音页面 */
    fun onNewIntent(intent: Intent?) {
        if (isSleepRecordOpenIntent(intent)) {
            invokeDart("onOpenAppRequested")
        }
    }

    /**
     * 通知/锁屏卡片「停止」：请求 Dart 侧完整收尾。
     * [onSettled] 不区分 Dart 应答值：success/error/notImplemented
     * （含通道未初始化、引擎不可用等无应答场景）都无条件回调，
     * 由调用方兜底停服，避免 Dart 收尾失败或无响应时通知与实际状态失真。
     */
    fun notifyStopRequested(onSettled: () -> Unit) {
        val methodChannel = channel
        if (methodChannel == null) {
            onSettled()
            return
        }
        methodChannel.invokeMethod(
            "onStopRequested",
            null,
            object : MethodChannel.Result {
                override fun success(result: Any?) = onSettled()
                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) =
                    onSettled()
                override fun notImplemented() = onSettled()
            },
        )
    }

    private fun invokeDart(method: String) {
        channel?.invokeMethod(
            method,
            null,
            object : MethodChannel.Result {
                override fun success(result: Any?) {}
                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {}
                override fun notImplemented() {}
            },
        )
    }

    private fun isSleepRecordOpenIntent(intent: Intent?): Boolean {
        return intent?.getBooleanExtra(SleepRecordService.EXTRA_OPEN_RECORD_PAGE, false) == true
    }

    private fun applicationContext(): Context {
        return appContext ?: throw IllegalStateException("SleepRecordMethodChannel 尚未初始化")
    }
}
