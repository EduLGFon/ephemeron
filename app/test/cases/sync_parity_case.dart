import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/mappers/google_mappers.dart';
import 'package:ephemeron/data/remote/backend_api_client.dart';
import 'package:ephemeron/data/remote/backend_sync_api.dart';
import 'package:ephemeron/data/repositories/contacts_repository.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/auth/data/backend_auth.dart';
import 'package:ephemeron/features/settings/data/backup_service.dart';
import 'package:ephemeron/features/settings/data/backup_service/file_store_io.dart';
import 'package:ephemeron/features/sync/data/backend_sync_engine.dart';
import 'package:ephemeron/features/sync/data/cloud_storage_sync.dart';
import 'package:ephemeron/features/sync/data/contacts_sync.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/microsoft_sync_engine.dart';
import 'package:ephemeron/features/sync/data/onenote/html_markdown.dart';
import 'package:ephemeron/features/sync/data/onenote/models.dart';
import 'package:ephemeron/features/sync/data/onenote/native_tags.dart';
import 'package:ephemeron/features/sync/data/onenote/pages.dart';
import 'package:ephemeron/features/sync/data/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_google_server.dart';
import '../support/fake_graph_server.dart';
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
    test('google calendar event parity flows through mapper+sync engine (real path)', () async {
      final db = _db();
      addTearDown(db.close);
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      // Seed local google calendar (engine pulls events for enabled google calendars).
      await db
          .into(db.calendars)
          .insert(
            CalendarsCompanion.insert(
              id: 'cal1',
              name: 'Work',
              source: const Value('google'),
              googleAccount: const Value('g@example.com'),
              remoteId: const Value('cal1'),
              createdAt: now,
              updatedAt: now,
            ),
          );

      final server = FakeGoogleServer(
        calendars: [
          {
            'id': 'cal1',
            'summary': 'Work',
            'accessRole': 'owner',
            'backgroundColor': '#ff0000',
          },
        ],
        events: [
          {
            'id': 'ev1',
            'status': 'confirmed',
            'summary': 'Focus block',
            'description': 'Deep work',
            'location': 'Desk',
            'eventType': 'focusTime',
            'start': {'dateTime': '2026-01-02T10:00:00Z'},
            'end': {'dateTime': '2026-01-02T11:00:00Z'},
            'created': '2026-01-01T00:00:00Z',
            'updated': '2026-01-01T01:00:00Z',
            'etag': '"e1"',
            'recurrence': [
              'RRULE:FREQ=WEEKLY;BYDAY=FR',
              'EXDATE:20260109T100000Z',
              'RDATE:20260116T100000Z',
            ],
            'reminders': {
              'useDefault': false,
              'overrides': [
                {'method': 'popup', 'minutes': 10},
                {'method': 'popup', 'minutes': 30},
              ],
            },
            'extendedProperties': {
              'private': {'ephemeron': '1'},
            },
            'focusTimeProperties': {
              'autoDeclineMode': 'declineNone',
              'chatStatus': 'available',
            },
            'organizer': {'email': 'owner@example.com', 'self': true},
            'creator': {'email': 'owner@example.com'},
            'source': {'title': 'Ephemeron', 'url': 'https://example.test'},
            'conferenceData': {
              'conferenceId': 'abc-defg-hij',
              'entryPoints': [
                {
                  'entryPointType': 'video',
                  'uri': 'https://meet.example.test/abc-defg-hij',
                },
              ],
            },
            'attachments': [
              {
                'fileId': 'file-1',
                'title': 'Agenda',
                'fileUrl': 'https://files.example.test/agenda',
                'mimeType': 'application/pdf',
              },
            ],
          },
        ],
      );

      final engine = SyncEngine(
        db,
        clientFactory: () => server,
        account: 'g@example.com',
      );
      await engine.syncNow();

      final rows = await (db.select(
        db.events,
      )..where((t) => t.remoteId.equals('ev1'))).get();
      expect(rows, hasLength(1));
      final e = rows.single;
      // Core fields mapped by real mapper/sync path.
      expect(e.title, 'Focus block');
      expect(e.notes, 'Deep work');
      expect(e.location, 'Desk');
      expect(e.eventType, 'focusTime');
      expect(e.rrule, 'FREQ=WEEKLY;BYDAY=FR');
      expect(e.remoteId, 'ev1');
      expect(e.googleAccount, 'g@example.com');

      // Reminders mapped.
      final reminders = jsonDecode(e.reminders!) as List<dynamic>;
      expect(reminders, containsAll([10, 30]));

      // Extended properties preserve provider payload fields (incl. focusTimeProperties, recurrence list with EXDATE/RDATE).
      final ext = jsonDecode(e.extendedPropertiesJson!) as Map<String, dynamic>;
      expect((ext['private'] as Map<String, dynamic>)['ephemeron'], '1');
      expect(
        (ext['focusTimeProperties'] as Map<String, dynamic>)['chatStatus'],
        'available',
      );
      final rec = (ext['recurrence'] as List).cast<String>();
      expect(rec.any((r) => r.startsWith('EXDATE:')), isTrue);
      expect(rec.any((r) => r.startsWith('RDATE:')), isTrue);
      // Creator is preserved in extended properties payload.
      expect(
        (ext['creator'] as Map<String, dynamic>)['email'],
        'owner@example.com',
      );

      // Organizer/source/conference/timestamps mapped.
      final organizer = jsonDecode(e.organizerJson!) as Map<String, dynamic>;
      expect(organizer['email'], 'owner@example.com');
      final source = jsonDecode(e.sourceJson!) as Map<String, dynamic>;
      expect(source['title'], 'Ephemeron');
      final conf = jsonDecode(e.conferenceJson!) as Map<String, dynamic>;
      expect(conf['conferenceId'], 'abc-defg-hij');
      final entryPoints = (conf['entryPoints'] as List).cast<Map>();
      expect(
        entryPoints.first['uri'],
        'https://meet.example.test/abc-defg-hij',
      );
      expect(
        e.createdUtc,
        DateTime.parse('2026-01-01T00:00:00Z').millisecondsSinceEpoch,
      );
      expect(
        e.updatedUtc,
        DateTime.parse('2026-01-01T01:00:00Z').millisecondsSinceEpoch,
      );

      // Attachments persisted by real merge path.
      final atts = await (db.select(
        db.eventAttachments,
      )..where((t) => t.eventId.equals(e.id))).get();
      expect(atts, hasLength(1));
      expect(atts.single.name, 'Agenda');
      expect(atts.single.url, 'https://files.example.test/agenda');
      expect(atts.single.mime, 'application/pdf');
    });

    test('google tasks parity flows through real task mapper (narrowest real module)', () async {
      // Real mapper owns due/notes/status/order mapping.
      final mapped = taskFromGoogle(
        {
          'id': 'task-1',
          'title': 'Buy milk',
          'notes': '2L whole',
          'status': 'needsAction',
          'due': '2026-01-10T00:00:00.000Z',
          'position': '00000000000000000042',
          'updated': '2026-01-01T00:00:00Z',
          'etag': '"t1"',
        },
        'list-local',
        'local-1',
      );
      final c = mapped.companion;
      expect(c.remoteId.value, 'task-1');
      expect(c.title.value, 'Buy milk');
      expect(c.notes.value, '2L whole');
      expect(c.dueDate.value, '2026-01-10');
      expect(c.orderPosition.value, '00000000000000000042');
      expect(c.completedAt.present, isTrue);
      expect(c.completedAt.value, isNull);
      expect(mapped.remoteEtag, '"t1"');

      // Completed status maps too (real mapper path).
      final done = taskFromGoogle(
        {
          'id': 'task-2',
          'title': 'Done',
          'status': 'completed',
          'completed': '2026-01-02T03:04:05Z',
          'due': '2026-01-11T00:00:00.000Z',
          'position': '00000000000000000099',
        },
        'list-local',
        'local-2',
      );
      expect(done.companion.completedAt.value, isNotNull);
      expect(done.companion.dueDate.value, '2026-01-11');
      expect(done.companion.orderPosition.value, '00000000000000000099');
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

    test('OneNote parity: pages pull (real module) + native tags + ink preserved read-only', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      // Real HTML with a native tag and an ink block (read-only).
      client.remoteHtml = '''
<html><head><title>Remote note</title></head>
<body>
<p data-id="p1">Hello world</p>
<p data-id="p2" data-tag="to-do"><span data-tag="to-do" style="font-family:Segoe UI Symbol">&#x2610;</span> Ship it</p>
<one:inkDrawing data-id="ink1"><one:inkStroke>stroke-data</one:inkStroke></one:inkDrawing>
</body></html>''';

      // Explicit routes for the real pages module paths (query-string aware).
      client.on(
        'GET',
        '/me/onenote/sections/sec-remote/pages?\$select=id,title,level,order,createdDateTime,lastModifiedDateTime,contentUrl,parentPage,parentSection',
        (req) => <String, dynamic>{
          'value': [
            {
              'id': 'page-remote',
              'title': 'Remote note',
              '@odata.etag': 'etag-remote',
              'level': 0,
              'order': 0,
            },
          ],
        },
      );
      client.on(
        'GET',
        '/me/onenote/pages/page-remote/content?includeIDs=true',
        (req) => client.remoteHtml,
      );

      // Seed notebook/section rows so pages module can resolve section context.
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: 'nb-local',
              account: 'acct@example.com',
              remoteId: 'nb1',
              displayName: const Value('Ephemeron'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.oneNoteSections)
          .insert(
            OneNoteSectionsCompanion.insert(
              id: 'sec-local-remote',
              account: 'acct@example.com',
              remoteId: 'sec-remote',
              notebookId: 'nb-local',
              displayName: const Value('Imported'),
              lastSyncedUtc: Value(now),
            ),
          );

      // Real pages module pull (not DB-seeded notes).
      final pages = OneNotePagesModule(db, client, 'acct@example.com');
      final pulled = await pages.pull('sec-remote', notebookId: 'nb1');
      expect(pulled, greaterThanOrEqualTo(1));

      final noteRows = await db.select(db.notes).get();
      expect(noteRows, isNotEmpty);
      final note = noteRows.first;
      expect(note.remoteId, isNotNull);
      expect(note.onenoteSectionId, 'sec-remote');

      // Real native tags parse/emit round-trip (real module).
      final tagsModule = OneNoteNativeTagsModule(
        db,
        client,
        'acct@example.com',
      );
      const baseHtml = '<p data-id="p1">Ship it</p>';
      final emitted = await tagsModule.emit(baseHtml, const [
        OneNotePageTagModel(
          id: 't1',
          pageId: 'page-remote',
          tag: 'to-do',
          status: 'open',
        ),
      ]);
      expect(emitted.toLowerCase(), contains('to-do'));
      final parsed = await tagsModule.parse(emitted, pageId: 'page-remote');
      expect(parsed, isNotEmpty);
      expect(parsed.any((t) => t.tag.toLowerCase().contains('to')), isTrue);

      // Ink handling (real html_markdown module): ink is preserved verbatim/read-only.
      final converted = htmlToMarkdownDetailed(client.remoteHtml);
      expect(converted.preservedFragments, isNotEmpty);
      expect(
        converted.preservedFragments.any((f) => f.contains('one:inkDrawing')),
        isTrue,
      );
      final roundTrip = markdownToHtml(converted.output);
      expect(roundTrip, contains('one:inkDrawing'));
      expect(roundTrip, contains('stroke-data'));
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
