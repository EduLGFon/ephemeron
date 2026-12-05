import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design/components/ephemeron_mark.dart';

/// First-frame brand gate. Renders a lightweight animated mark over the app
/// while settings restore, then fades away. The mark owns one ticker; once the
/// gate is dismissed it is removed from the tree, so it costs nothing at idle.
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
    );
    _exit = AnimationController(vsync: this, duration: _exitDuration);
    if (!widget.enabled) {
      _done = true;
      return;
    }
    _intro.forward();
    _minTimer = Timer(_minVisible, () {
      _minElapsed = true;
      if (widget.ready) _dismiss();
    });
    _maxTimer = Timer(_maxVisible, _dismiss);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_done) return;
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduce) {
      _intro.value = 1;
      return;
    }
    if (!_intro.isAnimating && _intro.value == 0) _intro.forward();
  }

  @override
  void didUpdateWidget(covariant BootGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && !_done) {
      _done = true;
      _minTimer?.cancel();
      _maxTimer?.cancel();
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
    setState(() => _done = true);
  }

  @override
  void dispose() {
    _minTimer?.cancel();
    _maxTimer?.cancel();
    _intro.dispose();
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
                child: _BootScreen(intro: _intro, reduceMotion: reduce),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _BootScreen extends StatelessWidget {
  const _BootScreen({required this.intro, required this.reduceMotion});

  final Animation<double> intro;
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
                  EphemeronMark(size: 132, animating: !reduceMotion),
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
