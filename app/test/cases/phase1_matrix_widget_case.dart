import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/data/services/headless_widget_push.dart';
import 'package:ephemeron/data/services/home_widget_data_binder.dart';
import 'package:ephemeron/data/services/home_widget_service.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('matrix binder refresh does not throw', () async {
    SharedPreferences.setMockInitialValues({});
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

  test('matrix body uses priority names', () async {
    SharedPreferences.setMockInitialValues({});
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
  });

  test(
    'matrix binder pushes palette keys for matrix and matrix_counts',
    () async {
      SharedPreferences.setMockInitialValues({
        'matrix_widget_theme': 'dark',
        'settings.primaryColor': '#FFC2410C',
      });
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
      await container.read(homeWidgetDataBinderProvider).refreshAll();

      for (final prefix in ['matrix', 'matrix_counts']) {
        final d = svc.data[prefix];
        expect(d, isNotNull, reason: prefix);
        expect(d!['bg'], '#FF111110');
        expect(d['surface_alt'], isNotNull);
        expect(d['on_surface'], isNotNull);
        expect(d['on_surface_variant'], isNotNull);
        expect(d['outline'], isNotNull);
        expect(d['accent'], '#FFC2410C');
        expect(d['on_accent'], isNotNull);
        expect(d['accent_soft'], isNotNull);
        expect(d['is_dark'], '1');
        expect(d['theme'], 'dark');
        expect(d['mode'], 'priority');
      }
    },
  );

  test(
    'headless matrix push includes palette keys for matrix and matrix_counts',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final saved = <String, String>{};
      const channel = MethodChannel('home_widget');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'saveWidgetData') {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              final id = args['id'] as String?;
              final data = args['data'];
              if (id != null && data != null) {
                saved[id] = data.toString();
              }
            }
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      SharedPreferences.setMockInitialValues({
        'matrix_widget_theme': 'dark',
        'settings.primaryColor': '#FFC2410C',
      });

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async => db.close());
      final repo = TaskRepository(db);
      await repo.createTask(title: 'max task', priority: 4);

      await pushTaskWidgets(db);

      for (final prefix in ['matrix', 'matrix_counts']) {
        expect(saved['${prefix}_bg'], '#FF111110');
        expect(saved['${prefix}_surface_alt'], isNotNull);
        expect(saved['${prefix}_on_surface'], isNotNull);
        expect(saved['${prefix}_on_surface_variant'], isNotNull);
        expect(saved['${prefix}_outline'], isNotNull);
        expect(saved['${prefix}_accent'], '#FFC2410C');
        expect(saved['${prefix}_on_accent'], isNotNull);
        expect(saved['${prefix}_accent_soft'], isNotNull);
        expect(saved['${prefix}_is_dark'], '1');
        expect(saved['${prefix}_theme'], 'dark');
        expect(saved['${prefix}_mode'], 'priority');
      }
    },
  );
}

class _FakeWidgetService extends HomeWidgetService {
  final List<String> bodies = <String>[];
  final Map<String, Map<String, String>> data = <String, Map<String, String>>{};

  @override
  Future<void> updateByPrefix({
    required String keyPrefix,
    String? title,
    String? body,
    String? imagePath,
  }) async {
    if (body != null) bodies.add('$keyPrefix=$body');
  }

  @override
  Future<void> setData(String keyPrefix, Map<String, String> values) async {
    data[keyPrefix] = Map<String, String>.from(values);
  }
}
