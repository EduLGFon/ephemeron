import 'dart:convert';

import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/onenote/engine.dart';
import 'package:ephemeron/features/sync/data/onenote/notebooks.dart';
import 'package:ephemeron/features/sync/data/onenote/sections.dart';
import 'package:flutter_test/flutter_test.dart';

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

class FakeOneNote implements MicrosoftGraphClient, MicrosoftGraphRequestClient {
  FakeOneNote({List<Map<String, dynamic>>? notebooks})
    : notebooks = notebooks ?? <Map<String, dynamic>>[];

  final List<Map<String, dynamic>> notebooks;
  final Map<String, List<Map<String, dynamic>>> sectionsByParent =
      <String, List<Map<String, dynamic>>>{};
  final Map<String, List<Map<String, dynamic>>> groupsByParent =
      <String, List<Map<String, dynamic>>>{};
  final Map<String, List<Map<String, dynamic>>> pagesBySection =
      <String, List<Map<String, dynamic>>>{};
  final Map<String, String> pageContent = <String, String>{};
  final List<String> calls = <String>[];

  @override
  @override
  Future<MsIdentity> getMe() async => const MsIdentity(id: 'u');
  @override
  @override
  Future<List<MsCalendar>> listCalendars() async => const [];
  @override
  @override
  Future<List<MsEvent>> calendarView(
    DateTime start,
    DateTime end, {
    String? calendarId,
  }) async => const [];
  @override
  @override
  Future<List<MsTodoList>> listTodoLists() async => const [];
  @override
  @override
  Future<List<MsTodoTask>> listTodoTasks(String listId) async => const [];

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    calls.add('$method $path');
    if (method == 'GET' && path == '/me/onenote/notebooks') {
      return <String, dynamic>{'value': notebooks};
    }
    if (method == 'POST' && path == '/me/onenote/notebooks') {
      final name = body?['displayName'] as String? ?? 'Ephemeron';
      final created = <String, dynamic>{
        'id': 'nb-created',
        'displayName': name,
        'createdDateTime': '2026-01-01T00:00:00Z',
      };
      notebooks.add(created);
      return created;
    }
    final nbSections = RegExp(r'^/me/onenote/notebooks/([^/]+)/sections$')
        .firstMatch(path);
    if (method == 'GET' && nbSections != null) {
      final id = nbSections.group(1)!;
      return <String, dynamic>{
        'value': sectionsByParent[id] ?? <Map<String, dynamic>>[],
      };
    }
    final nbGroups = RegExp(r'^/me/onenote/notebooks/([^/]+)/sectionGroups$')
        .firstMatch(path);
    if (method == 'GET' && nbGroups != null) {
      final id = nbGroups.group(1)!;
      return <String, dynamic>{
        'value': groupsByParent[id] ?? <Map<String, dynamic>>[],
      };
    }
    final gSections = RegExp(r'^/me/onenote/sectionGroups/([^/]+)/sections$')
        .firstMatch(path);
    if (method == 'GET' && gSections != null) {
      final id = gSections.group(1)!;
      return <String, dynamic>{
        'value': sectionsByParent[id] ?? <Map<String, dynamic>>[],
      };
    }
    final gGroups = RegExp(r'^/me/onenote/sectionGroups/([^/]+)/sectionGroups$')
        .firstMatch(path);
    if (method == 'GET' && gGroups != null) {
      final id = gGroups.group(1)!;
      return <String, dynamic>{
        'value': groupsByParent[id] ?? <Map<String, dynamic>>[],
      };
    }
    final pages = RegExp(r'^/me/onenote/sections/([^/]+)/pages$')
        .firstMatch(path);
    if (method == 'GET' && pages != null) {
      final id = pages.group(1)!;
      return <String, dynamic>{
        'value': pagesBySection[id] ?? <Map<String, dynamic>>[],
      };
    }
    if (method == 'POST' && path.contains('/sections')) {
      final name = body?['displayName'] as String? ?? '';
      return <String, dynamic>{'id': 'sec-$name', 'displayName': name};
    }
    if (method == 'POST' && path.contains('/pages')) {
      return <String, dynamic>{
        'id': 'page-created',
        '@odata.etag': 'etag-created',
      };
    }
    return <String, dynamic>{};
  }

  @override
  Future<String> requestText(
    String method,
    String path, {
    String? body,
    String? contentType,
    Map<String, String>? headers,
  }) async {
    calls.add('$method $path');
    final content = RegExp(r'^/me/onenote/pages/([^/]+)/content$')
        .firstMatch(path);
    if (method == 'GET' && content != null) {
      return pageContent[content.group(1)!] ?? '<p>hi</p>';
    }
    if (method == 'POST' && path.contains('/pages')) {
      return jsonEncode(<String, dynamic>{
        'id': 'page-created',
        '@odata.etag': 'etag-created',
      });
    }
    return '';
  }
}

void main() {
  test('notebook discovery keeps selection and defaults', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote(
      notebooks: <Map<String, dynamic>>[
        <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
        <String, dynamic>{'id': 'nb2', 'displayName': 'Two'},
      ],
    );
    final module = OneNoteNotebooksModule(db, fake, 'acct@example.com');
    final discovered = await module.discover();
    expect(discovered.length, 2);
    // mark first default
    expect(
      (await db.select(db.oneNoteNotebooks).get())
          .where((n) => n.isDefault)
          .length,
      1,
    );
    // preserve selection flags: select second
    final second = discovered[1];
    await module.select(second.id, selected: true);
    final defaults = (await db.select(db.oneNoteNotebooks).get())
        .where((n) => n.isDefault)
        .toList();
    expect(defaults.length, 1);
    expect(defaults.first.id, second.id);
    final selected = await module.selected();
    expect(selected.length, 1);
    expect(selected.first.remoteId, 'nb2');
  });

  test('nested section groups map to nested folders', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote();
    fake.groupsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 'g1', 'displayName': 'Group'},
    ];
    fake.sectionsByParent['g1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's1', 'displayName': 'Nested'},
    ];
    fake.sectionsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's2', 'displayName': 'Flat'},
    ];
    final module = OneNoteSectionsModule(db, fake, 'acct@example.com');
    final discovered = await module.discover('nb1');
    expect(discovered.length, 3);
    final folders = await db.select(db.folders).get();
    expect(folders.length, 3);
    final groupFolder = folders.firstWhere((f) => f.name == 'Group');
    final nestedFolder = folders.firstWhere((f) => f.name == 'Nested');
    expect(nestedFolder.parentId, groupFolder.id);
    final leafSections = await module.sectionsForNotebook('nb1');
    expect(leafSections.length, 2);
    expect(leafSections.any((s) => s.localFolderId == nestedFolder.id), isTrue);
  });

  test('rename does not duplicate folders', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote();
    fake.groupsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 'g1', 'displayName': 'Group'},
    ];
    final module = OneNoteSectionsModule(db, fake, 'acct@example.com');
    await module.discover('nb1');
    // rename remote group
    fake.groupsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 'g1', 'displayName': 'GroupRenamed'},
    ];
    await module.discover('nb1');
    final folders = await (db.select(
      db.folders,
    )..where((t) => t.microsoftAccount.equals('acct@example.com'))).get();
    expect(folders.length, 1);
    expect(folders.first.name, 'GroupRenamed');
  });

  test('two accounts stay separate', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote();
    fake.groupsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 'g1', 'displayName': 'Group'},
    ];
    await OneNoteSectionsModule(db, fake, 'a@example.com').discover('nb1');
    await OneNoteSectionsModule(db, fake, 'b@example.com').discover('nb1');
    final all = await db.select(db.folders).get();
    expect(all.length, 2);
    expect(all.where((f) => f.microsoftAccount == 'a@example.com').length, 1);
    expect(all.where((f) => f.microsoftAccount == 'b@example.com').length, 1);
  });

  test('engine syncs only selected notebook', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote(
      notebooks: <Map<String, dynamic>>[
        <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
        <String, dynamic>{'id': 'nb2', 'displayName': 'Two'},
      ],
    );
    fake.sectionsByParent['nb2'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's2', 'displayName': 'Sec2'},
    ];
    fake.pagesBySection['s2'] = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'page2',
        'title': 'Remote',
        '@odata.etag': 'etag2',
      },
    ];
    fake.pageContent['page2'] = '<p>Hello</p>';
    final nbModule = OneNoteNotebooksModule(db, fake, 'acct@example.com');
    await nbModule.discover();
    final discovered = await nbModule.discover();
    // select only second
    await nbModule.select(discovered[1].id, selected: true);
    final engine = OneNoteEngine(
      db: db,
      client: fake,
      account: 'acct@example.com',
    );
    final res = await engine.run();
    expect(res.pagesPulled, greaterThanOrEqualTo(1));
    expect(
      fake.calls.any((c) => c.contains('/me/onenote/notebooks/nb2/')),
      isTrue,
    );
    expect(
      fake.calls.any((c) => c.contains('/me/onenote/notebooks/nb1/sections')),
      isFalse,
    );
  });

  test('zero notebooks bootstrap creates Ephemeron', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote(notebooks: <Map<String, dynamic>>[]);
    final module = OneNoteNotebooksModule(db, fake, 'acct@example.com');
    final selected = await module.selected();
    expect(selected.length, 1);
    expect(selected.first.displayName, 'Ephemeron');
    expect((await db.select(db.oneNoteNotebooks).get()).length, 1);
  });
}
