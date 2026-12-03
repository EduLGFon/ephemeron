// App-wide modal visibility for shell chrome.
//
// Branch screens open sheets, dialogs and menus on their own (nested)
// Navigator, so the shell route stays current while a modal covers the
// content. The quick-create pill must hide underneath any of them, not just
// root-navigator modals. A [ModalRouteObserver] registered on every GoRouter
// Navigator keeps [modalVisibilityProvider] true while a modal-barrier route
// (sheet, dialog, menu, picker: anything extending [PopupRoute]) is open.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Tracks whether any modal-barrier route is open anywhere in the app.
class ModalVisibility extends Notifier<bool> {
  int _depth = 0;

  @override
  bool build() => false;

  void _recompute() {
    state = _depth > 0;
  }

  void modalPushed() {
    _depth++;
    _recompute();
  }

  void modalRemoved() {
    if (_depth > 0) _depth--;
    _recompute();
  }
}

final modalVisibilityProvider = NotifierProvider<ModalVisibility, bool>(
  ModalVisibility.new,
);

/// Observes every GoRouter Navigator (root, shell and branch navigators)
/// and counts modal-barrier routes: sheets, dialogs, menus and pickers.
/// Full-screen page pushes are not modals and do not hide shell chrome.
class ModalRouteObserver extends RouteObserver<ModalRoute<dynamic>> {
  ModalRouteObserver(this._visibility);

  final ModalVisibility _visibility;

  static bool _isModal(Route<dynamic> route) => route is PopupRoute;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (_isModal(route)) _visibility.modalPushed();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (_isModal(route)) _visibility.modalRemoved();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    if (_isModal(route)) _visibility.modalRemoved();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (newRoute != null && _isModal(newRoute)) {
      _visibility.modalPushed();
    }
    if (oldRoute != null && _isModal(oldRoute)) {
      _visibility.modalRemoved();
    }
  }
}

final modalRouteObserverProvider = Provider<ModalRouteObserver>((ref) {
  return ModalRouteObserver(ref.read(modalVisibilityProvider.notifier));
});
