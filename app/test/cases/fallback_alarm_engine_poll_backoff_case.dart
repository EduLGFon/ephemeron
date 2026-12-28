import 'dart:async';

import 'package:drift/native.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/alarms/application/alarm_providers.dart';
import 'package:ephemeron/features/alarms/data/alarm_repository.dart';
import 'package:ephemeron/features/alarms/data/fallback_alarm_engine.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

late AppDatabase _engineDb;

/// Fake repository for the fallback engine: it scripts the rows the poll
/// loop observes and records the calls the engine makes on it.
class _FakeEngineRepo extends AlarmRepository {
  _FakeEngineRepo() : super(_engineDb);

  int dueCalls = 0;
  final List<String> firedIds = <String>[];
  int reconcileCalls = 0;
  final List<AlarmsIndexData> dueQueue = <AlarmsIndexData>[];
  Future<List<AlarmsIndexData>>? dueGate;
  final List<({int code, int minutes})> snoozes = [];

  @override
  Future<int> reconcileOverdue({
    required int nowMs,
    int firedGraceMs = 2 * msPerMinute,
    int? activeRequestCode,
  }) async {
    reconcileCalls++;
    return 0;
  }

  @override
  Future<List<AlarmsIndexData>> dueAlarms() {
    dueCalls++;
    final gate = dueGate;
    if (gate != null) {
      dueGate = null;
      return gate;
    }
    if (dueQueue.isNotEmpty) {
      return Future.value(<AlarmsIndexData>[dueQueue.removeAt(0)]);
    }
    return Future.value(const <AlarmsIndexData>[]);
  }

  @override
  Future<void> markFired(String id) async {
    firedIds.add(id);
  }

  @override
  Future<void> snoozeRequest(int requestCode, {int minutes = 10}) async {
    snoozes.add((code: requestCode, minutes: minutes));
  }
}

/// A reminder row: the engine shows it as a snack bar and resets the poll
/// interval to the base 20 s.
AlarmsIndexData _reminderRow() => AlarmsIndexData(
  id: 'engine-row-1',
  sourceType: 'task',
  sourceId: 'task-1',
  fireAtUtc: 0,
  state: 'scheduled',
  kind: 'reminder',
  title: 'Test reminder',
);

Widget _engineApp(_FakeEngineRepo repo) {
  return ProviderScope(
    overrides: [alarmRepositoryProvider.overrideWithValue(repo)],
    child: MaterialApp(
      home: Scaffold(body: AlarmListener(child: const SizedBox.shrink())),
    ),
  );
}

/// Advances the fake clock by [maxSeconds] whole seconds and returns the
/// second at which each new repo check ran, counted from the first second.
Future<List<int>> _recordCheckSteps(
  WidgetTester tester,
  _FakeEngineRepo repo,
  int maxSeconds,
) async {
  final steps = <int>[];
  var last = repo.dueCalls;
  for (var s = 1; s <= maxSeconds; s++) {
    await tester.pump(const Duration(seconds: 1));
    if (repo.dueCalls > last) {
      last = repo.dueCalls;
      steps.add(s);
    }
  }
  return steps;
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    _engineDb = AppDatabase.forTesting(NativeDatabase.memory());
  });
  tearDownAll(() async {
    await _engineDb.close();
  });
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => null,
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('AlarmListener poll backoff', () {
    testWidgets('idle backoff never exceeds 60s', (tester) async {
      final repo = _FakeEngineRepo();
      await tester.pumpWidget(_engineApp(repo));
      await tester.pump();
      expect(repo.dueCalls, 1);
      expect(repo.reconcileCalls, 1);

      final steps = await _recordCheckSteps(tester, repo, 200);
      expect(steps, [60, 120, 180]);
    });

    testWidgets('detecting a due alarm resets backoff to the base interval', (
      tester,
    ) async {
      final repo = _FakeEngineRepo()..dueQueue.add(_reminderRow());
      await tester.pumpWidget(_engineApp(repo));
      await tester.pump();
      expect(repo.dueCalls, 1);
      expect(repo.firedIds, ['engine-row-1']);

      final steps = await _recordCheckSteps(tester, repo, 200);
      expect(steps.first, 20);
      for (var i = 1; i < steps.length; i++) {
        expect(steps[i] - steps[i - 1], lessThanOrEqualTo(60));
      }
    });

    testWidgets('fallback ring auto-snoozes after 30 seconds', (tester) async {
      final repo = _FakeEngineRepo()
        ..dueQueue.add(
          AlarmsIndexData(
            id: 'alarm-1',
            sourceType: 'task',
            sourceId: 'task-1',
            fireAtUtc: 0,
            state: 'scheduled',
            kind: 'alarm',
            preset: 'full_long',
            title: 'Wake up',
            requestCode: 88,
          ),
        );
      await tester.pumpWidget(_engineApp(repo));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Wake up'), findsOneWidget);
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(repo.snoozes, [(code: 88, minutes: 10)]);
      expect(find.text('Wake up'), findsNothing);
    });

    testWidgets('no new periodic Timer is scheduled after dispose', (
      tester,
    ) async {
      final gate = Completer<List<AlarmsIndexData>>();
      final repo = _FakeEngineRepo()..dueGate = gate.future;
      await tester.pumpWidget(_engineApp(repo));
      await tester.pump();
      expect(repo.dueCalls, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      gate.complete(const <AlarmsIndexData>[]);
      await tester.pump();

      final steps = await _recordCheckSteps(tester, repo, 300);
      expect(repo.dueCalls, 1);
      expect(steps, isEmpty);
    });
  });
}
