part of '../settings_screen.dart';

Widget _settingsHeader(
  _SettingsScreenState state,
  SettingsStrings strings, {
  required bool showAdvanced,
}) {
  return AppPageHeader(
    leading: AppIconButton(
      key: const ValueKey('settings-back'),
      icon: Icons.arrow_back,
      tooltip: strings.back,
      semanticLabel: strings.back,
      onPressed: showAdvanced
          ? state._closeAdvanced
          : () => Navigator.of(state.context).maybePop(),
    ),
    title: Text(showAdvanced ? strings.advancedTitle : strings.title),
    subtitle: Text(showAdvanced ? strings.advancedSubtitle : strings.subtitle),
    actions: const <Widget>[],
  );
}

Widget _settingsBody(
  _SettingsScreenState state,
  SettingsStrings strings, {
  required bool needsReconnect,
  required bool showAdvanced,
}) {
  final sections = showAdvanced
      ? _advancedSettingsSections(state, strings)
      : _mainSettingsSections(state, strings, needsReconnect: needsReconnect);

  if (sections.isEmpty) {
    return MotionEnter(
      child: ListView(
        padding: const EdgeInsets.only(top: DsSpace.x24),
        children: <Widget>[
          AppEmptyState(
            icon: Icons.search_off,
            title: strings.searchEmptyTitle,
            message: strings.searchEmptyMessage,
          ),
        ],
      ),
    );
  }

  return ListView(
    padding: const EdgeInsets.only(top: DsSpace.x4, bottom: DsSpace.x48),
    children: _animatedSections(sections),
  );
}

List<Widget> _mainSettingsSections(
  _SettingsScreenState state,
  SettingsStrings strings, {
  required bool needsReconnect,
}) {
  final sections = <Widget>[
    if (state._sectionMatches(
      strings.accountSyncTitle,
      'account google microsoft sign in sync reconnect interval last sync '
      'issues calendar calendars lists tasks',
    ))
      ..._accountSyncEntrySection(
        state.context,
        strings,
        needsReconnect: needsReconnect,
      ),
    if (state._sectionMatches(
      strings.notificationsTitle,
      'notifications permission alarm exact due tomorrow dnd do not disturb '
      'reminder web ios',
    ))
      ..._notificationsSection(state, strings),
    if (state._sectionMatches(
      strings.appearanceTitle,
      'appearance theme brightness dark light amoled true black system accent '
      'color density compact reduce motion haptics',
    ))
      ..._appearanceBasicsSection(state, strings),
    if (state._sectionMatches(
      strings.timeTitle,
      'time week start monday sunday clock 24 hour 12 hour format',
    ))
      ..._timeSection(state, strings),
    if (state._sectionMatches(
      strings.securityTitle,
      'security biometric lock fingerprint face unlock',
    ))
      ..._securitySection(state, strings),
    if (state._sectionMatches(strings.dataTitle, 'data backup export restore'))
      ..._dataMainSection(state, strings),
  ];

  final showAdvanced =
      state._query.trim().isEmpty || state._advancedMatches(strings);
  if (showAdvanced) {
    sections.addAll(_advancedEntrySection(state, strings));
  }
  return sections;
}

List<Widget> _advancedSettingsSections(
  _SettingsScreenState state,
  SettingsStrings strings,
) {
  return <Widget>[
    if (state._sectionMatches(
      strings.appearanceTitle,
      'appearance custom accent background hex dynamic color power saving '
      'language english portuguese',
    ))
      ..._appearanceAdvancedSection(state, strings),
    if (state._sectionMatches(
      strings.shortcutsTitle,
      'shortcuts keyboard keys desktop web search new escape arrows',
    ))
      _shortcutsSection(state, strings),
    if (state._sectionMatches(
      strings.streamTitle,
      'stream timeline opt in more sidebar',
    ))
      ..._streamSection(state, strings),
    if (state._sectionMatches(
      strings.navigationTitle,
      'navigation reorder order primary destinations today tasks calendar '
      'habits focus',
    ))
      ..._navigationSection(state, strings),
    if (state._sectionMatches(strings.dataTitle, 'home widgets launcher'))
      ..._homeWidgetsSection(state, strings),
    if (state._sectionMatches(
      strings.aboutTitle,
      'about privacy licenses open source version local first',
    ))
      ..._aboutSection(state, strings),
  ];
}

List<Widget> _advancedEntrySection(
  _SettingsScreenState state,
  SettingsStrings strings,
) {
  final sections = <Widget>[
    SectionTitle(
      title: strings.advancedTitle,
      description: strings.advancedSubtitle,
    ),
    _SettingsGroup(
      children: <Widget>[
        _SettingsRow(
          key: const ValueKey('settings-advanced'),
          icon: Icons.tune,
          title: strings.advancedTitle,
          subtitle: strings.advancedSubtitle,
          onTap: state._openAdvanced,
        ),
      ],
    ),
  ];
  _sectionGap(sections);
  return sections;
}

/// Groups the flat section widgets by their [SectionTitle]. Each group
/// enters once on first paint and cross-fades when its identity changes.
/// Transform and opacity only, so row heights and touch targets stay fixed.
List<Widget> _animatedSections(List<Widget> sections) {
  final grouped = <Widget>[];
  String? sectionKey;
  var children = <Widget>[];

  void flush() {
    if (children.isEmpty) return;
    final key = sectionKey ?? 'other-${grouped.length}';
    grouped.add(
      AppAnimatedSwitcher(
        child: MotionEnter(
          key: ValueKey('settings-section-$key'),
          index: grouped.length,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
    children = <Widget>[];
  }

  for (final widget in sections) {
    if (widget is SectionTitle) {
      flush();
      sectionKey = widget.title;
    }
    children.add(widget);
  }
  flush();
  return grouped;
}
