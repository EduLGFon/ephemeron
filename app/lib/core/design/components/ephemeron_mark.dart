import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Ephemeron's ember accretion mark. Used by the boot gate, the app title
/// sync button, and the launcher artwork. The controller runs only while
/// [animating] and motion is allowed; otherwise the mark settles to
/// [EphemeronMarkPainter.restPhase].
class EphemeronMark extends StatefulWidget {
  const EphemeronMark({
    super.key,
    this.size = 40,
    this.animating = true,
    this.intro = false,
  });

  final double size;
  final bool animating;

  /// Shorter loop period for the boot/intro mark so motion is visible inside
  /// the boot window. The compact brand mark keeps the default 2600ms loop.
  final bool intro;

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
    _controller.duration = Duration(milliseconds: widget.intro ? 1600 : 2600);
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final shouldAnimate = widget.animating && !reduce;
    if (shouldAnimate) {
      if (!_controller.isAnimating) {
        // Start from the documented rest phase so a fresh sync does not
        // visibly jump away from the idle frame.
        _controller.value = EphemeronMarkPainter.restPhase;
      }
      // Unconditional repeat: if a sync starts while the previous settle
      // animateTo is still running, this promotes it back to a loop instead
      // of leaving it frozen at the rest phase.
      _controller.repeat();
    } else {
      final wasAnimating = _controller.isAnimating;
      _controller.stop();
      // Settle deterministically on the documented rest frame. A short
      // animateTo avoids a hard snap when stopping mid-loop; an already-idle
      // controller is set directly so it does not drift on first build.
      if (reduce) {
        _controller.value = EphemeronMarkPainter.restPhase;
      } else if (wasAnimating) {
        try {
          _controller.animateTo(
            EphemeronMarkPainter.restPhase,
            duration: const Duration(milliseconds: 180),
          );
        } catch (_) {
          _controller.value = EphemeronMarkPainter.restPhase;
        }
      } else {
        _controller.value = EphemeronMarkPainter.restPhase;
      }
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
          painter: EphemeronMarkPainter(
            t: reduce ? EphemeronMarkPainter.restPhase : _controller.value,
          ),
        ),
      ),
    );
  }
}

class EphemeronMarkPainter extends CustomPainter {
  /// Deterministic rest frame used when the mark is not animating and under
  /// reduced motion. Picked as the most balanced of the sampled phases.
  static const double restPhase = 0.5;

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
