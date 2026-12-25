// Responsive 2x2 matrix board: four equal fields plus a separate tray for
// tasks that no field claims. Task rows open the editor on tap. In priority
// mode rows can be long-pressed and dragged between fields and the tray, and
// every row carries a complete control.
//
// The board fills the available height on tall screens and falls back to an
// outer scroll on short ones, so quadrant content never forces an overflow.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/components/app_surface.dart';
import '../../../core/design/components/app_wheel.dart';
import '../../../core/design/tokens.dart';
import '../../../core/design/typography.dart';
import '../../../data/drift/app_database.dart';
import '../../../domain/tasks/eisenhower.dart';
import '../application/tasks_providers.dart';
import 'matrix_task_row.dart';

part 'matrix_board/drop_zone.dart';
part 'matrix_board/field.dart';
part 'matrix_board/tray.dart';

const double _gap = DsSpace.x4;
// Tight gap between compact task rows so more rows fit per field.
const double _rowGap = 2;
// Compact unclassified tray cap; populated trays scroll inside it.
const double _trayMaxHeight = 96;
const double _trayGap = DsSpace.x8;
// Clearance under the tray for the 48dp quick-add pill and its margin.
const double _fabClearance = 72;

/// Effective text scale relative to the 14sp body size, clamped for tray caps.
double _textScaleFactor(BuildContext context) {
  final scaledBody = MediaQuery.textScalerOf(context).scale(14.0);
  return scaledBody > 0 ? scaledBody / 14.0 : 1.0;
}

class MatrixBoardField {
  const MatrixBoardField({
    required this.id,
    required this.title,
    required this.tasks,
    this.priority,
  });

  final String id;
  final String title;
  final List<Task> tasks;

  /// Stored priority (1-4) for priority-mode bucket headers.
  final int? priority;
}

/// Priority value stored for a field id: p1 maps to 4 and p4 to 1.
int _dropPriority(String fieldId) => switch (fieldId) {
  'p1' => 4,
  'p2' => 3,
  'p3' => 2,
  'p4' => 1,
  'doFirst' => 4,
  'schedule' => 3,
  'delegate' => 2,
  'eliminate' => 1,
  _ => 0,
};

class MatrixBoard extends StatelessWidget {
  const MatrixBoard({
    super.key,
    required this.fields,
    required this.unclassified,
    required this.mode,
  });

  final List<MatrixBoardField> fields;
  final List<Task> unclassified;
  final MatrixMode mode;

  bool get _dragEnabled => true;

  Widget _field(int index) => _MatrixField(
    key: ValueKey(fields[index].id),
    fields[index],
    dragEnabled: _dragEnabled,
    dropPriority: _dropPriority(fields[index].id),
    mode: mode,
  );

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Taller quadrants: derive height from the viewport so the 2x2 board
          // fills the available space above the tray and FAB clearance; the
          // 160px floor keeps short viewports scrolling without overflow.
          final trayScale = _textScaleFactor(context).clamp(1.0, 2.0);
          final reserve =
              _gap + _trayGap + _trayMaxHeight * trayScale + _fabClearance;
          final available = constraints.maxHeight - reserve;
          final cellHeight = available < 320.0 ? 160.0 : available / 2;
          return SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: _fabClearance),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: cellHeight * 2 + _gap,
                  child: Column(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Expanded(child: _field(0)),
                            const SizedBox(width: _gap),
                            Expanded(child: _field(1)),
                          ],
                        ),
                      ),
                      const SizedBox(height: _gap),
                      Expanded(
                        child: Row(
                          children: [
                            Expanded(child: _field(2)),
                            const SizedBox(width: _gap),
                            Expanded(child: _field(3)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: _trayGap),
                _UnclassifiedTray(
                  key: ValueKey('matrix-unclassified-${mode.name}'),
                  tasks: unclassified,
                  dragEnabled: _dragEnabled,
                  mode: mode,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Flat card shell shared by the quadrants and the tray. A transparent 2px
/// ring keeps the drop hover state from shifting layout.
class _MatrixSurface extends StatelessWidget {
  const _MatrixSurface({
    super.key,
    required this.child,
    required this.hovering,
    this.constraints,
    this.priority,
  });

  final Widget child;
  final bool hovering;
  final BoxConstraints? constraints;
  final int? priority;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;
    // The drag hover ring is an instant overlay: no press-scale or hover
    // animation, while the card's layout stays identical in every state.
    final p = priority;
    final style = (p != null && p > 0) ? styleForStoredPriority(p) : null;
    final borderColor = style?.foreground(brightness);
    Widget surface = Stack(
      children: [
        AppSurface(
          tonal: true,
          border: borderColor == null,
          padding: const EdgeInsets.fromLTRB(
            DsSpace.x4,
            DsSpace.x4,
            DsSpace.x8,
            DsSpace.x4,
          ),
          child: child,
        ),
        if (borderColor != null)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(DsRadius.r16),
                  border: Border.all(color: borderColor, width: 1.0),
                ),
              ),
            ),
          ),
        if (hovering)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(DsRadius.r16),
                  border: Border.all(color: scheme.primary, width: 2),
                ),
              ),
            ),
          ),
      ],
    );
    surface = RepaintBoundary(child: surface);
    // Height caps sit outside the surface so the inner list stays constrained
    // for every frame when the tray becomes populated.
    final constraints = this.constraints;
    if (constraints != null) {
      surface = ConstrainedBox(constraints: constraints, child: surface);
    }
    return surface;
  }
}

class _FieldHeader extends StatelessWidget {
  const _FieldHeader({
    required this.title,
    required this.count,
    this.countKey,
    this.priority,
  });

  final String title;
  final int count;
  final Key? countKey;
  final int? priority;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final p = priority;
    final countStyle = DsType.numeric(
      (theme.textTheme.labelMedium ?? const TextStyle()).copyWith(
        color: scheme.onSurfaceVariant,
      ),
    );
    final countPainter = TextPainter(
      text: TextSpan(text: '$count', style: countStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final countInset = countPainter.width + DsSpace.x4;
    countPainter.dispose();
    return Stack(
      alignment: AlignmentDirectional.center,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: countInset),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 1,
              softWrap: false,
              style: theme.textTheme.titleSmall?.copyWith(
                color: p != null && p > 0
                    ? styleForStoredPriority(p).foreground(theme.brightness)
                    : scheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Text('$count', key: countKey, style: countStyle),
        ),
      ],
    );
  }
}
