// Compact bottom-sheet editor for daily and weekly focus-minute targets.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/components/app_buttons.dart';
import '../../../core/design/components/app_overlays.dart';
import '../../../core/design/tokens.dart';
import '../../../core/ui/app_sheet.dart';
import '../../../core/ui/escape_to_close.dart';
import '../application/focus_providers.dart';
import '../domain/focus_goal.dart';
import 'focus_strings.dart';

String? _validationError(String raw, FocusStrings strings, int maxMinutes) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final value = int.tryParse(text);
  if (value == null) return strings.goalWholeMinutesError;
  if (value < 0 || value > maxMinutes) {
    return strings.goalRangeError(maxMinutes);
  }
  return null;
}

Future<bool?> showFocusGoalEditor(BuildContext context, FocusGoals initial) {
  return showAppSheet<bool>(
    context,
    builder: (_) => EscapeToClose(child: FocusGoalEditor(initial: initial)),
  );
}

class FocusGoalEditor extends ConsumerStatefulWidget {
  const FocusGoalEditor({super.key, required this.initial});

  final FocusGoals initial;

  @override
  ConsumerState<FocusGoalEditor> createState() => _FocusGoalEditorState();
}

class _FocusGoalEditorState extends ConsumerState<FocusGoalEditor> {
  late final TextEditingController _daily;
  late final TextEditingController _weekly;
  bool _saving = false;
  String? _error;
  String? _dailyError;
  String? _weeklyError;

  @override
  void initState() {
    super.initState();
    _daily = TextEditingController(text: '${widget.initial.dailyMinutes}');
    _weekly = TextEditingController(text: '${widget.initial.weeklyMinutes}');
  }

  @override
  void dispose() {
    _daily.dispose();
    _weekly.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final strings = FocusStrings.of(context);
    final dailyError = _validationError(
      _daily.text,
      strings,
      FocusGoals.maxDailyMinutes,
    );
    final weeklyError = _validationError(
      _weekly.text,
      strings,
      FocusGoals.maxWeeklyMinutes,
    );
    if (dailyError != null || weeklyError != null) {
      setState(() {
        _dailyError = dailyError;
        _weeklyError = weeklyError;
      });
      return;
    }
    await _persist(
      FocusGoals(
        dailyMinutes: int.tryParse(_daily.text.trim()) ?? 0,
        weeklyMinutes: int.tryParse(_weekly.text.trim()) ?? 0,
      ),
    );
  }

  Future<void> _persist(FocusGoals goals) async {
    setState(() {
      _saving = true;
      _error = null;
      _dailyError = null;
      _weeklyError = null;
    });
    try {
      await ref.read(focusGoalsProvider.notifier).save(goals);
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = FocusStrings.of(context).goalSaveError;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = FocusStrings.of(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: DsSpace.x16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSheetHeader(
              title: strings.goalEditorTitle,
              subtitle: strings.goalEditorSubtitle,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('focus-goal-daily-input'),
                    controller: _daily,
                    enabled: !_saving,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: strings.dailyGoalInput,
                      hintText: '0',
                      errorText: _dailyError,
                    ),
                    onChanged: (_) {
                      if (_dailyError != null) {
                        setState(() => _dailyError = null);
                      }
                    },
                  ),
                  const SizedBox(height: DsSpace.x12),
                  TextField(
                    key: const ValueKey('focus-goal-weekly-input'),
                    controller: _weekly,
                    enabled: !_saving,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: strings.weeklyGoalInput,
                      hintText: '0',
                      errorText: _weeklyError,
                    ),
                    onChanged: (_) {
                      if (_weeklyError != null) {
                        setState(() => _weeklyError = null);
                      }
                    },
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: DsSpace.x8),
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: DsSpace.x16),
                  Row(
                    children: [
                      Expanded(
                        child: AppButton(
                          label: strings.turnOffGoals,
                          variant: AppButtonVariant.ghost,
                          busy: _saving,
                          onPressed: _saving
                              ? null
                              : () => _persist(const FocusGoals()),
                        ),
                      ),
                      const SizedBox(width: DsSpace.x8),
                      Expanded(
                        child: AppButton(
                          label: strings.save,
                          busy: _saving,
                          onPressed: _saving ? null : _save,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
