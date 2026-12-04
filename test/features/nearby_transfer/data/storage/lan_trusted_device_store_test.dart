import 'dart:convert';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_trusted_device_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List bytes(int length, [int seed = 1]) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) & 0xff));

String idOf(String seed) =>
    seed.padRight(32, '0').substring(0, 32).toLowerCase();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('pins a device and detects a changed key', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LanTrustedDeviceStore(
      preferences: prefs,
      now: () => DateTime(2026, 12, 4, 12),
    );
    final key = bytes(32, 1);

    await store.trust(id: idOf('a1b2'), name: 'Pixel 8', ik: key);

    expect(await store.isTrusted(idOf('a1b2'), key), isTrue);
    expect(await store.isTrusted(idOf('a1b2'), bytes(32, 2)), isFalse);
    final device = await store.find(idOf('a1b2'));
    expect(device?.name, 'Pixel 8');
    expect(device?.autoAccept, isFalse);
  });

  test('updates auto-accept without changing the pin', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LanTrustedDeviceStore(preferences: prefs);
    final key = bytes(32, 1);
    await store.trust(id: idOf('a1b2'), name: 'Pixel 8', ik: key);

    await store.setAutoAccept(idOf('a1b2'), true);

    final device = await store.find(idOf('a1b2'));
    expect(device?.autoAccept, isTrue);
    expect(device?.ik, key);
  });

  test('replaces an old pin when the device is paired again', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LanTrustedDeviceStore(preferences: prefs);
    await store.trust(id: idOf('a1b2'), name: 'Pixel 8', ik: bytes(32, 1));

    await store.trust(id: idOf('a1b2'), name: 'Pixel 8 new', ik: bytes(32, 2));

    final devices = await store.load();
    expect(devices, hasLength(1));
    expect(devices.single.name, 'Pixel 8 new');
    expect(devices.single.ik, bytes(32, 2));
  });

  test('ignores malformed rows and prunes old pins', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      LanTrustedDeviceStore.storageKey,
      jsonEncode([
        {'v': 1, 'id': 'bad'},
        {
          'v': 1,
          'id': idOf('a1b2'),
          'name': 'Old phone',
          'ik': LanCodec.base64Url(bytes(32)),
          'lastSeen': DateTime(2025, 1, 1).millisecondsSinceEpoch,
          'autoAccept': false,
        },
      ]),
    );
    final store = LanTrustedDeviceStore(
      preferences: prefs,
      now: () => DateTime(2026, 12, 4),
      maxAge: const Duration(days: 30),
    );

    expect(await store.load(), isEmpty);
  });

  test('removes and clears pins', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LanTrustedDeviceStore(preferences: prefs);
    await store.trust(id: idOf('a1b2'), name: 'Pixel 8', ik: bytes(32));

    await store.remove(idOf('a1b2'));
    expect(await store.load(), isEmpty);

    await store.trust(id: idOf('a1b2'), name: 'Pixel 8', ik: bytes(32));
    await store.clear();
    expect(await store.load(), isEmpty);
  });
}
