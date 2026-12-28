import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design/components/app_headers.dart';
import '../../core/design/tokens.dart';
import '../../core/ui/app_motion.dart';

import '../shell/app_shell.dart';
import '../shell/destinations.dart';
import '../shell/modal_visibility.dart';
import '../../features/alarms/application/alarm_providers.dart';
import '../../features/alarms/presentation/alarm_settings_screen.dart';
import '../../features/alarms/presentation/ring_screen.dart';
import '../../features/calendar/presentation/calendar_screen.dart';
import '../../features/countdowns/presentation/countdowns_screen.dart';
import '../../features/focus/presentation/focus_screen.dart';
import '../../features/habits/presentation/habits_screen.dart';
import '../../features/notes/presentation/notes_screen.dart';
import '../../features/search/presentation/search_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/tasks/presentation/matrix_screen.dart';
import '../../features/tasks/presentation/tasks_screen.dart';
import '../../features/today/presentation/today_screen.dart';
import '../../features/weekly_review/presentation/weekly_review_screen.dart';

/// Shared entrance transition for the top-level pushed routes: a fade plus an
/// 8-12 px upward slide and a 0.995 -> 1 scale. The reduced-motion decision is
/// made from the transition's own context, so a preference change while a
/// route is open takes effect instead of freezing the value captured when the
/// page was built.
CustomTransitionPage<void> motionTransitionPage({
  required BuildContext context,
  required GoRouterState state,
  required Widget child,
}) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: DsMotion.normal,
    reverseTransitionDuration: DsMotion.normal,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (AppMotion.reduced(context)) return child;
      final curved = CurvedAnimation(
        parent: animation,
        curve: DsMotion.decelerate,
      );
      final slide = Tween<double>(begin: 10, end: 0).animate(curved);
      return FadeTransition(
        opacity: curved,
        child: AnimatedBuilder(
          animation: slide,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.995, end: 1).animate(curved),
            child: child,
          ),
          builder: (context, child) {
            return Transform.translate(
              offset: Offset(0, slide.value),
              child: child,
            );
          },
        ),
      );
    },
  );
}

final appRouterProvider = Provider<GoRouter>((ref) {
  // A verified cold-start ring request must be the very first route; AppShell
  // (and its alarm action handler) is not built above /ring.
  final startAtRing = ref.read(activeRingRequestProvider) != null;

  return GoRouter(
    initialLocation: startAtRing ? '/ring' : '/',
    // Sees every Navigator GoRouter builds (root, shell and branches), so
    // modal_visibility tracks sheets/dialogs opened from branch screens too.
    observers: [ref.watch(modalRouteObserverProvider)],
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            initialLocation: AppDestination.today.path,
            routes: [
              GoRoute(
                path: AppDestination.today.path,
                builder: (context, state) => const TodayScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: AppDestination.tasks.path,
            routes: [
              GoRoute(
                path: AppDestination.tasks.path,
                builder: (context, state) => const TasksScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: AppDestination.calendar.path,
            routes: [
              GoRoute(
                path: AppDestination.calendar.path,
                builder: (context, state) => const CalendarScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: AppDestination.habits.path,
            routes: [
              GoRoute(
                path: AppDestination.habits.path,
                builder: (context, state) => const HabitsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: AppDestination.focus.path,
            routes: [
              GoRoute(
                path: AppDestination.focus.path,
                builder: (context, state) => const FocusScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: AppDestination.countdowns.path,
            routes: [
              GoRoute(
                path: AppDestination.countdowns.path,
                builder: (context, state) => const CountdownsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: AppDestination.notes.path,
            routes: [
              GoRoute(
                path: AppDestination.notes.path,
                builder: (context, state) => const NotesScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: AppDestination.matrix.path,
            routes: [
              GoRoute(
                path: AppDestination.matrix.path,
                builder: (context, state) => const MatrixScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/ring',
        pageBuilder: (context, state) => motionTransitionPage(
          context: context,
          state: state,
          child: SearchActionScope(
            onSearch: () => context.push('/search'),
            child: const RingScreen(),
          ),
        ),
      ),
      GoRoute(
        path: '/search',
        pageBuilder: (context, state) => motionTransitionPage(
          context: context,
          state: state,
          child: SearchActionScope(
            onSearch: () => context.push('/search'),
            child: const SearchScreen(),
          ),
        ),
      ),
      GoRoute(
        path: '/alarm-settings',
        pageBuilder: (context, state) => motionTransitionPage(
          context: context,
          state: state,
          child: SearchActionScope(
            onSearch: () => context.push('/search'),
            child: const AlarmSettingsScreen(),
          ),
        ),
      ),
      GoRoute(
        path: '/weekly-review',
        pageBuilder: (context, state) => motionTransitionPage(
          context: context,
          state: state,
          child: SearchActionScope(
            onSearch: () => context.push('/search'),
            child: const WeeklyReviewScreen(),
          ),
        ),
      ),
      GoRoute(
        path: '/settings',
        pageBuilder: (context, state) => motionTransitionPage(
          context: context,
          state: state,
          child: SearchActionScope(
            onSearch: () => context.push('/search'),
            child: const SettingsScreen(),
          ),
        ),
      ),
    ],
    redirect: (context, state) {
      final path = state.uri.path;
      if (path == '/') return AppDestination.today.path;
      // Legacy tab indices, in the old AppSection order:
      // 0 Calendar, 1 Tasks, 2 Matrix, 3 Habits, 4 Countdowns, 5 Focus,
      // 6 Notes. Retired tab 7 falls back to Today.
      final legacy = RegExp(r'^/tab([0-7])$').firstMatch(path);
      if (legacy != null) {
        final oldIndex = int.parse(legacy.group(1)!);
        if (oldIndex >= AppDestination.legacyTabBranches.length) {
          return AppDestination.today.path;
        }
        return AppDestination.pathForBranch(
          AppDestination.legacyTabBranches[oldIndex],
        );
      }
      // Widget taps deliver ephemeron://widget/... through the platform
      // intent; if one ever reaches the router as a path, open the calendar
      // instead of showing the error page.
      if (path == '/widget' || path.startsWith('/widget/')) {
        return AppDestination.calendar.path;
      }
      return null;
    },
    errorBuilder: (context, state) => const TodayScreen(),
  );
});
