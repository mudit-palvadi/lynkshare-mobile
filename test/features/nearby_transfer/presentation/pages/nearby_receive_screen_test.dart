import 'package:client/core/theme/app_theme.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_file_publisher.dart';
import 'package:client/features/nearby_transfer/presentation/pages/nearby_receive_screen.dart';
import 'package:client/features/nearby_transfer/presentation/providers/nearby_receive_notifier.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeNearbyReceiveNotifier extends NearbyReceiveNotifier {
  FakeNearbyReceiveNotifier(this.initial);

  final NearbyReceiveState initial;
  bool trustRequested = false;

  @override
  NearbyReceiveState build() => initial;

  @override
  Future<void> start() async {}

  @override
  Future<void> trustPeer() async {
    trustRequested = true;
  }
}

Future<FakeNearbyReceiveNotifier> pumpScreen(
  WidgetTester tester,
  NearbyReceiveState state,
) async {
  final notifier = FakeNearbyReceiveNotifier(state);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [nearbyReceiveProvider.overrideWith(() => notifier)],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: const NearbyReceiveScreen(),
      ),
    ),
  );
  await tester.pump();
  return notifier;
}

void main() {
  testWidgets('shows the waiting state', (tester) async {
    await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.waiting,
        deviceName: 'Pixel 8',
        connectionAddress: '192.168.1.8:45454',
      ),
    );

    expect(find.text('Waiting for a nearby sender'), findsOneWidget);
    expect(find.text('Pixel 8 is visible on this network.'), findsOneWidget);
    expect(
      find.text(
        'A matching code will appear here when a sender selects this device.',
      ),
      findsOneWidget,
    );
    expect(find.text('192.168.1.8:45454'), findsOneWidget);
    expect(
      find.text('Enter the address on the sender screen.'),
      findsOneWidget,
    );
  });

  testWidgets('shows the pairing request and matching code', (tester) async {
    await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.pairing,
        pairingCode: '123456',
        peerName: 'Pixel 8',
      ),
    );

    expect(find.text('Pixel 8 wants to pair'), findsOneWidget);
    expect(find.text('123456'), findsOneWidget);
    expect(find.text('Waiting for the sender to confirm'), findsOneWidget);
  });

  testWidgets('shows the completion receipt and trusts the sender', (
    tester,
  ) async {
    final notifier = await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.completed,
        peerId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        peerName: 'Pixel 8',
        published: [
          LanPublishedFile(
            uri: 'file:///received/note.txt',
            savedName: 'note.txt',
          ),
        ],
      ),
    );

    expect(find.text('Transfer completed successfully'), findsOneWidget);
    expect(find.text('All files were received and verified.'), findsOneWidget);
    expect(find.text('note.txt'), findsOneWidget);
    expect(find.text('Trust Pixel 8?'), findsOneWidget);

    await tester.tap(find.text('Trust this device'));
    await tester.pump();
    expect(notifier.trustRequested, isTrue);
  });

  testWidgets('shows a trusted sender on the completion receipt', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.completed,
        peerId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        peerName: 'Pixel 8',
        peerTrusted: true,
      ),
    );

    expect(find.text('Pixel 8 is a trusted device.'), findsOneWidget);
  });

  testWidgets('shows a retry on failure', (tester) async {
    await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.failed,
        errorMessage: 'Connection lost.',
      ),
    );

    expect(find.text('Connection lost.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });
}
