import 'dart:typed_data';

import '../protocol/lan_protocol.dart';

/// A reachable LAN endpoint. The data port is chosen by the receiver and
/// announced; it is not the discovery port.
class LanEndpoint {
  const LanEndpoint({required this.host, required this.port});

  final String host;
  final int port;

  String get authority => host.contains(':') ? '[$host]:$port' : '$host:$port';

  @override
  String toString() => authority;
}

/// The QR payload a receiver shows when multicast discovery is unavailable.
///
/// The 32-byte pairing secret lives in the URI fragment, which is never sent
/// over the network or stored in a URL query log.
class LanQrPayload {
  LanQrPayload({
    required this.endpoint,
    required this.deviceId,
    required Uint8List secret,
    this.version = 1,
  }) : secret = Uint8List.fromList(secret) {
    LanCodec.require(
      version == LanLimits.protocolVersion,
      'Unsupported QR protocol version.',
      code: LanErrorCode.version,
    );
    LanCodec.asDeviceId(deviceId, 'id');
    LanCodec.require(
      this.secret.length == LanLimits.keyBytes,
      'QR pairing secret must be 32 bytes.',
    );
    LanCodec.require(
      endpoint.port >= 1 && endpoint.port <= 65535,
      'QR endpoint port is out of range.',
    );
  }

  final LanEndpoint endpoint;
  final String deviceId;
  final Uint8List secret;
  final int version;

  Uri toUri() => Uri(
    scheme: 'lynk',
    host: 'lan',
    queryParameters: {
      'h': endpoint.host,
      'p': '${endpoint.port}',
      'v': '$version',
      'id': deviceId,
    },
    fragment: LanCodec.base64Url(secret),
  );

  static LanQrPayload fromUri(Uri uri) {
    LanCodec.require(
      uri.scheme == 'lynk' && uri.host == 'lan',
      'Not a LynkShare LAN QR.',
      code: LanErrorCode.protocol,
    );
    final version = int.tryParse(uri.queryParameters['v'] ?? '');
    if (version != LanLimits.protocolVersion) {
      throw LanProtocolException(
        LanErrorCode.version,
        'Unsupported QR protocol version.',
      );
    }
    final host = uri.queryParameters['h'];
    final port = int.tryParse(uri.queryParameters['p'] ?? '');
    final id = uri.queryParameters['id'];
    LanCodec.require(
      host != null && host.isNotEmpty,
      'QR endpoint host is missing.',
    );
    LanCodec.require(
      port != null && port >= 1 && port <= 65535,
      'QR endpoint port is invalid.',
    );
    LanCodec.require(id != null, 'QR device id is missing.');
    LanCodec.asDeviceId(id, 'id');
    final secret = LanCodec.base64UrlBytes(uri.fragment);
    LanCodec.require(
      secret.length == LanLimits.keyBytes,
      'QR pairing secret must be 32 bytes.',
    );
    return LanQrPayload(
      endpoint: LanEndpoint(host: host!, port: port!),
      deviceId: id!,
      secret: secret,
      version: version!,
    );
  }

  static LanQrPayload? tryParse(String value) {
    try {
      return fromUri(Uri.parse(value));
    } on FormatException {
      return null;
    } on LanProtocolException {
      return null;
    }
  }
}

class LanAddressParser {
  LanAddressParser._();

  /// Accepts `host:port`, `[ipv6]:port`, or the `lynk://lan?...` QR payload.
  /// Returns null for anything that is not a concrete endpoint.
  static LanEndpoint? parse(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    if (value.startsWith('lynk://')) {
      return LanQrPayload.tryParse(value)?.endpoint;
    }
    if (_hasUnsafeCharacters(value)) return null;

    if (value.startsWith('[')) {
      final close = value.indexOf(']');
      if (close <= 1 || close + 1 >= value.length) return null;
      if (value[close + 1] != ':') return null;
      final host = value.substring(1, close);
      final port = int.tryParse(value.substring(close + 2));
      if (!_validPort(port)) return null;
      return LanEndpoint(host: host, port: port!);
    }

    final separator = value.lastIndexOf(':');
    if (separator <= 0 || separator == value.length - 1) return null;
    final host = value.substring(0, separator);
    if (host.contains(':')) return null;
    final port = int.tryParse(value.substring(separator + 1));
    if (!_validPort(port)) return null;
    return LanEndpoint(host: host, port: port!);
  }

  static bool _validPort(int? port) =>
      port != null && port >= 1 && port <= 65535;

  static bool _hasUnsafeCharacters(String value) {
    for (final rune in value.runes) {
      if (rune <= 0x20 || rune == 0x7f) return true;
    }
    return false;
  }
}
