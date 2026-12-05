import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Ephemeron's ember accretion mark. Used by the boot gate, the app title
/// sync button, and the launcher artwork. The controller runs only while
/// [animating] and motion is allowed; otherwise the mark is static at t=0.
class EphemeronMark extends StatefulWidget {
  const EphemeronMark({super.key, this.size = 40, this.animating = true});

  final double size;
  final bool animating;

  @override
  State<EphemeronMark> createState() => _EphemeronMarkState();
}

class _EphemeronMarkState extends State<EphemeronMark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncController();
  }

  @override
  void didUpdateWidget(covariant EphemeronMark oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncController();
  }

  void _syncController() {
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final shouldAnimate = widget.animating && !reduce;
    if (shouldAnimate) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
      // Freeze at the current phase so a finished sync does not snap back to
      // the start. Reduced motion always shows the canonical first frame.
      if (reduce) _controller.value = 0;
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
          painter: EphemeronMarkPainter(t: reduce ? 0 : _controller.value),
        ),
      ),
    );
  }
}

class EphemeronMarkPainter extends CustomPainter {
  const EphemeronMarkPainter({required this.t});

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final turn = t * 2 * math.pi;

    final halo = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFFFF7A3D).withValues(alpha: 0.16),
          const Color(0xFFFF7A3D).withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, halo);

    _arc(
      canvas,
      center,
      radius * 0.89,
      turn,
      math.pi * 1.22,
      const Color(0xFFFF7A3D),
      math.max(1.2, radius * 0.034),
    );
    _arc(
      canvas,
      center,
      radius * 0.72,
      -turn * 1.32,
      math.pi * 0.96,
      const Color(0xFFFFB27A),
      math.max(1.1, radius * 0.024),
    );
    _arc(
      canvas,
      center,
      radius * 0.55,
      turn * 1.7,
      math.pi * 0.72,
      const Color(0xFFFFD7B4),
      math.max(1.0, radius * 0.017),
    );

    final particle = Paint()..color = const Color(0xCCFF9A5C);
    final particleRadius = math.max(1.0, radius * 0.016);
    for (var i = 0; i < 8; i++) {
      final angle = turn * (i.isEven ? 1 : -1) + i * math.pi / 4;
      final distance = radius * (0.96 - 0.34 * ((t + i * 0.13) % 1));
      final point =
          center + Offset(math.cos(angle), math.sin(angle)) * distance;
      canvas.drawCircle(point, particleRadius, particle);
    }

    canvas.drawCircle(
      center,
      radius * 0.285,
      Paint()..color = const Color(0xFF050505),
    );
    canvas.drawCircle(
      center,
      radius * 0.285,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.0, radius * 0.024)
        ..color = const Color(0xFFFF8A4C),
    );
    canvas.drawCircle(
      center + Offset(-radius * 0.045, -radius * 0.045),
      math.max(1.0, radius * 0.035),
      Paint()..color = const Color(0xB3FFD1A8),
    );
  }

  /// Loop-continuous particle position. Uses a sine radial pulse instead of
  /// a modulo sawtooth so the field has no teleport at the animation seam.
  static Offset particleOffset(double t, int index, double radius) {
    final turn = t * 2 * math.pi;
    final angle = turn * (index.isEven ? 1 : -1) + index * math.pi / 4;
    final distance = radius * (0.78 + 0.14 * math.sin(turn * 2 + index * 1.7));
    return Offset(math.cos(angle), math.sin(angle)) * distance;
  }

  void _arc(
    Canvas canvas,
    Offset center,
    double radius,
    double start,
    double sweep,
    Color color,
    double width,
  ) {
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      start,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant EphemeronMarkPainter oldDelegate) =>
      oldDelegate.t != t;
}
