import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/services/home_widget_data_binder.dart';
import 'package:ephemeron/data/services/headless_widget_push.dart';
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
}
