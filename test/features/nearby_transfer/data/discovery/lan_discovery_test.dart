import 'dart:io';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/discovery/lan_discovery.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_messages.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(int length, [int seed = 1]) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) & 0xff));

String idOf(String seed) =>
    seed.padRight(32, '0').substring(0, 32).toLowerCase();

LanDiscoveryPacket announce({
  String id = 'a1b2c3d4000000000000000000000000',
  String name = 'Pixel 8',
  int port = 41234,
}) => LanDiscoveryPacket(
  type: LanDiscoveryType.announce,
  id: id,
  name: name,
  port: port,
  caps: const LanCapabilities(),
  nonce: bytes(16, 1),
  timestamp: 1764800000000,
);

void main() {
  group('LanDiscoveryCodec', () {
    test('round-trips an announce packet', () {
      final packet = announce();
      final decoded = LanDiscoveryCodec.decode(
        LanDiscoveryCodec.encode(packet),
      );

      expect(decoded.type, LanDiscoveryType.announce);
      expect(decoded.id, packet.id);
      expect(decoded.name, 'Pixel 8');
      expect(decoded.port, 41234);
      expect(decoded.nonce, packet.nonce);
      expect(decoded.timestamp, packet.timestamp);
      expect(decoded.caps.chunkSize, LanLimits.defaultChunkSize);
    });

    test('round-trips query and bye packets', () {
      for (final type in [LanDiscoveryType.query, LanDiscoveryType.bye]) {
        final packet = LanDiscoveryPacket(
          type: type,
          id: idOf('deadbeef'),
          name: 'Pixel 8',
          port: 1,
          caps: const LanCapabilities(),
          nonce: bytes(16, 2),
          timestamp: 1,
        );
        final decoded = LanDiscoveryCodec.decode(
          LanDiscoveryCodec.encode(packet),
        );
        expect(decoded.type, type);
      }
    });

    test('rejects a packet over 1,024 bytes', () {
      final packet = announce(name: 'x' * 64);
      final encoded = LanDiscoveryCodec.encode(packet);
      final oversized = Uint8List(LanDiscoveryCodec.maxPacketBytes + 1)
        ..setRange(0, encoded.length, encoded);

      expect(
        () => LanDiscoveryCodec.decode(oversized),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.frameTooLarge,
          ),
        ),
      );
    });

    test('rejects a bad port, id and name', () {
      final cases = <Map<String, Object?>>[
        announce().toJson()..['p'] = 0,
        announce().toJson()..['p'] = 65536,
        announce().toJson()..['id'] = 'short',
        announce().toJson()..['n'] = 'x' * 65,
      ];

      for (final json in cases) {
        expect(
          () => LanDiscoveryPacket.fromJson(json),
          throwsA(isA<LanProtocolException>()),
        );
      }
    });

    test('rejects an unknown packet type', () {
      final json = announce().toJson()..['t'] = 'hello';

      expect(
        () => LanDiscoveryPacket.fromJson(json),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects a wrong nonce length', () {
      final json = announce().toJson()
        ..['nonce'] = LanCodec.base64Url(bytes(8));

      expect(
        () => LanDiscoveryPacket.fromJson(json),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('ignores unknown fields for forward compatibility', () {
      final json = announce().toJson()..['future'] = 'ignored';

      expect(LanDiscoveryPacket.fromJson(json).id, announce().id);
    });
  });

  group('LanDiscoveryRegistry', () {
    test('deduplicates by device id and keeps the latest endpoint', () {
      var now = DateTime(2026, 12, 4, 12);
      final registry = LanDiscoveryRegistry(now: () => now);
      final first = announce(port: 40000);
      final second = announce(port: 40001);

      registry.upsert(packet: first, address: InternetAddress('192.168.1.5'));
      registry.upsert(packet: second, address: InternetAddress('192.168.1.6'));

      expect(registry.peers, hasLength(1));
      expect(registry.peers.single.port, 40001);
      expect(registry.peers.single.address.address, '192.168.1.6');
    });

    test('evicts an entry after six seconds without an announcement', () {
      var now = DateTime(2026, 12, 4, 12);
      final registry = LanDiscoveryRegistry(now: () => now);
      registry.upsert(
        packet: announce(),
        address: InternetAddress('192.168.1.5'),
      );

      now = now.add(const Duration(seconds: 5));
      expect(registry.peers, hasLength(1));

      now = now.add(const Duration(seconds: 2));
      expect(registry.peers, isEmpty);
    });

    test('removes an entry on bye', () {
      final registry = LanDiscoveryRegistry();
      final packet = announce();
      registry.upsert(packet: packet, address: InternetAddress('192.168.1.5'));

      registry.upsert(
        packet: LanDiscoveryPacket(
          type: LanDiscoveryType.bye,
          id: packet.id,
          name: packet.name,
          port: packet.port,
          caps: packet.caps,
          nonce: packet.nonce,
          timestamp: packet.timestamp,
        ),
        address: InternetAddress('192.168.1.5'),
      );

      expect(registry.peers, isEmpty);
    });

    test('ignores this device\'s own announcement', () {
      final packet = announce();
      final registry = LanDiscoveryRegistry(selfId: packet.id);

      registry.upsert(packet: packet, address: InternetAddress('192.168.1.5'));

      expect(registry.peers, isEmpty);
    });

    test('ignores query packets as peers', () {
      final registry = LanDiscoveryRegistry();
      final packet = announce();

      registry.upsert(
        packet: LanDiscoveryPacket(
          type: LanDiscoveryType.query,
          id: packet.id,
          name: packet.name,
          port: packet.port,
          caps: packet.caps,
          nonce: packet.nonce,
          timestamp: packet.timestamp,
        ),
        address: InternetAddress('192.168.1.5'),
      );

      expect(registry.peers, isEmpty);
    });
  });

  group('LanInterfaces', () {
    test('rejects loopback, VPN and container interfaces', () {
      for (final name in [
        'lo',
        'tun0',
        'tap0',
        'ppp0',
        'wg0',
        'tailscale0',
        'docker0',
        'vEthernet (WSL)',
      ]) {
        expect(
          LanInterfaces.isLikelyLan(name),
          isFalse,
          reason: 'expected "$name" to be skipped',
        );
      }
    });

    test('accepts Wi-Fi, hotspot and Ethernet interfaces', () {
      for (final name in [
        'wlan0',
        'wifi0',
        'en0',
        'eth0',
        'Wi-Fi',
        'ap0',
        'softap0',
        'swlan0',
      ]) {
        expect(
          LanInterfaces.isLikelyLan(name),
          isTrue,
          reason: 'expected "$name" to be accepted',
        );
      }
    });

    test('builds a directed /24 broadcast for IPv4', () {
      expect(
        LanInterfaces.directedBroadcast(InternetAddress('192.168.1.42')),
        InternetAddress('192.168.1.255'),
      );
      expect(
        LanInterfaces.directedBroadcast(InternetAddress('10.0.0.7')),
        InternetAddress('10.0.0.255'),
      );
      expect(LanInterfaces.directedBroadcast(InternetAddress('::1')), isNull);
    });
  });
}
