import 'package:ephemeron/core/power/power_saving_policy.dart';
import 'package:ephemeron/core/power/power_saving_providers.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('animationsDisabled policy matrix', () {
    test('reduceAnimations disables regardless of mode', () {
      for (final mode in PowerSavingMode.values) {
        expect(
          animationsDisabled(
            mode: mode,
            reduceAnimations: true,
            osPowerSaving: false,
            lowBattery: false,
          ),
          isTrue,
        );
      }
    });

    test('off never disables on its own', () {
      expect(
        animationsDisabled(
          mode: PowerSavingMode.off,
          reduceAnimations: false,
          osPowerSaving: true,
          lowBattery: true,
        ),
        isFalse,
      );
    });

    test('on always disables', () {
      expect(
        animationsDisabled(
          mode: PowerSavingMode.on,
          reduceAnimations: false,
          osPowerSaving: false,
          lowBattery: false,
        ),
        isTrue,
      );
    });

    test('auto follows os power saver or low battery', () {
      expect(
        animationsDisabled(
          mode: PowerSavingMode.auto,
          reduceAnimations: false,
          osPowerSaving: true,
          lowBattery: false,
        ),
        isTrue,
      );
      expect(
        animationsDisabled(
          mode: PowerSavingMode.auto,
          reduceAnimations: false,
          osPowerSaving: false,
          lowBattery: true,
        ),
        isTrue,
      );
      expect(
        animationsDisabled(
          mode: PowerSavingMode.auto,
          reduceAnimations: false,
          osPowerSaving: false,
          lowBattery: false,
        ),
        isFalse,
      );
    });
  });

  test(
    'animationsDisabledProvider combines settings and platform state',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final repo = SettingsRepository(await SharedPreferences.getInstance());
      await repo.setPowerSavingMode(PowerSavingMode.auto);
      await repo.setReduceAnimations(false);
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWith((ref) async => repo),
          osPowerSavingProvider.overrideWith((ref) async => true),
          lowBatteryProvider.overrideWith((ref) async => false),
        ],
      );
      addTearDown(container.dispose);
      final value = await container.read(animationsDisabledProvider.future);
      expect(value, isTrue);
    },
  );
}
