part of '../event_editor_sheet.dart';

/// Attendee picker over the read-only local contacts cache. No network call
/// and no provider write; picking only appends the contact email to the
/// editor's invitee field.
extension on _EventEditorState {
  Future<void> _pickAttendeeFromContacts() async {
    final strings = SyncParityStrings.of(context);
    final email = await showDialog<String?>(
      context: context,
      builder: (_) => _ContactsPickerDialog(strings: strings),
    );
    if (email == null || !mounted) return;
    final current = _attendees.text.trim();
    _changed(() {
      _attendees.text = current.isEmpty ? email : '$current, $email';
    });
  }
}

class _ContactsPickerDialog extends ConsumerStatefulWidget {
  const _ContactsPickerDialog({required this.strings});

  final SyncParityStrings strings;

  @override
  ConsumerState<_ContactsPickerDialog> createState() =>
      _ContactsPickerDialogState();
}

class _ContactsPickerDialogState extends ConsumerState<_ContactsPickerDialog> {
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
    final strings = widget.strings;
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
      title: Text(strings.syncParityPickContacts),
      content: SizedBox(
        width: 320,
        height: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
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
