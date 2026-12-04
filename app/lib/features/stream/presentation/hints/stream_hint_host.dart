import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ephemeron/l10n/src/app_localizations.dart';

import 'stream_hint_store.dart';

/// App-session guard: at most one hint banner per process lifetime.
///
/// The first host that finds an eligible hint claims the session; every
/// other host renders nothing until the next launch.
bool _claimedThisSession = false;

/// Resets the session guard. Tests only.
@visibleForTesting
void resetStreamHintSessionForTesting() {
  _claimedThisSession = false;
}

/// Compact dismissible banner for Stream first-use hints.
///
/// Shows at most one hint: the first unseen id in [StreamHintId] order
/// whose surface is available. Dismissing persists the id in
/// SharedPreferences and never shows it again. Renders nothing while
/// loading, when everything was seen, or when another host already claimed
/// this app session.
///
/// Inline in the day-surface chrome above the level body, so it never covers
/// the dock, the Now pill, or interactive canvas chrome. Static card with no
/// animation (reduced-motion safe); the dismiss action keeps a 48dp touch
/// target. Listens to no viewport or stream, so the canvas never rebuilds.
class StreamHintHost extends StatefulWidget {
  const StreamHintHost({
    super.key,
    this.store,
    this.availability = const StreamHintAvailability(),
    this.onDismissed,
  });

  /// Injected store. When null the host loads the shared preferences
  /// instance once and renders nothing until it resolves.
  final StreamHintStore? store;

  final StreamHintAvailability availability;

  final ValueChanged<StreamHintId>? onDismissed;

  @override
  State<StreamHintHost> createState() => _StreamHintHostState();
}

class _StreamHintHostState extends State<StreamHintHost> {
  Future<StreamHintStore>? _storeFuture;
  StreamHintId? _current;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    final store = widget.store;
    if (store != null) {
      _current = _claim(store);
    } else {
      _storeFuture = SharedPreferences.getInstance().then((prefs) {
        final loaded = StreamHintStore(prefs);
        if (mounted) {
          setState(() => _current = _claim(loaded));
        }
        return loaded;
      });
    }
  }

  /// Claims the session for [store]'s first eligible hint, if unclaimed.
  StreamHintId? _claim(StreamHintStore store) {
    if (_claimedThisSession) return null;
    final next = store.firstUnseen(widget.availability);
    if (next == null) return null;
    _claimedThisSession = true;
    return next;
  }

  Future<void> _dismiss(StreamHintStore store, StreamHintId id) async {
    await store.markSeen(id);
    widget.onDismissed?.call(id);
    if (mounted) setState(() => _dismissed = true);
  }

  String _text(AppLocalizations l, StreamHintId id) => switch (id) {
    StreamHintId.tray => l.streamHintTray,
    StreamHintId.peek => l.streamHintPeek,
    StreamHintId.slipped => l.streamHintSlipped,
    StreamHintId.focus => l.streamHintFocus,
    StreamHintId.habit => l.streamHintHabit,
    StreamHintId.countdown => l.streamHintCountdown,
  };

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    if (store != null) return _body(context, store);
    return FutureBuilder<StreamHintStore>(
      future: _storeFuture,
      builder: (context, snapshot) {
        final loaded = snapshot.data;
        if (loaded == null) return const SizedBox.shrink();
        return _body(context, loaded);
      },
    );
  }

  Widget _body(BuildContext context, StreamHintStore store) {
    final current = _current;
    if (current == null || _dismissed) return const SizedBox.shrink();
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            key: Key('streamHint_${current.name}'),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 8, 4),
              child: Row(
                children: [
                  Expanded(child: Text(_text(l, current))),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => _dismiss(store, current),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(64, 48),
                    ),
                    child: Text(l.streamHintGotIt),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
