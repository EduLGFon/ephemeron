part of '../microsoft_graph_models.dart';

class MsTodoList {
  const MsTodoList({
    required this.id,
    required this.displayName,
    this.wellknownListName,
    this.isShared = false,
    this.isOwner,
  });

  final String id;
  final String displayName;
  final String? wellknownListName;

  final bool isShared;
  final bool? isOwner;

  factory MsTodoList.fromMap(Map<String, dynamic> m) {
    return MsTodoList(
      id: (m['id'] as String?) ?? '',
      displayName: (m['displayName'] as String?) ?? '',
      wellknownListName: m['wellknownListName'] as String?,
      isShared: m['isShared'] as bool? ?? false,
      isOwner: m['isOwner'] as bool?,
    );
  }
}

DateTime? _parseDateTime(dynamic v) {
  if (v == null) return null;
  if (v is String) return DateTime.tryParse(v)?.toUtc();
  if (v is Map<String, dynamic>) {
    return MsDateTimeTimeZone.fromMap(v).utc;
  }
  return null;
}

MsDateTimeTimeZone? _parseDt(dynamic v) {
  if (v is Map<String, dynamic>) return MsDateTimeTimeZone.fromMap(v);
  return null;
}

String? _bodyContent(dynamic v) {
  if (v == null) return null;
  if (v is String) return v;
  if (v is Map<String, dynamic>) {
    return v['content'] as String?;
  }
  return null;
}

String? _bodyContentType(dynamic v) {
  if (v is Map<String, dynamic>) {
    return v['contentType'] as String?;
  }
  return null;
}

List<Map<String, dynamic>>? _asMapList(dynamic v) {
  if (v == null) return null;
  if (v is! List) return null;
  return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
}

class MsTodoTask {
  const MsTodoTask({
    required this.id,
    required this.title,
    this.body,
    this.bodyContentType,
    this.bodyContentTypePresent = false,
    this.importance,
    this.status,
    this.dueDateTime,
    this.completedDateTime,
    this.createdDateTime,
    this.lastModifiedDateTime,
    this.categories = const <String>[],
    this.categoriesPresent = false,
    this.isReminderOn,
    this.reminderPresent = false,
    this.reminderDateTime,
    this.startDateTime,
    this.startDateTimePresent = false,
    this.recurrence,
    this.recurrencePresent = false,
    this.checklistItems,
    this.checklistItemsPresent = false,
    this.attachments,
  });

  final String id;
  final String title;
  final String? body;
  final String? bodyContentType;
  final bool bodyContentTypePresent;
  final String? importance;
  final String? status;
  final MsDateTimeTimeZone? dueDateTime;
  final MsDateTimeTimeZone? completedDateTime;
  final DateTime? createdDateTime;
  final DateTime? lastModifiedDateTime;
  final List<String> categories;
  final bool categoriesPresent;
  final bool? isReminderOn;
  final bool reminderPresent;
  final MsDateTimeTimeZone? reminderDateTime;
  final MsDateTimeTimeZone? startDateTime;
  final bool startDateTimePresent;
  final dynamic recurrence;
  final bool recurrencePresent;
  final List<Map<String, dynamic>>? checklistItems;
  final bool checklistItemsPresent;
  final List<Map<String, dynamic>>? attachments;
  bool get attachmentsPresent => attachments != null;

  /// Graph carries UTC instants while the app stores planned fields as local
  /// wall time. Pull converts the start here before deriving planned fields.
  DateTime? get startLocal => startDateTime?.local;

  factory MsTodoTask.fromMap(Map<String, dynamic> m) {
    MsDateTimeTimeZone? due;
    final dueRaw = m['dueDateTime'];
    if (dueRaw is Map<String, dynamic>) {
      due = MsDateTimeTimeZone.fromMap(dueRaw);
    }
    MsDateTimeTimeZone? completed;
    final compRaw = m['completedDateTime'];
    if (compRaw is Map<String, dynamic>) {
      completed = MsDateTimeTimeZone.fromMap(compRaw);
    }
    final cats = m['categories'];
    final categories = cats is List
        ? cats.whereType<String>().toList()
        : const <String>[];
    return MsTodoTask(
      id: (m['id'] as String?) ?? '',
      title: (m['title'] as String?) ?? '',
      body: _bodyContent(m['body']),
      bodyContentType:
          _bodyContentType(m['body']) ?? m['bodyContentType'] as String?,
      bodyContentTypePresent:
          m.containsKey('body') || m.containsKey('bodyContentType'),
      importance: m['importance'] as String?,
      status: m['status'] as String?,
      dueDateTime: due,
      completedDateTime: completed,
      createdDateTime: _parseDateTime(m['createdDateTime']),
      lastModifiedDateTime: _parseDateTime(m['lastModifiedDateTime']),
      categories: categories,
      categoriesPresent: m.containsKey('categories'),
      isReminderOn: m['isReminderOn'] as bool?,
      reminderPresent:
          m.containsKey('isReminderOn') || m.containsKey('reminderDateTime'),
      reminderDateTime: _parseDt(m['reminderDateTime']),
      startDateTime: _parseDt(m['startDateTime']),
      startDateTimePresent: m.containsKey('startDateTime'),
      recurrence: m['recurrence'],
      recurrencePresent: m.containsKey('recurrence'),
      checklistItems: _asMapList(m['checklistItems']),
      checklistItemsPresent: m.containsKey('checklistItems'),
      attachments: _asMapList(m['attachments']),
    );
  }
}
