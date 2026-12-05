import 'package:material_ui/material_ui.dart';

import '../../../../core/design/tokens.dart' show DsSpace, DsRadius;

class PresetRow<T> extends StatelessWidget {
  const PresetRow({
    super.key,
    required this.presets,
    required this.isActive,
    required this.onSelected,
    required this.labelOf,
  });

  final List<T> presets;
  final bool Function(T) isActive;
  final ValueChanged<T> onSelected;
  final String Function(T) labelOf;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: <Widget>[
          for (int i = 0; i < presets.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: DsSpace.x8),
            _PresetChip<T>(
              preset: presets[i],
              active: isActive(presets[i]),
              onSelected: onSelected,
              label: labelOf(presets[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _PresetChip<T> extends StatelessWidget {
  const _PresetChip({
    required this.preset,
    required this.active,
    required this.onSelected,
    required this.label,
  });

  final T preset;
  final bool active;
  final ValueChanged<T> onSelected;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      child: Material(
        color: active ? scheme.primaryContainer : scheme.surfaceContainerHigh,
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
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelLarge?.copyWith(
                color: active ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
