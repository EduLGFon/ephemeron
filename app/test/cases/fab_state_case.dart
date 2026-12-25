import 'dart:convert';

import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

import '../support/test_fixtures.dart';

import 'package:ephemeron/domain/alarms/alarm_preset.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_create.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_state.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime(2026, 3, 4, 9, 20); // Wednesday

ProviderContainer _container({DateTime? now, String locale = 'en'}) {
  final fixed = now ?? _now;
  final container = ProviderContainer(
    overrides: <Override>[
      quickAddClockProvider.overrideWithValue(() => fixed),
      quickAddLocaleProvider.overrideWithValue(locale),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

QuickAddController _controller({DateTime? now, String locale = 'en'}) {
  return _container(
    now: now,
    locale: locale,
  ).read(quickAddControllerProvider.notifier);
}

final _refProvider = Provider<Ref>((ref) => ref);

Calendar _reopenCalendar(String id, String name) => Calendar(
  id: id,
  name: name,
  enabled: true,
  readOnly: false,
  source: 'local',
  createdAt: 0,
  updatedAt: 0,
  dirty: false,
  shared: false,
);

TaskList _reopenList(String id, String name) => TaskList(
  id: id,
  name: name,
  sortOrder: 0,
  createdAt: 0,
  updatedAt: 0,
  dirty: false,
);

HabitSection _reopenSection(String id, String name) =>
    HabitSection(id: id, name: name, sortOrder: 0, createdAt: 0, updatedAt: 0);

Folder _reopenFolder(String id, String name) => Folder(
  id: id,
  parentId: null,
  name: name,
  sortOrder: 0,
  createdAt: 0,
  updatedAt: 0,
);

/// Minimal pill host for the reopen-during-close widget test, mirroring the
/// loose (non-FAB-slot) hosting used by the shell tests.
Widget _reopenHost(WidgetTester tester) {
  tester.view.physicalSize = const Size(420, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  return ProviderScope(
    overrides: <Override>[
      quickAddClockProvider.overrideWithValue(() => _now),
      quickAddLocaleProvider.overrideWithValue('en'),
      calendarsProvider.overrideWith(
        (ref) => Stream.value(<Calendar>[_reopenCalendar('cal1', 'Personal')]),
      ),
      taskListsProvider.overrideWith(
        (ref) => Stream.value(<TaskList>[_reopenList('l1', 'Work')]),
      ),
      habitSectionsProvider.overrideWith(
        (ref) => Stream.value(<HabitSection>[_reopenSection('s1', 'Morning')]),
      ),
      foldersProvider(null).overrideWith(
        (ref) => Stream.value(<Folder>[_reopenFolder('f1', 'Ideas')]),
      ),
      openTasksProvider(null).overrideWith((ref) => const Stream.empty()),
      habitsProvider(false).overrideWith((ref) => const Stream.empty()),
    ],
    child: const MaterialApp(
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: Size(420, 900)),
        child: Scaffold(
          body: Align(alignment: Alignment.bottomCenter, child: QuickAddPill()),
        ),
      ),
    ),
  );
}

void main() {
  group('draft defaults', () {
    test('defaults match each type', () {
      final event = QuickAddDraft.defaults(QuickAddKind.event, _now);
      expect(event, isA<EventDraft>());
      event as EventDraft;
      expect(event.title, '');
      expect(event.description, '');
      expect(event.calendarId, isNull);
      expect(event.isAllDay, isFalse);
      expect(event.date, DateTime(2026, 3, 4));
      expect(event.startMinute, 10 * 60);
      expect(event.durationMin, 60);
      expect(event.allDayDays, 1);
      expect(event.reminderMinutes, const <int>[10]);
      expect(event.alarmPreset, AlarmPreset.notification);

      final task = QuickAddDraft.defaults(QuickAddKind.task, _now);
      expect(task, isA<TaskDraft>());
      task as TaskDraft;
      expect(task.title, '');
      expect(task.notes, '');
      expect(task.dueDate, isNull);
      expect(task.dueTimeMinute, isNull);
      expect(task.plannedDate, isNull);
      expect(task.durationMin, isNull);
      expect(task.priority, 0);
      expect(task.pinned, isFalse);
      expect(task.tags, isEmpty);
      expect(task.reminderMinutes, const <int>[10]);
      expect(task.alarmPreset, AlarmPreset.notification);

      final habit = QuickAddDraft.defaults(QuickAddKind.habit, _now);
      expect(habit, isA<HabitDraft>());
      habit as HabitDraft;
      expect(habit.name, '');
      expect(habit.frequency, 'daily');
      expect(habit.weekdaysMask, 0);
      expect(habit.goalType, 'check');
      expect(habit.startDate, DateTime(2026, 3, 4));
      expect(habit.reminderMinute, isNull);
      expect(habit.alarmPreset, AlarmPreset.notification);

      final note = QuickAddDraft.defaults(QuickAddKind.note, _now);
      expect(note, isA<NoteDraft>());
      note as NoteDraft;
      expect(note.title, '');
      expect(note.body, '');
      expect(note.folderId, isNull);
      expect(note.pinned, isFalse);

      final countdown = QuickAddDraft.defaults(QuickAddKind.countdown, _now);
      expect(countdown, isA<CountdownDraft>());
      countdown as CountdownDraft;
      expect(countdown.title, '');
      expect(countdown.notes, '');
      expect(countdown.targetDate, DateTime(2026, 3, 4));
      expect(countdown.yearlyRepeat, isFalse);
      expect(countdown.showAge, isFalse);
      expect(countdown.alertOffsetDays, 3);
      expect(countdown.alertTimeMinute, 9 * 60);
      expect(countdown.alarmPreset, AlarmPreset.notification);
    });

    test('next full hour wraps within the day', () {
      expect(nextFullHourMinute(DateTime(2026, 3, 4, 9, 20)), 10 * 60);
      expect(nextFullHourMinute(DateTime(2026, 3, 4, 9, 0)), 10 * 60);
      expect(nextFullHourMinute(DateTime(2026, 3, 4, 23, 10)), 0);
    });
  });

  group('draft copyWith', () {
    test('EventDraft covers every field and clears nullables', () {
      final base = EventDraft.defaults(_now);
      final copy = base.copyWith(
        title: 'Title',
        description: 'Description',
        calendarId: 'cal-1',
        isAllDay: true,
        date: DateTime(2026, 4, 1),
        startMinute: 5 * 60 + 30,
        durationMin: 90,
        allDayDays: 3,
        rrule: 'FREQ=DAILY',
        timezone: 'Europe/Lisbon',
        location: 'Room',
        colorId: '5',
        createMeet: true,
        guests: const <String>['a@example.com'],
        reminderMinutes: const <int>[0, 30],
        alarmPreset: AlarmPreset.fullScreenLong,
      );
      expect(copy.title, 'Title');
      expect(copy.description, 'Description');
      expect(copy.calendarId, 'cal-1');
      expect(copy.isAllDay, isTrue);
      expect(copy.date, DateTime(2026, 4, 1));
      expect(copy.startMinute, 330);
      expect(copy.durationMin, 90);
      expect(copy.allDayDays, 3);
      expect(copy.rrule, 'FREQ=DAILY');
      expect(copy.timezone, 'Europe/Lisbon');
      expect(copy.location, 'Room');
      expect(copy.colorId, '5');
      expect(copy.createMeet, isTrue);
      expect(copy.guests, const <String>['a@example.com']);
      expect(copy.reminderMinutes, const <int>[0, 30]);
      expect(copy.alarmPreset, AlarmPreset.fullScreenLong);

      final cleared = copy.copyWith(
        calendarId: null,
        rrule: null,
        timezone: null,
        colorId: null,
      );
      expect(cleared.calendarId, isNull);
      expect(cleared.rrule, isNull);
      expect(cleared.timezone, isNull);
      expect(cleared.colorId, isNull);
    });

    test('TaskDraft covers every field and clears nullables', () {
      final base = TaskDraft.defaults(_now);
      final copy = base.copyWith(
        title: 'Task',
        notes: 'Notes',
        listId: 'list-1',
        dueTimeMinute: 8 * 60,
        dueDate: DateTime(2026, 4, 2),
        plannedDate: DateTime(2026, 4, 3),
        plannedStartMinute: 9 * 60,
        plannedEndMinute: 10 * 60,
        durationMin: 60,
        priority: 3,
        rrule: 'FREQ=WEEKLY',
        pinned: true,
        tags: const <String>['a', 'b'],
        parentId: 'parent-1',
        reminderMinutes: const <int>[5],
        alarmPreset: AlarmPreset.fullScreenShort,
      );
      expect(copy.title, 'Task');
      expect(copy.notes, 'Notes');
      expect(copy.listId, 'list-1');
      expect(copy.dueTimeMinute, 480);
      expect(copy.dueDate, DateTime(2026, 4, 2));
      expect(copy.plannedDate, DateTime(2026, 4, 3));
      expect(copy.plannedStartMinute, 540);
      expect(copy.plannedEndMinute, 600);
      expect(copy.durationMin, 60);
      expect(copy.priority, 3);
      expect(copy.rrule, 'FREQ=WEEKLY');
      expect(copy.pinned, isTrue);
      expect(copy.tags, const <String>['a', 'b']);
      expect(copy.parentId, 'parent-1');
      expect(copy.reminderMinutes, const <int>[5]);
      expect(copy.alarmPreset, AlarmPreset.fullScreenShort);

      final cleared = copy.copyWith(
        listId: null,
        dueTimeMinute: null,
        dueDate: null,
        plannedDate: null,
        plannedStartMinute: null,
        plannedEndMinute: null,
        durationMin: null,
        rrule: null,
        parentId: null,
      );
      expect(cleared.listId, isNull);
      expect(cleared.dueTimeMinute, isNull);
      expect(cleared.dueDate, isNull);
      expect(cleared.plannedDate, isNull);
      expect(cleared.plannedStartMinute, isNull);
      expect(cleared.plannedEndMinute, isNull);
      expect(cleared.durationMin, isNull);
      expect(cleared.rrule, isNull);
      expect(cleared.parentId, isNull);
    });

    test('HabitDraft covers every field and clears nullables', () {
      final base = HabitDraft.defaults(_now);
      final copy = base.copyWith(
        name: 'Habit',
        sectionId: 'section-1',
        frequency: 'weekly',
        weekdaysMask: 0x1F,
        weeklyTarget: 5,
        intervalDays: 2,
        goalType: 'count',
        goalAmount: 10,
        unit: 'pages',
        increment: 2,
        goalDurationDays: 30,
        startDate: DateTime(2026, 4, 4),
        reminderMinute: 7 * 60,
        alarmPreset: AlarmPreset.fullScreenLong,
      );
      expect(copy.name, 'Habit');
      expect(copy.title, 'Habit');
      expect(copy.sectionId, 'section-1');
      expect(copy.frequency, 'weekly');
      expect(copy.weekdaysMask, 0x1F);
      expect(copy.weeklyTarget, 5);
      expect(copy.intervalDays, 2);
      expect(copy.goalType, 'count');
      expect(copy.goalAmount, 10);
      expect(copy.unit, 'pages');
      expect(copy.increment, 2);
      expect(copy.goalDurationDays, 30);
      expect(copy.startDate, DateTime(2026, 4, 4));
      expect(copy.reminderMinute, 420);
      expect(copy.alarmPreset, AlarmPreset.fullScreenLong);

      final cleared = copy.copyWith(
        sectionId: null,
        weeklyTarget: null,
        intervalDays: null,
        goalType: null,
        goalAmount: null,
        unit: null,
        increment: null,
        goalDurationDays: null,
        reminderMinute: null,
      );
      expect(cleared.sectionId, isNull);
      expect(cleared.weeklyTarget, isNull);
      expect(cleared.intervalDays, isNull);
      expect(cleared.goalType, isNull);
      expect(cleared.goalAmount, isNull);
      expect(cleared.unit, isNull);
      expect(cleared.increment, isNull);
      expect(cleared.goalDurationDays, isNull);
      expect(cleared.reminderMinute, isNull);
    });

    test('NoteDraft covers every field and clears folderId', () {
      final base = NoteDraft.defaults(_now);
      final copy = base.copyWith(
        title: 'Note',
        body: 'Body',
        folderId: 'folder-1',
        pinned: true,
      );
      expect(copy.title, 'Note');
      expect(copy.body, 'Body');
      expect(copy.folderId, 'folder-1');
      expect(copy.pinned, isTrue);
      expect(copy.copyWith(folderId: null).folderId, isNull);
    });

    test('CountdownDraft covers every field and clears links', () {
      final base = CountdownDraft.defaults(_now);
      final copy = base.copyWith(
        title: 'Countdown',
        notes: 'Notes',
        targetDate: DateTime(2026, 12, 31),
        yearlyRepeat: true,
        showAge: true,
        alertOffsetDays: 7,
        alertTimeMinute: 8 * 60,
        alarmPreset: AlarmPreset.fullScreenShort,
        linkedType: 'event',
        linkedId: 'event-1',
      );
      expect(copy.title, 'Countdown');
      expect(copy.notes, 'Notes');
      expect(copy.targetDate, DateTime(2026, 12, 31));
      expect(copy.yearlyRepeat, isTrue);
      expect(copy.showAge, isTrue);
      expect(copy.alertOffsetDays, 7);
      expect(copy.alertTimeMinute, 480);
      expect(copy.alarmPreset, AlarmPreset.fullScreenShort);
      expect(copy.linkedType, 'event');
      expect(copy.linkedId, 'event-1');

      final cleared = copy.copyWith(linkedType: null, linkedId: null);
      expect(cleared.linkedType, isNull);
      expect(cleared.linkedId, isNull);
    });

    test('copyWithTitle maps to the title field of every draft', () {
      expect(EventDraft.defaults(_now).copyWithTitle('e').title, 'e');
      expect(TaskDraft.defaults(_now).copyWithTitle('t').title, 't');
      expect(HabitDraft.defaults(_now).copyWithTitle('h').title, 'h');
      expect(NoteDraft.defaults(_now).copyWithTitle('n').title, 'n');
      expect(CountdownDraft.defaults(_now).copyWithTitle('c').title, 'c');
    });
  });

  group('state', () {
    test('QuickAddState copyWith updates fields and clears error', () {
      final state = QuickAddState(
        kind: QuickAddKind.task,
        draft: TaskDraft.defaults(_now),
        error: 'save_failed',
      );
      final next = state.copyWith(plainTitle: 'Title', busy: true, error: null);
      expect(next.plainTitle, 'Title');
      expect(next.busy, isTrue);
      expect(next.error, isNull);
      expect(next.kind, QuickAddKind.task);
      expect(next.maximized, isFalse);
    });

    test('controller starts as a task draft with an empty title', () {
      final c = _controller();
      expect(c.kind, QuickAddKind.task);
      expect(c.state.draft, isA<TaskDraft>());
      expect(c.state.plainTitle, '');
      expect(c.state.tokens, isEmpty);
      expect(c.state.userSet, isEmpty);
      expect(c.state.maximized, isFalse);
      expect(c.state.busy, isFalse);
      expect(c.state.error, isNull);
      expect(c.canSubmit, isFalse);
    });

    test('setPlainTitle keeps the draft title in sync', () {
      final c = _controller();
      c.setPlainTitle('Buy milk');
      expect(c.state.plainTitle, 'Buy milk');
      expect(c.state.draft.title, 'Buy milk');
      expect(c.canSubmit, isTrue);
    });

    test('canSubmit accepts a note with only a body', () {
      final c = _controller();
      c.setKind(QuickAddKind.note);
      expect(c.canSubmit, isFalse);
      c.updateDraft((draft) => (draft as NoteDraft).copyWith(body: 'Body'));
      expect(c.canSubmit, isTrue);
      c.updateDraft((draft) => (draft as NoteDraft).copyWith(body: '   '));
      expect(c.canSubmit, isFalse);
    });

    test('setKind preserves shared fields and resets type-specific ones', () {
      final c = _controller();
      c.setKind(QuickAddKind.event);
      c.setPlainTitle('Planning');
      c.updateDraft((draft) {
        final event = draft as EventDraft;
        return event.copyWith(
          description: 'Agenda',
          date: DateTime(2026, 3, 10),
          startMinute: 14 * 60,
          durationMin: 45,
          rrule: 'FREQ=WEEKLY',
          alarmPreset: AlarmPreset.fullScreenShort,
          location: 'Room 1',
          guests: const <String>['a@example.com'],
        );
      });
      c.setMaximized(true);

      c.setKind(QuickAddKind.task);
      final task = c.state.draft as TaskDraft;
      expect(task.title, 'Planning');
      expect(task.notes, 'Agenda');
      expect(task.dueDate, DateTime(2026, 3, 10));
      expect(task.dueTimeMinute, 14 * 60);
      expect(task.durationMin, 45);
      expect(task.rrule, 'FREQ=WEEKLY');
      expect(task.alarmPreset, AlarmPreset.fullScreenShort);
      expect(task.tags, isEmpty);
      expect(task.priority, 0);
      expect(task.listId, isNull);
      expect(task.plannedDate, isNull);
      expect(c.state.maximized, isTrue);
      expect(c.state.plainTitle, 'Planning');

      c.setKind(QuickAddKind.habit);
      final habit = c.state.draft as HabitDraft;
      expect(habit.name, 'Planning');
      expect(habit.startDate, DateTime(2026, 3, 10));
      expect(habit.reminderMinute, 14 * 60);
      expect(habit.frequency, 'weekly');
      expect(habit.alarmPreset, AlarmPreset.fullScreenShort);
      expect(habit.sectionId, isNull);
      expect(c.state.maximized, isTrue);
    });

    test('setKind preserves note body as task notes and back', () {
      final c = _controller();
      c.setKind(QuickAddKind.note);
      c.setPlainTitle('Idea');
      c.updateDraft(
        (draft) => (draft as NoteDraft).copyWith(
          body: 'Body text',
          folderId: 'folder-1',
          pinned: true,
        ),
      );
      c.setKind(QuickAddKind.task);
      final task = c.state.draft as TaskDraft;
      expect(task.title, 'Idea');
      expect(task.notes, 'Body text');
      expect(task.pinned, isFalse);
      expect(task.listId, isNull);

      c.setKind(QuickAddKind.note);
      final note = c.state.draft as NoteDraft;
      expect(note.title, 'Idea');
      expect(note.body, 'Body text');
      expect(note.folderId, isNull);
      expect(note.pinned, isFalse);
    });

    test('commitText applies English tokens and strips them', () {
      final c = _controller();
      final plain = c.commitText(
        'Dentist tomorrow 14h 1h daily -p1 #health ~errands',
      );
      expect(plain, 'Dentist');
      expect(c.state.plainTitle, 'Dentist');
      final draft = c.state.draft as TaskDraft;
      expect(draft.title, 'Dentist');
      expect(draft.dueDate, DateTime(2026, 3, 5));
      expect(draft.dueTimeMinute, 14 * 60);
      expect(draft.durationMin, 60);
      expect(draft.rrule, 'FREQ=DAILY');
      expect(draft.priority, 4);
      expect(draft.tags, const <String>['health']);
      expect(draft.listId, 'errands');
      expect(c.state.userSet, isEmpty);
      expect(c.state.tokens.map((token) => token.raw).toList(), <String>[
        'tomorrow',
        '14h',
        '1h',
        'daily',
        '-p1',
        '#health',
        '~errands',
      ]);
      expect(c.state.tokens.first.label, 'Tomorrow');
    });

    test('commitText applies Portuguese tokens when locale is pt', () {
      final c = _controller(locale: 'pt');
      final plain = c.commitText('Dentista amanhã 14h diário');
      expect(plain, 'Dentista');
      final draft = c.state.draft as TaskDraft;
      expect(draft.dueDate, DateTime(2026, 3, 5));
      expect(draft.dueTimeMinute, 14 * 60);
      expect(draft.rrule, 'FREQ=DAILY');
      expect(c.state.tokens.map((token) => token.raw).toList(), <String>[
        'amanhã',
        '14h',
        'diário',
      ]);
    });

    test('commitText respects userSet precedence', () {
      final c = _controller();
      c.updateDraft(
        (draft) => (draft as TaskDraft).copyWith(dueDate: DateTime(2026, 3, 9)),
        userField: FabField.date,
      );
      final plain = c.commitText('Dentist tomorrow 14h');
      expect(plain, 'Dentist');
      final draft = c.state.draft as TaskDraft;
      expect(draft.dueDate, DateTime(2026, 3, 9));
      expect(draft.dueTimeMinute, 14 * 60);
      expect(c.state.userSet, contains(FabField.date));
      expect(c.state.tokens.length, 2);
    });

    test('commitText applies multiple tokens in textual order', () {
      final c = _controller();
      final plain = c.commitText('Buy milk tomorrow 9h');
      expect(plain, 'Buy milk');
      final draft = c.state.draft as TaskDraft;
      expect(draft.dueDate, DateTime(2026, 3, 5));
      expect(draft.dueTimeMinute, 9 * 60);
      expect(c.state.tokens.map((token) => token.raw).toList(), <String>[
        'tomorrow',
        '9h',
      ]);
    });

    test('commitText leaves unsupported tokens in the plain text', () {
      final c = _controller();
      c.setKind(QuickAddKind.note);
      final plain = c.commitText('Idea tomorrow');
      expect(plain, 'Idea tomorrow');
      expect(c.state.tokens, isEmpty);
      expect((c.state.draft as NoteDraft).title, 'Idea tomorrow');
    });

    test('removeToken resets the matching field and userSet', () {
      final c = _controller();
      c.commitText('Dentist tomorrow 14h');
      expect(c.state.tokens.length, 2);
      c.removeToken(0);
      final draft = c.state.draft as TaskDraft;
      expect(draft.dueDate, isNull);
      expect(draft.dueTimeMinute, 14 * 60);
      expect(c.state.tokens.length, 1);
      expect(c.state.userSet, isNot(contains(FabField.date)));
    });

    test('removeToken on a tag removes only that tag', () {
      final c = _controller();
      c.commitText('Task #one #two');
      expect((c.state.draft as TaskDraft).tags, const <String>['one', 'two']);
      final index = c.state.tokens.indexWhere((token) => token.raw == '#one');
      c.removeToken(index);
      expect((c.state.draft as TaskDraft).tags, const <String>['two']);
      expect(c.state.tokens.length, 1);
    });

    test('undoLastToken returns the raw text and resets its field', () {
      final c = _controller();
      c.commitText('Dentist tomorrow 14h');
      expect(c.undoLastToken(), '14h');
      var draft = c.state.draft as TaskDraft;
      expect(draft.dueTimeMinute, isNull);
      expect(draft.dueDate, DateTime(2026, 3, 5));
      expect(c.state.tokens.length, 1);

      expect(c.undoLastToken(), 'tomorrow');
      draft = c.state.draft as TaskDraft;
      expect(draft.dueDate, isNull);
      expect(c.state.tokens, isEmpty);
      expect(c.undoLastToken(), isNull);
    });

    test('updateDraft updates the matching chip label', () {
      final c = _controller();
      c.commitText('Dentist tomorrow');
      expect(c.state.tokens.single.label, 'Tomorrow');
      c.updateDraft(
        (draft) => (draft as TaskDraft).copyWith(dueDate: DateTime(2026, 3, 9)),
        userField: FabField.date,
      );
      expect(c.state.tokens.single.label, '2026-03-09');
      expect(c.state.tokens.single.value, DateTime(2026, 3, 9));
      expect(c.state.userSet, contains(FabField.date));
    });

    test('clear resets the draft, tokens and userSet but keeps kind', () {
      final c = _controller();
      c.setKind(QuickAddKind.event);
      c.setPlainTitle('Launch');
      c.commitText('Launch tomorrow');
      expect(c.state.tokens, isNotEmpty);
      c.clear();
      expect(c.kind, QuickAddKind.event);
      expect(c.state.draft.title, '');
      expect(c.state.plainTitle, '');
      expect(c.state.tokens, isEmpty);
      expect(c.state.userSet, isEmpty);
      expect(c.state.error, isNull);
    });

    test('open and close reset transient UI and keep the draft', () {
      final c = _controller();
      c.setPlainTitle('Draft');
      c.setMaximized(true);
      c.open();
      expect(c.state.maximized, isFalse);
      expect(c.state.draft.title, 'Draft');
      c.setMaximized(true);
      c.close();
      expect(c.state.maximized, isFalse);
      expect(c.state.draft.title, 'Draft');
    });

    test('open across kinds clears stale plainTitle, tokens and userSet', () {
      final c = _controller();
      c.commitText('Dentist tomorrow 14h ~errands');
      expect(c.state.plainTitle, 'Dentist');
      expect(c.state.tokens, isNotEmpty);
      c.updateDraft(
        (draft) => (draft as TaskDraft).copyWith(dueDate: DateTime(2026, 3, 9)),
        userField: FabField.date,
      );
      expect(c.state.userSet, contains(FabField.date));

      c.open(QuickCreateRequest(kind: QuickAddKind.event));
      final state = c.state;
      expect(state.kind, QuickAddKind.event);
      expect(state.plainTitle, '');
      expect(state.tokens, isEmpty);
      expect(state.userSet, isEmpty);
    });

    test(
      'submit returns false without a title and does not set busy',
      () async {
        final c = _controller();
        expect(await c.submit(), isFalse);
        expect(c.state.busy, isFalse);
        expect(c.state.error, isNull);
      },
    );

    test(
      'submit reports no_calendar when no writable calendar exists',
      () async {
        final container = ProviderContainer(
          overrides: <Override>[
            quickAddClockProvider.overrideWithValue(() => _now),
            quickAddLocaleProvider.overrideWithValue('en'),
            quickAddCalendarsProvider.overrideWithValue(
              Future<List<Calendar>>.value(const <Calendar>[]),
            ),
          ],
        );
        addTearDown(container.dispose);
        final c = container.read(quickAddControllerProvider.notifier);
        c.setKind(QuickAddKind.event);
        c.setPlainTitle('Launch');
        expect(await c.submit(), isFalse);
        expect(c.state.error, 'no_calendar');
        expect(c.state.busy, isFalse);
        expect((c.state.draft as EventDraft).title, 'Launch');
      },
    );

    test(
      'submit reports save_failed when the repository read throws',
      () async {
        final container = ProviderContainer(
          overrides: <Override>[
            quickAddClockProvider.overrideWithValue(() => _now),
            quickAddLocaleProvider.overrideWithValue('en'),
            quickAddCalendarsProvider.overrideWith(
              (ref) => Future<List<Calendar>>.error(StateError('boom')),
            ),
          ],
        );
        addTearDown(container.dispose);
        final c = container.read(quickAddControllerProvider.notifier);
        c.setKind(QuickAddKind.event);
        c.setPlainTitle('Launch');
        expect(await c.submit(), isFalse);
        expect(c.state.error, 'save_failed');
        expect(c.state.busy, isFalse);
        expect((c.state.draft as EventDraft).title, 'Launch');
      },
    );
  });

  group('create mapping', () {
    test('event mapping is timed with UTC bounds and encoded reminders', () {
      final draft = EventDraft.defaults(_now).copyWith(
        title: '  Standup  ',
        description: '  description  ',
        date: DateTime(2026, 3, 4),
        startMinute: 9 * 60 + 30,
        durationMin: 45,
        timezone: 'Europe/Lisbon',
        rrule: 'FREQ=WEEKLY',
        location: '  Room 1  ',
        colorId: '7',
        createMeet: true,
        guests: const <String>[
          ' a@example.com ',
          'b@example.com',
          'a@example.com',
        ],
        reminderMinutes: const <int>[30, 10],
        alarmPreset: AlarmPreset.fullScreenShort,
      );
      final args = buildEventArgs(draft, calendarId: 'cal-1');
      expect(args.calendarId, 'cal-1');
      expect(args.title, 'Standup');
      expect(args.notes, 'description');
      expect(args.allDay, isFalse);
      expect(args.startDate, isNull);
      expect(args.endDate, isNull);
      expect(args.startUtc, DateTime(2026, 3, 4, 9, 30).toUtc());
      expect(args.endUtc, DateTime(2026, 3, 4, 10, 15).toUtc());
      expect(args.tzId, 'Europe/Lisbon');
      expect(args.rrule, 'FREQ=WEEKLY');
      expect(args.location, 'Room 1');
      expect(args.colorId, '7');
      expect(args.createMeet, isTrue);
      expect(args.guests, const <String>['a@example.com', 'b@example.com']);
      expect(jsonDecode(args.reminders), <int>[10, 30]);
      expect(args.alarmPreset, 'full_short');
    });

    test('event mapping keeps explicit end date and time', () {
      final draft = EventDraft.defaults(_now).copyWith(
        title: 'Overnight',
        date: DateTime(2026, 3, 4),
        startMinute: 23 * 60 + 30,
        endDate: DateTime(2026, 3, 5),
        endMinute: 1 * 60 + 15,
      );
      final args = buildEventArgs(draft, calendarId: 'cal-1');
      expect(args.startUtc, DateTime(2026, 3, 4, 23, 30).toUtc());
      expect(args.endUtc, DateTime(2026, 3, 5, 1, 15).toUtc());
    });

    test('event mapping uses exclusive all-day end dates', () {
      final draft = EventDraft.defaults(_now).copyWith(
        title: 'Trip',
        description: '   ',
        isAllDay: true,
        date: DateTime(2026, 3, 4),
        allDayDays: 3,
        location: '   ',
      );
      final args = buildEventArgs(draft, calendarId: 'cal-1');
      expect(args.allDay, isTrue);
      expect(args.startUtc, isNull);
      expect(args.endUtc, isNull);
      expect(args.startDate, '2026-03-04');
      expect(args.endDate, '2026-03-07');
      expect(args.notes, isNull);
      expect(args.location, isNull);
      expect(jsonDecode(args.reminders), <int>[10]);
    });

    test('task mapping uses editor-compatible dates and planned interval', () {
      final draft = TaskDraft.defaults(_now).copyWith(
        title: '  Write report ',
        notes: '  details ',
        listId: 'list-1',
        dueDate: DateTime(2026, 3, 5),
        dueTimeMinute: 9 * 60,
        plannedDate: DateTime(2026, 3, 6),
        plannedStartMinute: 14 * 60,
        durationMin: 30,
        priority: 3,
        rrule: 'FREQ=WEEKLY',
        pinned: true,
        tags: const <String>['#health', ' errand '],
        parentId: 'parent-1',
        reminderMinutes: const <int>[10, 0],
        alarmPreset: AlarmPreset.fullScreenLong,
      );
      final args = buildTaskArgs(draft);
      expect(args.title, 'Write report');
      expect(args.notes, 'details');
      expect(args.listId, 'list-1');
      expect(args.dueDate, '2026-03-05');
      expect(args.dueTime, 540);
      expect(args.plannedDate, isNull);
      expect(args.plannedStart, '2026-03-06T14:00');
      expect(args.plannedEnd, '2026-03-06T14:30');
      expect(args.durationMin, 30);
      expect(args.priority, 3);
      expect(args.rrule, 'FREQ=WEEKLY');
      expect(args.pinned, isTrue);
      expect(args.tags, const <String>['health', 'errand']);
      expect(args.parentId, 'parent-1');
      expect(jsonDecode(args.reminders), <int>[0, 10]);
      expect(args.alarmPreset, 'full_long');
    });

    test('task mapping keeps a planned date when no interval start exists', () {
      final draft = TaskDraft.defaults(_now)
          .copyWith(plannedDate: DateTime(2026, 3, 7), durationMin: 45);
      final args = buildTaskArgs(draft);
      expect(args.plannedDate, '2026-03-07');
      expect(args.plannedStart, isNull);
      expect(args.plannedEnd, isNull);
      expect(args.dueDate, isNull);
      expect(args.dueTime, isNull);
    });

    test('habit mapping formats the start date and reminder time', () {
      final draft = HabitDraft.defaults(_now).copyWith(
        name: '  Read ',
        sectionId: 'section-1',
        frequency: 'weekly',
        weekdaysMask: 0x1F,
        weeklyTarget: 5,
        intervalDays: 2,
        goalType: 'count',
        goalAmount: 10,
        unit: '  pages ',
        increment: 2,
        goalDurationDays: 30,
        startDate: DateTime(2026, 3, 9),
        reminderMinute: 9 * 60 + 5,
      );
      final args = buildHabitArgs(draft);
      expect(args.name, 'Read');
      expect(args.sectionId, 'section-1');
      expect(args.frequency, 'weekly');
      expect(args.weekdaysMask, 0);
      expect(args.weeklyTarget, 5);
      expect(args.intervalDays, isNull);
      expect(args.goalType, 'count');
      expect(args.goalAmount, 10);
      expect(args.unit, 'pages');
      expect(args.increment, 2);
      expect(args.goalDurationDays, 30);
      expect(args.startDate, '2026-03-09');
      expect(args.reminderTime, '09:05');
      expect(args.alarmPreset, 'notification');
    });

    test('habit mapping omits a missing reminder time', () {
      final args = buildHabitArgs(HabitDraft.defaults(_now));
      expect(args.reminderTime, isNull);
      expect(args.startDate, '2026-03-04');
    });

    test('note mapping trims title and body and carries pinned', () {
      final draft = NoteDraft.defaults(_now).copyWith(
        title: '  Idea ',
        body: '  Body ',
        folderId: 'folder-1',
        pinned: true,
      );
      final args = buildNoteArgs(draft);
      expect(args.title, 'Idea');
      expect(args.body, '  Body ');
      expect(args.folderId, 'folder-1');
      expect(args.pinned, isTrue);

      final empty = buildNoteArgs(NoteDraft.defaults(_now));
      expect(empty.title, '');
      expect(empty.body, isNull);
      expect(empty.folderId, isNull);
      expect(empty.pinned, isFalse);
    });

    test('countdown mapping stores minutes of day and links', () {
      final draft = CountdownDraft.defaults(_now).copyWith(
        title: '  Launch ',
        notes: '  notes ',
        targetDate: DateTime(2026, 12, 31),
        yearlyRepeat: true,
        showAge: true,
        alertOffsetDays: 7,
        alertTimeMinute: 9 * 60 + 15,
        alarmPreset: AlarmPreset.fullScreenLong,
        linkedType: 'event',
        linkedId: 'event-1',
      );
      final args = buildCountdownArgs(draft);
      expect(args.title, 'Launch');
      expect(args.notes, 'notes');
      expect(args.targetDate, '2026-12-31');
      expect(args.yearlyRepeat, isTrue);
      expect(args.showAge, isTrue);
      expect(args.alertOffsetDays, 7);
      expect(args.alertTimeMin, 555);
      expect(args.alarmPreset, 'full_long');
      expect(args.linkedType, 'event');
      expect(args.linkedId, 'event-1');
    });
  });

  group('setKind survival', () {
    test('task ~errands -> note drops container chip and folderId', () {
      final c = _controller();
      c.setKind(QuickAddKind.task);
      c.commitText('Task ~errands');
      expect(c.state.tokens.length, 1);
      c.setKind(QuickAddKind.note);
      expect(c.state.tokens, isEmpty);
      expect((c.state.draft as NoteDraft).folderId, isNull);
    });

    test('event @work -> task drops container chip and listId', () {
      final c = _controller();
      c.setKind(QuickAddKind.event);
      c.commitText('Event @work');
      expect(c.state.tokens.length, 1);
      c.setKind(QuickAddKind.task);
      expect(c.state.tokens, isEmpty);
      expect((c.state.draft as TaskDraft).listId, isNull);
    });

    test('daily -> countdown drops repeat chip and yearlyRepeat false', () {
      final c = _controller();
      c.commitText('Task daily');
      expect(c.state.tokens.length, 1);
      c.setKind(QuickAddKind.countdown);
      expect(c.state.tokens, isEmpty);
      expect((c.state.draft as CountdownDraft).yearlyRepeat, isFalse);
    });

    test('monthly -> habit drops repeat chip and frequency daily', () {
      final c = _controller();
      c.commitText('Task monthly');
      expect(c.state.tokens.length, 1);
      c.setKind(QuickAddKind.habit);
      expect(c.state.tokens, isEmpty);
      expect((c.state.draft as HabitDraft).frequency, 'daily');
    });

    test('yearly -> habit drops repeat chip and frequency daily', () {
      final c = _controller();
      c.commitText('Task yearly');
      expect(c.state.tokens.length, 1);
      c.setKind(QuickAddKind.habit);
      expect(c.state.tokens, isEmpty);
      expect((c.state.draft as HabitDraft).frequency, 'daily');
    });
  });

  group('priority chip', () {
    test('relabels to removed when priority is 0', () {
      final c = _controller();
      c.commitText('Task -p1');
      expect(c.state.tokens.single.label, 'P1');
      c.updateDraft(
        (draft) => (draft as TaskDraft).copyWith(priority: 0),
        userField: FabField.priority,
      );
      expect(c.state.tokens, isEmpty);
    });
  });

  group('immutability', () {
    test('draft list fields are defensively copied', () {
      final guests = <String>['a@example.com'];
      final reminders = <int>[10];
      final tags = <String>['health'];
      final event = EventDraft.defaults(_now)
          .copyWith(guests: guests, reminderMinutes: reminders);
      final task = TaskDraft.defaults(_now).copyWith(tags: tags);
      guests.add('b@example.com');
      reminders.add(30);
      tags.add('other');
      expect(event.guests, const <String>['a@example.com']);
      expect(event.reminderMinutes, const <int>[10]);
      expect(task.tags, const <String>['health']);
      expect(() => event.guests.add('x'), throwsUnsupportedError);
      expect(() => task.tags.add('x'), throwsUnsupportedError);
    });
  });

  group('note body verbatim', () {
    test('buildNoteArgs preserves whitespace', () {
      final draft = NoteDraft.defaults(_now).copyWith(body: '  Body  ');
      final args = buildNoteArgs(draft);
      expect(args.body, '  Body  ');
    });
  });

  group('submit success', () {
    test('event submit sets busy and resets state', () async {
      final db = newTestDb();
      addTearDown(db.close);
      final eventRepo = EventRepository(db, OccurrenceRepository(db));
      await eventRepo.createCalendar('Work');
      final calendars = await eventRepo.watchCalendars().first;
      final container = ProviderContainer(
        overrides: <Override>[
          quickAddClockProvider.overrideWithValue(() => _now),
          quickAddLocaleProvider.overrideWithValue('en'),
          appDatabaseProvider.overrideWithValue(db),
          quickAddCalendarsProvider.overrideWithValue(
            Future<List<Calendar>>.value(calendars),
          ),
          settingsRepositoryProvider.overrideWith(
            (ref) => Future.error(StateError('no settings')),
          ),
        ],
      );
      addTearDown(container.dispose);
      final c = container.read(quickAddControllerProvider.notifier);
      c.setKind(QuickAddKind.event);
      c.setPlainTitle('Launch');
      final future = c.submit();
      expect(c.state.busy, isTrue);
      expect(await future, isTrue);
      expect(c.state.busy, isFalse);
      expect(c.state.maximized, isFalse);
      expect(c.state.draft.title, '');
      expect(c.state.plainTitle, '');
      expect(c.state.tokens, isEmpty);
      final events = await db.select(db.events).get();
      expect(events, hasLength(1));
      expect(events.single.title, 'Launch');
    });

    test('note submit sets busy and resets state', () async {
      final db = newTestDb();
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: <Override>[
          quickAddClockProvider.overrideWithValue(() => _now),
          quickAddLocaleProvider.overrideWithValue('en'),
          appDatabaseProvider.overrideWithValue(db),
        ],
      );
      addTearDown(container.dispose);
      final c = container.read(quickAddControllerProvider.notifier);
      c.setKind(QuickAddKind.note);
      c.setPlainTitle('Idea');
      c.updateDraft(
        (draft) => (draft as NoteDraft).copyWith(body: 'Body', pinned: true),
      );
      final future = c.submit();
      expect(c.state.busy, isTrue);
      expect(await future, isTrue);
      expect(c.state.busy, isFalse);
      expect(c.state.maximized, isFalse);
      final notes = await db.select(db.notes).get();
      expect(notes, hasLength(1));
      expect(notes.single.title, 'Idea');
      expect(notes.single.body, 'Body');
      expect(notes.single.pinned, isTrue);
    });
  });

  group('create mapping calls', () {
    test(
      'createEventFromDraft calls setAttendees only when guests non-empty',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final db = newTestDb();
        addTearDown(db.close);
        final eventRepo = EventRepository(db, OccurrenceRepository(db));
        await eventRepo.createCalendar('Work');
        // Read the rows directly; a stream first-emission can race the insert
        // and made this test order-dependent under the full shard.
        final calendars = await db.select(db.calendars).get();
        final container = ProviderContainer(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(db),
            quickAddCalendarsProvider.overrideWithValue(
              Future<List<Calendar>>.value(calendars),
            ),
          ],
        );
        addTearDown(container.dispose);
        final ref = container.read(_refProvider);

        final withGuests = EventDraft.defaults(_now).copyWith(
          title: 'Launch',
          guests: const <String>['a@example.com', 'b@example.com'],
        );
        await createEventFromDraft(ref, withGuests);
        final events = await db.select(db.events).get();
        expect(events, hasLength(1));
        final attendees = await eventRepo.attendeesOf(events.single.id);
        expect(attendees.map((a) => a.email).toList(), <String>[
          'a@example.com',
          'b@example.com',
        ]);

        final emptyDraft = EventDraft.defaults(_now)
            .copyWith(title: 'No guests');
        await createEventFromDraft(ref, emptyDraft);
        final allEvents = await db.select(db.events).get();
        expect(allEvents, hasLength(2));
        final lastAttendees = await eventRepo.attendeesOf(allEvents.last.id);
        expect(lastAttendees, isEmpty);
      },
    );

    test('createNoteFromDraft calls setPinned only when pinned', () async {
      final db = newTestDb();
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);
      final ref = container.read(_refProvider);

      final pinnedDraft = NoteDraft.defaults(_now)
          .copyWith(title: 'Pinned', pinned: true);
      await createNoteFromDraft(ref, pinnedDraft);
      var notes = await db.select(db.notes).get();
      expect(notes.single.pinned, isTrue);

      final unpinnedDraft = NoteDraft.defaults(_now)
          .copyWith(title: 'Unpinned', pinned: false);
      await createNoteFromDraft(ref, unpinnedDraft);
      notes = await db.select(db.notes).get();
      expect(notes, hasLength(2));
      expect(notes.last.pinned, isFalse);
    });
  });

  group('pill reopen during close', () {
    testWidgets('reopen during close keeps the sheet shown', (tester) async {
      await tester.pumpWidget(_reopenHost(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsOneWidget,
      );

      // Start closing, but do not let the reverse animation finish.
      await tester.tapAt(const Offset(10, 100));
      await tester.pump(const Duration(milliseconds: 30));
      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsOneWidget,
      );

      final container = ProviderScope.containerOf(
        tester.element(find.byType(QuickAddPill)),
      );
      container.read(quickCreatePillRequestProvider.notifier).state++;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsOneWidget,
      );
    });
  });
}
