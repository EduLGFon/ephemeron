import 'package:material_ui/material_ui.dart';

import '../../../../core/design/tokens.dart' show DsSpace, DsRadius;

class ToggleTile extends StatelessWidget {
  const ToggleTile({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      toggled: value,
      label: label,
      child: SwitchListTile(
        title: Text(label),
        subtitle: subtitle == null ? null : Text(subtitle!),
        value: value,
        onChanged: onChanged,
        dense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: DsSpace.x12,
          vertical: DsSpace.x4,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DsRadius.r12),
        ),
      ),
    );
  }
}
