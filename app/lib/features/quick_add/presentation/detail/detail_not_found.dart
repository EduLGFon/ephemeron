import 'package:material_ui/material_ui.dart';

/// Shared not-found state for detail panes: always exposes a labelled Close
/// action so a missing or externally deleted row can be dismissed visibly.
class DetailNotFound extends StatelessWidget {
  const DetailNotFound({super.key, required this.label, required this.onClose});

  final String label;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              icon: const Icon(Icons.close),
              tooltip: 'Close',
              onPressed: onClose,
            ),
          ),
          Text(label),
        ],
      ),
    );
  }
}
