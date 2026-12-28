// In-app fallback for platforms without native alarms (web, desktop)
// and for foreground alerts. Polls alarms_index while the app runs and
// shows the closest matching UI: heads-up banner for reminders and the
// notification preset, full-screen dialog for full-screen presets.
// Sound uses SystemSound (no new dependencies); long preset repeats.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/db_provider.dart';
import '../../../core/ui/app_messenger.dart';
import '../../../domain/alarms/alarm_preset.dart';
import '../application/alarm_providers.dart';

bool get isFallbackPlatform =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.linux ||
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// Plays a short beep. Long preset repeats via the caller loop.
Future<void> playAlarmBeep(AlarmPreset preset) async {
  try {
    if (preset == AlarmPreset.fullScreenLong) {
      await SystemSound.play(SystemSoundType.alert);
      HapticFeedback.vibrate();
    } else {
      await SystemSound.play(SystemSoundType.alert);
      HapticFeedback.mediumImpact();
    }
  } catch (_) {
    // Sound is best-effort on web/desktop.
  }
}

/// Place once near the app shell. Checks due rows every 20 s (with idle back off)
/// and on dependency change. Shows at most one dialog at a time.
class AlarmListener extends ConsumerStatefulWidget {
  const AlarmListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AlarmListener> createState() => _AlarmListenerState();
}

class _AlarmListenerState extends ConsumerState<AlarmListener>
    with WidgetsBindingObserver {
  Timer? _poll;
  bool _showing = false;
  bool _checking = false;
  int _pollSeconds = 20;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => _check());
    WidgetsBinding.instance.addPostFrameCallback((_) => _reconcileThenCheck());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Reconcile before due handling: alarms that passed while the app was
    // hibernated are missed, never rung on wake.
    if (state == AppLifecycleState.resumed) _reconcileThenCheck();
  }

  Future<void> _reconcileThenCheck() async {
    try {
      await ref
          .read(alarmRepositoryProvider)
          .reconcileOverdue(
            nowMs: DateTime.now().toUtc().millisecondsSinceEpoch,
          );
    } catch (_) {}
    await _check();
  }

  Future<void> _check() async {
    if (_checking || _showing || !mounted) return;
    _checking = true;
    try {
      final repo = ref.read(alarmRepositoryProvider);
      late final List<dynamic> due;
      try {
        due = await repo.dueAlarms();
      } catch (_) {
        return;
      }
      if (!mounted) return; // disposed: touch nothing, schedule nothing
      if (due.isEmpty) {
        // No due alarms — back off the poll interval
        _updatePollInterval(alarmsFound: false);
        return;
      }
      final row = due.first;
      final kind = (row.kind ?? 'alarm') as String;
      final preset = AlarmPreset.tryParse(row.preset as String?);
      final isFullScreen =
          kind == 'alarm' && preset != null && preset.usesFullScreen;
      await repo.markFired(row.id as String);
      // Full-screen sound starts inside the dialog after its first frame.
      // Reminders and notification presets keep the existing short beep.
      if (!isFullScreen) {
        try {
          await playAlarmBeep(preset ?? AlarmPreset.notification);
        } catch (_) {}
      }
      if (!mounted) return;
      final title = (row.title as String?) ?? 'Alarm';
      final requestCode = (row.requestCode as int?) ?? 0;
      final sourceType = row.sourceType as String?;
      final sourceId = row.sourceId as String?;
      if (kind == 'reminder' ||
          preset == null ||
          preset == AlarmPreset.notification) {
        final messenger = ScaffoldMessenger.of(context);
        messenger.showSnackBar(
          SnackBar(
            content: Text(kind == 'reminder' ? 'Reminder: $title' : title),
            duration: const Duration(seconds: 10),
            persist: false,
            action: SnackBarAction(
              label: 'Done',
              onPressed: () async {
                try {
                  await ref.read(alarmRepositoryProvider).markDone(requestCode);
                } catch (_) {}
              },
            ),
          ),
        );
        // Alarms were shown, reset poll interval for next cycle
        _updatePollInterval(alarmsFound: true);
        return;
      }
      _showing = true;
      try {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => _FallbackRingDialog(
            title: title,
            preset: preset,
            requestCode: requestCode,
            sourceType: sourceType,
            sourceId: sourceId,
          ),
        );
      } finally {
        _showing = false;
      }
      // Alarms shown via dialog, reset poll interval for next cycle
      if (mounted) _updatePollInterval(alarmsFound: true);
    } finally {
      _checking = false;
    }
  }

  /// Back off poll interval when no alarms are due, reset when alarms found.
  ///
  /// The repository exposes no cheap "next upcoming alarm" query, so the
  /// backoff is capped at 60 s to ensure no alarm is detected more than
  /// ~60 s late (see finding u6-alarm-1). If a next-due API is added later,
  /// cap by min(backoff, nextDueAt - now) instead.
  void _updatePollInterval({required bool alarmsFound}) {
    if (alarmsFound) {
      _pollSeconds = 20;
    } else {
      // Exponential back off capped at 60s (no next-due API available).
      _pollSeconds = _pollSeconds < 60 ? _pollSeconds * 3 : 60;
      if (_pollSeconds > 60) _pollSeconds = 60;
    }
    _poll?.cancel();
    if (!mounted) return;
    _poll = Timer.periodic(Duration(seconds: _pollSeconds), (_) => _check());
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _FallbackRingDialog extends ConsumerStatefulWidget {
  const _FallbackRingDialog({
    required this.title,
    required this.preset,
    required this.requestCode,
    this.sourceType,
    this.sourceId,
  });

  final String title;
  final AlarmPreset preset;
  final int requestCode;
  final String? sourceType;
  final String? sourceId;

  @override
  ConsumerState<_FallbackRingDialog> createState() =>
      _FallbackRingDialogState();
}

class _FallbackRingDialogState extends ConsumerState<_FallbackRingDialog> {
  Timer? _auto;
  Timer? _beepLoop;
  int _beeps = 0;
  bool _numericHabit = false;

  String _baseSourceId(String sourceId) {
    final at = sourceId.indexOf('@');
    if (at >= 0) return sourceId.substring(0, at);
    final hash = sourceId.indexOf('#');
    return hash >= 0 ? sourceId.substring(0, hash) : sourceId;
  }

  @override
  void initState() {
    super.initState();
    _auto = Timer(const Duration(seconds: 30), () {
      unawaited(_autoSnooze());
    });
    // Sound is started only after the dialog is laid out, never before it is
    // shown. The beep loop and one-shot beep are cancelled by dispose.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_startSound()),
    );
    _loadNumericHabit();
  }

  /// Matches RingScreen's 30 s auto-snooze instead of popping and leaving
  /// the row stuck in `fired` forever.
  Future<void> _autoSnooze() async {
    if (!mounted) return;
    try {
      await ref
          .read(alarmRepositoryProvider)
          .snoozeRequest(widget.requestCode, minutes: 10);
    } catch (_) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    AppMessenger.show('Alarm snoozed for 10 min');
  }

  Future<void> _startSound() async {
    if (!mounted) return;
    if (widget.preset != AlarmPreset.fullScreenLong) {
      await playAlarmBeep(widget.preset);
      return;
    }
    _beeps = 1;
    await playAlarmBeep(widget.preset);
    if (!mounted) return;
    _beepLoop = Timer.periodic(const Duration(seconds: 5), (_) async {
      _beeps++;
      if (_beeps > 6) {
        _beepLoop?.cancel();
        return;
      }
      await playAlarmBeep(widget.preset);
    });
  }

  Future<void> _loadNumericHabit() async {
    final st = widget.sourceType;
    final sid = widget.sourceId;
    if (st == null || sid == null) return;
    if (st != 'habit' && st != 'habit_reminder') return;
    try {
      final db = ref.read(appDatabaseProvider);
      final habit = await (db.select(
        db.habits,
      )..where((h) => h.id.equals(_baseSourceId(sid)))).getSingleOrNull();
      if (mounted) setState(() => _numericHabit = (habit?.goalAmount ?? 0) > 0);
    } catch (_) {}
  }

  @override
  void dispose() {
    _auto?.cancel();
    _beepLoop?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final long = widget.preset == AlarmPreset.fullScreenLong;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Row(
          children: [
            Icon(
              long ? Icons.alarm_on : Icons.alarm,
              color: long ? Colors.red : null,
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(widget.title)),
          ],
        ),
        content: Text(
          long
              ? 'Full-screen alert with constant sound and vibration. '
                    'On phones this arrives as a notification while in use.'
              : 'Full-screen alert with short sound. '
                    'On phones this arrives as a notification while in use.',
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await ref
                  .read(alarmRepositoryProvider)
                  .snoozeRequest(widget.requestCode);
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Snooze'),
          ),
          if (_numericHabit)
            FilledButton.tonal(
              onPressed: () async {
                await ref
                    .read(alarmRepositoryProvider)
                    .completeHabitPlusOne(widget.requestCode);
                if (context.mounted) Navigator.of(context).pop();
              },
              child: const Text('+1'),
            ),
          FilledButton(
            onPressed: () async {
              await ref
                  .read(alarmRepositoryProvider)
                  .markDone(widget.requestCode);
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Done'),
          ),
          TextButton(
            onPressed: () async {
              await ref
                  .read(alarmRepositoryProvider)
                  .dismissRequest(widget.requestCode);
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Dismiss'),
          ),
        ],
      ),
    );
  }
}
