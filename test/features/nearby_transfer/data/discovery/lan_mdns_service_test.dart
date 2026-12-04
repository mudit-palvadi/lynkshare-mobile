import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/discovery/lan_mdns.dart';
import 'package:client/features/nearby_transfer/data/discovery/lan_mdns_service.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_messages.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_lan_platform.dart';

String idOf(String seed) =>
    seed.padRight(32, '0').substring(0, 32).toLowerCase();

class FakeMdnsTransport implements LanMdnsTransport {
  final List<Uint8List> sent = [];
  final StreamController<LanMdnsDatagram> _controller =
      StreamController<LanMdnsDatagram>.broadcast();

  bool bound = false;
  bool closed = false;

  @override
  Stream<LanMdnsDatagram> get datagrams => _controller.stream;

  @override
  Future<void> bind() async {
    bound = true;
  }

  @override
  Future<void> send(List<int> data) async {
    sent.add(Uint8List.fromList(data));
  }

  @override
  Future<void> close() async {
    closed = true;
    await _controller.close();
  }

  void emit({
    required List<int> data,
    required InternetAddress address,
    int port = 5353,
  }) {
    _controller.add(
      LanMdnsDatagram(
        address: address,
        port: port,
        data: Uint8List.fromList(data),
      ),
    );
  }
}

LanMdnsService createService(
  FakeMdnsTransport transport, {
  FakeLanPlatform? platform,
}) => LanMdnsService(
  transport: transport,
  deviceId: idOf('a1b2c3d4'),
  deviceName: 'Pixel 8',
  dataPort: 41234,
  platform: platform ?? FakeLanPlatform(),
  localAddresses: () async => [InternetAddress('192.168.1.5')],
  now: () => DateTime(2026, 12, 4, 12),
);

void main() {
  group('LanMdnsService', () {
    test('advertises PTR, SRV, TXT and A records', () async {
      final transport = FakeMdnsTransport();
      final service = createService(transport);
      addTearDown(service.stop);

      await service.startAdvertising();

      expect(transport.bound, isTrue);
      expect(transport.sent, hasLength(1));
      final message = LanDnsMessage.decode(transport.sent.single);
      expect(message.isResponse, isTrue);
      expect(message.answers, hasLength(4));
      expect(
        message.answers.where((record) => record.type == LanDnsType.a),
        hasLength(1),
      );
    });

    test('takes the local-network permission and multicast lock', () async {
      final transport = FakeMdnsTransport();
      final platform = FakeLanPlatform();
      final service = createService(transport, platform: platform);
      addTearDown(service.stop);

      await service.startAdvertising();

      expect(platform.permissionRequests, 1);
      expect(platform.acquireCalls, 1);

      await service.stop();
      expect(platform.releaseCalls, 1);
    });

    test('reannounces on network change', () async {
      final transport = FakeMdnsTransport();
      final service = createService(transport);
      addTearDown(service.stop);
      await service.startAdvertising();
      transport.sent.clear();

      await service.reannounce();

      expect(transport.sent, hasLength(1));
      expect(LanDnsMessage.decode(transport.sent.single).isResponse, isTrue);
    });

    test('scans with a PTR query', () async {
      final transport = FakeMdnsTransport();
      final service = createService(transport);
      addTearDown(service.stop);

      await service.scan();

      expect(transport.sent, hasLength(1));
      final message = LanDnsMessage.decode(transport.sent.single);
      expect(message.isResponse, isFalse);
      expect(message.questions.single.name, LanMdns.service);
    });

    test('adds a peer from a response datagram', () async {
      final transport = FakeMdnsTransport();
      final service = createService(transport);
      addTearDown(service.stop);
      await service.scan();
      transport.sent.clear();

      transport.emit(
        data: LanMdnsResponseBuilder.response(
          deviceId: idOf('deadbeef'),
          deviceName: 'Other phone',
          dataPort: 40100,
          addresses: [InternetAddress('192.168.1.9')],
          caps: const LanCapabilities(),
        ),
        address: InternetAddress('192.168.1.9'),
      );
      await Future<void>.delayed(Duration.zero);

      expect(service.peers, hasLength(1));
      expect(service.peers.single.name, 'Other phone');
      expect(service.peers.single.port, 40100);
    });

    test('answers a service PTR query while advertising', () async {
      final transport = FakeMdnsTransport();
      final service = createService(transport);
      addTearDown(service.stop);
      await service.startAdvertising();
      transport.sent.clear();

      transport.emit(
        data: LanMdnsResponseBuilder.query(),
        address: InternetAddress('192.168.1.9'),
      );
      await Future<void>.delayed(Duration.zero);

      expect(transport.sent, hasLength(1));
      expect(LanDnsMessage.decode(transport.sent.single).isResponse, isTrue);
    });

    test('sends a TTL-zero goodbye and closes on stop', () async {
      final transport = FakeMdnsTransport();
      final service = createService(transport);
      await service.startAdvertising();
      transport.sent.clear();

      await service.stop();

      expect(transport.closed, isTrue);
      expect(transport.sent, hasLength(1));
      final message = LanDnsMessage.decode(transport.sent.single);
      expect(message.answers.every((record) => record.ttl == 0), isTrue);
    });
  });
}
