package com.spotnik.ephemeron

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.util.Log
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Registers ephemeron/alarms channel. Only entry point for OS scheduling. */
class AlarmPlugin(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "ephemeron/alarms"
        const val EXTRA_REQUEST_CODE = "requestCode"
        const val EXTRA_TITLE = "title"
        const val EXTRA_PRESET = "preset"
        const val EXTRA_BODY = "body"
        const val EXTRA_KIND = "kind"
        const val EXTRA_FULL_SCREEN = "fullScreen"
        const val EXTRA_SOURCE_TYPE = "sourceType"
        const val EXTRA_SOURCE_ID = "sourceId"
        const val EXTRA_PHASE = "phase"
        const val EXTRA_FIRE_AT_UTC = "fireAtUtcMs"

        /** Delivery later than this after the intended time is stale. */
        const val STALE_GRACE_MS = 2 * 60 * 1000L

        fun normalizePreset(raw: String): String {
            return when (raw) {
                "notification", "full_short", "full_long" -> raw
                "light", "habit", "focus" -> "notification"
                "medium", "strong" -> "full_short"
                "constant" -> "full_long"
                else -> "notification"
            }
        }

        fun usesFullScreen(preset: String): Boolean =
            normalizePreset(preset) != "notification"

        /** Android 14+ can deny full-screen intents at the app level. */
        fun canUseFullScreenIntent(context: Context): Boolean {
            if (Build.VERSION.SDK_INT < 34) return true
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            return nm.canUseFullScreenIntent()
        }

        fun notificationsEnabled(context: Context): Boolean =
            NotificationManagerCompat.from(context).areNotificationsEnabled()

        private val registeredEngines =
            java.util.Collections.newSetFromMap(
                java.util.WeakHashMap<FlutterEngine, Boolean>()
            )

        @Synchronized
        fun registerWith(engine: FlutterEngine, context: Context) {
            // Both the app-local hook plugin (all engines, including headless
            // background isolates) and MainActivity may call this; register the
            // channel only once per engine.
            if (!registeredEngines.add(engine)) return
            val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            channel.setMethodCallHandler(AlarmPlugin(context))
        }

        fun baseSourceId(sourceId: String): String {
            val at = sourceId.indexOf('@')
            if (at >= 0) return sourceId.substring(0, at)
            val hash = sourceId.indexOf('#')
            return if (hash >= 0) sourceId.substring(0, hash) else sourceId
        }

        fun notifyChannels(context: Context) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val presets = listOf(
                "notification", "full_short", "full_long",
                "light", "medium", "strong", "constant", "habit", "focus"
            )
            for (p in presets) {
                val norm = normalizePreset(p)
                val importance = when (norm) {
                    "notification" -> NotificationManager.IMPORTANCE_DEFAULT
                    else -> NotificationManager.IMPORTANCE_HIGH
                }
                val channel = NotificationChannel("alarm_$p", "Alarm $p", importance).apply {
                    if (norm == "full_long") {
                        lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
                        enableVibration(true)
                        vibrationPattern = longArrayOf(0, 500, 250, 500, 250, 1000)
                    } else if (norm == "full_short") {
                        lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
                    }
                    // Best effort: when the user granted notification policy
                    // access, let alarm notifications bypass Do Not Disturb too.
                    if (norm != "notification" && nm.isNotificationPolicyAccessGranted) {
                        try {
                            setBypassDnd(true)
                        } catch (_: SecurityException) {
                        }
                    }
                }
                nm.createNotificationChannel(channel)
            }
            nm.createNotificationChannel(
                NotificationChannel(
                    "focus_ongoing", "Focus timer",
                    NotificationManager.IMPORTANCE_LOW,
                )
            )
        }

        internal fun putAlarmExtras(
            intent: Intent,
            requestCode: Int,
            title: String,
            preset: String,
            body: String = "",
            kind: String = "alarm",
            fullScreen: Boolean = true,
            sourceType: String = "",
            sourceId: String = "",
            phase: String? = null,
            fireAtUtcMs: Long? = null,
        ) {
            intent.putExtra(EXTRA_REQUEST_CODE, requestCode)
            intent.putExtra(EXTRA_TITLE, title)
            intent.putExtra(EXTRA_PRESET, preset)
            intent.putExtra(EXTRA_BODY, body)
            intent.putExtra(EXTRA_KIND, kind)
            intent.putExtra(EXTRA_FULL_SCREEN, fullScreen)
            intent.putExtra(EXTRA_SOURCE_TYPE, sourceType)
            intent.putExtra(EXTRA_SOURCE_ID, sourceId)
            if (phase != null) intent.putExtra(EXTRA_PHASE, phase)
            if (fireAtUtcMs != null) intent.putExtra(EXTRA_FIRE_AT_UTC, fireAtUtcMs)
        }

        /**
         * Cancels OS registration, notification, active ring and mirrored DB
         * state for [requestCode]. Callable without a Flutter engine so native
         * receivers and background engines never depend on Dart registration.
         */
        fun cancelByRequestCode(context: Context, requestCode: Int): Boolean {
            return try {
                val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
                val intent = PendingIntent.getBroadcast(
                    context, requestCode, Intent(context, AlarmReceiver::class.java),
                    PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
                )
                if (intent != null) am.cancel(intent)
                val showIntent = PendingIntent.getActivity(
                    context, requestCode, Intent(context, MainActivity::class.java),
                    PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
                )
                if (showIntent != null) am.cancel(showIntent)
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.cancel(requestCode)
                AlarmRingService.stop(context, requestCode)
                AlarmStore.markState(context, requestCode, "cancelled")
                true
            } catch (e: Exception) {
                Log.w("EphemeronAlarm", "cancelByRequestCode failed: " + e.javaClass.simpleName)
                false
            }
        }

        /** Registers one PendingIntent with exact-permission-safe fallbacks. */
        internal fun scheduleAlarmManager(
            am: AlarmManager,
            context: Context,
            requestCode: Int,
            triggerAt: Long,
            useClock: Boolean,
            intent: PendingIntent,
            title: String,
            sourceType: String,
            sourceId: String,
            kind: String,
            phase: String?,
            fireAtUtcMs: Long,
        ) {
            if (useClock) {
                val showIntent = PendingIntent.getActivity(
                    context, requestCode,
                    Intent(context, MainActivity::class.java).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                        putExtra("ring", true)
                        putExtra(EXTRA_REQUEST_CODE, requestCode)
                        putExtra(EXTRA_TITLE, title)
                        putExtra(EXTRA_SOURCE_TYPE, sourceType)
                        putExtra(EXTRA_SOURCE_ID, sourceId)
                        putExtra(EXTRA_KIND, kind)
                        if (phase != null) putExtra(EXTRA_PHASE, phase)
                        putExtra(EXTRA_FIRE_AT_UTC, fireAtUtcMs)
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                try {
                    am.setAlarmClock(AlarmManager.AlarmClockInfo(triggerAt, showIntent), intent)
                } catch (_: SecurityException) {
                    // Fallback keeps the alarm alive if exact permission was revoked.
                    am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, intent)
                }
            } else {
                try {
                    am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, intent)
                } catch (_: SecurityException) {
                    am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, intent)
                }
            }
        }

        private fun isNumericGoalHabit(context: Context, sourceType: String, sourceId: String): Boolean {
            if (sourceType != "habit" && sourceType != "habit_reminder") return false
            val base = baseSourceId(sourceId)
            if (base.isEmpty()) return false
            return AlarmStore.habitGoalAmount(context, base) > 0.0
        }

        fun buildNotification(
            context: Context,
            requestCode: Int,
            title: String,
            preset: String,
            body: String = "",
            kind: String = "alarm",
            fullScreen: Boolean = true,
            sourceType: String = "",
            sourceId: String = "",
            phase: String? = null,
            fireAtUtcMs: Long? = null,
        ): android.app.Notification {
            val norm = normalizePreset(preset)
            val contentIntent = PendingIntent.getActivity(
                context, requestCode,
                Intent(context, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    putExtra("ring", true)
                    putExtra(EXTRA_REQUEST_CODE, requestCode)
                    putExtra(EXTRA_TITLE, title)
                    putExtra(EXTRA_SOURCE_TYPE, sourceType)
                    putExtra(EXTRA_SOURCE_ID, sourceId)
                    putExtra(EXTRA_KIND, kind)
                    if (phase != null) putExtra(EXTRA_PHASE, phase)
                    if (fireAtUtcMs != null) putExtra(EXTRA_FIRE_AT_UTC, fireAtUtcMs)
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            fun broadcastAction(action: String, codeOffset: Int): PendingIntent {
                return PendingIntent.getBroadcast(
                    context, requestCode + codeOffset,
                    Intent(context, AlarmActionReceiver::class.java).apply {
                        this.action = action
                        putAlarmExtras(this, requestCode, title, preset, body, kind, fullScreen, sourceType, sourceId, phase, fireAtUtcMs)
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            }

            fun activityAction(action: String, codeOffset: Int): PendingIntent {
                return PendingIntent.getActivity(
                    context, requestCode + codeOffset,
                    Intent(context, MainActivity::class.java).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                        putExtra("alarm_action", action)
                        putAlarmExtras(this, requestCode, title, preset, body, kind, fullScreen, sourceType, sourceId, phase, fireAtUtcMs)
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            }

            val snoozeIntent = broadcastAction(AlarmActionReceiver.ACTION_SNOOZE, 0)
            val dismissIntent = broadcastAction(AlarmActionReceiver.ACTION_DISMISS, 700000)
            val doneBroadcast = broadcastAction(AlarmActionReceiver.ACTION_DONE, 500000)
            val isReminder = kind == "reminder"
            val wantFullScreen = !isReminder && fullScreen && usesFullScreen(norm)
            val defaults = when {
                isReminder || norm == "notification" -> NotificationCompat.DEFAULT_SOUND
                else -> NotificationCompat.DEFAULT_VIBRATE
            }
            val text = when {
                body.isNotEmpty() -> body
                isReminder -> "Reminder"
                norm == "full_long" -> "Alarm - long sound"
                norm == "full_short" -> "Alarm"
                else -> "Notification"
            }
            val builder = NotificationCompat.Builder(context, "alarm_$norm")
                .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                .setContentTitle(title)
                .setContentText(text)
                .setPriority(
                    if (wantFullScreen) NotificationCompat.PRIORITY_MAX
                    else NotificationCompat.PRIORITY_HIGH
                )
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setDefaults(defaults)
                .setContentIntent(contentIntent)
                .setAutoCancel(!wantFullScreen)
                .setOngoing(wantFullScreen)
                // Foreground-service updates and full_long minute repeats
                // refresh the notification; never re-alert or flash.
                .setOnlyAlertOnce(true)

            val st = sourceType
            val isTask = st == "task" || st == "task_reminder" || st == "task_due_tomorrow"
            val isHabit = st == "habit" || st == "habit_reminder"
            val isFocus = st == "focus" || st == "focus_reminder"
            when {
                isFocus -> {
                    if (!isReminder) {
                        val nextPhase = if (phase == "break") "focus" else "break"
                        val nextLabel = if (nextPhase == "break") "Start break" else "Start focus"
                        val nextIntent = PendingIntent.getActivity(
                            context, requestCode + 900000,
                            Intent(context, MainActivity::class.java).apply {
                                putExtra("focusNext", nextPhase)
                                putExtra("sourceId", sourceId)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                            },
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                        )
                        builder.addAction(android.R.drawable.ic_media_play, nextLabel, nextIntent)
                    }
                    builder.addAction(android.R.drawable.ic_menu_recent_history, "Snooze", snoozeIntent)
                    builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, "Dismiss", dismissIntent)
                }
                isTask -> {
                    builder.addAction(android.R.drawable.ic_menu_agenda, "Done", activityAction(AlarmActionReceiver.ACTION_DONE, 500000))
                    builder.addAction(android.R.drawable.ic_menu_recent_history, "Snooze", snoozeIntent)
                    builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, "Dismiss", dismissIntent)
                }
                isHabit && isNumericGoalHabit(context, st, sourceId) -> {
                    builder.addAction(android.R.drawable.ic_input_add, "+1", activityAction(AlarmActionReceiver.ACTION_PLUS_ONE, 800000))
                    builder.addAction(android.R.drawable.ic_menu_recent_history, "Snooze", snoozeIntent)
                    builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, "Dismiss", dismissIntent)
                }
                isHabit -> {
                    builder.addAction(android.R.drawable.ic_menu_agenda, "Done", activityAction(AlarmActionReceiver.ACTION_DONE, 500000))
                    builder.addAction(android.R.drawable.ic_menu_recent_history, "Snooze", snoozeIntent)
                    builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, "Dismiss", dismissIntent)
                }
                st.startsWith("event") || st.startsWith("countdown") -> {
                    builder.addAction(android.R.drawable.ic_menu_recent_history, "Snooze", snoozeIntent)
                    builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, "Dismiss", dismissIntent)
                }
                else -> {
                    builder.addAction(android.R.drawable.ic_menu_recent_history, "Snooze 10 min", snoozeIntent)
                    builder.addAction(android.R.drawable.ic_menu_agenda, "Done", doneBroadcast)
                    builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, "Dismiss", dismissIntent)
                }
            }
            if (wantFullScreen) {
                // Keep the FSI attached even when Android 14+ reports the
                // permission as denied: the OS then shows an expanded heads-up
                // on the lock screen instead of dropping the alarm UI.
                builder.setFullScreenIntent(contentIntent, true)
            }
            return builder.build()
        }

        fun fire(
            context: Context,
            requestCode: Int,
            title: String,
            preset: String,
            body: String = "",
            kind: String = "alarm",
            fullScreen: Boolean = true,
            sourceType: String = "",
            sourceId: String = "",
            phase: String? = null,
            fireAtUtcMs: Long? = null,
        ) {
            // Authoritative DB check: an alarm cancelled/done/dismissed from a
            // headless or stale pending intent must never ring or notify.
            val existing = AlarmStore.rowForRequestCode(context, requestCode)
            if (existing != null &&
                existing.state in setOf("cancelled", "done", "dismissed", "missed")
            ) {
                try {
                    val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    nm.cancel(requestCode)
                } catch (_: Exception) {
                }
                AlarmRingService.stop(context, requestCode)
                return
            }
            val now = System.currentTimeMillis()
            // Older intents may lack the extra. Fall back to the stored row
            // so the stale guard cannot be bypassed by a pre-upgrade alarm.
            val intendedAt = if (fireAtUtcMs != null && fireAtUtcMs > 0) {
                fireAtUtcMs
            } else {
                AlarmStore.rowForRequestCode(context, requestCode)?.fireAtUtc
            }
            // A delivery after the intended moment means the device slept
            // through it. If even the stored time is unknown, fail safe and
            // never ring or post a full-screen alert.
            if (intendedAt == null || intendedAt <= 0 ||
                now - intendedAt > STALE_GRACE_MS
            ) {
                AlarmStore.markState(context, requestCode, "missed")
                return
            }
            val wantsFull = kind == "alarm" && fullScreen && usesFullScreen(preset)
            // One ring at a time: concurrent full-screen alarms become
            // missed notification-less rows instead of stacking audio.
            if (wantsFull && AlarmRingService.isAnyRingActive() &&
                !AlarmRingService.isRingActiveFor(requestCode)
            ) {
                AlarmStore.markState(context, requestCode, "missed")
                return
            }
            notifyChannels(context)
            // Notifications disabled means no visible alarm with stop
            // actions: record it as missed instead of starting a ring the
            // user cannot dismiss. Mark before posting so a tap on the
            // full-screen intent always sees the firing state.
            val enabled = notificationsEnabled(context)
            AlarmStore.markState(context, requestCode, if (enabled) "fired" else "missed")
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.notify(
                requestCode,
                buildNotification(
                    context, requestCode, title, preset, body, kind, fullScreen,
                    sourceType, sourceId, phase, intendedAt,
                )
            )
            // If the app is already visible, Android shows a heads-up instead
            // of launching the full-screen intent. Push the ring request to the
            // running Flutter UI so RingScreen opens immediately.
            if (wantsFull) {
                MainActivity.notifyForegroundAlarmRing(requestCode)
            }
            // The strong long alert is a clock-style alarm: start the native
            // looping ring immediately, even when the device is unlocked and
            // the full-screen intent degrades to a heads-up notification.
            // Short full-screen alerts keep their existing RingScreen start.
            if (enabled && wantsFull && normalizePreset(preset) == "full_long") {
                // Fallback from verified intent extras if a transient DB lock
                // prevented the fired-state row write/read at delivery time.
                if (!startRing(context, requestCode)) {
                    AlarmRingService.start(
                        context, requestCode, title, preset, body, kind, fullScreen,
                        sourceType, sourceId, phase, intendedAt,
                    )
                    scheduleMinuteRepeat(
                        context, requestCode, title, preset, body, kind, fullScreen,
                        sourceType, sourceId, phase, intendedAt, 1,
                    )
                }
            }
        }

        /** Starts audio for a stored firing row; called from RingScreen. */
        fun startRing(context: Context, requestCode: Int): Boolean {
            if (AlarmRingService.isRingActiveFor(requestCode)) return true
            val row = AlarmStore.rowForRequestCode(context, requestCode) ?: return false
            if (row.state != "fired") return false
            if (row.kind != "alarm" || !usesFullScreen(row.preset)) return false
            if (System.currentTimeMillis() - row.fireAtUtc > STALE_GRACE_MS) {
                AlarmStore.markState(context, requestCode, "missed")
                return false
            }
            if (!notificationsEnabled(context)) {
                AlarmStore.markState(context, requestCode, "missed")
                return false
            }
            if (AlarmRingService.isAnyRingActive() &&
                !AlarmRingService.isRingActiveFor(requestCode)
            ) {
                AlarmStore.markState(context, requestCode, "missed")
                return false
            }
            AlarmRingService.start(
                context, requestCode, row.title, row.preset, row.body, row.kind, true,
                row.sourceType, row.sourceId, row.phase, row.fireAtUtc,
            )
            if (normalizePreset(row.preset) == "full_long") {
                scheduleMinuteRepeat(
                    context, requestCode, row.title, row.preset, row.body, row.kind, true,
                    row.sourceType, row.sourceId, row.phase, row.fireAtUtc, 1,
                )
            }
            return true
        }

        /** Queues the next long-preset repeat only while that ring is active. */
        fun scheduleMinuteRepeat(
            context: Context,
            requestCode: Int,
            title: String,
            preset: String,
            body: String,
            kind: String,
            fullScreen: Boolean,
            sourceType: String,
            sourceId: String,
            phase: String?,
            fireAtUtcMs: Long?,
            nextCount: Int,
        ) {
            if (nextCount > 30) return
            val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val repeatIntent = Intent(context, AlarmReceiver::class.java).apply {
                putAlarmExtras(
                    this, requestCode, title, preset, body, kind, fullScreen,
                    sourceType, sourceId, phase, fireAtUtcMs,
                )
                putExtra("repeatCount", nextCount)
            }
            val repeat = PendingIntent.getBroadcast(
                context, requestCode, repeatIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val triggerAt = System.currentTimeMillis() + 60000
            try {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, repeat)
            } catch (_: SecurityException) {
                try {
                    am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, repeat)
                } catch (e: Exception) {
                    Log.w("EphemeronAlarm", "repeat fallback failed: " + e.javaClass.simpleName)
                }
            } catch (e: Exception) {
                Log.w("EphemeronAlarm", "repeat schedule failed: " + e.javaClass.simpleName)
            }
        }
    }

    override fun onMethodCall(call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ping" -> result.success(true)
            "schedule" -> {
                val rc = call.argument<Int>("requestCode") ?: return result.error("ARG", "no code", null)
                val at = call.argument<Number>("fireAtUtcMs")?.toLong()
                    ?: return result.error("ARG", "no time", null)
                val useClock = call.argument<Boolean>("useAlarmClock") ?: false
                val title = call.argument<String>("title") ?: "Alarm"
                val body = call.argument<String>("body") ?: ""
                val preset = call.argument<String>("preset") ?: "notification"
                val sourceType = call.argument<String>("sourceType") ?: ""
                val sourceId = call.argument<String>("sourceId") ?: ""
                val phase = call.argument<String>("phase")
                val kind = call.argument<String>("kind") ?: "alarm"
                val fullScreen = call.argument<Boolean>("fullScreen")
                    ?: usesFullScreen(preset)
                schedule(rc, at, useClock, title, preset, body, kind, fullScreen, sourceType, sourceId, phase)
                result.success(null)
            }
            "cancel" -> {
                val rc = call.argument<Int>("requestCode") ?: return result.error("ARG", "no code", null)
                val ok = cancel(rc)
                if (ok) result.success(true) else result.error("CANCEL", "cancel failed", null)
            }
            "cancelAll" -> {
                var ok = true
                for (rc in AlarmStore.requestCodes(context)) {
                    if (!cancel(rc)) ok = false
                }
                if (ok) result.success(true) else result.error("CANCEL", "cancel failed", null)
            }
            "activeRingRequestCode" -> {
                result.success(AlarmRingService.activeRequestCodeOrNull())
            }
            "startRing" -> {
                val rc = call.argument<Int>("requestCode")
                    ?: return result.error("ARG", "no code", null)
                result.success(startRing(context, rc))
            }
            "stopRing" -> {
                val rc = call.argument<Int>("requestCode") ?: -1
                if (rc >= 0) AlarmRingService.stop(context, rc)
                else AlarmRingService.stopAll(context)
                result.success(null)
            }
            "canScheduleExact" -> {
                if (Build.VERSION.SDK_INT >= 31) {
                    val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
                    result.success(am.canScheduleExactAlarms())
                } else {
                    result.success(true)
                }
            }
            "openExactAlarmSettings" -> {
                if (Build.VERSION.SDK_INT >= 31) {
                    context.startActivity(Intent(
                        android.provider.Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM
                    ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) })
                }
                result.success(null)
            }
            "openBatterySettings" -> {
                context.startActivity(Intent(
                    android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS
                ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) })
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun schedule(
        rc: Int, at: Long, useClock: Boolean, title: String, preset: String,
        body: String = "", kind: String = "alarm", fullScreen: Boolean = true,
        sourceType: String = "", sourceId: String = "", phase: String? = null,
    ) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val intent = PendingIntent.getBroadcast(
            context, rc,
            Intent(context, AlarmReceiver::class.java).apply {
                putAlarmExtras(this, rc, title, preset, body, kind, fullScreen, sourceType, sourceId, phase, at)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        scheduleAlarmManager(
            am, context, rc, at, useClock, intent, title, sourceType, sourceId, kind, phase, at,
        )
        val mirrored = AlarmStore.upsert(
            context, rc, at, title, preset, body, sourceType, sourceId, kind, phase,
        )
        if (!mirrored) {
            Log.w("EphemeronAlarm", "native schedule mirror write failed")
        }
    }

    private fun cancel(rc: Int): Boolean =
        cancelByRequestCode(context, rc)
}
