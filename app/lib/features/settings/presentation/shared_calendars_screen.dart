// Settings screen: import a Microsoft calendar shared by another account.
// The owner address stays in widget state and is never persisted; failures
// are classified by status only so the address never lands in an error.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/db_provider.dart';
import '../../../domain/microsoft/microsoft_graph_models.dart';
import '../../auth/application/auth_providers.dart';
import '../../sync/data/microsoft_graph_client.dart';
import '../../sync/data/microsoft_shared_calendar_import.dart';
import 'settings_strings.dart';

class SharedCalendarsScreen extends ConsumerStatefulWidget {
  const SharedCalendarsScreen({super.key});

  @override
  ConsumerState<SharedCalendarsScreen> createState() =>
      _SharedCalendarsScreenState();
}

class _SharedCalendarsScreenState extends ConsumerState<SharedCalendarsScreen> {
  final TextEditingController _ownerController = TextEditingController();
  final Set<String> _selected = <String>{};
  List<MsCalendar>? _calendars;
  bool _lookupBusy = false;
  bool _importBusy = false;
  String? _error;
  String? _result;
  String _owner = '';

  @override
  void dispose() {
    _ownerController.dispose();
    super.dispose();
  }

  HttpMicrosoftGraphClient? _clientForActiveAccount() {
    final auth = ref.read(microsoftAuthProvider);
    final active = ref.read(microsoftAccountProvider);
    if (active == null || active.isEmpty) return null;
    return HttpMicrosoftGraphClient(
      accessToken: () => auth.accessTokenFor(active),
    );
  }

  Future<void> _lookUp() async {
    final strings = SettingsStrings.of(context);
    final owner = _ownerController.text.trim();
    if (!owner.contains('@')) {
      setState(() {
        _error = strings.sharedCalendarsInvalidOwner;
        _result = null;
      });
      return;
    }
    final active = ref.read(microsoftAccountProvider);
    if (MicrosoftSharedCalendarImport.isSelfImport(owner, active)) {
      setState(() {
        _error = strings.sharedCalendarsSelfImport;
        _result = null;
      });
      return;
    }
    final client = _clientForActiveAccount();
    if (client == null) {
      setState(() {
        _error = strings.sharedCalendarsSignInFirst;
        _result = null;
      });
      return;
    }
    setState(() {
      _lookupBusy = true;
      _error = null;
      _result = null;
    });
    try {
      final calendars = await MicrosoftSharedCalendarImport.listOwnerCalendars(
        client,
        owner,
        activeAccount: active,
      );
      if (!mounted) return;
      setState(() {
        _owner = MicrosoftSharedCalendarImport.normalizeOwner(owner);
        _calendars = calendars;
        // Nothing is pre-selected: importing is explicit per calendar.
        _selected.clear();
        if (calendars.isEmpty) {
          _error = strings.sharedCalendarsEmpty;
        }
      });
    } on SharedCalendarImportException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = switch (e.kind) {
          SharedCalendarImportFailure.auth => strings.sharedCalendarsAuthError,
          SharedCalendarImportFailure.notFound =>
            strings.sharedCalendarsNotFound,
        };
      });
    } catch (e) {
      debugPrint('[shared-calendars] lookup failed type=${e.runtimeType}');
      if (!mounted) return;
      setState(() => _error = strings.sharedCalendarsLoadFailed);
    } finally {
      if (mounted) setState(() => _lookupBusy = false);
    }
  }

  Future<void> _import() async {
    final strings = SettingsStrings.of(context);
    final calendars = _calendars;
    if (calendars == null || _selected.isEmpty) return;
    final client = _clientForActiveAccount();
    if (client == null) {
      setState(() => _error = strings.sharedCalendarsSignInFirst);
      return;
    }
    final selected = calendars.where((c) => _selected.contains(c.id)).toList();
    setState(() {
      _importBusy = true;
      _error = null;
      _result = null;
    });
    try {
      final result = await MicrosoftSharedCalendarImport.importCalendars(
        db: ref.read(appDatabaseProvider),
        client: client,
        owner: _owner,
        selected: selected,
        activeAccount: ref.read(microsoftAccountProvider),
      );
      if (!mounted) return;
      setState(
        () => _result = strings.sharedCalendarsDone(
          result.calendars,
          result.events,
        ),
      );
    } on SharedCalendarImportException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = switch (e.kind) {
          SharedCalendarImportFailure.auth => strings.sharedCalendarsAuthError,
          SharedCalendarImportFailure.notFound =>
            strings.sharedCalendarsNotFound,
        };
      });
    } catch (e) {
      debugPrint('[shared-calendars] import failed type=${e.runtimeType}');
      if (!mounted) return;
      setState(() => _error = strings.sharedCalendarsImportFailed);
    } finally {
      if (mounted) setState(() => _importBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = SettingsStrings.of(context);
    final calendars = _calendars;
    return Scaffold(
      appBar: AppBar(title: Text(strings.sharedCalendarsScreenTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            key: const ValueKey('shared-calendars-owner'),
            controller: _ownerController,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: strings.sharedCalendarsOwnerLabel,
              hintText: strings.sharedCalendarsOwnerHint,
            ),
            onSubmitted: (_) => _lookUp(),
          ),
          const SizedBox(height: 12),
          FilledButton(
            key: const ValueKey('shared-calendars-lookup'),
            onPressed: _lookupBusy ? null : _lookUp,
            child: Text(
              _lookupBusy
                  ? strings.syncStillRunning
                  : strings.sharedCalendarsLookUp,
            ),
          ),
          if (_lookupBusy || _importBusy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (_result != null) ...[const SizedBox(height: 12), Text(_result!)],
          const SizedBox(height: 12),
          if (calendars == null)
            Text(strings.sharedCalendarsSelectHint)
          else ...[
            for (final calendar in calendars)
              CheckboxListTile(
                key: ValueKey('shared-calendar-${calendar.id}'),
                value: _selected.contains(calendar.id),
                onChanged: _importBusy
                    ? null
                    : (v) => setState(() {
                        if (v == true) {
                          _selected.add(calendar.id);
                        } else {
                          _selected.remove(calendar.id);
                        }
                      }),
                title: Text(
                  calendar.name.isEmpty ? calendar.id : calendar.name,
                ),
              ),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('shared-calendars-import'),
              onPressed: _selected.isEmpty || _importBusy ? null : _import,
              child: Text(strings.sharedCalendarsImportCount(_selected.length)),
            ),
          ],
        ],
      ),
    );
  }
}
