package com.spotnik.ephemeron.alarmhook;

import android.util.Log;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.plugins.FlutterPlugin;

/// Registers the app-local ephemeron/alarms channel on every FlutterEngine
/// created by Flutter, including WorkManager and home_widget background
/// isolates that do not run MainActivity.configureFlutterEngine.
public final class EphemeronAlarmHookPlugin implements FlutterPlugin {
    private static final String TAG = "EphemeronAlarm";

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        try {
            Class<?> plugin = Class.forName("com.spotnik.ephemeron.AlarmPlugin");
            plugin.getMethod(
                "registerWith",
                FlutterEngine.class,
                android.content.Context.class
            ).invoke(
                null,
                binding.getFlutterEngine(),
                binding.getApplicationContext()
            );
        } catch (Throwable t) {
            Log.w(TAG, "alarm plugin hook failed: " + t.getClass().getSimpleName());
        }
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {}
}
