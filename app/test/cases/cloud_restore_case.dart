// Cloud restore UI: injectable service seam, preview/confirmation safety,
// pre-restore snapshot and non-secret error surfacing.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/settings/application/cloud_restore_providers.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/backup_service.dart';
import 'package:ephemeron/features/settings/data/backup_service/backup_file_store.dart';
import 'package:ephemeron/features/settings/presentation/backup_section.dart';
import 'package:ephemeron/features/sync/application/sync_providers/cloud_startup_lib.dart';
import 'package:ephemeron/features/sync/data/cloud_storage_sync.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

class _MemoryBackupStore implements BackupFileStore {
  final List<String> prefixes = <String>[];
  final List<BackupFile> listedJson = <BackupFile>[];

  @override
  Future<BackupFile> write({
    required String prefix,
    required String raw,
    required DateTime at,
  }) async {
    prefixes.add(prefix);
    return BackupFile(
      path: 'memory/$prefix-${at.toIso8601String()}.json',
      name: '$prefix-${at.toIso8601String()}.json',
      modifiedAt: at,
    );
  }

  @override
  Future<List<BackupFile>> listJson() async => List.unmodifiable(listedJson);

  @override
  Future<String> read(BackupFile file) async => '';

  @override
  Future<void> delete(BackupFile file) async {}
}

class _FakeCloudRestoreService implements CloudRestoreService {
  _FakeCloudRestoreService({
    required this.listing,
    required this.download,
    required this.backupService,
    this.downloadError,
    this.downloadGate,
  });

  final CloudBackupListing listing;
  final CloudBackupDownload download;
  final BackupService backupService;
  final Object? downloadError;
  final Completer<void>? downloadGate;

  int listCalls = 0;
  int downloadCalls = 0;
  int restoreCalls = 0;
  CloudBackupDownload? restored;

  @override
  Future<CloudBackupListing> listLatest() async {
    listCalls++;
    return listing;
  }

  @override
  Future<CloudBackupDownload> downloadLatest() async {
    downloadCalls++;
    final gate = downloadGate;
    if (gate != null) await gate.future;
    if (downloadError != null) throw downloadError!;
    return download;
  }

  @override
  Future<void> restore(CloudBackupDownload download) async {
    restoreCalls++;
    restored = download;
    // Real snapshot + restore path: the widget must call this seam once.
    await backupService.restoreWithSnapshot(download.json);
  }
}

CloudBackupDownload _cloudDownload({
  String habitName = 'Cloud',
  int version = BackupService.version,
}) {
  final json = <String, dynamic>{
    'version': version,
    'exportedAt': DateTime.utc(2026, 3, 8, 12).millisecondsSinceEpoch,
    'tables': {
      'habits': [
        {'id': habitName, 'name': habitName, 'createdAt': 1, 'updatedAt': 1},
      ],
      'habit_logs': [
        {
          'id': 'log-cloud',
          'habitId': habitName,
          'dayKey': '2026-03-08',
          'amount': 1.0,
          'done': true,
          'skipped': false,
          'createdAt': 1,
          'updatedAt': 1,
        },
      ],
      'focus_sessions': [
        {
          'id': 'focus-cloud',
          'habitId': habitName,
          'startUtc': 1,
          'endUtc': 2,
          'note': 'cloud focus',
          'createdAt': 1,
          'updatedAt': 1,
        },
      ],
    },
  };
  return CloudBackupDownload(
    entry: CloudBackupEntry(
      provider: CloudProvider.google,
      remoteId: 'remote-1',
      name: 'ephemeron-backup-2026-03-08.json',
      modifiedUtc: DateTime.utc(2026, 3, 8, 12).millisecondsSinceEpoch,
      size: 2048,
      etag: 'etag-1',
    ),
    bytes: Uint8List.fromList(utf8.encode(jsonEncode(json))),
    json: json,
  );
}

late AppDatabase db;
late BackupService backupService;
late _MemoryBackupStore _store;

Future<void> _seedLocalHabit(String name) async {
  await db
      .into(db.habits)
      .insert(
        HabitsCompanion.insert(
          id: name,
          name: name,
          createdAt: 1,
          updatedAt: 1,
        ),
      );
}

Future<void> _pumpRestore(
  WidgetTester tester,
  _FakeCloudRestoreService fake,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        backupServiceProvider.overrideWithValue(backupService),
        cloudRestoreServiceProvider.overrideWithValue(fake),
      ],
      child: MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: BackupSection()),
      ),
    ),
  );
  await settle(tester);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    db = newTestDb();
    _store = _MemoryBackupStore();
    backupService = BackupService(
      db,
      preferences: await SharedPreferences.getInstance(),
      fileStore: _store,
    );
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets(
    'lists latest cloud backup and restores once after preview confirmation',
    (tester) async {
      await _seedLocalHabit('Local');
      final download = _cloudDownload();
      final fake = _FakeCloudRestoreService(
        listing: CloudBackupListing(latest: download.entry),
        download: download,
        backupService: backupService,
      );
      await _pumpRestore(tester, fake);

      expect(fake.listCalls, 1);
      expect(
        find.byKey(const ValueKey('cloud-backups-section')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('cloud-backup-latest')), findsOneWidget);
      expect(find.textContaining('Google Drive'), findsOneWidget);
      expect(
        find.textContaining('ephemeron-backup-2026-03-08.json'),
        findsOneWidget,
      );
      // The date appears in the backup name and in the formatted metadata.
      expect(find.textContaining('2026-03-08'), findsNWidgets(2));
      expect(find.textContaining('2.0 KB'), findsOneWidget);

      final button = find.byKey(const ValueKey('cloud-backup-restore'));
      await tester.tap(button);
      await settle(tester);
      expect(fake.downloadCalls, 1);
      expect(find.text('Restore backup?'), findsOneWidget);
      expect(find.text('Backup version: 1'), findsOneWidget);
      expect(find.text('habits: 1'), findsOneWidget);
      expect(find.text('habit_logs: 1'), findsOneWidget);
      expect(find.text('focus_sessions: 1'), findsOneWidget);
      expect(fake.restoreCalls, 0);

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, 'Cancel'),
        ),
      );
      await settle(tester);
      expect(fake.restoreCalls, 0);

      await tester.tap(button);
      await settle(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Restore'),
        ),
      );
      await settle(tester);

      expect(fake.restoreCalls, 1);
      expect(fake.restored, same(download));
      expect(_store.prefixes, contains(preRestoreBackupPrefix));
      expect((await db.select(db.habits).getSingle()).name, 'Cloud');
      final log = await (db.select(
        db.habitLogs,
      )..where((t) => t.habitId.equals('Cloud'))).getSingle();
      expect(log.dayKey, '2026-03-08');
      expect(log.done, isTrue);
      final session = await (db.select(
        db.focusSessions,
      )..where((t) => t.id.equals('focus-cloud'))).getSingle();
      expect(session.note, 'cloud focus');
      expect(session.endUtc, 2);
      expect(find.byKey(const ValueKey('cloud-restore-done')), findsOneWidget);
    },
  );

  testWidgets('cloud download keeps export and local restore disabled', (
    tester,
  ) async {
    _store.listedJson.add(
      BackupFile(
        path: 'memory/local.json',
        name: 'local.json',
        modifiedAt: DateTime.utc(2026, 3, 1),
      ),
    );
    final gate = Completer<void>();
    final fake = _FakeCloudRestoreService(
      listing: CloudBackupListing(latest: _cloudDownload().entry),
      download: _cloudDownload(),
      backupService: backupService,
      downloadGate: gate,
    );
    await _pumpRestore(tester, fake);

    final export = find.byKey(const ValueKey('backup-export'));
    final localRestore = find.byKey(
      const ValueKey('local-backup-restore-local.json'),
    );
    final cloudRestore = find.byKey(const ValueKey('cloud-backup-restore'));
    expect(tester.widget<FilledButton>(export).onPressed, isNotNull);
    expect(tester.widget<TextButton>(localRestore).onPressed, isNotNull);
    expect(tester.widget<TextButton>(cloudRestore).onPressed, isNotNull);

    await tester.tap(cloudRestore);
    await tester.pump();
    expect(fake.downloadCalls, 1);
    expect(tester.widget<FilledButton>(export).onPressed, isNull);
    expect(tester.widget<TextButton>(localRestore).onPressed, isNull);
    expect(tester.widget<TextButton>(cloudRestore).onPressed, isNull);

    await tester.tap(export);
    await tester.tap(localRestore);
    await tester.tap(cloudRestore);
    await tester.pump();
    expect(fake.downloadCalls, 1);
    expect(fake.restoreCalls, 0);

    gate.complete();
    await settle(tester);
    expect(find.text('Restore backup?'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Cancel'),
      ),
    );
    await settle(tester);
    expect(fake.restoreCalls, 0);
    expect(tester.widget<FilledButton>(export).onPressed, isNotNull);
    expect(tester.widget<TextButton>(localRestore).onPressed, isNotNull);
    expect(tester.widget<TextButton>(cloudRestore).onPressed, isNotNull);
  });

  testWidgets('empty cloud listing has no destructive action', (tester) async {
    final fake = _FakeCloudRestoreService(
      listing: const CloudBackupListing(problem: CloudRestoreProblem.empty),
      download: _cloudDownload(),
      backupService: backupService,
    );
    await _pumpRestore(tester, fake);

    expect(find.byKey(const ValueKey('cloud-backups-empty')), findsOneWidget);
    expect(
      find.text(cloudRestoreMessage(CloudRestoreProblem.empty)),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('cloud-backup-restore')), findsNothing);
    expect(fake.downloadCalls, 0);
    expect(fake.restoreCalls, 0);
  });

  testWidgets('missing provider asks to connect and does not restore', (
    tester,
  ) async {
    final fake = _FakeCloudRestoreService(
      listing: const CloudBackupListing(problem: CloudRestoreProblem.noAccount),
      download: _cloudDownload(),
      backupService: backupService,
    );
    await _pumpRestore(tester, fake);

    expect(
      find.textContaining('Connect a Google or Microsoft account'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('cloud-backup-restore')), findsNothing);
    expect(fake.restoreCalls, 0);
  });

  testWidgets('auth failure shows a non-secret snackbar', (tester) async {
    final fake = _FakeCloudRestoreService(
      listing: CloudBackupListing(latest: _cloudDownload().entry),
      download: _cloudDownload(),
      backupService: backupService,
      downloadError: const CloudRestoreException(CloudRestoreProblem.auth),
    );
    await _pumpRestore(tester, fake);

    await tester.tap(find.byKey(const ValueKey('cloud-backup-restore')));
    await settle(tester);

    expect(
      find.text(cloudRestoreMessage(CloudRestoreProblem.auth)),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('cloud-restore-error')), findsOneWidget);
    expect(find.textContaining('ya29.'), findsNothing);
    expect(fake.restoreCalls, 0);
  });

  testWidgets('invalid cloud payload never reaches restore', (tester) async {
    await _seedLocalHabit('Local');
    final fake = _FakeCloudRestoreService(
      listing: CloudBackupListing(latest: _cloudDownload().entry),
      download: _cloudDownload(version: 999),
      backupService: backupService,
    );
    await _pumpRestore(tester, fake);

    await tester.tap(find.byKey(const ValueKey('cloud-backup-restore')));
    await settle(tester);

    expect(
      find.text(cloudRestoreMessage(CloudRestoreProblem.invalid)),
      findsOneWidget,
    );
    expect(fake.restoreCalls, 0);
    expect((await db.select(db.habits).getSingle()).name, 'Local');
  });

  testWidgets('raw provider error text is not shown to the user', (
    tester,
  ) async {
    final fake = _FakeCloudRestoreService(
      listing: CloudBackupListing(latest: _cloudDownload().entry),
      download: _cloudDownload(),
      backupService: backupService,
      downloadError: StateError('Bearer ya29.secret-token'),
    );
    await _pumpRestore(tester, fake);

    await tester.tap(find.byKey(const ValueKey('cloud-backup-restore')));
    await settle(tester);

    expect(find.textContaining('ya29.secret-token'), findsNothing);
    expect(
      find.text(cloudRestoreMessage(CloudRestoreProblem.failed)),
      findsOneWidget,
    );
    expect(fake.restoreCalls, 0);
  });

  test('cloud restore maps SERVICE_DISABLED to providerDisabled', () {
    expect(
      cloudRestoreProblemFor(
        const CloudStorageException(
          CloudStorageErrorKind.auth,
          '',
          statusCode: 403,
          reason: 'SERVICE_DISABLED',
        ),
      ),
      CloudRestoreProblem.providerDisabled,
    );
    expect(
      cloudRestoreProblemFor(
        const CloudStorageException(
          CloudStorageErrorKind.auth,
          '',
          statusCode: 403,
        ),
      ),
      CloudRestoreProblem.auth,
    );
    expect(
      cloudRestoreProblemFor(
        const CloudStorageException(
          CloudStorageErrorKind.invalidResponse,
          '',
          statusCode: 403,
          reason: 'SERVICE_DISABLED',
        ),
      ),
      CloudRestoreProblem.providerDisabled,
    );
    expect(
      cloudRestoreMessage(CloudRestoreProblem.providerDisabled),
      isNot(contains('ya29')),
    );
  });

  test(
    'production service reports a missing account without a client',
    () async {
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backupServiceProvider.overrideWithValue(backupService),
          startupCloudAccountProvider.overrideWith((ref) async => null),
        ],
      );
      addTearDown(container.dispose);

      final service = container.read(cloudRestoreServiceProvider);
      final listing = await service.listLatest();
      expect(listing.problem, CloudRestoreProblem.noAccount);
      await expectLater(
        service.downloadLatest(),
        throwsA(
          isA<CloudRestoreException>().having(
            (e) => e.problem,
            'problem',
            CloudRestoreProblem.noAccount,
          ),
        ),
      );
    },
  );
}
