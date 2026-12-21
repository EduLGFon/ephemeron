// UI parity worker tests: D9 startup wiring, background task registration,
// event categories/contacts and task checklist parity. No network, no disk,
// no secrets; all fakes are injected through the real providers/functions.
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/calendar/presentation/event_parity_fields.dart';
import 'package:ephemeron/features/contacts/application/contacts_providers.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_event.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_note.dart';
import 'package:ephemeron/features/quick_add/presentation/event_edit/categories_field.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/backup_service.dart';
import 'package:ephemeron/features/settings/data/backup_service/backup_file_store.dart';
import 'package:ephemeron/features/settings/data/backup_service/cloud_backup.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:ephemeron/features/sync/application/sync_providers.dart';
import 'package:ephemeron/features/sync/application/sync_providers/cloud_startup_lib.dart';
import 'package:ephemeron/features/sync/data/cloud_storage_sync.dart';
import 'package:ephemeron/features/sync/data/background_sync.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/auth/data/microsoft_auth.dart';
import 'package:ephemeron/features/sync/data/sync_lease.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

class _MemoryBackupStore implements BackupFileStore {
  final List<String> prefixes = <String>[];

  @override
  Future<BackupFile> write({
    required String prefix,
    required String raw,
    required DateTime at,
  }) async {
    prefixes.add(prefix);
    return BackupFile(
      path: 'memory/$prefix-${prefixes.length}.json',
      name: '$prefix-${prefixes.length}.json',
      modifiedAt: at,
    );
  }

  @override
  Future<List<BackupFile>> listJson() async => const <BackupFile>[];

  @override
  Future<String> read(BackupFile file) async => '';

  @override
  Future<void> delete(BackupFile file) async {}
}

ProviderContainer _startupContainer(
  AppDatabase db,
  BackupService service, {
  StartupCloudAccount? account,
  Future<void> Function(CloudBackupSnapshot)? upload,
  bool? consent = true,
  CloudStorageClient? probeClient,
}) {
  return ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      backupServiceProvider.overrideWithValue(service),
      startupCloudAccountProvider.overrideWith((ref) async => account),
      // Connect presence drives both consent derivation and the signed-in
      // check, exactly like production, without probing tokens.
      cloudBackupAccountConnectedProvider.overrideWith(
        (ref) async => account != null,
      ),
      if (consent != null)
        cloudBackupConsentProvider.overrideWith((ref) async => consent),
      if (upload != null)
        startupCloudUploaderProvider.overrideWithValue(upload),
      if (probeClient != null)
        cloudBackupValidationClientProvider.overrideWithValue(probeClient),
    ],
  );
}

/// Saves an existing event through the FAB event pane controller,
/// optionally replacing the categories, through the single repository path.
Future<void> _saveEventWithCategories(
  AppDatabase db,
  String eventId, {
  List<String>? categories,
}) async {
  final container = ProviderContainer(
    overrides: [appDatabaseProvider.overrideWithValue(db)],
  );
  addTearDown(container.dispose);
  final notifier = container.read(quickAddControllerProvider.notifier);
  await notifier.open(
    QuickCreateRequest(
      kind: QuickAddKind.event,
      entityId: eventId,
      mode: QuickCreateMode.edit,
    ),
  );
  if (categories != null) {
    notifier.updateDraft(
      (d) => (d as EventDraft).copyWith(categories: categories),
    );
  }
  expect(await notifier.submit(), isTrue);
}

Future<Event> _eventWithCategories(String id, String calendarId) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  await db
      .into(db.events)
      .insert(
        EventsCompanion.insert(
          id: id,
          calendarId: calendarId,
          title: const Value('Categories'),
          startUtc: Value(DateTime.utc(2026, 3, 3, 9).millisecondsSinceEpoch),
          endUtc: Value(DateTime.utc(2026, 3, 3, 9, 30).millisecondsSinceEpoch),
          tzId: const Value('UTC'),
          extendedPropertiesJson: const Value('{"ms":{"categories":["work"]}}'),
          createdAt: now,
          updatedAt: now,
        ),
      );
  return (await db.select(db.events).get()).firstWhere((e) => e.id == id);
}

late AppDatabase db;

class _HeadlessMsAuth extends MicrosoftAuth {
  @override
  List<String> get accounts => const <String>['ms@example.com'];

  @override
  Future<String?> restore() async => 'ms@example.com';

  @override
  Future<void> setActiveAccount(String email) async {}

  @override
  Future<String?> accessTokenFor(String account) async => 'tok';
}

class _BothGraphClient
    implements MicrosoftGraphClient, MicrosoftGraphRequestClient {
  int oneNoteCalls = 0;

  @override
  Future<MsIdentity> getMe() async => const MsIdentity(id: 'u');

  @override
  Future<List<MsCalendar>> listCalendars() async => const <MsCalendar>[];

  @override
  Future<List<MsEvent>> calendarView(
    DateTime startUtc,
    DateTime endUtc, {
    String? calendarId,
  }) async => const <MsEvent>[];

  @override
  Future<List<MsTodoList>> listTodoLists() async => const <MsTodoList>[];

  @override
  Future<List<MsTodoTask>> listTodoTasks(String listId) async =>
      const <MsTodoTask>[];

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    if (path.contains('/onenote/')) oneNoteCalls++;
    if (method == 'POST' && path.endsWith('/notebooks')) {
      return <String, dynamic>{'id': 'nb1', 'displayName': 'Ephemeron'};
    }
    if (method == 'POST' && path.contains('/sections')) {
      return <String, dynamic>{'id': 'sec-Notes', 'displayName': 'Notes'};
    }
    return <String, dynamic>{'value': <Object>[]};
  }

  @override
  Future<String> requestText(
    String method,
    String path, {
    String? body,
    String? contentType,
    Map<String, String>? headers,
  }) async => '';
}

void main() {
  setUpAll(() => db = newTestDb());
  setUp(() {
    resetTestDb(db);
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });
  tearDownAll(() => db.close());

  test('startup cloud backup skips cleanly when signed out', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = _MemoryBackupStore();
    final service = BackupService(db, preferences: prefs, fileStore: store);
    var uploads = 0;
    final container = _startupContainer(
      db,
      service,
      upload: (snapshot) async => uploads++,
    );
    addTearDown(container.dispose);

    final status = await runStartupCloudBackup(container);

    expect(status.localBackupCreated, isTrue);
    expect(status.uploaded, isFalse);
    expect(status.status, contains('no signed-in provider'));
    expect(uploads, 0);
    expect(store.prefixes, ['ephemeron-auto']);
    expect(
      container.read(startupCloudBackupStatusProvider)?.status,
      status.status,
    );
  });

  test(
    'startup cloud backup uploads selected provider through real flow',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final service = BackupService(
        db,
        preferences: prefs,
        fileStore: _MemoryBackupStore(),
      );
      var uploads = 0;
      final container = _startupContainer(
        db,
        service,
        // Token callback is never invoked: the test uploader is injected at the
        // real provider seam and no network client is constructed.
        account: StartupCloudAccount(
          provider: CloudProvider.microsoft,
          account: 'test-account',
          accessToken: () async =>
              throw StateError('token must not be read in tests'),
        ),
        upload: (snapshot) async {
          uploads++;
          expect(snapshot.bytes.isNotEmpty, isTrue);
          expect(snapshot.name, startsWith('ephemeron-backup-'));
        },
      );
      addTearDown(container.dispose);

      final status = await runStartupCloudBackup(container);

      expect(uploads, 1);
      expect(status.uploaded, isTrue);
      expect(status.provider, 'microsoft');
      expect(status.failed, isFalse);
      expect(status.localBackupCreated, isTrue);
    },
  );

  test(
    'startup cloud backup stays local without consent and reads no token',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final store = _MemoryBackupStore();
      final service = BackupService(db, preferences: prefs, fileStore: store);
      var uploads = 0;
      final container = _startupContainer(
        db,
        service,
        consent: false,
        // Any token read would throw: consent must short-circuit first.
        account: StartupCloudAccount(
          provider: CloudProvider.google,
          account: 'test-account',
          accessToken: () async =>
              throw StateError('token must not be read without consent'),
        ),
        upload: (snapshot) async => uploads++,
      );
      addTearDown(container.dispose);

      final status = await runStartupCloudBackup(container);

      expect(status.localBackupCreated, isTrue);
      expect(status.uploaded, isFalse);
      expect(status.status, BackupServiceCloudBackup.cloudBackupOffStatus);
      expect(uploads, 0);
      expect(store.prefixes, ['ephemeron-auto']);
    },
  );

  test(
    'cloud backup consent follows account connection unless explicitly off',
    () async {
      Future<bool> consentWith({
        required bool? preference,
        required StartupCloudAccount? account,
      }) async {
        final initialPrefs = <String, Object>{};
        if (preference != null) {
          initialPrefs['settings.cloudBackupEnabled'] = preference;
        }
        SharedPreferences.setMockInitialValues(initialPrefs);
        final prefs = await SharedPreferences.getInstance();
        final service = BackupService(
          db,
          preferences: prefs,
          fileStore: _MemoryBackupStore(),
        );
        final container = _startupContainer(
          db,
          service,
          consent: null,
          account: account,
        );
        addTearDown(container.dispose);
        return container.read(cloudBackupConsentProvider.future);
      }

      final account = StartupCloudAccount(
        provider: CloudProvider.google,
        account: 'test-account',
        accessToken: () async => 'token',
      );

      // Unset preference + connected account: auto-enabled.
      expect(await consentWith(preference: null, account: account), isTrue);
      // Explicit off always wins, even when connected.
      expect(await consentWith(preference: false, account: account), isFalse);
      // Unset preference + no account: nothing to upload.
      expect(await consentWith(preference: null, account: null), isFalse);
      // Explicit on survives with no current account.
      expect(await consentWith(preference: true, account: null), isTrue);
    },
  );

  test('account health classifies marked and tokenless accounts', () {
    expect(accountHealthFor(marked: false, token: 't'), AccountHealth.healthy);
    expect(
      accountHealthFor(marked: false, token: null),
      AccountHealth.needsReconnect,
    );
    expect(
      accountHealthFor(marked: false, token: ''),
      AccountHealth.needsReconnect,
    );
    expect(
      accountHealthFor(marked: true, token: 't'),
      AccountHealth.needsReconnect,
    );

    const snapshot = AccountHealthSnapshot(<AccountHealthEntry>[
      AccountHealthEntry(
        provider: CloudProvider.google,
        account: 'A@Example.com',
        health: AccountHealth.healthy,
      ),
      AccountHealthEntry(
        provider: CloudProvider.microsoft,
        account: 'b@example.com',
        health: AccountHealth.needsReconnect,
      ),
    ]);
    expect(snapshot.overall, AccountHealth.needsReconnect);
    expect(snapshot.staleCount, 1);
    // Account identity is case-insensitive.
    expect(
      snapshot.healthOf(CloudProvider.google, 'a@example.com'),
      AccountHealth.healthy,
    );
    expect(
      snapshot.healthOf(CloudProvider.google, 'b@example.com'),
      AccountHealth.none,
    );
    expect(
      const AccountHealthSnapshot(<AccountHealthEntry>[]).overall,
      AccountHealth.none,
    );
  });

  test('startup picks a usable account over a stale connected one', () async {
    final stale = StartupCloudAccount(
      provider: CloudProvider.google,
      account: 'stale',
      accessToken: () async => null,
    );
    final healthy = StartupCloudAccount(
      provider: CloudProvider.microsoft,
      account: 'live',
      accessToken: () async => 'token',
    );
    expect(await pickStartupCloudAccount([stale, healthy]), same(healthy));
    // No usable token anywhere: keep the first connected account so the check
    // reports noToken instead of noAccount.
    expect(await pickStartupCloudAccount([stale]), same(stale));
    expect(await pickStartupCloudAccount(const []), isNull);
    final throwing = StartupCloudAccount(
      provider: CloudProvider.google,
      account: 'throwing',
      accessToken: () async => throw StateError('no token'),
    );
    expect(await pickStartupCloudAccount([throwing, healthy]), same(healthy));
    // A stale account listed first must not shadow a healthy provider.
    expect(
      await pickStartupCloudAccount([stale, throwing, healthy]),
      same(healthy),
    );
  });

  test('startup cloud backup reports a not-due skip as not due', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      BackupService.lastBackupAtKey: DateTime.now()
          .toUtc()
          .subtract(const Duration(hours: 1))
          .toIso8601String(),
    });
    final prefs = await SharedPreferences.getInstance();
    final service = BackupService(
      db,
      preferences: prefs,
      fileStore: _MemoryBackupStore(),
    );
    var uploads = 0;
    final container = _startupContainer(
      db,
      service,
      account: StartupCloudAccount(
        provider: CloudProvider.microsoft,
        account: 'test-account',
        accessToken: () async => 'token',
      ),
      upload: (snapshot) async => uploads++,
    );
    addTearDown(container.dispose);

    final status = await runStartupCloudBackup(container);

    expect(status.outcome, CloudBackupStartupOutcome.skippedNotDue);
    // A skipped attempt needs no provider label; no token is probed.
    expect(status.provider, isNull);
    expect(status.uploaded, isFalse);
    expect(status.localBackupCreated, isFalse);
    expect(uploads, 0);
  });

  test(
    'cloud backup validation reports consent, account and token state',
    () async {
      Future<ProviderContainer> containerFor({
        bool? preference,
        StartupCloudAccount? account,
        CloudStorageClient? probeClient,
      }) async {
        final initialPrefs = <String, Object>{};
        if (preference != null) {
          initialPrefs['settings.cloudBackupEnabled'] = preference;
        }
        SharedPreferences.setMockInitialValues(initialPrefs);
        final prefs = await SharedPreferences.getInstance();
        final service = BackupService(
          db,
          preferences: prefs,
          fileStore: _MemoryBackupStore(),
        );
        final container = _startupContainer(
          db,
          service,
          consent: null,
          account: account,
          probeClient: probeClient,
        );
        addTearDown(container.dispose);
        return container;
      }

      final disabled = await validateCloudBackupSetup(
        await containerFor(preference: false),
      );
      expect(disabled.validation, CloudBackupValidation.disabled);
      expect(disabled.ok, isFalse);

      final noAccount = await validateCloudBackupSetup(await containerFor());
      expect(noAccount.validation, CloudBackupValidation.noAccount);
      expect(noAccount.ok, isFalse);

      final noToken = await validateCloudBackupSetup(
        await containerFor(
          account: StartupCloudAccount(
            provider: CloudProvider.microsoft,
            account: 'test-account',
            accessToken: () async => null,
          ),
        ),
      );
      expect(noToken.validation, CloudBackupValidation.noToken);
      expect(noToken.provider, CloudProvider.microsoft);
      expect(noToken.ok, isFalse);

      // Explicitly enabled (or unset) with a connected account and token.
      final readyClient = GoogleDriveAppDataClient(
        request: (method, uri, {headers, body, maxResponseBytes}) async {
          return CloudResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(utf8.encode('{"files":[]}')),
          );
        },
      );
      final ready = await validateCloudBackupSetup(
        await containerFor(
          preference: true,
          account: StartupCloudAccount(
            provider: CloudProvider.google,
            account: 'test-account',
            accessToken: () async => 'token',
          ),
          probeClient: readyClient,
        ),
      );
      expect(ready.validation, CloudBackupValidation.ready);
      expect(ready.provider, CloudProvider.google);
      expect(ready.ok, isTrue);
    },
  );

  test('cloud failure detail is sanitized to kind and status', () {
    expect(
      cloudFailureDetail(
        const CloudStorageException(
          CloudStorageErrorKind.auth,
          'secret token in message',
          statusCode: 403,
        ),
      ),
      'auth(403)',
    );
    expect(
      cloudFailureDetail(
        const CloudStorageException(
          CloudStorageErrorKind.auth,
          'secret token in message',
          statusCode: 403,
          reason: 'insufficientPermissions',
        ),
      ),
      'auth(403,insufficientPermissions)',
    );
    expect(
      cloudFailureDetail(
        const CloudStorageException(
          CloudStorageErrorKind.auth,
          'secret token in message',
          reason: 'SERVICE_DISABLED',
        ),
      ),
      'auth(SERVICE_DISABLED)',
    );
    expect(
      cloudFailureDetail(
        const CloudStorageException(
          CloudStorageErrorKind.network,
          'secret token in message',
        ),
      ),
      'network',
    );
    expect(
      cloudFailureDetail(
        const CloudStorageException(
          CloudStorageErrorKind.server,
          'secret token in message',
          statusCode: 503,
        ),
      ),
      'server(503)',
    );
    expect(cloudFailureDetail(StateError('secret token')), 'StateError');
    expect(
      cloudFailureDetail(
        const CloudStorageException(
          CloudStorageErrorKind.auth,
          'someone@example.com',
          statusCode: 401,
        ),
      ),
      isNot(contains('@')),
    );
  });

  test('cloud upload failure log carries only the sanitized class', () {
    final logs = <String>[];
    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
    addTearDown(() => debugPrint = original);

    logCloudUploadFailure(
      const CloudStorageException(
        CloudStorageErrorKind.auth,
        'token=secret account=someone@example.com',
        statusCode: 403,
      ),
    );
    expect(
      logs.single,
      '[cloud-backup] upload failed kind=auth status=403 reason=null',
    );

    logCloudUploadFailure(
      const CloudStorageException(
        CloudStorageErrorKind.auth,
        'token=secret account=someone@example.com',
        statusCode: 403,
        reason: 'SERVICE_DISABLED',
      ),
    );
    expect(
      logs.last,
      '[cloud-backup] upload failed kind=auth status=403'
      ' reason=SERVICE_DISABLED',
    );

    logCloudUploadFailure(StateError('secret token'));
    expect(logs.last, '[cloud-backup] upload failed type=StateError');
    expect(logs.join('\n'), isNot(contains('secret')));
    expect(logs.join('\n'), isNot(contains('@')));
  });

  test('upload failure is swallowed into a non-personal status', () async {
    final prefs = await SharedPreferences.getInstance();
    final service = BackupService(
      db,
      preferences: prefs,
      fileStore: _MemoryBackupStore(),
    );
    final container = _startupContainer(
      db,
      service,
      account: StartupCloudAccount(
        provider: CloudProvider.google,
        account: 'test-account',
        accessToken: () async =>
            throw StateError('token must not be read in tests'),
      ),
      upload: (snapshot) async =>
          throw StateError('secret-value-must-not-leak'),
    );
    addTearDown(container.dispose);

    final status = await runStartupCloudBackup(container);

    expect(status.failed, isTrue);
    expect(status.status, 'Cloud backup failed');
    expect(status.status, isNot(contains('secret')));
    expect(container.read(startupCloudBackupStatusProvider)?.failed, isTrue);
  });

  test(
    'background scheduler registers contacts, notes and cloud tasks',
    () async {
      expect(
        backgroundSyncTaskNames,
        containsAll([
          'ephemeron-periodic-sync',
          'ephemeron-contacts-sync',
          'ephemeron-cloud-backup',
        ]),
      );
      expect(
        surfaceForBackgroundTask('ephemeron-contacts-sync'),
        BackgroundSyncSurface.contacts,
      );
      expect(
        surfaceForBackgroundTask('ephemeron-onenote-sync'),
        BackgroundSyncSurface.oneNote,
      );
      expect(
        surfaceForBackgroundTask('ephemeron-cloud-backup'),
        BackgroundSyncSurface.cloudBackup,
      );
      expect(
        surfaceForBackgroundTask('unknown-task'),
        BackgroundSyncSurface.unknown,
      );
    },
  );

  test('one disabled surface does not cancel other background tasks', () {
    final intervals = resolveBackgroundSyncIntervals(
      googleIntervalMin: 0,
      microsoftIntervalMin: 0,
    );
    final plan = backgroundSyncPlan(intervals);
    expect(plan, hasLength(3));
    expect(
      plan.where((e) => e.intervalMin <= 0).map((e) => e.surface).toList(),
      [BackgroundSyncSurface.calendarTasks],
    );
    expect(
      taskNameForBackgroundSurface(BackgroundSyncSurface.calendarTasks),
      'ephemeron-periodic-sync',
    );
    expect(
      taskNameForBackgroundSurface(BackgroundSyncSurface.contacts),
      'ephemeron-contacts-sync',
    );
    expect(
      taskNameForBackgroundSurface(BackgroundSyncSurface.oneNote),
      'ephemeron-onenote-sync',
    );
    expect(
      taskNameForBackgroundSurface(BackgroundSyncSurface.cloudBackup),
      'ephemeron-cloud-backup',
    );

    // A manual Google timer alone must not stop the Microsoft headless task.
    final microsoftOnly = resolveBackgroundSyncIntervals(
      googleIntervalMin: 0,
      microsoftIntervalMin: 30,
    );
    expect(microsoftOnly.calendarTasks, 30);
    expect(
      backgroundSyncPlan(microsoftOnly).where((e) => e.intervalMin <= 0),
      isEmpty,
    );
  });

  testWidgets('unchanged categories save enqueues one event update', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final repo = EventRepository(db, OccurrenceRepository(db));
    final calendarId = await repo.createCalendar('Categories calendar');
    final event = await _eventWithCategories(
      'event-categories-unchanged',
      calendarId,
    );
    await db.delete(db.outbox).go();

    await _saveEventWithCategories(db, event.id);

    final outbox = await db.select(db.outbox).get();
    expect(outbox, hasLength(1));
    expect(outbox.single.op, 'update');
    expect(eventCategoriesOf((await repo.getEvent(event.id))!), ['work']);
  });

  testWidgets('changed categories save enqueues one event update', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final repo = EventRepository(db, OccurrenceRepository(db));
    final calendarId = await repo.createCalendar('Categories calendar');
    final event = await _eventWithCategories(
      'event-categories-changed',
      calendarId,
    );
    await db.delete(db.outbox).go();

    await _saveEventWithCategories(
      db,
      event.id,
      categories: const ['home', 'urgent'],
    );

    final outbox = await db.select(db.outbox).get();
    expect(outbox, hasLength(1));
    expect(outbox.single.op, 'update');
    expect(eventCategoriesOf((await repo.getEvent(event.id))!), [
      'home',
      'urgent',
    ]);
  });

  testWidgets('FAB event pane shows parity fields', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await initializeDateFormatting();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          calendarsProvider.overrideWith(
            (ref) => Stream.value(const <Calendar>[]),
          ),
          contactsProvider.overrideWith(
            (ref) => Stream.value(const <Contact>[]),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: Material(
              type: MaterialType.transparency,
              child: SizedBox(
                width: 320,
                height: 800,
                child: EventQuickAddLayout(maximized: true),
              ),
            ),
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(EventQuickAddLayout)),
    );
    container
        .read(quickAddControllerProvider.notifier)
        .setKind(QuickAddKind.event);
    await tester.pumpAndSettle();

    expect(find.text('Google Meet'), findsOneWidget);
    expect(find.byType(EventCategoriesField), findsOneWidget);
    expect(find.byKey(const ValueKey('event-pick-contacts')), findsOneWidget);
    expect(find.text('Reminders'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('note attachment shows local, uploaded and failed sync state', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = NoteRepository(db);
    final noteId = await repo.createNote(title: 'Attachment sync states');
    const attachmentId = 'sync-attachment-1';
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            id: attachmentId,
            ownerType: 'note',
            ownerId: noteId,
            path: 'memory/note.txt',
            mime: const Value('text/plain'),
            size: const Value(12),
            createdAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWith(
            (ref) async => SettingsRepository(prefs),
          ),
          attachmentStoreProvider.overrideWithValue(AsyncValue.data('memory')),
        ],
        child: MaterialApp(
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: NoteQuickAddLayout(maximized: true),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(NoteQuickAddLayout)),
    );
    await container
        .read(quickAddControllerProvider.notifier)
        .open(
          QuickCreateRequest(
            kind: QuickAddKind.note,
            entityId: noteId,
            mode: QuickCreateMode.edit,
          ),
        );
    await tester.pump();
    await tester.pump();
    await settle(tester);
    expect(
      find.byKey(const ValueKey('attachment-sync-sync-attachment-1')),
      findsOneWidget,
    );
    expect(find.text('Local only'), findsOneWidget);

    await db
        .into(db.cloudAttachments)
        .insert(
          CloudAttachmentsCompanion.insert(
            attachmentId: attachmentId,
            provider: 'google',
            remoteId: const Value('remote-attachment-1'),
          ),
        );
    await settle(tester);
    expect(find.text('On Google Drive'), findsOneWidget);
    expect(find.text('Local only'), findsNothing);

    await db
        .into(db.outbox)
        .insert(
          OutboxCompanion.insert(
            id: 'outbox-attachment-1',
            entity: 'attachment',
            entityId: attachmentId,
            op: 'upload',
            lastError: const Value('auth 401'),
            createdAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    await settle(tester);
    expect(find.text('Sync failed. File is still local.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  });

  test('headless Microsoft sync runs OneNote when enabled', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final db = newTestDb();
    addTearDown(db.close);
    final auth = _HeadlessMsAuth();
    final client = _BothGraphClient();
    await syncMicrosoftCalendarAndTasksHeadless(
      db,
      auth: auth,
      clientFactory: (tokenFn, account) => client,
    );
    expect(client.oneNoteCalls, greaterThan(0));
    expect(await SyncLease(db).tryAcquire('microsoft'), isTrue);
    await SyncLease(db).release('microsoft');
  });

  test('headless Microsoft sync skips OneNote when disabled', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'settings.onenoteSyncEnabled': false,
    });
    final db = newTestDb();
    addTearDown(db.close);
    final auth = _HeadlessMsAuth();
    final client = _BothGraphClient();
    await syncMicrosoftCalendarAndTasksHeadless(
      db,
      auth: auth,
      clientFactory: (tokenFn, account) => client,
    );
    expect(client.oneNoteCalls, 0);
  });

  test('headless Microsoft sync skips OneNote when lease held', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final db = newTestDb();
    addTearDown(db.close);
    final holder = SyncLease(db);
    expect(await holder.tryAcquire('onenote'), isTrue);
    final auth = _HeadlessMsAuth();
    final client = _BothGraphClient();
    await syncMicrosoftCalendarAndTasksHeadless(
      db,
      auth: auth,
      clientFactory: (tokenFn, account) => client,
    );
    expect(client.oneNoteCalls, 0);
    await holder.release('onenote');
  });
}
