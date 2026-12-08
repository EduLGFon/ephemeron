// Contacts picker for the FAB event pane, ported from the legacy
// event_editor_sheet oracle (contacts_picker.dart). Read-only over the
// local imported contacts cache; picking appends the contact email to
// the draft guests. The oracle files are not modified.
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/contacts/application/contacts_providers.dart';
import 'package:ephemeron/features/sync/application/sync_providers/sync_parity_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Shows the contacts picker and returns the picked email, or null.
Future<String?> showEventContactsPicker(BuildContext context) {
  return showDialog<String?>(
    context: context,
    builder: (_) => const EventContactsPickerDialog(),
  );
}

/// Attendee picker over the read-only local contacts cache.
class EventContactsPickerDialog extends ConsumerStatefulWidget {
  const EventContactsPickerDialog({super.key});

  @override
  ConsumerState<EventContactsPickerDialog> createState() =>
      _EventContactsPickerDialogState();
}

class _EventContactsPickerDialogState
    extends ConsumerState<EventContactsPickerDialog> {
  final TextEditingController _query = TextEditingController();
  String _text = '';

  @override
  void initState() {
    super.initState();
    _query.addListener(() {
      if (!mounted) return;
      setState(() => _text = _query.text.trim().toLowerCase());
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = SyncParityStrings.of(context);
    final contacts = ref.watch(contactsProvider).value ?? const <Contact>[];
    final matches = _text.isEmpty
        ? contacts
        : contacts
              .where(
                (c) =>
                    (c.name ?? '').toLowerCase().contains(_text) ||
                    (c.email ?? '').toLowerCase().contains(_text),
              )
              .toList();
    return AlertDialog(
      key: const ValueKey<String>('event-contacts-dialog'),
      title: Text(strings.syncParityPickContacts),
      content: SizedBox(
        width: 320,
        height: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey<String>('event-contacts-search'),
              controller: _query,
              decoration: InputDecoration(
                labelText: strings.syncParityContactsSearch,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: matches.isEmpty
                  ? Text(strings.syncParityContactsEmpty)
                  : ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final c = matches[index];
                        final email = c.email ?? '';
                        return ListTile(
                          key: ValueKey('contact-${c.id}'),
                          leading: const Icon(Icons.person_outline),
                          title: Text(
                            c.name ?? email,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: email.isEmpty
                              ? null
                              : Text(email, overflow: TextOverflow.ellipsis),
                          onTap: email.isEmpty
                              ? null
                              : () => Navigator.of(context).pop(email),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
      ],
    );
  }
}
