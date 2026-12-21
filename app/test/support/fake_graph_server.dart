// Reusable fake Microsoft Graph server for tests.
//
// Serves fixtures over [MicrosoftGraphClient] + [MicrosoftGraphRequestClient]
// by routing on method+path, records every call, and supports scripted status
// codes (412/429/410) for conflict/rate-limit/gone scenarios. Defaults to the
// OneNote fixtures used by `microsoft_onenote_sync_case.dart` so a bare
// `FakeGraphServer()` behaves like `FakeOneNote`.
import 'dart:convert';

import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';

/// A scripted failure attached to a method+path route.
class _ScriptedFailure {
  _ScriptedFailure({
    required this.status,
    required this.message,
    this.retryAfterSec,
    this.remaining = 1,
  });

  final int status;
  final String message;
  final int? retryAfterSec;
  int remaining;
}

/// Reusable fake Graph server.
class FakeGraphServer
    implements MicrosoftGraphClient, MicrosoftGraphRequestClient {
  FakeGraphServer({
    this.withOneNoteFixtures = true,
    Map<String, Object? Function(FakeGraphRequest)>? routes,
  }) {
    if (routes != null) {
      _routes.addAll(routes);
    }
    // Canned OneNote data (mirrors FakeOneNote).
    remotePageId = 'page-remote';
    remoteTitle = 'Remote note';
    remoteHtml = '<p>Hello <strong>world</strong></p>';
    remoteEtag = 'etag-remote';
  }

  /// Whether the default OneNote fixture routes are active.
  final bool withOneNoteFixtures;

  // --- Canned OneNote data (mutable, like FakeOneNote) ---
  int requestCount = 0;
  final List<String> calls = <String>[];
  String lastPatchBody = '';
  bool failAuth = false;
  bool failFirstPatch = false;
  bool failDeleteNotFound = false;
  bool _patchFailedOnce = false;

  String remotePageId = 'page-remote';
  String remoteTitle = 'Remote note';
  String remoteHtml = '<p>Hello <strong>world</strong></p>';
  String remoteEtag = 'etag-remote';

  // --- Graph read-only canned data ---
  MsIdentity me = const MsIdentity(id: 'u');
  List<MsCalendar> calendars = const <MsCalendar>[];
  List<MsTodoList> todoLists = const <MsTodoList>[];
  final Map<String, List<MsTodoTask>> todoTasks = <String, List<MsTodoTask>>{};

  // --- Routing ---
  final Map<String, Object? Function(FakeGraphRequest)> _routes =
      <String, Object? Function(FakeGraphRequest)>{};
  final Map<String, _ScriptedFailure> _scripted = <String, _ScriptedFailure>{};

  /// Register a handler for `METHOD path`.
  void on(
    String method,
    String path,
    Object? Function(FakeGraphRequest) handler,
  ) {
    _routes['$method $path'] = handler;
  }

  /// Script a status code for `METHOD path` ([times] invocations).
  void scriptStatus(
    String method,
    String path,
    int status, {
    int times = 1,
    String message = 'scripted',
    int? retryAfterSec,
  }) {
    _scripted['$method $path'] = _ScriptedFailure(
      status: status,
      message: message,
      retryAfterSec: retryAfterSec,
      remaining: times,
    );
  }

  String _key(String method, String path) => '$method $path';

  Future<T> _dispatch<T>(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
    Object? Function()? textFactory,
  }) async {
    requestCount++;
    calls.add('$method $path');
    if (failAuth) throw MicrosoftGraphException(401, 'auth');

    final key = _key(method, path);
    final scripted = _scripted[key];
    if (scripted != null && scripted.remaining > 0) {
      scripted.remaining--;
      throw MicrosoftGraphException(
        scripted.status,
        scripted.message,
        retryAfterSec: scripted.retryAfterSec,
      );
    }

    final handler = _routes[key];
    if (handler != null) {
      final req = FakeGraphRequest(
        method: method,
        path: path,
        body: body,
        headers: headers,
      );
      final result = handler(req);
      if (result is Future) {
        final awaited = await result;
        return awaited as T;
      }
      return result as T;
    }

    if (withOneNoteFixtures) {
      return _oneNoteRoute<T>(method, path, body: body, headers: headers);
    }
    // Default empty responses.
    if (textFactory != null) return textFactory() as T;
    return <String, dynamic>{} as T;
  }

  Future<T> _oneNoteRoute<T>(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    // Notebooks.
    if (method == 'GET' && path == '/me/onenote/notebooks') {
      return <String, dynamic>{
        'value': [
          {'id': 'nb1', 'displayName': 'Ephemeron'},
        ],
      } as T;
    }
    if (method == 'POST' && path == '/me/onenote/notebooks') {
      return <String, dynamic>{'id': 'nb1', 'displayName': 'Ephemeron'} as T;
    }
    // Sections.
    if (method == 'GET' && path == '/me/onenote/notebooks/nb1/sections') {
      return <String, dynamic>{
        'value': [
          {'id': 'sec-notes', 'displayName': 'Notes'},
          {'id': 'sec-remote', 'displayName': 'Imported'},
        ],
      } as T;
    }
    if (method == 'POST' && path == '/me/onenote/notebooks/nb1/sections') {
      final name = body?['displayName'];
      return <String, dynamic>{'id': 'sec-$name', 'displayName': name} as T;
    }
    if (method == 'GET' && path == '/me/onenote/notebooks/nb1/sectionGroups') {
      return <String, dynamic>{'value': <Object>[]} as T;
    }
    if (method == 'POST' && path == '/me/onenote/notebooks/nb1/sectionGroups') {
      final name = body?['displayName'];
      return <String, dynamic>{'id': 'grp-$name', 'displayName': name} as T;
    }
    final nestedGroupPost = RegExp(
      r'^/me/onenote/sectionGroups/([^/]+)/sectionGroups$',
    ).firstMatch(path);
    if (method == 'POST' && nestedGroupPost != null) {
      final name = body?['displayName'];
      return <String, dynamic>{'id': 'grp-$name', 'displayName': name} as T;
    }
    final nestedSectionPost = RegExp(
      r'^/me/onenote/sectionGroups/([^/]+)/sections$',
    ).firstMatch(path);
    if (method == 'POST' && nestedSectionPost != null) {
      final name = body?['displayName'];
      return <String, dynamic>{'id': 'sec-$name', 'displayName': name} as T;
    }
    final nestedGroupGet = RegExp(
      r'^/me/onenote/sectionGroups/([^/]+)/sectionGroups$',
    ).firstMatch(path);
    if (method == 'GET' && nestedGroupGet != null) {
      return <String, dynamic>{'value': <Object>[]} as T;
    }
    final nestedSectionGet = RegExp(
      r'^/me/onenote/sectionGroups/([^/]+)/sections$',
    ).firstMatch(path);
    if (method == 'GET' && nestedSectionGet != null) {
      return <String, dynamic>{'value': <Object>[]} as T;
    }
    if (method == 'PATCH' &&
        (path.startsWith('/me/onenote/sections/') ||
            path.startsWith('/me/onenote/sectionGroups/'))) {
      final name = body?['displayName'];
      return <String, dynamic>{
        '@odata.etag': 'etag-updated',
        'displayName': name,
      } as T;
    }
    if (method == 'DELETE' &&
        (path.startsWith('/me/onenote/sections/') ||
            path.startsWith('/me/onenote/sectionGroups/'))) {
      return <String, dynamic>{} as T;
    }
    // Pages list.
    if (method == 'GET' &&
        path.startsWith('/me/onenote/sections/') &&
        path.endsWith('/pages')) {
      final sec = path.split('/')[4];
      if (sec == 'sec-remote') {
        return <String, dynamic>{
          'value': [
            {
              'id': remotePageId,
              'title': remoteTitle,
              '@odata.etag': remoteEtag,
            },
          ],
        } as T;
      }
      return <String, dynamic>{'value': <Object>[]} as T;
    }
    // Page metadata.
    if (method == 'GET' && path == '/me/onenote/pages/page-existing') {
      return <String, dynamic>{'@odata.etag': 'etag-new'} as T;
    }
    // Create page POST returns id (requestJson not used for content, but be safe).
    if (method == 'POST' &&
        path.startsWith('/me/onenote/sections/') &&
        path.endsWith('/pages')) {
      return <String, dynamic>{
        'id': 'page-created',
        '@odata.etag': 'etag-created',
      } as T;
    }
    // PATCH content.
    if (method == 'PATCH' &&
        path.startsWith('/me/onenote/pages/') &&
        path.endsWith('/content')) {
      if (failFirstPatch &&
          !_patchFailedOnce &&
          headers?['If-Match'] == 'etag-old') {
        _patchFailedOnce = true;
        throw MicrosoftGraphException(412, 'precondition failed');
      }
      return <String, dynamic>{'@odata.etag': 'etag-updated'} as T;
    }
    // Delete page.
    if (method == 'DELETE' && path.startsWith('/me/onenote/pages/')) {
      if (failDeleteNotFound) {
        throw MicrosoftGraphException(404, 'ErrorItemNotFound');
      }
      return <String, dynamic>{} as T;
    }
    return <String, dynamic>{} as T;
  }

  @override
  Future<MsIdentity> getMe() async => me;

  @override
  Future<List<MsCalendar>> listCalendars() async =>
      List<MsCalendar>.of(calendars);

  @override
  Future<List<MsEvent>> calendarView(
    DateTime startUtc,
    DateTime endUtc, {
    String? calendarId,
  }) async => const <MsEvent>[];

  @override
  Future<List<MsTodoList>> listTodoLists() async =>
      List<MsTodoList>.of(todoLists);

  @override
  Future<List<MsTodoTask>> listTodoTasks(String listId) async =>
      List<MsTodoTask>.of(todoTasks[listId] ?? const <MsTodoTask>[]);

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    // Page content GET is served via requestText in the engine; requestJson
    // is only used for metadata. Keep scripted handling.
    if (method == 'GET' && path == '/me/onenote/pages/$remotePageId/content') {
      // Mirror FakeOneNote: requestJson not used for content.
    }
    return _dispatch<Map<String, dynamic>>(
      method,
      path,
      body: body,
      headers: headers,
    );
  }

  @override
  Future<String> requestText(
    String method,
    String path, {
    String? body,
    String? contentType,
    Map<String, String>? headers,
  }) async {
    requestCount++;
    calls.add('$method $path');
    if (failAuth) throw MicrosoftGraphException(401, 'auth');

    final key = _key(method, path);
    final scripted = _scripted[key];
    if (scripted != null && scripted.remaining > 0) {
      scripted.remaining--;
      throw MicrosoftGraphException(
        scripted.status,
        scripted.message,
        retryAfterSec: scripted.retryAfterSec,
      );
    }
    // scripted failFirstPatch for PATCH handled below via flag.

    final handler = _routes[key];
    if (handler != null) {
      final req = FakeGraphRequest(
        method: method,
        path: path,
        body: body == null ? null : <String, dynamic>{},
        headers: headers,
        rawBody: body,
        contentType: contentType,
      );
      final result = handler(req);
      if (result is Future) {
        final awaited = await result;
        if (awaited is String) return awaited;
        if (awaited == null) return '';
        return awaited.toString();
      }
      if (result is String) return result;
      if (result == null) return '';
      return result.toString();
    }

    if (method == 'GET' && path == '/me/onenote/pages/$remotePageId/content') {
      return remoteHtml;
    }
    if (method == 'POST' &&
        path.startsWith('/me/onenote/sections/') &&
        path.endsWith('/pages')) {
      lastPatchBody = body ?? '';
      return jsonEncode({'id': 'page-created', '@odata.etag': 'etag-created'});
    }
    if (method == 'PATCH' &&
        path.startsWith('/me/onenote/pages/') &&
        path.endsWith('/content')) {
      lastPatchBody = body ?? '';
      if (failFirstPatch &&
          !_patchFailedOnce &&
          headers?['If-Match'] == 'etag-old') {
        _patchFailedOnce = true;
        throw MicrosoftGraphException(412, 'precondition failed');
      }
      return jsonEncode({'@odata.etag': 'etag-updated'});
    }
    if (withOneNoteFixtures) {
      // fall through
    }
    return '';
  }
}

/// Request payload passed to a registered route handler.
class FakeGraphRequest {
  const FakeGraphRequest({
    required this.method,
    required this.path,
    this.body,
    this.headers,
    this.rawBody,
    this.contentType,
  });

  final String method;
  final String path;
  final Map<String, dynamic>? body;
  final Map<String, String>? headers;
  final String? rawBody;
  final String? contentType;
}
