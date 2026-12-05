// Event colour-dot selector for quick-add. Dots are data-driven via
// [ColorDotSpec]; all chrome comes from the ambient theme.
import 'package:ephemeron/core/design/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// One selectable colour dot.
class ColorDotSpec {
  const ColorDotSpec({required this.id, required this.color});

  /// Stable identifier reported via [ColorDotsRow.onChanged].
  final String id;

  final Color color;
}

/// Horizontal row of colour circles.
///
/// [value] is the selected dot [ColorDotSpec.id] (null = none).
/// The selected dot shows a theme-primary ring and selected semantics.
class ColorDotsRow extends StatelessWidget {
  const ColorDotsRow({
    super.key,
    required this.value,
    required this.onChanged,
    required this.colors,
    this.semanticsLabel,
  });

  /// Selected dot id, or null for none.
  final String? value;

  final ValueChanged<String> onChanged;

  final List<ColorDotSpec> colors;

  /// Optional localized label for the row's semantics wrapper.
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    if (colors.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final scroll = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (var i = 0; i < colors.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: DsSpace.x4),
            _ColorDot(
              spec: colors[i],
              selected: value == colors[i].id,
              scheme: scheme,
              onTap: () => onChanged(colors[i].id),
            ),
          ],
        ],
      ),
    );
    if (semanticsLabel == null) return scroll;
    return Semantics(label: semanticsLabel, child: scroll);
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.spec,
    required this.selected,
    required this.scheme,
    required this.onTap,
  });

  final ColorDotSpec spec;
  final bool selected;
  final ColorScheme scheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: spec.id,
      child: InkWell(
        key: ValueKey<String>(spec.id),
        onTap: onTap,
        borderRadius: BorderRadius.circular(DsRadius.pill),
        child: Container(
          constraints: const BoxConstraints(
            minWidth: DsSpace.x48,
            minHeight: DsSpace.x48,
          ),
          alignment: Alignment.center,
          child: Container(
            padding: const EdgeInsets.all(DsSpace.x4),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: selected
                  ? Border.all(color: scheme.primary, width: 2)
                  : Border.all(color: Colors.transparent, width: 2),
            ),
            child: Container(
              width: DsSpace.x24,
              height: DsSpace.x24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: spec.color,
                border: Border.all(color: scheme.outlineVariant, width: 1),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
