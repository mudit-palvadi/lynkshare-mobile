import 'dart:typed_data';

import 'package:client/core/theme/app_theme.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_manifest.dart';
import 'package:client/features/nearby_transfer/presentation/providers/nearby_receive_notifier.dart';
import 'package:client/features/nearby_transfer/presentation/widgets/nearby_request_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class FakeNearbyReceiveNotifier extends NearbyReceiveNotifier {
  FakeNearbyReceiveNotifier(this.initial);

  final NearbyReceiveState initial;
  int cancels = 0;
  int accepts = 0;

  @override
  NearbyReceiveState build() => initial;

  @override
  Future<void> cancelRequest() async {
    cancels++;
  }

  @override
  bool acceptOffer() {
    accepts++;
    state = state.copyWith(phase: NearbyReceivePhase.transferring);
    return true;
  }
}

LanOffer testOffer() => LanOffer(
  transferId: Uint8List(16),
  createdAt: DateTime.now().millisecondsSinceEpoch,
  chunkSize: 64 * 1024,
  files: [
    LanOfferFile(
      id: 0,
      name: 'note.txt',
      size: 12,
      mime: 'text/plain',
      chunks: 1,
      root: Uint8List(32),
    ),
  ],
  totalBytes: 12,
);

Future<void> pumpRouter(
  WidgetTester tester,
  FakeNearbyReceiveNotifier notifier,
) async {
  late final GoRouter router;
  router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => NearbyRequestDialog(router: router),
              ),
              child: const Text('open request'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/nearby-receive',
        builder: (_, _) => const Scaffold(body: Text('receiving')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [nearbyReceiveProvider.overrideWith(() => notifier)],
      child: MaterialApp.router(
        theme: AppTheme.lightTheme,
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('open request'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the matching code and can cancel the request', (
    tester,
  ) async {
    final notifier = FakeNearbyReceiveNotifier(
      const NearbyReceiveState(
        phase: NearbyReceivePhase.pairing,
        pairingCode: '123456',
        peerName: 'Pixel 8',
      ),
    );
    await pumpRouter(tester, notifier);

    expect(find.textContaining('Pixel 8 wants to send'), findsOneWidget);
    expect(find.text('123456'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(notifier.cancels, 1);
  });

  testWidgets('accepting an offer opens the receive screen', (tester) async {
    final notifier = FakeNearbyReceiveNotifier(
      NearbyReceiveState(
        phase: NearbyReceivePhase.offer,
        peerName: 'Pixel 8',
        offer: testOffer(),
      ),
    );
    await pumpRouter(tester, notifier);

    expect(find.text('Incoming files'), findsOneWidget);
    await tester.tap(find.text('Accept transfer'));
    await tester.pumpAndSettle();

    expect(notifier.accepts, 1);
    expect(find.text('receiving'), findsOneWidget);
    expect(find.text('Incoming files'), findsNothing);
  });
}
