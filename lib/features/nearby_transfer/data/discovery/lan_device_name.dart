import 'dart:convert';

import '../protocol/lan_protocol.dart';

/// Chooses the name other phones show in discovery and pairing.
///
/// The Android device name is what the phone already shows in Bluetooth and
/// hotspot settings. If it is missing or not a valid discovery name, fall back
/// to the first four characters of the install id.
class LanDeviceName {
  LanDeviceName._();

  static String resolve(String? systemName, String deviceId) {
    final fallback = 'LynkShare ${deviceId.substring(0, 4)}';
    final value = systemName?.trim();
    if (value == null || value.isEmpty) return fallback;
    final clipped = _fit(value, LanLimits.maxDeviceNameBytes);
    try {
      LanCodec.validateDeviceName(clipped);
      return clipped;
    } on LanProtocolException {
      return fallback;
    }
  }

  static String _fit(String value, int maxBytes) {
    final buffer = StringBuffer();
    var used = 0;
    for (final rune in value.runes) {
      final piece = String.fromCharCode(rune);
      final size = utf8.encode(piece).length;
      if (used + size > maxBytes) break;
      buffer.write(piece);
      used += size;
    }
    return buffer.toString().trim();
  }
}
