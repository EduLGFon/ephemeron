// Structured custom-repeat RRULE builder for the FAB event pane, ported
// from the legacy event_editor_sheet oracle (custom_repeat_dialog.dart).
// Adds a raw RRULE text field so free-form rules keep working alongside
// the structured freq/interval/byday/bymonthday/count/until builder.
// The oracle files are not modified.
import 'package:ephemeron/core/time/device_date_format.dart';
import 'package:ephemeron/core/time/picker_memory.dart';
import 'package:ephemeron/domain/recurrence/recurrence_rule.dart';
import 'package:ephemeron/features/quick_add/presentation/event_edit/rrule_validate.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Shows the custom repeat builder for [rrule].
///
/// Returns the composed RRULE or a validated free-form RRULE typed into
/// the raw field, or null on cancel. Invalid input shows an inline error
/// and keeps the dialog open; clearing a rule uses the None repeat option.
Future<String?> showEventCustomRepeatDialog(
  BuildContext context,
  WidgetRef ref,
  String? rrule,
) {
  // Parse existing rrule into builder state.
  String freq = 'WEEKLY';
  int interval = 1;
  final byDay = <String>{};
  int? monthDay;
  String endMode = 'never';
  int count = 10;
  DateTime? until;
  if (rrule != null && rrule.isNotEmpty) {
    try {
      final r = RecurrenceRule.parse(rrule);
      freq = r.freq;
      interval = r.interval;
      byDay.addAll(r.byDay);
      if (r.byMonthDay.isNotEmpty) {
        monthDay = r.byMonthDay.first;
      }
      if (r.count != null) {
        endMode = 'count';
        count = r.count!;
      } else if (r.untilUtc != null || r.untilDate != null) {
        endMode = 'until';
        if (r.untilUtc != null) {
          until = r.untilUtc;
        } else if (r.untilDate != null) {
          final p = r.untilDate!.split('-');
          until = DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
        }
      }
    } catch (_) {}
  }
  final rawController = TextEditingController(text: rrule ?? '');
  var rawEdited = false;
  String? rawError;
  String? formError;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSt) => AlertDialog(
        key: const ValueKey<String>('event-custom-repeat-dialog'),
        title: const Text('Custom repeat'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<String>(
                initialValue: freq,
                decoration: const InputDecoration(labelText: 'Frequency'),
                items: const [
                  DropdownMenuItem(value: 'DAILY', child: Text('Daily')),
                  DropdownMenuItem(value: 'WEEKLY', child: Text('Weekly')),
                  DropdownMenuItem(value: 'MONTHLY', child: Text('Monthly')),
                  DropdownMenuItem(value: 'YEARLY', child: Text('Yearly')),
                ],
                onChanged: (x) => setSt(() => freq = x!),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text('Every'),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 60,
                    child: TextField(
                      key: const ValueKey<String>('event-custom-interval'),
                      controller: TextEditingController(
                        text: interval.toString(),
                      ),
                      keyboardType: TextInputType.number,
                      onChanged: (t) => interval = int.tryParse(t) ?? 1,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    freq == 'DAILY'
                        ? 'day(s)'
                        : freq == 'WEEKLY'
                        ? 'week(s)'
                        : freq == 'MONTHLY'
                        ? 'month(s)'
                        : 'year(s)',
                  ),
                ],
              ),
              if (freq == 'WEEKLY') ...[
                const SizedBox(height: 8),
                const Text('On days'),
                Wrap(
                  spacing: 4,
                  children: [
                    for (final d in const [
                      'MO',
                      'TU',
                      'WE',
                      'TH',
                      'FR',
                      'SA',
                      'SU',
                    ])
                      FilterChip(
                        label: Text(d),
                        selected: byDay.contains(d),
                        onSelected: (sel) => setSt(() {
                          if (sel) {
                            byDay.add(d);
                          } else {
                            byDay.remove(d);
                          }
                        }),
                      ),
                  ],
                ),
              ],
              if (freq == 'MONTHLY') ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('Day of month:'),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 60,
                      child: TextField(
                        key: const ValueKey<String>('event-custom-monthday'),
                        controller: TextEditingController(
                          text: (monthDay ?? 1).toString(),
                        ),
                        keyboardType: TextInputType.number,
                        onChanged: (t) => monthDay = int.tryParse(t),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text('(-1 = last day)'),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: endMode,
                decoration: const InputDecoration(labelText: 'Ends'),
                items: const [
                  DropdownMenuItem(value: 'never', child: Text('Never')),
                  DropdownMenuItem(
                    value: 'count',
                    child: Text('After N times'),
                  ),
                  DropdownMenuItem(value: 'until', child: Text('On date')),
                ],
                onChanged: (x) => setSt(() => endMode = x!),
              ),
              if (endMode == 'count') ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('Times:'),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 60,
                      child: TextField(
                        key: const ValueKey<String>('event-custom-count'),
                        controller: TextEditingController(
                          text: count.toString(),
                        ),
                        keyboardType: TextInputType.number,
                        onChanged: (t) => count = int.tryParse(t) ?? count,
                      ),
                    ),
                  ],
                ),
              ],
              if (endMode == 'until') ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () async {
                    SettingsRepository? settings;
                    try {
                      settings = await ref.read(
                        settingsRepositoryProvider.future,
                      );
                    } catch (_) {}
                    final initial =
                        until ??
                        resolvePickerDate(
                          current: null,
                          remembered: settings?.getPickerDate(
                            PickerMemoryKeys.eventRruleUntil,
                          ),
                          fallback: DateTime.now(),
                        );
                    if (!ctx.mounted) return;
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: initial,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null) {
                      try {
                        await settings?.setPickerDate(
                          PickerMemoryKeys.eventRruleUntil,
                          formatYmd(picked),
                        );
                      } catch (_) {}
                      setSt(() => until = picked);
                    }
                  },
                  child: Text(
                    until == null
                        ? 'Pick date'
                        : DeviceDateFormat.yMMMd(ctx).format(until!),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey<String>('event-custom-rrule-raw'),
                controller: rawController,
                decoration: InputDecoration(
                  labelText: 'RRULE (free-form)',
                  hintText: 'FREQ=WEEKLY;BYDAY=MO,WE',
                  border: const OutlineInputBorder(),
                  errorText: rawError,
                ),
                onChanged: (_) => rawEdited = true,
              ),
              if (formError != null) ...[
                const SizedBox(height: 8),
                Text(
                  formError!,
                  key: const ValueKey<String>('event-custom-repeat-error'),
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              // Drop focus before popping: removing a route that owns the
              // focused field trips focus-scope deactivation assertions.
              FocusManager.instance.primaryFocus?.unfocus();
              if (rawEdited) {
                final text = rawController.text.trim();
                final problem = validateEventRrule(text);
                if (problem != null) {
                  setSt(() {
                    rawError = problem;
                    formError = null;
                  });
                  return;
                }
                Navigator.of(ctx).pop(text);
                return;
              }
              if (endMode == 'count' && count < 1) {
                setSt(() {
                  formError = 'Repeat count must be 1 or more';
                  rawError = null;
                });
                return;
              }
              if (freq == 'MONTHLY' && monthDay != null && monthDay == 0) {
                setSt(() {
                  formError = 'Month day must be 1-31 (not 0)';
                  rawError = null;
                });
                return;
              }
              final parts = <String>['FREQ=$freq'];
              if (interval > 1) {
                parts.add('INTERVAL=$interval');
              }
              if (freq == 'WEEKLY' && byDay.isNotEmpty) {
                parts.add('BYDAY=${byDay.join(',')}');
              }
              if (freq == 'MONTHLY' && monthDay != null) {
                parts.add('BYMONTHDAY=$monthDay');
              }
              if (endMode == 'count') {
                parts.add('COUNT=$count');
              } else if (endMode == 'until' && until != null) {
                parts.add(
                  'UNTIL=${until!.toUtc().toIso8601String().replaceAll(RegExp(r'[-:]'), '').split('.').first}Z',
                );
              }
              final composed = parts.join(';');
              final problem = validateEventRrule(composed);
              if (problem != null) {
                setSt(() {
                  formError = problem;
                  rawError = null;
                });
                return;
              }
              Navigator.of(ctx).pop(composed);
            },
            child: const Text('OK'),
          ),
        ],
      ),
    ),
  ).whenComplete(rawController.dispose);
}
