// Startup sync gate: skip the launch sync when the last sync is still
// within the settled auto-sync interval.
import 'package:ephemeron/features/sync/application/sync_providers.dart';
import 'package:ephemeron/app/shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 6, 9, 12, 0);

  test('no last sync is always due', () {
    expect(
      isStartupSyncDue(intervalMin: 30, lastSyncAt: null, now: now),
      isTrue,
    );
  });

  test('manual interval is always due', () {
    final recent = now.subtract(const Duration(minutes: 1));
    expect(
      isStartupSyncDue(intervalMin: 0, lastSyncAt: recent, now: now),
      isTrue,
    );
    expect(
      isStartupSyncDue(intervalMin: -5, lastSyncAt: recent, now: now),
      isTrue,
    );
  });

  test('recent sync within the interval is not due', () {
    final recent = now.subtract(const Duration(minutes: 10));
    expect(
      isStartupSyncDue(intervalMin: 30, lastSyncAt: recent, now: now),
      isFalse,
    );
  });

  test('sync older than the interval is due', () {
    final old = now.subtract(const Duration(minutes: 40));
    expect(
      isStartupSyncDue(intervalMin: 30, lastSyncAt: old, now: now),
      isTrue,
    );
  });

  test('exact interval boundary is due', () {
    final boundary = now.subtract(const Duration(minutes: 30));
    expect(
      isStartupSyncDue(intervalMin: 30, lastSyncAt: boundary, now: now),
      isTrue,
    );
  });

  test('future last sync is not due', () {
    final future = now.add(const Duration(minutes: 5));
    expect(
      isStartupSyncDue(intervalMin: 30, lastSyncAt: future, now: now),
      isFalse,
    );
  });

  test('microsoft-only startup sync triggers when due', () {
    expect(
      shouldTriggerMicrosoftStartupSync(
        hasMicrosoftAccounts: true,
        isDue: true,
      ),
      isTrue,
    );
    expect(
      shouldTriggerMicrosoftStartupSync(
        hasMicrosoftAccounts: true,
        isDue: false,
      ),
      isFalse,
    );
    expect(
      shouldTriggerMicrosoftStartupSync(
        hasMicrosoftAccounts: false,
        isDue: true,
      ),
      isFalse,
    );
  });
}
