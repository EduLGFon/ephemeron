// A single rounded selection band shared by a row of quick-add wheels.
//
// The band is painted once behind every column so the row reads as one
// control. Each column composes [BandWheel], a lazy snapping wheel with tap,
// drag, mouse-wheel and arrow-key support plus adjustable semantics.
import 'package:material_ui/material_ui.dart';

import '../../../../core/design/tokens.dart';
import 'wheel_items.dart';

/// Key of the single band drawn behind a [SharedBandWheelRow].
const Key kSharedWheelBandKey = ValueKey<String>('shared-wheel-band');

/// Stable key for the semantics node of column [index].
ValueKey<String> sharedWheelColumnKey(int index) =>
    ValueKey<String>('shared-wheel-column-$index');

/// A row of lazy wheels over one shared selection band.
///
/// Columns are sized by [WheelColumnSpec.flex]. Tapping a column label calls
/// [onTapColumn] with that column index when provided; tapping a wheel entry
/// only selects it and never opens the alternative.
class SharedBandWheelRow extends StatelessWidget {
  const SharedBandWheelRow({
    super.key,
    required this.columns,
    this.visibleRows = 3,
    this.height = 132,
    this.onTapColumn,
  }) : assert(visibleRows > 0, 'visibleRows must be positive'),
       assert(height > 0, 'height must be positive');

  final List<WheelColumnSpec> columns;
  final int visibleRows;

  /// Height of the wheel area, labels excluded.
  final double height;

  /// Called with the column index when its label is tapped.
  final ValueChanged<int>? onTapColumn;

  @override
  Widget build(BuildContext context) {
    if (columns.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final labelStyle = theme.textTheme.labelSmall ?? const TextStyle();
    final scaledLabelHeight =
        MediaQuery.textScalerOf(context).scale(labelStyle.fontSize ?? 11) *
        (labelStyle.height ?? 1.2);
    final labelHeight = scaledLabelHeight + DsSpace.x8;
    final itemExtent = height / visibleRows;
    return RepaintBoundary(
      child: SizedBox(
        height: labelHeight + height,
        child: Stack(
          children: <Widget>[
            Positioned(
              top: labelHeight + (height - itemExtent) / 2,
              left: 0,
              right: 0,
              height: itemExtent,
              child: IgnorePointer(
                child: Container(
                  key: kSharedWheelBandKey,
                  decoration: sharedWheelBandDecoration(scheme),
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                for (final (index, column) in columns.indexed)
                  Expanded(
                    flex: column.flex,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onTapColumn == null
                              ? null
                              : () => onTapColumn!(index),
                          child: SizedBox(
                            height: labelHeight,
                            child: Align(
                              alignment: Alignment.bottomLeft,
                              child: ExcludeSemantics(
                                child: Text(
                                  column.label.toUpperCase(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: labelStyle.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        BandWheel(
                          entries: column.entries,
                          selectedIndex: column.selectedIndex,
                          onSelected: column.onSelected,
                          itemExtent: itemExtent,
                          height: height,
                          loop: column.loop,
                          accentIndex: column.accentIndex,
                          semanticsLabel: column.label,
                          semanticsKey: sharedWheelColumnKey(index),
                          itemStyle: theme.textTheme.bodyLarge,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
