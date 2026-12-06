import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';

/// Stub module for remote-deletion reconciliation (wave W2).
class OneNoteReconcileModule {
  OneNoteReconcileModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  /// Detects remote page/section/notebook deletions and soft-deletes local
  /// notes unless dirty. Cursor semantics: full listing keyed by account.
  Future<int> reconcile() async {
    throw UnimplementedError(
      'OneNoteReconcileModule.reconcile: not implemented',
    );
  }
}
