package com.nl8526.autonitor

import android.app.Activity
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.ContextCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

object ScheduledSyncAlarm {
    const val CHANNEL = "com.nl8526.autonitor/scheduled_sync"
    const val WORKER_CHANNEL = "com.nl8526.autonitor/scheduled_sync_worker"
    const val ACTION_SCHEDULED_SYNC = "com.nl8526.autonitor.ACTION_SCHEDULED_SYNC"
    private const val PREFS_NAME = "autonitor_schedule"
    private const val KEY_NEXT_TRIGGER = "next_trigger_at_ms"
    private const val REQUEST_CODE = 48201

    private fun pendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, ScheduledSyncReceiver::class.java).apply {
            action = ACTION_SCHEDULED_SYNC
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getBroadcast(context, REQUEST_CODE, intent, flags)
    }

    fun schedule(context: Context, triggerAtMs: Long) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putLong(KEY_NEXT_TRIGGER, triggerAtMs).apply()
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pi = pendingIntent(context)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms()) {
            am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pi)
        } else {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pi)
        }
    }

    fun cancel(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().remove(KEY_NEXT_TRIGGER).apply()
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        am.cancel(pendingIntent(context))
    }

    fun rescheduleIfPending(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val triggerAt = prefs.getLong(KEY_NEXT_TRIGGER, 0L)
        if (triggerAt <= 0L) return
        val now = System.currentTimeMillis()
        schedule(context, if (triggerAt > now) triggerAt else now + 15_000L)
    }

    fun isIgnoringBatteryOptimizations(context: Context): Boolean {
        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        return pm.isIgnoringBatteryOptimizations(context.packageName)
    }

    fun requestIgnoreBatteryOptimizations(activity: Activity) {
        try {
            val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                data = Uri.parse("package:${activity.packageName}")
            }
            activity.startActivity(intent)
        } catch (_: Exception) {
            try {
                activity.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            } catch (_: Exception) {
            }
        }
    }

    fun canScheduleExactAlarms(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        return am.canScheduleExactAlarms()
    }

    fun requestExactAlarmPermission(activity: Activity) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                val intent = Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM).apply {
                    data = Uri.parse("package:${activity.packageName}")
                }
                activity.startActivity(intent)
            } catch (_: Exception) {
            }
        }
    }

    fun handleMethodCall(
        context: Context,
        activity: Activity?,
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "scheduleNext" -> {
                val triggerAtMs = call.argument<Number>("triggerAtMs")?.toLong()
                if (triggerAtMs == null || triggerAtMs <= 0L) {
                    result.error("invalid_args", "triggerAtMs is required", null)
                    return
                }
                schedule(context, triggerAtMs)
                result.success(true)
            }
            "cancelSchedule" -> {
                cancel(context)
                result.success(true)
            }
            "isIgnoringBatteryOptimizations" -> {
                result.success(isIgnoringBatteryOptimizations(context))
            }
            "requestIgnoreBatteryOptimizations" -> {
                if (activity != null) {
                    requestIgnoreBatteryOptimizations(activity)
                }
                result.success(true)
            }
            "canScheduleExactAlarms" -> {
                result.success(canScheduleExactAlarms(context))
            }
            "requestExactAlarmPermission" -> {
                if (activity != null) {
                    requestExactAlarmPermission(activity)
                }
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }
}

class ScheduledSyncReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            -> ScheduledSyncAlarm.rescheduleIfPending(context)
            ScheduledSyncAlarm.ACTION_SCHEDULED_SYNC -> {
                val serviceIntent = Intent(context, ScheduledSyncService::class.java)
                ContextCompat.startForegroundService(context, serviceIntent)
            }
        }
    }
}

class ScheduledSyncService : Service() {
    companion object {
        private const val CHANNEL_ID = "autonitor_scheduled_sync"
        private const val NOTIFICATION_ID = 48202
        private const val MAX_RUNTIME_MS = 20 * 60 * 1000L
    }

    private var engine: FlutterEngine? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var stopped = false
    private val timeoutRunnable = Runnable { finishAndStop() }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startAsForeground()
        if (engine != null) {
            return START_NOT_STICKY
        }
        acquireWakeLock()
        mainHandler.postDelayed(timeoutRunnable, MAX_RUNTIME_MS)
        mainHandler.post { startHeadlessEngine() }
        return START_NOT_STICKY
    }

    private fun startAsForeground() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Scheduled Sync",
            NotificationManager.IMPORTANCE_LOW,
        )
        nm.createNotificationChannel(channel)
        val iconRes = resources.getIdentifier("ic_stat_icon_nobg", "drawable", packageName)
            .takeIf { it != 0 } ?: android.R.drawable.stat_notify_sync
        val notification = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Autonitor")
            .setContentText("Running scheduled sync...")
            .setSmallIcon(iconRes)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun acquireWakeLock() {
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "autonitor:scheduled_sync").apply {
            setReferenceCounted(false)
            acquire(MAX_RUNTIME_MS)
        }
    }

    private fun startHeadlessEngine() {
        if (stopped) return
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            if (!loader.initialized()) {
                loader.startInitialization(applicationContext)
                loader.ensureInitializationComplete(applicationContext, null)
            }
            val flutterEngine = FlutterEngine(applicationContext)
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ScheduledSyncAlarm.CHANNEL)
                .setMethodCallHandler { call, result ->
                    ScheduledSyncAlarm.handleMethodCall(applicationContext, null, call, result)
                }
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ScheduledSyncAlarm.WORKER_CHANNEL)
                .setMethodCallHandler { call, result ->
                    if (call.method == "done") {
                        result.success(true)
                        finishAndStop()
                    } else {
                        result.notImplemented()
                    }
                }
            val entrypoint = DartExecutor.DartEntrypoint(
                loader.findAppBundlePath(),
                "scheduledSyncMain",
            )
            engine = flutterEngine
            flutterEngine.dartExecutor.executeDartEntrypoint(entrypoint)
        } catch (_: Exception) {
            finishAndStop()
        }
    }

    private fun finishAndStop() {
        if (stopped) return
        stopped = true
        mainHandler.removeCallbacks(timeoutRunnable)
        try {
            engine?.destroy()
        } catch (_: Exception) {
        }
        engine = null
        try {
            wakeLock?.takeIf { it.isHeld }?.release()
        } catch (_: Exception) {
        }
        wakeLock = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        finishAndStop()
        super.onDestroy()
    }
}
