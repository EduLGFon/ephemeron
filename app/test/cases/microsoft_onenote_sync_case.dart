import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/auth/application/auth_providers.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/sync/data/microsoft_notes_sync.dart';
import 'package:ephemeron/features/sync/data/onenote/models.dart';
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';

class FakeOneNote implements MicrosoftGraphClient, MicrosoftGraphRequestClient {
  FakeOneNote();

  int requestCount = 0;
  final List<String> calls = [];
  String lastPatchBody = '';
  bool failAuth = false;
  bool failFirstPatch = false;
  bool failDeleteNotFound = false;
  bool _patchFailedOnce = false;

  // Canned remote page for pull tests.
  String remotePageId = 'page-remote';
  String remoteTitle = 'Remote note';
  String remoteHtml = '<p>Hello <strong>world</strong></p>';
  String remoteEtag = 'etag-remote';

  @override
  Future<MsIdentity> getMe() async => const MsIdentity(id: 'u');

  @override
  Future<List<MsCalendar>> listCalendars() async => const [];

  @override
  Future<List<MsEvent>> calendarView(
    DateTime startUtc,
    DateTime endUtc, {
    String? calendarId,
  }) async => const [];

  @override
  Future<List<MsTodoList>> listTodoLists() async => const [];

  @override
  Future<List<MsTodoTask>> listTodoTasks(String listId) async => const [];

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    requestCount++;
    calls.add('$method $path');
    if (failAuth) throw MicrosoftGraphException(401, 'auth');
    final p = path;
    // Notebooks.
    if (method == 'GET' && p == '/me/onenote/notebooks') {
      return {
        'value': [
          {'id': 'nb1', 'displayName': 'Ephemeron'},
        ],
      };
    }
    if (method == 'POST' && p == '/me/onenote/notebooks') {
      return {'id': 'nb1', 'displayName': 'Ephemeron'};
    }
    // Sections.
    if (method == 'GET' && p == '/me/onenote/notebooks/nb1/sections') {
      return {
        'value': [
          {'id': 'sec-notes', 'displayName': 'Notes'},
          {'id': 'sec-remote', 'displayName': 'Imported'},
        ],
      };
    }
    if (method == 'POST' && p == '/me/onenote/notebooks/nb1/sections') {
      final name = body?['displayName'];
      return {'id': 'sec-$name', 'displayName': name};
    }
    // Pages list.
    if (method == 'GET' &&
        p.startsWith('/me/onenote/sections/') &&
        p.endsWith('/pages')) {
      final sec = p.split('/')[4];
      if (sec == 'sec-remote') {
        return {
          'value': [
            {
              'id': remotePageId,
              'title': remoteTitle,
              '@odata.etag': remoteEtag,
            },
          ],
        };
      }
      return {'value': <Object>[]};
    }
    // Page content GET.
    if (method == 'GET' && p == '/me/onenote/pages/$remotePageId/content') {
      return {}; // requestText handles content; but requestJson not used
    }
    // Create page POST returns id.
    if (method == 'POST' &&
        p.startsWith('/me/onenote/sections/') &&
        p.endsWith('/pages')) {
      return {'id': 'page-created', '@odata.etag': 'etag-created'};
    }
    // Page metadata.
    if (method == 'GET' && p == '/me/onenote/pages/page-existing') {
      return {'@odata.etag': 'etag-new'};
    }
    // PATCH content.
    if (method == 'PATCH' &&
        p.startsWith('/me/onenote/pages/') &&
        p.endsWith('/content')) {
      if (failFirstPatch &&
          !_patchFailedOnce &&
          headers?['If-Match'] == 'etag-old') {
        _patchFailedOnce = true;
        throw MicrosoftGraphException(412, 'precondition failed');
      }
      return {'@odata.etag': 'etag-updated'};
    }
    // Delete page.
    if (method == 'DELETE' && p.startsWith('/me/onenote/pages/')) {
      if (failDeleteNotFound) {
        throw MicrosoftGraphException(404, 'ErrorItemNotFound');
      }
      return {};
    }
    return {};
  }

  @override
  Future<String> requestText(
    String method,
    String path, {
    String? body,
    String? contentType,
    Map<String, String>? headers,
  }) async {
    requestCount++;
    calls.add('$method $path');
    if (failAuth) throw MicrosoftGraphException(401, 'auth');
    if (method == 'GET' && path == '/me/onenote/pages/$remotePageId/content') {
      return remoteHtml;
    }
    if (method == 'POST' &&
        path.startsWith('/me/onenote/sections/') &&
        path.endsWith('/pages')) {
      return jsonEncode({'id': 'page-created', '@odata.etag': 'etag-created'});
    }
    if (method == 'PATCH' &&
        path.startsWith('/me/onenote/pages/') &&
        path.endsWith('/content')) {
      lastPatchBody = body ?? '';
      if (failFirstPatch &&
          !_patchFailedOnce &&
          headers?['If-Match'] == 'etag-old') {
        _patchFailedOnce = true;
        throw MicrosoftGraphException(412, 'precondition failed');
      }
      return jsonEncode({'@odata.etag': 'etag-updated'});
    }
    return '';
  }
}

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

class _MutableMsAccounts extends MicrosoftAccountsNotifier {
  _MutableMsAccounts(this._accounts);

  List<String> _accounts;

  @override
  List<String> build() => List.unmodifiable(_accounts);

  void replace(List<String> next) {
    _accounts = next;
    state = List.unmodifiable(next);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('settings default on', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = SettingsRepository(prefs);
    expect(repo.onenoteSyncEnabled, true);
  });

  test('markdown/html round trip', () {
    const md =
        '# Title\n\nHello **bold** *italic* [link](https://x) `code`\n\n- one\n- two\n\n> quote';
    final html = markdownToHtml(md);
    final back = htmlToMarkdown(html);
    expect(back, contains('# Title'));
    expect(back, contains('**bold**'));
    expect(back, contains('*italic*'));
    expect(back, contains('[link](https://x)'));
    expect(back, contains('`code`'));
    expect(back, contains('- one'));
    expect(back, contains('> quote'));
  });

  test('opt-out: engine does not call graph when disabled', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote();
    final res = await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: false,
    );
    expect(res.pagesPulled, 0);
    expect(res.pagesPushed, 0);
    expect(fake.requestCount, 0);
  });

  test('opt-in push creates page', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'f1',
            name: 'Work',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n1',
            folderId: const Value('f1'),
            title: const Value('Hello'),
            body: const Value('Body text'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
          ),
        );
    final fake = FakeOneNote();
    final res = await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    expect(res.pagesPushed, greaterThanOrEqualTo(1));
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals('n1'))).getSingle();
    expect(note.remoteId, 'page-created');
    expect(note.dirty, false);
    expect(note.microsoftAccount, 'acct@example.com');
  });

  test('pull creates local note', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote();
    final res = await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    expect(res.pagesPulled, greaterThanOrEqualTo(1));
    final notes = await db.select(db.notes).get();
    expect(notes, isNotEmpty);
    expect(notes.first.title, 'Remote note');
    expect(notes.first.body, contains('Hello'));
    expect(notes.first.body, contains('**world**'));
  });

  test('folder mapping flattened name', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'p',
            name: 'Parent',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'c',
            parentId: const Value('p'),
            name: 'Child',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    final fake = FakeOneNote();
    await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    // Section creation call should include the flattened, valid name.
    expect(fake.calls.any((c) => c.contains('Parent - Child')), isTrue);
  });

  test('folder section names drop OneNote-forbidden characters', () {
    expect(
      oneNoteSectionNameForPath(['Work: Q1/Q2', 'Notes * 2024']),
      'Work- Q1-Q2 - Notes - 2024',
    );
    expect(
      oneNoteSectionNameForPath(['a\\b', 'c<d>e|f&g#h\'i"j%k~l?']),
      'a-b - c-d-e-f-g-h-i-j-k-l-',
    );
    expect(oneNoteSectionNameForPath(const []), 'Notes');
  });

  test('dirty pull skip', () async {
    final db = _db();
    addTearDown(db.close);
    // Pre-create a dirty note with same remote id.
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-dirty',
            title: const Value('Local title'),
            body: const Value('Local body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
            remoteId: const Value('page-remote'),
            microsoftAccount: const Value('acct@example.com'),
          ),
        );
    final fake = FakeOneNote();
    await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals('n-dirty'))).getSingle();
    expect(note.title, 'Local title');
    expect(note.body, 'Local body');
  });

  test('auth failure sets flag', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote()..failAuth = true;
    final res = await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    expect(res.authFailure, isTrue);
  });

  test('412 retry updates page', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n2',
            title: const Value('Hello'),
            body: const Value('Body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
            remoteId: const Value('page-existing'),
            remoteEtag: const Value('etag-old'),
            microsoftAccount: const Value('acct@example.com'),
          ),
        );
    final fake = FakeOneNote()..failFirstPatch = true;
    // Need page-existing metadata fetch returns new etag; fake handles.
    // But fake page content PATCH path uses page id page-existing; yes.
    final res = await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    expect(res.pagesPushed, greaterThanOrEqualTo(1));
    // Ensure PATCH called at least twice.
    final patchCalls = fake.calls.where((c) => c.startsWith('PATCH')).length;
    expect(patchCalls, greaterThanOrEqualTo(2));
  });

  test('syncAccount defaults to opt-in off', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-default',
            title: const Value('Hello'),
            body: const Value('Body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
          ),
        );
    final fake = FakeOneNote();
    final res = await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
    );
    expect(res.pagesPushed, 0);
    expect(fake.requestCount, 0);
  });

  test('title propagation in PATCH', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-title',
            title: const Value('New title'),
            body: const Value('Body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
            remoteId: const Value('page-existing'),
            remoteEtag: const Value('etag-old'),
            microsoftAccount: const Value('acct@example.com'),
          ),
        );
    final fake = FakeOneNote()..failFirstPatch = false;
    await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    expect(fake.lastPatchBody, contains('New title'));
  });

  test('deleted note deletes remote page', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-del',
            title: const Value('Gone'),
            body: const Value('Body'),
            createdAt: 1,
            updatedAt: 1,
            deletedAt: const Value(10),
            remoteId: const Value('page-remote'),
            microsoftAccount: const Value('acct@example.com'),
          ),
        );
    final fake = FakeOneNote();
    await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    expect(
      fake.calls.any(
        (c) => c.startsWith('DELETE /me/onenote/pages/page-remote'),
      ),
      isTrue,
    );
  });

  test('folder account guard does not clobber', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'f-other',
            name: 'OtherFolder',
            createdAt: 1,
            updatedAt: 1,
            microsoftAccount: const Value('other@example.com'),
          ),
        );
    final fake = FakeOneNote();
    await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    final folder = await (db.select(
      db.folders,
    )..where((t) => t.id.equals('f-other'))).getSingle();
    expect(folder.microsoftAccount, 'other@example.com');
  });

  test('trigger gating', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = SettingsRepository(prefs);
    expect(oneNoteSyncAllowed(repo, const []), isFalse);
    await repo.setOnenoteSyncEnabled(true);
    expect(oneNoteSyncAllowed(repo, const ['acct@example.com']), isTrue);
    await repo.setOnenoteSyncEnabled(false);
    expect(oneNoteSyncAllowed(repo, const ['acct@example.com']), isFalse);
  });

  test('debounced trigger fires', () {
    fakeAsync((async) {
      SharedPreferences.setMockInitialValues({
        'settings.onenoteSyncEnabled': true,
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      async.flushMicrotasks();
      final controller = OneNoteSyncController(
        null,
        onSync: () async {
          container.read(oneNoteSyncStatusProvider.notifier).state = 'Synced';
        },
      );
      controller.schedule();
      async.elapse(const Duration(seconds: 3));
      async.flushMicrotasks();
      expect(container.read(oneNoteSyncStatusProvider), isNotNull);
      container.dispose();
    });
  });

  test('distinct note writes produce distinct schedule calls', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    container.read(oneNoteAutoSyncProvider);
    final controller = container.read(oneNoteSyncControllerProvider);
    final before = controller.scheduleCallCount;
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-a',
            title: const Value('A'),
            body: const Value('a'),
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-b',
            title: const Value('B'),
            body: const Value('b'),
            createdAt: 2,
            updatedAt: 2,
          ),
        );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-c',
            title: const Value('C'),
            body: const Value('c'),
            createdAt: 3,
            updatedAt: 3,
          ),
        );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(controller.scheduleCallCount, greaterThanOrEqualTo(before + 3));
  });

  test('engine writes do not retrigger auto-sync', () {
    late OneNoteSyncController controller;
    controller = OneNoteSyncController(
      null,
      onSync: () async {
        controller.schedule();
      },
    );
    controller.syncNow();
    expect(controller.scheduleCallCount, 0);
  });
  test('numbered list round trips', () {
    const md = '1. first\n2. second';
    final html = markdownToHtml(md);
    expect(html, contains('<ol>'));
    expect(html, contains('<li>first</li>'));
    final back = htmlToMarkdown(html);
    expect(back, contains('1. first'));
    expect(back, contains('2. second'));
  });

  test('deleted note delete is not reissued on second sync', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-del-repeat',
            title: const Value('Gone'),
            body: const Value('Body'),
            createdAt: 1,
            updatedAt: 1,
            deletedAt: const Value(10),
            remoteId: const Value('page-remote'),
            microsoftAccount: const Value('acct@example.com'),
          ),
        );
    final fake = FakeOneNote();
    final first = await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    expect(first.deleteFailures, 0);
    final firstDeleteCalls = fake.calls
        .where((c) => c.startsWith('DELETE'))
        .length;
    expect(firstDeleteCalls, 1);
    final afterFirst = await (db.select(
      db.notes,
    )..where((t) => t.id.equals('n-del-repeat'))).getSingle();
    expect(afterFirst.remoteId, isNull);
    final second = await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    expect(second.deleteFailures, 0);
    final secondDeleteCalls = fake.calls
        .where((c) => c.startsWith('DELETE'))
        .length;
    expect(secondDeleteCalls, firstDeleteCalls);
  });

  test('deleted note tolerates 404 on delete', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-del-404',
            title: const Value('Gone'),
            body: const Value('Body'),
            createdAt: 1,
            updatedAt: 1,
            deletedAt: const Value(10),
            remoteId: const Value('page-remote'),
            microsoftAccount: const Value('acct@example.com'),
          ),
        );
    final fake = FakeOneNote()..failDeleteNotFound = true;
    final res = await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    expect(res.deleteFailures, 0);
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals('n-del-404'))).getSingle();
    expect(note.remoteId, isNull);
  });

  test('writes during quiet window schedule delayed sync', () {
    fakeAsync((async) {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      async.flushMicrotasks();
      late OneNoteSyncController controller;
      var syncCount = 0;
      controller = OneNoteSyncController(
        null,
        onSync: () async {
          syncCount++;
        },
      );
      controller.syncNow();
      async.flushMicrotasks();
      expect(syncCount, 1);
      final before = controller.scheduleCallCount;
      controller.schedule();
      expect(controller.scheduleCallCount, greaterThanOrEqualTo(before + 1));
      async.elapse(const Duration(seconds: 1));
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 1));
      async.flushMicrotasks();
      expect(syncCount, 2);
    });
  });

  test('sign-in schedules a fresh OneNote sync attempt', () async {
    SharedPreferences.setMockInitialValues({
      'settings.onenoteSyncEnabled': true,
    });
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final accounts = _MutableMsAccounts(const <String>[]);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        microsoftAccountsProvider.overrideWith(() => accounts),
      ],
    );
    addTearDown(container.dispose);
    // Mirror the notes screen: an active subscription rebuilds the
    // provider when the signed-in set changes.
    final sub = container.listen<void>(
      oneNoteAutoSyncProvider,
      (previous, next) {},
    );
    addTearDown(sub.close);
    container.read(oneNoteAutoSyncProvider);
    final before = container
        .read(oneNoteSyncControllerProvider)
        .scheduleCallCount;
    accounts.replace(const <String>['a@example.com']);
    // Let the provider rebuild fire on the accounts change.
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(oneNoteSyncControllerProvider).scheduleCallCount,
      greaterThan(before),
    );
  });
}
