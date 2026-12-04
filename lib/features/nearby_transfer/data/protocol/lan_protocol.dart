import 'dart:convert';
import 'dart:typed_data';

/// Fixed protocol limits and defaults for `LYNK-LAN/1`.
///
/// Keep these values in sync with `docs/LAN_PROTOCOL.md`. A change to a limit
/// that changes accepted traffic is a protocol change and needs the spec and
/// its golden tests updated together.
class LanLimits {
  LanLimits._();

  static const int protocolVersion = 1;

  /// No byte cap on a transfer. This is the file-count safety cap.
  static const int maxFiles = 1000;

  static const int minChunkSize = 64 * 1024;
  static const int defaultChunkSize = 1024 * 1024;
  static const int maxChunkSize = 4 * 1024 * 1024;

  /// The length prefix covers the type byte plus the rest of the frame.
  static const int maxFrameLength = 1100000;

  static const int maxDeviceNameBytes = 64;
  static const int maxFileNameBytes = 255;
  static const int maxMimeTypeBytes = 128;

  static const int sessionIdBytes = 16;
  static const int transferIdBytes = 16;
  static const int pairingSaltBytes = 16;
  static const int nonceBytes = 32;
  static const int keyBytes = 32;
  static const int signatureBytes = 64;
  static const int hashBytes = 32;
  static const int authTagBytes = 32;

  static const int maxInFlightChunks = 16;
  static const int ackBatchChunks = 8;
  static const int maxHashesPerFrame = 32000;
  static const int maxAckBitmapBytes = 64;

  static const int codeAttempts = 3;
  static const Duration pairingWindow = Duration(seconds: 120);
  static const Duration offerReviewTimeout = Duration(seconds: 120);
  static const Duration handshakeTimeout = Duration(seconds: 10);
  static const Duration idleTimeout = Duration(seconds: 30);
  static const Duration transferIdleTimeout = Duration(seconds: 60);
  static const Duration receiptTimeout = Duration(seconds: 30);
  static const Duration checkpointRetention = Duration(days: 7);
}

/// Wire type ids. The ids are part of the protocol and must not be renumbered.
enum LanMessageType {
  hello(0x01, 'hello'),
  helloAck(0x02, 'hello_ack'),
  auth(0x03, 'auth'),
  authOk(0x04, 'auth_ok'),
  offer(0x05, 'offer'),
  accept(0x06, 'accept'),
  reject(0x07, 'reject'),
  error(0x08, 'error'),
  hashes(0x11, 'hashes'),
  chunk(0x20, 'chunk'),
  ack(0x21, 'ack'),
  fileState(0x22, 'file_state'),
  fileEnd(0x30, 'file_end'),
  fileOk(0x31, 'file_ok'),
  complete(0x32, 'complete'),
  completeAck(0x33, 'complete_ack'),
  pause(0x40, 'pause'),
  resume(0x41, 'resume'),
  cancel(0x42, 'cancel'),
  ping(0x50, 'ping'),
  pong(0x51, 'pong');

  const LanMessageType(this.id, this.wire);

  final int id;
  final String wire;

  static LanMessageType fromId(int id) {
    for (final type in values) {
      if (type.id == id) return type;
    }
    throw LanProtocolException(
      LanErrorCode.protocol,
      'Unknown frame type 0x${id.toRadixString(16)}.',
    );
  }

  static LanMessageType fromWire(String wire) {
    for (final type in values) {
      if (type.wire == wire) return type;
    }
    throw LanProtocolException(
      LanErrorCode.protocol,
      'Unknown message type "$wire".',
    );
  }
}

/// Error codes carried by an `error` frame or thrown by the codec.
enum LanErrorCode {
  version('E_VERSION', false),
  busy('E_BUSY', true),
  frameTooLarge('E_FRAME_TOO_LARGE', false),
  protocol('E_PROTOCOL', false),
  auth('E_AUTH', false),
  trustRequired('E_TRUST_REQUIRED', true),
  code('E_CODE', true),
  codeExpired('E_CODE_EXPIRED', false),
  identityChanged('E_IDENTITY_CHANGED', false),
  manifest('E_MANIFEST', false),
  noSpace('E_NO_SPACE', true),
  hash('E_HASH', true),
  io('E_IO', true),
  timeout('E_TIMEOUT', true),
  cancelled('E_CANCELLED', false),
  crypto('E_CRYPTO', false),
  receipt('E_RECEIPT', true),
  limit('E_LIMIT', false);

  const LanErrorCode(this.wire, this.retryable);

  final String wire;
  final bool retryable;

  static LanErrorCode fromWire(String wire) {
    for (final code in values) {
      if (code.wire == wire) return code;
    }
    throw LanProtocolException(
      LanErrorCode.protocol,
      'Unknown error code "$wire".',
    );
  }
}

/// How the two devices prove who they are before any file metadata is sent.
enum LanPairingMode {
  code(1, 'code'),
  qr(2, 'qr'),
  trusted(3, 'trusted');

  const LanPairingMode(this.id, this.wire);

  final int id;
  final String wire;

  static LanPairingMode fromWire(String wire) {
    for (final mode in values) {
      if (mode.wire == wire) return mode;
    }
    throw LanProtocolException(
      LanErrorCode.protocol,
      'Unknown pairing mode "$wire".',
    );
  }

  static LanPairingMode fromId(int id) {
    for (final mode in values) {
      if (mode.id == id) return mode;
    }
    throw LanProtocolException(
      LanErrorCode.protocol,
      'Unknown pairing mode id $id.',
    );
  }
}

enum LanRejectReason {
  noSpace('no_space'),
  user('user'),
  busy('busy'),
  unsupported('unsupported');

  const LanRejectReason(this.wire);

  final String wire;

  static LanRejectReason fromWire(String wire) {
    for (final reason in values) {
      if (reason.wire == wire) return reason;
    }
    throw LanProtocolException(
      LanErrorCode.protocol,
      'Unknown reject reason "$wire".',
    );
  }
}

class LanProtocolException implements Exception {
  LanProtocolException(this.code, this.message, {bool? retryable})
    : retryable = retryable ?? code.retryable;

  final LanErrorCode code;
  final String message;
  final bool retryable;

  @override
  String toString() => 'LanProtocolException(${code.wire}): $message';
}

/// A message that can be carried by a LAN frame.
abstract class LanMessage {
  LanMessageType get type;

  Uint8List encodePayload();
}

/// A message whose payload is a UTF-8 JSON object.
abstract class LanJsonMessage implements LanMessage {
  const LanJsonMessage();

  Map<String, Object?> toJson();

  @override
  Uint8List encodePayload() =>
      Uint8List.fromList(utf8.encode(jsonEncode(toJson())));
}

/// Encoding and validation helpers shared by the frame and message codecs.
class LanCodec {
  LanCodec._();

  static final RegExp _controlCharacters = RegExp(r'[\x00-\x1f\x7f]');
  static final RegExp _bidiControls = RegExp(
    r'[\u200E\u200F\u202A-\u202E\u2066-\u2069]',
  );
  static final RegExp _onlyDots = RegExp(r'^\.+$');
  static final RegExp _deviceId = RegExp(r'^[0-9a-f]{32}$');

  static Never fail(
    String message, [
    LanErrorCode code = LanErrorCode.protocol,
  ]) => throw LanProtocolException(code, message);

  static void require(
    bool condition,
    String message, {
    LanErrorCode code = LanErrorCode.protocol,
  }) {
    if (!condition) fail(message, code);
  }

  static String base64Url(List<int> bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');

  static String hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List hexBytes(String value) {
    if (value.length.isOdd) fail('Hex value has an odd length.');
    final result = Uint8List(value.length ~/ 2);
    for (var i = 0; i < result.length; i++) {
      final byte = int.tryParse(value.substring(i * 2, i * 2 + 2), radix: 16);
      if (byte == null) fail('Hex value contains a non-hex character.');
      result[i] = byte;
    }
    return result;
  }

  static Uint8List base64UrlBytes(String value) {
    final normalized = value.replaceAll('-', '+').replaceAll('_', '/');
    final padded = normalized.padRight((normalized.length + 3) & ~3, '=');
    try {
      return Uint8List.fromList(base64.decode(padded));
    } on FormatException {
      fail('Invalid base64url value.');
    }
  }

  static Map<String, Object?> asMap(Object? value, String field) {
    if (value is Map) {
      return value.map((key, item) => MapEntry(key.toString(), item));
    }
    fail('$field must be a JSON object.');
  }

  static List<Object?> asList(Object? value, String field) {
    if (value is List) return value;
    fail('$field must be a JSON array.');
  }

  static String asString(Object? value, String field, {int? maxBytes}) {
    if (value is! String) fail('$field must be a string.');
    if (maxBytes != null && utf8.encode(value).length > maxBytes) {
      fail('$field is too long.');
    }
    return value;
  }

  static int asInt(Object? value, String field, {int min = 0, int? max}) {
    if (value is! int) fail('$field must be an integer.');
    if (value < min) fail('$field is below its minimum.');
    if (max != null && value > max) fail('$field is above its maximum.');
    return value;
  }

  static bool asBool(Object? value, String field) {
    if (value is! bool) fail('$field must be a boolean.');
    return value;
  }

  static Uint8List asBytes(Object? value, String field, {required int length}) {
    final bytes = base64UrlBytes(asString(value, field));
    if (bytes.length != length) {
      fail('$field must be $length bytes.');
    }
    return bytes;
  }

  static Uint8List? asOptionalBytes(
    Object? value,
    String field, {
    required int length,
  }) {
    if (value == null) return null;
    return asBytes(value, field, length: length);
  }

  static String asDeviceId(Object? value, String field) {
    final id = asString(value, field);
    if (!_deviceId.hasMatch(id)) {
      fail('$field must be 32 lowercase hex characters.');
    }
    return id;
  }

  static void validateDeviceName(String name) {
    if (name.isEmpty || name.trim().isEmpty) {
      fail('Device name must not be empty.');
    }
    if (name != name.trim()) {
      fail('Device name must not start or end with whitespace.');
    }
    if (_controlCharacters.hasMatch(name) || _bidiControls.hasMatch(name)) {
      fail('Device name must not contain control characters.');
    }
    if (utf8.encode(name).length > LanLimits.maxDeviceNameBytes) {
      fail('Device name is too long.');
    }
  }

  static void validateFileName(String name) {
    if (name.isEmpty || name.trim().isEmpty) {
      fail('File name must not be empty.');
    }
    if (name != name.trim()) {
      fail('File name must not start or end with whitespace.');
    }
    if (_controlCharacters.hasMatch(name)) {
      fail('File name must not contain control characters.');
    }
    if (_bidiControls.hasMatch(name)) {
      fail('File name must not contain bidirectional controls.');
    }
    if (name.contains('/') || name.contains('\\')) {
      fail('File name must not contain a path separator.');
    }
    if (name.contains('..')) {
      fail("File name must not contain '..'.");
    }
    if (name.contains(':')) {
      fail("File name must not contain ':'.");
    }
    if (_onlyDots.hasMatch(name) || name.endsWith('.')) {
      fail('File name must not end with a dot.');
    }
    if (utf8.encode(name).length > LanLimits.maxFileNameBytes) {
      fail('File name is too long.');
    }
  }

  static String asWireEnum(Object? value, String field, List<String> allowed) {
    final wire = asString(value, field);
    if (!allowed.contains(wire)) {
      fail('$field has an unknown value "$wire".');
    }
    return wire;
  }

  /// Checks the `v` and `t` envelope on a JSON message.
  static void checkEnvelope(
    Map<String, Object?> json,
    LanMessageType expected,
  ) {
    final version = asInt(json['v'], 'v', min: 1);
    if (version != LanLimits.protocolVersion) {
      throw LanProtocolException(
        LanErrorCode.version,
        'Unsupported protocol version $version.',
      );
    }
    final wire = asString(json['t'], 't');
    if (wire != expected.wire) {
      fail('Expected "${expected.wire}" but received "$wire".');
    }
  }
}
