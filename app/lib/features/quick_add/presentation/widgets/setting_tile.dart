import 'package:material_ui/material_ui.dart';

import '../../../../core/design/tokens.dart' show DsSpace, DsRadius;

class SettingTile extends StatelessWidget {
  const SettingTile({
    super.key,
    required this.label,
    this.value,
    this.leading,
    this.trailing,
    this.onTap,
  });

  final String label;
  final Object? value;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    Widget? valueWidget;
    if (value is Widget) {
      valueWidget = value as Widget;
    } else if (value != null) {
      valueWidget = Text(
        value.toString(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
      );
    }

    final trailingChild = valueWidget == null && trailing == null
        ? null
        : ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.45,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (valueWidget != null) Flexible(child: valueWidget),
                if (valueWidget != null && trailing != null)
                  const SizedBox(width: DsSpace.x8),
                ?trailing,
              ],
            ),
          );

    return ListTile(
      dense: true,
      leading: leading,
      title: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: textTheme.bodyLarge?.copyWith(color: scheme.onSurface),
      ),
      trailing: trailingChild,
      onTap: onTap,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DsRadius.r12),
      ),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: DsSpace.x12,
        vertical: DsSpace.x4,
      ),
    );
  }
}
