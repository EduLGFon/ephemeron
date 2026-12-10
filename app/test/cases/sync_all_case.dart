import 'dart:io';

import 'package:ephemeron/core/config/safe_storage.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/auth/application/auth_providers.dart';
import 'package:ephemeron/features/auth/data/google_auth.dart';
import 'package:ephemeron/features/auth/data/microsoft_auth.dart';
import 'package:ephemeron/features/settings/data/backup_service.dart';
import 'package:ephemeron/features/settings/data/backup_service/file_store_io.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/sync/application/sync_providers.dart';
import 'package:ephemeron/features/sync/application/sync_providers/cloud_startup_lib.dart';
import 'package:ephemeron/features/sync/data/background_sync.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/sync_engine.dart';
import 'package:ephemeron/features/sync/data/sync_lease.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

class _FakeSyncStatusNotifier extends SyncStatusNotifier {
  _FakeSyncStatusNotifier(this._status);
  final SyncStatus _status;

  @override
  SyncStatus build() => _status;
}

class _FakeTickGoogleAuth extends GoogleAuth {
  @override
  List<String> get accounts => const <String>['g@example.com'];

  @override
  String? get email => 'g@example.com';

  @override
  Future<String?> restore() async => 'g@example.com';

  @override
  Future<String?> accessTokenFor(String account) async => 'google-token';
}

class _FakeTickMicrosoftAuth extends MicrosoftAuth {
  @override
  List<String> get accounts => const <String>['ms@example.com'];

  @override
  String? get activeEmail => 'ms@example.com';

  @override
  Future<String?> restore() async => 'ms@example.com';

  @override
  Future<String?> accessTokenFor(String account) async => 'ms-token';

  @override
  Future<void> setActiveAccount(String email) async {}
}

class _RecordingSyncNotifier extends SyncStatusNotifier {
  bool? lastIncludeGoogle;

  @override
  Future<void> syncNow({bool includeGoogle = true}) async {
    lastIncludeGoogle = includeGoogle;
  }
}

class _FakeHeadlessMicrosoftAuth extends MicrosoftAuth {
  int restoreCalls = 0;
  final List<String> activeSet = <String>[];

  @override
  List<String> get accounts => const <String>['a@example.com', 'b@example.com'];

  @override
  Future<String?> restore() async {
    restoreCalls++;
    return 'a@example.com';
  }

  @override
  Future<void> setActiveAccount(String email) async {
    activeSet.add(email);
  }

  @override
  Future<String?> accessTokenFor(String account) async => 'tok-$account';
}

class _AccountFakeGraphClient implements MicrosoftGraphClient {
  _AccountFakeGraphClient(this.account, this.tokenFn, {this.fail = false});

  final String account;
  final Future<String?> Function() tokenFn;
  final bool fail;
  final List<String> calls = <String>[];
  String? seenToken;

  Future<void> _useToken(String call) async {
    calls.add(call);
    seenToken = await tokenFn();
    if (fail) throw StateError('graph boom for $account');
  }

  @override
  Future<MsIdentity> getMe() async {
    await _useToken('getMe');
    return const MsIdentity(id: 'u');
  }

  @override
  Future<List<MsCalendar>> listCalendars() async {
    await _useToken('listCalendars');
    return const <MsCalendar>[];
  }

  @override
  Future<List<MsEvent>> calendarView(
    DateTime startUtc,
    DateTime endUtc, {
    String? calendarId,
  }) async {
    await _useToken('calendarView');
    return const <MsEvent>[];
  }

  @override
  Future<List<MsTodoList>> listTodoLists() async {
    await _useToken('listTodoLists');
    return const <MsTodoList>[];
  }

  @override
  Future<List<MsTodoTask>> listTodoTasks(String listId) async {
    await _useToken('listTodoTasks');
    return const <MsTodoTask>[];
  }
}

class _FakeSecureStore extends FlutterSecureStorage {
  final Map<String, String> values = <String, String>{};
  final List<String> deletes = <String>[];

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    deletes.add(key);
    values.remove(key);
  }
}

late AppDatabase db;

void main() {
  setUpAll(() async {
    db = newTestDb();
  });
  tearDownAll(() async {});
  setUp(() async {
    await resetTestDb(db);
  });
  test('combinedSyncStatusProvider mirrors the provider sync status', () {
    SyncStatus check(SyncStatus status) {
      final container = ProviderContainer(
        overrides: [
          syncStatusProvider.overrideWith(
            () => _FakeSyncStatusNotifier(status),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container.read(combinedSyncStatusProvider);
    }

    expect(check(SyncStatus.syncing), SyncStatus.syncing);
    expect(check(SyncStatus.error), SyncStatus.error);
    expect(check(SyncStatus.synced), SyncStatus.synced);
    expect(check(SyncStatus.offline), SyncStatus.offline);
  });

  test('microsoftFailureKind classifies escaped Graph failures', () {
    SyncErrorKind kind(int status) =>
        microsoftFailureKind(MicrosoftGraphException(status, 'boom'));

    expect(kind(401), SyncErrorKind.auth);
    expect(kind(403), SyncErrorKind.auth);
    expect(kind(429), SyncErrorKind.rateLimited);
    expect(kind(500), SyncErrorKind.server);
    expect(kind(503), SyncErrorKind.server);
    expect(kind(400), SyncErrorKind.unknown);
    expect(kind(404), SyncErrorKind.unknown);
    expect(kind(0), SyncErrorKind.unknown);
    expect(microsoftFailureKind(StateError('boom')), SyncErrorKind.unknown);
  });

  test(
    'microsoft tick leaves Google untouched when Google is manual',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'sync.intervalMin': 0,
        'sync.microsoftIntervalMin': 15,
      });
      final tickDb = newTestDb();
      addTearDown(tickDb.close);
      final tmp = await Directory.systemTemp.createTemp('ephem-ms-tick-');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      _RecordingSyncNotifier? sync;
      final container = ProviderContainer(
        overrides: [
          googleAuthProvider.overrideWithValue(_FakeTickGoogleAuth()),
          microsoftAuthProvider.overrideWithValue(_FakeTickMicrosoftAuth()),
          syncStatusProvider.overrideWith(() {
            sync = _RecordingSyncNotifier();
            return sync!;
          }),
          appDatabaseProvider.overrideWithValue(tickDb),
          backupServiceProvider.overrideWithValue(
            BackupService(
              tickDb,
              fileStore: NativeBackupFileStore(directory: tmp),
            ),
          ),
          startupCloudUploaderProvider.overrideWithValue((_) async {}),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(googleReconsentAccountsProvider), isEmpty);
      await container.read(microsoftAutoSyncServiceProvider).debugTick();

      // The tick must scope the shared sync to Microsoft only; Google
      // reconsent state is untouched even though a Google account exists.
      expect(sync?.lastIncludeGoogle, isFalse);
      expect(container.read(googleReconsentAccountsProvider), isEmpty);
    },
  );

  test('legacy backend tokens are deleted by the one-time migration', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final fake = _FakeSecureStore()
      ..values['backend.accessToken'] = 'legacy-at'
      ..values['backend.refreshToken'] = 'legacy-rt'
      ..values['google.accounts'] = 'a@example.com';
    final store = SafeSecureStorage(storage: fake);

    await store.clearLegacyBackendTokens();

    expect(fake.values.containsKey('backend.accessToken'), isFalse);
    expect(fake.values.containsKey('backend.refreshToken'), isFalse);
    expect(fake.deletes, contains('backend.accessToken'));
    expect(fake.deletes, contains('backend.refreshToken'));
    // Unrelated keys survive the migration.
    expect(fake.values['google.accounts'], 'a@example.com');
    // Idempotent when the keys are already gone.
    await store.clearLegacyBackendTokens();
    expect(fake.values['google.accounts'], 'a@example.com');
  });

  test('headless Microsoft sync wires per-account credentials and isolates failures', () async {
    final headlessDb = newTestDb();
    addTearDown(headlessDb.close);
    final auth = _FakeHeadlessMicrosoftAuth();
    final clients = <String, _AccountFakeGraphClient>{};

    await syncMicrosoftCalendarAndTasksHeadless(
      headlessDb,
      auth: auth,
      clientFactory: (tokenFn, account) {
        final client = _AccountFakeGraphClient(
          account,
          tokenFn,
          fail: account == 'b@example.com',
        );
        clients[account] = client;
        return client;
      },
    );

    // Restore ran once and every account became active in order.
    expect(auth.restoreCalls, 1);
    expect(auth.activeSet, ['a@example.com', 'b@example.com']);
    // Each account got its own client closing over its own token.
    expect(clients.keys, containsAll(['a@example.com', 'b@example.com']));
    expect(clients['a@example.com']!.seenToken, 'tok-a@example.com');
    // The failing account did not cancel the healthy one.
    expect(clients['a@example.com']!.calls, isNotEmpty);
    expect(clients['b@example.com']!.calls, isNotEmpty);
    // The lease was released so later runners are not stuck.
    expect(await SyncLease(headlessDb).tryAcquire('microsoft'), isTrue);
    await SyncLease(headlessDb).release('microsoft');
  });
}
