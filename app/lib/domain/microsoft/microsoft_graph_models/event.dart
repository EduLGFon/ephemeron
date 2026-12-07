part of '../microsoft_graph_models.dart';

class MsItemBody {
  const MsItemBody({this.contentType, this.content});

  final String? contentType;
  final String? content;

  factory MsItemBody.fromMap(Map<String, dynamic>? m) {
    if (m == null) return const MsItemBody();
    return MsItemBody(
      contentType: m['contentType'] as String?,
      content: m['content'] as String?,
    );
  }
}

class MsOnlineMeetingInfo {
  const MsOnlineMeetingInfo({this.joinUrl});

  final String? joinUrl;

  factory MsOnlineMeetingInfo.fromMap(Map<String, dynamic>? m) {
    if (m == null) return const MsOnlineMeetingInfo();
    return MsOnlineMeetingInfo(joinUrl: m['joinUrl'] as String?);
  }
}

class MsEventAttachment {
  const MsEventAttachment({
    this.id,
    this.name,
    this.contentType,
    this.size,
    this.isInline = false,
    this.lastModifiedDateTime,
  });

  final String? id;
  final String? name;
  final String? contentType;
  final int? size;
  final bool isInline;
  final DateTime? lastModifiedDateTime;

  factory MsEventAttachment.fromMap(Map<String, dynamic> m) {
    DateTime? lastMod;
    final rawLast = m['lastModifiedDateTime'];
    if (rawLast is String) lastMod = DateTime.tryParse(rawLast)?.toUtc();
    return MsEventAttachment(
      id: m['id'] as String?,
      name: m['name'] as String?,
      contentType: m['contentType'] as String?,
      size: m['size'] is int ? m['size'] as int : null,
      isInline: m['isInline'] as bool? ?? false,
      lastModifiedDateTime: lastMod,
    );
  }
}

class MsEvent {
  const MsEvent({
    required this.id,
    this.subject,
    this.bodyPreview,
    this.body,
    this.start,
    this.end,
    this.isAllDay = false,
    this.location,
    this.showAs,
    this.isCancelled = false,
    this.seriesMasterId,
    this.type,
    this.recurrence,
    this.onlineMeetingUrl,
    this.onlineMeetingProvider,
    this.onlineMeeting,
    this.attendees = const [],
    this.organizer,
    this.lastModifiedDateTime,
    this.createdDateTime,
    this.categories = const [],
    this.attachments = const [],
    this.isReminderOn,
    this.reminderMinutesBeforeStart,
    this.sourceKeys = const {},
  });

  final String id;
  final String? subject;
  final String? bodyPreview;
  final MsItemBody? body;
  final MsDateTimeTimeZone? start;
  final MsDateTimeTimeZone? end;
  final bool isAllDay;
  final MsLocation? location;
  final String? showAs;
  final bool isCancelled;
  final String? seriesMasterId;
  final String? type;
  final MsRecurrence? recurrence;
  final String? onlineMeetingUrl;
  final String? onlineMeetingProvider;
  final MsOnlineMeetingInfo? onlineMeeting;
  final List<MsAttendee> attendees;
  final MsAttendee? organizer;
  final DateTime? lastModifiedDateTime;
  final DateTime? createdDateTime;
  final List<String> categories;
  final List<MsEventAttachment> attachments;
  final bool? isReminderOn;
  final int? reminderMinutesBeforeStart;

  /// Top-level JSON keys present in the Graph response this event was parsed
  /// from. Empty for manually constructed events (treated as "all present").
  /// Used to distinguish an absent field (omitted by $select) from an
  /// explicit empty/null value during pull reconciliation.
  final Set<String> sourceKeys;

  factory MsEvent.fromMap(Map<String, dynamic> m) {
    DateTime? lastMod;
    final rawLast = m['lastModifiedDateTime'];
    if (rawLast is String) lastMod = DateTime.tryParse(rawLast)?.toUtc();
    DateTime? created;
    final rawCreated = m['createdDateTime'];
    if (rawCreated is String) created = DateTime.tryParse(rawCreated)?.toUtc();
    final categoriesRaw = m['categories'];
    final categories = categoriesRaw is List
        ? categoriesRaw.whereType<String>().toList()
        : const <String>[];
    final attachmentsRaw = m['attachments'];
    final attachments = attachmentsRaw is List
        ? attachmentsRaw
              .whereType<Map<String, dynamic>>()
              .map(MsEventAttachment.fromMap)
              .toList()
        : const <MsEventAttachment>[];
    return MsEvent(
      id: (m['id'] as String?) ?? '',
      subject: m['subject'] as String?,
      bodyPreview: m['bodyPreview'] as String?,
      body: m['body'] is Map<String, dynamic>
          ? MsItemBody.fromMap(m['body'] as Map<String, dynamic>)
          : null,
      start: m['start'] is Map<String, dynamic>
          ? MsDateTimeTimeZone.fromMap(m['start'] as Map<String, dynamic>)
          : null,
      end: m['end'] is Map<String, dynamic>
          ? MsDateTimeTimeZone.fromMap(m['end'] as Map<String, dynamic>)
          : null,
      isAllDay: m['isAllDay'] as bool? ?? false,
      location: m['location'] is Map<String, dynamic>
          ? MsLocation.fromMap(m['location'] as Map<String, dynamic>)
          : null,
      showAs: m['showAs'] as String?,
      isCancelled: m['isCancelled'] as bool? ?? false,
      seriesMasterId: m['seriesMasterId'] as String?,
      type: m['type'] as String?,
      recurrence: m['recurrence'] is Map<String, dynamic>
          ? MsRecurrence.fromMap(m['recurrence'] as Map<String, dynamic>)
          : null,
      onlineMeetingUrl: m['onlineMeetingUrl'] as String?,
      onlineMeetingProvider: m['onlineMeetingProvider'] as String?,
      onlineMeeting: m['onlineMeeting'] is Map<String, dynamic>
          ? MsOnlineMeetingInfo.fromMap(
              m['onlineMeeting'] as Map<String, dynamic>,
            )
          : null,
      attendees: m['attendees'] is List
          ? (m['attendees'] as List)
                .whereType<Map<String, dynamic>>()
                .map(MsAttendee.fromMap)
                .toList()
          : const [],
      organizer: m['organizer'] is Map<String, dynamic>
          ? MsAttendee.fromMap(m['organizer'] as Map<String, dynamic>)
          : null,
      lastModifiedDateTime: lastMod,
      createdDateTime: created,
      categories: categories,
      attachments: attachments,
      isReminderOn: m['isReminderOn'] as bool?,
      reminderMinutesBeforeStart: m['reminderMinutesBeforeStart'] is int
          ? m['reminderMinutesBeforeStart'] as int
          : null,
      sourceKeys: m.keys.toSet(),
    );
  }
}
