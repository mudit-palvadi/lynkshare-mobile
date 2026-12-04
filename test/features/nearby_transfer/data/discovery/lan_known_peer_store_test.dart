import 'dart:convert';
import 'dart:io';

import 'package:client/features/nearby_transfer/data/discovery/lan_discovery.dart';
import 'package:client/features/nearby_transfer/data/discovery/lan_known_peer_store.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_messages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String idOf(String seed) =>
    seed.padRight(32, '0').substring(0, 32).toLowerCase();

LanDiscoveryPeer peer({
  String id = 'a1b2c3d4000000000000000000000000',
  String name = 'Other phone',
  String address = '192.168.1.9',
  int port = 40100,
}) => LanDiscoveryPeer(
  id: id,
  name: name,
  port: port,
  address: InternetAddress(address),
  caps: const LanCapabilities(),
  lastSeen: DateTime(2026, 12, 4, 12),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('remembers and reloads a peer', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LanKnownPeerStore(
      preferences: prefs,
      now: () => DateTime(2026, 12, 4, 12),
    );

    await store.remember(peer());
    final loaded = await store.load();

    expect(loaded, hasLength(1));
    expect(loaded.single.id, peer().id);
    expect(loaded.single.name, 'Other phone');
    expect(loaded.single.address, '192.168.1.9');
    expect(loaded.single.port, 40100);
  });

  test('deduplicates by id and keeps the newest endpoint', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LanKnownPeerStore(preferences: prefs);
    await store.remember(peer(address: '192.168.1.9'));
    await store.remember(peer(address: '192.168.1.10', port: 40200));

    final loaded = await store.load();

    expect(loaded, hasLength(1));
    expect(loaded.single.address, '192.168.1.10');
    expect(loaded.single.port, 40200);
  });

  test('ignores malformed rows and trims to maxPeers', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      LanKnownPeerStore.storageKey,
      jsonEncode([
        {'v': 1, 'id': 'bad'},
        for (var i = 0; i < 3; i++)
          {
            'v': 1,
            'id': idOf('a1b2c3d$i'),
            'name': 'Peer $i',
            'address': '192.168.1.${10 + i}',
            'port': 40100,
            'lastSeen': DateTime(2026, 12, 4, 12).millisecondsSinceEpoch + i,
          },
      ]),
    );
    final store = LanKnownPeerStore(
      preferences: prefs,
      maxPeers: 2,
      now: () => DateTime(2026, 12, 4, 12),
    );

    final loaded = await store.load();

    expect(loaded, hasLength(2));
    expect(loaded.first.name, 'Peer 2');
  });

  test('prunes peers older than the maximum age', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      LanKnownPeerStore.storageKey,
      jsonEncode([
        {
          'v': 1,
          'id': idOf('a1b2'),
          'name': 'Old phone',
          'address': '192.168.1.20',
          'port': 40100,
          'lastSeen': DateTime(2026, 1, 1).millisecondsSinceEpoch,
        },
      ]),
    );
    final store = LanKnownPeerStore(
      preferences: prefs,
      now: () => DateTime(2026, 12, 4),
      maxAge: const Duration(days: 30),
    );

    expect(await store.load(), isEmpty);
  });

  test('removes and clears peers', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LanKnownPeerStore(preferences: prefs);
    await store.remember(peer());

    await store.remove(peer().id);
    expect(await store.load(), isEmpty);

    await store.remember(peer());
    await store.clear();
    expect(await store.load(), isEmpty);
  });
}
