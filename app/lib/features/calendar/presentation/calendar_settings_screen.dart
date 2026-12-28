// Calendar settings: calendars (add/enable/default), device calendar import
// and refresh, week start, default duration.
import 'package:material_ui/material_ui.dart';
import 'package:ephemeron/core/time/device_date_format.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../settings/application/settings_providers.dart';
import '../../settings/data/settings_repository.dart';
import '../../tasks/application/tasks_providers.dart';
import '../application/calendar_cache_coordinator.dart';
import '../application/calendar_providers.dart';
import '../../../data/drift/app_database.dart';
import '../../../data/services/device_calendar_import_service.dart';
import '../../../core/platform/app_permissions.dart';
import '../../../core/platform/system_launcher.dart';

List<MapEntry<String, List<Calendar>>> _groupCalendars(List<Calendar> cals) {
  final map = <String, List<Calendar>>{};
  for (final c in cals) {
    final key = c.source == 'google'
        ? (c.googleAccount ?? 'Google')
        : c.source == 'microsoft'
        ? (c.microsoftAccount ?? 'Microsoft')
        : 'Device';
    map.putIfAbsent(key, () => []).add(c);
  }
  return map.entries.toList();
}

String _importCounts(DeviceImportResult result) =>
    '${result.inserted} new, ${result.updated} updated, '
    '${result.deleted} removed, ${result.skipped} skipped';

class CalendarSettingsScreen extends ConsumerStatefulWidget {
  const CalendarSettingsScreen({super.key});

  @override
  ConsumerState<CalendarSettingsScreen> createState() =>
      _CalendarSettingsScreenState();
}

class _CalendarSettingsScreenState
    extends ConsumerState<CalendarSettingsScreen> {
  late Future<bool> _hasMappings;
  int _weekStartDay = SettingsRepository.defaultWeekStart;
  bool _showHabitsInAllDayViews = true;

  @override
  void initState() {
    super.initState();
    _hasMappings = _service.hasMappings();
    _loadPreferences();
  }

  DeviceCalendarImportService get _service =>
      DeviceCalendarImportService(ref.read(eventRepositoryProvider));

  @override
  Widget build(BuildContext context) {
    final calsAsync = ref.watch(calendarsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Calendars')),
      body: ListView(
        children: [
          calsAsync.maybeWhen(
            data: (cals) => Column(
              children: [
                for (final group in _groupCalendars(cals)) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                      group.key,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  for (final c in group.value)
                    SwitchListTile(
                      value: c.enabled,
                      onChanged: (v) async {
                        await ref
                            .read(eventRepositoryProvider)
                            .setCalendarEnabled(c.id, v);
                        // Disabled calendars contribute no occurrences; drop
                        // coordinator coverage and rebuild the cache now.
                        // No sync is awaited.
                        ref.invalidate(calendarCacheCoordinatorProvider);
                        ref.read(occurrenceDirtyProvider.notifier).markDirty();
                      },
                      title: Text(c.name),
                      subtitle: Text(c.source),
                    ),
                ],
                ListTile(
                  leading: const Icon(Icons.add),
                  title: const Text('Add local calendar'),
                  onTap: () => _addCalendar(),
                ),
                ListTile(
                  leading: const Icon(Icons.download_outlined),
                  title: const Text('Import from device calendars'),
                  onTap: () => _importDeviceCalendars(),
                ),
                FutureBuilder<bool>(
                  future: _hasMappings,
                  builder: (ctx, snap) {
                    if (snap.data != true) return const SizedBox.shrink();
                    return ListTile(
                      leading: const Icon(Icons.refresh),
                      title: const Text('Refresh device calendars'),
                      onTap: () => _refreshDeviceCalendars(),
                    );
                  },
                ),
              ],
            ),
            orElse: () => const ListTile(title: Text('Loading…')),
          ),
          const Divider(),
          SwitchListTile(
            key: const ValueKey('calendar-show-all-day-habits'),
            title: const Text('Show habits in all-day views'),
            subtitle: const Text('Month grid, agenda and all-day strip.'),
            value: _showHabitsInAllDayViews,
            onChanged: _setShowHabitsInAllDayViews,
          ),
          ListTile(
            title: const Text('Week starts on'),
            trailing: DropdownButton<int>(
              value: _weekStartDay,
              items: [
                for (
                  var weekday = DateTime.monday;
                  weekday <= DateTime.sunday;
                  weekday++
                )
                  DropdownMenuItem(
                    value: weekday,
                    // 2024-01-01 is a Monday, so the offset lands on the
                    // matching day for the device locale and date symbols.
                    child: Text(
                      DeviceDateFormat.eeee(context)
                          .format(DateTime(2024, 1, weekday)),
                    ),
                  ),
              ],
              onChanged: (v) async {
                if (v == null) return;
                setState(() => _weekStartDay = v);
                final messenger = ScaffoldMessenger.of(context);
                final repo = await ref.read(settingsRepositoryProvider.future);
                await repo.setWeekStart(v);
                if (!mounted) return;
                ref.invalidate(settingsRepositoryProvider);
                messenger.showSnackBar(
                  const SnackBar(content: Text('Week start saved')),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _loadPreferences() async {
    try {
      final repo = await ref.read(settingsRepositoryProvider.future);
      if (!mounted) return;
      setState(() {
        _weekStartDay = repo.weekStart;
        _showHabitsInAllDayViews = repo.showHabitsInAllDayViews;
      });
    } catch (_) {
      // The defaults are still usable when preferences cannot be read.
    }
  }

  Future<void> _setShowHabitsInAllDayViews(bool value) async {
    final previous = _showHabitsInAllDayViews;
    setState(() => _showHabitsInAllDayViews = value);
    try {
      final repo = await ref.read(settingsRepositoryProvider.future);
      await repo.setShowHabitsInAllDayViews(value);
      if (mounted) ref.invalidate(settingsRepositoryProvider);
    } catch (_) {
      if (!mounted) return;
      setState(() => _showHabitsInAllDayViews = previous);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save this setting.')),
      );
    }
  }

  Future<void> _importDeviceCalendars() async {
    final service = _service;
    if (!service.isSupported) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Device calendars not supported here')),
        );
      }
      return;
    }
    // Moment of need with a reason first: the OS prompt follows.
    if (!await AppPermissions.explainCalendarImport(context)) return;
    final granted = await service.requestPermission();
    if (granted == 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Calendar permission denied. The import needs read access.',
            ),
            duration: const Duration(seconds: 6),
            persist: false,
            action: SnackBarAction(
              label: 'Settings',
              onPressed: SystemLauncher.openAppSettings,
            ),
          ),
        );
      }
      return;
    }
    final deviceCals = await service.listCalendars();
    if (deviceCals.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No device calendars found')),
        );
      }
      return;
    }
    final appCals =
        (await ref.read(eventRepositoryProvider).watchCalendars().first)
            .where((c) => c.source == 'device')
            .toList();
    if (appCals.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Create a local calendar first')),
        );
      }
      return;
    }
    if (!mounted) return;
    // Pre-select device calendars already mapped to the chosen target so a
    // repeat import does not silently drop existing mappings.
    final mappings = await service.loadMappings();
    if (!mounted) return;
    final visibleIds = [for (final dc in deviceCals) dc.id];
    final targetNames = {for (final c in appCals) c.id: c.name};
    String targetId = appCals.first.id;
    Set<String> selected = mappedDeviceCalendarIds(
      visibleDeviceCalendarIds: visibleIds,
      mappings: mappings,
      targetCalendarId: targetId,
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Import device calendars'),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: targetId,
                    items: [
                      for (final c in appCals)
                        DropdownMenuItem(value: c.id, child: Text(c.name)),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() {
                        targetId = v;
                        selected = mappedDeviceCalendarIds(
                          visibleDeviceCalendarIds: visibleIds,
                          mappings: mappings,
                          targetCalendarId: v,
                        );
                      });
                    },
                    decoration: const InputDecoration(
                      labelText: 'Target calendar',
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final dc in deviceCals)
                    CheckboxListTile(
                      value: selected.contains(dc.id),
                      onChanged: (v) => setState(() {
                        if (v == true) {
                          selected.add(dc.id);
                        } else {
                          selected.remove(dc.id);
                        }
                      }),
                      title: Text(dc.name),
                      subtitle: targetNames[mappings[dc.id]] == null
                          ? null
                          : Text(
                              'Currently imported to '
                              '${targetNames[mappings[dc.id]]}',
                            ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Import'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || selected.isEmpty) return;
    var result = const DeviceImportResult();
    final completed = <String>{};
    for (final id in selected) {
      final imported = await service.importCalendar(
        deviceCalendarId: id,
        targetCalendarId: targetId,
      );
      result += imported;
      if (imported.completed) completed.add(id);
    }
    if (completed.isNotEmpty) {
      await service.saveMappings({for (final id in completed) id: targetId});
    }
    if (completed.length == selected.length) {
      // Only prune after every selected import succeeded, so a failed read
      // does not drop mappings for calendars the user still wants refreshed.
      await service.pruneDeselectedMappings(
        visibleDeviceCalendarIds: visibleIds,
        selectedDeviceCalendarIds: selected,
        targetCalendarId: targetId,
      );
    }
    if (!mounted) return;
    setState(() => _hasMappings = service.hasMappings());
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Imported device calendars: ${_importCounts(result)}'),
      ),
    );
  }

  Future<void> _refreshDeviceCalendars() async {
    final service = _service;
    if (!service.isSupported) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Device calendars not supported here')),
        );
      }
      return;
    }
    if (!await AppPermissions.explainCalendarImport(context)) return;
    final granted = await service.requestPermission();
    if (granted == 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Calendar permission denied. The refresh needs read access.',
            ),
            duration: const Duration(seconds: 6),
            persist: false,
            action: SnackBarAction(
              label: 'Settings',
              onPressed: SystemLauncher.openAppSettings,
            ),
          ),
        );
      }
      return;
    }
    final result = await service.refreshMappedCalendars();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Refreshed device calendars: ${_importCounts(result)}'),
      ),
    );
  }

  Future<void> _addCalendar() async {
    final controller = TextEditingController();
    final String? name;
    try {
      name = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('New calendar'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Name'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
              child: const Text('Create'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
    if (name != null && name.isNotEmpty) {
      await ref.read(eventRepositoryProvider).createCalendar(name);
    }
  }
}
