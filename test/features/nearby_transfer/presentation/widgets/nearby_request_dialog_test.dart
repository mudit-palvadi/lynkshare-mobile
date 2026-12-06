import 'package:client/core/theme/app_theme.dart';
import 'package:client/features/nearby_transfer/presentation/providers/nearby_receive_notifier.dart';
import 'package:client/features/nearby_transfer/presentation/widgets/nearby_request_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class FakeNearbyReceiveNotifier extends NearbyReceiveNotifier {
  int cancels = 0;

  @override
  NearbyReceiveState build() => const NearbyReceiveState(
    phase: NearbyReceivePhase.pairing,
    pairingCode: '123456',
    peerName: 'Pixel 8',
  );

  @override
  Future<void> cancelRequest() async {
    cancels++;
  }
}

void main() {
  testWidgets('shows the matching code and can cancel the request', (
    tester,
  ) async {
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
        overrides: [nearbyReceiveProvider.overrideWith(() => notifier)],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: NearbyRequestDialog(router: router),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('Pixel 8 wants to send'), findsOneWidget);
    expect(find.text('123456'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(notifier.cancels, 1);
  });
}
