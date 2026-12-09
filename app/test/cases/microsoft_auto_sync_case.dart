// Microsoft foreground auto-sync schedule: mirrors the Google cadence.
import 'package:ephemeron/features/sync/application/sync_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('manual Microsoft timer alone never stops the shared runner', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final scheduler = container.read(backgroundSyncSchedulerProvider.notifier);
    expect(container.read(backgroundSyncSchedulerProvider).calendarTasks, 30);
    scheduler.setMicrosoftIntervalMin(0);
    expect(container.read(backgroundSyncSchedulerProvider).calendarTasks, 30);
    scheduler.setGoogleIntervalMin(0);
    expect(container.read(backgroundSyncSchedulerProvider).calendarTasks, 0);
    scheduler.setMicrosoftIntervalMin(15);
    expect(container.read(backgroundSyncSchedulerProvider).calendarTasks, 15);
  });

  test('microsoft service publishes the persisted interval', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sync.microsoftIntervalMin': 15,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(microsoftAutoSyncServiceProvider).reschedule();
    expect(container.read(backgroundSyncSchedulerProvider).calendarTasks, 15);
  });
}
