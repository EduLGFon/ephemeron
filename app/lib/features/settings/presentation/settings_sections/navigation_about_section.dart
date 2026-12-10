part of '../settings_screen.dart';

List<Widget> _navigationSection(
  _SettingsScreenState state,
  SettingsStrings strings,
) {
  final order =
      (state._repo?.navOrderV2 ?? SettingsRepository.defaultNavOrderV2)
          .map((id) => _destLabel(state.context, AppDestination.byId(id)))
          .join(' > ');
  final sections = <Widget>[
    SectionTitle(
      title: strings.navigationTitle,
      description: strings.navigationDescription,
    ),
    _SettingsGroup(
      children: <Widget>[
        _SettingsRow(
          key: const ValueKey('settings-nav-order'),
          icon: Icons.swap_vert,
          title: strings.reorderTitle,
          subtitle: strings.navigationOrder(order),
          onTap: state._openNavOrder,
        ),
      ],
    ),
  ];
  _sectionGap(sections);
  return sections;
}

List<Widget> _aboutSection(
  _SettingsScreenState state,
  SettingsStrings strings,
) {
  final sections = <Widget>[
    SectionTitle(
      title: strings.aboutTitle,
      description: strings.aboutDescription,
    ),
    _SettingsGroup(
      children: <Widget>[
        _SettingsRow(
          key: const ValueKey('settings-about-privacy'),
          icon: Icons.lock_outline,
          title: strings.aboutPrivacyTitle,
          subtitle: strings.aboutPrivacyBody,
        ),
        _SettingsRow(
          key: const ValueKey('settings-about-licenses'),
          icon: Icons.description_outlined,
          title: strings.aboutLicensesTitle,
          subtitle: strings.aboutLicensesSubtitle,
          onTap: () => showLicensePage(
            context: state.context,
            applicationName: strings.appName,
            applicationLegalese: strings.aboutPrivacyBody,
          ),
        ),
        _SettingsRow(
          key: const ValueKey('settings-about-version'),
          icon: Icons.info_outline,
          title: strings.appName,
          subtitle: strings.aboutVersion,
        ),
      ],
    ),
  ];
  _sectionGap(sections);
  return sections;
}

String _destLabel(BuildContext context, AppDestination d) {
  final loc = Localizations.of<AppLocalizations>(context, AppLocalizations);
  switch (d.id) {
    case 0:
      return loc?.streamCommandToday ?? d.title;
    case 1:
      return loc?.searchTasks ?? d.title;
    case 2:
      return loc?.streamLauncherCalendar ?? d.title;
    case 3:
      return loc?.searchHabits ?? d.title;
    case 4:
      return loc?.streamLauncherFocus ?? d.title;
    case 5:
      return loc?.searchCountdowns ?? d.title;
    case 6:
      return loc?.searchNotes ?? d.title;
    case 7:
      return loc?.streamLauncherMatrix ?? d.title;
    case 8:
      return loc?.destinationStream ?? d.title;
    default:
      return d.title;
  }
}
