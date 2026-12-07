import 'package:client/core/routing/app_router.dart';
import 'package:client/core/theme/app_theme.dart';
import 'package:client/features/nearby_transfer/presentation/providers/nearby_receive_notifier.dart';
import 'package:client/features/nearby_transfer/presentation/widgets/nearby_presence_host.dart';
import 'package:client/features/onboarding/presentation/providers/onboarding_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeNearbyReceiveNotifier extends NearbyReceiveNotifier {
  int starts = 0;
  int cancels = 0;
  int resets = 0;

  @override
  NearbyReceiveState build() =>
      const NearbyReceiveState(phase: NearbyReceivePhase.waiting);

  @override
  Future<void> start({String? notice}) async {
    starts++;
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }

  @override
  Future<void> resetToIdle() async {
    resets++;
  }

  void complete() {
    state = const NearbyReceiveState(phase: NearbyReceivePhase.completed);
  }

  void pair() {
    state = const NearbyReceiveState(
      phase: NearbyReceivePhase.pairing,
      pairingCode: '123456',
      peerName: 'Pixel 8',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('starts while foreground and stops while backgrounded', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_onboarded': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final notifier = FakeNearbyReceiveNotifier();
    final router = GoRouter(
      navigatorKey: rootNavigatorKey,
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('home')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          nearbyReceiveProvider.overrideWith(() => notifier),
        ],
        child: MaterialApp.router(
          theme: AppTheme.lightTheme,
          routerConfig: router,
          builder: (context, child) => NearbyPresenceHost(
            router: router,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(notifier.starts, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(notifier.cancels, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(notifier.cancels, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(notifier.starts, 2);
  });

  testWidgets('shows the matching code over the home screen', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_onboarded': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final notifier = FakeNearbyReceiveNotifier();
    final router = GoRouter(
      navigatorKey: rootNavigatorKey,
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('home')),
        ),
        GoRoute(
          path: '/nearby-receive',
          builder: (_, _) => const Scaffold(body: Text('receive')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          nearbyReceiveProvider.overrideWith(() => notifier),
        ],
        child: MaterialApp.router(
          theme: AppTheme.lightTheme,
          routerConfig: router,
          builder: (context, child) => NearbyPresenceHost(
            router: router,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    notifier.pair();
    await tester.pumpAndSettle();

    expect(find.text('123456'), findsOneWidget);
    expect(find.textContaining('Pixel 8 wants to send'), findsOneWidget);
  });

  testWidgets(
    'restarts receiving after completion outside the receive screen',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'has_onboarded': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final notifier = FakeNearbyReceiveNotifier();
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('home')),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            nearbyReceiveProvider.overrideWith(() => notifier),
          ],
          child: MaterialApp.router(
            theme: AppTheme.lightTheme,
            routerConfig: router,
            builder: (context, child) => NearbyPresenceHost(
              router: router,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(notifier.resets, 0);

      notifier.complete();
      await tester.pump();

      expect(notifier.resets, 1);
    },
  );

  testWidgets('follows the router when it is recreated', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_onboarded': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final notifier = FakeNearbyReceiveNotifier();

    GoRouter buildRouter(String initialLocation) => GoRouter(
      initialLocation: initialLocation,
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('home')),
        ),
        GoRoute(
          path: '/nearby-receive',
          builder: (_, _) => const Scaffold(body: Text('receive')),
        ),
      ],
    );

    Widget buildApp(GoRouter router) => ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        nearbyReceiveProvider.overrideWith(() => notifier),
      ],
      child: MaterialApp.router(
        theme: AppTheme.lightTheme,
        routerConfig: router,
        builder: (context, child) => NearbyPresenceHost(
          router: router,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );

    final first = buildRouter('/nearby-receive');
    addTearDown(first.dispose);
    await tester.pumpWidget(buildApp(first));
    await tester.pumpAndSettle();

    notifier.complete();
    await tester.pump();
    expect(notifier.resets, 0);

    final second = buildRouter('/nearby-receive');
    addTearDown(second.dispose);
    await tester.pumpWidget(buildApp(second));
    await tester.pumpAndSettle();
    expect(notifier.resets, 0);

    second.go('/');
    await tester.pumpAndSettle();
    expect(notifier.resets, 1);
  });
}
