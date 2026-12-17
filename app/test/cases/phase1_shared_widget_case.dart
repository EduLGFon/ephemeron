import 'dart:convert';

import 'package:ephemeron/data/services/habit_widget_options.dart';
import 'package:ephemeron/data/services/home_widget_refresh_service.dart';
import 'package:ephemeron/data/services/home_widget_service.dart';
import 'package:ephemeron/data/services/matrix_widget_options.dart';
import 'package:ephemeron/data/services/month_widget_options.dart';
import 'package:ephemeron/data/services/week_widget_options.dart';
import 'package:ephemeron/data/services/widget_config_store.dart';
import 'package:ephemeron/data/services/widget_surface_theme.dart';
import 'package:ephemeron/domain/tasks/eisenhower.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WidgetSurfaceTheme', () {
    test('parse maps known keys and falls back to light', () {
      expect(WidgetSurfaceTheme.parse('light'), WidgetSurfaceTheme.light);
      expect(WidgetSurfaceTheme.parse('dark'), WidgetSurfaceTheme.dark);
      expect(
        WidgetSurfaceTheme.parse('transparent'),
        WidgetSurfaceTheme.transparent,
      );
      expect(WidgetSurfaceTheme.parse(null), WidgetSurfaceTheme.light);
      expect(WidgetSurfaceTheme.parse('nope'), WidgetSurfaceTheme.light);
    });

    test('key is the enum name', () {
      expect(WidgetSurfaceTheme.light.key, 'light');
      expect(WidgetSurfaceTheme.dark.key, 'dark');
      expect(WidgetSurfaceTheme.transparent.key, 'transparent');
    });
  });

  group('MonthWidgetOptions', () {
    test('month key formats yyyy-MM and parses strictly', () {
      expect(MonthWidgetOptions.monthKey(DateTime(2026, 12, 5)), '2026-12');
      expect(MonthWidgetOptions.monthKey(DateTime(2026, 1, 5)), '2026-01');
      expect(
        MonthWidgetOptions.tryParseMonthKey('2026-12'),
        DateTime(2026, 12),
      );
      expect(MonthWidgetOptions.tryParseMonthKey('2026-1'), isNull);
      expect(MonthWidgetOptions.tryParseMonthKey('2026-13'), isNull);
      expect(MonthWidgetOptions.tryParseMonthKey('2026-00'), isNull);
      expect(MonthWidgetOptions.tryParseMonthKey('2026-12-01'), isNull);
      expect(MonthWidgetOptions.tryParseMonthKey(''), isNull);
      expect(MonthWidgetOptions.tryParseMonthKey('nope'), isNull);
    });

    test('shiftMonth returns first day of shifted month', () {
      expect(
        MonthWidgetOptions.shiftMonth(DateTime(2026, 12, 15), 1),
        DateTime(2027, 1),
      );
      expect(
        MonthWidgetOptions.shiftMonth(DateTime(2026, 1, 31), -1),
        DateTime(2025, 12),
      );
      expect(
        MonthWidgetOptions.shiftMonth(DateTime(2026, 12, 1), -1),
        DateTime(2026, 11),
      );
    });

    test('title uses English month names', () {
      expect(MonthWidgetOptions.title(DateTime(2026, 12)), 'December 2026');
      expect(MonthWidgetOptions.title(DateTime(2026, 1, 15)), 'January 2026');
      expect(MonthWidgetOptions.title(DateTime(2026, 7, 4)), 'July 2026');
    });

    test('copyWith updates theme and sets or clears anchor', () {
      const base = MonthWidgetOptions(
        theme: WidgetSurfaceTheme.dark,
        anchorMonthKey: '2026-12',
      );
      expect(base.copyWith().anchorMonthKey, '2026-12');
      expect(
        base.copyWith(theme: WidgetSurfaceTheme.transparent).theme,
        WidgetSurfaceTheme.transparent,
      );
      expect(base.copyWith(anchorMonthKey: () => null).anchorMonthKey, isNull);
      expect(
        base.copyWith(anchorMonthKey: () => '2027-01').anchorMonthKey,
        '2027-01',
      );
    });

    test('load and save round-trip SharedPreferences', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      const options = MonthWidgetOptions(
        theme: WidgetSurfaceTheme.dark,
        anchorMonthKey: '2026-12',
      );
      await options.save();
      final loaded = await MonthWidgetOptions.load();
      expect(loaded.theme, WidgetSurfaceTheme.dark);
      expect(loaded.anchorMonthKey, '2026-12');

      await loaded.copyWith(anchorMonthKey: () => null).save();
      final reset = await MonthWidgetOptions.load();
      expect(reset.anchorMonthKey, isNull);
      expect(reset.theme, WidgetSurfaceTheme.dark);
    });

    test('parseMonthWidgetAction covers nav and day taps', () {
      expect(parseMonthWidgetAction(null), isNull);
      expect(parseMonthWidgetAction(''), isNull);
      expect(parseMonthWidgetAction('month')!.nav, MonthWidgetNav.today);
      expect(parseMonthWidgetAction('month/today')!.nav, MonthWidgetNav.today);
      expect(parseMonthWidgetAction('month/prev')!.nav, MonthWidgetNav.prev);
      expect(parseMonthWidgetAction('month/next')!.nav, MonthWidgetNav.next);
      final tap = parseMonthWidgetAction('month/day/2026-12-05')!;
      expect(tap.nav, MonthWidgetNav.day);
      expect(tap.day, DateTime(2026, 12, 5));
      expect(parseMonthWidgetAction('month/day/2026-02-30'), isNull);
      expect(parseMonthWidgetAction('month/day/2026-13-01'), isNull);
      expect(parseMonthWidgetAction('month/day/bogus'), isNull);
      expect(parseMonthWidgetAction('month/bogus'), isNull);
      expect(parseMonthWidgetAction('calendar/today'), isNull);
      expect(parseMonthWidgetAction('other/thing'), isNull);
    });
  });

  group('MatrixWidgetOptions', () {
    test('defaults to light theme and priority mode', () {
      const options = MatrixWidgetOptions();
      expect(options.theme, WidgetSurfaceTheme.light);
      expect(options.mode, MatrixMode.priority);
    });

    test('copyWith updates theme and mode', () {
      const base = MatrixWidgetOptions();
      final next = base.copyWith(
        theme: WidgetSurfaceTheme.dark,
        mode: MatrixMode.auto,
      );
      expect(next.theme, WidgetSurfaceTheme.dark);
      expect(next.mode, MatrixMode.auto);
      expect(next.copyWith().mode, MatrixMode.auto);
    });

    test('parseMode defaults missing to priority and parses names', () {
      expect(MatrixWidgetOptions.parseMode(null), MatrixMode.priority);
      expect(MatrixWidgetOptions.parseMode(''), MatrixMode.priority);
      expect(MatrixWidgetOptions.parseMode('priority'), MatrixMode.priority);
      expect(MatrixWidgetOptions.parseMode('auto'), MatrixMode.auto);
      expect(MatrixWidgetOptions.parseMode('unknown'), MatrixMode.auto);
    });

    test('load and save persist prefs keys', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      const options = MatrixWidgetOptions(
        theme: WidgetSurfaceTheme.dark,
        mode: MatrixMode.auto,
      );
      await options.save();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('matrix_widget_theme'), 'dark');
      expect(prefs.getString('matrix_widget_mode'), 'auto');
      final loaded = await MatrixWidgetOptions.load();
      expect(loaded.theme, WidgetSurfaceTheme.dark);
      expect(loaded.mode, MatrixMode.auto);
    });
  });

  group('HabitWidgetOptions', () {
    test('offers 7 and 30 day windows and sanitizes others', () {
      expect(habitCompletionWindowOptions, <int>[7, 30]);
      expect(HabitWidgetOptions.sanitizeWindow(7), 7);
      expect(HabitWidgetOptions.sanitizeWindow(30), 30);
      expect(HabitWidgetOptions.sanitizeWindow(14), 7);
      expect(HabitWidgetOptions.sanitizeWindow(0), 7);
      expect(HabitWidgetOptions.sanitizeWindow(-7), 7);
    });

    test('defaults and copyWith sanitize the window', () {
      const base = HabitWidgetOptions();
      expect(base.theme, WidgetSurfaceTheme.light);
      expect(base.completionWindowDays, 7);
      final next = base.copyWith(
        theme: WidgetSurfaceTheme.dark,
        completionWindowDays: 30,
      );
      expect(next.theme, WidgetSurfaceTheme.dark);
      expect(next.completionWindowDays, 30);
      expect(base.copyWith(completionWindowDays: 99).completionWindowDays, 7);
    });

    test('load and save round-trip SharedPreferences', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      const options = HabitWidgetOptions(
        theme: WidgetSurfaceTheme.transparent,
        completionWindowDays: 30,
      );
      await options.save();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('habit_widget_theme'), 'transparent');
      expect(prefs.getInt('habit_widget_completion_window'), 30);
      final loaded = await HabitWidgetOptions.load();
      expect(loaded.theme, WidgetSurfaceTheme.transparent);
      expect(loaded.completionWindowDays, 30);
    });
  });

  group('WidgetConfigStore', () {
    test('phase 1 config kinds are registered', () {
      expect(widgetConfigKinds['MatrixWidgetProvider'], 'listId');
      expect(widgetConfigKinds['MatrixCountsWidgetProvider'], 'listId');
      expect(widgetConfigKinds['HabitStreakWidgetProvider'], 'habitId');
      expect(widgetConfigKinds['HabitCompletionRateWidgetProvider'], 'habitId');
      expect(widgetConfigKinds['HabitHeatmapWidgetProvider'], 'habitId');
    });
  });

  group('HomeWidgetService encoding', () {
    test('encodeItems keeps compact JSON for simple rows', () {
      expect(
        HomeWidgetService.encodeItems([
          {'id': '1', 'title': 'a'},
          {'id': '2', 'title': 'b'},
        ]),
        '[{"id":"1","title":"a"},{"id":"2","title":"b"}]',
      );
      expect(HomeWidgetService.encodeItems(const []), '[]');
    });

    test('encodeItems escapes quotes, backslashes, and newlines', () {
      final items = [
        {'id': '1', 'title': 'say "hi" \\ and\nnewline'},
        {'id': '2', 'title': 'tab\there'},
      ];
      final encoded = HomeWidgetService.encodeItems(items);
      expect(encoded.contains('\n'), isFalse);
      final decoded = (jsonDecode(encoded) as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      expect(decoded[0]['title'], 'say "hi" \\ and\nnewline');
      expect(decoded[1]['title'], 'tab\there');
    });
  });

  group('HomeWidgetService payload helpers', () {
    test('setData saves prefixed keys without triggering update', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final calls = <MethodCall>[];
      const channel = MethodChannel('home_widget');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final service = HomeWidgetService();
      await service.setData('month_calendar', {
        'theme': 'dark',
        'year': '2026',
      });
      await service.setRaw('month_calendar_image', '');
      expect(calls.every((c) => c.method == 'saveWidgetData'), isTrue);
      final args = calls
          .map((c) => Map<String, dynamic>.from(c.arguments as Map))
          .toList();
      expect(args.map((a) => a['id']).toList(), [
        'month_calendar_theme',
        'month_calendar_year',
        'month_calendar_image',
      ]);
      expect(args.map((a) => a['data']).toList(), ['dark', '2026', '']);
    });

    test('setData and setRaw skip channel on unsupported hosts', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('home_widget');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            fail('unexpected channel call: ${call.method}');
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final service = HomeWidgetService();
      await service.setData('matrix', {'theme': 'light'});
      await service.setRaw('matrix_image', '');
    });
  });

  group('Week action predicates for phase 1', () {
    test('phase 1 actions override session restore', () {
      for (final action in <String>[
        'matrix',
        'tasks',
        'habits',
        'month',
        'month/today',
        'month/prev',
        'month/next',
        'month/day/2026-12-05',
        'matrix/open',
        'habit/abc',
      ]) {
        expect(widgetActionOverridesRestore(action), isTrue, reason: action);
      }
      expect(widgetActionOverridesRestore('other/thing'), isFalse);
    });

    test('month actions target calendar state', () {
      expect(widgetActionTargetsCalendar('month'), isTrue);
      expect(widgetActionTargetsCalendar('month/today'), isTrue);
      expect(widgetActionTargetsCalendar('month/prev'), isTrue);
      expect(widgetActionTargetsCalendar('month/next'), isTrue);
      expect(widgetActionTargetsCalendar('month/day/2026-12-05'), isTrue);
      expect(widgetActionTargetsCalendar('month/day/bogus'), isFalse);
      expect(widgetActionTargetsCalendar('matrix'), isFalse);
      expect(widgetActionTargetsCalendar('habits'), isFalse);
      expect(widgetActionTargetsCalendar('tasks'), isFalse);
    });
  });

  group('HomeWidgetRefreshService', () {
    test('refreshDefaults delegates to the binder refresh', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      var calls = 0;
      final service = HomeWidgetRefreshService(() async {
        calls++;
      });
      await service.refreshDefaults();
      expect(calls, 1);
    });

    test('refreshDefaults swallows binder errors', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final service = HomeWidgetRefreshService(() async {
        throw StateError('binder failed');
      });
      await service.refreshDefaults();
    });

    test('refreshDefaults skips the binder on unsupported hosts', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      var calls = 0;
      final service = HomeWidgetRefreshService(() async {
        calls++;
      });
      await service.refreshDefaults();
      expect(calls, 0);
    });
  });
}
