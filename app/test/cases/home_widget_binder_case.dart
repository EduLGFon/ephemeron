import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/services/home_widget_data_binder.dart';
import 'package:ephemeron/data/services/home_widget_service.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('encodeItems produces JSON array', () {
    final out = HomeWidgetService.encodeItems([
      {'id': '1', 'title': 'a'},
      {'id': '2', 'title': 'b'},
    ]);
    expect(out, '[{"id":"1","title":"a"},{"id":"2","title":"b"}]');
  });

  test('binder refreshAll does not throw', () async {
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

  test('matrix widget uses priority names not raw P numbers', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final svc = _FakeWidgetService();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        homeWidgetServiceProvider.overrideWithValue(svc),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    final repo = container.read(taskRepositoryProvider);
    await repo.createTask(title: 'max task', priority: 4);
    await repo.createTask(title: 'none task', priority: 0);
    await container.read(homeWidgetDataBinderProvider).refreshAll();
    final matrix = svc.bodies.where((b) => b.startsWith('matrix=')).join(' ');
    expect(matrix, contains('Max'));
    expect(matrix, contains('Unclassified'));
    expect(matrix, isNot(contains('P4')));
    expect(matrix, isNot(contains('P0')));
    expect(matrix, isNot(contains('P1')));
  });
}

class _FakeWidgetService extends HomeWidgetService {
  final List<String> bodies = <String>[];

  @override
  Future<void> updateByPrefix({
    required String keyPrefix,
    String? title,
    String? body,
    String? imagePath,
  }) async {
    if (body != null) bodies.add('$keyPrefix=$body');
  }
}
