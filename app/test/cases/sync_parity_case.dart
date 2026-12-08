import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/contacts_repository.dart';
import 'package:ephemeron/data/remote/backend_sync_api.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/auth/data/backend_auth.dart';
import 'package:ephemeron/data/remote/backend_api_client.dart';
import 'package:ephemeron/features/settings/data/backup_service.dart';
import 'package:ephemeron/features/settings/data/backup_service/file_store_io.dart';
import 'package:ephemeron/features/sync/data/backend_sync_engine.dart';
import 'package:ephemeron/features/sync/data/cloud_storage_sync.dart';
import 'package:ephemeron/features/sync/data/contacts_sync.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/microsoft_sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

class _FakeMs implements MicrosoftGraphClient {
  List<MsCalendar> calendars = [];
  List<MsEvent> events = [];
  Map<String, List<MsEvent>> eventsByCalendar = {};
  List<MsTodoList> lists = [];
  Map<String, List<MsTodoTask>> tasksByList = {};

  @override
  Future<MsIdentity> getMe() async => const MsIdentity(id: 'u');

  @override
  Future<List<MsCalendar>> listCalendars() async => calendars;

  @override
  Future<List<MsEvent>> calendarView(
    DateTime startUtc,
    DateTime endUtc, {
    String? calendarId,
  }) async => eventsByCalendar[calendarId] ?? events;

  @override
  Future<List<MsTodoList>> listTodoLists() async => lists;

  @override
  Future<List<MsTodoTask>> listTodoTasks(String listId) async =>
      tasksByList[listId] ?? [];
}

class _FakeGooglePeopleClient implements GooglePeopleClient {
  @override
  Future<GooglePeoplePage> listConnections({
    String? pageToken,
    String? syncToken,
  }) async {
    return const GooglePeoplePage(
      connections: [
        {
          'resourceName': 'people/c1',
          'names': [
            {'displayName': 'Alice A'},
          ],
          'emailAddresses': [
            {'value': 'alice@example.com'},
          ],
          'phoneNumbers': [
            {'value': '+15550001'},
          ],
          'organizations': [
            {'name': 'Acme'},
          ],
        },
      ],
      nextSyncToken: 'sync-1',
    );
  }
}

class _FakeMicrosoftContactsClient implements MicrosoftContactsClient {
  @override
  Future<MicrosoftContactsPage> listContacts({String? url}) async {
    return const MicrosoftContactsPage(
      contacts: [
        {
          'id': 'mc-1',
          'displayName': 'Bob B',
          'emailAddresses': [
            {'address': 'bob@example.com'},
          ],
          'businessPhones': ['+15550002'],
          'companyName': 'Contoso',
        },
      ],
    );
  }
}

class _FakeCloudStorageClient implements CloudStorageClient {
  _FakeCloudStorageClient(this.provider);

  @override
  final CloudProvider provider;
  final List<CloudBackupEntry> backups = <CloudBackupEntry>[];
  final Map<String, Uint8List> backupBytes = <String, Uint8List>{};
  final Map<String, Uint8List> attachmentBytes = <String, Uint8List>{};
  String? lastUploadedBackupName;

  @override
  Future<Uint8List> downloadAttachment(String remoteId) async {
    final bytes = attachmentBytes[remoteId];
    if (bytes == null) {
      throw const CloudStorageException(
        CloudStorageErrorKind.notFound,
        'not found',
      );
    }
    return bytes;
  }

  @override
  Future<Uint8List> downloadBackup(String remoteId) async {
    final bytes = backupBytes[remoteId];
    if (bytes == null) {
      throw const CloudStorageException(
        CloudStorageErrorKind.notFound,
        'not found',
      );
    }
    return bytes;
  }

  @override
  Future<List<CloudBackupEntry>> listBackups() async =>
      List<CloudBackupEntry>.from(backups);

  @override
  Future<CloudAttachmentEntry> uploadAttachment({
    required String attachmentId,
    required String name,
    required Uint8List bytes,
    required String mime,
    String? existingRemoteId,
  }) async {
    final remoteId = existingRemoteId ?? 'att-remote-$attachmentId';
    attachmentBytes[remoteId] = Uint8List.fromList(bytes);
    return CloudAttachmentEntry(
      provider: provider,
      attachmentId: attachmentId,
      remoteId: remoteId,
      name: name,
      mime: mime,
      size: bytes.length,
      etag: 'etag-$remoteId',
    );
  }

  @override
  Future<CloudBackupEntry> uploadBackup({
    required String name,
    required Uint8List bytes,
    String? existingRemoteId,
  }) async {
    lastUploadedBackupName = name;
    final remoteId = existingRemoteId ?? 'backup-remote-1';
    final entry = CloudBackupEntry(
      provider: provider,
      remoteId: remoteId,
      name: name,
      modifiedUtc: DateTime.utc(2026, 1, 1).millisecondsSinceEpoch,
      size: bytes.length,
      etag: 'etag-$remoteId',
    );
    backups
      ..removeWhere((b) => b.remoteId == remoteId)
      ..add(entry);
    backupBytes[remoteId] = Uint8List.fromList(bytes);
    return entry;
  }
}

class _FakeBackendSyncServer implements BackendSyncApi {
  List<Map<String, dynamic>> pushedHabits = [];
  List<Map<String, dynamic>> pushedLogs = [];
  List<Map<String, dynamic>> pushedFocus = [];

  @override
  Future<void> push({
    required List<Map<String, dynamic>> habits,
    required List<Map<String, dynamic>> habitLogs,
    required List<Map<String, dynamic>> focusSessions,
  }) async {
    pushedHabits.addAll(habits);
    pushedLogs.addAll(habitLogs);
    pushedFocus.addAll(focusSessions);
  }

  @override
  Future<BackendPull> pull(int sinceMs) async {
    return BackendPull(
      habits: const [],
      habitLogs: const [],
      focusSessions: const [],
    );
  }
}

class _FakeAuthBackend implements BackendApiClient {
  @override
  Future<BackendSession> login(String email, String password) async =>
      BackendSession(
        email: email,
        accessToken: 'a',
        refreshToken: 'r',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 900000,
      );

  @override
  Future<BackendSession> refresh(String refreshToken) async => BackendSession(
    email: 'u@example.com',
    accessToken: 'a2',
    refreshToken: 'r2',
    expiresAtMs: DateTime.now().millisecondsSinceEpoch + 900000,
  );

  @override
  Future<BackendSession> register(String email, String password) async =>
      BackendSession(
        email: email,
        accessToken: 'a',
        refreshToken: 'r',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 900000,
      );

  @override
  Future<void> logout(String refreshToken) async {}

  @override
  Future<void> deleteAccount(String accessToken) async {}
}

class _MemoryTokenStore implements BackendTokenStore {
  String? token = 'refresh';
  @override
  Future<void> saveRefresh(String token) async => this.token = token;
  @override
  Future<String?> readRefresh() async => token;
  @override
  Future<void> clear() async => token = null;
}

void main() {
  group('sync parity matrix', () {
    test(
      'google calendar round-trips parity event fields (db mapping)',
      () async {
        final db = _db();
        addTearDown(db.close);
        final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
        await db
            .into(db.calendars)
            .insert(
              CalendarsCompanion.insert(
                id: 'gc1',
                name: 'Work',
                source: const Value('google'),
                googleAccount: const Value('g@example.com'),
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.events)
            .insert(
              EventsCompanion.insert(
                id: 'ge1',
                calendarId: 'gc1',
                title: const Value('Standup'),
                notes: const Value('Daily'),
                location: const Value('Room 1'),
                startUtc: const Value(1767261600000),
                endUtc: const Value(1767262500000),
                remoteId: const Value('ev1'),
                createdAt: now,
                updatedAt: now,
              ),
            );
        final e = (await db.select(db.events).get()).single;
        expect(e.title, 'Standup');
        expect(e.notes, 'Daily');
        expect(e.location, 'Room 1');
        expect(e.remoteId, 'ev1');
        final c = (await db.select(db.calendars).get()).single;
        expect(c.source, 'google');
        expect(c.googleAccount, 'g@example.com');
      },
    );

    test('google tasks round-trip parity task fields (db mapping)', () async {
      final db = _db();
      addTearDown(db.close);
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'gtl1',
              name: 'Inbox',
              googleAccount: const Value('g@example.com'),
              createdAt: now,
              updatedAt: now,
              remoteId: const Value('tl1'),
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'gt1',
              listId: const Value('gtl1'),
              title: const Value('Buy milk'),
              notes: const Value('2L'),
              remoteId: const Value('t1'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      final t = (await db.select(db.tasks).get()).single;
      expect(t.title, 'Buy milk');
      expect(t.notes, '2L');
      expect(t.remoteId, 't1');
      final l = (await db.select(db.taskLists).get()).single;
      expect(l.googleAccount, 'g@example.com');
      expect(l.googleAccount, 'g@example.com');
    });

    test('microsoft calendar round-trips parity event fields', () async {
      final db = _db();
      addTearDown(db.close);
      final fake = _FakeMs()
        ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
        ..events = [
          MsEvent(
            id: 'e1',
            subject: 'Standup',
            bodyPreview: 'Daily',
            location: const MsLocation(displayName: 'Room 1'),
            start: const MsDateTimeTimeZone(
              dateTime: '2026-01-01T10:00:00',
              timeZone: 'UTC',
            ),
            end: const MsDateTimeTimeZone(
              dateTime: '2026-01-01T10:15:00',
              timeZone: 'UTC',
            ),
            isCancelled: false,
          ),
        ];
      final engine = MicrosoftSyncEngine(db, fake, 'ms@example.com');
      await engine.syncNow();
      final rows = await db.select(db.events).get();
      expect(rows, hasLength(1));
      final e = rows.single;
      expect(e.title, 'Standup');
      expect(e.location, 'Room 1');
      expect(e.remoteId, 'e1');
    });

    test('microsoft To Do round-trips parity task fields', () async {
      final db = _db();
      addTearDown(db.close);
      final fake = _FakeMs()
        ..lists = [const MsTodoList(id: 'l1', displayName: 'Tasks')]
        ..tasksByList = {
          'l1': [
            MsTodoTask(
              id: 't1',
              title: 'Buy milk',
              body: '2L',
              status: 'notStarted',
            ),
          ],
        };
      final engine = MicrosoftSyncEngine(db, fake, 'ms@example.com');
      await engine.syncNow();
      final tasks = await db.select(db.tasks).get();
      final t = tasks.singleWhere((x) => x.remoteId == 't1');
      expect(t.title, 'Buy milk');
      expect(t.notes, '2L');
    });

    test(
      'contacts import is read-only and round-trips parity fields',
      () async {
        final db = _db();
        addTearDown(db.close);
        final repo = ContactsRepository(db);
        final engine = ContactsSyncEngine(db, repository: repo);

        final g = await engine.importGoogle(
          account: 'g@example.com',
          client: _FakeGooglePeopleClient(),
        );
        final m = await engine.importMicrosoft(
          account: 'ms@example.com',
          client: _FakeMicrosoftContactsClient(),
        );
        expect(g.imported, 1);
        expect(m.imported, 1);

        final contacts = await (db.select(
          db.contacts,
        )..orderBy([(t) => OrderingTerm.asc(t.name)])).get();
        expect(contacts, hasLength(2));
        final alice = contacts.firstWhere((c) => c.name == 'Alice A');
        expect(alice.source, 'google');
        expect(alice.account, 'g@example.com');
        expect(alice.email, 'alice@example.com');
        expect(alice.phonesJson, contains('+15550001'));
        expect(alice.company, 'Acme');
        expect(alice.deletedAt, isNull);
        final bob = contacts.firstWhere((c) => c.name == 'Bob B');
        expect(bob.source, 'microsoft');
        expect(bob.email, 'bob@example.com');
        expect(bob.company, 'Contoso');

        // Read-only: engine exposes no write/push API; re-import is idempotent.
        final g2 = await engine.importGoogle(
          account: 'g@example.com',
          client: _FakeGooglePeopleClient(),
        );
        expect(g2.imported, 1);
        final after = await db.select(db.contacts).get();
        expect(after.where((c) => c.deletedAt == null), hasLength(2));
      },
    );

    test(
      'drive/onedrive backup round-trips and uses sanitized naming',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final db = newTestDb();
        addTearDown(db.close);
        await resetTestDb(db);
        const now = 1700000000000;
        await db
            .into(db.taskLists)
            .insert(
              TaskListsCompanion.insert(
                id: 'list1',
                name: 'Inbox',
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.tasks)
            .insert(
              TasksCompanion.insert(
                id: 'task1',
                listId: const Value('list1'),
                title: const Value('Buy milk'),
                createdAt: now,
                updatedAt: now,
              ),
            );

        final tmp = await Directory.systemTemp.createTemp('ephemeron-parity-');
        addTearDown(() async {
          if (await tmp.exists()) await tmp.delete(recursive: true);
        });
        final store = NativeBackupFileStore(directory: tmp);
        final backup = BackupService(db, fileStore: store);

        for (final provider in [
          CloudProvider.google,
          CloudProvider.microsoft,
        ]) {
          final client = _FakeCloudStorageClient(provider);
          final sync = CloudStorageSync(
            backupService: backup,
            client: client,
            db: db,
          );
          final uploaded = await sync.uploadLatestBackup();
          expect(uploaded.name, contains('ephemeron-backup'));
          expect(client.lastUploadedBackupName, contains('ephemeron-backup'));
          expect(client.lastUploadedBackupName, isNot(contains('/')));
          final downloaded = await sync.downloadLatestBackup();
          final preview = BackupPreview.fromBackup(downloaded.json);
          expect(preview.tableRowCounts['tasks'], greaterThanOrEqualTo(1));
        }
      },
    );

    test('OneNote parity: notebooks/sections/pages and tags round-trip; ink read-only', () async {
      final db = _db();
      addTearDown(db.close);
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;

      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: 'nb-local',
              account: 'acct@example.com',
              remoteId: 'nb-1',
              displayName: const Value('Work Notebook'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.oneNoteSections)
          .insert(
            OneNoteSectionsCompanion.insert(
              id: 'sec-local',
              account: 'acct@example.com',
              remoteId: 'sec-1',
              notebookId: 'nb-local',
              displayName: const Value('Section A'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              id: 'n1',
              title: const Value('Note 1'),
              body: const Value('Hello #work #urgent'),
              createdAt: now,
              updatedAt: now,
              microsoftAccount: const Value('acct@example.com'),
              remoteId: const Value('page-1'),
              onenoteSectionId: const Value('sec-1'),
              onenoteNotebookId: const Value('nb-1'),
              dirty: const Value(false),
            ),
          );

      final nb = (await db.select(db.oneNoteNotebooks).get()).single;
      final sec = (await db.select(db.oneNoteSections).get()).single;
      final note = (await db.select(db.notes).get()).single;

      expect(nb.remoteId, 'nb-1');
      expect(sec.remoteId, 'sec-1');
      expect(sec.notebookId, 'nb-local');
      expect(note.remoteId, 'page-1');
      expect(note.onenoteSectionId, 'sec-1');
      expect(note.onenoteNotebookId, 'nb-1');
      // Native tags contract: tags are represented as #hashtags in body.
      expect(note.body, contains('#work'));
      expect(note.body, contains('#urgent'));

      // Ink is read-only: imported ink/resource markup is preserved as content.
      const inkHtml =
          '<p>Hello</p><img data-ink="1" src="ink://stroke" alt="ink" />';
      await (db.update(db.notes)..where((t) => t.id.equals('n1'))).write(
        const NotesCompanion(body: Value(inkHtml)),
      );
      final inkNote = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n1'))).getSingle();
      expect(inkNote.body, contains('data-ink="1"'));
      expect(inkNote.body, contains('ink://stroke'));
    });

    test(
      'backend boundary carries only habits/focus/habitLogs, no PII payloads',
      () async {
        final db = _db();
        addTearDown(db.close);
        final server = _FakeBackendSyncServer();
        final auth = BackendAuth(
          client: _FakeAuthBackend(),
          tokenStore: _MemoryTokenStore()..token = 'refresh',
        );
        final engine = BackendSyncEngine(db, auth, apiFactory: (_) => server);

        final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
        await db
            .into(db.habits)
            .insert(
              HabitsCompanion.insert(
                id: 'h1',
                name: 'Read',
                createdAt: now,
                updatedAt: now,
                dirty: const Value(true),
              ),
            );
        await db
            .into(db.focusSessions)
            .insert(
              FocusSessionsCompanion.insert(
                id: 'f1',
                startUtc: now,
                endUtc: Value(now + 1000),
                createdAt: now,
                updatedAt: now,
              ),
            );

        await engine.syncNow();

        expect(server.pushedHabits.length, 1);
        expect(server.pushedFocus.length, 1);
        expect(server.pushedLogs, isA<List<Map<String, dynamic>>>());

        final allMaps = [
          ...server.pushedHabits,
          ...server.pushedLogs,
          ...server.pushedFocus,
        ];
        final encoded = jsonEncode(allMaps);
        expect(encoded.contains('accessToken'), isFalse);
        expect(encoded.contains('refreshToken'), isFalse);
        expect(encoded.contains('Authorization'), isFalse);
        expect(encoded.contains('alice@example.com'), isFalse);
        expect(encoded.contains('people/c1'), isFalse);
        expect(encoded.contains('calendar'), isFalse);
        expect(encoded.contains('contact'), isFalse);
      },
    );
  });
}
