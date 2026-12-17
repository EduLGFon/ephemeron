import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'home_widget_data_binder.dart';
import 'home_widget_support.dart';

/// Best-effort foreground refresh of home-screen widgets. Delegates to
/// [HomeWidgetDataBinder.refreshAll] so every widget receives the real
/// payload its binder computes; it never writes placeholder text, which
/// used to race the binder and blank out populated widgets.
class HomeWidgetRefreshService {
  HomeWidgetRefreshService(this._refreshAll);

  /// Re-pushes every widget payload (wired to the binder in the provider).
  final Future<void> Function() _refreshAll;

  Future<void> refreshDefaults() async {
    if (!isHomeWidgetSupported) return;
    try {
      await _refreshAll();
    } catch (_) {
      // Cosmetic startup/after-backup path: widget refresh must not fail
      // startup, and the binder already degrades per widget.
    }
  }
}

final homeWidgetRefreshServiceProvider = Provider<HomeWidgetRefreshService>((
  ref,
) {
  return HomeWidgetRefreshService(
    () => ref.read(homeWidgetDataBinderProvider).refreshAll(),
  );
});
