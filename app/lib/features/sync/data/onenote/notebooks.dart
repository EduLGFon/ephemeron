import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';
import 'models.dart';

/// Stub module for OneNote notebook discovery and selection (wave W1a).
///
/// Inputs: [db], [client], [account]. Outputs: discovered [OneNoteNotebookModel]s.
/// Errors: methods throw [UnimplementedError] until implemented.
/// Cursor semantics: none (notebooks are full-listed each pass).
class OneNoteNotebooksModule {
  OneNoteNotebooksModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  Future<List<OneNoteNotebookModel>> discover() async {
    throw UnimplementedError(
      'OneNoteNotebooksModule.discover: not implemented',
    );
  }

  Future<void> select(String notebookId, {bool selected = true}) async {
    throw UnimplementedError('OneNoteNotebooksModule.select: not implemented');
  }
}
