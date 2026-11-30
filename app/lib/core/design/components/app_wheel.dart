// Shared vertical wheel selector and priority-flag visuals.
//
// [WheelSelector] replaces horizontal chip rows in editors: it is a compact,
// discrete vertical list whose current value is marked by fill, a check icon
// and selected semantics, so status never depends on colour alone.
//
// The colour/icon mapping for priority flags lives here (the design layer),
// while flag identity stays pure data in domain/tasks/eisenhower.dart. Both
// are intentionally public so feature code can render flags consistently.
import 'package:material_ui/material_ui.dart';

import '../../../domain/tasks/eisenhower.dart';
import '../tokens.dart';
import '../typography.dart';

/// One option in a [WheelSelector].
class WheelItem<T> {
  const WheelItem({
    required this.value,
    required this.label,
    this.icon,
    this.color,
    this.key,
    this.tooltip,
    this.showLabel = true,
  });

  final T value;
  final String label;
  final IconData? icon;
  final Color? color;

  /// Optional stable key for tests. Defaults to [ValueKey] of [value].
  final Key? key;
  final String? tooltip;

  /// When false, renders icon/color only; [label] remains the semantics name.
  final bool showLabel;
}

/// A compact, scrollable vertical selector of discrete options.
///
/// Tapping a row reports [onChanged]; the matching row is highlighted. The
/// wheel scrolls to keep the selected value in view when the parent rebuilds
/// with a new [value], and every row exposes button/selected semantics.
class WheelSelector<T> extends StatefulWidget {
  const WheelSelector({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    this.itemExtent = 48,
    this.height,
    this.semanticsLabel,
  });

  final List<WheelItem<T>> items;
  final T? value;
  final ValueChanged<T> onChanged;
  final double itemExtent;
  final double? height;
  final String? semanticsLabel;

  @override
  State<WheelSelector<T>> createState() => _WheelSelectorState<T>();
}

class _WheelSelectorState<T> extends State<WheelSelector<T>> {
  late final ScrollController _controller;

  int get _count => widget.items.length;

  int _index(T? value) {
    for (var i = 0; i < _count; i++) {
      if (widget.items[i].value == value) return i;
    }
    return -1;
  }

  @override
  void initState() {
    super.initState();
    final found = _index(widget.value);
    final initial = found < 0 ? 0 : found;
    _controller = ScrollController(
      initialScrollOffset: initial * widget.itemExtent,
    );
  }

  @override
  void didUpdateWidget(covariant WheelSelector<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value == oldWidget.value) return;
    final found = _index(widget.value);
    if (found < 0 || found >= _count || !_controller.hasClients) return;
    _controller.animateTo(
      found * widget.itemExtent,
      duration: DsMotion.fast,
      curve: DsMotion.standard,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_count == 0) return const SizedBox.shrink();
    final extent = widget.itemExtent;
    final height =
        widget.height ?? (_count * extent).clamp(extent, 264.0).toDouble();
    return Semantics(
      label: widget.semanticsLabel,
      child: SizedBox(
        height: height,
        child: ListView.builder(
          controller: _controller,
          itemExtent: extent,
          itemCount: _count,
          itemBuilder: (context, index) =>
              _buildRow(context, widget.items[index]),
        ),
      ),
    );
  }

  Widget _buildRow(BuildContext context, WheelItem<T> item) {
    final scheme = Theme.of(context).colorScheme;
    final selected = item.value == widget.value;
    final foreground = selected
        ? scheme.onSecondaryContainer
        : scheme.onSurface;
    final iconColor = selected ? scheme.primary : scheme.onSurfaceVariant;
    final row = Row(
      children: <Widget>[
        if (item.color != null) ...<Widget>[
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: item.color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: DsSpace.x8),
        ],
        if (item.icon != null) ...<Widget>[
          Icon(item.icon, size: DsIcon.sm, color: iconColor),
          if (item.showLabel) const SizedBox(width: DsSpace.x8),
        ],
        if (item.showLabel)
          Expanded(
            child: Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DsType.numeric(
                (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
                    .copyWith(color: foreground),
              ),
            ),
          )
        else
          const Spacer(),
        if (selected) Icon(Icons.check, size: DsIcon.sm, color: foreground),
      ],
    );
    final tile = Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: InkWell(
        key: item.key ?? ValueKey<T?>(item.value),
        onTap: () => widget.onChanged(item.value),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.x12),
          decoration: BoxDecoration(
            color: selected ? scheme.secondaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(DsRadius.r8),
          ),
          child: Center(child: row),
        ),
      ),
    );
    final message = item.tooltip;
    return message == null ? tile : Tooltip(message: message, child: tile);
  }
}

/// Visual identity of a priority flag: colour + icon + short label.
///
/// [color] is the stable identity swatch. [foreground] returns a
/// brightness-aware variant for text/icons that meets WCAG AA on the current
/// surface, so status never relies on a low-contrast decorative colour.
@immutable
class PriorityFlagStyle {
  const PriorityFlagStyle({
    required this.flag,
    required this.label,
    required this.color,
    required this.icon,
    Color? lightForeground,
    Color? darkForeground,
  }) : _lightForeground = lightForeground ?? color,
       _darkForeground = darkForeground ?? color;

  final PriorityFlag flag;
  final String label;

  /// Identity swatch colour (chip/dot). Not guaranteed to pass AA as text.
  final Color color;
  final IconData icon;
  final Color _lightForeground;
  final Color _darkForeground;

  /// AA-safe foreground for text/icons on [brightness] surfaces.
  Color foreground(Brightness brightness) =>
      brightness == Brightness.dark ? _darkForeground : _lightForeground;
}

/// Fixed palette shared by every flag rendering, keyed to stored priority.
/// Stored 4 = red Max, 3 = amber High, 2 = green Medium, 1 = blue Low,
/// 0 = gray Unclassified. [PriorityFlag.p1]..[PriorityFlag.p4] names stay for
/// compatibility; visible labels are names, not P-numbers. Flags keep the flag
/// shape and a semantics label always names the priority, so colour is never
/// the only signal. [color] is the exact identity swatch; [foreground] returns
/// a brightness-aware variant meeting WCAG AA on the current surface.
const Map<PriorityFlag, PriorityFlagStyle> priorityFlagStyles =
    <PriorityFlag, PriorityFlagStyle>{
      PriorityFlag.none: PriorityFlagStyle(
        flag: PriorityFlag.none,
        label: 'Unclassified',
        color: Color(0xFF757575), // gray
        icon: Icons.flag,
        lightForeground: Color(0xFF616161),
        darkForeground: Color(0xFFBDBDBD),
      ),
      PriorityFlag.p4: PriorityFlagStyle(
        flag: PriorityFlag.p4,
        label: 'Low',
        color: Color(0xFF1565C0), // blue (stored 1)
        icon: Icons.flag,
        lightForeground: Color(0xFF0D47A1),
        darkForeground: Color(0xFF90CAF9),
      ),
      PriorityFlag.p3: PriorityFlagStyle(
        flag: PriorityFlag.p3,
        label: 'Medium',
        color: Color(0xFF2E7D32), // green (stored 2)
        icon: Icons.flag,
        lightForeground: Color(0xFF1B5E20),
        darkForeground: Color(0xFFA5D6A7),
      ),
      PriorityFlag.p2: PriorityFlagStyle(
        flag: PriorityFlag.p2,
        label: 'High',
        color: Color(0xFFF9A825), // amber (stored 3)
        icon: Icons.flag,
        lightForeground: Color(0xFF8C5A00),
        darkForeground: Color(0xFFFFD54F),
      ),
      PriorityFlag.p1: PriorityFlagStyle(
        flag: PriorityFlag.p1,
        label: 'Max',
        color: Color(0xFFD32F2F), // red (stored 4)
        icon: Icons.flag,
        lightForeground: Color(0xFFC62828),
        darkForeground: Color(0xFFEF9A9A),
      ),
    };

/// Visual style for [flag].
PriorityFlagStyle priorityFlagStyle(PriorityFlag flag) =>
    priorityFlagStyles[flag] ?? priorityFlagStyles[PriorityFlag.none]!;

/// Style for a stored priority (0 none, 1 low .. 4 high).
PriorityFlagStyle styleForStoredPriority(int priority) =>
    priorityFlagStyle(priorityFlag(priority));

/// Style for a visual priority (0 none, 1 = P1 .. 4 = P4).
PriorityFlagStyle styleForVisualPriority(int visual) =>
    styleForStoredPriority(storedPriority(visual));

/// A coloured flag with an optional text label. Keeps the flag shape; the
/// label is never the only signal. [PriorityFlag.none] renders a gray flag for
/// Unclassified. Stored 4 Max, 3 High, 2 Medium, 1 Low, 0 Unclassified.
class AppPriorityFlag extends StatelessWidget {
  const AppPriorityFlag({
    super.key,
    required this.flag,
    this.label,
    this.dense = false,
    this.showLabel = false,
  });

  final PriorityFlag flag;
  final String? label;
  final bool dense;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final style = priorityFlagStyle(flag);
    final text = label ?? style.label;
    final size = dense ? 14.0 : DsIcon.sm;
    final fg = style.foreground(Theme.of(context).brightness);
    return Semantics(
      label: 'Priority $text',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(style.icon, size: size, color: fg),
          if (showLabel && text.isNotEmpty) ...<Widget>[
            const SizedBox(width: DsSpace.x4),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    (Theme.of(context).textTheme.labelSmall ??
                            const TextStyle())
                        .copyWith(color: fg),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
