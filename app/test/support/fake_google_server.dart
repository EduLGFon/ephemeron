// Reusable fake Google server for tests.
//
// Serves fixtures over [GoogleApiClient], records calls, and supports scripted
// status codes (410/412/429) via boolean flags (mirrored from `FakeGoogle`)
// or [scriptStatus].
import 'package:ephemeron/data/remote/google_api_client.dart';

/// Reusable fake Google server implementing [GoogleApiClient].
class FakeGoogleServer implements GoogleApiClient {
  FakeGoogleServer({
    List<Map<String, dynamic>>? events,
    List<Map<String, dynamic>>? instances,
    List<Map<String, dynamic>>? calendars,
    List<Map<String, dynamic>>? taskListsResult,
  }) {
    if (events != null) this.events = List<Map<String, dynamic>>.of(events);
    if (instances != null) {
      this.instances = List<Map<String, dynamic>>.of(instances);
    }
    if (calendars != null) {
      this.calendars = List<Map<String, dynamic>>.of(calendars);
    }
    if (taskListsResult != null) {
      this.taskListsResult = List<Map<String, dynamic>>.of(taskListsResult);
    }
  }

  // --- Fixtures (mutable) ---
  List<Map<String, dynamic>> events = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> instances = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> calendars = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> taskListsResult = <Map<String, dynamic>>[];

  // --- Call recording ---
  final List<String> pulledCalendars = <String>[];
  final List<String> pulledTaskLists = <String>[];
  final List<String> patchedEventIds = <String>[];
  final List<String> deletedEvents = <String>[];
  Map<String, dynamic>? lastPatchBody;
  final List<String?> etagHistory = <String?>[];
  String? lastSyncTokenSeen;
  String? lastEtagSeen;
  String? lastInstanceTimeMin;
  String? lastInstanceTimeMax;
  bool? lastInstanceShowDeleted;
  int singleEventsCalls = 0;
  int eventsListCalls = 0;
  int inserts = 0;
  int patches = 0;
  int eventMoves = 0;
  int taskMoves = 0;
  int taskListCreates = 0;
  int taskListPatches = 0;
  String? lastTaskListTitle;
  final List<String> patchedTaskLists = <String>[];
  final List<String> deletedTaskLists = <String>[];
  final List<String> deletedTasks = <String>[];

  // --- Scripted failures (legacy flags) ---
  bool fail410Once = false;
  int fail410OnIncremental = 0;
  int fullFetchCount = 0;
  bool fail412Once = false;
  int? retryAfterSec;

  // --- Generic scripted failures ---
  final Map<String, _GoogleScripted> _scripted = <String, _GoogleScripted>{};

  void scriptStatus(
    String operation,
    int status, {
    int times = 1,
    int? retryAfter,
  }) {
    _scripted[operation] = _GoogleScripted(
      status: status,
      remaining: times,
      retryAfter: retryAfter ?? retryAfterSec,
    );
  }

  void _maybeThrow(String operation) {
    final s = _scripted[operation];
    if (s != null && s.remaining > 0) {
      s.remaining--;
      throw GoogleApiException(
        s.status,
        'scripted',
        retryAfterSec: s.retryAfter,
      );
    }
  }

  @override
  Future<List<Map<String, dynamic>>> calendarList() async {
    _maybeThrow('calendarList');
    return List<Map<String, dynamic>>.of(calendars);
  }

  @override
  Future<CalendarPage> eventsList(
    String calendarId, {
    String? syncToken,
    String? timeMin,
    String? timeMax,
    bool singleEvents = false,
    bool showDeleted = true,
  }) async {
    if (singleEvents) {
      singleEventsCalls++;
      lastInstanceTimeMin = timeMin;
      lastInstanceTimeMax = timeMax;
      lastInstanceShowDeleted = showDeleted;
      _maybeThrow('eventsList');
      return CalendarPage(items: List<Map<String, dynamic>>.of(instances));
    }
    eventsListCalls++;
    if (syncToken == null) {
      fullFetchCount++;
    } else if (fail410OnIncremental > 0) {
      fail410OnIncremental--;
      throw GoogleApiException(410, 'gone');
    }
    if (fail410Once) {
      fail410Once = false;
      throw GoogleApiException(410, 'gone');
    }
    _maybeThrow('eventsList');
    pulledCalendars.add(calendarId);
    lastSyncTokenSeen = syncToken;
    return CalendarPage(
      items: List<Map<String, dynamic>>.of(events),
      nextSyncToken: 'tok123',
    );
  }

  @override
  Future<Map<String, dynamic>> eventInsert(
    String calendarId,
    Map<String, dynamic> body,
  ) async {
    inserts++;
    _maybeThrow('eventInsert');
    return <String, dynamic>{'id': 'r$inserts', 'etag': 'e1'};
  }

  @override
  Future<Map<String, dynamic>> eventPatch(
    String calendarId,
    String eventId,
    Map<String, dynamic> body, {
    String? etag,
  }) async {
    lastEtagSeen = etag;
    etagHistory.add(etag);
    if (fail412Once) {
      fail412Once = false;
      throw GoogleApiException(412, 'etag mismatch');
    }
    _maybeThrow('eventPatch');
    patches++;
    patchedEventIds.add(eventId);
    lastPatchBody = body;
    return <String, dynamic>{'id': eventId, 'etag': 'e$patches'};
  }

  @override
  Future<Map<String, dynamic>> eventMove(
    String sourceCalendarId,
    String eventId,
    String destinationCalendarId,
  ) async {
    eventMoves++;
    _maybeThrow('eventMove');
    return <String, dynamic>{'id': eventId, 'etag': 'moved$eventMoves'};
  }

  @override
  Future<void> eventDelete(String calendarId, String eventId) async {
    _maybeThrow('eventDelete');
    deletedEvents.add(eventId);
  }

  @override
  Future<List<Map<String, dynamic>>> taskLists() async {
    _maybeThrow('taskLists');
    pulledTaskLists.add('called');
    return List<Map<String, dynamic>>.of(taskListsResult);
  }

  @override
  Future<Map<String, dynamic>> taskListCreate(String title) async {
    taskListCreates++;
    lastTaskListTitle = title;
    _maybeThrow('taskListCreate');
    return <String, dynamic>{'id': 'tl$taskListCreates', 'title': title};
  }

  @override
  Future<Map<String, dynamic>> taskListPatch(
    String listId,
    String title,
  ) async {
    taskListPatches++;
    patchedTaskLists.add(listId);
    lastTaskListTitle = title;
    _maybeThrow('taskListPatch');
    return <String, dynamic>{'id': listId, 'title': title};
  }

  @override
  Future<void> taskListDelete(String listId) async {
    _maybeThrow('taskListDelete');
    deletedTaskLists.add(listId);
  }

  @override
  Future<TasksPage> tasksList(String taskListId, {String? updatedMin}) async {
    _maybeThrow('tasksList');
    return TasksPage(items: <Map<String, dynamic>>[], nextUpdatedMin: null);
  }

  @override
  Future<Map<String, dynamic>> taskInsert(
    String taskListId,
    Map<String, dynamic> body,
  ) async {
    _maybeThrow('taskInsert');
    return <String, dynamic>{'id': 't1'};
  }

  @override
  Future<Map<String, dynamic>> taskPatch(
    String taskListId,
    String taskId,
    Map<String, dynamic> body, {
    String? etag,
  }) async {
    _maybeThrow('taskPatch');
    return <String, dynamic>{'id': taskId};
  }

  @override
  Future<Map<String, dynamic>> taskMove(
    String sourceTaskListId,
    String taskId,
    String destinationTaskListId,
  ) async {
    taskMoves++;
    _maybeThrow('taskMove');
    return <String, dynamic>{'id': taskId};
  }

  @override
  Future<void> taskDelete(String taskListId, String taskId) async {
    _maybeThrow('taskDelete');
    deletedTasks.add(taskId);
  }
}

class _GoogleScripted {
  _GoogleScripted({
    required this.status,
    required this.remaining,
    this.retryAfter,
  });
  final int status;
  int remaining;
  final int? retryAfter;
}
