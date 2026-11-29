import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:ephemeron/core/power/power_saving_manager.dart';
import 'package:ephemeron/core/power/power_saving_policy.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';

/// Whether the OS reports power-save mode is active.
final osPowerSavingProvider = FutureProvider<bool>((ref) async {
  try {
    return await PowerSavingManager.instance.isPowerSaveMode;
  } catch (_) {
    return false;
  }
});

/// Whether the battery is low and not charging.
final lowBatteryProvider = FutureProvider<bool>((ref) async {
  try {
    return await PowerSavingManager.instance.isLowBattery;
  } catch (_) {
    return false;
  }
});

/// Combined decision for disabling animations, fail-safe to false.
final animationsDisabledProvider = FutureProvider<bool>((ref) async {
  try {
    final repo = await ref.watch(settingsRepositoryProvider.future);
    final osPowerSaving = await ref.watch(osPowerSavingProvider.future);
    final lowBattery = await ref.watch(lowBatteryProvider.future);
    return animationsDisabled(
      mode: repo.powerSavingMode,
      reduceAnimations: repo.reduceAnimations,
      osPowerSaving: osPowerSaving,
      lowBattery: lowBattery,
    );
  } catch (_) {
    return false;
  }
});
