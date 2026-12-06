import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/design/tokens.dart' show DsSpace, DsRadius;

class TypeSegment<T> {
  const TypeSegment({required this.value, required this.label});

  final T value;
  final String label;
}

class TypeSegmentedControl<T> extends StatelessWidget {
  const TypeSegmentedControl({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  final List<TypeSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 0.0;
        final minWidth = DsSpace.x48 * 2;
        final width = segments.isEmpty
            ? 0.0
            : math.max(available, segments.length * minWidth);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(DsRadius.r12),
              ),
              clipBehavior: Clip.antiAlias,
              child: Row(
                children: <Widget>[
                  for (int i = 0; i < segments.length; i++)
                    Expanded(
                      child: _Segment<T>(
                        segment: segments[i],
                        selected: segments[i].value == selected,
                        isFirst: i == 0,
                        isLast: i == segments.length - 1,
                        onChanged: onChanged,
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Segment<T> extends StatelessWidget {
  const _Segment({
    required this.segment,
    required this.selected,
    required this.isFirst,
    required this.isLast,
    required this.onChanged,
  });

  final TypeSegment<T> segment;
  final bool selected;
  final bool isFirst;
  final bool isLast;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: selected,
      label: segment.label,
      child: Material(
        color: selected ? scheme.primary : scheme.surface.withValues(alpha: 0),
        child: InkWell(
          onTap: () => onChanged(segment.value),
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpace.x8,
              vertical: DsSpace.x8,
            ),
            child: Text(
              segment.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelLarge?.copyWith(
                color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
