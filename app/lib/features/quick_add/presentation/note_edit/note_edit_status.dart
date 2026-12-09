import 'package:ephemeron/features/notes/presentation/markdown_preview.dart'
    show countWords;
import 'package:material_ui/material_ui.dart';

enum NoteSaveStatus { idle, saving, saved, failed }

/// Relative label for the last successful autosave.
String savedAgeLabel(DateTime savedAt, {DateTime? now}) {
  final elapsed = (now ?? DateTime.now()).difference(savedAt);
  if (elapsed.inMinutes < 1) return 'Saved just now';
  if (elapsed.inHours < 1) return 'Saved ${elapsed.inMinutes}m ago';
  if (elapsed.inDays < 1) return 'Saved ${elapsed.inHours}h ago';
  return 'Saved ${elapsed.inDays}d ago';
}

class NoteEditStatusLine extends StatelessWidget {
  const NoteEditStatusLine({
    super.key,
    required this.controller,
    required this.status,
    required this.lastSavedAt,
    required this.onRetry,
  });

  final TextEditingController controller;
  final NoteSaveStatus status;
  final DateTime? lastSavedAt;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final counts = countWords(value.text);
        final prefix = '${counts.words} words, ${counts.chars} chars';
        final last = lastSavedAt;
        final failed = status == NoteSaveStatus.failed;
        final style = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: failed ? Theme.of(context).colorScheme.error : null,
        );
        final label = switch (status) {
          NoteSaveStatus.idle => 'Autosave on',
          NoteSaveStatus.saving => 'Saving...',
          NoteSaveStatus.saved when last != null => savedAgeLabel(
            last,
            now: DateTime.now(),
          ),
          NoteSaveStatus.saved => 'Saved',
          NoteSaveStatus.failed => 'Save failed',
        };
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '$prefix - $label',
                  key: const Key('note-save-status'),
                  style: style,
                ),
              ),
              if (failed)
                TextButton(
                  key: const Key('note-save-retry'),
                  onPressed: onRetry,
                  child: const Text('Retry'),
                ),
            ],
          ),
        );
      },
    );
  }
}
