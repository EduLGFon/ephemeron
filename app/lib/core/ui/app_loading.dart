// Ephemeral cold-start loading moment. Shown only while settings are still
// loading; never blocks the first frame and never loops. Transform/opacity
// only, 120-250 ms, reduced-motion aware.
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../power/power_saving_providers.dart';
import '../design/tokens.dart';
import 'app_motion.dart';

class AppLoadingMoment extends ConsumerWidget {
  const AppLoadingMoment({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reduced =
        AppMotion.reduced(context) ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (ref.watch(animationsDisabledProvider).value ?? false);

    final color = Theme.of(context).colorScheme.primary;
    final mark = SizedBox(
      width: 96,
      height: 96,
      child: Stack(
        alignment: Alignment.center,
        children: [
          for (var i = 0; i < 3; i++)
            if (reduced)
              ExcludeSemantics(
                child: CustomPaint(
                  size: const Size(96, 96),
                  painter: _LoadingMarkPainter(color: color, layer: i),
                ),
              )
            else
              MotionEnter(
                index: i,
                duration: DsMotion.normal,
                child: ExcludeSemantics(
                  child: CustomPaint(
                    size: const Size(96, 96),
                    painter: _LoadingMarkPainter(color: color, layer: i),
                  ),
                ),
              ),
        ],
      ),
    );

    return Semantics(
      label: 'Loading',
      child: Center(child: RepaintBoundary(child: mark)),
    );
  }
}

class _LoadingMarkPainter extends CustomPainter {
  const _LoadingMarkPainter({required this.color, required this.layer});

  final Color color;
  final int layer;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = 16.0 + layer * 16.0;
    final paint = Paint()
      ..color = color.withValues(alpha: 1 - layer * 0.22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      math.pi * (1.2 + 0.2 * layer),
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _LoadingMarkPainter old) =>
      old.color != color || old.layer != layer;
}
