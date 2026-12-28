import 'dart:developer' as developer;

import 'package:drift/drift.dart';

import '../../features/alarms/data/alarm_scheduler.dart';
import '../../domain/habits/date_key.dart';
import '../drift/app_database.dart';

/// Cancels scheduled alarms for an entity id, matching exact id plus
/// reminder/instance suffixes (`id#...`, `id@...`).
Future<void> cancelAlarmsForEntity(AppDatabase db, String id) async {
  var failures = 0;
  try {
    final rows =
        await (db.select(db.alarmsIndex)..where(
              (a) =>
                  a.state.isIn(const ['scheduled', 'snoozed']) &
                  (a.sourceId.equals(id) |
                      a.sourceId.like('$id#%') |
                      a.sourceId.like('$id@%')),
            ))
            .get();
    for (final row in rows) {
      final code = row.requestCode;
      if (code != null) {
        try {
          await AlarmScheduler.cancel(code);
        } catch (_) {
          // Native cancel was not confirmed: keep the row scheduled so a
          // later rebuild can retry instead of claiming it was cancelled.
          failures++;
          continue;
        }
      }
      try {
        await (db.update(db.alarmsIndex)..where((a) => a.id.equals(row.id)))
            .write(const AlarmsIndexCompanion(state: Value('cancelled')));
      } catch (_) {
        failures++;
      }
    }
  } catch (_) {
    failures++;
  }
  if (failures > 0) {
    developer.log(
      'entity cancel failures count=$failures',
      name: 'ephemeron.alarm',
    );
  }
}

/// Cancels pending alarms for a habit on [dayKey] (YYYY-MM-DD local key)
/// so a snoozed/due alarm for that day does not recur, without removing
/// future days' reminders.
Future<void> cancelHabitDayAlarms(
  AppDatabase db,
  String habitId,
  String dayKey,
) async {
  final canonical = normalizeHabitDayKey(dayKey);
  final sourceIds = <String>{'$habitId@$canonical'};
  final parsed = DateTime.tryParse(canonical);
  if (parsed != null) {
    sourceIds.add('$habitId@${parsed.year}-${parsed.month}-${parsed.day}');
  }
  var failures = 0;
  for (final type in const ['habit', 'habit_reminder']) {
    try {
      final rows =
          await (db.select(db.alarmsIndex)..where(
                (a) =>
                    a.state.isIn(const ['scheduled', 'snoozed']) &
                    a.sourceType.equals(type) &
                    a.sourceId.isIn(sourceIds),
              ))
              .get();
      for (final row in rows) {
        final code = row.requestCode;
        if (code != null) {
          try {
            await AlarmScheduler.cancel(code);
          } catch (_) {
            failures++;
            continue;
          }
        }
        try {
          await (db.update(db.alarmsIndex)..where((a) => a.id.equals(row.id)))
              .write(const AlarmsIndexCompanion(state: Value('cancelled')));
        } catch (_) {
          failures++;
        }
      }
    } catch (_) {
      failures++;
    }
  }
  if (failures > 0) {
    developer.log(
      'habit day cancel failures count=$failures',
      name: 'ephemeron.alarm',
    );
  }
}
