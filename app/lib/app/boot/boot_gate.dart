import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// First-frame brand gate. Renders a lightweight animated mark over the app
/// while settings restore, then fades away. The trace is a single painter and
/// two controllers; once dismissed it is removed from the tree, so it costs
/// nothing at idle.
class BootGate extends StatefulWidget {
  const BootGate({
    super.key,
    required this.ready,
    required this.child,
    this.enabled = true,
  });

  final bool ready;
  final Widget child;

  /// Disable for direct routes such as a cold-start alarm ring.
  final bool enabled;

  @override
  State<BootGate> createState() => _BootGateState();
}

class _BootGateState extends State<BootGate> with TickerProviderStateMixin {
  static const Duration _minVisible = Duration(milliseconds: 450);
  static const Duration _maxVisible = Duration(milliseconds: 2600);
  static const Duration _exitDuration = Duration(milliseconds: 240);

  late final AnimationController _intro;
  late final AnimationController _orbit;
  late final AnimationController _exit;
  Timer? _minTimer;
  Timer? _maxTimer;
  bool _minElapsed = false;
  bool _dismissing = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _intro = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    )..forward();
    _orbit = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    );
    _exit = AnimationController(vsync: this, duration: _exitDuration);
    if (!widget.enabled) {
      _done = true;
      return;
    }
    _minTimer = Timer(_minVisible, () {
      _minElapsed = true;
      if (widget.ready) _dismiss();
    });
    _maxTimer = Timer(_maxVisible, _dismiss);
    if (widget.ready && _minElapsed) _dismiss();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_done) return;
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduce) {
      _intro.value = 1;
      _orbit.stop();
      _orbit.value = 0;
      return;
    }
    if (!_intro.isAnimating && _intro.value == 0) _intro.forward();
    if (!_orbit.isAnimating) _orbit.repeat();
  }

  @override
  void didUpdateWidget(covariant BootGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && !_done) {
      _done = true;
      _minTimer?.cancel();
      _maxTimer?.cancel();
      _orbit.stop();
      return;
    }
    if (widget.ready && _minElapsed) _dismiss();
  }

  Future<void> _dismiss() async {
    if (_dismissing || _done || !mounted) return;
    _dismissing = true;
    _minTimer?.cancel();
    _maxTimer?.cancel();
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduce) {
      _exit.value = 1;
    } else {
      try {
        await _exit.forward();
      } catch (_) {
        // Disposed mid-fade: the gate is already gone.
        return;
      }
    }
    if (!mounted) return;
    _orbit.stop();
    setState(() => _done = true);
  }

  @override
  void dispose() {
    _minTimer?.cancel();
    _maxTimer?.cancel();
    _intro.dispose();
    _orbit.dispose();
    _exit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _done) return widget.child;
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        AbsorbPointer(
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.light,
              statusBarBrightness: Brightness.dark,
              systemNavigationBarColor: Color(0xFF090807),
              systemNavigationBarIconBrightness: Brightness.light,
            ),
            child: FadeTransition(
              opacity: Tween<double>(
                begin: 1,
                end: 0,
              ).animate(CurvedAnimation(parent: _exit, curve: Curves.easeOut)),
              child: ScaleTransition(
                scale: Tween<double>(begin: 1, end: 1.035).animate(
                  CurvedAnimation(parent: _exit, curve: Curves.easeOut),
                ),
                child: _BootScreen(
                  intro: _intro,
                  orbit: _orbit,
                  reduceMotion: reduce,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _BootScreen extends StatelessWidget {
  const _BootScreen({
    required this.intro,
    required this.orbit,
    required this.reduceMotion,
  });

  final Animation<double> intro;
  final Animation<double> orbit;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF090807),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -0.12),
                radius: 1.15,
                colors: [
                  Color(0xFF1B0F09),
                  Color(0xFF0C0907),
                  Color(0xFF060505),
                ],
                stops: [0, 0.48, 1],
              ),
            ),
          ),
          Positioned(
            left: -120,
            top: -140,
            child: _Glow(
              size: 360,
              color: const Color(0xFFFF7A3D),
              opacity: 0.10,
            ),
          ),
          Positioned(
            right: -180,
            bottom: -200,
            child: _Glow(
              size: 420,
              color: const Color(0xFFFFB27A),
              opacity: 0.06,
            ),
          ),
          Center(
            child: AnimatedBuilder(
              animation: intro,
              builder: (context, child) {
                final v = Curves.easeOutCubic.transform(intro.value);
                return Opacity(
                  opacity: v,
                  child: Transform.translate(
                    offset: Offset(0, 14 * (1 - v)),
                    child: Transform.scale(
                      scale: 0.94 + 0.06 * v,
                      child: child,
                    ),
                  ),
                );
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _BootMark(orbit: orbit, reduceMotion: reduceMotion),
                  const SizedBox(height: 28),
                  const Text(
                    'Ephemeron',
                    style: TextStyle(
                      fontFamily: 'Fraunces',
                      fontSize: 30,
                      height: 1,
                      letterSpacing: 0.4,
                      color: Color(0xFFF6E9DC),
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'LOCAL-FIRST',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 3.4,
                      color: Color(0xFFB99C86),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.size, required this.color, required this.opacity});

  final double size;
  final Color color;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              color.withValues(alpha: opacity),
              color.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    );
  }
}

class _BootMark extends StatelessWidget {
  const _BootMark({required this.orbit, required this.reduceMotion});

  final Animation<double> orbit;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: orbit,
        builder: (context, _) => CustomPaint(
          size: const Size.square(132),
          painter: _BootMarkPainter(t: reduceMotion ? 0 : orbit.value),
        ),
      ),
    );
  }
}

class _BootMarkPainter extends CustomPainter {
  const _BootMarkPainter({required this.t});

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
      radius * 0.034,
    );
    _arc(
      canvas,
      center,
      radius * 0.72,
      -turn * 1.32,
      math.pi * 0.96,
      const Color(0xFFFFB27A),
      radius * 0.024,
    );
    _arc(
      canvas,
      center,
      radius * 0.55,
      turn * 1.7,
      math.pi * 0.72,
      const Color(0xFFFFD7B4),
      radius * 0.017,
    );

    final particle = Paint()..color = const Color(0xCCFF9A5C);
    for (var i = 0; i < 8; i++) {
      final angle = turn * (i.isEven ? 1 : -1) + i * math.pi / 4;
      final distance = radius * (0.96 - 0.34 * ((t + i * 0.13) % 1));
      final point =
          center + Offset(math.cos(angle), math.sin(angle)) * distance;
      canvas.drawCircle(point, radius * 0.016, particle);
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
        ..strokeWidth = radius * 0.024
        ..color = const Color(0xFFFF8A4C),
    );
    canvas.drawCircle(
      center + Offset(-radius * 0.045, -radius * 0.045),
      radius * 0.035,
      Paint()..color = const Color(0xB3FFD1A8),
    );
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
  bool shouldRepaint(covariant _BootMarkPainter oldDelegate) =>
      oldDelegate.t != t;
}
