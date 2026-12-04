import 'package:shared_preferences/shared_preferences.dart';

/// First-use hints for the six Stream affordances, in display order.
///
/// The order is part of the product spec: tray drag-to-schedule, peek
/// editor, slipped triage, focus controls, habit gutter, then countdown
/// landmarks. [StreamHintId.values] already follows that order.
enum StreamHintId { tray, peek, slipped, focus, habit, countdown }

/// Whether each hinted surface is currently available.
///
/// A hint is skipped when its surface is absent (for example the habit
/// gutter and countdown landmarks only exist on the day surface). Kept as
/// plain booleans so the rule stays simple and deterministic.
class StreamHintAvailability {
  const StreamHintAvailability({
    this.tray = true,
    this.peek = true,
    this.slipped = true,
    this.focus = true,
    this.habit = true,
    this.countdown = true,
  });

  final bool tray;
  final bool peek;
  final bool slipped;
  final bool focus;
  final bool habit;
  final bool countdown;

  bool operator [](StreamHintId id) => switch (id) {
    StreamHintId.tray => tray,
    StreamHintId.peek => peek,
    StreamHintId.slipped => slipped,
    StreamHintId.focus => focus,
    StreamHintId.habit => habit,
    StreamHintId.countdown => countdown,
  };
}

/// Persists dismissed Stream hint ids in SharedPreferences.
///
/// One boolean per hint under the `stream_hints_` prefix. Holds no personal
/// data, only which first-use banners were dismissed. Never shown again
/// once persisted.
class StreamHintStore {
  StreamHintStore(this._prefs);

  final SharedPreferences _prefs;

  /// Prefix for all hint keys. Renaming would re-show dismissed hints.
  static const String keyPrefix = 'stream_hints_';

  static String keyFor(StreamHintId id) => '$keyPrefix${id.name}';

  bool isSeen(StreamHintId id) => _prefs.getBool(keyFor(id)) ?? false;

  Future<void> markSeen(StreamHintId id) => _prefs.setBool(keyFor(id), true);

  /// First hint in display order that is both available and unseen.
  ///
  /// Returns null when every available hint was dismissed; unavailable
  /// surfaces are skipped without being marked.
  StreamHintId? firstUnseen(StreamHintAvailability availability) {
    for (final id in StreamHintId.values) {
      if (!availability[id]) continue;
      if (!isSeen(id)) return id;
    }
    return null;
  }
}
