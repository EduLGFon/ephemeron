// Immutable drafts for the FAB quick-add pill.
//
// Pure Dart: no Flutter imports. Each draft is a value object with a default
// factory and a copyWith that covers every field. Nullable fields use a
// sentinel so callers can explicitly clear them.
import '../../../domain/alarms/alarm_preset.dart';
import '../../../domain/alarms/reminder.dart';

enum QuickAddKind { event, task, habit, note, countdown }

/// Fields the parser may fill. A field in QuickAddState.userSet is never
/// overwritten by a parsed token.
enum FabField { date, time, duration, repeat, priority, tag, container }

sealed class QuickAddDraft {
  const QuickAddDraft();

  String get title;

  QuickAddDraft copyWithTitle(String title);

  static QuickAddDraft defaults(QuickAddKind kind, DateTime now) {
    return switch (kind) {
      QuickAddKind.event => EventDraft.defaults(now),
      QuickAddKind.task => TaskDraft.defaults(now),
      QuickAddKind.habit => HabitDraft.defaults(now),
      QuickAddKind.note => NoteDraft.defaults(now),
      QuickAddKind.countdown => CountdownDraft.defaults(now),
    };
  }
}

const Object _unset = Object();

DateTime dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// Calendar-day arithmetic that keeps the same local wall-clock date across
/// DST transitions (Duration.add on a local midnight can shift the hour/day).
DateTime addCalendarDays(DateTime date, int days) =>
    DateTime(date.year, date.month, date.day + days);

DateTime _dateMinute(DateTime date, int minuteOfDay) => DateTime(
  date.year,
  date.month,
  date.day,
  minuteOfDay ~/ 60,
  minuteOfDay % 60,
);

/// Next full hour as minutes since midnight, matching the legacy pill.
int nextFullHourMinute(DateTime now) =>
    now.add(const Duration(hours: 1)).hour * 60;

class EventDraft extends QuickAddDraft {
  EventDraft({
    required this.title,
    required this.description,
    this.calendarId,
    required this.isAllDay,
    required this.date,
    required this.startMinute,
    required this.endDate,
    required this.endMinute,
    required this.allDayDays,
    this.rrule,
    this.timezone,
    required this.location,
    this.colorId,
    required this.createMeet,
    required List<String> guests,
    required List<int> reminderMinutes,
    required this.alarmPreset,
    required List<String> categories,
  }) : guests = List<String>.unmodifiable(guests),
       reminderMinutes = List<int>.unmodifiable(reminderMinutes),
       categories = List<String>.unmodifiable(categories);

  factory EventDraft.defaults(DateTime now) {
    final date = dateOnly(now);
    final startMinute = nextFullHourMinute(now);
    final end = _dateMinute(date, startMinute + 60);
    return EventDraft(
      title: '',
      description: '',
      isAllDay: false,
      date: date,
      startMinute: startMinute,
      endDate: dateOnly(end),
      endMinute: end.hour * 60 + end.minute,
      allDayDays: 1,
      location: '',
      createMeet: false,
      guests: const <String>[],
      reminderMinutes: const <int>[ReminderOptions.m10],
      alarmPreset: AlarmPreset.notification,
      categories: const <String>[],
    );
  }

  @override
  final String title;
  final String description;

  /// Null means the default writable calendar is chosen at submit.
  final String? calendarId;
  final bool isAllDay;

  /// Local start day at midnight.
  final DateTime date;
  final int startMinute;

  /// Local end day at midnight and minutes since midnight.
  final DateTime endDate;
  final int endMinute;
  final int allDayDays;

  DateTime get startDate => date;
  DateTime get startDateTime => _dateMinute(date, startMinute);
  DateTime get endDateTime => _dateMinute(endDate, endMinute);

  /// Derived timed duration kept for compatibility and compact summaries.
  int get durationMin => endDateTime.difference(startDateTime).inMinutes;
  final String? rrule;

  /// Null means the device timezone.
  final String? timezone;
  final String location;
  final String? colorId;
  final bool createMeet;
  final List<String> guests;
  final List<int> reminderMinutes;
  final AlarmPreset alarmPreset;
  final List<String> categories;

  @override
  EventDraft copyWithTitle(String title) => copyWith(title: title);

  EventDraft copyWith({
    String? title,
    String? description,
    Object? calendarId = _unset,
    bool? isAllDay,
    DateTime? date,
    int? startMinute,
    DateTime? endDate,
    int? endMinute,
    int? durationMin,
    int? allDayDays,
    Object? rrule = _unset,
    Object? timezone = _unset,
    String? location,
    Object? colorId = _unset,
    bool? createMeet,
    List<String>? guests,
    List<int>? reminderMinutes,
    AlarmPreset? alarmPreset,
    List<String>? categories,
  }) {
    final newDate = date ?? this.date;
    final newStartMinute = startMinute ?? this.startMinute;
    final newStart = _dateMinute(newDate, newStartMinute);
    DateTime newEnd;
    if (endDate != null || endMinute != null) {
      newEnd = _dateMinute(
        endDate ?? this.endDate,
        endMinute ?? this.endMinute,
      );
    } else if (durationMin != null) {
      newEnd = newStart.add(Duration(minutes: durationMin));
    } else {
      newEnd = endDateTime.add(newStart.difference(startDateTime));
    }
    if (!newEnd.isAfter(newStart)) {
      newEnd = newStart.add(const Duration(hours: 1));
    }
    final resolvedEnd = dateOnly(newEnd);
    return EventDraft(
      title: title ?? this.title,
      description: description ?? this.description,
      calendarId: identical(calendarId, _unset)
          ? this.calendarId
          : calendarId as String?,
      isAllDay: isAllDay ?? this.isAllDay,
      date: newDate,
      startMinute: newStartMinute,
      endDate: resolvedEnd,
      endMinute: newEnd.hour * 60 + newEnd.minute,
      allDayDays: allDayDays ?? this.allDayDays,
      rrule: identical(rrule, _unset) ? this.rrule : rrule as String?,
      timezone: identical(timezone, _unset)
          ? this.timezone
          : timezone as String?,
      location: location ?? this.location,
      colorId: identical(colorId, _unset) ? this.colorId : colorId as String?,
      createMeet: createMeet ?? this.createMeet,
      guests: guests ?? this.guests,
      reminderMinutes: reminderMinutes ?? this.reminderMinutes,
      alarmPreset: alarmPreset ?? this.alarmPreset,
      categories: categories ?? this.categories,
    );
  }
}

class TaskDraft extends QuickAddDraft {
  TaskDraft({
    required this.title,
    required this.notes,
    this.listId,
    this.dueTimeMinute,
    this.dueDate,
    this.plannedDate,
    this.plannedStartMinute,
    this.plannedEndMinute,
    this.durationMin,
    required this.priority,
    this.rrule,
    required this.pinned,
    required List<String> tags,
    this.parentId,
    required List<int> reminderMinutes,
    required this.alarmPreset,
  }) : tags = List<String>.unmodifiable(tags),
       reminderMinutes = List<int>.unmodifiable(reminderMinutes);

  factory TaskDraft.defaults(DateTime now) => TaskDraft(
    title: '',
    notes: '',
    priority: 0,
    pinned: false,
    tags: const <String>[],
    reminderMinutes: const <int>[ReminderOptions.m10],
    alarmPreset: AlarmPreset.notification,
  );

  @override
  final String title;
  final String notes;
  final String? listId;

  /// Minutes since midnight.
  final int? dueTimeMinute;
  final DateTime? dueDate;
  final DateTime? plannedDate;
  final int? plannedStartMinute;
  final int? plannedEndMinute;
  final int? durationMin;
  final int priority;
  final String? rrule;
  final bool pinned;
  final List<String> tags;
  final String? parentId;
  final List<int> reminderMinutes;
  final AlarmPreset alarmPreset;

  @override
  TaskDraft copyWithTitle(String title) => copyWith(title: title);

  TaskDraft copyWith({
    String? title,
    String? notes,
    Object? listId = _unset,
    Object? dueTimeMinute = _unset,
    Object? dueDate = _unset,
    Object? plannedDate = _unset,
    Object? plannedStartMinute = _unset,
    Object? plannedEndMinute = _unset,
    Object? durationMin = _unset,
    int? priority,
    Object? rrule = _unset,
    bool? pinned,
    List<String>? tags,
    Object? parentId = _unset,
    List<int>? reminderMinutes,
    AlarmPreset? alarmPreset,
  }) {
    return TaskDraft(
      title: title ?? this.title,
      notes: notes ?? this.notes,
      listId: identical(listId, _unset) ? this.listId : listId as String?,
      dueTimeMinute: identical(dueTimeMinute, _unset)
          ? this.dueTimeMinute
          : dueTimeMinute as int?,
      dueDate: identical(dueDate, _unset) ? this.dueDate : dueDate as DateTime?,
      plannedDate: identical(plannedDate, _unset)
          ? this.plannedDate
          : plannedDate as DateTime?,
      plannedStartMinute: identical(plannedStartMinute, _unset)
          ? this.plannedStartMinute
          : plannedStartMinute as int?,
      plannedEndMinute: identical(plannedEndMinute, _unset)
          ? this.plannedEndMinute
          : plannedEndMinute as int?,
      durationMin: identical(durationMin, _unset)
          ? this.durationMin
          : durationMin as int?,
      priority: priority ?? this.priority,
      rrule: identical(rrule, _unset) ? this.rrule : rrule as String?,
      pinned: pinned ?? this.pinned,
      tags: tags ?? this.tags,
      parentId: identical(parentId, _unset)
          ? this.parentId
          : parentId as String?,
      reminderMinutes: reminderMinutes ?? this.reminderMinutes,
      alarmPreset: alarmPreset ?? this.alarmPreset,
    );
  }
}

class HabitDraft extends QuickAddDraft {
  const HabitDraft({
    required this.name,
    this.sectionId,
    required this.frequency,
    required this.weekdaysMask,
    this.weeklyTarget,
    this.intervalDays,
    this.goalType,
    this.goalAmount,
    this.unit,
    this.increment,
    this.goalDurationDays,
    required this.startDate,
    this.reminderMinute,
    required this.alarmPreset,
  });

  factory HabitDraft.defaults(DateTime now) => HabitDraft(
    name: '',
    frequency: 'daily',
    weekdaysMask: 0,
    goalType: 'check',
    startDate: dateOnly(now),
    alarmPreset: AlarmPreset.notification,
  );

  final String name;
  final String? sectionId;

  /// daily | weekdays | weekly | interval.
  final String frequency;

  /// Monday is bit 0, Sunday is bit 6.
  final int weekdaysMask;
  final int? weeklyTarget;
  final int? intervalDays;
  final String? goalType;
  final double? goalAmount;
  final String? unit;
  final double? increment;
  final int? goalDurationDays;
  final DateTime startDate;

  /// Minutes since midnight.
  final int? reminderMinute;
  final AlarmPreset alarmPreset;

  @override
  String get title => name;

  @override
  HabitDraft copyWithTitle(String title) => copyWith(name: title);

  HabitDraft copyWith({
    String? name,
    Object? sectionId = _unset,
    String? frequency,
    int? weekdaysMask,
    Object? weeklyTarget = _unset,
    Object? intervalDays = _unset,
    Object? goalType = _unset,
    Object? goalAmount = _unset,
    Object? unit = _unset,
    Object? increment = _unset,
    Object? goalDurationDays = _unset,
    DateTime? startDate,
    Object? reminderMinute = _unset,
    AlarmPreset? alarmPreset,
  }) {
    return HabitDraft(
      name: name ?? this.name,
      sectionId: identical(sectionId, _unset)
          ? this.sectionId
          : sectionId as String?,
      frequency: frequency ?? this.frequency,
      weekdaysMask: weekdaysMask ?? this.weekdaysMask,
      weeklyTarget: identical(weeklyTarget, _unset)
          ? this.weeklyTarget
          : weeklyTarget as int?,
      intervalDays: identical(intervalDays, _unset)
          ? this.intervalDays
          : intervalDays as int?,
      goalType: identical(goalType, _unset)
          ? this.goalType
          : goalType as String?,
      goalAmount: identical(goalAmount, _unset)
          ? this.goalAmount
          : (goalAmount as num?)?.toDouble(),
      unit: identical(unit, _unset) ? this.unit : unit as String?,
      increment: identical(increment, _unset)
          ? this.increment
          : (increment as num?)?.toDouble(),
      goalDurationDays: identical(goalDurationDays, _unset)
          ? this.goalDurationDays
          : goalDurationDays as int?,
      startDate: startDate ?? this.startDate,
      reminderMinute: identical(reminderMinute, _unset)
          ? this.reminderMinute
          : reminderMinute as int?,
      alarmPreset: alarmPreset ?? this.alarmPreset,
    );
  }
}

// Note tags are not entered separately: they are derived from #hashtags
// in the body by NoteRepository on create/update.
class NoteDraft extends QuickAddDraft {
  const NoteDraft({
    required this.title,
    required this.body,
    this.folderId,
    this.linkedEventId,
    required this.pinned,
  });

  factory NoteDraft.defaults(DateTime now) =>
      const NoteDraft(title: '', body: '', pinned: false);

  @override
  final String title;
  final String body;
  final String? folderId;
  final String? linkedEventId;
  final bool pinned;

  @override
  NoteDraft copyWithTitle(String title) => copyWith(title: title);

  NoteDraft copyWith({
    String? title,
    String? body,
    Object? folderId = _unset,
    Object? linkedEventId = _unset,
    bool? pinned,
  }) {
    return NoteDraft(
      title: title ?? this.title,
      body: body ?? this.body,
      folderId: identical(folderId, _unset)
          ? this.folderId
          : folderId as String?,
      linkedEventId: identical(linkedEventId, _unset)
          ? this.linkedEventId
          : linkedEventId as String?,
      pinned: pinned ?? this.pinned,
    );
  }
}

class CountdownDraft extends QuickAddDraft {
  const CountdownDraft({
    required this.title,
    required this.notes,
    required this.targetDate,
    required this.yearlyRepeat,
    required this.showAge,
    required this.alertOffsetDays,
    required this.alertTimeMinute,
    required this.alarmPreset,
    this.linkedType,
    this.linkedId,
  });

  factory CountdownDraft.defaults(DateTime now) => CountdownDraft(
    title: '',
    notes: '',
    targetDate: dateOnly(now),
    yearlyRepeat: false,
    showAge: false,
    alertOffsetDays: 3,
    alertTimeMinute: 9 * 60,
    alarmPreset: AlarmPreset.notification,
  );

  @override
  final String title;
  final String notes;
  final DateTime targetDate;
  final bool yearlyRepeat;
  final bool showAge;
  final int alertOffsetDays;

  /// Minutes since midnight.
  final int alertTimeMinute;
  final AlarmPreset alarmPreset;
  final String? linkedType;
  final String? linkedId;

  @override
  CountdownDraft copyWithTitle(String title) => copyWith(title: title);

  CountdownDraft copyWith({
    String? title,
    String? notes,
    DateTime? targetDate,
    bool? yearlyRepeat,
    bool? showAge,
    int? alertOffsetDays,
    int? alertTimeMinute,
    AlarmPreset? alarmPreset,
    Object? linkedType = _unset,
    Object? linkedId = _unset,
  }) {
    return CountdownDraft(
      title: title ?? this.title,
      notes: notes ?? this.notes,
      targetDate: targetDate ?? this.targetDate,
      yearlyRepeat: yearlyRepeat ?? this.yearlyRepeat,
      showAge: showAge ?? this.showAge,
      alertOffsetDays: alertOffsetDays ?? this.alertOffsetDays,
      alertTimeMinute: alertTimeMinute ?? this.alertTimeMinute,
      alarmPreset: alarmPreset ?? this.alarmPreset,
      linkedType: identical(linkedType, _unset)
          ? this.linkedType
          : linkedType as String?,
      linkedId: identical(linkedId, _unset)
          ? this.linkedId
          : linkedId as String?,
    );
  }
}
