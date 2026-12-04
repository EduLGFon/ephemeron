import 'package:ephemeron/core/power/power_saving_manager.dart';
import 'package:ephemeron/core/power/power_saving_policy.dart';
import 'package:ephemeron/core/power/power_saving_providers.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.fluttercommunity.plus/battery'),
          null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('ephemeron/system'),
          null,
        );
  });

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

  group('PowerSavingManager Linux/dbus fallbacks', () {
    test('linux low battery skips UPower probe (no polling)', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      var batteryCalls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.fluttercommunity.plus/battery'),
            (call) async {
              batteryCalls++;
              fail(
                'battery channel must not be probed on Linux: ${call.method}',
              );
            },
          );

      final low = await PowerSavingManager.instance.isLowBattery;

      expect(low, isFalse);
      expect(batteryCalls, 0);
    });

    test('dbus/UPower battery channel failure falls back to false', () async {
      // Non-Linux path exercises the battery plugin; failure must be safe.
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.fluttercommunity.plus/battery'),
            (_) async {
              throw PlatformException(code: 'DBusError', message: 'no UPower');
            },
          );

      expect(await PowerSavingManager.instance.isLowBattery, isFalse);
    });

    test('power save mode channel failure falls back to false', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('ephemeron/system'), (
            _,
          ) async {
            throw PlatformException(code: 'DBusError', message: 'no portal');
          });

      expect(await PowerSavingManager.instance.isPowerSaveMode, isFalse);
    });

    test('power save mode missing plugin falls back to false', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('ephemeron/system'),
            (_) async => throw MissingPluginException('ephemeron/system'),
          );

      expect(await PowerSavingManager.instance.isPowerSaveMode, isFalse);
    });
  });

  group('PowerSavingManager low-battery threshold', () {
    Future<void> mockBattery({
      required int level,
      required String state,
    }) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.fluttercommunity.plus/battery'),
            (call) async {
              switch (call.method) {
                case 'getBatteryLevel':
                case 'batteryLevel':
                  return level;
                case 'getBatteryState':
                case 'batteryState':
                  return state;
                default:
                  return null;
              }
            },
          );
    }

    test('discharging below threshold is low battery', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await mockBattery(level: 14, state: 'discharging');
      expect(await PowerSavingManager.instance.isLowBattery, isTrue);
    });

    test('discharging at threshold is not low battery', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await mockBattery(level: 15, state: 'discharging');
      expect(await PowerSavingManager.instance.isLowBattery, isFalse);
    });

    test('charging below threshold is not low battery', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await mockBattery(level: 5, state: 'charging');
      expect(await PowerSavingManager.instance.isLowBattery, isFalse);
    });

    test('full below threshold is not low battery', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await mockBattery(level: 5, state: 'full');
      expect(await PowerSavingManager.instance.isLowBattery, isFalse);
    });
  });

  test('battery check has no polling/wake-lock side effects', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    var batteryCalls = 0;
    var systemCalls = 0;
    final wakelockCalls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.fluttercommunity.plus/battery'),
          (call) async {
            batteryCalls++;
            return null;
          },
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('ephemeron/system'), (
          call,
        ) async {
          systemCalls++;
          return false;
        });
    // wakelock_plus channel names (defensive): no call should happen.
    for (final name in const [
      'dev.fluttercommunity.plus/wakelock',
      'wakelock_plus',
      'dev.fluttercommunity.plus/package_info',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), (call) async {
            wakelockCalls.add('$name:${call.method}');
            return null;
          });
    }
    addTearDown(() {
      for (final name in const [
        'dev.fluttercommunity.plus/wakelock',
        'wakelock_plus',
        'dev.fluttercommunity.plus/package_info',
      ]) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MethodChannel(name), null);
      }
    });

    await PowerSavingManager.instance.isLowBattery;
    await PowerSavingManager.instance.isPowerSaveMode;
    // A second read should be another explicit call only (no background poll).
    await PowerSavingManager.instance.isLowBattery;

    expect(batteryCalls, 0, reason: 'Linux path must not probe UPower/dbus');
    expect(systemCalls, 1, reason: 'only explicit power-save query');
    expect(wakelockCalls, isEmpty);
  });
}
