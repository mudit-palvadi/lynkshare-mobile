import 'dart:typed_data';

import 'package:client/core/theme/app_theme.dart';
import 'package:client/features/nearby_transfer/data/discovery/lan_manual_address.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_file_source.dart';
import 'package:client/features/nearby_transfer/data/transport/lan_transfer_engine.dart';
import 'package:client/features/nearby_transfer/presentation/pages/nearby_send_screen.dart';
import 'package:client/features/nearby_transfer/presentation/providers/nearby_send_notifier.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeNearbySendNotifier extends NearbySendNotifier {
  FakeNearbySendNotifier(this.initial);

  final NearbySendState initial;
  NearbyPeer? selected;
  LanEndpoint? manual;
  bool accepted = false;
  bool rejected = false;
  bool trustRequested = false;
  bool resumed = false;

  @override
  NearbySendState build() => initial;

  @override
  Future<void> pickFiles() async {}

  @override
  Future<void> startScan() async {}

  @override
  Future<void> selectPeer(NearbyPeer peer) async {
    selected = peer;
  }

  @override
  Future<void> selectManualPeer(LanEndpoint endpoint) async {
    manual = endpoint;
  }

  @override
  void acceptCode() {
    accepted = true;
  }

  @override
  void rejectCode() {
    rejected = true;
  }

  @override
  Future<void> trustPeer() async {
    trustRequested = true;
  }

  @override
  Future<void> resume() async {
    resumed = true;
  }
}

Future<FakeNearbySendNotifier> pumpScreen(
  WidgetTester tester,
  NearbySendState state, {
  double textScale = 1,
  Size? surfaceSize,
}) async {
  if (surfaceSize != null) {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  final notifier = FakeNearbySendNotifier(state);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [nearbySendProvider.overrideWith(() => notifier)],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: const NearbySendScreen(),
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
  testWidgets('asks for files before scanning', (tester) async {
    await pumpScreen(tester, const NearbySendState());

    expect(find.text('Send without the internet'), findsOneWidget);
    expect(find.text('Choose files'), findsOneWidget);
  });

  testWidgets('lists nearby devices and selects one', (tester) async {
    final notifier = await pumpScreen(
      tester,
      const NearbySendState(
        phase: NearbySendPhase.picked,
        files: [
          LanSafFile(
            uri: 'content://note',
            name: 'note.txt',
            size: 120,
            mime: 'text/plain',
          ),
        ],
        peers: [
          NearbyPeer(
            id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            name: 'Pixel 8',
            address: '192.168.1.8',
            port: 45454,
            isTrusted: true,
          ),
        ],
      ),
    );

    expect(find.text('note.txt'), findsOneWidget);
    expect(find.text('Pixel 8'), findsOneWidget);
    expect(find.text('Trusted device - tap to send'), findsOneWidget);

    await tester.tap(find.text('Pixel 8'));
    await tester.pump();

    expect(notifier.selected?.name, 'Pixel 8');
  });

  testWidgets('shows the matching code and confirms it', (tester) async {
    final notifier = await pumpScreen(
      tester,
      const NearbySendState(
        phase: NearbySendPhase.pairing,
        pairingCode: '123456',
        selectedPeer: NearbyPeer(
          id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          name: 'Pixel 8',
          address: '192.168.1.8',
          port: 45454,
        ),
      ),
    );

    expect(find.textContaining('Does Pixel 8 show this code?'), findsOneWidget);
    expect(find.text('123456'), findsOneWidget);

    await tester.tap(find.text('Codes match'));
    await tester.pump();

    expect(notifier.accepted, isTrue);
  });

  testWidgets('shows the completion receipt and trusts the device', (
    tester,
  ) async {
    final notifier = await pumpScreen(
      tester,
      NearbySendState(
        phase: NearbySendPhase.completed,
        files: const [
          LanSafFile(
            uri: 'content://note',
            name: 'note.txt',
            size: 120,
            mime: 'text/plain',
          ),
        ],
        selectedPeer: const NearbyPeer(
          id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          name: 'Pixel 8',
          address: '192.168.1.8',
          port: 45454,
        ),
        result: LanSendResult(
          fileCount: 1,
          totalBytes: 120,
          root: Uint8List(32),
        ),
      ),
    );

    expect(find.text('Files sent'), findsOneWidget);
    expect(find.textContaining('delivered and verified'), findsOneWidget);
    expect(find.text('note.txt'), findsOneWidget);
    expect(find.text('Trust Pixel 8?'), findsOneWidget);

    await tester.tap(find.text('Trust this device'));
    await tester.pump();
    expect(notifier.trustRequested, isTrue);
  });

  testWidgets('shows a trusted device on the completion receipt', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      const NearbySendState(
        phase: NearbySendPhase.completed,
        selectedPeer: NearbyPeer(
          id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          name: 'Pixel 8',
          address: '192.168.1.8',
          port: 45454,
          isTrusted: true,
        ),
        peerTrusted: true,
      ),
    );

    expect(find.text('Pixel 8 is a trusted device.'), findsOneWidget);
  });

  testWidgets('connects to a manually entered address', (tester) async {
    final notifier = await pumpScreen(
      tester,
      const NearbySendState(
        phase: NearbySendPhase.picked,
        files: [
          LanSafFile(
            uri: 'content://note',
            name: 'note.txt',
            size: 120,
            mime: 'text/plain',
          ),
        ],
      ),
    );

    await tester.tap(find.text('Enter address'));
    await tester.pumpAndSettle();
    expect(find.text('Enter receiver address'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'not an address');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('Use an address like 192.168.1.5:45454.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '192.168.1.5:45454');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();

    expect(notifier.manual?.authority, '192.168.1.5:45454');
  });

  testWidgets('resumes a retryable failure', (tester) async {
    final notifier = await pumpScreen(
      tester,
      const NearbySendState(
        phase: NearbySendPhase.failed,
        files: [
          LanSafFile(
            uri: 'content://note',
            name: 'note.txt',
            size: 120,
            mime: 'text/plain',
          ),
        ],
        selectedPeer: NearbyPeer(
          id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          name: 'Pixel 8',
          address: '192.168.1.8',
          port: 45454,
        ),
        canResume: true,
        errorMessage: 'Connection lost.',
      ),
    );

    expect(find.text('Resume transfer'), findsOneWidget);
    expect(
      find.text('Open Receive nearby on the other phone before resuming.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Resume transfer'));
    await tester.pump();

    expect(notifier.resumed, isTrue);
  });

  testWidgets('offers another device after a failure with files', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      const NearbySendState(
        phase: NearbySendPhase.failed,
        files: [
          LanSafFile(
            uri: 'content://note',
            name: 'note.txt',
            size: 120,
            mime: 'text/plain',
          ),
        ],
        errorMessage: 'Connection lost.',
      ),
    );

    expect(find.text('Connection lost.'), findsOneWidget);
    expect(find.text('Try another device'), findsOneWidget);
    expect(find.text('Choose files again'), findsOneWidget);
  });

  testWidgets('offers a way out after a failure', (tester) async {
    await pumpScreen(
      tester,
      const NearbySendState(
        phase: NearbySendPhase.failed,
        errorMessage: 'Connection lost.',
      ),
    );

    expect(find.text('Connection lost.'), findsOneWidget);
    expect(find.text('Choose files again'), findsOneWidget);
  });

  testWidgets('shows detailed sending progress', (tester) async {
    await pumpScreen(
      tester,
      const NearbySendState(
        phase: NearbySendPhase.transferring,
        progress: 0.4,
        selectedPeer: NearbyPeer(
          id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          name: 'Pixel 8',
          address: '192.168.1.8',
          port: 45454,
        ),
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

  testWidgets('fits the matching code on a small screen with large text', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      const NearbySendState(
        phase: NearbySendPhase.pairing,
        pairingCode: '123456',
        selectedPeer: NearbyPeer(
          id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          name: 'Pixel 8 with a long device name',
          address: '192.168.1.8',
          port: 45454,
        ),
      ),
      textScale: 2,
      surfaceSize: const Size(320, 568),
    );

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text("Codes don't match"));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits the manual address dialog on a small screen', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      const NearbySendState(
        phase: NearbySendPhase.picked,
        files: [
          LanSafFile(
            uri: 'content://note',
            name: 'note.txt',
            size: 120,
            mime: 'text/plain',
          ),
        ],
      ),
      textScale: 2,
      surfaceSize: const Size(320, 568),
    );

    await tester.ensureVisible(find.text('Enter address'));
    await tester.tap(find.text('Enter address'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Connect'), findsOneWidget);
  });

  testWidgets('fits large text on a small screen', (tester) async {
    await pumpScreen(
      tester,
      const NearbySendState(
        phase: NearbySendPhase.picked,
        files: [
          LanSafFile(
            uri: 'content://note',
            name: 'a-very-long-note-file-name-that-wraps.txt',
            size: 120,
            mime: 'text/plain',
          ),
        ],
        peers: [
          NearbyPeer(
            id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            name: 'Pixel 8 with a long device name',
            address: '192.168.1.8',
            port: 45454,
            isTrusted: true,
          ),
        ],
      ),
      textScale: 2,
      surfaceSize: const Size(320, 568),
    );

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Enter address'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
