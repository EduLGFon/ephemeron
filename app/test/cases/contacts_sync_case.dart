import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/contacts_repository.dart';
import 'package:ephemeron/features/sync/data/contacts_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/test_fixtures.dart';

class FakeGooglePeopleClient implements GooglePeopleClient {
  final List<String> calls = [];
  final List<GooglePeoplePage> pages;
  int index = 0;
  bool throwGoneOnce = false;
  Object? throwError;

  FakeGooglePeopleClient(this.pages);

  @override
  Future<GooglePeoplePage> listConnections({
    String? pageToken,
    String? syncToken,
  }) async {
    calls.add(
      'GET connections pageToken=${pageToken ?? ''} syncToken=${syncToken ?? ''}',
    );
    if (throwError != null) {
      final e = throwError!;
      throwError = null;
      // ignore: only_throw_errors
      throw e;
    }
    if (throwGoneOnce) {
      throwGoneOnce = false;
      throw ContactsSyncException(410, 'google_people_error');
    }
    if (index >= pages.length) {
      return const GooglePeoplePage(connections: <Map<String, dynamic>>[]);
    }
    return pages[index++];
  }
}

class FakeMicrosoftContactsClient implements MicrosoftContactsClient {
  final List<String> calls = [];
  final List<MicrosoftContactsPage> pages;
  int index = 0;
  bool throwGoneOnce = false;

  FakeMicrosoftContactsClient(this.pages);

  @override
  Future<MicrosoftContactsPage> listContacts({String? url}) async {
    calls.add('GET contacts url=${url ?? ''}');
    if (throwGoneOnce) {
      throwGoneOnce = false;
      throw ContactsSyncException(410, 'microsoft_contacts_error');
    }
    if (index >= pages.length) {
      return const MicrosoftContactsPage(contacts: <Map<String, dynamic>>[]);
    }
    return pages[index++];
  }
}

void main() {
  late AppDatabase db;
  late ContactsRepository repo;
  late ContactsSyncEngine engine;

  setUpAll(() {
    db = newTestDb();
  });

  setUp(() async {
    await resetTestDb(db);
    repo = ContactsRepository(db);
    engine = ContactsSyncEngine(db, repository: repo);
  });

  tearDownAll(() async {
    await db.close();
  });

  test(
    'google import: pagination + upsert idempotent + no duplicates',
    () async {
      final fake = FakeGooglePeopleClient([
        const GooglePeoplePage(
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
          nextPageToken: 'p2',
        ),
        const GooglePeoplePage(
          connections: [
            {
              'resourceName': 'people/c2',
              'names': [
                {'displayName': 'Bob B'},
              ],
              'emailAddresses': [
                {'value': 'bob@example.com'},
              ],
            },
          ],
          nextSyncToken: 'sync-1',
        ),
      ]);

      final r1 = await engine.importGoogle(
        account: 'a@example.com',
        client: fake,
      );
      expect(r1.source, 'google');
      expect(r1.imported, 2);
      expect(r1.pages, 2);
      expect(r1.fullResync, true);

      final rows = await repo.listAll(
        source: 'google',
        account: 'a@example.com',
      );
      expect(rows.length, 2);
      final alice = rows.firstWhere((c) => c.remoteId == 'people/c1');
      expect(alice.name, 'Alice A');
      expect(alice.email, 'alice@example.com');
      expect(alice.company, 'Acme');
      expect(alice.deletedAt, isNull);
      expect(alice.phonesJson, isNotNull);
      expect(alice.phonesJson, contains('+15550001'));

      // Re-import same data: no duplicates, idempotent.
      final fake2 = FakeGooglePeopleClient([
        const GooglePeoplePage(
          connections: [
            {
              'resourceName': 'people/c1',
              'names': [
                {'displayName': 'Alice Updated'},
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
            {
              'resourceName': 'people/c2',
              'names': [
                {'displayName': 'Bob B'},
              ],
              'emailAddresses': [
                {'value': 'bob@example.com'},
              ],
            },
          ],
          nextSyncToken: 'sync-2',
        ),
      ]);
      final r2 = await engine.importGoogle(
        account: 'a@example.com',
        client: fake2,
      );
      expect(r2.imported, 2);
      final rows2 = await repo.listAll(
        source: 'google',
        account: 'a@example.com',
      );
      expect(rows2.length, 2);
      final alice2 = rows2.firstWhere((c) => c.remoteId == 'people/c1');
      expect(alice2.name, 'Alice Updated');
      expect(alice2.id, alice.id, reason: 'same local row id preserved');

      // Read-only guarantee: only listConnections calls recorded.
      expect(fake.calls, everyElement(startsWith('GET connections')));
      expect(fake2.calls, everyElement(startsWith('GET connections')));
      expect(fake.calls.join('\n'), isNot(contains('POST')));
      expect(fake.calls.join('\n'), isNot(contains('PATCH')));
      expect(fake.calls.join('\n'), isNot(contains('DELETE')));
    },
  );

  test('google full resync soft-deletes removed contact', () async {
    final fake1 = FakeGooglePeopleClient([
      const GooglePeoplePage(
        connections: [
          {
            'resourceName': 'people/c1',
            'names': [
              {'displayName': 'Alice'},
            ],
          },
          {
            'resourceName': 'people/c2',
            'names': [
              {'displayName': 'Bob'},
            ],
          },
        ],
        nextSyncToken: 'sync-1',
      ),
    ]);
    await engine.importGoogle(account: 'a@example.com', client: fake1);

    // Force a full resync (sync token cleared) that omits c2.
    await (db.delete(db.syncState)..where(
          (s) => s.key.equals('contacts:google:a@example.com:syncToken'),
        ))
        .go();
    final fake2 = FakeGooglePeopleClient([
      const GooglePeoplePage(
        connections: [
          {
            'resourceName': 'people/c1',
            'names': [
              {'displayName': 'Alice'},
            ],
          },
        ],
        nextSyncToken: 'sync-2',
      ),
    ]);
    final r = await engine.importGoogle(
      account: 'a@example.com',
      client: fake2,
    );
    expect(r.fullResync, true);
    expect(r.deleted, 1);

    final live = await repo.listAll(source: 'google', account: 'a@example.com');
    expect(live.map((c) => c.remoteId), ['people/c1']);

    final all = await (db.select(db.contacts)).get();
    final bob = all.firstWhere((c) => c.remoteId == 'people/c2');
    expect(bob.deletedAt, isNotNull);
  });

  test(
    'microsoft import: pagination + upsert idempotent + delta removal',
    () async {
      final fake = FakeMicrosoftContactsClient([
        const MicrosoftContactsPage(
          contacts: [
            {
              'id': 'm1',
              'displayName': 'Marta M',
              'emailAddresses': [
                {'address': 'marta@example.com', 'name': 'Marta M'},
              ],
              'businessPhones': ['+48111'],
              'mobilePhone': '+48222',
              'companyName': 'Contoso',
            },
          ],
          nextLink: 'https://graph.microsoft.com/v1.0/me/contacts/delta?\$skiptoken=abc',
        ),
        const MicrosoftContactsPage(
          contacts: [
            {
              'id': 'm2',
              'displayName': 'Marek K',
              'emailAddresses': [
                {'address': 'marek@example.com', 'name': 'Marek K'},
              ],
            },
          ],
          deltaLink: 'https://graph.microsoft.com/v1.0/me/contacts/delta?\$deltatoken=delta1',
        ),
      ]);

      final r1 = await engine.importMicrosoft(
        account: 'ms@example.com',
        client: fake,
      );
      expect(r1.source, 'microsoft');
      expect(r1.imported, 2);
      expect(r1.pages, 2);
      expect(r1.fullResync, true);

      final rows = await repo.listAll(
        source: 'microsoft',
        account: 'ms@example.com',
      );
      expect(rows.length, 2);
      final marta = rows.firstWhere((c) => c.remoteId == 'm1');
      expect(marta.name, 'Marta M');
      expect(marta.email, 'marta@example.com');
      expect(marta.company, 'Contoso');
      expect(marta.phonesJson, contains('+48222'));
      expect(marta.phonesJson, contains('+48111'));

      // Idempotent re-import.
      final fake2 = FakeMicrosoftContactsClient([
        const MicrosoftContactsPage(
          contacts: [
            {
              'id': 'm1',
              'displayName': 'Marta Updated',
              'emailAddresses': [
                {'address': 'marta@example.com', 'name': 'Marta Updated'},
              ],
              'businessPhones': ['+48111'],
              'mobilePhone': '+48222',
              'companyName': 'Contoso',
            },
            {
              'id': 'm2',
              'displayName': 'Marek K',
              'emailAddresses': [
                {'address': 'marek@example.com', 'name': 'Marek K'},
              ],
            },
          ],
          deltaLink: 'https://graph.microsoft.com/v1.0/me/contacts/delta?\$deltatoken=delta2',
        ),
      ]);
      final r2 = await engine.importMicrosoft(
        account: 'ms@example.com',
        client: fake2,
      );
      expect(r2.imported, 2);
      final rows2 = await repo.listAll(
        source: 'microsoft',
        account: 'ms@example.com',
      );
      expect(rows2.length, 2);
      final marta2 = rows2.firstWhere((c) => c.remoteId == 'm1');
      expect(marta2.id, marta.id);
      expect(marta2.name, 'Marta Updated');

      // Delta removal.
      final fake3 = FakeMicrosoftContactsClient([
        const MicrosoftContactsPage(
          contacts: [
            {
              'id': 'm2',
              '@removed': {'reason': 'deleted'},
            },
          ],
          deltaLink: 'https://graph.microsoft.com/v1.0/me/contacts/delta?\$deltatoken=delta3',
        ),
      ]);
      final r3 = await engine.importMicrosoft(
        account: 'ms@example.com',
        client: fake3,
      );
      expect(r3.fullResync, false);
      final live = await repo.listAll(
        source: 'microsoft',
        account: 'ms@example.com',
      );
      expect(live.map((c) => c.remoteId), ['m1']);
      final all = await (db.select(db.contacts)).get();
      final removed = all.firstWhere((c) => c.remoteId == 'm2');
      expect(removed.deletedAt, isNotNull);

      // Read-only guarantee.
      expect(fake.calls, everyElement(startsWith('GET contacts')));
      expect(fake.calls.join('\n'), isNot(contains('POST')));
      expect(fake.calls.join('\n'), isNot(contains('PATCH')));
      expect(fake.calls.join('\n'), isNot(contains('DELETE')));
    },
  );

  test('PII absent from thrown errors and no PII in toString', () async {
    const piiName = 'Secret Person';
    const piiEmail = 'secret.person@example.com';
    const piiPhone = '+19995550123';

    final googleHttp = HttpGooglePeopleClient(
      accessToken: () async => 'token',
      httpClient: MockClient((req) async {
        return http.Response(
          jsonEncode({
            'error': {'message': 'boom $piiName $piiEmail $piiPhone'},
          }),
          500,
        );
      }),
      retryDelay: (_) async {},
    );

    Object? caught;
    try {
      await googleHttp.listConnections();
    } catch (e) {
      caught = e;
    }
    expect(caught, isA<ContactsSyncException>());
    final gErr = caught as ContactsSyncException;
    final gText = '${gErr.toString()} ${gErr.code}';
    expect(gText, isNot(contains(piiName)));
    expect(gText, isNot(contains(piiEmail)));
    expect(gText, isNot(contains(piiPhone)));

    final msHttp = HttpMicrosoftContactsClient(
      accessToken: () async => 'token',
      httpClient: MockClient((req) async {
        return http.Response(
          jsonEncode({
            'error': {'message': 'bad $piiName $piiEmail $piiPhone'},
          }),
          500,
        );
      }),
      retryDelay: (_) async {},
    );

    Object? caughtMs;
    try {
      await msHttp.listContacts();
    } catch (e) {
      caughtMs = e;
    }
    expect(caughtMs, isA<ContactsSyncException>());
    final mErr = caughtMs as ContactsSyncException;
    final mText = '${mErr.toString()} ${mErr.code}';
    expect(mText, isNot(contains(piiName)));
    expect(mText, isNot(contains(piiEmail)));
    expect(mText, isNot(contains(piiPhone)));
  });

  test('HTTP clients issue GET only (read-only guarantee)', () async {
    final methods = <String>[];
    final googleHttp = HttpGooglePeopleClient(
      accessToken: () async => 'token',
      httpClient: MockClient((req) async {
        methods.add(req.method);
        return http.Response(
          jsonEncode({'connections': <Object>[], 'nextSyncToken': 't1'}),
          200,
        );
      }),
      retryDelay: (_) async {},
    );
    await googleHttp.listConnections();
    expect(methods, everyElement(equals('GET')));

    final methodsMs = <String>[];
    final msHttp = HttpMicrosoftContactsClient(
      accessToken: () async => 'token',
      httpClient: MockClient((req) async {
        methodsMs.add(req.method);
        return http.Response(
          jsonEncode({
            'value': <Object>[],
            '@odata.deltaLink':
                'https://graph.microsoft.com/v1.0/me/contacts/delta?d=1',
          }),
          200,
        );
      }),
      retryDelay: (_) async {},
    );
    await msHttp.listContacts();
    expect(methodsMs, everyElement(equals('GET')));
  });

  test('cap hit fails safely: no deletions, no token advance', () async {
    // Pre-existing contact that would be wrongly deleted by a partial full resync.
    await repo.upsert(
      'a@example.com',
      'google',
      const ContactUpsert(remoteId: 'people/keep', name: 'Keep Me'),
    );
    await db
        .into(db.syncState)
        .insertOnConflictUpdate(
          SyncStateCompanion.insert(
            key: 'contacts:google:a@example.com:syncToken',
            value: const Value('old-token'),
          ),
        );

    final fake = FakeGooglePeopleClient([
      const GooglePeoplePage(
        connections: [
          {
            'resourceName': 'people/c1',
            'names': [
              {'displayName': 'Alice'},
            ],
          },
        ],
        nextPageToken: 'page-2',
      ),
      const GooglePeoplePage(
        connections: [
          {
            'resourceName': 'people/c2',
            'names': [
              {'displayName': 'Bob'},
            ],
          },
        ],
        nextSyncToken: 'new-token',
      ),
    ]);

    final capped = ContactsSyncEngine(db, repository: repo, maxPages: 1);
    await expectLater(
      () => capped.importGoogle(account: 'a@example.com', client: fake),
      throwsA(isA<ContactsSyncIncompleteException>()),
    );

    final rows = await repo.listAll(source: 'google', account: 'a@example.com');
    expect(
      rows.map((c) => c.remoteId),
      contains('people/keep'),
      reason: 'must not soft-delete missing rows on capped/incomplete import',
    );
    final keep = rows.firstWhere((c) => c.remoteId == 'people/keep');
    expect(keep.deletedAt, isNull);

    final tokenRow =
        await (db.select(db.syncState)..where(
              (s) => s.key.equals('contacts:google:a@example.com:syncToken'),
            ))
            .getSingleOrNull();
    expect(tokenRow?.value, 'old-token', reason: 'must not advance token');
  });
}
