import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/crypto/lan_crypto.dart';
import 'package:client/features/nearby_transfer/data/discovery/lan_discovery_service.dart';
import 'package:client/features/nearby_transfer/data/discovery/lan_platform_service.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_file_publisher.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_file_source.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_identity_store.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_space_preflight.dart';
import 'package:client/features/nearby_transfer/presentation/providers/nearby_receive_notifier.dart';
import 'package:client/features/nearby_transfer/presentation/providers/nearby_send_notifier.dart';
import 'package:client/features/onboarding/presentation/providers/onboarding_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePlatform implements LanPlatform {
  _FakePlatform(this._name);

  final String _name;

  @override
  Future<bool> ensureLocalNetworkPermission() async => true;

  @override
  Future<void> acquireMulticastLock() async {}

  @override
  Future<void> releaseMulticastLock() async {}

  @override
  Future<void> setKeepScreenOn(bool on) async {}

  @override
  Future<String?> deviceName() async => _name;
}

class _FakeIdentityStore extends LanIdentityStore {
  _FakeIdentityStore(this.identity);

  final LanIdentity identity;

  @override
  Future<LanIdentity> loadOrCreate() async => identity;

  @override
  Future<void> clear() async {}
}

class _FakeDiscoveryTransport extends UdpLanDiscoveryTransport {
  final StreamController<LanDiscoveryDatagram> _controller =
      StreamController<LanDiscoveryDatagram>.broadcast();

  @override
  Stream<LanDiscoveryDatagram> get datagrams => _controller.stream;

  @override
  Future<void> bind({required int port}) async {}

  @override
  Future<void> send(List<int> data, InternetAddress address, int port) async {}

  @override
  Future<void> close() async {}

  @override
  Future<void> dispose() async {
    if (!_controller.isClosed) await _controller.close();
  }
}

class _FakeFreeSpace implements LanFreeSpaceProvider {
  _FakeFreeSpace(this.bytes);

  final int bytes;

  @override
  Future<int?> availableBytes(String path) async => bytes;
}

class _FakePicker implements LanSafPicker {
  _FakePicker(this.files, this.contents);

  final List<LanSafFile> files;
  final Map<String, Uint8List> contents;

  @override
  Future<List<LanSafFile>> pickFiles() async => files;

  @override
  Future<Uint8List> readAt(String uri, int offset, int length) async =>
      Uint8List.sublistView(contents[uri]!, offset, offset + length);
}

class _TestSendNotifier extends NearbySendNotifier {
  @override
  Future<void> startScan() async {
    // Discovery is bypassed in this test; the loopback endpoint is selected.
  }
}

Future<void> _waitFor<T>(
  T Function() read,
  bool Function(T value) predicate, {
  Duration timeout = const Duration(seconds: 20),
  String? description,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    final value = read();
    if (predicate(value)) return;
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  throw TimeoutException('Timed out waiting for ${description ?? 'state'}.');
}

class _FlowHarness {
  _FlowHarness._({
    required this.receiverContainer,
    required this.senderContainer,
    required this.receiverSub,
    required this.senderSub,
    required this.receiver,
    required this.sender,
    required this.receiverIdentity,
    required this.content,
  });

  final ProviderContainer receiverContainer;
  final ProviderContainer senderContainer;
  final ProviderSubscription<NearbyReceiveState> receiverSub;
  final ProviderSubscription<NearbySendState> senderSub;
  final NearbyReceiveNotifier receiver;
  final NearbySendNotifier sender;
  final LanIdentity receiverIdentity;
  final Uint8List content;

  static Future<_FlowHarness> create({
    required Directory temp,
    required int contentBytes,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final senderIdentity = await LanIdentity.fromSeed(
      List<int>.generate(32, (index) => index + 1),
    );
    final receiverIdentity = await LanIdentity.fromSeed(
      List<int>.generate(32, (index) => index + 91),
    );
    final content = Uint8List.fromList(
      List<int>.generate(contentBytes, (index) => (index * 7) & 0xff),
    );
    const uri = 'content://test/file.bin';
    final picker = _FakePicker(
      [
        LanSafFile(
          uri: uri,
          name: 'file.bin',
          size: content.length,
          mime: 'application/octet-stream',
        ),
      ],
      {uri: content},
    );

    final receiverContainer = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        lanIdentityStoreProvider.overrideWithValue(
          _FakeIdentityStore(receiverIdentity),
        ),
        lanPlatformProvider.overrideWithValue(_FakePlatform('Receiver Phone')),
        lanDiscoveryTransportProvider.overrideWithValue(
          _FakeDiscoveryTransport(),
        ),
        lanLocalAddressesProvider.overrideWith(
          (ref) async => const ['127.0.0.1'],
        ),
        lanCheckpointRootProvider.overrideWith(
          (ref) async => Directory('${temp.path}/sessions'),
        ),
        lanFilePublisherProvider.overrideWithValue(
          LanFilePublisher(
            fallbackDirectory: () async => Directory('${temp.path}/out'),
          ),
        ),
        lanFreeSpaceProvider.overrideWithValue(_FakeFreeSpace(1 << 40)),
      ],
    );
    final receiverSub = receiverContainer.listen(
      nearbyReceiveProvider,
      (_, _) {},
    );

    final senderContainer = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        lanIdentityStoreProvider.overrideWithValue(
          _FakeIdentityStore(senderIdentity),
        ),
        lanPlatformProvider.overrideWithValue(_FakePlatform('Sender Phone')),
        lanDiscoveryTransportProvider.overrideWithValue(
          _FakeDiscoveryTransport(),
        ),
        lanLocalAddressesProvider.overrideWith((ref) async => const <String>[]),
        lanSafPickerProvider.overrideWithValue(picker),
        nearbySendProvider.overrideWith(_TestSendNotifier.new),
      ],
    );
    final senderSub = senderContainer.listen(nearbySendProvider, (_, _) {});

    return _FlowHarness._(
      receiverContainer: receiverContainer,
      senderContainer: senderContainer,
      receiverSub: receiverSub,
      senderSub: senderSub,
      receiver: receiverContainer.read(nearbyReceiveProvider.notifier),
      sender: senderContainer.read(nearbySendProvider.notifier),
      receiverIdentity: receiverIdentity,
      content: content,
    );
  }

  Future<int> startReceiver() async {
    await receiver.start();
    await _waitFor(
      () => receiverContainer.read(nearbyReceiveProvider),
      (state) =>
          state.phase == NearbyReceivePhase.waiting &&
          state.connectionAddress != null,
      description: 'receiver waiting',
    );
    final address = receiverContainer
        .read(nearbyReceiveProvider)
        .connectionAddress!
        .split('\n')
        .first;
    return int.parse(address.split(':').last);
  }

  Future<void> startSender(int port) async {
    await sender.pickFiles();
    unawaited(
      sender.selectPeer(
        NearbyPeer(
          id: receiverIdentity.id,
          name: 'Receiver Phone',
          address: '127.0.0.1',
          port: port,
        ),
      ),
    );
  }

  Future<void> confirmPairing() async {
    await _waitFor(
      () => senderContainer.read(nearbySendProvider),
      (state) =>
          state.phase == NearbySendPhase.pairing && state.pairingCode != null,
      description: 'sender pairing code',
    );
    await _waitFor(
      () => receiverContainer.read(nearbyReceiveProvider),
      (state) =>
          state.phase == NearbyReceivePhase.pairing &&
          state.pairingCode != null,
      description: 'receiver pairing code',
    );
    expect(
      senderContainer.read(nearbySendProvider).pairingCode,
      receiverContainer.read(nearbyReceiveProvider).pairingCode,
    );
    sender.acceptCode();
  }

  Future<void> waitForOffer() async {
    await _waitFor(
      () => receiverContainer.read(nearbyReceiveProvider),
      (state) => state.phase == NearbyReceivePhase.offer,
      description: 'receiver offer dialog',
    );
    await _waitFor(
      () => senderContainer.read(nearbySendProvider),
      (state) => state.phase == NearbySendPhase.transferring,
      description: 'sender transferring',
    );
  }

  Future<void> close() async {
    await sender.cancel();
    await receiver.cancel();
    senderSub.close();
    receiverSub.close();
    senderContainer.dispose();
    receiverContainer.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('lynk-flow-');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('nearby transfer pairs, accepts and completes', () async {
    final flow = await _FlowHarness.create(
      temp: temp,
      contentBytes: 2500 * 1024,
    );
    addTearDown(flow.close);

    final port = await flow.startReceiver();
    await flow.startSender(port);
    await flow.confirmPairing();
    await flow.waitForOffer();

    expect(flow.receiver.acceptOffer(), isTrue);
    // The receive screen pushes and calls start() after accept; it must not
    // disturb the live transfer.
    unawaited(
      flow.receiverContainer
          .read(nearbyVisibilityProvider.notifier)
          .setVisible(true),
    );
    unawaited(flow.receiver.start());

    await _waitFor(
      () => flow.receiverContainer.read(nearbyReceiveProvider),
      (state) => state.phase == NearbyReceivePhase.completed,
      description: 'receiver completed',
    );
    await _waitFor(
      () => flow.senderContainer.read(nearbySendProvider),
      (state) => state.phase == NearbySendPhase.completed,
      description: 'sender completed',
    );

    final saved = await Directory(
      '${temp.path}/out',
    ).list().where((entity) => entity is File).cast<File>().toList();
    expect(saved, hasLength(1));
    expect(await saved.single.readAsBytes(), flow.content);
  }, timeout: const Timeout(Duration(seconds: 45)));

  test(
    'a sender that drops while the offer is open returns the receiver to waiting',
    () async {
      final flow = await _FlowHarness.create(
        temp: temp,
        contentBytes: 70 * 1024,
      );
      addTearDown(flow.close);

      final port = await flow.startReceiver();
      await flow.startSender(port);
      await flow.confirmPairing();
      await flow.waitForOffer();

      // The sender goes away instead of the receiver accepting. The receiver
      // must abandon the dead offer promptly and become discoverable again,
      // not stay stuck on a stale dialog.
      await flow.sender.cancel();
      await _waitFor(
        () => flow.receiverContainer.read(nearbyReceiveProvider),
        (state) =>
            state.phase == NearbyReceivePhase.waiting &&
            state.offer == null &&
            state.connectionAddress != null,
        timeout: const Duration(seconds: 10),
        description: 'receiver back to waiting',
      );
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
