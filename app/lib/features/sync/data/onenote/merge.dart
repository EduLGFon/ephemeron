
import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';
import 'models.dart';

/// Stub module for three-way merge and conflict handling (wave W2).
class OneNoteMergeModule {
  OneNoteMergeModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  Future<OneNoteMergeResult> merge({
    required String baseTitle,
    required String baseBody,
    required String localTitle,
    required String localBody,
    required String remoteTitle,
    required String remoteBody,
  }) async {
    throw UnimplementedError('OneNoteMergeModule.merge: not implemented');
  }
}
