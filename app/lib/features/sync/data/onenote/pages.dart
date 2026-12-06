
import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';

/// Stub module for OneNote page CRUD, ordering and base snapshots (wave W1b).
class OneNotePagesModule {
  OneNotePagesModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  Future<int> pull(String sectionId) async {
    throw UnimplementedError('OneNotePagesModule.pull: not implemented');
  }

  Future<int> pushDirty() async {
    throw UnimplementedError('OneNotePagesModule.pushDirty: not implemented');
  }
}
