import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/services/home_widget_data_binder.dart';
import 'package:ephemeron/data/services/headless_widget_push.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('month headless push does not throw on empty db', () async {
    final db = newTestDb();
    addTearDown(() => db.close());
    SharedPreferences.setMockInitialValues({});
    await pushMonthCalendarWidget(db);
  });

  test('binder refreshAll does not throw with month data', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    SharedPreferences.setMockInitialValues({
      'month_widget_anchor': 'not-a-month',
    });
    await container.read(homeWidgetDataBinderProvider).refreshAll();
  });

  test('month anchor shift and reset persist', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    SharedPreferences.setMockInitialValues({});
    final binder = container.read(homeWidgetDataBinderProvider);
    final shifted = await binder.shiftMonthWidgetAnchor(1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('month_widget_anchor'), isNotNull);
    expect(shifted.day, 1);
    await binder.resetMonthWidgetAnchor();
    expect(prefs.getString('month_widget_anchor'), isNull);
  });

  test('month headless push saves 42-day payload keys', () async {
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

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(() => db.close());
    SharedPreferences.setMockInitialValues({});
    final now = DateTime.now();
    final todayKey = dateKey(now);
    // Seed one timed event for today.
    final start = DateTime(now.year, now.month, now.day, 10, 0);
    final end = DateTime(now.year, now.month, now.day, 11, 0);
    await db
        .into(db.occurrenceCache)
        .insert(
          OccurrenceCacheCompanion.insert(
            id: 'occ1',
            eventId: 'evt1',
            title: const Value('Test Event'),
            colorId: const Value('9'),
            startUtc: start.toUtc().millisecondsSinceEpoch,
            endUtc: end.toUtc().millisecondsSinceEpoch,
            dayKey: todayKey,
            sourceType: const Value('event'),
          ),
        );
    // Seed one daily habit with a done log for today.
    await db
        .into(db.habits)
        .insert(
          HabitsCompanion.insert(
            id: 'h1',
            name: 'Test Habit',
            frequency: const Value('daily'),
            weekdaysMask: const Value(0),
            createdAt: now.millisecondsSinceEpoch,
            updatedAt: now.millisecondsSinceEpoch,
          ),
        );
    await db
        .into(db.habitLogs)
        .insert(
          HabitLogsCompanion.insert(
            id: 'log1',
            habitId: 'h1',
            dayKey: todayKey,
            done: const Value(true),
            amount: const Value(1),
            createdAt: now.millisecondsSinceEpoch,
            updatedAt: now.millisecondsSinceEpoch,
          ),
        );

    await pushMonthCalendarWidget(db);

    final args = calls
        .where((c) => c.method == 'saveWidgetData')
        .map((c) => Map<String, dynamic>.from(c.arguments as Map))
        .toList();
    final ids = args.map((a) => a['id'] as String).toList();
    expect(ids, contains('month_calendar_days'));
    expect(ids, contains('month_calendar_selected_key'));
    expect(ids, contains('month_calendar_bg'));
    expect(ids, contains('month_calendar_accent'));

    final selArg = args.firstWhere(
      (a) => a['id'] == 'month_calendar_selected_key',
    );
    expect(selArg['data'], todayKey);

    final daysArg = args.firstWhere((a) => a['id'] == 'month_calendar_days');
    final decoded =
        jsonDecode(daysArg['data'] as String) as Map<String, dynamic>;
    expect(decoded.length, 42);
    final todayEntry = decoded[todayKey] as Map<String, dynamic>;
    final events = todayEntry['events'] as List<dynamic>;
    expect(events.length, 1);
    final ev = events.first as Map<String, dynamic>;
    expect(ev['title'], 'Test Event');
    expect(ev['time'], '10:00');
    expect(ev['allDay'], false);
    expect(ev['color'], isA<String>());
    final habits = todayEntry['habits'] as List<dynamic>;
    expect(habits.length, 1);
    final hb = habits.first as Map<String, dynamic>;
    expect(hb['name'], 'Test Habit');
    expect(hb['done'], true);
    expect(hb['skipped'], false);
  });

  test('binder refreshAll saves 42-day month payload keys', () async {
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

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    SharedPreferences.setMockInitialValues({});
    final now = DateTime.now();
    final todayKey = dateKey(now);
    final start = DateTime(now.year, now.month, now.day, 10, 0);
    final end = DateTime(now.year, now.month, now.day, 11, 0);
    await db
        .into(db.occurrenceCache)
        .insert(
          OccurrenceCacheCompanion.insert(
            id: 'occ2',
            eventId: 'evt2',
            title: const Value('Binder Event'),
            colorId: const Value('9'),
            startUtc: start.toUtc().millisecondsSinceEpoch,
            endUtc: end.toUtc().millisecondsSinceEpoch,
            dayKey: todayKey,
            sourceType: const Value('event'),
          ),
        );
    await db
        .into(db.habits)
        .insert(
          HabitsCompanion.insert(
            id: 'h2',
            name: 'Binder Habit',
            frequency: const Value('daily'),
            weekdaysMask: const Value(0),
            createdAt: now.millisecondsSinceEpoch,
            updatedAt: now.millisecondsSinceEpoch,
          ),
        );

    await container.read(homeWidgetDataBinderProvider).refreshAll();

    final args = calls
        .where((c) => c.method == 'saveWidgetData')
        .map((c) => Map<String, dynamic>.from(c.arguments as Map))
        .toList();
    final ids = args.map((a) => a['id'] as String).toList();
    expect(ids, contains('month_calendar_days'));
    expect(ids, contains('month_calendar_selected_key'));
    expect(ids, contains('month_calendar_bg'));
    expect(ids, contains('month_calendar_accent'));

    final selArg = args.firstWhere(
      (a) => a['id'] == 'month_calendar_selected_key',
    );
    expect(selArg['data'], todayKey);

    final daysArg = args.firstWhere((a) => a['id'] == 'month_calendar_days');
    final decoded =
        jsonDecode(daysArg['data'] as String) as Map<String, dynamic>;
    expect(decoded.length, 42);
    final todayEntry = decoded[todayKey] as Map<String, dynamic>;
    final events = todayEntry['events'] as List<dynamic>;
    expect(events.length, 1);
    expect((events.first as Map<String, dynamic>)['title'], 'Binder Event');
    final habits = todayEntry['habits'] as List<dynamic>;
    expect(habits.length, 1);
    expect((habits.first as Map<String, dynamic>)['name'], 'Binder Habit');
  });

  test(
    'month selected_key non-current month falls back to first day',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final calls = <MethodCall>[];
      const channel = MethodChannel('home_widget');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'getWidgetData') return null;
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());
      SharedPreferences.setMockInitialValues({
        'month_widget_anchor': '2026-11',
      });
      await pushMonthCalendarWidget(db);

      final args = calls
          .where((c) => c.method == 'saveWidgetData')
          .map((c) => Map<String, dynamic>.from(c.arguments as Map))
          .toList();
      final selArg = args.firstWhere(
        (a) => a['id'] == 'month_calendar_selected_key',
      );
      expect(selArg['data'], '2026-11-01');
    },
  );

  test(
    'month selected_key previous outside shown month falls back to today',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final now = DateTime.now();
      final todayKey = dateKey(now);
      final calls = <MethodCall>[];
      const channel = MethodChannel('home_widget');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'getWidgetData') {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              if (args['id'] == 'month_calendar_selected_key') {
                return '2020-01-01';
              }
              return null;
            }
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());
      SharedPreferences.setMockInitialValues({});
      await pushMonthCalendarWidget(db);

      final args = calls
          .where((c) => c.method == 'saveWidgetData')
          .map((c) => Map<String, dynamic>.from(c.arguments as Map))
          .toList();
      final selArg = args.firstWhere(
        (a) => a['id'] == 'month_calendar_selected_key',
      );
      expect(selArg['data'], todayKey);
    },
  );
}
