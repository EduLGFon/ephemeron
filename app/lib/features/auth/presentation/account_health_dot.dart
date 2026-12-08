// Small account health dot shared by Settings and the Accounts screen.
// Colour is never the only signal: the dot carries a semantics label and the
// row also states "Reconnect required" / offers a Reconnect action.
import 'package:material_ui/material_ui.dart';

import '../../sync/application/sync_providers.dart';

class AccountHealthDot extends StatelessWidget {
  const AccountHealthDot({super.key, required this.health, this.size = 8});

  final AccountHealth health;
  final double size;

  static const Color healthyColor = Color(0xFF43A047);

  static String labelFor(AccountHealth health) => switch (health) {
    AccountHealth.healthy => 'Account healthy',
    AccountHealth.needsReconnect => 'Account needs reconnect',
    AccountHealth.none => 'No account connected',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = switch (health) {
      AccountHealth.healthy => healthyColor,
      AccountHealth.needsReconnect => scheme.error,
      AccountHealth.none => scheme.outline,
    };
    return Semantics(
      label: labelFor(health),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }
}
