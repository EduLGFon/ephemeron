package com.spotnik.ephemeron

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Fires when an alarm goes off; re-registers after boot/time changes. */
class AlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_LOCALE_CHANGED -> {
                AlarmStore.rescheduleAll(context)
                return
            }
        }
        val rc = intent.getIntExtra(AlarmPlugin.EXTRA_REQUEST_CODE, intent.getIntExtra("requestCode", -1))
        if (rc < 0) return
        val title = intent.getStringExtra(AlarmPlugin.EXTRA_TITLE) ?: intent.getStringExtra("title") ?: "Alarm"
        val preset = intent.getStringExtra(AlarmPlugin.EXTRA_PRESET) ?: intent.getStringExtra("preset") ?: "notification"
        val body = intent.getStringExtra(AlarmPlugin.EXTRA_BODY) ?: intent.getStringExtra("body") ?: ""
        val kind = intent.getStringExtra(AlarmPlugin.EXTRA_KIND) ?: intent.getStringExtra("kind") ?: "alarm"
        val fullScreen = intent.getBooleanExtra(AlarmPlugin.EXTRA_FULL_SCREEN, intent.getBooleanExtra("fullScreen", true))
        val sourceType = intent.getStringExtra(AlarmPlugin.EXTRA_SOURCE_TYPE) ?: intent.getStringExtra("sourceType") ?: ""
        val sourceId = intent.getStringExtra(AlarmPlugin.EXTRA_SOURCE_ID) ?: intent.getStringExtra("sourceId") ?: ""
        val phase = intent.getStringExtra(AlarmPlugin.EXTRA_PHASE) ?: intent.getStringExtra("phase")
        // Full-screen long preset: constant sound + vibration, repeat every
        // minute until resolved, capped at 30 minutes. Delivery includes the
        // intended fire time so a late wake-up can be recorded as missed.
        val norm = AlarmPlugin.normalizePreset(preset)
        val count = intent.getIntExtra("repeatCount", 0)
        val repeats = kind == "alarm" && norm == "full_long"
        val fireAtUtcMs = intent
            .getLongExtra(AlarmPlugin.EXTRA_FIRE_AT_UTC, -1L)
            .takeIf { it > 0 }
        if (count == 0) {
            // Mark fired state and post notification/FSI; full_long also
            // starts native audio immediately and full_short starts on RingScreen.
            AlarmPlugin.fire(
                context, rc, title, preset, body, kind, fullScreen, sourceType,
                sourceId, phase, fireAtUtcMs,
            )
            return
        }
        if (!repeats) return
        // Repeats only refresh an already active ring. A queued repeat left
        // after snooze/dismiss must never start sound on its own.
        if (!AlarmRingService.isRingActiveFor(rc)) return
        AlarmRingService.start(
            context, rc, title, preset, body, kind, fullScreen,
            sourceType, sourceId, phase, fireAtUtcMs,
        )
        AlarmPlugin.scheduleMinuteRepeat(
            context, rc, title, preset, body, kind, fullScreen, sourceType,
            sourceId, phase, fireAtUtcMs, count + 1,
        )
    }
}

/** Snooze, dismiss, and fallback done actions work without launching the app.
 *  Done/+1 for task and habit sources are launched via MainActivity so Dart
 *  can complete the underlying source reliably. */
class AlarmActionReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_SNOOZE = "com.spotnik.ephemeron.SNOOZE"
        const val ACTION_DONE = "com.spotnik.ephemeron.DONE"
        const val ACTION_DISMISS = "com.spotnik.ephemeron.DISMISS"
        const val ACTION_PLUS_ONE = "com.spotnik.ephemeron.PLUS_ONE"
        const val SNOOZE_MINUTES = 10
    }

    override fun onReceive(context: Context, intent: Intent) {
        val rc = intent.getIntExtra(AlarmPlugin.EXTRA_REQUEST_CODE, intent.getIntExtra("requestCode", -1))
        if (rc < 0) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as android.app.NotificationManager
        nm.cancel(rc)
        try { AlarmRingService.stop(context, rc) } catch (_: Exception) {}
        val row = AlarmStore.rowForRequestCode(context, rc)
        val title = intent.getStringExtra(AlarmPlugin.EXTRA_TITLE) ?: row?.title ?: "Alarm"
        val preset = intent.getStringExtra(AlarmPlugin.EXTRA_PRESET) ?: row?.preset ?: "notification"
        val body = intent.getStringExtra(AlarmPlugin.EXTRA_BODY) ?: ""
        val kind = intent.getStringExtra(AlarmPlugin.EXTRA_KIND) ?: row?.kind ?: "alarm"
        val fullScreen = intent.getBooleanExtra(AlarmPlugin.EXTRA_FULL_SCREEN, kind == "alarm" && AlarmPlugin.usesFullScreen(preset))
        val sourceType = intent.getStringExtra(AlarmPlugin.EXTRA_SOURCE_TYPE) ?: row?.sourceType ?: ""
        val sourceId = intent.getStringExtra(AlarmPlugin.EXTRA_SOURCE_ID) ?: row?.sourceId ?: ""
        val phase = intent.getStringExtra(AlarmPlugin.EXTRA_PHASE)
        when (intent.action) {
            ACTION_SNOOZE -> {
                val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
                val fireAt = System.currentTimeMillis() + SNOOZE_MINUTES * 60000L
                val useClock = kind == "alarm" && AlarmPlugin.usesFullScreen(preset)
                val fire = PendingIntent.getBroadcast(
                    context, rc,
                    Intent(context, AlarmReceiver::class.java).apply {
                        AlarmPlugin.putAlarmExtras(
                            this, rc, title, preset, body, kind, fullScreen,
                            sourceType, sourceId, phase, fireAt,
                        )
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                try {
                    AlarmPlugin.scheduleAlarmManager(
                        am, context, rc, fireAt, useClock, fire,
                        title, sourceType, sourceId, kind, phase, fireAt,
                    )
                    // Persist snoozed atomically after OS registration succeeds.
                    AlarmStore.setFireAtAndState(context, rc, fireAt, "snoozed")
                } catch (e: Exception) {
                    android.util.Log.w("EphemeronAlarm", "native snooze failed: " + e.javaClass.simpleName)
                }
            }
            ACTION_DISMISS, ACTION_DONE -> {
                AlarmStore.markState(context, rc, if (intent.action == ACTION_DISMISS) "dismissed" else "done")
                val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
                val stale = PendingIntent.getBroadcast(
                    context, rc, Intent(context, AlarmReceiver::class.java),
                    PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
                )
                if (stale != null) am.cancel(stale)
            }
        }
    }
}
