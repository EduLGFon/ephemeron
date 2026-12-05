import 'package:ephemeron/core/design/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// A removable chip representing a committed quick-add token.
class TokenChip extends StatelessWidget {
  const TokenChip({
    super.key,
    required this.label,
    required this.onDeleted,
    this.accent = false,
  });

  final String label;
  final VoidCallback onDeleted;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = accent
        ? scheme.primaryContainer
        : scheme.surfaceContainerHighest;
    final foreground = accent ? scheme.onPrimaryContainer : scheme.onSurface;
    return Chip(
      label: Text(label, style: TextStyle(color: foreground)),
      backgroundColor: background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DsRadius.r8),
      ),
      deleteIcon: Icon(Icons.close, size: DsIcon.sm, color: foreground),
      onDeleted: onDeleted,
      deleteButtonTooltipMessage: MaterialLocalizations.of(context)
          .deleteButtonTooltip,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    );
  }
}
