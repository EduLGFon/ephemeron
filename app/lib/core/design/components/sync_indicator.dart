// Compact sync status for app bars and sidebars. Every state has a distinct
// glyph and semantics text; the syncing arc loops while a sync is running and
// collapses to a static arc under reduced motion.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../ui/app_motion.dart';
import '../tokens.dart';

enum AppSyncState { synced, syncing, offline, attention }

class AppSyncIndicator extends StatefulWidget {
  const AppSyncIndicator({
    super.key,
    required this.state,
    this.onTap,
    this.label,
    this.compact = true,
    this.tooltip,
  });

  final AppSyncState state;
  final VoidCallback? onTap;
  final String? label;
  final bool compact;
  final String? tooltip;

  @override
  State<AppSyncIndicator> createState() => _AppSyncIndicatorState();
}

class _AppSyncIndicatorState extends State<AppSyncIndicator>
    with TickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: DsMotion.slow,
  );

  String get _stateLabel => switch (widget.state) {
    AppSyncState.synced => 'Synced',
    AppSyncState.syncing => 'Syncing',
    AppSyncState.offline => 'Offline',
    AppSyncState.attention => 'Needs attention',
  };

  bool get _reduced => AppMotion.reduced(context);

  @override
  void initState() {
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateAnimation();
  }

  @override
  void didUpdateWidget(covariant AppSyncIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateAnimation();
  }

  void _updateAnimation() {
    if (widget.state == AppSyncState.syncing && !_reduced) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else {
      _controller.stop();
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final displayLabel = widget.label ?? _stateLabel;
    final reduced = _reduced;

    final Widget icon = switch (widget.state) {
      AppSyncState.synced => SizedBox.square(
        dimension: DsIcon.md,
        child: Center(
          child: Icon(
            Icons.check_circle_outline,
            size: DsIcon.md,
            color: scheme.primary,
          ),
        ),
      ),
      AppSyncState.syncing => SizedBox.square(
        dimension: DsIcon.md,
        child: Center(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              final rotation = reduced ? 0.0 : _controller.value * math.pi * 2;
              return CustomPaint(
                size: const Size(DsIcon.md, DsIcon.md),
                painter: _SyncArcPainter(
                  color: scheme.primary,
                  rotation: rotation,
                ),
              );
            },
          ),
        ),
      ),
      AppSyncState.offline => SizedBox.square(
        dimension: DsIcon.md,
        child: Center(
          child: Icon(
            Icons.cloud_off_outlined,
            size: DsIcon.md,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
      AppSyncState.attention => SizedBox.square(
        dimension: DsIcon.md,
        child: Center(
          child: Icon(
            Icons.warning_amber_rounded,
            size: DsIcon.md,
            color: scheme.error,
          ),
        ),
      ),
    };

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        icon,
        if (!widget.compact) ...<Widget>[
          const SizedBox(width: DsSpace.x8),
          Flexible(
            child: Text(
              displayLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: widget.state == AppSyncState.attention
                    ? scheme.onSurface
                    : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ],
    );

    final onTap = widget.onTap;
    Widget body = onTap == null
        ? ConstrainedBox(
            constraints: BoxConstraints(minHeight: widget.compact ? 0 : 48),
            child: content,
          )
        : Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(DsRadius.pill),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.x8),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: content,
                  ),
                ),
              ),
            ),
          );

    final message = widget.tooltip;
    if (message != null) {
      body = Tooltip(message: message, child: body);
    }

    return Semantics(
      container: true,
      label: displayLabel,
      button: onTap != null,
      onTap: onTap,
      child: ExcludeSemantics(child: body),
    );
  }
}

class _SyncArcPainter extends CustomPainter {
  const _SyncArcPainter({required this.color, required this.rotation});

  final Color color;
  final double rotation;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(
      Rect.fromLTWH(2, 2, size.width - 4, size.height - 4),
      rotation - math.pi / 2,
      math.pi * 1.4,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _SyncArcPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.rotation != rotation;
  }
}
