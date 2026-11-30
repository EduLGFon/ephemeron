// Motion primitives shared by screens. Every animation goes through
// [AppMotion.duration] so the user's reduce-motion setting collapses it to
// zero consistently instead of each widget re-checking accessibility flags.
import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';

abstract final class AppMotion {
  /// Delay added per item for a staggered entrance.
  static const Duration staggerStep = Duration(milliseconds: 24);

  /// Upper bound for a staggered entrance so long lists never feel slow.
  static const Duration staggerMax = Duration(milliseconds: 180);

  /// True when the platform or app asks for reduced motion.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [base] unless reduced motion is on, in which case duration is zero.
  static Duration duration(BuildContext context, Duration base) =>
      reduced(context) ? Duration.zero : base;

  /// Entrance delay for [index], capped at [max]. Zero with reduced motion.
  static Duration stagger(
    BuildContext context,
    int index, {
    Duration step = staggerStep,
    Duration max = staggerMax,
  }) {
    if (reduced(context) || index <= 0) return Duration.zero;
    final delay = step * index;
    return delay > max ? max : delay;
  }
}

/// Fade plus a small upward slide and scale when the child changes. The
/// default [AnimatedSwitcher] layout stacks the outgoing child underneath, so
/// the switcher never collapses to zero height mid-transition. Callers must
/// key [child] so the switcher can tell updates apart.
class AppAnimatedSwitcher extends StatelessWidget {
  const AppAnimatedSwitcher({
    super.key,
    required this.child,
    this.duration = DsMotion.normal,
    this.curve = DsMotion.decelerate,
  });

  final Widget child;
  final Duration duration;
  final Curve curve;

  @override
  Widget build(BuildContext context) {
    final resolved = AppMotion.duration(context, duration);
    return AnimatedSwitcher(
      duration: resolved,
      switchInCurve: curve,
      switchOutCurve: curve,
      transitionBuilder: (child, animation) {
        final curved = CurvedAnimation(parent: animation, curve: curve);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.03),
              end: Offset.zero,
            ).animate(curved),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.995, end: 1).animate(curved),
              child: child,
            ),
          ),
        );
      },
      child: child,
    );
  }
}

/// One-shot entrance for list rows and sections: fade in with a 12px rise and
/// a 0.97 to 1 scale. Uses transform and opacity only, so it never animates
/// layout, and becomes a static child when reduced motion is on.
///
/// The tuned defaults keep the entrance inside the 120-250ms motion budget:
/// a 220ms fade plus slide, a 12px rise and a 0.97 start scale so the motion
/// reads as an actual lift instead of a near-invisible nudge.
class MotionEnter extends StatelessWidget {
  const MotionEnter({
    super.key,
    required this.child,
    this.index = 0,
    this.delay,
    this.duration = const Duration(milliseconds: 220),
    this.curve = DsMotion.decelerate,
    this.step = const Duration(milliseconds: 20),
    this.max = const Duration(milliseconds: 160),
  });

  final Widget child;

  /// Position used for [AppMotion.stagger] when [delay] is null.
  final int index;

  /// Explicit wait before the entrance starts. Overrides [index].
  final Duration? delay;

  /// Entrance duration; collapses to zero with reduced motion. Defaults to
  /// the tuned 220ms entrance duration.
  final Duration duration;

  final Curve curve;

  /// Per-item stagger step and cap used when [delay] is null.
  final Duration step;
  final Duration max;

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    var wait = reduced
        ? Duration.zero
        : delay ?? AppMotion.stagger(context, index, step: step, max: max);
    final baseFade = AppMotion.duration(context, duration);
    var total = wait + baseFade;
    // Keep the stagger delay intact, but cap the whole entrance (delay plus
    // fade) at DsMotion.slow so late items never exceed the 250 ms budget.
    if (!reduced && total > DsMotion.slow) {
      total = DsMotion.slow;
    }
    // Clamp the explicit delay so the delay fraction never exceeds 1.
    if (!reduced && wait > total) {
      wait = total;
    }
    final delayFraction = total == Duration.zero
        ? 0.0
        : wait.inMicroseconds / total.inMicroseconds;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: reduced ? 1 : 0, end: 1),
      duration: total,
      curve: Interval(delayFraction, 1, curve: curve),
      builder: (context, value, child) {
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, (1 - value) * 12),
            child: Transform.scale(scale: 0.97 + 0.03 * value, child: child),
          ),
        );
      },
      child: child,
    );
  }
}

/// Shrinks [child] slightly while pressed and shows ink feedback when it owns
/// the gesture. Pass [onTap] only when the child is not already tappable:
/// wrapping an existing InkWell with a second tap handler would double-fire.
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.scale = 0.97,
    this.borderRadius,
    this.semanticsLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double scale;
  final BorderRadius? borderRadius;
  final String? semanticsLabel;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (!mounted || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.duration(context, DsMotion.fast);
    final scaled = AnimatedScale(
      scale: _pressed ? widget.scale : 1,
      duration: duration,
      curve: DsMotion.decelerate,
      child: widget.child,
    );
    final onTap = widget.onTap;
    if (onTap == null) {
      // Scale-only wrapping around child-owned gestures (for example an
      // existing InkWell). Listener does not join the gesture arena, so it
      // observes the press without stealing taps.
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _setPressed(true),
        onPointerUp: (_) => _setPressed(false),
        onPointerCancel: (_) => _setPressed(false),
        child: scaled,
      );
    }

    final radius = widget.borderRadius;
    final content = Material(
      type: MaterialType.transparency,
      shape: radius == null
          ? null
          : RoundedRectangleBorder(borderRadius: radius),
      clipBehavior: radius == null ? Clip.none : Clip.antiAlias,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        onHighlightChanged: _setPressed,
        child: scaled,
      ),
    );
    final label = widget.semanticsLabel;
    if (label == null) return content;
    return Semantics(
      container: true,
      button: true,
      label: label,
      child: content,
    );
  }
}
