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

/// Searches live imported contacts by name/email/company. Empty query yields
/// no results.
final contactsSearchProvider = FutureProvider.family<List<Contact>, String>((
  ref,
  query,
) async {
  return ref.watch(contactsRepositoryProvider).search(query);
});

/// Convenience search function for non-provider call sites (e.g. pickers).
Future<List<Contact>> searchContacts(
  ContactsRepository repository,
  String query, {
  int limit = 20,
}) {
  return repository.search(query, limit: limit);
}
