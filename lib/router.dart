import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'screens/login_screen.dart';
import 'screens/trajectories_screen.dart';
import 'screens/trajectory_form_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/team_management_screen.dart';
import 'models/trajectory.dart';
import 'main.dart'; // For MainNavigationScreen

// go_router 18 only recognises package:material_ui's MaterialApp. This app
// still uses package:flutter/material.dart's MaterialApp, so go_router would
// fall back to NoTransitionPage (no platform transitions or iOS swipe-back).
// Build MaterialPages explicitly, mirroring go_router's own Material builder,
// until the app migrates to material_ui.
@visibleForTesting
Page<void> materialPage(GoRouterState state, Widget child) => MaterialPage<void>(
  key: state.pageKey,
  name: state.name ?? state.path,
  arguments: <String, String>{...state.pathParameters, ...state.uri.queryParameters},
  restorationId: state.pageKey.value,
  child: child,
);

final GoRouter appRouter = GoRouter(
  initialLocation: '/login',
  errorPageBuilder:
      (BuildContext context, GoRouterState state) => materialPage(
        state,
        Scaffold(
          appBar: AppBar(title: const Text('Page Not Found')),
          body: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                SelectableText(state.error?.toString() ?? 'page not found'),
                TextButton(onPressed: () => context.go('/'), child: const Text('Home')),
              ],
            ),
          ),
        ),
      ),
  routes: <RouteBase>[
    GoRoute(
      path: '/login',
      pageBuilder:
          (BuildContext context, GoRouterState state) => materialPage(state, const LoginScreen()),
    ),
    GoRoute(
      path: '/',
      pageBuilder:
          (BuildContext context, GoRouterState state) =>
              materialPage(state, const MainNavigationScreen(initialIndex: 0)),
    ),
    GoRoute(
      path: '/history',
      pageBuilder:
          (BuildContext context, GoRouterState state) =>
              materialPage(state, const MainNavigationScreen(initialIndex: 1)),
    ),
    GoRoute(
      path: '/leaderboard',
      pageBuilder:
          (BuildContext context, GoRouterState state) =>
              materialPage(state, const MainNavigationScreen(initialIndex: 2)),
    ),
    GoRoute(
      path: '/profile',
      pageBuilder:
          (BuildContext context, GoRouterState state) => materialPage(state, const ProfileScreen()),
    ),
    GoRoute(
      path: '/team',
      pageBuilder:
          (BuildContext context, GoRouterState state) =>
              materialPage(state, const TeamManagementScreen()),
    ),
    GoRoute(
      path: '/trajectories',
      pageBuilder:
          (BuildContext context, GoRouterState state) =>
              materialPage(state, const TrajectoriesScreen()),
      routes: [
        GoRoute(
          path: 'new',
          pageBuilder:
              (BuildContext context, GoRouterState state) =>
                  materialPage(state, const TrajectoryFormScreen()),
        ),
        GoRoute(
          path: 'edit',
          pageBuilder: (BuildContext context, GoRouterState state) {
            final trajectory = state.extra as Trajectory?;
            return materialPage(state, TrajectoryFormScreen(trajectory: trajectory));
          },
        ),
      ],
    ),
  ],
);
