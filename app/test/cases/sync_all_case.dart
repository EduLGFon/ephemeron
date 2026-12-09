import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/sync/application/sync_providers.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/sync_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

class _FakeSyncStatusNotifier extends SyncStatusNotifier {
  _FakeSyncStatusNotifier(this._status);
  final SyncStatus _status;

  @override
  SyncStatus build() => _status;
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
          syncStatusProvider.overrideWith(() => _FakeSyncStatusNotifier(status)),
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
}