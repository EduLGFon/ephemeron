// Occurrence scope selector for the FAB event pane edit mode.
// Single/following/all map onto EditScope via notifier.setScope.
// The submit default (single for an occurrence, all for a series) lives in
// QuickAddController.submit; this widget only surfaces the choice.
import 'package:ephemeron/data/repositories/event_repository.dart'
    show EditScope;
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Scope picker shown when editing a recurring occurrence.
class EventScopeSelector extends ConsumerWidget {
  const EventScopeSelector({super.key, required this.current});

  /// Currently selected scope (state.scope or the submit default).
  final EditScope current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(quickAddControllerProvider.notifier);
    Widget chip(EditScope scope, String label, String key) {
      final selected = current == scope;
      return ChoiceChip(
        key: ValueKey<String>(key),
        label: Text(label),
        selected: selected,
        onSelected: (_) => notifier.setScope(scope),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Which events?'),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            chip(EditScope.single, 'This event', 'event-scope-single'),
            chip(
              EditScope.following,
              'This and following events',
              'event-scope-following',
            ),
            chip(EditScope.all, 'All events', 'event-scope-all'),
          ],
        ),
      ],
    );
  }
}
