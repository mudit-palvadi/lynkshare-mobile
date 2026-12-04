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

  @override
  NearbyReceiveState build() => initial;

  @override
  Future<void> start() async {}
}

Future<void> pumpScreen(WidgetTester tester, NearbyReceiveState state) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        nearbyReceiveProvider.overrideWith(
          () => FakeNearbyReceiveNotifier(state),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: const NearbyReceiveScreen(),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('shows the waiting code', (tester) async {
    await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.waiting,
        code: '123456',
        deviceName: 'Pixel 8',
      ),
    );

    expect(find.text('123456'), findsOneWidget);
    expect(find.text('Waiting for a nearby sender'), findsOneWidget);
    expect(find.text('Pixel 8 is visible on this network.'), findsOneWidget);
  });

  testWidgets('shows the completion receipt', (tester) async {
    await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.completed,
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
