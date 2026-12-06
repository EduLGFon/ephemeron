
import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';
import 'models.dart';

/// Stub module for native OneNote tag parsing/emission (wave W1b).
class OneNoteNativeTagsModule {
  OneNoteNativeTagsModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  Future<List<OneNotePageTagModel>> parse(String html) async {
    throw UnimplementedError('OneNoteNativeTagsModule.parse: not implemented');
  }

  Future<String> emit(String html, List<OneNotePageTagModel> tags) async {
    throw UnimplementedError('OneNoteNativeTagsModule.emit: not implemented');
  }
}
