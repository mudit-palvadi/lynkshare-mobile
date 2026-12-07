import 'dart:convert';

import 'package:client/features/nearby_transfer/data/discovery/lan_device_name.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const id = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';

  test('falls back to the install id when the system name is absent', () {
    expect(LanDeviceName.resolve(null, id), 'LynkShare a1b2');
    expect(LanDeviceName.resolve('  ', id), 'LynkShare a1b2');
  });

  test('uses and trims the Android device name', () {
    expect(LanDeviceName.resolve('  Pixel 8  ', id), 'Pixel 8');
  });

  test('truncates a long name to the protocol limit', () {
    final name = LanDeviceName.resolve('x' * 100, id);
    expect(utf8.encode(name).length, lessThanOrEqualTo(64));
    expect(name, isNotEmpty);
  });

  test('rejects a name with control characters and uses the fallback', () {
    expect(LanDeviceName.resolve('Bad\nName', id), 'LynkShare a1b2');
    expect(
      () => LanCodec.validateDeviceName('Bad\nName'),
      throwsA(isA<LanProtocolException>()),
    );
  });
}
