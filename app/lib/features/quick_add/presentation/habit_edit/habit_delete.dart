// Delete-with-undo for the FAB habit pane, ported from the legacy habit
// editor. The pending operation is cancellable for the six-second snackbar
// window, so the row is not mutated until the undo window expires.
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/sync/application/pending_operations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Stable key for the edit-mode delete affordance.
const Key kHabitDeleteKey = ValueKey<String>('habit-delete');

Future<bool> confirmHabitDelete(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Delete habit?'),
      content: const Text('This habit will be deleted.'),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(
            MaterialLocalizations.of(dialogContext).cancelButtonLabel,
          ),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

Future<void> deleteHabitWithUndo({
  required BuildContext context,
  required WidgetRef ref,
  required String habitId,
}) async {
  if (!await confirmHabitDelete(context)) return;
  final opId = await ref
      .read(pendingOperationsProvider)
      .scheduleHabitDelete(habitId);
  // Reset the pill to create mode: the habit is gone from the UI even while
  // its delete is buffered for undo.
  await ref.read(quickAddControllerProvider.notifier).open();
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(
    SnackBar(
      content: const Text('Habit deleted.'),
      duration: const Duration(seconds: 6),
      persist: false,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => ref.read(pendingOperationsProvider).cancel(opId),
      ),
    ),
  );
}
