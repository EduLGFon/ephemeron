import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';

/// Stub module for OneNote resource/attachment sync (wave W1b).
/// Size cap: 10 MB per resource (owner decision D5).
class OneNoteResourcesModule {
  OneNoteResourcesModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  static const int maxResourceBytes = 10 * 1024 * 1024;

  Future<void> pullPageResources(String pageId) async {
    throw UnimplementedError(
      'OneNoteResourcesModule.pullPageResources: not implemented',
    );
  }

  Future<void> pushPageResources(String pageId) async {
    throw UnimplementedError(
      'OneNoteResourcesModule.pushPageResources: not implemented',
    );
  }
}
