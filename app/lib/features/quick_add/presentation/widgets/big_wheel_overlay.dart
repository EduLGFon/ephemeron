// Big detail wheel shown by long-pressing a compact quick-add wheel.
//
// The overlay writes every selection through the supplied callbacks while it
// stays open. Tapping the barrier or pressing back only closes the overlay; it
// never creates, dismisses or navigates the quick-add draft.
import 'package:material_ui/material_ui.dart';

import '../../../../core/design/tokens.dart';
import '../../../../core/ui/app_motion.dart';
import 'wheel_items.dart';

/// Key of the modal card, useful for tests and for hit-testing the barrier.
const Key kBigWheelOverlayKey = ValueKey<String>('big-wheel-overlay');

/// Key of the single selection band shared by the overlay wheels.
const Key kBigWheelBandKey = ValueKey<String>('big-wheel-band');

const int _kVisibleRows = 5;
const double _kItemExtent = DsSpace.x48;
const double _kHeight = _kItemExtent * _kVisibleRows;

/// Opens the long-press detail wheel above the quick-add pill.
///
/// [entries] is the first wheel; when [dualTime] is true, a generated minute
/// wheel (stepping by [stepMinutes]) follows it. The returned future resolves
/// when the overlay closes, matching [showGeneralDialog]; callers normally rely
/// on the live callbacks instead of the result.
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
}) {
  if (entries.isEmpty) return Future<T?>.value(null);
  final firstIndex = selectedIndex.clamp(0, entries.length - 1);
  final minutes = dualTime ? _minuteEntries(stepMinutes) : const <WheelEntry>[];
  final secondIndex = minutes.isEmpty
      ? 0
      : (secondSelectedIndex ?? 0).clamp(0, minutes.length - 1);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black54,
    transitionDuration: AppMotion.duration(context, DsMotion.normal),
    pageBuilder: (dialogContext, animation, secondaryAnimation) =>
        _BigWheelOverlay(
          key: kBigWheelOverlayKey,
          title: title,
          entries: entries,
          selectedIndex: firstIndex,
          onSelected: onSelected,
          presets: presets,
          seconds: minutes,
          secondSelectedIndex: secondIndex,
          onSecondSelected: onSecondSelected,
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

List<WheelEntry> _minuteEntries(double stepMinutes) {
  final step = stepMinutes.isFinite && stepMinutes > 0
      ? stepMinutes.round().clamp(1, 60)
      : 5;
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
    this.seconds = const <WheelEntry>[],
    this.onSecondSelected,
  });

  final String title;
  final List<WheelEntry> entries;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<WheelEntry> seconds;
  final int secondSelectedIndex;
  final ValueChanged<int>? onSecondSelected;
  final List<Widget>? presets;

  @override
  State<_BigWheelOverlay> createState() => _BigWheelOverlayState();
}

class _BigWheelOverlayState extends State<_BigWheelOverlay> {
  late int _first;
  late int _second;

  @override
  void initState() {
    super.initState();
    _first = widget.selectedIndex;
    _second = widget.secondSelectedIndex;
  }

  void _selectFirst(int index) {
    if (index == _first) return;
    setState(() => _first = index);
    widget.onSelected(index);
  }

  void _selectSecond(int index) {
    if (index == _second) return;
    setState(() => _second = index);
    widget.onSecondSelected?.call(index);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasSecond = widget.seconds.isNotEmpty;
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
                                        entries: widget.seconds,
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
