// Adaptive navigation shell. One LayoutBuilder decides the layout for the
// whole navigation chrome, publishes it through AppLayoutScope, and never
// re-measures inside branch screens. On large screens as many destination
// buttons as fit are shown; the rest move to the More overflow.
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design/layout.dart';

import 'package:ephemeron/l10n/src/app_localizations.dart';

import '../../core/design/components/app_buttons.dart';
import '../../core/design/tokens.dart';
import '../../core/ui/app_motion.dart';
import '../../core/time/device_date_format.dart';
import 'destinations.dart';
import 'ephemeron_brand_mark.dart';
import 'modal_visibility.dart';
import '../../features/quick_add/presentation/quick_add_pill.dart';

/// Whether the floating quick-create pill should be visible. Scrolling down
/// hides it, scrolling up (or returning to the top) reveals it again.
/// Entering a destination also reveals it, and on screens with nothing to
/// scroll a vertical drag reveals it (see [_FabScrollAware]).
final fabVisibleProvider = StateProvider<bool>((ref) => true);

class _FabScrollAware extends ConsumerStatefulWidget {
  const _FabScrollAware({required this.child, required this.currentIndex});

  final Widget child;

  /// Index of the visible destination. A change means a new screen is on
  /// show, so the pill starts visible there even if the previous screen
  /// scrolled it away and the new screen cannot scroll at all.
  final int currentIndex;

  @override
  ConsumerState<_FabScrollAware> createState() => _FabScrollAwareState();
}

class _FabScrollAwareState extends ConsumerState<_FabScrollAware> {
  /// Cumulative vertical drag distance that counts as a reveal swipe on a
  /// screen that emits no scroll notifications.
  static const double _dragRevealThreshold = 18;

  int? _dragPointer;
  Offset? _dragStart;
  bool _scrolledDownDuringDrag = false;

  /// Signed scroll movement in the current direction. Compared against the
  /// 12px threshold cumulatively so a slow scroll (many small updates) hides
  /// and reveals just like a fast one.
  double _scrollDeltaAccum = 0;

  void _setFabVisible(bool visible) {
    if (ref.read(fabVisibleProvider) != visible) {
      ref.read(fabVisibleProvider.notifier).state = visible;
    }
  }

  @override
  void didUpdateWidget(covariant _FabScrollAware oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _setFabVisible(true);
      });
    }
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0;
      // Any downward scroll movement counts, not just a single update over
      // the hide threshold: a slow scroll emits many small positive deltas,
      // and must still suppress the reveal-on-release in [_finishDrag].
      if (delta > 0) {
        _scrolledDownDuringDrag = true;
        if (_scrollDeltaAccum < 0) _scrollDeltaAccum = 0;
        _scrollDeltaAccum += delta;
        if (_scrollDeltaAccum > 12) {
          _setFabVisible(false);
        }
      } else if (delta < 0) {
        if (_scrollDeltaAccum > 0) _scrollDeltaAccum = 0;
        _scrollDeltaAccum += delta;
        if (_scrollDeltaAccum < -12) {
          _setFabVisible(true);
        }
      }
    } else if (notification is ScrollStartNotification) {
      _scrollDeltaAccum = 0;
      if (notification.metrics.pixels <= 0) {
        _setFabVisible(true);
      }
    } else if (notification is ScrollEndNotification &&
        notification.metrics.pixels <= 0) {
      _setFabVisible(true);
    }
    return false;
  }

  /// A downward finger drag is the scroll-up gesture, so it reveals the pill
  /// immediately. This also covers non-scrollable screens, which emit no
  /// scroll notifications for the handler above to reveal on. A [Listener]
  /// is used instead of a gesture detector so the drag never competes with
  /// (or steals) a child scrollable's gesture.
  void _onPointerMove(PointerEvent event) {
    final start = _dragStart;
    if (start == null || event.pointer != _dragPointer) return;
    final delta = event.position - start;
    if (delta.dy <= _dragRevealThreshold) return;
    if (delta.dy.abs() <= delta.dx.abs()) return;
    _setFabVisible(true);
  }

  /// An upward finger drag ends a scroll-down on a scrollable screen (which
  /// must keep the pill hidden), but on a screen where nothing scrolled it
  /// is the only reveal gesture available, so reveal on release.
  void _finishDrag(PointerEvent event, {required bool revealUpwardDrag}) {
    final start = _dragStart;
    final pointer = _dragPointer;
    final scrolledDown = _scrolledDownDuringDrag;
    _dragPointer = null;
    _dragStart = null;
    _scrolledDownDuringDrag = false;
    if (start == null || event.pointer != pointer) return;
    final delta = event.position - start;
    if (delta.dy.abs() < _dragRevealThreshold) return;
    if (delta.dy.abs() <= delta.dx.abs()) return;
    if (delta.dy > 0) {
      _setFabVisible(true);
    } else if (revealUpwardDrag && !scrolledDown) {
      _setFabVisible(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) {
          _dragPointer = event.pointer;
          _dragStart = event.position;
          _scrolledDownDuringDrag = false;
          _scrollDeltaAccum = 0;
        },
        onPointerMove: _onPointerMove,
        onPointerUp: (event) => _finishDrag(event, revealUpwardDrag: true),
        onPointerCancel: (event) => _finishDrag(event, revealUpwardDrag: false),
        onPointerSignal: (event) {
          if (event is PointerScrollEvent && event.scrollDelta.dy < 0) {
            _setFabVisible(true);
          }
        },
        child: widget.child,
      ),
    );
  }
}

/// Adaptive navigation bar for switching between screens. [name] names the
/// bar for assistive technology; every destination keeps its own label.
class AdaptiveShell extends StatelessWidget {
  const AdaptiveShell({
    super.key,
    required this.currentIndex,
    required this.content,
    required this.primary,
    required this.secondary,
    required this.onDestinationSelected,
    required this.onMore,
    this.onMoreHidden,
    required this.onSettings,
    this.onSearch,
  });

  /// Semantic name of the navigation bar.
  static String nameOf(BuildContext context) {
    final loc = Localizations.of<AppLocalizations>(context, AppLocalizations);
    return loc?.shellScreensBar ?? 'Screens bar';
  }

  final int currentIndex;
  final Widget content;

  /// Primary destination ids (0..4) in persisted order.
  final List<int> primary;

  /// Secondary destination ids (5..7, plus 8 when Stream is enabled).
  final List<int> secondary;
  final ValueChanged<int> onDestinationSelected;
  final VoidCallback onMore;
  final void Function(List<int> hidden, bool showSettings)? onMoreHidden;
  final VoidCallback onSettings;
  final VoidCallback? onSearch;

  int get _primarySlot => primary.indexOf(currentIndex);

  /// All destination ids in persisted order. Large-screen layouts are not
  /// capped at [AppDestination.barSlotCount]; they show as many buttons as
  /// fit and keep the rest in More.
  List<int> get _orderedDestinations => <int>[...primary, ...secondary];

  /// Compact widths below this value cannot fit six labelled destinations.
  static const double _compactLabelMinWidth = 360;

  /// Compact text scaling above this value cannot fit six labelled
  /// destinations. The reference size is the label's 12dp base height.
  static const double _compactLabelMaxScaledHeight = 18;

  /// Vertical space one labelled destination occupies on a large-screen bar.
  static const double _largeScreenNavSlotExtent = 72;

  /// Trailing large-screen slots reserved after destinations: More + Settings.
  static const int _largeScreenReservedSlots = 2;

  @override
  Widget build(BuildContext context) {
    // The pill is a shell-level surface: while any pushed route (entity sheet,
    // notes editor) is on top the shell is no longer the current route, so the
    // FAB must not paint behind the modal.
    final routeCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    return MotionEnter(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final layout = layoutForWidth(constraints.maxWidth);
          return AppLayoutScope(
            layout: layout,
            child: switch (layout) {
              AppLayout.compact => _buildCompact(
                context,
                constraints,
                routeCurrent,
              ),
              AppLayout.medium => _buildMedium(
                context,
                constraints,
                routeCurrent,
              ),
              AppLayout.expanded => _buildExpanded(context, routeCurrent),
            },
          );
        },
      ),
    );
  }

  Widget _nameBar(String label, Widget child) => Semantics(
    label: label,
    container: true,
    explicitChildNodes: true,
    child: child,
  );

  Widget _buildCompact(
    BuildContext context,
    BoxConstraints constraints,
    bool routeCurrent,
  ) {
    final loc = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final moreLabel = loc?.moreTitle ?? 'More';
    final screensBarLabel = loc?.shellScreensBar ?? 'Screens bar';
    final slot = _primarySlot;
    // Six destinations on a narrow screen or with large text cannot fit their
    // labels: hide them instead of wrapping or clipping. The destinations keep
    // their tooltips and semantics, so every tab stays identifiable.
    final scaledLabelHeight = MediaQuery.textScalerOf(context).scale(12);
    final labelBehavior =
        constraints.maxWidth < _compactLabelMinWidth ||
            scaledLabelHeight > _compactLabelMaxScaledHeight
        ? NavigationDestinationLabelBehavior.alwaysHide
        : NavigationDestinationLabelBehavior.alwaysShow;
    return Scaffold(
      body: _FabScrollAware(currentIndex: currentIndex, child: content),
      floatingActionButton: _PillFab(show: routeCurrent),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      // NavigationBar wraps its content in a bottom SafeArea, so the selection
      // indicator stays above the system gesture inset.
      bottomNavigationBar: _nameBar(
        screensBarLabel,
        NavigationBar(
          labelBehavior: labelBehavior,
          selectedIndex: slot >= 0 ? slot : primary.length,
          onDestinationSelected: (index) {
            if (index >= primary.length) {
              final hidden = moreHiddenDestinationIds(
                AppLayout.compact,
                _orderedDestinations,
                primaryCount: primary.length,
              );
              if (onMoreHidden != null) {
                onMoreHidden!(hidden, true);
              } else {
                onMore();
              }
            } else {
              onDestinationSelected(primary[index]);
            }
          },
          destinations: <Widget>[
            for (var i = 0; i < primary.length; i++)
              NavigationDestination(
                key: ValueKey<String>('shell-dest-${primary[i]}'),
                icon: Icon(AppDestination.byId(primary[i]).icon),
                label: AppDestination.byId(primary[i]).label(context),
                tooltip:
                    '${AppDestination.byId(primary[i]).label(context)} (${i + 1})',
              ),
            NavigationDestination(
              key: const ValueKey<String>('shell-more'),
              icon: const Icon(Icons.more_horiz),
              label: moreLabel,
              tooltip: '$moreLabel (C)',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMedium(
    BuildContext context,
    BoxConstraints constraints,
    bool routeCurrent,
  ) {
    final loc = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final moreLabel = loc?.moreTitle ?? 'More';
    final settingsLabel = loc?.streamSettings ?? 'Settings';
    final screensBarLabel = loc?.shellScreensBar ?? 'Screens bar';
    final ordered = _orderedDestinations;
    final total = ordered.length;
    // Show as many screen buttons as fit in the available bar height; the
    // rest stay reachable through More. Reserve room for More + Settings.
    final mediaPadding = MediaQuery.paddingOf(context);
    final available =
        constraints.maxHeight - mediaPadding.vertical - DsSpace.x16;
    final slotCount = screensBarSlotCount(available, total);
    final visible = ordered.take(slotCount).toList(growable: false);
    final slot = visible.indexOf(currentIndex);
    // More is only a destination when some screens do not fit; when every
    // screen is already on the rail it would just duplicate visible tabs.
    final showMore = slotCount < total;
    final moreIndex = visible.length;
    final settingsIndex = showMore ? moreIndex + 1 : moreIndex;
    return Scaffold(
      body: Row(
        children: <Widget>[
          _nameBar(
            screensBarLabel,
            NavigationRail(
              selectedIndex: slot >= 0 ? slot : moreIndex,
              labelType: NavigationRailLabelType.all,
              minWidth: 80,
              // If rounding ever lets one extra slot through, scroll instead
              // of overflowing; hidden screens stay reachable through More.
              scrollable: true,
              onDestinationSelected: (index) {
                if (showMore && index == moreIndex) {
                  final hidden = moreHiddenDestinationIds(
                    AppLayout.medium,
                    ordered,
                    primaryCount: primary.length,
                    availableHeight: available,
                  );
                  if (onMoreHidden != null) {
                    onMoreHidden!(hidden, false);
                  } else {
                    onMore();
                  }
                } else if (index == settingsIndex) {
                  onSettings();
                } else {
                  onDestinationSelected(visible[index]);
                }
              },
              destinations: <NavigationRailDestination>[
                for (final id in visible)
                  NavigationRailDestination(
                    icon: Icon(AppDestination.byId(id).icon),
                    label: Text(AppDestination.byId(id).label(context)),
                  ),
                if (showMore)
                  NavigationRailDestination(
                    icon: const Icon(Icons.more_horiz),
                    label: Text(moreLabel),
                  ),
                NavigationRailDestination(
                  icon: const Icon(Icons.settings_outlined),
                  label: Text(settingsLabel),
                ),
              ],
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: _FabScrollAware(currentIndex: currentIndex, child: content),
          ),
        ],
      ),
      floatingActionButton: _PillFab(show: routeCurrent),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    );
  }

  Widget _buildExpanded(BuildContext context, bool routeCurrent) {
    final loc = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final screensBarLabel = loc?.shellScreensBar ?? 'Screens bar';
    return Scaffold(
      body: Row(
        children: <Widget>[
          SizedBox(
            width: 240,
            child: _nameBar(
              screensBarLabel,
              _Sidebar(
                currentIndex: currentIndex,
                primary: primary,
                secondary: secondary,
                onDestinationSelected: onDestinationSelected,
                onSettings: onSettings,
                onSearch: onSearch,
              ),
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: _FabScrollAware(currentIndex: currentIndex, child: content),
          ),
        ],
      ),
      floatingActionButton: _PillFab(show: routeCurrent),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    );
  }
}

/// Friendly alias; canonical name is [AdaptiveShell].
typedef ScreensBar = AdaptiveShell;

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.currentIndex,
    required this.primary,
    required this.secondary,
    required this.onDestinationSelected,
    required this.onSettings,
    this.onSearch,
  });

  final int currentIndex;
  final List<int> primary;
  final List<int> secondary;
  final ValueChanged<int> onDestinationSelected;
  final VoidCallback onSettings;
  final VoidCallback? onSearch;

  @override
  Widget build(BuildContext context) {
    final loc = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final searchLabel = loc?.searchTitle ?? 'Search';
    final moreLabel = loc?.moreTitle ?? 'More';
    final settingsLabel = loc?.streamSettings ?? 'Settings';
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SafeArea(
      key: const ValueKey<String>('shell-sidebar'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              DsSpace.x16,
              DsSpace.x16,
              DsSpace.x16,
              DsSpace.x8,
            ),
            child: Row(
              children: <Widget>[
                const EphemeronBrandMark(size: 48),
                const SizedBox(width: DsSpace.x12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Ephemeron',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: DsSpace.x4),
                      Text(
                        DeviceDateFormat.date(context, DateTime.now()),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onSearch != null)
                  AppIconButton(
                    key: const ValueKey<String>('shell-search'),
                    icon: Icons.search,
                    tooltip: searchLabel,
                    semanticLabel: searchLabel,
                    onPressed: onSearch,
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.x8,
                DsSpace.x16,
                DsSpace.x8,
                DsSpace.x8,
              ),
              children: <Widget>[
                for (final id in primary)
                  _SidebarTile(
                    id: id,
                    selected: currentIndex == id,
                    shortcut: '${primary.indexOf(id) + 1}',
                    onTap: () => onDestinationSelected(id),
                  ),
                if (secondary.isNotEmpty) ...<Widget>[
                  const SizedBox(height: DsSpace.x8),
                  _SidebarLabel(moreLabel),
                  for (final id in secondary)
                    _SidebarTile(
                      id: id,
                      selected: currentIndex == id,
                      onTap: () => onDestinationSelected(id),
                    ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(DsSpace.x8),
            child: _SidebarAction(
              key: const ValueKey<String>('shell-settings'),
              icon: Icons.settings_outlined,
              label: settingsLabel,
              onTap: onSettings,
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarLabel extends StatelessWidget {
  const _SidebarLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        DsSpace.x12,
        DsSpace.x8,
        DsSpace.x12,
        DsSpace.x4,
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

class _SidebarTile extends StatelessWidget {
  const _SidebarTile({
    required this.id,
    required this.selected,
    required this.onTap,
    this.shortcut,
  });

  final int id;
  final bool selected;
  final VoidCallback onTap;
  final String? shortcut;

  @override
  Widget build(BuildContext context) {
    final destination = AppDestination.byId(id);
    return _SidebarAction(
      key: ValueKey<String>('shell-dest-$id'),
      icon: destination.icon,
      label: destination.label(context),
      selected: selected,
      shortcut: shortcut,
      onTap: onTap,
    );
  }
}

class _SidebarAction extends StatelessWidget {
  const _SidebarAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.shortcut,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;
  final String? shortcut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = selected
        ? scheme.onSecondaryContainer
        : scheme.onSurface;
    final tile = Material(
      color: selected ? scheme.secondaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(DsRadius.r12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(DsRadius.r12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.x12),
            child: Row(
              children: <Widget>[
                Icon(icon, size: DsIcon.md, color: foreground),
                const SizedBox(width: DsSpace.x12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: foreground,
                    ),
                  ),
                ),
                if (shortcut != null)
                  Text(
                    shortcut!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return Tooltip(
      message: shortcut == null ? label : '$label ($shortcut)',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: tile,
      ),
    );
  }
}

/// Shell FAB slot for the quick-create pill.
///
/// Visible only while the shell route is current AND no modal (sheet,
/// dialog, menu) is open on any Navigator. Branch screens open sheets on
/// their nested Navigator without flipping the shell route's isCurrent, so
/// isCurrent alone lets the pill float over branch sheets. Watches
/// [modalVisibilityProvider], which a [ModalRouteObserver] on every GoRouter
/// Navigator keeps current. Hiding (not just dimming) also removes the
/// pill's dismiss barrier from the hit-test path above covered content.
///
/// While the quick-add sheet itself is open, the pill keeps hosting it even
/// when a picker/dialog the sheet opened (a PopupRoute) makes the shell route
/// no longer the top-most route or flips modal visibility: the open sheet must
/// survive, and the dialog renders above it. Only a closed pill hides.
class _PillFab extends ConsumerWidget {
  const _PillFab({required this.show});

  final bool show;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sheetOpen = ref.watch(quickCreatePillOpenProvider);
    if (!sheetOpen && !show) return const SizedBox.shrink();
    if (ref.watch(modalVisibilityProvider) && !sheetOpen) {
      return const SizedBox.shrink();
    }
    if (!ref.watch(fabVisibleProvider)) {
      return const SizedBox.shrink();
    }
    return const QuickAddPill();
  }
}

/// Number of destination buttons that fit on a large-screen navigation bar
/// with [availableHeight] space, out of [total]. Mirrors the layout: every
/// slot occupies [_largeScreenNavSlotExtent], room is reserved for the
/// trailing More + Settings slots, and at least one destination is kept.
/// Clamped to [total]; returns 0 when [total] is 0. Pure for testing.
int screensBarSlotCount(double availableHeight, int total) {
  if (total <= 0) return 0;
  if ((total + 1) * AdaptiveShell._largeScreenNavSlotExtent <=
      availableHeight) {
    return total;
  }
  final reserved =
      AdaptiveShell._largeScreenReservedSlots *
      AdaptiveShell._largeScreenNavSlotExtent;
  final fitting =
      ((availableHeight - reserved) / AdaptiveShell._largeScreenNavSlotExtent)
          .floor();
  return fitting.clamp(1, total).toInt();
}

List<int> legacyMoreHiddenIds({
  required List<int> secondary,
  required List<int> primary,
  required AppLayout layout,
  required double availableHeight,
}) {
  final ordered = <int>[...primary, ...secondary];
  return moreHiddenDestinationIds(
    layout,
    ordered,
    primaryCount: primary.length,
    availableHeight: availableHeight,
  );
}

List<int> moreHiddenDestinationIds(
  AppLayout layout,
  List<int> ordered, {
  int primaryCount = 5,
  double availableHeight = 0,
}) {
  switch (layout) {
    case AppLayout.compact:
      if (ordered.length <= primaryCount) return const <int>[];
      return List<int>.from(ordered.skip(primaryCount));
    case AppLayout.medium:
      final slotCount = screensBarSlotCount(availableHeight, ordered.length);
      return List<int>.from(ordered.skip(slotCount));
    case AppLayout.expanded:
      return const <int>[];
  }
}
