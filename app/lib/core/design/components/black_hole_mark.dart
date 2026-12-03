// Pure black-hole mark used by the Ephemeron brand sync button. The
// continuous accretion flow runs only while [animating] is true; at idle the
// mark is fully static so no animation controller ticks.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

class BlackHoleMark extends StatefulWidget {
  const BlackHoleMark({super.key, this.size = 40, this.animating = false});

  final double size;
  final bool animating;

  @override
  State<BlackHoleMark> createState() => _BlackHoleMarkState();
}

class _BlackHoleMarkState extends State<BlackHoleMark>
    with SingleTickerProviderStateMixin {
  // One ticker for the whole state lifetime. Recreating the controller in
  // didUpdateWidget would create a second ticker and trip
  // SingleTickerProviderStateMixin whenever sync toggles more than once.
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncController();
  }

  @override
  void didUpdateWidget(covariant BlackHoleMark oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncController();
  }

  void _syncController() {
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final shouldAnimate = widget.animating && !reduce;
    if (shouldAnimate) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.reset();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => CustomPaint(
          size: Size.square(widget.size),
          painter: BlackHoleMarkPainter(t: reduce ? 0.0 : _controller.value),
        ),
      ),
    );
  }
}

class BlackHoleMarkPainter extends CustomPainter {
  const BlackHoleMarkPainter({required this.t});

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide / 2;

    // Asymmetric accretion disk arcs, animated only when t changes.
    final diskPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.16
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 3; i++) {
      final angle = t * 2 * math.pi + i * 1.1;
      diskPaint.color = Color.lerp(
        const Color(0xFF4A148C),
        const Color(0xFF1A237E),
        i / 2,
      )!;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: r * (0.72 - i * 0.08)),
        angle,
        math.pi * (1.1 + i * 0.25),
        false,
        diskPaint,
      );
    }

    // In-fall particle streaks.
    final streakPaint = Paint()
      ..strokeWidth = r * 0.06
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF90CAF9).withValues(alpha: 0.7);
    for (var i = 0; i < 6; i++) {
      final a = t * 2 * math.pi + i * (math.pi / 3);
      final start = Offset(
        center.dx + math.cos(a) * r * 0.92,
        center.dy + math.sin(a) * r * 0.92,
      );
      final end = Offset(
        center.dx + math.cos(a) * r * 0.55,
        center.dy + math.sin(a) * r * 0.55,
      );
      canvas.drawLine(start, end, streakPaint);
    }

    // Dark event horizon.
    final horizonPaint = Paint()..color = const Color(0xFF000000);
    canvas.drawCircle(center, r * 0.34, horizonPaint);
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.05
      ..color = const Color(0xFF263238);
    canvas.drawCircle(center, r * 0.34, rimPaint);
  }

  @override
  bool shouldRepaint(covariant BlackHoleMarkPainter oldDelegate) =>
      oldDelegate.t != t;
}
