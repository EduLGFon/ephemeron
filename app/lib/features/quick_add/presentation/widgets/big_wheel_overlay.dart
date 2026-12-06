// Big detail wheel shown by long-pressing a compact quick-add wheel.
//
// The overlay writes every selection through the supplied callbacks while it
// stays open. Tapping the barrier or pressing back only closes the overlay; it
// never creates, dismisses or navigates the quick-add draft.
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design/tokens.dart';
import '../../../../core/ui/app_motion.dart';
import 'wheel_items.dart';

/// Key of the modal card, useful for tests and for hit-testing the barrier.
const Key kBigWheelOverlayKey = ValueKey<String>('big-wheel-overlay');

/// Key of the single selection band shared by the overlay wheels.
const Key kBigWheelBandKey = ValueKey<String>('big-wheel-band');

/// Minute steps offered by the dual-time overlay chips.
const List<int> kBigWheelTimeSteps = <int>[1, 5, 15, 30];

const int _kMaxStepMinutes = 60;
const int _kDefaultStepMinutes = 5;

const int _kVisibleRows = 5;
const double _kItemExtent = DsSpace.x48;
const double _kHeight = _kItemExtent * _kVisibleRows;

/// A named time preset for the dual-time overlay: jumps both wheels to an hour
/// and a minute, then reports through the existing selection callbacks.
class BigWheelTimePreset {
  const BigWheelTimePreset({
    required this.label,
    required this.hour,
    required this.minute,
  });

  final String label;
  final int hour;
  final int minute;
}

/// Opens the long-press detail wheel above the quick-add pill.
///
/// [entries] is the first wheel; when [dualTime] is true, a generated minute
/// wheel (stepping by [stepMinutes]) follows it. [secondSelectedIndex] is a
/// minute value (0-59); it is converted to the minute-wheel source index
/// exactly once in [_BigWheelOverlayState.initState]. [onSecondSelected]
/// reports minutes. The returned future resolves
/// when the overlay closes, matching [showGeneralDialog]; callers normally rely
/// on the live callbacks instead of the result. [timePresets] jumps both wheels
/// for named times such as `Now`.
Future<T?> showBigWheelOverlay<T>(
  BuildContext context, {
  required String title,
  required List<WheelEntry> entries,
  required int selectedIndex,
  required ValueChanged<int> onSelected,
  List<Widget>? presets,
  bool dualTime = false,
  int? secondSelectedIndex,
  ValueChanged<int>? onSecondSelected,
  double stepMinutes = 5,
  List<BigWheelTimePreset>? timePresets,
}) {
  if (entries.isEmpty) return Future<T?>.value(null);
  final firstIndex = selectedIndex.clamp(0, entries.length - 1);
  final step = _sanitizeStep(stepMinutes);
  // Pass the raw minute value through; _BigWheelOverlayState.initState
  // converts it to the minute-wheel source index exactly once.
  final secondMinute = (secondSelectedIndex ?? 0).clamp(0, 59);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.54),
    transitionDuration: AppMotion.duration(context, DsMotion.normal),
    pageBuilder: (dialogContext, animation, secondaryAnimation) =>
        _BigWheelOverlay(
          key: kBigWheelOverlayKey,
          title: title,
          entries: entries,
          selectedIndex: firstIndex,
          onSelected: onSelected,
          presets: presets,
          secondSelectedIndex: secondMinute,
          onSecondSelected: onSecondSelected,
          stepMinutes: step,
          dualTime: dualTime,
          timePresets: timePresets,
        ),
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: DsMotion.decelerate,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.98, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}

int _sanitizeStep(double stepMinutes) {
  var step = stepMinutes.round();
  if (step < 1) {
    step = 1;
  }
  if (step > _kMaxStepMinutes) {
    step = _kMaxStepMinutes;
  }
  return step;
}

List<WheelEntry> _minuteEntries(int stepMinutes) {
  final step = stepMinutes < 1 ? _kDefaultStepMinutes : stepMinutes;
  final total = 60 ~/ step + (60 % step == 0 ? 0 : 1);
  return List<WheelEntry>.generate(total, (index) {
    final minute = index * step;
    return WheelEntry(label: minute.toString().padLeft(2, '0'), value: minute);
  });
}

class _BigWheelOverlay extends StatefulWidget {
  const _BigWheelOverlay({
    super.key,
    required this.title,
    required this.entries,
    required this.selectedIndex,
    required this.onSelected,
    required this.secondSelectedIndex,
    this.presets,
    this.onSecondSelected,
    this.dualTime = false,
    this.stepMinutes = 5,
    this.timePresets,
  });

  final String title;
  final List<WheelEntry> entries;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<Widget>? presets;
  final bool dualTime;
  final int secondSelectedIndex;
  final ValueChanged<int>? onSecondSelected;
  final int stepMinutes;
  final List<BigWheelTimePreset>? timePresets;

  @override
  State<_BigWheelOverlay> createState() => _BigWheelOverlayState();
}

class _BigWheelOverlayState extends State<_BigWheelOverlay> {
  late int _first;
  late int _second;
  late int _stepMinutes;
  late List<WheelEntry> _minutes;

  @override
  void initState() {
    super.initState();
    _first = widget.selectedIndex;
    _stepMinutes = _sanitizeStep(widget.stepMinutes.toDouble());
    _minutes = widget.dualTime
        ? _minuteEntries(_stepMinutes)
        : const <WheelEntry>[];
    // The public secondSelectedIndex is a minute value; convert it to the
    // minute-wheel source index here, exactly once.
    _second = _minutes.isEmpty
        ? 0
        : ((widget.secondSelectedIndex) / _stepMinutes).round().clamp(
            0,
            _minutes.length - 1,
          );
  }

  void _selectFirst(int index) {
    if (index == _first) return;
    setState(() => _first = index);
    widget.onSelected(index);
  }

  void _selectSecond(int sourceIndex) {
    if (sourceIndex == _second) return;
    setState(() => _second = sourceIndex);
    widget.onSecondSelected?.call(sourceIndex * _stepMinutes);
  }

  void _changeStep(int step) {
    final next = _sanitizeStep(step.toDouble());
    if (next == _stepMinutes) return;
    final currentMinute = _second * _stepMinutes;
    var snapped = (currentMinute / next).round() * next;
    if (snapped < 0) {
      snapped = 0;
    }
    if (snapped > _kMaxStepMinutes - next) {
      snapped = _kMaxStepMinutes - next;
    }
    final sourceIndex = snapped ~/ next;
    setState(() {
      _stepMinutes = next;
      _minutes = _minuteEntries(next);
      _second = sourceIndex;
    });
    widget.onSecondSelected?.call(snapped);
  }

  void _applyTimePreset(BigWheelTimePreset preset) {
    final hour = widget.entries.isEmpty
        ? 0
        : preset.hour.clamp(0, widget.entries.length - 1);
    var minute = (preset.minute / _stepMinutes).round() * _stepMinutes;
    if (minute < 0) {
      minute = 0;
    }
    if (minute > _kMaxStepMinutes - _stepMinutes) {
      minute = _kMaxStepMinutes - _stepMinutes;
    }
    final sourceIndex = minute ~/ _stepMinutes;
    setState(() {
      _first = hour;
      _second = sourceIndex;
    });
    widget.onSelected(hour);
    widget.onSecondSelected?.call(minute);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasSecond = _minutes.isNotEmpty;
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      label: widget.title,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(DsSpace.x24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: DsBreakpoints.compact,
              ),
              child: Material(
                color: scheme.surfaceContainerHigh,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(DsRadius.r24),
                  side: BorderSide(color: scheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    DsSpace.x16,
                    DsSpace.x12,
                    DsSpace.x16,
                    DsSpace.x24,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Center(
                        child: Container(
                          width: DsSpace.x32,
                          height: DsSpace.x4,
                          decoration: BoxDecoration(
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.4,
                            ),
                            borderRadius: BorderRadius.circular(DsRadius.pill),
                          ),
                        ),
                      ),
                      const SizedBox(height: DsSpace.x16),
                      Text(
                        widget.title.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(height: DsSpace.x8),
                      RepaintBoundary(
                        child: SizedBox(
                          height: _kHeight,
                          child: Stack(
                            children: <Widget>[
                              Positioned(
                                top: (_kHeight - _kItemExtent) / 2,
                                left: 0,
                                right: 0,
                                height: _kItemExtent,
                                child: IgnorePointer(
                                  child: Container(
                                    key: kBigWheelBandKey,
                                    decoration: sharedWheelBandDecoration(
                                      scheme,
                                    ),
                                  ),
                                ),
                              ),
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: BandWheel(
                                      key: const ValueKey<String>(
                                        'big-wheel-first',
                                      ),
                                      entries: widget.entries,
                                      selectedIndex: _first,
                                      onSelected: _selectFirst,
                                      itemExtent: _kItemExtent,
                                      height: _kHeight,
                                      loop: hasSecond,
                                      semanticsLabel: widget.title,
                                      itemStyle: theme.textTheme.titleLarge,
                                    ),
                                  ),
                                  if (hasSecond) ...<Widget>[
                                    const SizedBox(width: DsSpace.x16),
                                    Expanded(
                                      child: BandWheel(
                                        key: const ValueKey<String>(
                                          'big-wheel-second',
                                        ),
                                        entries: _minutes,
                                        selectedIndex: _second,
                                        onSelected: _selectSecond,
                                        itemExtent: _kItemExtent,
                                        height: _kHeight,
                                        loop: true,
                                        semanticsLabel: widget.title,
                                        itemStyle: theme.textTheme.titleLarge,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (widget.dualTime) ...<Widget>[
                        const SizedBox(height: DsSpace.x16),
                        _BigWheelStepChips(
                          steps: kBigWheelTimeSteps,
                          selectedStep: _stepMinutes,
                          onSelected: _changeStep,
                        ),
                      ],
                      if (widget.presets != null &&
                          widget.presets!.isNotEmpty) ...<Widget>[
                        const SizedBox(height: DsSpace.x16),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: <Widget>[
                              for (
                                var index = 0;
                                index < widget.presets!.length;
                                index++
                              ) ...<Widget>[
                                if (index > 0)
                                  const SizedBox(width: DsSpace.x8),
                                widget.presets![index],
                              ],
                            ],
                          ),
                        ),
                      ],
                      if (widget.dualTime &&
                          widget.timePresets != null &&
                          widget.timePresets!.isNotEmpty) ...<Widget>[
                        const SizedBox(height: DsSpace.x16),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: <Widget>[
                              for (
                                var index = 0;
                                index < widget.timePresets!.length;
                                index++
                              ) ...<Widget>[
                                if (index > 0)
                                  const SizedBox(width: DsSpace.x8),
                                _BigWheelTimePresetChip(
                                  preset: widget.timePresets![index],
                                  onSelected: _applyTimePreset,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BigWheelStepChips extends StatelessWidget {
  const _BigWheelStepChips({
    required this.steps,
    required this.selectedStep,
    required this.onSelected,
  });

  final List<int> steps;
  final int selectedStep;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: <Widget>[
          for (var index = 0; index < steps.length; index++) ...<Widget>[
            if (index > 0) const SizedBox(width: DsSpace.x8),
            FilterChip(
              label: Text(l10n.fabStepMinutes(steps[index])),
              selected: steps[index] == selectedStep,
              onSelected: (_) => onSelected(steps[index]),
            ),
          ],
        ],
      ),
    );
  }
}

class _BigWheelTimePresetChip extends StatelessWidget {
  const _BigWheelTimePresetChip({
    required this.preset,
    required this.onSelected,
  });

  final BigWheelTimePreset preset;
  final ValueChanged<BigWheelTimePreset> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: preset.label,
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(DsRadius.pill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onSelected(preset),
          borderRadius: BorderRadius.circular(DsRadius.pill),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpace.x12,
              vertical: DsSpace.x8,
            ),
            child: Text(
              preset.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
