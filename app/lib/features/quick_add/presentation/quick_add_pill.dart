import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';

import 'pill_shell.dart';

/// Shell-level signal to open the quick-add pill. Increment to request open.
final quickCreatePillRequestProvider = StateProvider<int>((ref) => 0);

class QuickAddPill extends StatelessWidget {
  const QuickAddPill({super.key});

  @override
  Widget build(BuildContext context) => const PillShell();
}
