import 'package:client/core/services/download_folder_service.dart';
import 'package:client/core/theme/app_theme.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_file_publisher.dart';
import 'package:client/features/nearby_transfer/presentation/pages/nearby_receive_screen.dart';
import 'package:client/features/nearby_transfer/presentation/providers/nearby_receive_notifier.dart';
import 'package:client/features/onboarding/presentation/providers/onboarding_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeNearbyReceiveNotifier extends NearbyReceiveNotifier {
  FakeNearbyReceiveNotifier(this.initial);

  final NearbyReceiveState initial;
  bool trustRequested = false;
  bool alwaysTrustRequested = false;
  int starts = 0;

  @override
  NearbyReceiveState build() => initial;

  @override
  Future<void> start({String? notice}) async {
    starts++;
  }

  @override
  Future<void> trustPeer({bool autoAccept = false}) async {
    if (autoAccept) {
      alwaysTrustRequested = true;
    } else {
      trustRequested = true;
    }
  }
}

Future<FakeNearbyReceiveNotifier> pumpScreen(
  WidgetTester tester,
  NearbyReceiveState state, {
  double textScale = 1,
  Size? surfaceSize,
}) async {
  if (surfaceSize != null) {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final prefs = await SharedPreferences.getInstance();
  final notifier = FakeNearbyReceiveNotifier(state);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        nearbyReceiveProvider.overrideWith(() => notifier),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: const NearbyReceiveScreen(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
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
        'New senders will show a matching code here. Trusted devices skip it.',
      ),
      findsOneWidget,
    );
    expect(find.text('192.168.1.8:45454'), findsOneWidget);
    expect(
      find.text('Enter the address on the sender screen.'),
      findsOneWidget,
    );
  });

  testWidgets('stopping shows an off state and can start again', (
    tester,
  ) async {
    final notifier = await pumpScreen(
      tester,
      const NearbyReceiveState(phase: NearbyReceivePhase.waiting),
    );

    await tester.tap(find.text('Stop receiving'));
    await tester.pumpAndSettle();

    expect(find.text('Nearby receiving is off'), findsOneWidget);
    expect(find.text('Other phones cannot find this device.'), findsOneWidget);

    await tester.tap(find.text('Start receiving'));
    await tester.pump();

    expect(notifier.starts, 2);
  });

  testWidgets('shows a reconnect notice while waiting', (tester) async {
    await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.waiting,
        deviceName: 'Pixel 8',
        errorMessage: 'Connection lost. Waiting for the sender to resume...',
      ),
    );

    expect(
      find.text('Connection lost. Waiting for the sender to resume...'),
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
    expect(
      find.textContaining('All files were received and verified.'),
      findsOneWidget,
    );
    expect(find.text('note.txt'), findsOneWidget);
    expect(find.text('Trust Pixel 8?'), findsOneWidget);

    await tester.tap(find.text('Trust this device'));
    await tester.pump();
    expect(notifier.trustRequested, isTrue);
  });

  testWidgets('opens a received file from the completion list', (tester) async {
    const channel = MethodChannel(DownloadFolderService.channelName);
    MethodCall? seen;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          seen = call;
          if (call.method == 'open') return false;
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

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

    final tile = find.ancestor(
      of: find.text('note.txt'),
      matching: find.byType(ListTile),
    );
    expect(tile, findsOneWidget);
    await tester.runAsync(() async {
      tester.widget<ListTile>(tile).onTap!();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();

    expect(seen?.method, 'open');
    expect(find.text('No app could open this file.'), findsOneWidget);
  });

  testWidgets('saves a cloud-backed receipt to the device', (tester) async {
    const channel = MethodChannel(DownloadFolderService.channelName);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'saveDocumentToMediaStore') {
            return {
              'uri': 'content://media/external/downloads/42',
              'name': 'note.pdf',
            };
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.completed,
        published: [
          LanPublishedFile(
            uri: 'content://com.google.android.apps.docs.storage/document/x',
            savedName: 'note.pdf',
          ),
        ],
      ),
    );

    expect(find.textContaining('Google Drive'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Save to device'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();

    expect(find.text('Saved to Downloads / LynkShare.'), findsOneWidget);
  });

  testWidgets('can always accept from the sender', (tester) async {
    final notifier = await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.completed,
        peerId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        peerName: 'Pixel 8',
      ),
    );

    await tester.tap(find.text('Always accept files from this device'));
    await tester.pump();

    expect(notifier.alwaysTrustRequested, isTrue);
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
    expect(find.text('Always accept files from this device'), findsOneWidget);
  });

  testWidgets('shows automatic acceptance for an auto-accepted device', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.completed,
        peerId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        peerName: 'Pixel 8',
        peerTrusted: true,
        peerAutoAccept: true,
      ),
    );

    expect(
      find.text('Files from this device are accepted automatically.'),
      findsOneWidget,
    );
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

  testWidgets('shows detailed receiving progress', (tester) async {
    await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.transferring,
        progress: 0.4,
        fileIndex: 1,
        fileCount: 3,
        bytesTransferred: 1024 * 1024,
        totalBytes: 3 * 1024 * 1024,
        bytesPerSecond: 512 * 1024,
        etaSeconds: 4,
      ),
    );

    expect(find.text('File 2 of 3'), findsOneWidget);
    expect(find.text('1.00 MB of 3.00 MB'), findsOneWidget);
    expect(find.text('512.00 KB/s · ETA 4s'), findsOneWidget);
  });

  testWidgets('fits the pairing code on a small screen with large text', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.pairing,
        pairingCode: '123456',
        peerName: 'Pixel 8 with a long device name',
      ),
      textScale: 2,
      surfaceSize: const Size(320, 568),
    );

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Cancel pairing'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits the trust card on a small screen with large text', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      const NearbyReceiveState(
        phase: NearbyReceivePhase.completed,
        peerId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        peerName: 'Pixel 8 with a long device name',
        published: [
          LanPublishedFile(
            uri: 'file:///received/note.txt',
            savedName: 'note.txt',
          ),
        ],
      ),
      textScale: 2,
      surfaceSize: const Size(320, 568),
    );

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Trust this device'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
