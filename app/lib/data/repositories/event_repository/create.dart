part of '../event_repository.dart';

mixin _EventCreateOps on _EventRepositoryBase {
  Future<String> createEvent({
    required String calendarId,
    required String title,
    DateTime? startUtc,
    DateTime? endUtc,
    String? startDate,
    String? endDate,
    bool allDay = false,
    String? tzId,
    String? rrule,
    String? location,
    String? notes,
    String? colorId,
    bool createMeet = false,
    String? reminders,
    String? alarmPreset,
  }) async {
    _dbg('repo: createEvent entered');
    final id = newId();
    final now = nowMs();
    _dbg('repo: _calendar lookup');
    final calendar = await _calendar(calendarId);
    _dbg('repo: calendar found=${calendar != null}');
    if (calendar?.readOnly == true) {
      throw SourceMoveException(_readOnlyMessage);
    }
    final account = calendar?.googleAccount;
    final microsoftAccount = calendar?.microsoftAccount;
    await _db
        .into(_db.events)
        .insert(
          EventsCompanion.insert(
            id: id,
            calendarId: calendarId,
            title: Value(title),
            startUtc: Value(startUtc?.toUtc().millisecondsSinceEpoch),
            endUtc: Value(endUtc?.toUtc().millisecondsSinceEpoch),
            startDate: Value(startDate),
            endDate: Value(
              endDate ??
                  (allDay && startDate != null
                      ? _nextDate(startDate)
                      : startDate),
            ),
            isAllDay: Value(allDay),
            tzId: Value(tzId),
            rrule: Value(rrule),
            location: Value(location),
            notes: Value(notes),
            colorId: Value(colorId),
            createMeet: Value(createMeet),
            reminders: Value(reminders),
            alarmPreset: Value(alarmPreset),
            dirty: const Value(true),
            googleAccount: Value(account),
            microsoftAccount: Value(microsoftAccount),
            createdAt: now,
            updatedAt: now,
          ),
        );
    _dbg('repo: event inserted, enqueueing');
    await _enqueue(id, 'create');
    _dbg('repo: enqueued');
    return id;
  }
}
