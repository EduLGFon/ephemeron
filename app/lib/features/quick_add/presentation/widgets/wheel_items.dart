// Data, helpers and the single-wheel primitive shared by the quick-add wheel
// row and its long-press overlay. Callers keep the draft state; this layer owns
// presentation, scrolling, haptics and accessibility only.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design/platform.dart';
import '../../../../core/design/tokens.dart';
import '../../../../core/design/typography.dart';
import '../../../../core/ui/app_feedback.dart';
import '../../../../core/ui/app_motion.dart';

/// One row in a [SharedBandWheelRow] column or in the big wheel overlay.
class WheelEntry {
  const WheelEntry({required this.label, this.value, this.color});

  /// Localized text shown in the row.
  final String label;

  /// Caller-owned value. The wheel widgets report indexes, never this value.
  final Object? value;

  /// Optional identity dot drawn before [label].
  final Color? color;
}

/// Default relative width of a [WheelColumnSpec] inside a wheel row.
///
/// Columns with a smaller flex render narrower, which lets a pair such as the
/// hour and minute wheels stay close together without leaving a gap.
const int kWheelDefaultFlex = 4;

/// One wheel inside a [SharedBandWheelRow].
class WheelColumnSpec {
  const WheelColumnSpec({
    required this.label,
    required this.entries,
    required this.selectedIndex,
    required this.onSelected,
    this.accentIndex,
    this.loop = false,
    this.flex = kWheelDefaultFlex,
  }) : assert(flex > 0, 'flex must be positive');

  /// Small label rendered above the wheel.
  final String label;
  final List<WheelEntry> entries;

  /// Source index in [entries], not an index into the repeated loop copies.
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// When set, that entry keeps the accent colour even when it is not centred.
  final int? accentIndex;

  /// Repeat [entries] so the wheel can scroll indefinitely.
  final bool loop;

  /// Relative width of the column inside [SharedBandWheelRow].
  ///
  /// Lower values render narrower. The default matches a regular column.
  final int flex;
}

/// Number of repeated copies used to fake an endless cyclic wheel. The wheel
/// recentres on the middle copy when a scroll ends, so the ends stay invisible.
const int kWheelLoopCopies = 5;

/// First raw index of the middle copy in a repeated list of [count] entries.
int loopedWheelOrigin(int count) => count * (kWheelLoopCopies ~/ 2);

/// Raw index in the repeated list that shows source entry [sourceIndex].
int rawWheelIndex(int sourceIndex, int count) {
  if (count <= 0) return 0;
  return loopedWheelOrigin(count) + sourceIndex % count;
}

/// Source entry index for [rawIndex] in a repeated list of [count] entries.
int sourceWheelIndex(int rawIndex, int count) {
  if (count <= 0) return 0;
  return rawIndex % count;
}

/// The flat, low-emphasis band painted once behind a group of wheels.
BoxDecoration sharedWheelBandDecoration(ColorScheme scheme) => BoxDecoration(
  color: scheme.surfaceContainerHighest,
  borderRadius: BorderRadius.circular(DsRadius.r16),
);

/// Selection tick for touch platforms only. Desktop and web never call the
/// haptics channel; failures are swallowed because haptics are best effort.
void wheelSelectionHaptic() {
  if (!AppPlatform.supportsHaptics || !AppFeedback.hapticsEnabled) return;
  unawaited(_selectionClick());
}

Future<void> _selectionClick() async {
  try {
    await HapticFeedback.selectionClick();
  } catch (_) {
    // Haptic feedback can be unavailable even on mobile.
  }
}

/// Adds mouse and trackpad drags to the platform scroll devices so wheels can
/// be dragged on desktop and web, not only flicked on touch screens.
class WheelDragScrollBehavior extends MaterialScrollBehavior {
  const WheelDragScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => <PointerDeviceKind>{
    ...super.dragDevices,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
  };
}

/// A single lazy, snapping wheel with one adjustable semantics node.
///
/// The selection band is drawn once by the parent group, not here. [itemStyle]
/// sets the base row style; the selected row is always emphasised with the
/// primary colour. [semanticsKey] is placed on the adjustable node so hosts and
/// tests can target it.
class BandWheel extends StatefulWidget {
  const BandWheel({
    super.key,
    required this.entries,
    required this.selectedIndex,
    required this.onSelected,
    required this.itemExtent,
    required this.height,
    required this.semanticsLabel,
    this.accentIndex,
    this.itemStyle,
    this.loop = false,
    this.semanticsKey,
    this.onSelectedTap,
  });

  final List<WheelEntry> entries;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final double itemExtent;
  final double height;
  final String semanticsLabel;
  final int? accentIndex;
  final TextStyle? itemStyle;
  final bool loop;
  final Key? semanticsKey;

  /// Called when the user taps the entry that is currently centred.
  ///
  /// Tapping any other entry only scrolls and selects it, so a host can open
  /// a detail picker from the selected value without hijacking scrolling.
  final VoidCallback? onSelectedTap;

  @override
  State<BandWheel> createState() => _BandWheelState();
}

class _BandWheelState extends State<BandWheel> {
  late final FixedExtentScrollController _controller;
  final FocusNode _focusNode = FocusNode(debugLabel: 'band-wheel');
  late int _rawSelected;
  late int _lastReported;
  bool _focused = false;
  bool _programmatic = false;
  int _scrollToken = 0;

  int get _count => widget.entries.length;
  int get _rawCount => widget.loop ? _count * kWheelLoopCopies : _count;

  int _clampSource(int index) => _count == 0 ? 0 : index.clamp(0, _count - 1);

  int _rawFor(int source) {
    if (_count == 0) return 0;
    final clamped = _clampSource(source);
    return widget.loop ? rawWheelIndex(clamped, _count) : clamped;
  }

  @override
  void initState() {
    super.initState();
    _rawSelected = _rawFor(widget.selectedIndex);
    _lastReported = _clampSource(widget.selectedIndex);
    _controller = FixedExtentScrollController(initialItem: _rawSelected);
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant BandWheel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedCount =
        oldWidget.entries.length != _count || oldWidget.loop != widget.loop;
    if (changedCount) {
      _lastReported = _clampSource(widget.selectedIndex);
      final target = _rawFor(widget.selectedIndex);
      _rawSelected = target;
      _scrollTo(target);
      return;
    }
    if (widget.selectedIndex == oldWidget.selectedIndex) return;
    _lastReported = _clampSource(widget.selectedIndex);
    if (_count == 0) return;
    // Scrolling this wheel reports the new source index first; do not fight
    // that gesture by animating back to the same value.
    if (sourceWheelIndex(_rawSelected, _count) == _lastReported) return;
    final target = _rawFor(widget.selectedIndex);
    _rawSelected = target;
    _scrollTo(target);
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    setState(() => _focused = _focusNode.hasFocus);
  }

  void _scrollTo(int raw) {
    if (_count == 0) return;
    final target = raw.clamp(0, _rawCount - 1);
    if (!_controller.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_controller.hasClients) return;
        _jumpTo(target);
      });
      return;
    }
    final duration = AppMotion.duration(context, DsMotion.normal);
    if (duration == Duration.zero) {
      _jumpTo(target);
      return;
    }
    final scrollGeneration = ++_scrollToken;
    _programmatic = true;
    _controller
        .animateToItem(target, duration: duration, curve: DsMotion.standard)
        .whenComplete(() {
          if (mounted && scrollGeneration == _scrollToken) {
            _programmatic = false;
          }
        });
  }

  void _jumpTo(int raw) {
    final scrollGeneration = ++_scrollToken;
    _programmatic = true;
    _controller.jumpToItem(raw);
    if (scrollGeneration == _scrollToken) {
      _programmatic = false;
    }
  }

  void _onSelectedItemChanged(int raw) {
    if (_count == 0 || raw < 0 || raw >= _rawCount) return;
    if (raw != _rawSelected) {
      setState(() => _rawSelected = raw);
    }
    if (_programmatic) return;
    final source = sourceWheelIndex(raw, _count);
    if (source == _lastReported) return;
    _lastReported = source;
    wheelSelectionHaptic();
    widget.onSelected(source);
  }

  void _select(int raw) {
    if (_count == 0 || raw < 0 || raw >= _rawCount) return;
    _focusNode.requestFocus();
    final moved = raw != _rawSelected;
    if (moved) setState(() => _rawSelected = raw);
    final source = sourceWheelIndex(raw, _count);
    if (source != _lastReported) {
      _lastReported = source;
      wheelSelectionHaptic();
      widget.onSelected(source);
    }
    if (moved) _scrollTo(raw);
  }

  void _step(int delta) {
    if (_count < 2) return;
    final current = sourceWheelIndex(_rawSelected, _count);
    final next = widget.loop
        ? (current + delta) % _count
        : (current + delta).clamp(0, _count - 1);
    if (next == current) return;
    final target = widget.loop ? rawWheelIndex(next, _count) : next;
    _select(target);
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _step(-1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _step(1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _onScrollEnd(ScrollEndNotification notification) {
    if (!widget.loop || _count == 0 || !_controller.hasClients) return false;
    final origin = loopedWheelOrigin(_count);
    if (_rawSelected >= origin && _rawSelected < origin + _count) {
      return false;
    }
    final target = rawWheelIndex(
      sourceWheelIndex(_rawSelected, _count),
      _count,
    );
    if (target == _rawSelected) return false;
    // Rebuild so the centred copy carries the selected styling, then jump
    // without reporting because the source entry did not change.
    setState(() => _rawSelected = target);
    _jumpTo(target);
    return false;
  }

  Widget _buildEntry(BuildContext context, int raw, ColorScheme scheme) {
    final theme = Theme.of(context);
    final entry = widget.entries[sourceWheelIndex(raw, _count)];
    final selected = raw == _rawSelected;
    final accented = widget.accentIndex == sourceWheelIndex(raw, _count);
    final style = DsType.numeric(
      (widget.itemStyle ?? theme.textTheme.bodyLarge ?? const TextStyle())
          .copyWith(
            color: selected || accented
                ? scheme.primary
                : scheme.onSurfaceVariant,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
    );
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        if (entry.color != null) ...<Widget>[
          Container(
            width: DsSpace.x12,
            height: DsSpace.x12,
            decoration: BoxDecoration(
              color: entry.color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: DsSpace.x8),
        ],
        Flexible(
          child: Text(
            entry.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: style,
          ),
        ),
      ],
    );
    return InkWell(
      onTap: () {
        final centred = raw == _rawSelected;
        _select(raw);
        if (centred) widget.onSelectedTap?.call();
      },
      child: SizedBox(
        height: widget.itemExtent,
        child: Center(child: content),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final count = _count;
    final source = sourceWheelIndex(_rawSelected, _count);
    final selected = count == 0 ? null : widget.entries[source];
    final canIncrease = count > 1 && (widget.loop || source < count - 1);
    final canDecrease = count > 1 && (widget.loop || source > 0);
    final next = canIncrease ? widget.entries[(source + 1) % count] : null;
    final previous = canDecrease
        ? widget.entries[(source - 1 + count) % count]
        : null;
    final wheel = count == 0
        ? const SizedBox.shrink()
        : NotificationListener<ScrollEndNotification>(
            onNotification: _onScrollEnd,
            child: Focus(
              focusNode: _focusNode,
              onKeyEvent: _onKeyEvent,
              child: Listener(
                onPointerDown: (_) => _focusNode.requestFocus(),
                child: ScrollConfiguration(
                  behavior: const WheelDragScrollBehavior(),
                  child: ExcludeSemantics(
                    child: ListWheelScrollView.useDelegate(
                      controller: _controller,
                      physics: const FixedExtentScrollPhysics(),
                      itemExtent: widget.itemExtent,
                      diameterRatio: 2,
                      perspective: 0.01,
                      overAndUnderCenterOpacity: 1,
                      onSelectedItemChanged: _onSelectedItemChanged,
                      childDelegate: ListWheelChildBuilderDelegate(
                        childCount: _rawCount,
                        builder: (context, raw) =>
                            _buildEntry(context, raw, scheme),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
    return Semantics(
      key: widget.semanticsKey,
      container: true,
      label: widget.semanticsLabel,
      value: selected?.label,
      increasedValue: next?.label,
      decreasedValue: previous?.label,
      onIncrease: canIncrease ? () => _step(1) : null,
      onDecrease: canDecrease ? () => _step(-1) : null,
      child: SizedBox(
        height: widget.height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(DsRadius.r12),
            border: _focused
                ? Border.all(
                    color: scheme.primary.withValues(alpha: 0.55),
                    width: 1.5,
                  )
                : null,
          ),
          child: wheel,
        ),
      ),
    );
  }
}
