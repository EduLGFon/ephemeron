// Battery-aware helper. Used to halve sync frequency when the device is
// low on battery and not charging, honouring PowerSavingMode.auto.
import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PowerSavingManager {
  PowerSavingManager._();
  static final PowerSavingManager instance = PowerSavingManager._();

  static const MethodChannel _channel = MethodChannel('ephemeron/system');

  Future<bool> get isLowBattery async {
    // Headless Linux hosts usually have no UPower/service dbus endpoint.
    // Probing it can raise a PlatformException during startup, so stay on the
    // safe default instead of touching the plugin there.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
      return false;
    }
    try {
      final battery = Battery();
      final level = await battery.batteryLevel;
      final state = await battery.batteryState;
      if (state == BatteryState.charging || state == BatteryState.full) {
        return false;
      }
      return level < 15;
    } catch (_) {
      return false;
    }
  }

  /// Whether the OS reports power-save mode is active. Always false on web
  /// or when the platform channel is unavailable.
  Future<bool> get isPowerSaveMode async {
    if (kIsWeb) return false;
    try {
      final value = await _channel.invokeMethod<bool>('isPowerSaveMode');
      return value ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }
}
