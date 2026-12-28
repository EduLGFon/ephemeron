import 'dart:async';

import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';

import 'app/boot/boot_gate.dart';
import 'app/router/app_router.dart';
import 'core/design/theme.dart';
import 'core/platform/system_accent.dart';
import 'core/platform/system_launcher.dart';
import 'core/power/power_saving_providers.dart';
import 'core/config/safe_storage.dart';
import 'core/security/app_lock.dart';
import 'core/security/app_lock_screen.dart';
import 'core/theme/theme_tokens.dart';
import 'core/ui/app_feedback.dart';
import 'core/ui/app_messenger.dart';
import 'data/services/home_widget_callback.dart';
import 'data/services/home_widget_refresh_service.dart';
import 'features/alarms/application/alarm_providers.dart';
import 'features/settings/application/settings_providers.dart';
import 'features/sync/application/sync_providers/cloud_startup_lib.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Pick the Linux secret backend (keyring, portal-backed keyring, or
  // memory-only fallback) before any auth restore touches the store.
  // Never throws; the memory fallback keeps startup safe on any host.
  await SafeSecureStorage.resolveBackend();
  // Do not block the first frame on a platform-channel round trip.
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  final container = ProviderContainer();
  await _primeColdRingRequest(container);
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const EphemeronApp(),
    ),
  );
  try {
    await HomeWidget.registerInteractivityCallback(
      homeWidgetBackgroundCallback,
    );
  } catch (_) {}
  // Best-effort: keep home-screen widgets from being blank. Deferred so it
  // does not compete with the first frames of the app.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(_runAutomaticBackup(container));
    Future<void>.delayed(const Duration(seconds: 2), () {
      container.read(homeWidgetRefreshServiceProvider).refreshDefaults();
    });
  });
}

/// Single startup backup attempt, deferred past the first frame. The real
/// cloud flow records its own non-personal status and never throws.
Future<void> _runAutomaticBackup(ProviderContainer container) async {
  if (kIsWeb) return;
  final status = await runStartupCloudBackup(container);
  if (!status.localBackupCreated) return;
  container.invalidate(lastBackupAtProvider);
  try {
    await container.read(homeWidgetRefreshServiceProvider).refreshDefaults();
  } catch (_) {
    // Widget refresh is cosmetic; backup safety is already complete.
  }
}

/// Cold-start full-screen intent: consume the pending native ring request
/// before the router is created, but only trust a row that is actually
/// firing. Best effort and short; a missed request still arrives through the
/// warm system-channel path. The DB is opened only when a request exists.
Future<void> _primeColdRingRequest(ProviderContainer container) async {
  try {
    final code = await SystemLauncher.consumeRingRequest().timeout(
      const Duration(milliseconds: 750),
    );
    if (code == null) return;
    final row = await container
        .read(alarmRepositoryProvider)
        .byRequestCode(code)
        .timeout(const Duration(milliseconds: 1500));
    if (canOpenRingScreen(row?.state)) {
      container.read(activeRingRequestProvider.notifier).set(code);
    }
  } catch (_) {
    // Fail safe: the app opens normally and the lock gate stays in place.
  }
}

class EphemeronApp extends ConsumerStatefulWidget {
  const EphemeronApp({super.key});

  @override
  ConsumerState<EphemeronApp> createState() => _EphemeronAppState();
}

class _EphemeronAppState extends ConsumerState<EphemeronApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    // `system` brightness follows the platform live; rebuilding the app is
    // cheap (theme + router config are cached providers).
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(osPowerSavingProvider);
      ref.invalidate(lowBatteryProvider);
    }
    super.didChangeAppLifecycleState(state);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsRepositoryProvider);
    final repo = settings.maybeWhen(data: (r) => r, orElse: () => null);

    final primary = repo?.primaryColorHex != null
        ? parseHex(repo!.primaryColorHex!)
        : EphemeronTheme.brandAccent;
    final background = repo?.backgroundColorHex != null
        ? parseHex(repo!.backgroundColorHex!)
        : null;
    final brightnessName = repo?.brightness ?? 'light';
    final dynamicColor = repo?.dynamicColor ?? false;
    // The platform accent is only requested when dynamic color is enabled; on
    // web, desktop and iOS the provider resolves to null.
    final dynamicAccent = dynamicColor
        ? ref.watch(systemAccentProvider).value
        : null;

    final router = ref.watch(appRouterProvider);
    final localeCode = repo?.localeCode ?? 'system';
    final locked = repo?.biometricLock ?? false;
    // A verified firing alarm may show only its ring route over the lock
    // screen. The provider is set after the fired-row check, and the gate also
    // checks the current route so a stale or failed push cannot unlock the
    // rest of the app.
    final ringActive = ref.watch(activeRingRequestProvider) != null;
    final powerSavingAnimationsDisabled =
        ref.watch(animationsDisabledProvider).value ?? false;

    ref.listen(settingsRepositoryProvider, (previous, next) {
      next.whenData(
        (repo) => AppFeedback.configure(hapticsEnabled: repo.haptics),
      );
    });

    final theme =
        EphemeronTheme.build(
          mode: brightnessName,
          platformBrightness: View.of(context)
              .platformDispatcher
              .platformBrightness,
          accent: primary,
          background: background,
          dynamicColor: dynamicColor,
          dynamicAccent: dynamicAccent,
          compact: repo?.uiDensity == 'compact',
        ).copyWith(
          pageTransitionsTheme: const PageTransitionsTheme(
            builders: <TargetPlatform, PageTransitionsBuilder>{
              TargetPlatform.android: _EphemeronPageTransitionsBuilder(),
              TargetPlatform.fuchsia: _EphemeronPageTransitionsBuilder(),
              TargetPlatform.iOS: _EphemeronPageTransitionsBuilder(),
              TargetPlatform.linux: _EphemeronPageTransitionsBuilder(),
              TargetPlatform.macOS: _EphemeronPageTransitionsBuilder(),
              TargetPlatform.windows: _EphemeronPageTransitionsBuilder(),
            },
          ),
        );

    final app = MaterialApp.router(
      title: 'Ephemeron',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: appMessengerKey,
      theme: theme,
      locale: localeCode == 'system' ? null : Locale(localeCode),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: router,
      builder: (context, child) {
        final data = MediaQuery.of(context);
        return MediaQuery(
          data: data.copyWith(
            alwaysUse24HourFormat: repo?.time24h ?? true,
            disableAnimations:
                data.disableAnimations ||
                (repo?.reduceAnimations ?? false) ||
                powerSavingAnimationsDisabled,
          ),
          child: BootGate(
            ready: repo != null,
            enabled: !ringActive,
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
    );
    if (!locked) return app;
    return _LockGate(
      ref: ref,
      theme: theme,
      router: router,
      ringActive: ringActive,
      child: app,
    );
  }
}

/// Full-screen gate shown when biometric app lock is on. Stays locked
/// until authentication succeeds; unsupported devices pass through.
/// True only for the verified ring route. Any other route, including the
/// shell tabs, stays locked whenever biometric lock is enabled.
bool isRingRouteLockExempt({
  required String location,
  required int? activeRingRequest,
}) => location == '/ring' && activeRingRequest != null;

class _LockGate extends StatefulWidget {
  const _LockGate({
    required this.ref,
    required this.child,
    required this.theme,
    required this.router,
    required this.ringActive,
  });

  final Widget child;
  final WidgetRef ref;
  final ThemeData theme;
  final GoRouter router;
  final bool ringActive;

  @override
  State<_LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<_LockGate> {
  bool _unlocked = false;
  bool _busy = false;
  String? _error;

  bool get _ringExempt => isRingRouteLockExempt(
    location: widget.router.state.uri.path,
    activeRingRequest: widget.ringActive ? 1 : null,
  );

  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_onRouteChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_ringExempt) _tryUnlock();
    });
  }

  @override
  void didUpdateWidget(covariant _LockGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.router != widget.router) {
      oldWidget.router.routerDelegate.removeListener(_onRouteChanged);
      widget.router.routerDelegate.addListener(_onRouteChanged);
    }
    if (!_ringExempt && !_unlocked && !_busy && oldWidget.ringActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tryUnlock());
    }
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_onRouteChanged);
    super.dispose();
  }

  void _onRouteChanged() {
    if (!mounted) return;
    setState(() {});
    if (!_ringExempt && !_unlocked && !_busy) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tryUnlock());
    }
  }

  Future<void> _tryUnlock() async {
    if (_busy || _unlocked || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    // On devices without biometric/device-credential support, the lock cannot
    // be used: clear the stale setting and pass through.
    if (!await AppLock.isSupported()) {
      try {
        final repo = await widget.ref.read(settingsRepositoryProvider.future);
        await repo.setBiometricLock(false);
        widget.ref.invalidate(settingsRepositoryProvider);
      } catch (_) {
        // Best-effort cleanup; never block unlock.
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _unlocked = true;
      });
      return;
    }
    try {
      final ok = await AppLock.authenticate();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _unlocked = ok;
        // User cancel stays locked quietly; other false results also retry.
        if (!ok) _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _unlocked = false;
        _error = AppLock.describeError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_unlocked || _ringExempt) return widget.child;
    return BiometricLockScreen(
      theme: widget.theme,
      busy: _busy,
      error: _error,
      onUnlock: _tryUnlock,
    );
  }
}

/// App-wide route transition: a short fade plus a tiny upward slide. Transform
/// and opacity only, no layout animation, kept inside the 250ms motion budget.
class _EphemeronPageTransitionsBuilder extends PageTransitionsBuilder {
  const _EphemeronPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
    );
    return FadeTransition(
      opacity: Tween<double>(begin: 0, end: 1).animate(curved),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.02),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}
