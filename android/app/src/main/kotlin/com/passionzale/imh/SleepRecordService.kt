package com.passionzale.imh

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import android.os.IBinder
import android.support.v4.media.MediaMetadataCompat
import android.support.v4.media.session.MediaSessionCompat
import android.support.v4.media.session.PlaybackStateCompat
import androidx.core.app.NotificationCompat
import androidx.media.app.NotificationCompat.MediaStyle
import java.util.Locale

/**
 * 睡眠录音前台服务（foregroundServiceType="microphone"）。
 *
 * 职责仅两项，不访问麦克风：
 * 1. 以 mic 型前台服务保活进程，锁屏息屏后录音持续不中断
 * 2. 承载 MediaStyle 常驻通知与锁屏媒体卡片（标题「睡眠录音中」、
 *    已录时长实时刷新、控制键经 MediaSession 回调走「停止」链路）
 *
 * 录音本体在 Flutter 层（record 包）。与 Dart 侧经
 * [SleepRecordMethodChannel] 双向通信：Dart 启动/停止本服务并每秒
 * 上报已录时长；通知/锁屏卡片的「停止」回传 Dart 完整收尾。
 */
class SleepRecordService : Service() {

    private var mediaSession: MediaSessionCompat? = null

    private var cachedAppIconBitmap: Bitmap? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                ensureNotificationChannel()
                createMediaSession()
                updatePlaybackState(elapsedSeconds = 0)
                // startForeground 须在 startForegroundService 后尽快调用（ANR 窗口）；
                // 显式声明 microphone 类型，规避 Android 14+ 的 while-in-use 检查失败
                startForegroundCompat(buildNotification(elapsedSeconds = 0))
            }
            ACTION_UPDATE -> {
                val elapsedSeconds = intent.getIntExtra(EXTRA_ELAPSED_SECONDS, 0)
                    .coerceAtLeast(0)
                updatePlaybackState(elapsedSeconds)
                notificationManager().notify(NOTIFICATION_ID, buildNotification(elapsedSeconds))
            }
            ACTION_REQUEST_STOP -> {
                // 通知/锁屏卡片「停止」：交由 Dart 侧完整收尾（落库），
                // 之后 Dart 经 [stop] 停本服务；Dart 无应答时兜底停服避免通知失真
                SleepRecordMethodChannel.notifyStopRequested { stopSelfAndCleanUp() }
            }
            else -> {
                // Dart 显式停止或无 action 的系统重建：无录音上下文，直接停止
                stopSelfAndCleanUp()
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        mediaSession?.release()
        mediaSession = null
        super.onDestroy()
    }

    /** 创建锁屏媒体卡片所用的 MediaSession；本场景无真实播放，仅承载状态与元数据 */
    private fun createMediaSession() {
        if (mediaSession != null) return
        mediaSession = MediaSessionCompat(this, SESSION_TAG).apply {
            // 锁屏媒体卡片（Android 13+ 由系统按 PlaybackState actions 渲染）的
            // 控制键点击经回调回到与常驻通知一致的停止链路
            setCallback(
                object : MediaSessionCompat.Callback() {
                    override fun onStop() = requestStopFromCard()
                    override fun onPause() = requestStopFromCard()
                    override fun onPlay() = Unit // 已在录音，无「播放」语义
                },
            )
            isActive = true
        }
    }

    private fun requestStopFromCard() {
        SleepRecordMethodChannel.notifyStopRequested { stopSelfAndCleanUp() }
    }

    /**
     * 刷新媒体会话状态。
     *
     * - speed 固定 0f：已录时长由 Dart 每秒上报推进（position 真实更新），
     *   避免 ROM 对「播放中 + 1x」渲染封面旋转等播放歧义动画
     * - 不设 duration：录音没有预设总长，置空可避免系统渲染假的满刻度
     * - 封面填 App 图标：无封面时部分 ROM 折叠态回退渲染、展开态直接丢失
     * - actions 带 PLAY_PAUSE：部分 ROM 对只含 ACTION_STOP 的会话不渲染任何控制键
     */
    private fun updatePlaybackState(elapsedSeconds: Int) {
        val session = mediaSession ?: return
        session.setPlaybackState(
            PlaybackStateCompat.Builder()
                .setActions(
                    PlaybackStateCompat.ACTION_STOP or PlaybackStateCompat.ACTION_PLAY_PAUSE,
                )
                .setState(PlaybackStateCompat.STATE_PLAYING, elapsedSeconds * 1000L, 0f)
                .build(),
        )
        session.setMetadata(
            MediaMetadataCompat.Builder()
                .putString(
                    MediaMetadataCompat.METADATA_KEY_TITLE,
                    getString(R.string.sleep_record_notification_title),
                )
                .putString(
                    MediaMetadataCompat.METADATA_KEY_ARTIST,
                    getString(R.string.sleep_record_elapsed, formatElapsed(elapsedSeconds)),
                )
                .putBitmap(MediaMetadataCompat.METADATA_KEY_ALBUM_ART, appIconBitmap())
                .build(),
        )
    }

    /** App 启动图标转 bitmap 作为媒体封面（解码一次后复用） */
    private fun appIconBitmap(): Bitmap {
        cachedAppIconBitmap?.let { return it }
        val drawable = getDrawable(R.mipmap.ic_launcher)
        if (drawable == null) {
            return Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
        }
        val width = drawable.intrinsicWidth.coerceAtLeast(1)
        val height = drawable.intrinsicHeight.coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        drawable.setBounds(0, 0, width, height)
        drawable.draw(Canvas(bitmap))
        cachedAppIconBitmap = bitmap
        return bitmap
    }

    private fun buildNotification(elapsedSeconds: Int): Notification {
        val openPagePendingIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java)
                .putExtra(EXTRA_OPEN_RECORD_PAGE, true)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stopPendingIntent = PendingIntent.getService(
            this,
            0,
            Intent(this, SleepRecordService::class.java).setAction(ACTION_REQUEST_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(getString(R.string.sleep_record_notification_title))
            .setContentText(getString(R.string.sleep_record_elapsed, formatElapsed(elapsedSeconds)))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openPagePendingIntent)
            .addAction(
                NotificationCompat.Action.Builder(
                    /* icon = */ 0,
                    getString(R.string.sleep_record_stop),
                    stopPendingIntent,
                ).build(),
            )
            .setStyle(
                MediaStyle()
                    .setMediaSession(mediaSession?.sessionToken)
                    .setShowActionsInCompactView(0),
            )
            .build()
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = notificationManager()
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                getString(R.string.sleep_record_channel_name),
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = getString(R.string.sleep_record_channel_desc)
            },
        )
    }

    private fun startForegroundCompat(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
            )
        } else {
            @Suppress("DEPRECATION")
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun stopSelfAndCleanUp() {
        mediaSession?.isActive = false
        mediaSession?.release()
        mediaSession = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    private fun notificationManager(): NotificationManager {
        return getSystemService(NOTIFICATION_SERVICE) as NotificationManager
    }

    /** 已录时长格式：H:MM:SS（与 Flutter 侧展示一致） */
    private fun formatElapsed(totalSeconds: Int): String {
        val hours = totalSeconds / 3600
        val minutes = (totalSeconds % 3600) / 60
        val seconds = totalSeconds % 60
        return String.format(Locale.US, "%d:%02d:%02d", hours, minutes, seconds)
    }

    companion object {
        private const val CHANNEL_ID = "imh_sleep_record"
        // 与现有常驻签到通知 serviceId=256 错开
        private const val NOTIFICATION_ID = 257
        private const val SESSION_TAG = "sleep_record"

        private const val ACTION_START = "com.passionzale.imh.sleep_record.START"
        private const val ACTION_UPDATE = "com.passionzale.imh.sleep_record.UPDATE"
        private const val ACTION_REQUEST_STOP = "com.passionzale.imh.sleep_record.REQUEST_STOP"
        private const val ACTION_STOP = "com.passionzale.imh.sleep_record.STOP"

        private const val EXTRA_ELAPSED_SECONDS = "elapsedSeconds"
        const val EXTRA_OPEN_RECORD_PAGE = "openRecordPage"

        /** Dart 侧在 RECORD_AUDIO 已授权、应用前台时调用：启动前台服务 */
        fun start(context: Context) {
            val intent = Intent(context, SleepRecordService::class.java).setAction(ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        /** Dart 侧每秒上报已录时长：服务运行中经 startService 投递，刷新进度 */
        fun updateElapsed(context: Context, elapsedSeconds: Int) {
            val intent = Intent(context, SleepRecordService::class.java)
                .setAction(ACTION_UPDATE)
                .putExtra(EXTRA_ELAPSED_SECONDS, elapsedSeconds)
            context.startService(intent)
        }

        /** Dart 侧录音收尾（落库）完成后调用：停前台服务并移除通知 */
        fun stop(context: Context) {
            val intent = Intent(context, SleepRecordService::class.java).setAction(ACTION_STOP)
            context.startService(intent)
        }
    }
}
