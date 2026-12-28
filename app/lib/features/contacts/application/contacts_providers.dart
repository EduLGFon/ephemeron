import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/db_provider.dart';
import '../../../data/drift/app_database.dart';
import '../../../data/repositories/contacts_repository.dart';

final contactsRepositoryProvider = Provider<ContactsRepository>((ref) {
  return ContactsRepository(ref.watch(appDatabaseProvider));
});

/// Watches all live imported contacts (all accounts/sources), ordered by name.
final contactsProvider = StreamProvider<List<Contact>>((ref) {
  return ref.watch(contactsRepositoryProvider).watchAll();
});
