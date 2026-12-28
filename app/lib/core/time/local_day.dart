// App-wide local day key with a single midnight timer.
//
// Yesterday/Today providers and habit date-keyed queries watch [localDayProvider]
// instead of freezing DateTime.now() at first read. The timer is created through
// [localDayTimerFactoryProvider] so tests can advance a fake clock deterministically.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'time.dart';

/// Injectable wall clock. Tests override this to freeze "today".
final deviceNowProvider = Provider<DateTime Function()>((ref) => DateTime.now);

typedef LocalDayTimerFactory = Timer Function(
  Duration duration,
  void Function() callback,
);

final localDayTimerFactoryProvider = Provider<LocalDayTimerFactory>(
  (ref) => Timer.new,
);

final localDayProvider = NotifierProvider<LocalDayNotifier, String>(
  LocalDayNotifier.new,
);

class LocalDayNotifier extends Notifier<String> with WidgetsBindingObserver {
  Timer? _timer;
  WidgetsBinding? _binding;
  bool _disposed = false;

  @override
  String build() {
    _disposed = false;
    final now = ref.read(deviceNowProvider)().toLocal();
    try {
      _binding = WidgetsBinding.instance..addObserver(this);
    } catch (_) {
      // Pure provider tests can run without an initialized binding; the
      // midnight timer still rolls the day, only lifecycle resume is absent.
      _binding = null;
    }
    ref.onDispose(() {
      _disposed = true;
      _timer?.cancel();
      _timer = null;
      _binding?.removeObserver(this);
      _binding = null;
    });
    _arm();
    return dateKey(now);
  }

  void _arm() {
    _timer?.cancel();
    final now = ref.read(deviceNowProvider)().toLocal();
    final nextMidnight = DateTime(now.year, now.month, now.day + 1);
    var delay = nextMidnight.difference(now);
    if (delay <= Duration.zero) delay = const Duration(seconds: 1);
    _timer = ref.read(localDayTimerFactoryProvider)(delay, _sync);
  }

  void _sync() {
    if (_disposed) return;
    final next = dateKey(ref.read(deviceNowProvider)().toLocal());
    if (next != state) state = next;
    _arm();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A timer can be delayed while the process is frozen; re-check on resume
    // and re-arm for the next local midnight.
    if (state == AppLifecycleState.resumed) _sync();
  }
}
