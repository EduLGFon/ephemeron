// Page and section headings. Headers switch to a stacked action row on narrow
// screens so large text scales cannot force a horizontal overflow.
import 'package:material_ui/material_ui.dart';

import '../layout.dart';
import '../tokens.dart';
import '../typography.dart';
import 'app_buttons.dart';

class EphemeronBrandScope extends InheritedWidget {
  const EphemeronBrandScope({
    super.key,
    required this.mark,
    required super.child,
  });

  final Widget mark;

  static EphemeronBrandScope? maybeOf(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<EphemeronBrandScope>();

  @override
  bool updateShouldNotify(EphemeronBrandScope old) => old.mark != mark;
}

class SearchActionScope extends InheritedWidget {
  // ignore: use_key_in_widget_constructors
  const SearchActionScope({required this.onSearch, required super.child});

  final VoidCallback onSearch;

  static SearchActionScope? maybeOf(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<SearchActionScope>();

  @override
  bool updateShouldNotify(SearchActionScope old) => old.onSearch != onSearch;
}

class AppPageHeader extends StatelessWidget {
  const AppPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.actions = const <Widget>[],
    this.padding,
    this.showSearch = true,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final List<Widget> actions;

  /// When false, the unified shell search action is not rendered even when a
  /// [SearchActionScope] is available.
  final bool showSearch;

  /// Overrides the default padding. When null, the top edge includes the
  /// status bar inset so page headers clear the system UI under AppPage, which
  /// does not pad the top itself.
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final layout = AppLayoutScope.maybeOf(context) ?? AppLayout.compact;
    final brandScope = EphemeronBrandScope.maybeOf(context);
    final scope = SearchActionScope.maybeOf(context);
    final showBrandMark =
        brandScope != null && layout != AppLayout.expanded && leading == null;
    final searchButton =
        (scope != null && showSearch && layout != AppLayout.expanded)
        ? AppIconButton(
            key: const ValueKey('page-search'),
            icon: Icons.search,
            tooltip: 'Search',
            semanticLabel: 'Search',
            onPressed: scope.onSearch,
          )
        : null;
    final resolvedPadding =
        padding ??
        EdgeInsets.fromLTRB(
          DsSpace.x16,
          MediaQuery.paddingOf(context).top + DsSpace.x12,
          DsSpace.x16,
          DsSpace.x8,
        );
    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        DefaultTextStyle.merge(
          style: theme.textTheme.headlineSmall?.copyWith(
            color: scheme.onSurface,
            fontWeight: FontWeight.w600,
          ),
          child: title,
        ),
        if (subtitle != null) ...<Widget>[
          const SizedBox(height: DsSpace.x4),
          DefaultTextStyle.merge(
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
            child: subtitle!,
          ),
        ],
      ],
    );
    final leadingWidget = leading;

    return Padding(
      padding: resolvedPadding,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stacked = constraints.maxWidth < 420;
          if (stacked) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (leadingWidget != null) ...<Widget>[
                      leadingWidget,
                      const SizedBox(width: DsSpace.x12),
                    ],
                    if (showBrandMark) ...<Widget>[
                      brandScope.mark,
                      const SizedBox(width: DsSpace.x12),
                    ],
                    Expanded(child: titleBlock),
                    if (searchButton != null) ...<Widget>[
                      const SizedBox(width: DsSpace.x8),
                      searchButton,
                    ],
                  ],
                ),
                if (actions.isNotEmpty) ...<Widget>[
                  const SizedBox(height: DsSpace.x8),
                  Wrap(
                    spacing: DsSpace.x4,
                    runSpacing: DsSpace.x4,
                    children: actions,
                  ),
                ],
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (leadingWidget != null) ...<Widget>[
                leadingWidget,
                const SizedBox(width: DsSpace.x12),
              ],
              if (showBrandMark) ...<Widget>[
                brandScope.mark,
                const SizedBox(width: DsSpace.x12),
              ],
              Expanded(child: titleBlock),
              if (actions.isNotEmpty) ...<Widget>[
                const SizedBox(width: DsSpace.x8),
                Row(mainAxisSize: MainAxisSize.min, children: actions),
              ],
              if (searchButton != null) ...<Widget>[
                const SizedBox(width: DsSpace.x8),
                searchButton,
              ],
            ],
          );
        },
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle({
    super.key,
    required this.title,
    this.count,
    this.action,
    this.description,
  });

  final String title;
  final int? count;
  final Widget? action;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final heading = Row(
      children: <Widget>[
        Flexible(
          child: Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (count != null) ...<Widget>[
          const SizedBox(width: DsSpace.x8),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpace.x8,
              vertical: 2,
            ),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(DsRadius.pill),
            ),
            child: Text(
              '$count',
              style: DsType.numeric(
                (theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
        if (action != null) ...<Widget>[
          const SizedBox(width: DsSpace.x8),
          action!,
        ],
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.x8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          heading,
          if (description != null) ...<Widget>[
            const SizedBox(height: DsSpace.x4),
            Text(
              description!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
