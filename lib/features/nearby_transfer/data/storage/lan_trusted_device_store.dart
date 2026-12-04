import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/lan_protocol.dart';

class LanTrustedDevice {
  LanTrustedDevice({
    required this.id,
    required this.name,
    required Uint8List ik,
    required DateTime lastSeen,
    this.autoAccept = false,
  }) : ik = Uint8List.fromList(ik),
       lastSeen = lastSeen.toUtc();

  final String id;
  final String name;
  final Uint8List ik;
  final DateTime lastSeen;
  final bool autoAccept;

  LanTrustedDevice copyWith({
    String? name,
    DateTime? lastSeen,
    bool? autoAccept,
  }) => LanTrustedDevice(
    id: id,
    name: name ?? this.name,
    ik: ik,
    lastSeen: lastSeen ?? this.lastSeen,
    autoAccept: autoAccept ?? this.autoAccept,
  );

  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    'id': id,
    'name': name,
    'ik': LanCodec.base64Url(ik),
    'lastSeen': lastSeen.millisecondsSinceEpoch,
    'autoAccept': autoAccept,
  };

  factory LanTrustedDevice.fromJson(Map<String, Object?> json) {
    final version = LanCodec.asInt(json['v'], 'v', min: 1);
    if (version != LanLimits.protocolVersion) {
      throw LanProtocolException(
        LanErrorCode.version,
        'Unsupported trusted-device version $version.',
      );
    }
    final device = LanTrustedDevice(
      id: LanCodec.asDeviceId(json['id'], 'id'),
      name: LanCodec.asString(
        json['name'],
        'name',
        maxBytes: LanLimits.maxDeviceNameBytes,
      ),
      ik: LanCodec.asBytes(json['ik'], 'ik', length: LanLimits.keyBytes),
      lastSeen: DateTime.fromMillisecondsSinceEpoch(
        LanCodec.asInt(json['lastSeen'], 'lastSeen'),
        isUtc: true,
      ),
      autoAccept: LanCodec.asBool(json['autoAccept'], 'autoAccept'),
    );
    LanCodec.validateDeviceName(device.name);
    return device;
  }
}

/// Pinned peers from successful first pairings. A pin is a security fact, so
/// a changed identity is never auto-trusted; the UI must ask for a new pairing.
class LanTrustedDeviceStore {
  LanTrustedDeviceStore({
    this.preferences,
    DateTime Function()? now,
    this.maxPeers = 100,
    this.maxAge = const Duration(days: 180),
  }) : _now = now ?? DateTime.now;

  static const String storageKey = 'lan_trusted_devices_v1';

  final SharedPreferences? preferences;
  final DateTime Function() _now;
  final int maxPeers;
  final Duration maxAge;

  Future<List<LanTrustedDevice>> load() async {
    final prefs = await _prefs();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return const [];
    final now = _now().toUtc();
    final byId = <String, LanTrustedDevice>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final item in decoded) {
          if (item is! Map) continue;
          try {
            final device = LanTrustedDevice.fromJson(
              item.map((key, value) => MapEntry(key.toString(), value)),
            );
            if (now.difference(device.lastSeen) > maxAge) continue;
            final existing = byId[device.id];
            if (existing == null ||
                device.lastSeen.isAfter(existing.lastSeen)) {
              byId[device.id] = device;
            }
          } on LanProtocolException {
            // Ignore one malformed row.
          }
        }
      }
    } on FormatException {
      return const [];
    }
    final devices = byId.values.toList()
      ..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    final trimmed = devices.take(maxPeers).toList(growable: false);
    if (trimmed.length != devices.length) {
      await _save(trimmed);
    }
    return trimmed;
  }

  Future<LanTrustedDevice?> find(String id) async {
    final devices = await load();
    for (final device in devices) {
      if (device.id == id) return device;
    }
    return null;
  }

  Future<bool> isTrusted(String id, Uint8List identityKey) async {
    final device = await find(id);
    return device != null && _bytesEqual(device.ik, identityKey);
  }

  Future<void> trust({
    required String id,
    required String name,
    required Uint8List ik,
    bool autoAccept = false,
  }) async {
    LanCodec.asDeviceId(id, 'id');
    LanCodec.validateDeviceName(name);
    LanCodec.require(
      ik.length == LanLimits.keyBytes,
      'Identity key must be ${LanLimits.keyBytes} bytes.',
    );
    final devices = await load();
    final updated = <LanTrustedDevice>[
      LanTrustedDevice(
        id: id,
        name: name,
        ik: ik,
        lastSeen: _now(),
        autoAccept: autoAccept,
      ),
      ...devices.where((device) => device.id != id),
    ];
    updated.sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    await _save(updated.take(maxPeers).toList(growable: false));
  }

  Future<void> setAutoAccept(String id, bool autoAccept) async {
    final devices = await load();
    final updated = [
      for (final device in devices)
        device.id == id ? device.copyWith(autoAccept: autoAccept) : device,
    ];
    await _save(updated);
  }

  Future<void> remove(String id) async {
    final devices = await load();
    await _save(
      devices.where((device) => device.id != id).toList(growable: false),
    );
  }

  Future<void> clear() async {
    final prefs = await _prefs();
    await prefs.remove(storageKey);
  }

  Future<void> _save(List<LanTrustedDevice> devices) async {
    final prefs = await _prefs();
    await prefs.setString(
      storageKey,
      jsonEncode([for (final device in devices) device.toJson()]),
    );
  }

  Future<SharedPreferences> _prefs() async =>
      preferences ?? await SharedPreferences.getInstance();

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }
}
