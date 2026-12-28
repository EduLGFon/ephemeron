// ignore_for_file: prefer_initializing_formals, type_init_formals

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:drift/drift.dart';
import 'package:http/http.dart' as http;

import '../../../core/config/app_config.dart';
import '../../../data/drift/app_database.dart';
import '../../settings/data/backup_service.dart';
import '../../settings/data/backup_service/cloud_backup.dart';

enum CloudProvider { google, microsoft }

extension CloudProviderName on CloudProvider {
  String get wireName => switch (this) {
    CloudProvider.google => 'google',
    CloudProvider.microsoft => 'microsoft',
  };
}

class CloudBackupEntry {
  const CloudBackupEntry({
    required this.provider,
    required this.remoteId,
    required this.name,
    required this.modifiedUtc,
    required this.size,
    required this.etag,
  });

  final CloudProvider provider;
  final String remoteId;
  final String name;
  final int? modifiedUtc;
  final int? size;
  final String? etag;
}

class CloudAttachmentEntry {
  const CloudAttachmentEntry({
    required this.provider,
    required this.attachmentId,
    required this.remoteId,
    required this.name,
    required this.mime,
    required this.size,
    required this.etag,
  });

  final CloudProvider provider;
  final String attachmentId;
  final String remoteId;
  final String? name;
  final String? mime;
  final int? size;
  final String? etag;
}

enum CloudStorageErrorKind {
  auth,
  notFound,
  tooLarge,
  network,
  server,
  invalidResponse,
  validation,
}

class CloudStorageException implements Exception {
  const CloudStorageException(
    this.kind,
    this.message, {
    this.statusCode,
    this.reason,
  });

  final CloudStorageErrorKind kind;
  final String message;
  final int? statusCode;

  /// Sanitized provider reason token parsed from the error body (for example
  /// `SERVICE_DISABLED` or `insufficientPermissions`). Never a message,
  /// URL, token, email or full body.
  final String? reason;

  @override
  String toString() {
    final code = statusCode == null ? '' : ' status=$statusCode';
    return 'CloudStorageException(${kind.name}, $message$code)';
  }
}

class CloudStorageSyncResult {
  const CloudStorageSyncResult._({
    required this.ok,
    required this.status,
    this.entry,
  });

  const CloudStorageSyncResult.ok({
    required String status,
    CloudBackupEntry? entry,
  }) : this._(ok: true, status: status, entry: entry);

  const CloudStorageSyncResult.skipped({required String status})
    : this._(ok: true, status: status);

  const CloudStorageSyncResult.failure({required String status})
    : this._(ok: false, status: status);

  final bool ok;
  final String status;
  final CloudBackupEntry? entry;
}

const int maxCloudBackupBytes = 25 * 1024 * 1024;
const int maxCloudAttachmentBytes = 25 * 1024 * 1024;

abstract class CloudStorageClient {
  CloudProvider get provider;

  Future<CloudBackupEntry> uploadBackup({
    required String name,
    required Uint8List bytes,
    String? existingRemoteId,
  });

  Future<List<CloudBackupEntry>> listBackups();

  Future<Uint8List> downloadBackup(String remoteId);

  Future<CloudAttachmentEntry> uploadAttachment({
    required String attachmentId,
    required String name,
    required Uint8List bytes,
    required String mime,
    String? existingRemoteId,
  });

  Future<Uint8List> downloadAttachment(String remoteId);
}

/// Minimal request abstraction so tests can inject a fake without real HTTP.
typedef CloudRequest = Future<CloudResponse> Function(
  String method,
  Uri uri, {
  Map<String, String>? headers,
  Object? body,
  int? maxResponseBytes,
});

class CloudResponse {
  const CloudResponse({
    required this.statusCode,
    required this.bodyBytes,
    this.headers = const <String, String>{},
  });

  final int statusCode;
  final Uint8List bodyBytes;
  final Map<String, String> headers;

  String get bodyText => utf8.decode(bodyBytes, allowMalformed: true);
}

class HttpCloudRequestClient {
  HttpCloudRequestClient({
    required Future<String?> Function() accessToken,
    http.Client? httpClient,
    this.maxRetries = 2,
    this.retryDelay = _defaultRetryDelay,
  }) : _accessToken = accessToken,
       _http = httpClient ?? http.Client();

  final Future<String?> Function() _accessToken;
  final http.Client _http;
  final int maxRetries;
  final Duration Function(int attempt) retryDelay;

  static Duration _defaultRetryDelay(int attempt) {
    final ms = 200 * math.pow(2, attempt).toInt();
    return Duration(milliseconds: ms);
  }

  Future<CloudResponse> call(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
    int? maxResponseBytes,
  }) async {
    // Replaying POST (or DELETE after an already-completed delete) can create
    // duplicates or turn a committed mutation into a false failure.
    final canRetry = const {
      'GET',
      'PUT',
      'PATCH',
    }.contains(method.toUpperCase());
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      try {
        final token = await _accessToken();
        if (token == null || token.isEmpty) {
          throw const CloudStorageException(
            CloudStorageErrorKind.auth,
            'No access token available',
          );
        }
        final req = http.Request(method, uri);
        req.headers['Authorization'] = 'Bearer $token';
        if (headers != null) req.headers.addAll(headers);
        if (body is Uint8List) {
          req.bodyBytes = body;
        } else if (body is String) {
          req.body = body;
        } else if (body != null) {
          req.body = jsonEncode(body);
          req.headers.putIfAbsent('content-type', () => 'application/json');
        }
        final streamed = await _http
            .send(req)
            .timeout(const Duration(seconds: 30));
        final contentLength = streamed.contentLength;
        if (maxResponseBytes != null &&
            contentLength != null &&
            contentLength > maxResponseBytes) {
          throw const CloudStorageException(
            CloudStorageErrorKind.tooLarge,
            'Cloud payload exceeds size limit',
          );
        }
        final bytes = await _readBoundedBytes(
          streamed.stream,
          maxResponseBytes,
        );
        final response = CloudResponse(
          statusCode: streamed.statusCode,
          bodyBytes: bytes,
          headers: streamed.headers,
        );
        if (canRetry &&
            _isRetryableStatus(response.statusCode) &&
            attempt < maxRetries) {
          await Future<void>.delayed(retryDelay(attempt));
          continue;
        }
        return response;
      } on CloudStorageException {
        rethrow;
      } on TimeoutException {
        if (!canRetry || attempt >= maxRetries) {
          throw const CloudStorageException(
            CloudStorageErrorKind.network,
            'Request timed out',
          );
        }
        await Future<void>.delayed(retryDelay(attempt));
      } on http.ClientException {
        if (!canRetry || attempt >= maxRetries) {
          throw const CloudStorageException(
            CloudStorageErrorKind.network,
            'Network request failed',
          );
        }
        await Future<void>.delayed(retryDelay(attempt));
      } on Exception {
        if (!canRetry || attempt >= maxRetries) {
          throw const CloudStorageException(
            CloudStorageErrorKind.network,
            'Network request failed',
          );
        }
        await Future<void>.delayed(retryDelay(attempt));
      }
    }
    throw CloudStorageException(
      CloudStorageErrorKind.network,
      'Network request failed',
    );
  }

  static Future<Uint8List> _readBoundedBytes(
    Stream<List<int>> stream,
    int? maxBytes,
  ) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      builder.add(chunk);
      if (maxBytes != null && builder.length > maxBytes) {
        throw const CloudStorageException(
          CloudStorageErrorKind.tooLarge,
          'Cloud payload exceeds size limit',
        );
      }
    }
    return builder.takeBytes();
  }

  static bool _isRetryableStatus(int status) =>
      status == 429 ||
      status == 500 ||
      status == 502 ||
      status == 503 ||
      status == 504;
}

class GoogleDriveAppDataClient implements CloudStorageClient {
  GoogleDriveAppDataClient({
    required CloudRequest request,
    String? driveApiBase,
    String? driveUploadApiBase,
  }) : _request = request,
       _driveApiBase = (driveApiBase ?? AppConfig.driveApiBase).replaceAll(
         RegExp(r'/+$'),
         '',
       ),
       _driveUploadApiBase =
           (driveUploadApiBase ?? AppConfig.driveUploadApiBase).replaceAll(
             RegExp(r'/+$'),
             '',
           );

  final CloudRequest _request;
  final String _driveApiBase;
  final String _driveUploadApiBase;

  @override
  CloudProvider get provider => CloudProvider.google;

  @override
  Future<CloudBackupEntry> uploadBackup({
    required String name,
    required Uint8List bytes,
    String? existingRemoteId,
  }) async {
    _ensureSize(bytes.length, maxCloudBackupBytes);
    final meta = <String, Object?>{
      'name': name,
      if (existingRemoteId == null) 'parents': ['appDataFolder'],
    };
    final boundary = _randomBoundary();
    final body = _multipartBody(
      metadata: meta,
      bytes: bytes,
      contentType: 'application/json',
      boundary: boundary,
    );
    final uri = existingRemoteId == null
        ? Uri.parse(
            '$_driveUploadApiBase/files?uploadType=multipart&fields=id,name,modifiedTime,size,md5Checksum',
          )
        : Uri.parse(
            '$_driveUploadApiBase/files/${Uri.encodeComponent(existingRemoteId)}?uploadType=multipart&fields=id,name,modifiedTime,size,md5Checksum',
          );
    final method = existingRemoteId == null ? 'POST' : 'PATCH';
    final res = await _request(
      method,
      uri,
      headers: {'content-type': 'multipart/related; boundary=$boundary'},
      body: body,
    );
    _ensureOk(res, 'Drive backup upload failed');
    return _backupEntryFromDriveJson(_decodeJsonMap(res));
  }

  @override
  Future<List<CloudBackupEntry>> listBackups() async {
    final q = Uri.encodeComponent(
      "name contains 'ephemeron-backup' and trashed = false",
    );
    final uri = Uri.parse(
      '$_driveApiBase/files?spaces=appDataFolder&fields=files(id,name,modifiedTime,size,md5Checksum)&orderBy=modifiedTime desc&pageSize=100&q=$q',
    );
    final res = await _request('GET', uri);
    _ensureOk(res, 'Drive backup list failed');
    final json = _decodeJsonMap(res);
    final files = json['files'];
    if (files is! List) return const <CloudBackupEntry>[];
    final out = <CloudBackupEntry>[];
    for (final item in files) {
      if (item is! Map) continue;
      final entry = _backupEntryFromDriveJson(Map<String, dynamic>.from(item));
      if (!_isBackupFileName(entry.name)) continue;
      out.add(entry);
    }
    return out;
  }

  @override
  Future<Uint8List> downloadBackup(String remoteId) async {
    _ensureSafeId(remoteId);
    final uri = Uri.parse(
      '$_driveApiBase/files/${Uri.encodeComponent(remoteId)}?alt=media',
    );
    final res = await _request(
      'GET',
      uri,
      maxResponseBytes: maxCloudBackupBytes,
    );
    _ensureOk(res, 'Drive backup download failed');
    _ensureSize(res.bodyBytes.length, maxCloudBackupBytes);
    return res.bodyBytes;
  }

  @override
  Future<CloudAttachmentEntry> uploadAttachment({
    required String attachmentId,
    required String name,
    required Uint8List bytes,
    required String mime,
    String? existingRemoteId,
  }) async {
    _ensureSize(bytes.length, maxCloudAttachmentBytes);
    final safeName = _attachmentRemoteName(attachmentId, name);
    final meta = <String, Object?>{
      'name': safeName,
      'appProperties': {'ephemeronAttachmentId': attachmentId},
      if (existingRemoteId == null) 'parents': ['appDataFolder'],
    };
    final boundary = _randomBoundary();
    final body = _multipartBody(
      metadata: meta,
      bytes: bytes,
      contentType: mime.isEmpty ? 'application/octet-stream' : mime,
      boundary: boundary,
    );
    final uri = existingRemoteId == null
        ? Uri.parse(
            '$_driveUploadApiBase/files?uploadType=multipart&fields=id,name,size,mimeType,md5Checksum',
          )
        : Uri.parse(
            '$_driveUploadApiBase/files/${Uri.encodeComponent(existingRemoteId)}?uploadType=multipart&fields=id,name,size,mimeType,md5Checksum',
          );
    final method = existingRemoteId == null ? 'POST' : 'PATCH';
    final res = await _request(
      method,
      uri,
      headers: {'content-type': 'multipart/related; boundary=$boundary'},
      body: body,
    );
    _ensureOk(res, 'Drive attachment upload failed');
    final json = _decodeJsonMap(res);
    return CloudAttachmentEntry(
      provider: provider,
      attachmentId: attachmentId,
      remoteId: _readString(json, 'id') ?? existingRemoteId ?? '',
      name: _readString(json, 'name') ?? safeName,
      mime: _readString(json, 'mimeType') ?? mime,
      size: _readInt(json, 'size') ?? bytes.length,
      etag: _readString(json, 'md5Checksum'),
    );
  }

  @override
  Future<Uint8List> downloadAttachment(String remoteId) async {
    _ensureSafeId(remoteId);
    final uri = Uri.parse(
      '$_driveApiBase/files/${Uri.encodeComponent(remoteId)}?alt=media',
    );
    final res = await _request(
      'GET',
      uri,
      maxResponseBytes: maxCloudAttachmentBytes,
    );
    _ensureOk(res, 'Drive attachment download failed');
    _ensureSize(res.bodyBytes.length, maxCloudAttachmentBytes);
    return res.bodyBytes;
  }

  CloudBackupEntry _backupEntryFromDriveJson(Map<String, dynamic> json) {
    final modified = _readString(json, 'modifiedTime');
    return CloudBackupEntry(
      provider: provider,
      remoteId: _readString(json, 'id') ?? '',
      name: _readString(json, 'name') ?? 'ephemeron-backup.json',
      modifiedUtc: modified == null
          ? null
          : DateTime.tryParse(modified)?.toUtc().millisecondsSinceEpoch,
      size: _readInt(json, 'size'),
      etag: _readString(json, 'md5Checksum'),
    );
  }
}

class OneDriveAppFolderClient implements CloudStorageClient {
  OneDriveAppFolderClient({
    required CloudRequest this._request,
    String? graphBase,
  }) : _graphBase = (graphBase ?? AppConfig.microsoftGraphBase).replaceAll(
         RegExp(r'/+$'),
         '',
       );

  final CloudRequest _request;
  final String _graphBase;

  @override
  CloudProvider get provider => CloudProvider.microsoft;

  @override
  Future<CloudBackupEntry> uploadBackup({
    required String name,
    required Uint8List bytes,
    String? existingRemoteId,
  }) async {
    _ensureSize(bytes.length, maxCloudBackupBytes);
    final encodedName = Uri.encodeComponent(name);
    final uri = Uri.parse(
      '$_graphBase/me/drive/special/approot:/$encodedName:/content',
    );
    final res = await _request(
      'PUT',
      uri,
      headers: const {'content-type': 'application/json'},
      body: bytes,
    );
    _ensureOk(res, 'OneDrive backup upload failed');
    return _backupEntryFromGraphJson(_decodeJsonMap(res));
  }

  @override
  Future<List<CloudBackupEntry>> listBackups() async {
    var uri = Uri.parse(
      '$_graphBase/me/drive/special/approot/children?\$select=id,name,size,lastModifiedDateTime,eTag,file&\$top=200',
    );
    final out = <CloudBackupEntry>[];
    final expectedHost = Uri.parse(_graphBase).host;
    var pages = 0;
    String? nextLink;
    do {
      final res = await _request('GET', uri);
      _ensureOk(res, 'OneDrive backup list failed');
      final json = _decodeJsonMap(res);
      final items = json['value'];
      if (items is List) {
        for (final item in items) {
          if (item is! Map) continue;
          final map = Map<String, dynamic>.from(item);
          final name = _readString(map, 'name') ?? '';
          if (!_isBackupFileName(name)) continue;
          out.add(_backupEntryFromGraphJson(map));
        }
      }
      pages++;
      final rawNext = json['@odata.nextLink'] as String?;
      nextLink = rawNext == null || rawNext.isEmpty ? null : rawNext;
      if (nextLink != null) {
        final nextUri = Uri.parse(nextLink);
        if (nextUri.scheme != 'https' || nextUri.host != expectedHost) {
          throw const CloudStorageException(
            CloudStorageErrorKind.invalidResponse,
            'Unsafe OneDrive pagination link',
          );
        }
        uri = nextUri;
      }
    } while (nextLink != null && pages < 50);
    if (nextLink != null) {
      throw const CloudStorageException(
        CloudStorageErrorKind.invalidResponse,
        'OneDrive backup pagination limit reached',
      );
    }
    return out;
  }

  @override
  Future<Uint8List> downloadBackup(String remoteId) async {
    _ensureSafeId(remoteId);
    final uri = Uri.parse(
      '$_graphBase/me/drive/items/${Uri.encodeComponent(remoteId)}/content',
    );
    final res = await _request(
      'GET',
      uri,
      maxResponseBytes: maxCloudBackupBytes,
    );
    _ensureOk(res, 'OneDrive backup download failed');
    _ensureSize(res.bodyBytes.length, maxCloudBackupBytes);
    return res.bodyBytes;
  }

  @override
  Future<CloudAttachmentEntry> uploadAttachment({
    required String attachmentId,
    required String name,
    required Uint8List bytes,
    required String mime,
    String? existingRemoteId,
  }) async {
    _ensureSize(bytes.length, maxCloudAttachmentBytes);
    final safeName = _attachmentRemoteName(attachmentId, name);
    final encodedName = Uri.encodeComponent(safeName);
    final uri = Uri.parse(
      '$_graphBase/me/drive/special/approot:/$encodedName:/content',
    );
    final res = await _request(
      'PUT',
      uri,
      headers: {
        'content-type': mime.isEmpty ? 'application/octet-stream' : mime,
      },
      body: bytes,
    );
    _ensureOk(res, 'OneDrive attachment upload failed');
    final json = _decodeJsonMap(res);
    return CloudAttachmentEntry(
      provider: provider,
      attachmentId: attachmentId,
      remoteId: _readString(json, 'id') ?? existingRemoteId ?? '',
      name: _readString(json, 'name') ?? safeName,
      mime: mime,
      size: _readInt(json, 'size') ?? bytes.length,
      etag: _readString(json, 'eTag'),
    );
  }

  @override
  Future<Uint8List> downloadAttachment(String remoteId) async {
    _ensureSafeId(remoteId);
    final uri = Uri.parse(
      '$_graphBase/me/drive/items/${Uri.encodeComponent(remoteId)}/content',
    );
    final res = await _request(
      'GET',
      uri,
      maxResponseBytes: maxCloudAttachmentBytes,
    );
    _ensureOk(res, 'OneDrive attachment download failed');
    _ensureSize(res.bodyBytes.length, maxCloudAttachmentBytes);
    return res.bodyBytes;
  }

  CloudBackupEntry _backupEntryFromGraphJson(Map<String, dynamic> json) {
    final modified = _readString(json, 'lastModifiedDateTime');
    return CloudBackupEntry(
      provider: provider,
      remoteId: _readString(json, 'id') ?? '',
      name: _readString(json, 'name') ?? 'ephemeron-backup.json',
      modifiedUtc: modified == null
          ? null
          : DateTime.tryParse(modified)?.toUtc().millisecondsSinceEpoch,
      size: _readInt(json, 'size'),
      etag: _readString(json, 'eTag'),
    );
  }
}

bool _isBackupFileName(String name) => name.startsWith('ephemeron-backup');

String _attachmentRemoteName(String attachmentId, String name) {
  final safeId = attachmentId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final dot = name.lastIndexOf('.');
  final ext = dot > 0 && dot < name.length - 1
      ? name.substring(dot + 1)
      : 'bin';
  final safeExt = ext.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toLowerCase();
  final suffix = safeExt.isEmpty ? 'bin' : safeExt;
  return 'ephemeron-attachment-$safeId.$suffix';
}

String _randomBoundary() {
  final r = math.Random.secure();
  final a = r.nextInt(0x100000000).toRadixString(16).padLeft(8, '0');
  final b = r.nextInt(0x100000000).toRadixString(16).padLeft(8, '0');
  return 'ephemeron-$a$b';
}

Uint8List _multipartBody({
  required Map<String, Object?> metadata,
  required Uint8List bytes,
  required String contentType,
  required String boundary,
}) {
  final metaJson = jsonEncode(metadata);
  final head =
      '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$metaJson\r\n'
      '--$boundary\r\nContent-Type: $contentType\r\n\r\n';
  final tail = '\r\n--$boundary--';
  final builder = BytesBuilder(copy: false)
    ..add(utf8.encode(head))
    ..add(bytes)
    ..add(utf8.encode(tail));
  return builder.toBytes();
}

void _ensureSize(int size, int maxBytes) {
  if (size > maxBytes) {
    throw const CloudStorageException(
      CloudStorageErrorKind.tooLarge,
      'Cloud payload exceeds size limit',
    );
  }
}

void _ensureSafeId(String remoteId) {
  if (remoteId.trim().isEmpty) {
    throw const CloudStorageException(
      CloudStorageErrorKind.invalidResponse,
      'Missing remote id',
    );
  }
}

final _sanitizedReasonPattern = RegExp(r'^[A-Za-z0-9_.-]{1,64}$');

/// Extracts only a short, safe reason token from a provider error body:
/// `error.details[0].reason`, `error.errors[0].reason` or `error.status`.
/// Messages, URLs, tokens, emails and the rest of the body are never read
/// into the exception.
String? _providerReason(CloudResponse res) {
  try {
    final decoded = jsonDecode(res.bodyText);
    if (decoded is! Map) return null;
    final error = decoded['error'];
    if (error is! Map) return null;
    for (final candidate in _reasonCandidates(error)) {
      if (candidate is String && _sanitizedReasonPattern.hasMatch(candidate)) {
        return candidate;
      }
    }
  } catch (_) {
    // Malformed or non-JSON body: no reason.
  }
  return null;
}

Iterable<Object?> _reasonCandidates(Map<dynamic, dynamic> error) sync* {
  final details = error['details'];
  if (details is List && details.isNotEmpty) {
    final first = details.first;
    if (first is Map) yield first['reason'];
  }
  final errors = error['errors'];
  if (errors is List && errors.isNotEmpty) {
    final first = errors.first;
    if (first is Map) yield first['reason'];
  }
  yield error['status'];
}

void _ensureOk(CloudResponse res, String genericMessage) {
  final code = res.statusCode;
  if (code >= 200 && code < 300) return;
  final reason = _providerReason(res);
  if (code == 401 || code == 403) {
    throw CloudStorageException(
      CloudStorageErrorKind.auth,
      genericMessage,
      statusCode: code,
      reason: reason,
    );
  }
  if (code == 404) {
    throw CloudStorageException(
      CloudStorageErrorKind.notFound,
      genericMessage,
      statusCode: code,
      reason: reason,
    );
  }
  if (code == 429 || code >= 500) {
    throw CloudStorageException(
      CloudStorageErrorKind.server,
      genericMessage,
      statusCode: code,
      reason: reason,
    );
  }
  throw CloudStorageException(
    CloudStorageErrorKind.invalidResponse,
    genericMessage,
    statusCode: code,
    reason: reason,
  );
}

Map<String, dynamic> _decodeJsonMap(CloudResponse res) {
  try {
    final decoded = jsonDecode(res.bodyText);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {
    // Fall through to typed error.
  }
  throw const CloudStorageException(
    CloudStorageErrorKind.invalidResponse,
    'Invalid cloud response',
  );
}

String? _readString(Map<String, dynamic> json, String key) {
  final value = json[key];
  return value is String ? value : null;
}

int? _readInt(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is int) return value;
  if (value is String) return int.tryParse(value);
  return null;
}

class CloudStorageSync {
  CloudStorageSync({
    required this.backupService,
    required this.client,
    required this.db,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final BackupService backupService;
  final CloudStorageClient client;
  final AppDatabase db;
  final DateTime Function() _now;

  CloudProvider get provider => client.provider;

  static const cloudNewerStatus =
      'Cloud backup newer than local; upload skipped';

  /// Uploads a new immutable timestamped snapshot. Never overwrites an
  /// existing remote file, and skips (without uploading) when another device
  /// has uploaded a snapshot newer than this device's latest local change.
  Future<CloudStorageSyncResult> uploadLatestBackupChecked() async {
    final remoteLatest = await _findLatestBackup();
    if (remoteLatest != null) {
      final known =
          await (db.select(db.cloudBackups)..where(
                (t) =>
                    t.provider.equals(provider.wireName) &
                    t.remoteId.equals(remoteLatest.remoteId),
              ))
              .getSingleOrNull();
      final localNewest = await _latestLocalChangeUtc();
      if (known == null && (remoteLatest.modifiedUtc ?? 0) > localNewest) {
        return const CloudStorageSyncResult.skipped(status: cloudNewerStatus);
      }
    }
    final snapshot = await backupService.exportCloudSnapshot();
    _ensureSize(snapshot.bytes.length, maxCloudBackupBytes);
    final uploaded = await client.uploadBackup(
      name: snapshot.name,
      bytes: snapshot.bytes,
    );
    await _upsertBackup(uploaded);
    return CloudStorageSyncResult.ok(
      status: 'Cloud backup uploaded',
      entry: uploaded,
    );
  }

  Future<CloudBackupEntry> uploadLatestBackup() async {
    final result = await uploadLatestBackupChecked();
    final entry = result.entry;
    if (entry != null) return entry;
    final latest = await _findLatestBackup();
    if (latest != null) return latest;
    throw const CloudStorageException(
      CloudStorageErrorKind.notFound,
      'No cloud backup found',
    );
  }

  /// Newest local user-data modification timestamp across authoritative tables.
  Future<int> _latestLocalChangeUtc() async {
    final row = await db.customSelect('''
SELECT MAX(t) AS v FROM (
  SELECT MAX(updated_at) AS t FROM calendars
  UNION ALL SELECT MAX(updated_at) FROM events
  UNION ALL SELECT MAX(updated_at) FROM task_lists
  UNION ALL SELECT MAX(updated_at) FROM tasks
  UNION ALL SELECT MAX(updated_at) FROM task_occurrence_states
  UNION ALL SELECT MAX(updated_at) FROM smart_lists
  UNION ALL SELECT MAX(updated_at) FROM tags
  UNION ALL SELECT MAX(updated_at) FROM habit_sections
  UNION ALL SELECT MAX(updated_at) FROM habits
  UNION ALL SELECT MAX(updated_at) FROM habit_logs
  UNION ALL SELECT MAX(updated_at) FROM countdowns
  UNION ALL SELECT MAX(updated_at) FROM focus_sessions
  UNION ALL SELECT MAX(updated_at) FROM folders
  UNION ALL SELECT MAX(updated_at) FROM notes
  UNION ALL SELECT MAX(created_at) FROM attachments
)
''').getSingle();
    return row.readNullable<int>('v') ?? 0;
  }

  Future<CloudBackupEntry?> findLatestBackup() => _findLatestBackup();

  Future<CloudBackupEntry?> _findLatestBackup() async {
    final entries = await client.listBackups();
    if (entries.isEmpty) return null;
    entries.sort((a, b) {
      final am = a.modifiedUtc ?? 0;
      final bm = b.modifiedUtc ?? 0;
      final byModified = bm.compareTo(am);
      if (byModified != 0) return byModified;
      return b.name.compareTo(a.name);
    });
    return entries.first;
  }

  Future<CloudBackupDownload> downloadLatestBackup() async {
    final latest = await _findLatestBackup();
    if (latest == null) {
      throw const CloudStorageException(
        CloudStorageErrorKind.notFound,
        'No cloud backup found',
      );
    }
    final bytes = await client.downloadBackup(latest.remoteId);
    _ensureSize(bytes.length, maxCloudBackupBytes);
    try {
      final decoded = backupService.decodeBytes(bytes);
      // Validate structure before returning.
      BackupPreview.fromBackup(decoded);
      return CloudBackupDownload(entry: latest, bytes: bytes, json: decoded);
    } on CloudStorageException {
      rethrow;
    } on BackupFormatException {
      throw const CloudStorageException(
        CloudStorageErrorKind.validation,
        'Invalid cloud backup payload',
      );
    } on FormatException {
      throw const CloudStorageException(
        CloudStorageErrorKind.validation,
        'Invalid cloud backup payload',
      );
    } on Exception {
      throw const CloudStorageException(
        CloudStorageErrorKind.validation,
        'Invalid cloud backup payload',
      );
    }
  }

  Future<CloudAttachmentEntry> uploadNoteAttachment({
    required String attachmentId,
    required String name,
    required Uint8List bytes,
    required String mime,
  }) async {
    _ensureSize(bytes.length, maxCloudAttachmentBytes);
    final existing =
        await (db.select(db.cloudAttachments)..where(
              (t) =>
                  t.attachmentId.equals(attachmentId) &
                  t.provider.equals(provider.wireName),
            ))
            .getSingleOrNull();
    final uploaded = await client.uploadAttachment(
      attachmentId: attachmentId,
      name: name,
      bytes: bytes,
      mime: mime,
      existingRemoteId: existing?.remoteId,
    );
    await db
        .into(db.cloudAttachments)
        .insertOnConflictUpdate(
          CloudAttachmentsCompanion.insert(
            attachmentId: attachmentId,
            provider: provider.wireName,
            remoteId: Value(uploaded.remoteId),
            name: Value(uploaded.name),
            mime: Value(uploaded.mime),
            size: Value(uploaded.size),
            remoteUrl: const Value.absent(),
            etag: Value(uploaded.etag),
          ),
        );
    return uploaded;
  }

  Future<Uint8List> downloadNoteAttachment(String attachmentId) async {
    final row =
        await (db.select(db.cloudAttachments)..where(
              (t) =>
                  t.attachmentId.equals(attachmentId) &
                  t.provider.equals(provider.wireName),
            ))
            .getSingleOrNull();
    final remoteId = row?.remoteId;
    if (remoteId == null || remoteId.isEmpty) {
      throw const CloudStorageException(
        CloudStorageErrorKind.notFound,
        'No cloud attachment found',
      );
    }
    final bytes = await client.downloadAttachment(remoteId);
    _ensureSize(bytes.length, maxCloudAttachmentBytes);
    return bytes;
  }

  Future<void> _upsertBackup(CloudBackupEntry entry) async {
    await db
        .into(db.cloudBackups)
        .insertOnConflictUpdate(
          CloudBackupsCompanion.insert(
            provider: provider.wireName,
            remoteId: entry.remoteId,
            name: Value(entry.name),
            modifiedUtc: Value(entry.modifiedUtc),
            size: Value(entry.size),
            etag: Value(entry.etag),
            lastSyncedUtc: Value(_now().toUtc().millisecondsSinceEpoch),
          ),
        );
  }
}

class CloudBackupDownload {
  const CloudBackupDownload({
    required this.entry,
    required this.bytes,
    required this.json,
  });

  final CloudBackupEntry entry;
  final Uint8List bytes;
  final Map<String, dynamic> json;
}
