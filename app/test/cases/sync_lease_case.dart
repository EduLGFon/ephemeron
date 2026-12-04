import 'dart:io';

import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/sync/data/sync_lease.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late String path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ephemeron_sync_lease_');
    path = '${dir.path}/lease.db';
  });

  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('second acquire fails while held', () async {
    final db1 = AppDatabase.forTesting(NativeDatabase(File(path)));
    final db2 = AppDatabase.forTesting(NativeDatabase(File(path)));
    addTearDown(() async {
      await db1.close();
      await db2.close();
    });

    final lease1 = SyncLease(db1);
    final lease2 = SyncLease(db2);

    expect(await lease1.tryAcquire('google'), isTrue);
    expect(await lease2.tryAcquire('google'), isFalse);

    await lease1.release('google');
  });

  test('release allows acquire', () async {
    final db1 = AppDatabase.forTesting(NativeDatabase(File(path)));
    final db2 = AppDatabase.forTesting(NativeDatabase(File(path)));
    addTearDown(() async {
      await db1.close();
      await db2.close();
    });

    final lease1 = SyncLease(db1);
    final lease2 = SyncLease(db2);

    expect(await lease1.tryAcquire('backend'), isTrue);
    await lease1.release('backend');
    expect(await lease2.tryAcquire('backend'), isTrue);

    await lease2.release('backend');
  });

  test('expired lease is stealable', () async {
    final db1 = AppDatabase.forTesting(NativeDatabase(File(path)));
    final db2 = AppDatabase.forTesting(NativeDatabase(File(path)));
    addTearDown(() async {
      await db1.close();
      await db2.close();
    });

    final lease1 = SyncLease(db1);
    final lease2 = SyncLease(db2);

    // Negative TTL makes the lease expire immediately.
    expect(
      await lease1.tryAcquire(
        'microsoft',
        ttl: const Duration(milliseconds: -1),
      ),
      isTrue,
    );
    expect(await lease2.tryAcquire('microsoft'), isTrue);

    await lease2.release('microsoft');
  });

  test('release by non-owner does not delete', () async {
    final db1 = AppDatabase.forTesting(NativeDatabase(File(path)));
    final db2 = AppDatabase.forTesting(NativeDatabase(File(path)));
    addTearDown(() async {
      await db1.close();
      await db2.close();
    });

    final lease1 = SyncLease(db1);
    final lease2 = SyncLease(db2);

    expect(await lease1.tryAcquire('google'), isTrue);
    // lease2 never owned this lease; release must be a no-op.
    await lease2.release('google');
    expect(await lease2.tryAcquire('google'), isFalse);

    await lease1.release('google');
    expect(await lease2.tryAcquire('google'), isTrue);
    await lease2.release('google');
  });

  test('extension acquire/release works', () async {
    final db1 = AppDatabase.forTesting(NativeDatabase(File(path)));
    final db2 = AppDatabase.forTesting(NativeDatabase(File(path)));
    addTearDown(() async {
      await db1.close();
      await db2.close();
    });

    expect(await db1.tryAcquire('ext'), isTrue);
    expect(await db2.tryAcquire('ext'), isFalse);
    await db1.release('ext');
    expect(await db2.tryAcquire('ext'), isTrue);
    await db2.release('ext');
  });
}
