
import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';
import 'models.dart';

/// Stub module for OneNote section/section-group hierarchy (wave W1a).
class OneNoteSectionsModule {
  OneNoteSectionsModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  Future<List<OneNoteSectionModel>> discover(String notebookId) async {
    throw UnimplementedError('OneNoteSectionsModule.discover: not implemented');
  }

  Future<String> ensure(String notebookId, String displayName) async {
    throw UnimplementedError('OneNoteSectionsModule.ensure: not implemented');
  }
}
