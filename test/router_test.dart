import 'package:bridge_to_bridge_app/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  testWidgets('materialPage keeps Material pages under go_router 18', (tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (c, s) => materialPage(s, const Text('home')),
          routes: [
            GoRoute(path: 'edit', pageBuilder: (c, s) => materialPage(s, const Text('edit'))),
          ],
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    router.push('/edit');
    await tester.pumpAndSettle();

    expect(ModalRoute.of(tester.element(find.text('edit')))!.settings, isA<MaterialPage<void>>());
  });

  test('every app route builds its page with materialPage', () {
    void check(List<RouteBase> routes) {
      for (final route in routes.whereType<GoRoute>()) {
        expect(
          route.builder,
          isNull,
          reason: '${route.path} uses builder: and gets NoTransitionPage',
        );
        expect(route.pageBuilder, isNotNull, reason: route.path);
        check(route.routes);
      }
    }

    check(appRouter.configuration.routes);
  });
}
