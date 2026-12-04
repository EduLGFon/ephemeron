part of '../quick_create_pill.dart';

/// Collapsed quick-create selector column widths. Wide selectors (for example
/// the hour + minute time pair) get a wider pill than single-value wheels.
const double _kPillSelectorWidth = 72;

const double _kPillWideSelectorWidth = 96;

/// Fullscreen quick-create selector column width.
const double _kFullscreenSelectorWidth = 88;

/// Labels configured on a selector's wheels. Only used for width measurement;
/// the wheel widgets stay the source of truth for what is displayed.
Iterable<String> _visibleWheelLabels(Widget wheel) sync* {
  if (wheel is WheelPicker) {
    for (final item in wheel.items) {
      if (item.showLabel) yield item.label;
    }
    return;
  }
  if (wheel is _MultiSelectWheel) {
    for (final item in wheel.items) {
      yield item.label;
    }
    return;
  }
  if (wheel is KeyedSubtree) {
    yield* _visibleWheelLabels(wheel.child);
    return;
  }
  if (wheel is Row) {
    for (final child in wheel.children) {
      yield* _visibleWheelLabels(child);
    }
  }
}

/// Minimum column width for one selector, measured at the current text scale.
/// A long option such as Unclassified must fit whole; fixed pill widths alone
/// would ellipsize it at 320dp with large text.
double _selectorMinWidth(BuildContext context, _PillSelector selector) {
  final theme = Theme.of(context);
  // Wheels cap their text scale with their row extent; measure at the same
  // capped scale so long labels fit instead of being ellipsized.
  final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4);
  final scaler = TextScaler.linear(scale);
  final direction = Directionality.maybeOf(context) ?? TextDirection.ltr;
  var widest = 0.0;
  void measure(String label, TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    widest = math.max(widest, painter.width);
  }

  measure(selector.label, theme.textTheme.labelSmall);
  for (final label in _visibleWheelLabels(selector.wheel)) {
    measure(label, theme.textTheme.bodyMedium);
  }
  // The centred wheel row is scaled up by kWheelPickerCenterScale and sits
  // inside the pill's horizontal padding; reserve both so nothing is clipped.
  return widest * kWheelPickerCenterScale + DsSpace.x8 * 2 + 8;
}

class _PillSelector {
  const _PillSelector({
    required this.label,
    required this.wheel,
    this.headerKey,
    this.wide = false,
  });

  final String label;
  final Widget wheel;
  final Key? headerKey;
  final bool wide;
}

extension _QuickCreatePillSelectors on _QuickCreatePillState {
  double _wheelExtent(BuildContext context) {
    final factor = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4);
    // Compact capsule rows at normal text; grow with text scale so 200% content
    // does not clip inside the 3-row wheel viewport.
    return math.max(38.0, 40.0 * factor);
  }

  Widget _buildSelectors(BuildContext context, ColorScheme scheme) {
    final selectors = _buildSelectorList(context);
    if (selectors.isEmpty) return const SizedBox.shrink();
    final minWidths = <double>[
      for (final selector in selectors) _selectorMinWidth(context, selector),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = DsSpace.x8;
        final textScale = MediaQuery.textScalerOf(context)
            .scale(1)
            .clamp(1.0, 1.4);
        const padding = EdgeInsets.fromLTRB(
          DsSpace.x8,
          0,
          DsSpace.x8,
          DsSpace.x8,
        );
        if (_fullscreen) {
          // Maximized: fill the width with as many equal columns as fit and
          // let Wrap decide the rows, so every option is on screen instead of
          // hidden at the end of a horizontal strip. Columns never get narrower
          // than their longest visible label (for example Unclassified).
          final availableWidth = math.max(
            0.0,
            constraints.maxWidth - DsSpace.x16,
          );
          final widest = minWidths.isEmpty ? 0.0 : minWidths.reduce(math.max);
          var perRow = math.max(
            1,
            math.min(
              6,
              (availableWidth /
                      math.max(widest, _kFullscreenSelectorWidth * textScale))
                  .floor(),
            ),
          );
          while (perRow > 1 &&
              (availableWidth - gap * (perRow - 1)) / perRow < widest) {
            perRow--;
          }
          final width = (availableWidth - gap * (perRow - 1)) / perRow;
          return Padding(
            padding: padding,
            child: Wrap(
              key: const ValueKey<String>('quick-create-selector-grid'),
              spacing: gap,
              runSpacing: DsSpace.x8,
              children: <Widget>[
                for (final selector in selectors)
                  SizedBox(
                    width: width,
                    child: _selectorColumn(selector, scheme),
                  ),
              ],
            ),
          );
        }
        final maxColumnWidth = math.max(
          1.0,
          constraints.maxWidth.isFinite
              ? constraints.maxWidth - DsSpace.x16
              : constraints.maxWidth,
        );
        return Padding(
          padding: padding,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (var i = 0; i < selectors.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: gap),
                  SizedBox(
                    width: math.min(
                      math.max(
                        (selectors[i].wide
                                ? _kPillWideSelectorWidth
                                : _kPillSelectorWidth) *
                            textScale,
                        minWidths[i],
                      ),
                      maxColumnWidth,
                    ),
                    child: _selectorColumn(selectors[i], scheme),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _selectorColumn(_PillSelector selector, ColorScheme scheme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          selector.label,
          key: selector.headerKey,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: (Theme.of(context).textTheme.labelSmall ?? const TextStyle())
              .copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: DsSpace.x4),
        Semantics(
          label: selector.label,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(DsRadius.pill),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x8),
              color: scheme.surfaceContainerLow,
              // Compact wheels cap their text scale with their row extent so
              // long labels stay whole inside a narrow pill.
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(
                    MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4),
                  ),
                ),
                child: selector.wheel,
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<_PillSelector> _buildSelectorList(BuildContext context) {
    final strings = QuickAddStrings.of(context);
    final extent = _wheelExtent(context);
    final selectors = <_PillSelector>[
      _PillSelector(
        label: strings.sectionType,
        headerKey: const ValueKey<String>('quick-create-kind-label'),
        wheel: WheelPicker<QuickCreateKind>(
          key: const ValueKey<String>('quick-create-kind-wheel'),
          items: <WheelItem<QuickCreateKind>>[
            for (final kind in QuickCreateKind.values)
              WheelItem<QuickCreateKind>(
                value: kind,
                label: _kindLabel(strings, kind),
                key: ValueKey<String>('quick-create-kind-${kind.name}'),
              ),
          ],
          value: _kind,
          onChanged: _selectKind,
          itemExtent: extent,
          semanticsLabel: strings.sectionType,
        ),
      ),
    ];
    switch (_kind) {
      case QuickCreateKind.task:
        selectors.addAll(_taskSelectors(context, strings, extent));
      case QuickCreateKind.event:
        selectors.addAll(_eventSelectors(context, strings, extent));
      case QuickCreateKind.habit:
        selectors.addAll(_habitSelectors(context, strings, extent));
      case QuickCreateKind.countdown:
        selectors.addAll(_countdownSelectors(context, strings, extent));
    }
    return selectors;
  }
}

/// A scrolling list that keeps several rows visible and toggles each row
/// independently. Used for weekday selection, where a single-value wheel would
/// lose the mask.
class _MultiSelectWheel<T> extends StatelessWidget {
  const _MultiSelectWheel({
    super.key,
    required this.items,
    required this.selected,
    required this.onToggle,
    required this.itemExtent,
    this.semanticsLabel,
  });

  final List<WheelItem<T>> items;
  final Set<T> selected;
  final ValueChanged<T> onToggle;
  final double itemExtent;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: semanticsLabel,
      child: SizedBox(
        height: itemExtent * kWheelPickerVisibleRows,
        child: ListView.builder(
          itemExtent: itemExtent,
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            final isSelected = selected.contains(item.value);
            return Semantics(
              button: true,
              selected: isSelected,
              label: item.label,
              child: InkWell(
                key: item.key,
                onTap: () => onToggle(item.value),
                child: SizedBox(
                  height: itemExtent,
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: isSelected ? 1.0 : kWheelPickerAdjacentOpacity,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOut,
                      child: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: isSelected
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
