import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/discovery/lan_manual_address.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(int length, [int seed = 1]) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) & 0xff));

String idOf(String seed) =>
    seed.padRight(32, '0').substring(0, 32).toLowerCase();

void main() {
  group('LanAddressParser', () {
    test('parses IPv4 and hostname endpoints', () {
      final ipv4 = LanAddressParser.parse('192.168.1.42:41234');
      final name = LanAddressParser.parse('pixel.local:9000');

      expect(ipv4?.host, '192.168.1.42');
      expect(ipv4?.port, 41234);
      expect(name?.host, 'pixel.local');
      expect(name?.port, 9000);
    });

    test('parses a bracketed IPv6 endpoint', () {
      final endpoint = LanAddressParser.parse('[fe80::1]:41234');

      expect(endpoint?.host, 'fe80::1');
      expect(endpoint?.port, 41234);
      expect(endpoint?.authority, '[fe80::1]:41234');
    });

    test('parses a LAN QR payload', () {
      final qr = LanQrPayload(
        endpoint: const LanEndpoint(host: '192.168.1.42', port: 41234),
        deviceId: idOf('a1b2'),
        secret: bytes(32),
      );

      final parsed = LanAddressParser.parse(qr.toUri().toString());

      expect(parsed?.host, '192.168.1.42');
      expect(parsed?.port, 41234);
    });

    test('rejects unsafe or incomplete input', () {
      const inputs = [
        '',
        '192.168.1.42',
        '192.168.1.42:0',
        '192.168.1.42:65536',
        'http://192.168.1.42:41234',
        '[fe80::1]',
        'fe80::1:41234',
        'ho st:41234',
        'host:4123 4',
      ];

      for (final input in inputs) {
        expect(
          LanAddressParser.parse(input),
          isNull,
          reason: 'expected "$input" to be rejected',
        );
      }
    });
  });

  group('LanQrPayload', () {
    test('round-trips through a lynk://lan URI', () {
      final payload = LanQrPayload(
        endpoint: const LanEndpoint(host: '10.0.0.7', port: 40100),
        deviceId: idOf('deadbeef'),
        secret: bytes(32, 9),
      );

      final decoded = LanQrPayload.fromUri(payload.toUri());

      expect(decoded.endpoint.host, '10.0.0.7');
      expect(decoded.endpoint.port, 40100);
      expect(decoded.deviceId, payload.deviceId);
      expect(decoded.secret, payload.secret);
      expect(decoded.version, 1);
    });

    test('rejects the wrong scheme, version, id or secret length', () {
      final valid = LanQrPayload(
        endpoint: const LanEndpoint(host: '10.0.0.7', port: 40100),
        deviceId: idOf('deadbeef'),
        secret: bytes(32, 9),
      ).toUri().toString();

      final wrongScheme = valid.replaceFirst('lynk://', 'https://');
      final wrongVersion = valid.replaceFirst('v=1', 'v=2');
      final wrongId = valid.replaceFirst('deadbeef', 'nothex');
      final wrongSecret = valid.replaceFirst('#', '#AAAA');

      for (final uri in [wrongScheme, wrongVersion, wrongId, wrongSecret]) {
        expect(
          () => LanQrPayload.fromUri(Uri.parse(uri)),
          throwsA(isA<LanProtocolException>()),
        );
      }
    });

    test('rejects a missing endpoint or secret', () {
      expect(
        () => LanQrPayload.fromUri(
          Uri.parse('lynk://lan?h=10.0.0.7&p=40100&v=1&id=${idOf('a')}'),
        ),
        throwsA(isA<LanProtocolException>()),
      );
      expect(
        () => LanQrPayload.fromUri(
          Uri.parse('lynk://lan?p=40100&v=1&id=${idOf('a')}#AAAA'),
        ),
        throwsA(isA<LanProtocolException>()),
      );
    });
  });
}
