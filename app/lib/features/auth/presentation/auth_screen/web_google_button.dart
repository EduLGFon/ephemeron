part of '../auth_screen.dart';

class _WebGoogleButton extends ConsumerStatefulWidget {
  const _WebGoogleButton({required this.ref, this.onAuthenticated});

  final WidgetRef ref;

  /// Called after a successful web sign-in (for example to dismiss a
  /// chooser dialog hosting this button). Sync feedback stays inline.
  final VoidCallback? onAuthenticated;

  @override
  ConsumerState<_WebGoogleButton> createState() => _WebGoogleButtonState();
}

class _WebGoogleButtonState extends ConsumerState<_WebGoogleButton> {
  StreamSubscription<dynamic>? _sub;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    // The client id is injected at build time from env/web.json. Without it
    // the GIS script fails late with an opaque error, so leave the button off.
    if (AppConfig.webGoogleClientId.isEmpty) return;
    await GoogleSignIn.instance.initialize(
      clientId: AppConfig.webGoogleClientId,
    );
    _sub = GoogleSignIn.instance.authenticationEvents.listen((event) {
      if (event is GoogleSignInAuthenticationEventSignIn) {
        final account = event.user;
        unawaited(_handle(account));
      }
    });
    if (mounted) setState(() => _ready = true);
  }

  Future<void> _handle(GoogleSignInAccount account) async {
    try {
      await ref.read(googleAuthProvider).handleWebAccount(account);
      ref.read(googleAccountProvider.notifier).setSignedInEmail(account.email);
      await ref.read(syncAllProvider)();
      await ref.read(googleAutoSyncServiceProvider).start();
      AppFeedback.success();
      widget.onAuthenticated?.call();
    } catch (e) {
      if (!mounted) return;
      showErrorSnackBar(context, 'Google sign-in failed: $e');
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AppConfig.webGoogleClientId.isEmpty) {
      return const Text('Google sign-in is not configured for this build.');
    }
    if (!_ready) return const SizedBox(height: 44);
    return SizedBox(height: 44, child: renderButton());
  }
}
