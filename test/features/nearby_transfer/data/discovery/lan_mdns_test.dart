import 'dart:io';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/discovery/lan_mdns.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_messages.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(int length, [int seed = 1]) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) & 0xff));

String idOf(String seed) =>
    seed.padRight(32, '0').substring(0, 32).toLowerCase();

void main() {
  group('LanDnsName', () {
    test('round-trips an ordinary name', () {
      final encoded = LanDnsName.encode('lynk-abc._lynkshare._tcp.local');
      final (name, next) = LanDnsName.decode(encoded, 0);

      expect(name, 'lynk-abc._lynkshare._tcp.local');
      expect(next, encoded.length);
    });

    test('follows a compression pointer', () {
      final nameBytes = <int>[
        3,
        0x77,
        0x77,
        0x77,
        7,
        0x65,
        0x78,
        0x61,
        0x6d,
        0x70,
        0x6c,
        0x65,
        0,
      ];
      final data = Uint8List.fromList([0xc0, 0x02, ...nameBytes]);
      final (name, next) = LanDnsName.decode(data, 0);

      expect(name, 'www.example');
      expect(next, 2);
      expect(LanDnsName.decode(data, 2).$1, 'www.example');
    });

    test('rejects a compression loop and truncation', () {
      expect(
        () => LanDnsName.decode(Uint8List.fromList([0xc0, 0x00]), 0),
        throwsA(isA<LanProtocolException>()),
      );
      expect(
        () => LanDnsName.decode(Uint8List.fromList([3, 0x61]), 0),
        throwsA(isA<LanProtocolException>()),
      );
    });
  });

  group('LanDnsMessage', () {
    test('round-trips a PTR query', () {
      final query = LanDnsMessage.decode(LanMdnsResponseBuilder.query());

      expect(query.isResponse, isFalse);
      expect(query.questions, hasLength(1));
      expect(query.questions.single.name, LanMdns.service);
      expect(query.questions.single.type, LanDnsType.ptr);
    });

    test('round-trips a response with PTR, SRV, TXT and A records', () {
      final encoded = LanMdnsResponseBuilder.response(
        deviceId: idOf('a1b2'),
        deviceName: 'Pixel 8',
        dataPort: 41234,
        addresses: [InternetAddress('192.168.1.5')],
        caps: const LanCapabilities(),
      );
      final message = LanDnsMessage.decode(encoded);

      expect(message.isResponse, isTrue);
      expect(message.answers, hasLength(4));
      expect(message.answers[0].type, LanDnsType.ptr);
      expect(message.answers[0].ptrTarget, LanMdns.instance(idOf('a1b2')));
      expect(message.answers[1].type, LanDnsType.srv);
      expect(message.answers[1].srvPort, 41234);
      expect(message.answers[2].type, LanDnsType.txt);
      expect(message.answers[2].txtValues, contains('name=Pixel 8'));
      expect(message.answers[3].type, LanDnsType.a);
      expect(message.answers[3].address?.address, '192.168.1.5');
    });

    test('rejects truncated and trailing data', () {
      final encoded = LanMdnsResponseBuilder.query();
      expect(
        () => LanDnsMessage.decode(
          Uint8List.sublistView(encoded, 0, encoded.length - 1),
        ),
        throwsA(isA<LanProtocolException>()),
      );
      expect(
        () => LanDnsMessage.decode(Uint8List.fromList([...encoded, 0])),
        throwsA(isA<LanProtocolException>()),
      );
    });
  });

  group('LanMdnsPeerCache', () {
    test('builds a peer from one complete response', () {
      final now = DateTime(2026, 12, 4, 12);
      final cache = LanMdnsPeerCache(selfId: idOf('a1b2c3d4'), now: () => now);
      final message = LanDnsMessage.decode(
        LanMdnsResponseBuilder.response(
          deviceId: idOf('deadbeef'),
          deviceName: 'Other phone',
          dataPort: 40100,
          addresses: [InternetAddress('192.168.1.9')],
          caps: const LanCapabilities(),
        ),
      );

      cache.apply(message, sourceAddress: InternetAddress('192.168.1.9'));

      expect(cache.peers, hasLength(1));
      final peer = cache.peers.single;
      expect(peer.id, idOf('deadbeef'));
      expect(peer.name, 'Other phone');
      expect(peer.port, 40100);
      expect(peer.address.address, '192.168.1.9');
    });

    test('uses the datagram source when the A record is absent', () {
      final cache = LanMdnsPeerCache(selfId: idOf('a1b2c3d4'));
      final message = LanDnsMessage.decode(
        LanMdnsResponseBuilder.response(
          deviceId: idOf('deadbeef'),
          deviceName: 'Other phone',
          dataPort: 40100,
          addresses: const [],
          caps: const LanCapabilities(),
        ),
      );

      cache.apply(message, sourceAddress: InternetAddress('192.168.1.9'));

      expect(cache.peers.single.address.address, '192.168.1.9');
    });

    test('removes a peer on a TTL-zero goodbye', () {
      final cache = LanMdnsPeerCache(selfId: idOf('a1b2c3d4'));
      cache.apply(
        LanDnsMessage.decode(
          LanMdnsResponseBuilder.response(
            deviceId: idOf('deadbeef'),
            deviceName: 'Other phone',
            dataPort: 40100,
            addresses: [InternetAddress('192.168.1.9')],
            caps: const LanCapabilities(),
          ),
        ),
        sourceAddress: InternetAddress('192.168.1.9'),
      );
      expect(cache.peers, hasLength(1));

      cache.apply(
        LanDnsMessage.decode(
          LanMdnsResponseBuilder.goodbye(
            deviceId: idOf('deadbeef'),
            deviceName: 'Other phone',
            dataPort: 40100,
            addresses: [InternetAddress('192.168.1.9')],
            caps: const LanCapabilities(),
          ),
        ),
        sourceAddress: InternetAddress('192.168.1.9'),
      );

      expect(cache.peers, isEmpty);
    });

    test('filters this device and tolerates a malformed caps TXT', () {
      final cache = LanMdnsPeerCache(selfId: idOf('a1b2c3d4'));
      final instance = LanMdns.instance(idOf('a1b2c3d4'));
      final host = LanMdns.host(idOf('a1b2c3d4'));
      final message = LanDnsMessage.response(
        answers: [
          LanDnsRecord.ptr(name: LanMdns.service, target: instance),
          LanDnsRecord.srv(name: instance, target: host, port: 40100),
          LanDnsRecord.txt(
            name: instance,
            values: ['id=${idOf('a1b2c3d4')}', 'name=Pixel 8', 'caps=not-json'],
          ),
          LanDnsRecord.a(name: host, address: InternetAddress('192.168.1.5')),
        ],
      );

      cache.apply(message);

      expect(cache.peers, isEmpty);
    });
  });
}
