import 'dart:typed_data';

import 'lan_protocol.dart';

/// A plaintext frame used during the handshake and by the message codec.
class LanPlainFrame {
  const LanPlainFrame({required this.type, required this.payload});

  final LanMessageType type;
  final Uint8List payload;
}

/// An encrypted frame used after `AUTH_OK`.
///
/// The ciphertext includes the AES-GCM tag. The counter is authenticated as
/// AAD by the frame cipher; this codec only carries it.
class LanEncryptedFrame {
  const LanEncryptedFrame({
    required this.type,
    required this.counter,
    required this.ciphertext,
  });

  final LanMessageType type;
  final int counter;
  final Uint8List ciphertext;
}

/// `length (4) | type (1) | payload` for plaintext frames.
///
/// `length` covers the type byte and the payload, not the four-byte prefix.
class LanFrameCodec {
  LanFrameCodec._();

  static Uint8List encodePlain(LanMessageType type, List<int> payload) {
    final length = 1 + payload.length;
    LanCodec.require(
      length <= LanLimits.maxFrameLength,
      'Frame is too large.',
      code: LanErrorCode.frameTooLarge,
    );

    final frame = Uint8List(4 + length);
    frame[0] = (length >> 24) & 0xff;
    frame[1] = (length >> 16) & 0xff;
    frame[2] = (length >> 8) & 0xff;
    frame[3] = length & 0xff;
    frame[4] = type.id;
    frame.setRange(5, frame.length, payload);
    return frame;
  }

  static LanPlainFrame decodePlain(Uint8List frame) {
    final length = _readLength(frame);
    LanCodec.require(length >= 1, 'Frame has no type.');
    LanCodec.require(
      frame.length == 4 + length,
      'Frame length does not match the bytes received.',
    );

    final type = LanMessageType.fromId(frame[4]);
    return LanPlainFrame(type: type, payload: Uint8List.sublistView(frame, 5));
  }

  /// `length (4) | type (1) | counter (8) | ciphertext + tag`.
  static Uint8List encodeEncrypted(
    LanMessageType type,
    int counter,
    List<int> ciphertext,
  ) {
    final length = 1 + 8 + ciphertext.length;
    LanCodec.require(
      length <= LanLimits.maxFrameLength,
      'Frame is too large.',
      code: LanErrorCode.frameTooLarge,
    );
    LanCodec.require(counter >= 0, 'Frame counter must be non-negative.');

    final frame = Uint8List(4 + length);
    frame[0] = (length >> 24) & 0xff;
    frame[1] = (length >> 16) & 0xff;
    frame[2] = (length >> 8) & 0xff;
    frame[3] = length & 0xff;
    frame[4] = type.id;
    frame[5] = (counter >> 56) & 0xff;
    frame[6] = (counter >> 48) & 0xff;
    frame[7] = (counter >> 40) & 0xff;
    frame[8] = (counter >> 32) & 0xff;
    frame[9] = (counter >> 24) & 0xff;
    frame[10] = (counter >> 16) & 0xff;
    frame[11] = (counter >> 8) & 0xff;
    frame[12] = counter & 0xff;
    frame.setRange(13, frame.length, ciphertext);
    return frame;
  }

  static LanEncryptedFrame decodeEncrypted(Uint8List frame) {
    final length = _readLength(frame);
    LanCodec.require(length >= 9, 'Encrypted frame is too short.');
    LanCodec.require(
      frame.length == 4 + length,
      'Frame length does not match the bytes received.',
    );

    final type = LanMessageType.fromId(frame[4]);
    var counter = 0;
    for (var i = 5; i < 13; i++) {
      counter = (counter << 8) | frame[i];
    }
    return LanEncryptedFrame(
      type: type,
      counter: counter,
      ciphertext: Uint8List.sublistView(frame, 13),
    );
  }

  static int _readLength(Uint8List frame) {
    LanCodec.require(frame.length >= 4, 'Frame is shorter than its prefix.');
    final length =
        (frame[0] << 24) | (frame[1] << 16) | (frame[2] << 8) | frame[3];
    LanCodec.require(
      length <= LanLimits.maxFrameLength,
      'Frame is too large.',
      code: LanErrorCode.frameTooLarge,
    );
    return length;
  }
}
