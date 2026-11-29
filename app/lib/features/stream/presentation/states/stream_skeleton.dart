// Local loading skeleton for GENUINELY REMOTE content only. Never use this for
// local Drift data: offline-first means local data renders instantly without
// a spinner. Tonal blocks fade in once (<=180ms) then settle; no idle frames.
// Reduced motion renders the final state immediately.
import 'package:material_ui/material_ui.dart';

import '../../../../../core/design/tokens.dart';
import '../../../../../core/ui/app_motion.dart';

class StreamSkeleton extends StatefulWidget {
  const StreamSkeleton({super.key, this.itemCount = 3});

  final int itemCount;

  @override
  State<StreamSkeleton> createState() => _StreamSkeletonState();
}

class _StreamSkeletonState extends State<StreamSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: DsMotion.normal,
  );
  late final Animation<double> _fade = _controller.drive(
    Tween<double>(
      begin: 0.35,
      end: 1,
    ).chain(CurveTween(curve: DsMotion.decelerate)),
  );

  bool? _reduced;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = AppMotion.reduced(context);
    if (_reduced == reduced) return;
    _reduced = reduced;
    if (reduced) {
      _controller.stop();
      _controller.value = 1;
    } else {
      _controller
        ..value = 0
        ..forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: FadeTransition(
        opacity: _fade,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < widget.itemCount; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            height: 12,
                            color: scheme.surfaceContainerHighest,
                          ),
                          const SizedBox(height: 6),
                          FractionallySizedBox(
                            widthFactor: 0.6,
                            alignment: Alignment.centerLeft,
                            child: Container(
                              height: 10,
                              color: scheme.surfaceContainerHighest,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
