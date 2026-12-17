import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/services/home_widget_callback.dart';
import 'package:ephemeron/data/services/home_widget_data_binder.dart';
import 'package:ephemeron/data/services/headless_widget_push.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('phase1 wiring: parseToggleUri handles toggles', () {
    expect(
      parseToggleUri(Uri.parse('ephemeron://toggle/task/a'))!.kind,
      'task',
    );
    expect(
      parseToggleUri(Uri.parse('ephemeron://toggle/habit/b'))!.kind,
      'habit',
    );
    expect(parseToggleUri(null), isNull);
  });

  test('phase1 wiring: headless collection helper escapes JSON', () {
    final out = encodeCollectionItems([
      {'id': '1', 'title': 'a"b'},
    ]);
    expect(out, contains(r'\"'));
  });

  test('phase1 wiring: headless push does not throw on empty db', () async {
    final db = newTestDb();
    addTearDown(() => db.close());
    SharedPreferences.setMockInitialValues({});
    await pushAllHeadlessWidgets(db);
  });

  test('phase1 wiring: binder refreshAll does not throw', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await container.read(homeWidgetDataBinderProvider).refreshAll();
  });
}
