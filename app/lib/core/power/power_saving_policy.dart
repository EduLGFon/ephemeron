import 'package:ephemeron/features/settings/data/settings_repository.dart';

/// Pure decision for whether animations should be disabled for power saving.
///
/// [reduceAnimations] is the user's explicit accessibility/perf preference and
/// always wins. [PowerSavingMode.off] never disables animations on its own;
/// [PowerSavingMode.on] always does; [PowerSavingMode.auto] follows the OS
/// power saver or a low battery level.
bool animationsDisabled({
  required PowerSavingMode mode,
  required bool reduceAnimations,
  required bool osPowerSaving,
  required bool lowBattery,
}) {
  if (reduceAnimations) return true;
  switch (mode) {
    case PowerSavingMode.off:
      return false;
    case PowerSavingMode.on:
      return true;
    case PowerSavingMode.auto:
      return osPowerSaving || lowBattery;
  }
}
