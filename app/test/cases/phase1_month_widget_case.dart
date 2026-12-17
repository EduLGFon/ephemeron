import 'dart:convert';

import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/services/home_widget_data_binder.dart';
import 'package:ephemeron/data/services/headless_widget_push.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
    await pushMonthCalendarWidget(db);

    final args = calls
        .where((c) => c.method == 'saveWidgetData')
        .map((c) => Map<String, dynamic>.from(c.arguments as Map))
        .toList();
    final ids = args.map((a) => a['id'] as String).toList();
    expect(ids, contains('month_calendar_days'));
    expect(ids, contains('month_calendar_selected_key'));
    // palette keys
    expect(ids, contains('month_calendar_bg'));
    expect(ids, contains('month_calendar_accent'));

    final daysArg = args.firstWhere((a) => a['id'] == 'month_calendar_days');
    final decoded =
        jsonDecode(daysArg['data'] as String) as Map<String, dynamic>;
    expect(decoded, isNotEmpty);
    final first = decoded.values.first as Map<String, dynamic>;
    expect(first, containsPair('events', isA<List>()));
    expect(first, containsPair('habits', isA<List>()));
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

    final daysArg = args.firstWhere((a) => a['id'] == 'month_calendar_days');
    final decoded =
        jsonDecode(daysArg['data'] as String) as Map<String, dynamic>;
    expect(decoded, isNotEmpty);
    final first = decoded.values.first as Map<String, dynamic>;
    expect(first, containsPair('events', isA<List>()));
    expect(first, containsPair('habits', isA<List>()));
  });
}
