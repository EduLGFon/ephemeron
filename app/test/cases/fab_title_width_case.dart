import 'package:ephemeron/core/design/theme.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_task.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _now = DateTime(2026, 3, 4, 9, 20);

ThemeData _theme() =>
    EphemeronTheme.build(mode: 'light', platformBrightness: Brightness.light);

TaskList _list(String id, String name) => TaskList(
  id: id,
  name: name,
  sortOrder: 0,
  createdAt: 0,
  updatedAt: 0,
  dirty: false,
);

Widget _host({
  required List<Override> overrides,
  required Widget child,
  Size size = const Size(420, 900),
}) {
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      theme: _theme(),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
}

List<Override> _baseOverrides({List<TaskList> lists = const []}) {
  return <Override>[
    quickAddClockProvider.overrideWithValue(() => _now),
    quickAddLocaleProvider.overrideWithValue('en'),
    taskListsProvider.overrideWith((ref) => Stream.value(lists)),
    openTasksProvider(null)
        .overrideWith((ref) => const Stream<List<Task>>.empty()),
  ];
}

void main() {
  testWidgets('title field fills width up to list chip at 360/411/800dp', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final width in <double>[360, 411, 800]) {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;

      await tester.pumpWidget(
        _host(
          overrides: _baseOverrides(lists: [_list('l1', 'Work')]),
          child: const TaskQuickAddLayout(maximized: false),
          size: Size(width, 800),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.takeException(),
        isNull,
        reason: 'no overflow at ${width}dp',
      );

      final inputSize = tester.getSize(
        find.byKey(const ValueKey<String>('quick-create-input')),
      );
      expect(
        inputSize.width,
        greaterThan(120),
        reason: 'quick-create-input should fill row at ${width}dp',
      );
    }
  });
}
