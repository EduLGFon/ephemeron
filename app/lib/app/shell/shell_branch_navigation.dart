import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Shell branch navigation callback registered by AppShell. Root-pushed
/// screens (Weekly Review) use it to switch tabs without rebuilding the shell.
typedef ShellBranchCallback = void Function(int branch);

/// Plain mutable holder (not provider state) so AppShell can register during
/// initState without notifying providers while the widget tree is building.
class ShellBranchNavigator {
  ShellBranchCallback? callback;
}

final shellBranchNavigatorProvider = Provider<ShellBranchNavigator>(
  (ref) => ShellBranchNavigator(),
);
