import 'dart:io';

import 'package:client/features/nearby_transfer/data/discovery/lan_local_addresses.dart';
import 'package:flutter_test/flutter_test.dart';

InternetAddress ipv4(String value) =>
    InternetAddress(value, type: InternetAddressType.IPv4);

void main() {
  test('drops loopback, link-local and duplicate addresses', () {
    final result = LanLocalAddresses.preferred([
      ipv4('127.0.0.1'),
      ipv4('169.254.10.20'),
      ipv4('192.168.1.8'),
      ipv4('192.168.1.8'),
    ]);

    expect(result, ['192.168.1.8']);
  });

  test('puts private LAN ranges before other IPv4 addresses', () {
    final result = LanLocalAddresses.preferred([
      ipv4('8.8.8.8'),
      ipv4('172.20.0.4'),
      ipv4('10.0.0.9'),
      ipv4('192.168.43.1'),
    ]);

    expect(result, ['192.168.43.1', '10.0.0.9', '172.20.0.4', '8.8.8.8']);
  });

  test('classifies VPN, Wi-Fi and hotspot interface names', () {
    expect(LanLocalAddresses.isVpnInterface('tun0'), isTrue);
    expect(LanLocalAddresses.isVpnInterface('ppp0'), isTrue);
    expect(LanLocalAddresses.isVpnInterface('tailscale0'), isTrue);
    expect(LanLocalAddresses.isVpnInterface('utun0'), isTrue);
    expect(LanLocalAddresses.isVpnInterface('wlan0'), isFalse);
    expect(LanLocalAddresses.isLanInterface('wlan0'), isTrue);
    expect(LanLocalAddresses.isLanInterface('ap0'), isTrue);
    expect(LanLocalAddresses.isLanInterface('softap0'), isTrue);
    expect(LanLocalAddresses.isLanInterface('rmnet_data0'), isFalse);
  });

  test('ignores IPv6 addresses for the manual fallback', () {
    final result = LanLocalAddresses.preferred([
      InternetAddress('fe80::1', type: InternetAddressType.IPv6),
      InternetAddress('2001:db8::1', type: InternetAddressType.IPv6),
    ]);

    expect(result, isEmpty);
  });
}
