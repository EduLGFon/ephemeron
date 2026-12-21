import 'dart:convert';

import 'package:drift/drift.dart';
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
  FakeOneNote({
    List<Map<String, dynamic>>? notebooks,
    this.statefulRemote = false,
  }) : notebooks = notebooks ?? <Map<String, dynamic>>[];

  final bool statefulRemote;
  int _sectionSeq = 0;
  int _groupSeq = 0;
  int _pageSeq = 0;

  final List<Map<String, dynamic>> notebooks;
  final Map<String, List<Map<String, dynamic>>> sectionsByParent =
      <String, List<Map<String, dynamic>>>{};
  final Map<String, List<Map<String, dynamic>>> groupsByParent =
      <String, List<Map<String, dynamic>>>{};
  final Map<String, List<Map<String, dynamic>>> pagesBySection =
      <String, List<Map<String, dynamic>>>{};
  final Map<String, String> pageContent = <String, String>{};
  final List<String> postedSections = <String>[];
  final List<String> postedGroups = <String>[];
  final List<String> calls = <String>[];
  final List<Map<String, String>> patchRequests = <Map<String, String>>[];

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
    final groupPost = RegExp(
      r'^/me/onenote/(notebooks/[^/]+|sectionGroups/[^/]+)/sectionGroups$',
    ).firstMatch(path);
    if (method == 'POST' && groupPost != null) {
      final name = body?['displayName'] as String? ?? '';
      postedGroups.add(name);
      final id = statefulRemote ? 'grp-$name-${++_groupSeq}' : 'grp-$name';
      final created = <String, dynamic>{
        'id': id,
        'displayName': name,
        '@odata.etag': 'etag-created',
      };
      if (statefulRemote) {
        final parent = groupPost.group(1)!;
        final parentId = parent.split('/').last;
        groupsByParent.putIfAbsent(parentId, () => []).add(created);
      }
      return created;
    }
    final sectionPost = RegExp(
      r'^/me/onenote/(notebooks/[^/]+|sectionGroups/[^/]+)/sections$',
    ).firstMatch(path);
    if (method == 'POST' && sectionPost != null) {
      final name = body?['displayName'] as String? ?? '';
      postedSections.add(name);
      final id = statefulRemote ? 'sec-$name-${++_sectionSeq}' : 'sec-$name';
      final created = <String, dynamic>{
        'id': id,
        'displayName': name,
        '@odata.etag': 'etag-created',
      };
      if (statefulRemote) {
        final parent = sectionPost.group(1)!;
        final parentId = parent.split('/').last;
        sectionsByParent.putIfAbsent(parentId, () => []).add(created);
      }
      return created;
    }
    if (method == 'POST' && path.contains('/sections')) {
      final name = body?['displayName'] as String? ?? '';
      postedSections.add(name);
      return <String, dynamic>{'id': 'sec-$name', 'displayName': name};
    }
    if (method == 'PATCH' &&
        (path.contains('/sections/') || path.contains('/sectionGroups/'))) {
      final name = body?['displayName'] as String? ?? '';
      patchRequests.add(<String, String>{'path': path, 'displayName': name});
      if (statefulRemote) {
        for (final list in <List<Map<String, dynamic>>>[
          ...sectionsByParent.values,
          ...groupsByParent.values,
        ]) {
          for (final item in list) {
            if (item['id'] == path.split('/').last) {
              item['displayName'] = name;
              item['@odata.etag'] = 'etag-updated';
            }
          }
        }
      }
      return <String, dynamic>{
        'id': path.split('/').last,
        'displayName': name,
        '@odata.etag': 'etag-updated',
      };
    }
    if (method == 'POST' && path.contains('/pages')) {
      return <String, dynamic>{
        'id': 'page-created',
        '@odata.etag': 'etag-created',
      };
    }
    if (method == 'DELETE') {
      if (statefulRemote) {
        final sec = RegExp(r'^/me/onenote/sections/([^/]+)$').firstMatch(path);
        if (sec != null) _deleteRemoteSection(sec.group(1)!);
        final grp = RegExp(r'^/me/onenote/sectionGroups/([^/]+)$')
            .firstMatch(path);
        if (grp != null) _deleteRemoteGroup(grp.group(1)!);
      }
      return <String, dynamic>{};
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
      final pageId = statefulRemote
          ? (++_pageSeq == 1 ? 'page-created' : 'page-created-$_pageSeq')
          : 'page-created';
      final etag = statefulRemote && _pageSeq > 1
          ? 'etag-created-$_pageSeq'
          : 'etag-created';
      if (statefulRemote) {
        final secMatch = RegExp(r'^/me/onenote/sections/([^/]+)/pages$')
            .firstMatch(path);
        if (secMatch != null) {
          final html = body ?? '';
          final title = RegExp(
            r'<title>(.*?)</title>',
            dotAll: true,
          ).firstMatch(html)?.group(1);
          final pageBody = RegExp(
            r'<body>(.*?)</body>',
            dotAll: true,
          ).firstMatch(html)?.group(1);
          pagesBySection.putIfAbsent(secMatch.group(1)!, () => []).add(
            <String, dynamic>{
              'id': pageId,
              'title': title ?? '',
              '@odata.etag': etag,
            },
          );
          pageContent[pageId] = pageBody ?? html;
        }
      }
      return jsonEncode(<String, dynamic>{'id': pageId, '@odata.etag': etag});
    }
    return '';
  }

  void _deleteRemoteSection(String id) {
    for (final list in sectionsByParent.values) {
      list.removeWhere((item) => item['id'] == id);
    }
    final pages = pagesBySection.remove(id);
    if (pages != null) {
      for (final page in pages) {
        pageContent.remove(page['id']);
      }
    }
  }

  void _deleteRemoteGroup(String id) {
    for (final list in groupsByParent.values) {
      list.removeWhere((item) => item['id'] == id);
    }
    final childGroups = groupsByParent.remove(id);
    if (childGroups != null) {
      for (final group in childGroups) {
        _deleteRemoteGroup(group['id'] as String);
      }
    }
    final childSections = sectionsByParent.remove(id);
    if (childSections != null) {
      for (final section in childSections) {
        _deleteRemoteSection(section['id'] as String);
      }
    }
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

  test(
    'engine does not create duplicate sections for section groups',
    () async {
      final db = _db();
      addTearDown(db.close);
      final fake = FakeOneNote(
        notebooks: <Map<String, dynamic>>[
          <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
        ],
      );
      fake.groupsByParent['nb1'] = <Map<String, dynamic>>[
        <String, dynamic>{'id': 'g1', 'displayName': 'Group'},
      ];
      fake.sectionsByParent['g1'] = <Map<String, dynamic>>[
        <String, dynamic>{'id': 's1', 'displayName': 'Nested'},
      ];
      fake.pagesBySection['s1'] = <Map<String, dynamic>>[
        <String, dynamic>{'id': 'page1', 'title': 'P', '@odata.etag': 'e1'},
      ];
      fake.pageContent['page1'] = '<p>hi</p>';
      final nbModule = OneNoteNotebooksModule(db, fake, 'acct@example.com');
      await nbModule.discover();
      final engine = OneNoteEngine(
        db: db,
        client: fake,
        account: 'acct@example.com',
      );
      final res1 = await engine.run();
      expect(fake.postedSections, isNot(contains('Group')));
      expect(fake.postedSections, isNot(contains('Group / Nested')));
      expect(
        fake.calls.any((c) => c.contains('/me/onenote/sections/s1/pages')),
        isTrue,
      );
      expect(res1.pagesPulled, greaterThanOrEqualTo(1));
      final foldersAfter1 = (await db.select(db.folders).get()).length;
      final sectionsAfter1 = (await db.select(db.oneNoteSections).get()).length;
      await engine.run();
      final foldersAfter2 = (await db.select(db.folders).get()).length;
      final sectionsAfter2 = (await db.select(db.oneNoteSections).get()).length;
      expect(foldersAfter2, foldersAfter1);
      expect(sectionsAfter2, sectionsAfter1);
    },
  );

  test('selecting multiple notebooks keeps both selected', () async {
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
    final a = discovered[0];
    final b = discovered[1];
    await module.select(a.id, selected: true);
    await module.select(b.id, selected: true);
    final selectedRows = (await db.select(db.oneNoteNotebooks).get())
        .where((n) => n.isSelected)
        .toList();
    expect(selectedRows.length, 2);
    final defaults = (await db.select(db.oneNoteNotebooks).get())
        .where((n) => n.isDefault)
        .toList();
    expect(defaults.length, 1);
    expect(defaults.first.id, b.id);
    final sel = await module.selected();
    expect(sel.length, 2);
    // unselect the default
    await module.select(b.id, selected: false);
    final sel2 = await module.selected();
    expect(sel2.length, 1);
    expect(sel2.first.remoteId, a.remoteId);
    final defaults2 = (await db.select(db.oneNoteNotebooks).get())
        .where((n) => n.isDefault)
        .toList();
    expect(defaults2.length, 1);
    expect(defaults2.first.id, a.id);
  });

  test('sections resolveNotebook is account isolated', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.oneNoteNotebooks)
        .insert(
          OneNoteNotebooksCompanion.insert(
            id: 'shared-local',
            account: 'b@example.com',
            remoteId: 'remote-b',
            displayName: const Value('B'),
            isSelected: const Value(false),
            isDefault: const Value(false),
            lastSyncedUtc: Value(1),
          ),
        );
    final fake = FakeOneNote();
    final module = OneNoteSectionsModule(db, fake, 'a@example.com');
    await module.discover('shared-local');
    final aRows = await (db.select(
      db.oneNoteNotebooks,
    )..where((t) => t.account.equals('a@example.com'))).get();
    expect(aRows.any((r) => r.remoteId == 'remote-b'), isFalse);
    expect(aRows.any((r) => r.remoteId == 'shared-local'), isTrue);
    final bRow = await (db.select(
      db.oneNoteNotebooks,
    )..where((t) => t.id.equals('shared-local'))).getSingle();
    expect(bRow.account, 'b@example.com');
    expect(bRow.remoteId, 'remote-b');
  });

  test('notebook rename does not duplicate', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote(
      notebooks: <Map<String, dynamic>>[
        <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
      ],
    );
    final module = OneNoteNotebooksModule(db, fake, 'acct@example.com');
    await module.discover();
    fake.notebooks[0]['displayName'] = 'Renamed';
    await module.discover();
    final rows = await (db.select(
      db.oneNoteNotebooks,
    )..where((t) => t.account.equals('acct@example.com'))).get();
    expect(rows.length, 1);
    expect(rows.first.displayName, 'Renamed');
    await module.discover();
    final rows2 = await (db.select(
      db.oneNoteNotebooks,
    )..where((t) => t.account.equals('acct@example.com'))).get();
    expect(rows2.length, 1);
  });

  test('section rename does not duplicate folders', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote();
    fake.sectionsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's1', 'displayName': 'Old'},
    ];
    final module = OneNoteSectionsModule(db, fake, 'acct@example.com');
    await module.discover('nb1');
    fake.sectionsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's1', 'displayName': 'New'},
    ];
    await module.discover('nb1');
    final folders = await (db.select(
      db.folders,
    )..where((t) => t.microsoftAccount.equals('acct@example.com'))).get();
    expect(folders.length, 1);
    expect(folders.first.name, 'New');
    final sections = await db.select(db.oneNoteSections).get();
    expect(sections.length, 1);
    expect(sections.first.displayName, 'New');
    await module.discover('nb1');
    final folders2 = await (db.select(
      db.folders,
    )..where((t) => t.microsoftAccount.equals('acct@example.com'))).get();
    expect(folders2.length, 1);
  });

  test('section move between groups updates parent chain', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote();
    fake.groupsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 'g1', 'displayName': 'G1'},
      <String, dynamic>{'id': 'g2', 'displayName': 'G2'},
    ];
    fake.sectionsByParent['g1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's1', 'displayName': 'Nested'},
    ];
    final module = OneNoteSectionsModule(db, fake, 'acct@example.com');
    await module.discover('nb1');
    // move s1 from g1 to g2
    fake.sectionsByParent['g1'] = <Map<String, dynamic>>[];
    fake.sectionsByParent['g2'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's1', 'displayName': 'Nested'},
    ];
    await module.discover('nb1');
    final folders = await (db.select(
      db.folders,
    )..where((t) => t.microsoftAccount.equals('acct@example.com'))).get();
    expect(folders.length, 3);
    final g2Folder = folders.firstWhere((f) => f.name == 'G2');
    final sFolder = folders.firstWhere((f) => f.name == 'Nested');
    expect(sFolder.parentId, g2Folder.id);
    await module.discover('nb1');
    final folders2 = await (db.select(
      db.folders,
    )..where((t) => t.microsoftAccount.equals('acct@example.com'))).get();
    expect(folders2.length, 3);
    final sFolder2 = folders2.firstWhere((f) => f.name == 'Nested');
    expect(sFolder2.parentId, g2Folder.id);
  });

  test('converges duplicate folders mapped to same section', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'f1',
            name: 'S',
            createdAt: 1,
            updatedAt: 1,
            microsoftAccount: const Value('acct@example.com'),
            remoteId: const Value('s1'),
            onenoteSectionId: const Value('s1'),
          ),
        );
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'f2',
            name: 'S',
            createdAt: 2,
            updatedAt: 2,
            microsoftAccount: const Value('acct@example.com'),
            remoteId: const Value('s1'),
            onenoteSectionId: const Value('s1'),
          ),
        );
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n1',
            folderId: const Value('f2'),
            title: const Value('T'),
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    final fake = FakeOneNote();
    fake.sectionsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's1', 'displayName': 'S'},
    ];
    final module = OneNoteSectionsModule(db, fake, 'acct@example.com');
    await module.discover('nb1');
    final folders = await (db.select(
      db.folders,
    )..where((t) => t.microsoftAccount.equals('acct@example.com'))).get();
    expect(folders.length, 1);
    expect(folders.first.id, 'f1');
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals('n1'))).getSingle();
    expect(note.folderId, 'f1');
    await module.discover('nb1');
    final folders2 = await (db.select(
      db.folders,
    )..where((t) => t.microsoftAccount.equals('acct@example.com'))).get();
    expect(folders2.length, 1);
  });

  test('engine links pre-existing local folder without duplicate', () async {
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
    final fake = FakeOneNote(
      notebooks: <Map<String, dynamic>>[
        <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
      ],
    );
    final engine = OneNoteEngine(
      db: db,
      client: fake,
      account: 'acct@example.com',
    );
    await engine.run();
    final workFolders = await (db.select(
      db.folders,
    )..where((t) => t.name.equals('Work'))).get();
    expect(workFolders.length, 1);
    expect(workFolders.first.id, 'f1');
    expect(workFolders.first.onenoteSectionId != null, isTrue);
    final before = (await db.select(db.folders).get()).length;
    await engine.run();
    final after = (await db.select(db.folders).get()).length;
    expect(after, before);
  });

  test(
    'adopts pre-existing local folder for an existing remote section',
    () async {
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
              title: const Value('T'),
              createdAt: 1,
              updatedAt: 1,
            ),
          );
      final fake = FakeOneNote(
        notebooks: <Map<String, dynamic>>[
          <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
        ],
      );
      fake.sectionsByParent['nb1'] = <Map<String, dynamic>>[
        <String, dynamic>{'id': 's1', 'displayName': 'Work'},
      ];
      final engine = OneNoteEngine(
        db: db,
        client: fake,
        account: 'acct@example.com',
      );
      await engine.run();
      final workFolders = await (db.select(
        db.folders,
      )..where((t) => t.name.equals('Work'))).get();
      expect(workFolders.length, 1);
      expect(workFolders.first.id, 'f1');
      expect(workFolders.first.onenoteSectionId, 's1');
      final note = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n1'))).getSingle();
      expect(note.folderId, 'f1');
      final mapped = await (db.select(
        db.folders,
      )..where((t) => t.onenoteSectionId.equals('s1'))).get();
      expect(mapped.length, 1);
      final beforeFolders = (await db.select(db.folders).get()).length;
      final beforeSections = (await db.select(db.oneNoteSections).get()).length;
      await engine.run();
      final afterFolders = (await db.select(db.folders).get()).length;
      final afterSections = (await db.select(db.oneNoteSections).get()).length;
      expect(afterFolders, beforeFolders);
      expect(afterSections, beforeSections);
    },
  );

  test(
    'adopts pre-existing local folder nested under an unmapped parent',
    () async {
      final db = _db();
      addTearDown(db.close);
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: 'p1',
              name: 'Projects',
              createdAt: 1,
              updatedAt: 1,
            ),
          );
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: 'f1',
              parentId: const Value('p1'),
              name: 'Work',
              createdAt: 2,
              updatedAt: 2,
            ),
          );
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              id: 'n1',
              folderId: const Value('f1'),
              title: const Value('T'),
              createdAt: 1,
              updatedAt: 1,
            ),
          );
      final fake = FakeOneNote(
        notebooks: <Map<String, dynamic>>[
          <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
        ],
      );
      fake.groupsByParent['nb1'] = <Map<String, dynamic>>[
        <String, dynamic>{'id': 'g1', 'displayName': 'Projects'},
      ];
      fake.sectionsByParent['g1'] = <Map<String, dynamic>>[
        <String, dynamic>{'id': 's1', 'displayName': 'Work'},
      ];
      final engine = OneNoteEngine(
        db: db,
        client: fake,
        account: 'acct@example.com',
      );
      await engine.run();
      final projectFolders = await (db.select(
        db.folders,
      )..where((t) => t.name.equals('Projects'))).get();
      final workFolders = await (db.select(
        db.folders,
      )..where((t) => t.name.equals('Work'))).get();
      expect(projectFolders.length, 1);
      expect(workFolders.length, 1);
      expect(workFolders.first.id, 'f1');
      expect(workFolders.first.parentId, projectFolders.first.id);
      expect(workFolders.first.onenoteSectionId, 's1');
      final note = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n1'))).getSingle();
      expect(note.folderId, 'f1');
      final beforeFolders = (await db.select(db.folders).get()).length;
      await engine.run();
      final afterFolders = (await db.select(db.folders).get()).length;
      expect(afterFolders, beforeFolders);
    },
  );

  test('two selected notebooks keep separate folder bindings', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote(
      notebooks: <Map<String, dynamic>>[
        <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
        <String, dynamic>{'id': 'nb2', 'displayName': 'Two'},
      ],
    );
    fake.sectionsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's1', 'displayName': 'Work'},
    ];
    fake.sectionsByParent['nb2'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's2', 'displayName': 'Work'},
    ];
    final nbModule = OneNoteNotebooksModule(db, fake, 'acct@example.com');
    final discovered = await nbModule.discover();
    await nbModule.select(discovered[0].id, selected: true);
    await nbModule.select(discovered[1].id, selected: true);

    final engine = OneNoteEngine(
      db: db,
      client: fake,
      account: 'acct@example.com',
    );
    await engine.run();
    final workFolders = await (db.select(
      db.folders,
    )..where((t) => t.name.equals('Work'))).get();
    expect(workFolders.length, 2);
    expect(
      workFolders
          .where(
            (f) => f.onenoteNotebookId == 'nb1' && f.onenoteSectionId == 's1',
          )
          .length,
      1,
    );
    expect(
      workFolders
          .where(
            (f) => f.onenoteNotebookId == 'nb2' && f.onenoteSectionId == 's2',
          )
          .length,
      1,
    );
    // An unpushed local note in notebook B must never be claimed by A's
    // same-named Work section.
    final folderB = workFolders.firstWhere((f) => f.onenoteNotebookId == 'nb2');
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-cross',
            folderId: Value(folderB.id),
            title: const Value('Local in B'),
            body: const Value('Body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
          ),
        );
    fake.calls.clear();

    final foldersBefore = (await db.select(db.folders).get()).length;
    final sectionsBefore = (await db.select(db.oneNoteSections).get()).length;
    await engine.run();
    final foldersAfter = (await db.select(db.folders).get()).length;
    final sectionsAfter = (await db.select(db.oneNoteSections).get()).length;
    expect(foldersAfter, foldersBefore);
    expect(sectionsAfter, sectionsBefore);
    await engine.run();
    final pagePosts = fake.calls
        .where(
          (c) =>
              c.startsWith('POST /me/onenote/sections/') &&
              c.endsWith('/pages'),
        )
        .toList();
    expect(pagePosts, <String>['POST /me/onenote/sections/s2/pages']);
    final crossNote = await (db.select(
      db.notes,
    )..where((t) => t.id.equals('n-cross'))).getSingle();
    expect(crossNote.microsoftAccount, 'acct@example.com');
    expect(crossNote.onenoteNotebookId, 'nb2');
    expect(crossNote.onenoteSectionId, 's2');
    final workFolders2 = await (db.select(
      db.folders,
    )..where((t) => t.name.equals('Work'))).get();
    expect(
      workFolders2
          .where(
            (f) => f.onenoteNotebookId == 'nb1' && f.onenoteSectionId == 's1',
          )
          .length,
      1,
    );
    expect(
      workFolders2
          .where(
            (f) => f.onenoteNotebookId == 'nb2' && f.onenoteSectionId == 's2',
          )
          .length,
      1,
    );
  });

  test('soft-deleted duplicate does not become canonical', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'f-deleted',
            name: 'S',
            createdAt: 1,
            updatedAt: 1,
            microsoftAccount: const Value('acct@example.com'),
            remoteId: const Value('s1'),
            onenoteSectionId: const Value('s1'),
            deletedAt: const Value(10),
          ),
        );
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'f-active',
            name: 'S',
            createdAt: 2,
            updatedAt: 2,
            microsoftAccount: const Value('acct@example.com'),
            remoteId: const Value('s1'),
            onenoteSectionId: const Value('s1'),
          ),
        );
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n1',
            folderId: const Value('f-active'),
            title: const Value('T'),
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await db
        .into(db.oneNoteNotebooks)
        .insert(
          OneNoteNotebooksCompanion.insert(
            id: 'nb-local',
            account: 'acct@example.com',
            remoteId: 'nb-local',
            displayName: const Value('NB'),
            isSelected: const Value(false),
            isDefault: const Value(false),
            lastSyncedUtc: Value(1),
          ),
        );
    await db
        .into(db.oneNoteSections)
        .insert(
          OneNoteSectionsCompanion.insert(
            id: 'sec-deleted',
            account: 'acct@example.com',
            notebookId: 'nb-local',
            remoteId: 's1',
            displayName: const Value('S'),
            isSectionGroup: const Value(false),
            localFolderId: const Value('f-deleted'),
            lastSyncedUtc: Value(1),
          ),
        );
    final fake = FakeOneNote();
    fake.sectionsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's1', 'displayName': 'S'},
    ];
    final module = OneNoteSectionsModule(db, fake, 'acct@example.com');
    await module.discover('nb1');
    final folders = await (db.select(
      db.folders,
    )..where((t) => t.microsoftAccount.equals('acct@example.com'))).get();
    final canonical = folders.firstWhere((f) => f.id == 'f-active');
    expect(canonical.deletedAt == null, isTrue);
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals('n1'))).getSingle();
    expect(note.folderId, 'f-active');
  });

  test(
    'preserves locally moved mapped folder parent when remote unchanged (root)',
    () async {
      final db = _db();
      addTearDown(db.close);
      final fake = FakeOneNote();
      fake.groupsByParent['nb1'] = <Map<String, dynamic>>[
        <String, dynamic>{'id': 'g1', 'displayName': 'G1'},
      ];
      fake.sectionsByParent['g1'] = <Map<String, dynamic>>[
        <String, dynamic>{'id': 's1', 'displayName': 'S'},
      ];
      final module = OneNoteSectionsModule(db, fake, 'acct@example.com');
      await module.discover('nb1');
      final sFolder0 = (await db.select(db.folders).get()).firstWhere(
        (f) => f.name == 'S',
      );
      // move mapped folder to root locally
      await (db.update(
        db.folders,
      )..where((t) => t.id.equals(sFolder0.id))).write(
        FoldersCompanion(parentId: const Value(null), updatedAt: Value(2)),
      );
      await module.discover('nb1');
      final sFolder1 = (await db.select(db.folders).get()).firstWhere(
        (f) => f.name == 'S',
      );
      expect(sFolder1.parentId == null, isTrue);
    },
  );

  test('preserves locally moved mapped folder parent when remote unchanged (into folder)', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'other',
            name: 'Other',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    final fake = FakeOneNote();
    fake.groupsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 'g1', 'displayName': 'G1'},
    ];
    fake.sectionsByParent['g1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's1', 'displayName': 'S'},
    ];
    final module = OneNoteSectionsModule(db, fake, 'acct@example.com');
    await module.discover('nb1');
    final sFolder0 = (await db.select(db.folders).get()).firstWhere(
      (f) => f.name == 'S',
    );
    await (db.update(db.folders)..where((t) => t.id.equals(sFolder0.id))).write(
      FoldersCompanion(parentId: const Value('other'), updatedAt: Value(2)),
    );
    await module.discover('nb1');
    final sFolder1 = (await db.select(db.folders).get()).firstWhere(
      (f) => f.name == 'S',
    );
    expect(sFolder1.parentId, 'other');
  });

  test(
    'creates nested section group and section for local containers',
    () async {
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
              createdAt: 2,
              updatedAt: 2,
            ),
          );
      final fake = FakeOneNote(
        notebooks: <Map<String, dynamic>>[
          <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
        ],
      );
      final engine = OneNoteEngine(
        db: db,
        client: fake,
        account: 'acct@example.com',
      );
      await engine.run();
      expect(fake.postedGroups, contains('Parent'));
      expect(fake.postedSections, contains('Child'));
    },
  );

  test('local rename pushes PATCH to OneNote', () async {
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
    final fake = FakeOneNote(
      notebooks: <Map<String, dynamic>>[
        <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
      ],
    );
    final engine = OneNoteEngine(
      db: db,
      client: fake,
      account: 'acct@example.com',
    );
    await engine.run();
    await (db.update(db.folders)..where((t) => t.id.equals('f1'))).write(
      FoldersCompanion(name: const Value('Work2'), updatedAt: Value(2)),
    );
    fake.calls.clear();
    await engine.run();
    expect(
      fake.calls.any((c) => c.startsWith('PATCH /me/onenote/sections/')),
      isTrue,
    );
  });

  test('recreate clears note bindings when leaf becomes container', () async {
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
            title: const Value('T'),
            body: const Value('B'),
            createdAt: 1,
            updatedAt: 1,
            microsoftAccount: const Value('acct@example.com'),
            remoteId: const Value('page-old'),
            remoteEtag: const Value('etag-old'),
            onenoteSectionId: const Value('sec-old'),
          ),
        );
    final fake = FakeOneNote(
      notebooks: <Map<String, dynamic>>[
        <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
      ],
    );
    fake.sectionsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 'sec-old', 'displayName': 'Work'},
    ];
    fake.pagesBySection['sec-old'] = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'page-old',
        'title': 'T',
        '@odata.etag': 'etag-old',
      },
    ];
    fake.pageContent['page-old'] = '<p>B</p>';
    final engine = OneNoteEngine(
      db: db,
      client: fake,
      account: 'acct@example.com',
    );
    // Bind the existing folder; then turn it into a container.
    await engine.run();
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'child',
            parentId: const Value('f1'),
            name: 'Child',
            createdAt: 2,
            updatedAt: 2,
          ),
        );
    fake.calls.clear();
    await engine.run();
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals('n1'))).getSingle();
    expect(note.remoteId, 'page-created');
    expect(note.remoteEtag, 'etag-created');
    expect(note.onenoteSectionId, startsWith('sec-Notes'));
    expect(
      fake.calls.any(
        (c) => c == 'POST /me/onenote/notebooks/nb1/sectionGroups',
      ),
      isTrue,
    );
    final deleteIndex = fake.calls.indexOf(
      'DELETE /me/onenote/sections/sec-old',
    );
    final repostIndex = fake.calls.indexOf(
      'POST /me/onenote/sections/sec-Notes/pages',
    );
    expect(deleteIndex, greaterThanOrEqualTo(0));
    expect(repostIndex, greaterThan(deleteIndex));
  });

  test(
    'local move recreates section after POST and deletes old remote node',
    () async {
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
              createdAt: 2,
              updatedAt: 2,
            ),
          );
      final fake = FakeOneNote(
        notebooks: <Map<String, dynamic>>[
          <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
        ],
      );
      final engine = OneNoteEngine(
        db: db,
        client: fake,
        account: 'acct@example.com',
      );
      await engine.run();
      // Move Child to root.
      await (db.update(db.folders)..where((t) => t.id.equals('c'))).write(
        const FoldersCompanion(parentId: Value(null)),
      );
      fake.calls.clear();
      await engine.run();
      final postIndex = fake.calls.indexOf(
        'POST /me/onenote/notebooks/nb1/sections',
      );
      final deleteIndex = fake.calls.indexOf(
        'DELETE /me/onenote/sections/sec-Child',
      );
      expect(postIndex, greaterThanOrEqualTo(0));
      expect(deleteIndex, greaterThan(postIndex));
    },
  );

  test('applies remote parent change for mapped folder', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote();
    fake.groupsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 'g1', 'displayName': 'G1'},
      <String, dynamic>{'id': 'g2', 'displayName': 'G2'},
    ];
    fake.sectionsByParent['g1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's1', 'displayName': 'S'},
    ];
    final module = OneNoteSectionsModule(db, fake, 'acct@example.com');
    await module.discover('nb1');
    // move remote section from g1 to g2
    fake.sectionsByParent['g1'] = <Map<String, dynamic>>[];
    fake.sectionsByParent['g2'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's1', 'displayName': 'S'},
    ];
    await module.discover('nb1');
    final folders = await db.select(db.folders).get();
    final sFolder = folders.firstWhere((f) => f.name == 'S');
    final g2Folder = folders.firstWhere((f) => f.name == 'G2');
    expect(sFolder.parentId, g2Folder.id);
  });

  test('move mapped section with synced note recreates and reuploads (into folder)', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'pA',
            name: 'ParentA',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'pB',
            name: 'ParentB',
            createdAt: 2,
            updatedAt: 2,
          ),
        );
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'child',
            parentId: const Value('pA'),
            name: 'Child',
            createdAt: 3,
            updatedAt: 3,
          ),
        );
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n1',
            folderId: const Value('child'),
            title: const Value('T'),
            body: const Value('B'),
            createdAt: 1,
            updatedAt: 1,
            microsoftAccount: const Value('acct@example.com'),
            dirty: const Value(true),
          ),
        );
    final fake = FakeOneNote(
      notebooks: <Map<String, dynamic>>[
        <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
      ],
      statefulRemote: true,
    );
    final engine = OneNoteEngine(
      db: db,
      client: fake,
      account: 'acct@example.com',
    );
    await engine.run();
    final oldSectionId = (await (db.select(
      db.folders,
    )..where((t) => t.id.equals('child'))).getSingle()).onenoteSectionId!;
    expect((await db.select(db.notes).get()).length, 1);
    await (db.update(db.folders)..where((t) => t.id.equals('child'))).write(
      const FoldersCompanion(parentId: Value('pB'), updatedAt: Value(4)),
    );
    fake.calls.clear();
    await engine.run();
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals('n1'))).getSingle();
    final childFolder = await (db.select(
      db.folders,
    )..where((t) => t.id.equals('child'))).getSingle();
    expect((await db.select(db.notes).get()).length, 1);
    expect(
      (await (db.select(
        db.folders,
      )..where((t) => t.name.equals('Child'))).get()).length,
      1,
    );
    expect(
      (await (db.select(
        db.folders,
      )..where((t) => t.name.equals('ParentA'))).get()).length,
      1,
    );
    expect(
      (await (db.select(
        db.folders,
      )..where((t) => t.name.equals('ParentB'))).get()).length,
      1,
    );
    expect(note.remoteId, isNot('page-created'));
    expect(note.onenoteSectionId, childFolder.onenoteSectionId);
    expect(fake.calls, contains('DELETE /me/onenote/sections/$oldSectionId'));
    expect(
      fake.calls.any(
        (c) =>
            c.startsWith('POST /me/onenote/sections/') && c.endsWith('/pages'),
      ),
      isTrue,
    );
    fake.calls.clear();
    final notesBefore = (await db.select(db.notes).get()).length;
    final childFoldersBefore = (await (db.select(
      db.folders,
    )..where((t) => t.name.equals('Child'))).get()).length;
    await engine.run();
    expect(
      fake.calls.where((c) => c.startsWith('POST ') && c.endsWith('/pages')),
      isEmpty,
    );
    expect(fake.calls.where((c) => c.startsWith('DELETE ')), isEmpty);
    expect((await db.select(db.notes).get()).length, notesBefore);
    expect(
      (await (db.select(
        db.folders,
      )..where((t) => t.name.equals('Child'))).get()).length,
      childFoldersBefore,
    );
  });

  test(
    'move mapped section with synced note recreates and reuploads (to root)',
    () async {
      final db = _db();
      addTearDown(db.close);
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: 'pA',
              name: 'ParentA',
              createdAt: 1,
              updatedAt: 1,
            ),
          );
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: 'child',
              parentId: const Value('pA'),
              name: 'Child',
              createdAt: 3,
              updatedAt: 3,
            ),
          );
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              id: 'n1',
              folderId: const Value('child'),
              title: const Value('T'),
              body: const Value('B'),
              createdAt: 1,
              updatedAt: 1,
              microsoftAccount: const Value('acct@example.com'),
              dirty: const Value(true),
            ),
          );
      final fake = FakeOneNote(
        notebooks: <Map<String, dynamic>>[
          <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
        ],
        statefulRemote: true,
      );
      final engine = OneNoteEngine(
        db: db,
        client: fake,
        account: 'acct@example.com',
      );
      await engine.run();
      final oldSectionId = (await (db.select(
        db.folders,
      )..where((t) => t.id.equals('child'))).getSingle()).onenoteSectionId!;
      await (db.update(db.folders)..where((t) => t.id.equals('child'))).write(
        const FoldersCompanion(parentId: Value(null), updatedAt: Value(4)),
      );
      fake.calls.clear();
      await engine.run();
      final note = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n1'))).getSingle();
      final childFolder = await (db.select(
        db.folders,
      )..where((t) => t.id.equals('child'))).getSingle();
      expect((await db.select(db.notes).get()).length, 1);
      expect(note.onenoteSectionId, childFolder.onenoteSectionId);
      expect(fake.calls, contains('DELETE /me/onenote/sections/$oldSectionId'));
      expect(
        fake.calls.any(
          (c) =>
              c.startsWith('POST /me/onenote/sections/') &&
              c.endsWith('/pages'),
        ),
        isTrue,
      );
      fake.calls.clear();
      await engine.run();
      expect(
        fake.calls.where((c) => c.startsWith('POST ') && c.endsWith('/pages')),
        isEmpty,
      );
      expect(fake.calls.where((c) => c.startsWith('DELETE ')), isEmpty);
    },
  );

  test(
    'remote-only page in old section is pulled once and recreated on move',
    () async {
      final db = _db();
      addTearDown(db.close);
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: 'pA',
              name: 'ParentA',
              createdAt: 1,
              updatedAt: 1,
            ),
          );
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: 'pB',
              name: 'ParentB',
              createdAt: 2,
              updatedAt: 2,
            ),
          );
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: 'child',
              parentId: const Value('pA'),
              name: 'Child',
              createdAt: 3,
              updatedAt: 3,
            ),
          );
      final fake = FakeOneNote(
        notebooks: <Map<String, dynamic>>[
          <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
        ],
        statefulRemote: true,
      );
      final engine = OneNoteEngine(
        db: db,
        client: fake,
        account: 'acct@example.com',
      );
      await engine.run();
      final oldSectionId = (await (db.select(
        db.folders,
      )..where((t) => t.id.equals('child'))).getSingle()).onenoteSectionId!;
      fake.pagesBySection[oldSectionId] = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'page-remote-old',
          'title': 'Remote',
          '@odata.etag': 'etag-remote',
        },
      ];
      fake.pageContent['page-remote-old'] = '<p>Remote</p>';
      await (db.update(db.folders)..where((t) => t.id.equals('child'))).write(
        const FoldersCompanion(parentId: Value('pB'), updatedAt: Value(4)),
      );
      fake.calls.clear();
      await engine.run();
      expect((await db.select(db.notes).get()).length, 1);
      final note = (await db.select(db.notes).get()).first;
      expect(note.remoteId, isNot('page-remote-old'));
      expect(fake.calls, contains('DELETE /me/onenote/sections/$oldSectionId'));
      expect(
        fake.calls.any(
          (c) =>
              c.startsWith('POST /me/onenote/sections/') &&
              c.endsWith('/pages'),
        ),
        isTrue,
      );
      fake.calls.clear();
      await engine.run();
      expect(
        fake.calls.where((c) => c.startsWith('POST ') && c.endsWith('/pages')),
        isEmpty,
      );
      expect(fake.calls.where((c) => c.startsWith('DELETE ')), isEmpty);
      expect((await db.select(db.notes).get()).length, 1);
    },
  );

  test('leaf becomes container keeps exactly one note and reuploads', () async {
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
            title: const Value('T'),
            body: const Value('B'),
            createdAt: 1,
            updatedAt: 1,
            microsoftAccount: const Value('acct@example.com'),
            remoteId: const Value('page-old'),
            remoteEtag: const Value('etag-old'),
            onenoteSectionId: const Value('sec-old'),
          ),
        );
    final fake = FakeOneNote(
      notebooks: <Map<String, dynamic>>[
        <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
      ],
      statefulRemote: true,
    );
    fake.sectionsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 'sec-old', 'displayName': 'Work'},
    ];
    fake.pagesBySection['sec-old'] = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'page-old',
        'title': 'T',
        '@odata.etag': 'etag-old',
      },
    ];
    fake.pageContent['page-old'] = '<p>B</p>';
    final engine = OneNoteEngine(
      db: db,
      client: fake,
      account: 'acct@example.com',
    );
    await engine.run();
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'child',
            parentId: const Value('f1'),
            name: 'Child',
            createdAt: 2,
            updatedAt: 2,
          ),
        );
    fake.calls.clear();
    await engine.run();
    expect((await db.select(db.notes).get()).length, 1);
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals('n1'))).getSingle();
    expect(note.remoteId, isNot('page-old'));
    expect(note.onenoteSectionId, startsWith('sec-Notes'));
    expect(fake.calls, contains('DELETE /me/onenote/sections/sec-old'));
    expect(
      fake.calls.any(
        (c) =>
            c.startsWith('POST /me/onenote/sections/') && c.endsWith('/pages'),
      ),
      isTrue,
    );
  });

  test('local rename of section patches and survives resync', () async {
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
    final fake = FakeOneNote(
      notebooks: <Map<String, dynamic>>[
        <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
      ],
      statefulRemote: true,
    );
    final engine = OneNoteEngine(
      db: db,
      client: fake,
      account: 'acct@example.com',
    );
    await engine.run();
    final oldSectionId = (await (db.select(
      db.folders,
    )..where((t) => t.id.equals('f1'))).getSingle()).onenoteSectionId!;
    await (db.update(db.folders)..where((t) => t.id.equals('f1'))).write(
      FoldersCompanion(name: const Value('Work2'), updatedAt: Value(2)),
    );
    fake.calls.clear();
    fake.patchRequests.clear();
    await engine.run();
    expect(
      fake.patchRequests.any(
        (r) => r['path']!.contains('/sections/') && r['displayName'] == 'Work2',
      ),
      isTrue,
    );
    expect(fake.calls, contains('PATCH /me/onenote/sections/$oldSectionId'));
    final section = (await db.select(db.oneNoteSections).get()).firstWhere(
      (r) => r.remoteId == oldSectionId,
    );
    final folder = await (db.select(
      db.folders,
    )..where((t) => t.id.equals('f1'))).getSingle();
    expect(section.etag, 'etag-updated');
    expect(folder.remoteEtag, 'etag-updated');
    fake.calls.clear();
    fake.patchRequests.clear();
    await engine.run();
    expect(fake.patchRequests, isEmpty);
    expect(fake.calls.where((c) => c.startsWith('PATCH ')), isEmpty);
  });

  test('local rename of section group patches and survives resync', () async {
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
            createdAt: 2,
            updatedAt: 2,
          ),
        );
    final fake = FakeOneNote(
      notebooks: <Map<String, dynamic>>[
        <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
      ],
      statefulRemote: true,
    );
    final engine = OneNoteEngine(
      db: db,
      client: fake,
      account: 'acct@example.com',
    );
    await engine.run();
    final oldGroupId = (await (db.select(
      db.folders,
    )..where((t) => t.id.equals('p'))).getSingle()).onenoteSectionId!;
    await (db.update(db.folders)..where((t) => t.id.equals('p'))).write(
      FoldersCompanion(name: const Value('Parent2'), updatedAt: Value(2)),
    );
    fake.calls.clear();
    fake.patchRequests.clear();
    await engine.run();
    expect(
      fake.patchRequests.any(
        (r) =>
            r['path']!.contains('/sectionGroups/') &&
            r['displayName'] == 'Parent2',
      ),
      isTrue,
    );
    expect(fake.calls, contains('PATCH /me/onenote/sectionGroups/$oldGroupId'));
    final section = (await db.select(db.oneNoteSections).get()).firstWhere(
      (r) => r.remoteId == oldGroupId,
    );
    final folder = await (db.select(
      db.folders,
    )..where((t) => t.id.equals('p'))).getSingle();
    expect(section.etag, 'etag-updated');
    expect(folder.remoteEtag, 'etag-updated');
    fake.calls.clear();
    fake.patchRequests.clear();
    await engine.run();
    expect(fake.patchRequests, isEmpty);
  });

  test('remote rename with unchanged local applies locally', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeOneNote(
      notebooks: <Map<String, dynamic>>[
        <String, dynamic>{'id': 'nb1', 'displayName': 'One'},
      ],
      statefulRemote: true,
    );
    fake.sectionsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's1', 'displayName': 'OldName'},
    ];
    final engine = OneNoteEngine(
      db: db,
      client: fake,
      account: 'acct@example.com',
    );
    await engine.run();
    fake.sectionsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 's1',
        'displayName': 'NewName',
        '@odata.etag': 'etag-remote',
      },
    ];
    fake.calls.clear();
    fake.patchRequests.clear();
    await engine.run();
    final folder = (await (db.select(
      db.folders,
    )..where((t) => t.name.equals('NewName'))).get()).single;
    expect(folder.onenoteSectionId, 's1');
    expect(fake.patchRequests, isEmpty);
  });

  test('D65 legacy flat adoption creates no duplicate folders', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'a',
            name: 'A',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'b',
            parentId: const Value('a'),
            name: 'B',
            createdAt: 2,
            updatedAt: 2,
          ),
        );
    final fake = FakeOneNote();
    fake.sectionsByParent['nb1'] = <Map<String, dynamic>>[
      <String, dynamic>{'id': 's-flat', 'displayName': 'A - B'},
    ];
    final module = OneNoteSectionsModule(db, fake, 'acct@example.com');
    await module.discover('nb1');
    expect(
      (await (db.select(
        db.folders,
      )..where((t) => t.name.equals('A - B'))).get()).length,
      0,
    );
    expect(
      (await (db.select(
        db.folders,
      )..where((t) => t.name.equals('A'))).get()).length,
      1,
    );
    expect(
      (await (db.select(
        db.folders,
      )..where((t) => t.name.equals('B'))).get()).length,
      1,
    );
    final b = (await (db.select(
      db.folders,
    )..where((t) => t.name.equals('B'))).get()).single;
    expect(b.remoteId, 's-flat');
    await module.discover('nb1');
    expect(
      (await (db.select(
        db.folders,
      )..where((t) => t.name.equals('A - B'))).get()).length,
      0,
    );
    expect(
      (await (db.select(
        db.folders,
      )..where((t) => t.name.equals('A'))).get()).length,
      1,
    );
    expect(
      (await (db.select(
        db.folders,
      )..where((t) => t.name.equals('B'))).get()).length,
      1,
    );
  });
}
