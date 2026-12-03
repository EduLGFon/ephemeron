import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/components/black_hole_mark.dart';
import '../../features/sync/application/sync_providers.dart';
import '../../features/sync/data/sync_engine.dart';

class EphemeronBrandMark extends ConsumerStatefulWidget {
  const EphemeronBrandMark({super.key, this.size = 44});

  final double size;

  @override
  ConsumerState<EphemeronBrandMark> createState() => _EphemeronBrandMarkState();
}

class _EphemeronBrandMarkState extends ConsumerState<EphemeronBrandMark> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(combinedSyncStatusProvider);
    final syncing = _busy || status == SyncStatus.syncing;
    return Semantics(
      button: true,
      label: syncing ? 'Syncing' : 'Sync now',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () async {
          if (_busy || status == SyncStatus.syncing) return;
          setState(() => _busy = true);
          try {
            try {
              await ref.read(syncAllProvider)();
            } catch (error) {
              debugPrint('[sync] brand mark sync failed: $error');
            }
          } finally {
            if (mounted) setState(() => _busy = false);
          }
        },
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: BlackHoleMark(size: widget.size, animating: syncing),
          ),
        ),
      ),
    );
  }
}
