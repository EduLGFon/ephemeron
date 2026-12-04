part of '../note_editor_screen.dart';

// Word/char count plus the autosave status label under the body.

/// Relative label for the last successful autosave. Calm under a minute,
/// minute-precision up to an hour, then hour/day precision so the label stays
/// short for notes left open for a long time.
String savedAgeLabel(DateTime savedAt, {DateTime? now}) {
  final elapsed = (now ?? DateTime.now()).difference(savedAt);
  if (elapsed.inMinutes < 1) return 'Saved just now';
  if (elapsed.inHours < 1) return 'Saved ${elapsed.inMinutes}m ago';
  if (elapsed.inDays < 1) return 'Saved ${elapsed.inHours}h ago';
  return 'Saved ${elapsed.inDays}d ago';
}

/// Injectable label builder so widget tests can pass a fake clock.
typedef SavedAgeLabelFn = String Function(DateTime savedAt, {DateTime? now});

/// Live "Saved Xm ago" text. Ticks on [tickInterval] (30 s by default, so
/// minute resolution) and rebuilds only this [Text], never the whole editor.
/// Text-only update: no animation, so reduced motion needs no extra handling.
class LiveSavedAgeLabel extends StatefulWidget {
  const LiveSavedAgeLabel({
    super.key,
    required this.savedAt,
    required this.prefix,
    this.clock,
    this.tickInterval = const Duration(seconds: 30),
    this.ageLabel,
    this.style,
  });

  final DateTime savedAt;
  final String prefix;
  final DateTime Function()? clock;
  final Duration tickInterval;
  final SavedAgeLabelFn? ageLabel;
  final TextStyle? style;

  @override
  State<LiveSavedAgeLabel> createState() => LiveSavedAgeLabelState();
}

class LiveSavedAgeLabelState extends State<LiveSavedAgeLabel> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(widget.tickInterval, (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(LiveSavedAgeLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tickInterval != oldWidget.tickInterval) {
      _timer?.cancel();
      _timer = Timer.periodic(widget.tickInterval, (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.clock?.call() ?? DateTime.now();
    final label = (widget.ageLabel ?? savedAgeLabel)(widget.savedAt, now: now);
    return Text(
      '${widget.prefix} - $label',
      key: const Key('note-save-status'),
      style: widget.style,
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.controller,
    required this.status,
    required this.lastSavedAt,
    required this.onRetry,
  });

  final TextEditingController controller;
  final _SaveStatus status;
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
        final failed = status == _SaveStatus.failed;
        final style = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: failed ? Theme.of(context).colorScheme.error : null,
        );
        final Widget statusText;
        if (status == _SaveStatus.saved && last != null) {
          statusText = LiveSavedAgeLabel(
            savedAt: last,
            prefix: prefix,
            style: style,
          );
        } else {
          final label = switch (status) {
            _SaveStatus.idle => 'Autosave on',
            _SaveStatus.saving => 'Saving...',
            _SaveStatus.saved => 'Saved',
            _SaveStatus.failed => 'Save failed',
          };
          statusText = Text(
            '$prefix - $label',
            key: const Key('note-save-status'),
            style: style,
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              Expanded(child: statusText),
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
