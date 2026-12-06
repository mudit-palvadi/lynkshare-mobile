import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../protocol/lan_messages.dart';
import '../protocol/lan_protocol.dart';

enum LanDiscoveryType {
  announce('announce'),
  query('query'),
  bye('bye');

  const LanDiscoveryType(this.wire);

  final String wire;

  static LanDiscoveryType fromWire(String wire) {
    for (final type in values) {
      if (type.wire == wire) return type;
    }
    throw LanProtocolException(
      LanErrorCode.protocol,
      'Unknown discovery type "$wire".',
    );
  }
}

/// One UDP discovery datagram. It is public metadata, never authentication.
class LanDiscoveryPacket {
  LanDiscoveryPacket({
    required this.type,
    required this.id,
    required this.name,
    required this.port,
    required this.caps,
    required Uint8List nonce,
    required this.timestamp,
  }) : nonce = Uint8List.fromList(nonce) {
    LanCodec.require(
      port >= 1 && port <= 65535,
      'Discovery port is out of range.',
    );
    LanCodec.require(
      nonce.length == LanLimits.pairingSaltBytes,
      'Discovery nonce must be ${LanLimits.pairingSaltBytes} bytes.',
    );
    LanCodec.asDeviceId(id, 'id');
    LanCodec.validateDeviceName(name);
    LanCodec.require(timestamp >= 0, 'Discovery timestamp must be >= 0.');
  }

  final LanDiscoveryType type;
  final String id;
  final String name;
  final int port;
  final LanCapabilities caps;
  final Uint8List nonce;
  final int timestamp;

  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'id': id,
    'n': name,
    'p': port,
    'caps': caps.toJson(),
    'nonce': LanCodec.base64Url(nonce),
    'ts': timestamp,
  };

  factory LanDiscoveryPacket.fromJson(Map<String, Object?> json) {
    final version = LanCodec.asInt(json['v'], 'v', min: 1);
    if (version != LanLimits.protocolVersion) {
      throw LanProtocolException(
        LanErrorCode.version,
        'Unsupported discovery version $version.',
      );
    }
    return LanDiscoveryPacket(
      type: LanDiscoveryType.fromWire(LanCodec.asString(json['t'], 't')),
      id: LanCodec.asDeviceId(json['id'], 'id'),
      name: LanCodec.asString(
        json['n'],
        'n',
        maxBytes: LanLimits.maxDeviceNameBytes,
      ),
      port: LanCodec.asInt(json['p'], 'p', min: 1, max: 65535),
      caps: LanCapabilities.fromJson(LanCodec.asMap(json['caps'], 'caps')),
      nonce: LanCodec.asBytes(
        json['nonce'],
        'nonce',
        length: LanLimits.pairingSaltBytes,
      ),
      timestamp: LanCodec.asInt(json['ts'], 'ts'),
    );
  }
}

class LanDiscoveryCodec {
  LanDiscoveryCodec._();

  static const int maxPacketBytes = 1024;

  static Uint8List encode(LanDiscoveryPacket packet) {
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(packet.toJson())));
    LanCodec.require(
      bytes.length <= maxPacketBytes,
      'Discovery packet is too large.',
      code: LanErrorCode.frameTooLarge,
    );
    return bytes;
  }

  static LanDiscoveryPacket decode(List<int> bytes) {
    LanCodec.require(
      bytes.length <= maxPacketBytes,
      'Discovery packet is too large.',
      code: LanErrorCode.frameTooLarge,
    );
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      return LanDiscoveryPacket.fromJson(LanCodec.asMap(decoded, 'payload'));
    } on FormatException {
      LanCodec.fail('Discovery packet is not valid UTF-8 JSON.');
    }
  }
}

class LanDiscoveryPeer {
  const LanDiscoveryPeer({
    required this.id,
    required this.name,
    required this.port,
    required this.address,
    required this.caps,
    required this.lastSeen,
  });

  final String id;
  final String name;
  final int port;
  final InternetAddress address;
  final LanCapabilities caps;
  final DateTime lastSeen;

  String get endpoint => '${address.address}:$port';
}

/// Tracks announced peers. The clock is injected so stale eviction is testable.
class LanDiscoveryRegistry {
  LanDiscoveryRegistry({
    DateTime Function()? now,
    this.staleAfter = const Duration(seconds: 6),
    this.selfId,
  }) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final Duration staleAfter;

  /// This device's id, so its own broadcast is never listed as a peer.
  final String? selfId;

  final Map<String, LanDiscoveryPeer> _peers = {};

  void upsert({
    required LanDiscoveryPacket packet,
    required InternetAddress address,
  }) {
    if (selfId != null && packet.id == selfId) return;
    if (packet.type == LanDiscoveryType.bye) {
      _peers.remove(packet.id);
      return;
    }
    if (packet.type != LanDiscoveryType.announce) return;
    _peers[packet.id] = LanDiscoveryPeer(
      id: packet.id,
      name: packet.name,
      port: packet.port,
      address: address,
      caps: packet.caps,
      lastSeen: _now(),
    );
  }

  void remove(String id) => _peers.remove(id);

  void clear() => _peers.clear();

  void prune() {
    final cutoff = _now().subtract(staleAfter);
    _peers.removeWhere((_, peer) => peer.lastSeen.isBefore(cutoff));
  }

  List<LanDiscoveryPeer> get peers {
    prune();
    final result = _peers.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return List<LanDiscoveryPeer>.unmodifiable(result);
  }
}

/// Interface heuristics and broadcast helpers for discovery.
class LanInterfaces {
  LanInterfaces._();

  static const List<String> _rejectedPrefixes = [
    'lo',
    'tun',
    'tap',
    'ppp',
    'wg',
    'tailscale',
    'docker',
    'veth',
    'br-',
    'virbr',
    'vmnet',
    'vethernet',
    'zt',
    'ham',
  ];

  static final InternetAddress limitedBroadcast = InternetAddress(
    '255.255.255.255',
  );

  static bool isLikelyLan(String name) {
    final lower = name.toLowerCase();
    for (final prefix in _rejectedPrefixes) {
      if (lower.startsWith(prefix)) return false;
    }
    return lower.contains('wlan') ||
        lower.contains('wifi') ||
        lower.contains('wi-fi') ||
        lower.contains('softap') ||
        lower.startsWith('ap') ||
        lower.startsWith('en') ||
        lower.startsWith('eth') ||
        lower.startsWith('wl');
  }

  /// Dart does not expose a netmask, so discovery assumes a /24 for the
  /// directed broadcast. The subnet sweep covers other common home layouts.
  static InternetAddress? directedBroadcast(InternetAddress address) {
    if (address.type != InternetAddressType.IPv4) return null;
    final raw = address.rawAddress;
    if (raw.length != 4) return null;
    final broadcast = Uint8List.fromList([raw[0], raw[1], raw[2], 255]);
    return InternetAddress.fromRawAddress(
      broadcast,
      type: InternetAddressType.IPv4,
    );
  }
}
