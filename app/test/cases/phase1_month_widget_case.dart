import 'package:drift/drift.dart' hide isNull;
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
    SharedPreferences.setMockInitialValues({});
    await container.read(homeWidgetDataBinderProvider).refreshAll();
  });
}
