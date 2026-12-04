import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/lan_protocol.dart';
import 'lan_discovery.dart';

/// The last known endpoint of a peer, used for the first, zero-delay scan
/// stage before broadcast and mDNS.
class LanKnownPeer {
  LanKnownPeer({
    required this.id,
    required this.name,
    required this.address,
    required this.port,
    required DateTime lastSeen,
  }) : lastSeen = lastSeen.toUtc();

  final String id;
  final String name;
  final String address;
  final int port;
  final DateTime lastSeen;

  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    'id': id,
    'name': name,
    'address': address,
    'port': port,
    'lastSeen': lastSeen.millisecondsSinceEpoch,
  };

  factory LanKnownPeer.fromJson(Map<String, Object?> json) {
    final version = LanCodec.asInt(json['v'], 'v', min: 1);
    if (version != LanLimits.protocolVersion) {
      throw LanProtocolException(
        LanErrorCode.version,
        'Unsupported known-peer version $version.',
      );
    }
    return LanKnownPeer(
      id: LanCodec.asDeviceId(json['id'], 'id'),
      name: LanCodec.asString(
        json['name'],
        'name',
        maxBytes: LanLimits.maxDeviceNameBytes,
      ),
      address: LanCodec.asString(json['address'], 'address', maxBytes: 64),
      port: LanCodec.asInt(json['port'], 'port', min: 1, max: 65535),
      lastSeen: DateTime.fromMillisecondsSinceEpoch(
        LanCodec.asInt(json['lastSeen'], 'lastSeen'),
        isUtc: true,
      ),
    );
  }
}

/// A small, persistent list of peers that answered before.
///
/// It is a discovery shortcut, never a trust list. The handshake still has to
/// authenticate the peer every time.
class LanKnownPeerStore {
  LanKnownPeerStore({
    this.preferences,
    DateTime Function()? now,
    this.maxPeers = 20,
    this.maxAge = const Duration(days: 30),
  }) : _now = now ?? DateTime.now;

  static const String storageKey = 'lan_known_peers_v1';

  final SharedPreferences? preferences;
  final DateTime Function() _now;
  final int maxPeers;
  final Duration maxAge;

  Future<List<LanKnownPeer>> load() async {
    final prefs = await _prefs();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return const [];

    final now = _now().toUtc();
    final byId = <String, LanKnownPeer>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final item in decoded) {
          if (item is! Map) continue;
          try {
            final peer = LanKnownPeer.fromJson(
              item.map((key, value) => MapEntry(key.toString(), value)),
            );
            if (now.difference(peer.lastSeen) > maxAge) continue;
            final existing = byId[peer.id];
            if (existing == null || peer.lastSeen.isAfter(existing.lastSeen)) {
              byId[peer.id] = peer;
            }
          } on LanProtocolException {
            // A malformed row is ignored; the rest of the list still loads.
          }
        }
      }
    } on FormatException {
      return const [];
    }

    final peers = byId.values.toList()
      ..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    final trimmed = peers.take(maxPeers).toList(growable: false);
    if (trimmed.length != peers.length) {
      await _save(trimmed);
    }
    return trimmed;
  }

  Future<void> remember(LanDiscoveryPeer peer) async {
    final current = await load();
    final now = _now().toUtc();
    final existing = current.where((item) => item.id == peer.id).firstOrNull;
    if (existing != null &&
        existing.address == peer.address.address &&
        existing.port == peer.port &&
        now.difference(existing.lastSeen) < const Duration(hours: 1)) {
      return;
    }
    final updated = [
      LanKnownPeer(
        id: peer.id,
        name: peer.name,
        address: peer.address.address,
        port: peer.port,
        lastSeen: now,
      ),
      ...current.where((item) => item.id != peer.id),
    ];
    updated.sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    await _save(updated.take(maxPeers).toList(growable: false));
  }

  Future<void> remove(String id) async {
    final current = await load();
    await _save(current.where((peer) => peer.id != id).toList(growable: false));
  }

  Future<void> clear() async {
    final prefs = await _prefs();
    await prefs.remove(storageKey);
  }

  Future<void> _save(List<LanKnownPeer> peers) async {
    final prefs = await _prefs();
    await prefs.setString(
      storageKey,
      jsonEncode([for (final peer in peers) peer.toJson()]),
    );
  }

  Future<SharedPreferences> _prefs() async =>
      preferences ?? await SharedPreferences.getInstance();
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
