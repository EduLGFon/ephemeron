
import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';

/// Stub module for incremental delta sync and per-account cursors (wave W2).
class OneNoteDeltaModule {
  OneNoteDeltaModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  /// Cursor semantics: [since] is the last successful sync timestamp (ms).
  /// Returns the number of pages fetched.
  Future<int> pullSince(DateTime? since) async {
    throw UnimplementedError('OneNoteDeltaModule.pullSince: not implemented');
  }

  Future<String?> readCursor(String key) async {
    throw UnimplementedError('OneNoteDeltaModule.readCursor: not implemented');
  }

  Future<void> writeCursor(String key, String value) async {
    throw UnimplementedError('OneNoteDeltaModule.writeCursor: not implemented');
  }
}
