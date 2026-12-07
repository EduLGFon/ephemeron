// Read-only contacts import. Never writes to providers, never logs PII.
import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:http/http.dart' as http;

import '../../../core/time/time.dart';
import '../../../data/drift/app_database.dart';
import '../../../data/repositories/contacts_repository.dart';

const String _googlePeopleBase = 'https://people.googleapis.com/v1';
const String _msGraphBase = 'https://graph.microsoft.com/v1.0';

class ContactsSyncException implements Exception {
  ContactsSyncException(this.status, this.code, {this.retryAfterSec});

  final int status;
  final String code;
  final int? retryAfterSec;

  bool get isUnauthorized => status == 401;
  bool get isForbidden => status == 403;
  bool get isGone => status == 410;
  bool get isRateLimited => status == 429;
  bool get isServerError => status >= 500 && status <= 599;
  bool get isTransient => isRateLimited || isServerError || status == 408;

  @override
  String toString() => 'ContactsSyncException($status, $code)';
}

/// Thrown when import stops at the safety page cap. No deletions or cursor
/// advance are persisted; callers should show an "import incomplete" state.
class ContactsSyncIncompleteException implements Exception {
  const ContactsSyncIncompleteException({
    required this.source,
    required this.pagesFetched,
  });

  final String source;
  final int pagesFetched;

  @override
  String toString() =>
      'ContactsSyncIncompleteException($source, pagesFetched=$pagesFetched)';
}

class GooglePeoplePage {
  const GooglePeoplePage({
    required this.connections,
    this.nextPageToken,
    this.nextSyncToken,
  });

  final List<Map<String, dynamic>> connections;
  final String? nextPageToken;
  final String? nextSyncToken;
}

abstract class GooglePeopleClient {
  Future<GooglePeoplePage> listConnections({
    String? pageToken,
    String? syncToken,
  });
}

class MicrosoftContactsPage {
  const MicrosoftContactsPage({
    required this.contacts,
    this.nextLink,
    this.deltaLink,
  });

  final List<Map<String, dynamic>> contacts;
  final String? nextLink;
  final String? deltaLink;
}

abstract class MicrosoftContactsClient {
  /// Fetches contacts. [url] is an absolute next/delta link when continuing;
  /// when null, the client fetches the first page of the contacts collection.
  Future<MicrosoftContactsPage> listContacts({String? url});
}

Future<void> _defaultRetryDelay(Duration d) => Future<void>.delayed(d);

Duration _retryDelayFor(int status, int? retryAfterSec, int attempt) {
  if (retryAfterSec != null && retryAfterSec > 0) {
    final d = Duration(seconds: retryAfterSec);
    return d > const Duration(seconds: 10) ? const Duration(seconds: 10) : d;
  }
  if (status == 429) return const Duration(seconds: 1);
  final ms = min(500 * (1 << attempt), 4000);
  return Duration(milliseconds: ms);
}

int? _retryAfterFromHeaders(Map<String, String> headers) {
  for (final e in headers.entries) {
    if (e.key.toLowerCase() == 'retry-after') {
      return int.tryParse(e.value.trim());
    }
  }
  return null;
}

class HttpGooglePeopleClient implements GooglePeopleClient {
  HttpGooglePeopleClient({
    required this.accessToken,
    http.Client? httpClient,
    Future<void> Function(Duration)? retryDelay,
    this.baseUrl = _googlePeopleBase,
  }) : _http = httpClient ?? http.Client(),
       _retryDelay = retryDelay ?? _defaultRetryDelay;

  final Future<String?> Function() accessToken;
  final http.Client _http;
  final Future<void> Function(Duration) _retryDelay;
  final String baseUrl;

  static const int _maxRetries = 2;

  @override
  Future<GooglePeoplePage> listConnections({
    String? pageToken,
    String? syncToken,
  }) async {
    final q = <String, String>{
      'personFields': 'names,emailAddresses,photos,phoneNumbers,organizations',
      'pageSize': '200',
      'requestSyncToken': 'true',
    };
    if (pageToken != null && pageToken.isNotEmpty) q['pageToken'] = pageToken;
    if (syncToken != null && syncToken.isNotEmpty) q['syncToken'] = syncToken;
    final uri = Uri.parse('$baseUrl/people/me/connections')
        .replace(queryParameters: q);
    final json = await _getJson(uri);
    final connections = ((json['connections'] as List?) ?? const <Object>[])
        .whereType<Map<String, dynamic>>()
        .toList();
    return GooglePeoplePage(
      connections: connections,
      nextPageToken: _str(json['nextPageToken']),
      nextSyncToken: _str(json['nextSyncToken']),
    );
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    var attempt = 0;
    while (true) {
      final token = await accessToken();
      if (token == null || token.isEmpty) {
        throw ContactsSyncException(401, 'no_token');
      }
      final r = await _http.get(
        uri,
        headers: <String, String>{
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
        },
      );
      if (r.statusCode >= 200 && r.statusCode < 300) {
        return _decodeJson(r.body);
      }
      final retryAfter = _retryAfterFromHeaders(r.headers);
      final err = ContactsSyncException(
        r.statusCode,
        'google_people_error',
        retryAfterSec: retryAfter,
      );
      if (attempt >= _maxRetries || !err.isTransient) throw err;
      await _retryDelay(_retryDelayFor(r.statusCode, retryAfter, attempt));
      attempt++;
    }
  }

  static Map<String, dynamic> _decodeJson(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map<String, dynamic>) return j;
      throw ContactsSyncException(0, 'malformed_json');
    } on ContactsSyncException {
      rethrow;
    } catch (_) {
      throw ContactsSyncException(0, 'malformed_json');
    }
  }

  static String? _str(Object? v) {
    if (v is String && v.isNotEmpty) return v;
    return null;
  }
}

class HttpMicrosoftContactsClient implements MicrosoftContactsClient {
  HttpMicrosoftContactsClient({
    required this.accessToken,
    http.Client? httpClient,
    Future<void> Function(Duration)? retryDelay,
    this.baseUrl = _msGraphBase,
  }) : _http = httpClient ?? http.Client(),
       _retryDelay = retryDelay ?? _defaultRetryDelay;

  final Future<String?> Function() accessToken;
  final http.Client _http;
  final Future<void> Function(Duration) _retryDelay;
  final String baseUrl;

  static const int _maxRetries = 2;

  @override
  Future<MicrosoftContactsPage> listContacts({String? url}) async {
    final uri = url != null && url.isNotEmpty
        ? Uri.parse(url)
        : Uri.parse('$baseUrl/me/contacts/delta').replace(
            queryParameters: const <String, String>{
              r'$select': 'displayName,emailAddresses,businessPhones,mobilePhone,companyName',
              r'$top': '200',
            },
          );
    final json = await _getJson(uri);
    final contacts = ((json['value'] as List?) ?? const <Object>[])
        .whereType<Map<String, dynamic>>()
        .toList();
    return MicrosoftContactsPage(
      contacts: contacts,
      nextLink: _str(json['@odata.nextLink']),
      deltaLink: _str(json['@odata.deltaLink']),
    );
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    var attempt = 0;
    while (true) {
      final token = await accessToken();
      if (token == null || token.isEmpty) {
        throw ContactsSyncException(401, 'no_token');
      }
      final r = await _http.get(
        uri,
        headers: <String, String>{
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
        },
      );
      if (r.statusCode >= 200 && r.statusCode < 300) {
        return _decodeJson(r.body);
      }
      final retryAfter = _retryAfterFromHeaders(r.headers);
      final err = ContactsSyncException(
        r.statusCode,
        'microsoft_contacts_error',
        retryAfterSec: retryAfter,
      );
      if (attempt >= _maxRetries || !err.isTransient) throw err;
      await _retryDelay(_retryDelayFor(r.statusCode, retryAfter, attempt));
      attempt++;
    }
  }

  static Map<String, dynamic> _decodeJson(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map<String, dynamic>) return j;
      throw ContactsSyncException(0, 'malformed_json');
    } on ContactsSyncException {
      rethrow;
    } catch (_) {
      throw ContactsSyncException(0, 'malformed_json');
    }
  }

  static String? _str(Object? v) {
    if (v is String && v.isNotEmpty) return v;
    return null;
  }
}

class ContactsSyncResult {
  const ContactsSyncResult({
    required this.source,
    required this.imported,
    required this.deleted,
    required this.pages,
    required this.fullResync,
  });

  final String source;
  final int imported;
  final int deleted;
  final int pages;
  final bool fullResync;
}

/// Read-only contact import. Imports provider contacts into local DB; never
/// writes to providers.
class ContactsSyncEngine {
  ContactsSyncEngine(
    this._db, {
    ContactsRepository? repository,
    this.maxPages = 50,
  }) : _repo = repository ?? ContactsRepository(_db);

  final AppDatabase _db;
  final ContactsRepository _repo;

  final int maxPages;

  Future<ContactsSyncResult> importGoogle({
    required String account,
    required GooglePeopleClient client,
  }) async {
    final tokenKey = _googleSyncTokenKey(account);
    var syncToken = await _getState(tokenKey);
    var fullResync = syncToken == null || syncToken.isEmpty;
    String? pageToken;
    var pages = 0;
    final seen = <String>{};
    var imported = 0;

    while (true) {
      if (pages >= maxPages) {
        throw ContactsSyncIncompleteException(
          source: 'google',
          pagesFetched: pages,
        );
      }
      late final GooglePeoplePage page;
      try {
        page = await client.listConnections(
          pageToken: pageToken,
          syncToken: pageToken == null ? syncToken : null,
        );
      } on ContactsSyncException catch (e) {
        if (e.isGone && !fullResync) {
          // Sync token expired: restart full import.
          await _deleteState(tokenKey);
          return importGoogleFull(account: account, client: client);
        }
        rethrow;
      }
      pages++;
      for (final raw in page.connections) {
        final remoteId = _str(raw['resourceName']);
        if (remoteId == null) continue;
        if (_isGoogleDeleted(raw)) {
          await _softDeleteByRemoteId(
            account: account,
            source: 'google',
            remoteId: remoteId,
          );
          continue;
        }
        final upsert = _mapGooglePerson(raw);
        if (upsert == null) continue;
        seen.add(upsert.remoteId);
        await _repo.upsert(account, 'google', upsert);
        imported++;
      }
      final nextPage = page.nextPageToken;
      if (nextPage != null && nextPage.isNotEmpty) {
        pageToken = nextPage;
        continue;
      }
      if (page.nextSyncToken != null && page.nextSyncToken!.isNotEmpty) {
        await _setState(tokenKey, page.nextSyncToken!);
      }
      break;
    }

    final deleted = fullResync
        ? await _repo.softDeleteMissing(
            account: account,
            source: 'google',
            seenRemoteIds: seen,
          )
        : 0;
    return ContactsSyncResult(
      source: 'google',
      imported: imported,
      deleted: deleted,
      pages: pages,
      fullResync: fullResync,
    );
  }

  /// Full resync without a sync token (used after 410).
  Future<ContactsSyncResult> importGoogleFull({
    required String account,
    required GooglePeopleClient client,
  }) async {
    final tokenKey = _googleSyncTokenKey(account);
    String? pageToken;
    var pages = 0;
    final seen = <String>{};
    var imported = 0;
    while (true) {
      if (pages >= maxPages) {
        throw ContactsSyncIncompleteException(
          source: 'google',
          pagesFetched: pages,
        );
      }
      final page = await client.listConnections(pageToken: pageToken);
      pages++;
      for (final raw in page.connections) {
        final remoteId = _str(raw['resourceName']);
        if (remoteId == null) continue;
        if (_isGoogleDeleted(raw)) {
          await _softDeleteByRemoteId(
            account: account,
            source: 'google',
            remoteId: remoteId,
          );
          continue;
        }
        final upsert = _mapGooglePerson(raw);
        if (upsert == null) continue;
        seen.add(upsert.remoteId);
        await _repo.upsert(account, 'google', upsert);
        imported++;
      }
      final nextPage = page.nextPageToken;
      if (nextPage != null && nextPage.isNotEmpty) {
        pageToken = nextPage;
        continue;
      }
      if (page.nextSyncToken != null && page.nextSyncToken!.isNotEmpty) {
        await _setState(tokenKey, page.nextSyncToken!);
      }
      break;
    }
    final deleted = await _repo.softDeleteMissing(
      account: account,
      source: 'google',
      seenRemoteIds: seen,
    );
    return ContactsSyncResult(
      source: 'google',
      imported: imported,
      deleted: deleted,
      pages: pages,
      fullResync: true,
    );
  }

  Future<ContactsSyncResult> importMicrosoft({
    required String account,
    required MicrosoftContactsClient client,
  }) async {
    final deltaKey = _microsoftDeltaKey(account);
    String? url = await _getState(deltaKey);
    var fullResync = url == null || url.isEmpty;
    if (fullResync) url = null;
    var pages = 0;
    final seen = <String>{};
    var imported = 0;

    while (true) {
      if (pages >= maxPages) {
        throw ContactsSyncIncompleteException(
          source: 'microsoft',
          pagesFetched: pages,
        );
      }
      late final MicrosoftContactsPage page;
      try {
        page = await client.listContacts(url: url);
      } on ContactsSyncException catch (e) {
        if ((e.isGone || e.status == 410) && !fullResync) {
          await _deleteState(deltaKey);
          return importMicrosoftFull(account: account, client: client);
        }
        rethrow;
      }
      pages++;
      for (final raw in page.contacts) {
        final removed = raw['@removed'];
        final id = _str(raw['id']);
        if (removed != null && id != null) {
          // Delta removal: soft-delete by remote id.
          await _softDeleteByRemoteId(
            account: account,
            source: 'microsoft',
            remoteId: id,
          );
          continue;
        }
        final upsert = _mapMicrosoftContact(raw);
        if (upsert == null) continue;
        seen.add(upsert.remoteId);
        await _repo.upsert(account, 'microsoft', upsert);
        imported++;
      }
      final next = page.nextLink;
      if (next != null && next.isNotEmpty) {
        url = next;
        continue;
      }
      final delta = page.deltaLink;
      if (delta != null && delta.isNotEmpty) {
        await _setState(deltaKey, delta);
      }
      break;
    }

    final deleted = fullResync
        ? await _repo.softDeleteMissing(
            account: account,
            source: 'microsoft',
            seenRemoteIds: seen,
          )
        : 0;
    return ContactsSyncResult(
      source: 'microsoft',
      imported: imported,
      deleted: deleted,
      pages: pages,
      fullResync: fullResync,
    );
  }

  Future<ContactsSyncResult> importMicrosoftFull({
    required String account,
    required MicrosoftContactsClient client,
  }) async {
    final deltaKey = _microsoftDeltaKey(account);
    String? url;
    var pages = 0;
    final seen = <String>{};
    var imported = 0;
    while (true) {
      if (pages >= maxPages) {
        throw ContactsSyncIncompleteException(
          source: 'microsoft',
          pagesFetched: pages,
        );
      }
      final page = await client.listContacts(url: url);
      pages++;
      for (final raw in page.contacts) {
        final removed = raw['@removed'];
        final id = _str(raw['id']);
        if (removed != null && id != null) {
          await _softDeleteByRemoteId(
            account: account,
            source: 'microsoft',
            remoteId: id,
          );
          continue;
        }
        final upsert = _mapMicrosoftContact(raw);
        if (upsert == null) continue;
        seen.add(upsert.remoteId);
        await _repo.upsert(account, 'microsoft', upsert);
        imported++;
      }
      final next = page.nextLink;
      if (next != null && next.isNotEmpty) {
        url = next;
        continue;
      }
      final delta = page.deltaLink;
      if (delta != null && delta.isNotEmpty) {
        await _setState(deltaKey, delta);
      }
      break;
    }
    final deleted = await _repo.softDeleteMissing(
      account: account,
      source: 'microsoft',
      seenRemoteIds: seen,
    );
    return ContactsSyncResult(
      source: 'microsoft',
      imported: imported,
      deleted: deleted,
      pages: pages,
      fullResync: true,
    );
  }

  Future<void> _softDeleteByRemoteId({
    required String account,
    required String source,
    required String remoteId,
  }) async {
    final row =
        await (_db.select(_db.contacts)
              ..where(
                (c) =>
                    c.account.equals(account) &
                    c.source.equals(source) &
                    c.remoteId.equals(remoteId) &
                    c.deletedAt.isNull(),
              )
              ..limit(1))
            .getSingleOrNull();
    if (row == null) return;
    await (_db.update(_db.contacts)..where((c) => c.id.equals(row.id))).write(
      ContactsCompanion(deletedAt: Value(nowMs()), updatedAt: Value(nowMs())),
    );
  }

  static bool _isGoogleDeleted(Map<String, dynamic> raw) {
    final meta = raw['metadata'];
    if (meta is Map<String, dynamic>) {
      return meta['deleted'] == true;
    }
    return false;
  }

  static ContactUpsert? _mapGooglePerson(Map<String, dynamic> raw) {
    final remoteId = _str(raw['resourceName']);
    if (remoteId == null) return null;
    final name = _firstName(raw['names']);
    final email = _firstValue(raw['emailAddresses']);
    final photoUrl = _firstPhoto(raw['photos']);
    final phones = _allValues(raw['phoneNumbers']);
    final company = _firstOrg(raw['organizations']);
    return ContactUpsert(
      remoteId: remoteId,
      name: name,
      email: email,
      photoUrl: photoUrl,
      phones: phones,
      company: company,
      updatedAt: nowMs(),
    );
  }

  static ContactUpsert? _mapMicrosoftContact(Map<String, dynamic> raw) {
    final remoteId = _str(raw['id']);
    if (remoteId == null) return null;
    final name = _str(raw['displayName']);
    final company = _str(raw['companyName']);
    final email = _firstGraphEmail(raw['emailAddresses']);
    final phones = <String>[];
    final mobile = _str(raw['mobilePhone']);
    if (mobile != null) phones.add(mobile);
    final business = raw['businessPhones'];
    if (business is List) {
      for (final p in business) {
        final s = _str(p);
        if (s != null && !phones.contains(s)) phones.add(s);
      }
    }
    return ContactUpsert(
      remoteId: remoteId,
      name: name,
      email: email,
      photoUrl: null,
      phones: phones,
      company: company,
      updatedAt: nowMs(),
    );
  }

  static String? _firstName(Object? raw) {
    if (raw is! List) return null;
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final display = _str(item['displayName']);
      if (display != null) return display;
      final given = _str(item['givenName']);
      final family = _str(item['familyName']);
      final combined = [given, family].whereType<String>().join(' ').trim();
      if (combined.isNotEmpty) return combined;
    }
    return null;
  }

  static String? _firstValue(Object? raw) {
    if (raw is! List) return null;
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final v = _str(item['value']);
      if (v != null) return v;
    }
    return null;
  }

  static List<String> _allValues(Object? raw) {
    if (raw is! List) return const <String>[];
    final out = <String>[];
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final v = _str(item['value']);
      if (v != null && !out.contains(v)) out.add(v);
    }
    return out;
  }

  static String? _firstPhoto(Object? raw) {
    if (raw is! List) return null;
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final v = _str(item['url']);
      if (v != null) return v;
    }
    return null;
  }

  static String? _firstOrg(Object? raw) {
    if (raw is! List) return null;
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final v = _str(item['name']);
      if (v != null) return v;
    }
    return null;
  }

  static String? _firstGraphEmail(Object? raw) {
    if (raw is! List) return null;
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final v = _str(item['address']);
      if (v != null) return v;
    }
    return null;
  }

  static String? _str(Object? v) {
    if (v is String) {
      final t = v.trim();
      if (t.isNotEmpty) return t;
    }
    return null;
  }

  static String _googleSyncTokenKey(String account) =>
      'contacts:google:$account:syncToken';

  static String _microsoftDeltaKey(String account) =>
      'contacts:microsoft:$account:deltaLink';

  Future<String?> _getState(String key) async {
    final row =
        await (_db.select(_db.syncState)
              ..where((s) => s.key.equals(key))
              ..limit(1))
            .getSingleOrNull();
    return row?.value;
  }

  Future<void> _setState(String key, String value) async {
    await _db
        .into(_db.syncState)
        .insertOnConflictUpdate(
          SyncStateCompanion.insert(
            key: key,
            value: Value(value),
            lastSyncAt: Value(nowMs()),
            lastError: const Value(null),
          ),
        );
  }

  Future<void> _deleteState(String key) async {
    await (_db.delete(_db.syncState)..where((s) => s.key.equals(key))).go();
  }
}
