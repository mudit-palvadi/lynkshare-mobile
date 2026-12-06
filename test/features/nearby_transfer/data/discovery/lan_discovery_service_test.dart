import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/discovery/lan_discovery.dart';
import 'package:client/features/nearby_transfer/data/discovery/lan_discovery_service.dart';
import 'package:client/features/nearby_transfer/data/discovery/lan_known_peer_store.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_messages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_lan_platform.dart';

Uint8List bytes(int length, [int seed = 1]) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) & 0xff));

String idOf(String seed) =>
    seed.padRight(32, '0').substring(0, 32).toLowerCase();

class SentDatagram {
  const SentDatagram({
    required this.data,
    required this.address,
    required this.port,
  });

  final Uint8List data;
  final InternetAddress address;
  final int port;
}

class FakeDiscoveryTransport implements LanDiscoveryTransport {
  final List<SentDatagram> sent = [];
  final StreamController<LanDiscoveryDatagram> _controller =
      StreamController<LanDiscoveryDatagram>.broadcast();

  int? boundPort;
  bool closed = false;

  @override
  Stream<LanDiscoveryDatagram> get datagrams => _controller.stream;

  @override
  Future<void> bind({required int port}) async {
    boundPort = port;
  }

  @override
  Future<void> send(List<int> data, InternetAddress address, int port) async {
    sent.add(
      SentDatagram(
        data: Uint8List.fromList(data),
        address: address,
        port: port,
      ),
    );
  }

  @override
  Future<void> close() async {
    closed = true;
    await _controller.close();
  }

  void emit({
    required List<int> data,
    required InternetAddress address,
    int port = 53317,
  }) {
    _controller.add(
      LanDiscoveryDatagram(
        address: address,
        port: port,
        data: Uint8List.fromList(data),
      ),
    );
  }
}

LanDiscoveryService createService(
  FakeDiscoveryTransport transport, {
  List<InternetAddress>? local,
  FakeLanPlatform? platform,
  LanKnownPeerStore? knownPeers,
  int? bindPort,
}) => LanDiscoveryService(
  transport: transport,
  deviceId: idOf('a1b2c3d4'),
  deviceName: 'Pixel 8',
  dataPort: 41234,
  bindPort: bindPort,
  platform: platform ?? FakeLanPlatform(),
  knownPeers: knownPeers,
  localAddresses: () async => local ?? [InternetAddress('192.168.1.5')],
  multicastScanDelay: Duration.zero,
  now: () => DateTime(2026, 12, 4, 12),
);

void main() {
  group('LanDiscoveryService', () {
    test('can bind an ephemeral port while targeting 53317', () async {
      final transport = FakeDiscoveryTransport();
      final service = createService(transport, bindPort: 0);
      addTearDown(service.stop);

      await service.startAdvertising();

      expect(transport.boundPort, 0);
      expect(transport.sent, isNotEmpty);
      for (final datagram in transport.sent) {
        expect(datagram.port, 53317);
      }
    });

    test('announces on broadcast and directed addresses', () async {
      final transport = FakeDiscoveryTransport();
      final service = createService(transport);
      addTearDown(service.stop);

      await service.startAdvertising();

      expect(transport.boundPort, 53317);
      expect(transport.sent, hasLength(2));
      for (final datagram in transport.sent) {
        final packet = LanDiscoveryCodec.decode(datagram.data);
        expect(packet.type, LanDiscoveryType.announce);
        expect(packet.id, idOf('a1b2c3d4'));
        expect(packet.name, 'Pixel 8');
        expect(packet.port, 41234);
      }
      expect(
        transport.sent.map((item) => item.address.address),
        containsAll(['255.255.255.255', '192.168.1.255']),
      );
    });

    test('takes the local-network permission and multicast lock', () async {
      final transport = FakeDiscoveryTransport();
      final platform = FakeLanPlatform();
      final service = createService(transport, platform: platform);
      addTearDown(service.stop);

      await service.startAdvertising();

      expect(platform.permissionRequests, 1);
      expect(platform.acquireCalls, 1);

      await service.stop();
      expect(platform.releaseCalls, 1);
    });

    test('probes known peers before broadcast and sweep', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = LanKnownPeerStore(
        preferences: prefs,
        now: () => DateTime(2026, 12, 4, 12),
      );
      await store.remember(
        LanDiscoveryPeer(
          id: idOf('deadbeef'),
          name: 'Other phone',
          port: 40100,
          address: InternetAddress('192.168.1.9'),
          caps: const LanCapabilities(),
          lastSeen: DateTime(2026, 12, 4, 12),
        ),
      );
      final transport = FakeDiscoveryTransport();
      final service = createService(transport, knownPeers: store);
      addTearDown(service.stop);

      await service.scan();

      expect(transport.sent.first.address.address, '192.168.1.9');
      expect(transport.sent, hasLength(1 + 2 + 253));
    });

    test('accepts a same-id peer from another phone', () async {
      final transport = FakeDiscoveryTransport();
      final service = createService(transport);
      addTearDown(service.stop);
      await service.startAdvertising();

      transport.emit(
        data: LanDiscoveryCodec.encode(
          LanDiscoveryPacket(
            type: LanDiscoveryType.announce,
            id: idOf('a1b2c3d4'),
            name: 'Cloned phone',
            port: 40101,
            caps: const LanCapabilities(),
            nonce: bytes(16),
            timestamp: 2,
          ),
        ),
        address: InternetAddress('192.168.1.9'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(service.peers, hasLength(1));
      expect(service.peers.single.name, 'Cloned phone');
      expect(service.peers.single.address.address, '192.168.1.9');

      // A packet from our own address is still filtered as self.
      transport.emit(
        data: LanDiscoveryCodec.encode(
          LanDiscoveryPacket(
            type: LanDiscoveryType.announce,
            id: idOf('a1b2c3d4'),
            name: 'This phone',
            port: 40102,
            caps: const LanCapabilities(),
            nonce: bytes(16),
            timestamp: 3,
          ),
        ),
        address: InternetAddress('192.168.1.5'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(service.peers, hasLength(1));
      expect(service.peers.single.name, 'Cloned phone');
    });

    test('remembers an announced peer', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = LanKnownPeerStore(preferences: prefs);
      final transport = FakeDiscoveryTransport();
      final service = createService(transport, knownPeers: store);
      addTearDown(service.stop);
      await service.scan();
      transport.sent.clear();

      transport.emit(
        data: LanDiscoveryCodec.encode(
          LanDiscoveryPacket(
            type: LanDiscoveryType.announce,
            id: idOf('deadbeef'),
            name: 'Other phone',
            port: 40100,
            caps: const LanCapabilities(),
            nonce: bytes(16),
            timestamp: 1,
          ),
        ),
        address: InternetAddress('192.168.1.9'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final known = await store.load();
      expect(known, hasLength(1));
      expect(known.single.address, '192.168.1.9');
    });

    test('reannounces on network change', () async {
      final transport = FakeDiscoveryTransport();
      final service = createService(transport);
      addTearDown(service.stop);
      await service.startAdvertising();
      transport.sent.clear();

      await service.reannounce();

      expect(transport.sent, hasLength(2));
      expect(
        transport.sent
            .map((item) => LanDiscoveryCodec.decode(item.data).type)
            .toSet(),
        {LanDiscoveryType.announce},
      );
    });

    test('scans the /24 after the multicast query', () async {
      final transport = FakeDiscoveryTransport();
      final service = createService(transport);
      addTearDown(service.stop);

      await service.scan();

      final queries = transport.sent
          .map((item) => LanDiscoveryCodec.decode(item.data))
          .where((packet) => packet.type == LanDiscoveryType.query)
          .toList();
      expect(queries, hasLength(255));
      expect(
        transport.sent.map((item) => item.address.address),
        containsAll(['255.255.255.255', '192.168.1.255']),
      );
      expect(
        transport.sent.map((item) => item.address.address),
        contains('192.168.1.1'),
      );
      expect(
        transport.sent.map((item) => item.address.address),
        contains('192.168.1.254'),
      );
      expect(
        transport.sent.map((item) => item.address.address),
        isNot(contains('192.168.1.5')),
      );
    });

    test('answers a query with a unicast announce', () async {
      final transport = FakeDiscoveryTransport();
      final service = createService(transport);
      addTearDown(service.stop);
      await service.startAdvertising();
      transport.sent.clear();

      transport.emit(
        data: LanDiscoveryCodec.encode(
          LanDiscoveryPacket(
            type: LanDiscoveryType.query,
            id: idOf('deadbeef'),
            name: 'Other phone',
            port: 40100,
            caps: const LanCapabilities(),
            nonce: bytes(16),
            timestamp: 1,
          ),
        ),
        address: InternetAddress('192.168.1.9'),
        port: 53317,
      );
      await Future<void>.delayed(Duration.zero);

      expect(transport.sent, hasLength(1));
      expect(transport.sent.single.address.address, '192.168.1.9');
      expect(transport.sent.single.port, 53317);
      expect(
        LanDiscoveryCodec.decode(transport.sent.single.data).type,
        LanDiscoveryType.announce,
      );
    });

    test(
      'adds an announced peer and ignores self and malformed packets',
      () async {
        final transport = FakeDiscoveryTransport();
        final service = createService(transport);
        addTearDown(service.stop);
        await service.scan();
        transport.sent.clear();

        final peer = LanDiscoveryPacket(
          type: LanDiscoveryType.announce,
          id: idOf('deadbeef'),
          name: 'Other phone',
          port: 40100,
          caps: const LanCapabilities(),
          nonce: bytes(16),
          timestamp: 1,
        );
        transport.emit(
          data: LanDiscoveryCodec.encode(peer),
          address: InternetAddress('192.168.1.9'),
        );
        await Future<void>.delayed(Duration.zero);

        expect(service.peers, hasLength(1));
        expect(service.peers.single.name, 'Other phone');
        expect(service.peers.single.port, 40100);

        transport.emit(
          data: LanDiscoveryCodec.encode(
            LanDiscoveryPacket(
              type: LanDiscoveryType.announce,
              id: idOf('a1b2c3d4'),
              name: 'Pixel 8',
              port: 41234,
              caps: const LanCapabilities(),
              nonce: bytes(16),
              timestamp: 1,
            ),
          ),
          address: InternetAddress('192.168.1.5'),
        );
        transport.emit(
          data: [0xff, 0x00, 0x01],
          address: InternetAddress('192.168.1.9'),
        );
        await Future<void>.delayed(Duration.zero);

        expect(service.peers, hasLength(1));
      },
    );

    test('sends bye and closes the transport on stop', () async {
      final transport = FakeDiscoveryTransport();
      final service = createService(transport);
      await service.startAdvertising();
      transport.sent.clear();

      await service.stop();

      expect(transport.closed, isTrue);
      expect(transport.sent, hasLength(2));
      expect(
        transport.sent
            .map((item) => LanDiscoveryCodec.decode(item.data).type)
            .toSet(),
        {LanDiscoveryType.bye},
      );
    });
  });
}
