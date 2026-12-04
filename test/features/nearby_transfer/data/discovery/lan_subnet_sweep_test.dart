import 'dart:io';

import 'package:client/features/nearby_transfer/data/discovery/lan_subnet_sweep.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LanSubnetSweep', () {
    test('enumerates a /24 without the local address', () {
      final addresses = LanSubnetSweep.addresses(
        InternetAddress('192.168.1.5'),
      );

      expect(addresses, hasLength(253));
      expect(addresses.first.address, '192.168.1.1');
      expect(addresses.last.address, '192.168.1.254');
      expect(
        addresses.map((address) => address.address),
        isNot(contains('192.168.1.5')),
      );
    });

    test('handles a different /24', () {
      final addresses = LanSubnetSweep.addresses(InternetAddress('10.0.0.7'));

      expect(addresses, hasLength(253));
      expect(addresses.first.address, '10.0.0.1');
      expect(addresses.last.address, '10.0.0.254');
      expect(
        addresses.map((address) => address.address),
        isNot(contains('10.0.0.7')),
      );
    });

    test('returns nothing for IPv6 or invalid input', () {
      expect(LanSubnetSweep.addresses(InternetAddress('fe80::1')), isEmpty);
      expect(LanSubnetSweep.addresses(InternetAddress('0.0.0.0')), isEmpty);
    });
  });
}
