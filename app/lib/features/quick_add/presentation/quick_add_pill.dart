import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';

import '../application/quick_create_request.dart';
import 'pill_shell.dart';

/// Shell-level signal to open the quick-add pill. Increment to request open.
final quickCreatePillRequestProvider = StateProvider<int>((ref) => 0);

/// Typed open request. Replaces the int shim over one release.
final quickCreateRequestProvider = StateProvider<QuickCreateRequest?>(
  (ref) => null,
);

/// Whether the quick-add sheet is currently open. [PillShell] owns the
/// lifecycle and mirrors it here, so the shell FAB keeps hosting the open
/// sheet instead of hiding while the sheet's own pickers or dialogs
/// (PopupRoutes) are on top.
final quickCreatePillOpenProvider = StateProvider<bool>((ref) => false);

class QuickAddPill extends StatelessWidget {
  const QuickAddPill({super.key});

  @override
  Widget build(BuildContext context) => const PillShell();
}
