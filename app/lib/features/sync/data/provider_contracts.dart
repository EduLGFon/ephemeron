/// Provider-neutral sync contracts frozen for the sync-parity program.
///
/// These interfaces are the boundary every provider module (OneNote, Google,
/// Microsoft) implements against. They are intentionally small and free of
/// Flutter/UI imports and of any concrete HTTP client. Concrete clients such as
/// [HttpMicrosoftGraphClient] or `HttpGoogleApiClient` are adapters, not
/// contract owners.
///
/// Errors are ordinary exceptions; auth failures are reported through the
/// returned values or thrown typed exceptions as each adapter chooses, but
/// secrets must never appear in messages or logs.
/// Boundary for token acquisition and refresh. Implementations must never log
/// tokens, headers, or personal data.
abstract class ProviderAuth {
  /// Returns a valid access token, refreshing if needed, or null when no
  /// session is available.
  Future<String?> accessToken();

  /// Forces a refresh and returns the new token (or null on failure).
  Future<String?> refreshToken();
}

/// A provider-neutral remote item with identity + etag/metadata.
class RemoteItem {
  const RemoteItem({
    required this.id,
    required this.displayName,
    this.parentId,
    this.etag,
    this.modifiedUtc,
    this.metadata = const <String, Object?>{},
  });

  final String id;
  final String displayName;
  final String? parentId;
  final String? etag;
  final int? modifiedUtc;
  final Map<String, Object?> metadata;
}

/// Result of a remote write operation.
class RemoteWriteResult {
  const RemoteWriteResult({required this.id, this.etag});

  final String id;
  final String? etag;
}

/// Lists notebooks/sections/pages/calendars/task lists plus etag/metadata.
abstract class RemoteCatalog {
  Future<List<RemoteItem>> listNotebooks();
  Future<List<RemoteItem>> listSections(String notebookId);
  Future<List<RemoteItem>> listPages(String sectionId);
  Future<List<RemoteItem>> listCalendars();
  Future<List<RemoteItem>> listTaskLists();
}

/// Creates/updates/deletes remote resources with etag/precondition results.
abstract class RemoteWriter {
  Future<RemoteWriteResult> create(
    String parentPath, {
    required Map<String, Object?> body,
    String? contentType,
  });

  Future<RemoteWriteResult> update(
    String resourceId, {
    required Map<String, Object?> body,
    String? etag,
  });

  Future<void> delete(String resourceId, {String? etag});
}

/// Binary read/write boundary with size caps.
abstract class ResourceStore {
  /// Maximum bytes a single resource may carry (provider cap).
  int get maxResourceBytes;

  Future<List<int>> read(String resourceId, {int? maxBytes});

  Future<String> write(
    String parentPath, {
    required List<int> bytes,
    required String contentType,
    String? name,
  });
}

/// Diff between remote and local listings.
class ReconciliationDiff<T> {
  const ReconciliationDiff({
    this.added = const [],
    this.updated = const [],
    this.removed = const [],
  });

  final List<T> added;
  final List<T> updated;
  final List<T> removed;
}

abstract class Reconciliation<T> {
  ReconciliationDiff<T> diff({
    required List<T> local,
    required List<T> remote,
  });
}

/// Three-way merge result.
class MergeResult {
  const MergeResult({
    required this.value,
    required this.conflict,
    this.conflictCopy,
  });

  final String value;
  final bool conflict;
  final String? conflictCopy;
}

/// Base/local/remote -> result + conflict signal.
abstract class MergePolicy {
  MergeResult merge({
    required String base,
    required String local,
    required String remote,
  });
}

/// Per-account incremental cursor storage.
abstract class DeltaCursor {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> clear(String key);
}
