part of '../home_widget_data_binder.dart';

extension HomeWidgetDataBinderImages on HomeWidgetDataBinder {
  /// Renders image widgets only when a matching widget is pinned (when the
  /// platform reports installed widgets) and at most every 15 minutes per
  /// image. Falls back to the throttle when the installed list is
  /// unavailable so images still refresh on platforms without the API.
  /// No-op on platforms without a widget host.
  Future<void> _refreshImages() async {
    if (!isHomeWidgetSupported) return;
    final images = WidgetImageService();
    Set<String>? installed;
    try {
      final all = await HomeWidget.getInstalledWidgets();
      installed = {for (final w in all) w.androidClassName ?? ''};
    } catch (_) {}
    bool want(String provider) {
      if (installed == null) return true;
      return installed.any((c) => widgetProviderMatches(c, provider));
    }

    Future<bool> due(String key) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final last = prefs.getInt('widget_image_last_$key');
        final ok = WidgetImageService.shouldRender(
          lastMs: last,
          nowMs: DateTime.now().millisecondsSinceEpoch,
        );
        if (ok) {
          await prefs.setInt(
            'widget_image_last_$key',
            DateTime.now().millisecondsSinceEpoch,
          );
        }
        return ok;
      } catch (_) {
        return true;
      }
    }

    if (want('WeekCalendarWidgetProvider') && await due('week_calendar')) {
      try {
        await refreshWeekCalendarNow(skipThrottle: false);
      } catch (_) {}
    }
    if (want('WeeklyChartWidgetProvider') && await due('weekly_chart')) {
      try {
        final repo = ref.read(focusRepositoryProvider);
        final now = DateTime.now();
        final start = DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(const Duration(days: 6));
        final minutes = <int>[];
        for (var i = 0; i < 7; i++) {
          final day = start.add(Duration(days: i));
          final next = day.add(const Duration(days: 1));
          minutes.add(
            await repo.totalMinutes(
              day.millisecondsSinceEpoch,
              next.millisecondsSinceEpoch,
            ),
          );
        }
        final path = await images.renderWeekBars(minutes: minutes);
        if (path != null) {
          await _svc.updateByPrefix(
            keyPrefix: 'weekly_chart',
            title: 'Week',
            body: 'Focus ${minutes.reduce((a, b) => a + b)} min',
            imagePath: path,
          );
        }
      } catch (_) {}
    }
  }
}
