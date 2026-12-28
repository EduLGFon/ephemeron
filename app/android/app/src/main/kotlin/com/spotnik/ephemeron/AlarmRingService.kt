package com.spotnik.ephemeron

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.core.content.ContextCompat

class AlarmRingService : Service() {

    companion object {
        const val EXTRA_REQUEST_CODE = "requestCode"
        const val EXTRA_TITLE = "title"
        const val EXTRA_PRESET = "preset"
        const val EXTRA_BODY = "body"
        const val EXTRA_KIND = "kind"
        const val EXTRA_FULL_SCREEN = "fullScreen"
        const val EXTRA_SOURCE_TYPE = "sourceType"
        const val EXTRA_SOURCE_ID = "sourceId"
        const val EXTRA_PHASE = "phase"

        const val ACTION_STOP = "com.spotnik.ephemeron.ALARM_RING_STOP"

        // Request code currently producing audio. Set on start and cleared
        // when the service stops; receivers use it to refuse stale repeats.
        @Volatile
        private var activeRequestCode: Int? = null

        fun isAnyRingActive(): Boolean = activeRequestCode != null

        fun isRingActiveFor(requestCode: Int): Boolean =
            activeRequestCode == requestCode

        fun activeRequestCodeOrNull(): Int? = activeRequestCode

        fun shouldRing(preset: String, kind: String): Boolean {
            if (kind == "reminder") return false
            return AlarmPlugin.normalizePreset(preset) != "notification"
        }

        fun start(
            context: Context,
            requestCode: Int,
            title: String,
            preset: String,
            body: String,
            kind: String,
            fullScreen: Boolean,
            sourceType: String = "",
            sourceId: String = "",
            phase: String? = null,
            fireAtUtcMs: Long? = null,
        ) {
            if (!shouldRing(preset, kind)) return
            // Without notifications there is no stop affordance on the
            // looping ring, so do not start it.
            if (!AlarmPlugin.notificationsEnabled(context)) return
            val intent = Intent(context, AlarmRingService::class.java).apply {
                putExtra(EXTRA_REQUEST_CODE, requestCode)
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_PRESET, preset)
                putExtra(EXTRA_BODY, body)
                putExtra(EXTRA_KIND, kind)
                putExtra(EXTRA_FULL_SCREEN, fullScreen)
                putExtra(EXTRA_SOURCE_TYPE, sourceType)
                putExtra(EXTRA_SOURCE_ID, sourceId)
                if (phase != null) putExtra(EXTRA_PHASE, phase)
                if (fireAtUtcMs != null) {
                    putExtra(AlarmPlugin.EXTRA_FIRE_AT_UTC, fireAtUtcMs)
                }
            }
            try {
                ContextCompat.startForegroundService(context, intent)
            } catch (e: Exception) {
                Log.w("EphemeronAlarm", "startForegroundService failed: " + e.javaClass.simpleName)
                // Background restrictions can reject a foreground start; try
                // a plain service start so the ringing service can still run
                // where the process is foreground-capable.
                try {
                    context.startService(intent)
                } catch (e2: Exception) {
                    Log.w("EphemeronAlarm", "fallback startService failed: " + e2.javaClass.simpleName)
                    // Last resort: the posted alarm notification remains visible
                    // with Snooze/Done/Dismiss actions.
                }
            }
        }

        fun stop(context: Context, requestCode: Int) {
            if (!sendStop(context, requestCode)) {
                // Service start can be rejected from the background; kill
                // the service directly so the player never keeps looping.
                try {
                    context.stopService(Intent(context, AlarmRingService::class.java))
                } catch (e: Exception) {
                    Log.w("EphemeronAlarm", "stopService failed: " + e.javaClass.simpleName)
                }
            }
        }

        fun stopAll(context: Context) {
            stop(context, -1)
        }

        private fun sendStop(context: Context, requestCode: Int): Boolean {
            val intent = Intent(context, AlarmRingService::class.java).apply {
                action = ACTION_STOP
                putExtra(EXTRA_REQUEST_CODE, requestCode)
            }
            return try {
                context.startService(intent)
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private class Active(
        val player: MediaPlayer?,
        val handler: Handler,
        val blink: Runnable,
        val torchOff: Runnable,
        val cameraId: String?,
        val audioManager: AudioManager?,
        val focusRequest: AudioFocusRequest?,
        val focusListener: AudioManager.OnAudioFocusChangeListener?,
        val vibrator: Vibrator?,
        val wakeLock: PowerManager.WakeLock?,
        val previousAlarmVolume: Int?,
    )

    private val actives = mutableMapOf<Int, Active>()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            val rc = intent.getIntExtra(EXTRA_REQUEST_CODE, -1)
            if (rc >= 0) stopRing(rc) else {
                for (key in ArrayList(actives.keys)) stopRing(key)
            }
            if (actives.isEmpty()) {
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                        stopForeground(STOP_FOREGROUND_REMOVE)
                    } else {
                        @Suppress("DEPRECATION")
                        stopForeground(false)
                    }
                } catch (_: Exception) {
                }
                stopSelf()
            }
            return START_NOT_STICKY
        }

        val rc = intent?.getIntExtra(EXTRA_REQUEST_CODE, -1) ?: -1
        if (rc < 0) return START_NOT_STICKY
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Alarm"
        val preset = intent?.getStringExtra(EXTRA_PRESET) ?: "notification"
        val body = intent?.getStringExtra(EXTRA_BODY) ?: ""
        val kind = intent?.getStringExtra(EXTRA_KIND) ?: "alarm"
        val fullScreen = intent?.getBooleanExtra(EXTRA_FULL_SCREEN, true) ?: true
        val sourceType = intent?.getStringExtra(EXTRA_SOURCE_TYPE) ?: ""
        val sourceId = intent?.getStringExtra(EXTRA_SOURCE_ID) ?: ""
        val phase = intent?.getStringExtra(EXTRA_PHASE)
        val fireAtUtcMs = intent
            ?.getLongExtra(AlarmPlugin.EXTRA_FIRE_AT_UTC, -1L)
            ?.takeIf { it > 0 }

        if (!shouldRing(preset, kind)) return START_NOT_STICKY

        // At most one ring at a time. A second full-screen delivery must not
        // stack audio; AlarmPlugin.startRing also rejects it before this call.
        if (actives.isNotEmpty() && !actives.containsKey(rc)) return START_NOT_STICKY

        val norm = AlarmPlugin.normalizePreset(preset)

        val notification = AlarmPlugin.buildNotification(
            this, rc, title, preset, body, kind, fullScreen, sourceType, sourceId,
            phase, fireAtUtcMs,
        )
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(rc, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
            } else {
                startForeground(rc, notification)
            }
        } catch (e: Exception) {
            Log.w("EphemeronAlarm", "startForeground typed failed: " + e.javaClass.simpleName)
            try {
                startForeground(rc, notification)
            } catch (e2: Exception) {
                Log.w("EphemeronAlarm", "startForeground fallback failed: " + e2.javaClass.simpleName)
            }
        }

        if (actives.containsKey(rc)) return START_NOT_STICKY

        val handler = Handler(Looper.getMainLooper())

        // Full-screen long alerts behave like the system clock alarm: play
        // on the alarm stream even in silent/vibrate mode, enforce audibility,
        // request exclusive transient focus and keep the CPU awake while
        // ringing. Short full-screen alerts keep normal alarm-stream audio.
        val strong = norm == "full_long"
        val attrsBuilder = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        if (strong) {
            attrsBuilder.setFlags(AudioAttributes.FLAG_AUDIBILITY_ENFORCED)
        }
        val attrs = attrsBuilder.build()
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val previousAlarmVolume = if (strong) boostAlarmVolume(audioManager) else null
        val focusListener = AudioManager.OnAudioFocusChangeListener { _ -> }
        var focusRequest: AudioFocusRequest? = null
        if (strong && audioManager != null) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val request = AudioFocusRequest.Builder(
                        AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
                    )
                        .setAudioAttributes(attrs)
                        .setOnAudioFocusChangeListener(focusListener)
                        .build()
                    audioManager.requestAudioFocus(request)
                    focusRequest = request
                } else {
                    @Suppress("DEPRECATION")
                    audioManager.requestAudioFocus(
                        focusListener,
                        AudioManager.STREAM_ALARM,
                        AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
                    )
                }
            } catch (_: Exception) {
                focusRequest = null
            }
        }
        val wakeLock = acquireWakeLock()
        val vibrator = startLongVibration(strong)

        var player: MediaPlayer? = null
        try {
            val mp = MediaPlayer()
            try {
                mp.setWakeMode(applicationContext, PowerManager.PARTIAL_WAKE_LOCK)
            } catch (_: Exception) {
            }
            val uri = RingtoneManager.getActualDefaultRingtoneUri(
                this, RingtoneManager.TYPE_ALARM,
            ) ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            if (uri != null) {
                mp.setDataSource(this, uri)
                mp.setAudioAttributes(attrs)
                mp.isLooping = strong
                mp.prepare()
                if (strong) mp.setVolume(1f, 1f)
                mp.start()
                player = mp
            } else {
                try { mp.release() } catch (_: Exception) {}
            }
        } catch (e: Exception) {
            Log.w("EphemeronAlarm", "ring audio failed: " + e.javaClass.simpleName)
            try { player?.release() } catch (_: Exception) {}
            player = null
            // Audio is unavailable; vibration (long presets) and the visible
            // notification actions still alert the user.
        }

        val cameraManager = getSystemService(Context.CAMERA_SERVICE) as? CameraManager
        var cameraId: String? = null
        if (cameraManager != null) {
            cameraId = cameraManager.cameraIdList.firstOrNull { id ->
                try {
                    cameraManager.getCameraCharacteristics(id)
                        .get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
                } catch (_: Exception) {
                    false
                }
            }
        }

        val blink = object : Runnable {
            var on = false
            override fun run() {
                if (cameraId == null || cameraManager == null) return
                on = !on
                try {
                    cameraManager.setTorchMode(cameraId, on)
                } catch (_: Exception) {
                }
                handler.postDelayed(this, 500)
            }
        }

        val torchOff = Runnable {
            handler.removeCallbacks(blink)
            if (cameraId != null && cameraManager != null) {
                try {
                    cameraManager.setTorchMode(cameraId, false)
                } catch (_: Exception) {
                }
            }
        }

        if (cameraId != null) {
            handler.post(blink)
            handler.postDelayed(torchOff, 30000)
        }

        actives[rc] = Active(
            player = player,
            handler = handler,
            blink = blink,
            torchOff = torchOff,
            cameraId = cameraId,
            audioManager = audioManager,
            focusRequest = focusRequest,
            focusListener = focusListener,
            vibrator = vibrator,
            wakeLock = wakeLock,
            previousAlarmVolume = previousAlarmVolume,
        )
        activeRequestCode = rc
        return START_NOT_STICKY
    }

    private fun boostAlarmVolume(audioManager: AudioManager?): Int? {
        if (audioManager == null) return null
        return try {
            val current = audioManager.getStreamVolume(AudioManager.STREAM_ALARM)
            val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_ALARM)
            if (max > 0 && current < max) {
                audioManager.setStreamVolume(AudioManager.STREAM_ALARM, max, 0)
                current
            } else {
                null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun restoreAlarmVolume(audioManager: AudioManager?, previous: Int?) {
        if (audioManager == null || previous == null) return
        try {
            audioManager.setStreamVolume(AudioManager.STREAM_ALARM, previous, 0)
        } catch (_: Exception) {
        }
    }

    private fun acquireWakeLock(): PowerManager.WakeLock? {
        return try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
            pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ephemeron:alarm-ring")?.apply {
                setReferenceCounted(false)
                acquire(31 * 60 * 1000L)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun startLongVibration(strong: Boolean): Vibrator? {
        if (!strong) return null
        return try {
            val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                    ?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                (getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator)
            } ?: return null
            if (!vibrator.hasVibrator()) return null
            val pattern = longArrayOf(0L, 600L, 300L, 600L, 300L, 1200L)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createWaveform(pattern, 0))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(pattern, 0)
            }
            vibrator
        } catch (_: Exception) {
            null
        }
    }

    private fun stopRing(rc: Int) {
        val active = actives.remove(rc) ?: return
        try {
            active.player?.stop()
        } catch (_: Exception) {
        }
        try {
            active.player?.release()
        } catch (_: Exception) {
        }
        try {
            active.vibrator?.cancel()
        } catch (_: Exception) {
        }
        try {
            active.wakeLock?.release()
        } catch (_: Exception) {
        }
        try {
            active.audioManager?.let { am ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                    active.focusRequest != null
                ) {
                    am.abandonAudioFocusRequest(active.focusRequest)
                } else if (active.focusListener != null) {
                    @Suppress("DEPRECATION")
                    am.abandonAudioFocus(active.focusListener)
                }
            }
        } catch (_: Exception) {
        }
        active.handler.removeCallbacks(active.blink)
        active.handler.removeCallbacks(active.torchOff)
        if (active.cameraId != null) {
            try {
                val cm = getSystemService(Context.CAMERA_SERVICE) as? CameraManager
                cm?.setTorchMode(active.cameraId, false)
            } catch (_: Exception) {
            }
        }
        if (actives.isEmpty()) {
            activeRequestCode = null
            restoreAlarmVolume(active.audioManager, active.previousAlarmVolume)
        }
    }

    override fun onDestroy() {
        for (key in ArrayList(actives.keys)) stopRing(key)
        activeRequestCode = null
        super.onDestroy()
    }
}
