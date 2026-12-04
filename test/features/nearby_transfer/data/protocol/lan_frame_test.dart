import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/protocol/lan_frame.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LanFrameCodec', () {
    test('encodes a plain frame with a big-endian length prefix', () {
      final frame = LanFrameCodec.encodePlain(
        LanMessageType.hello,
        Uint8List.fromList([0xaa, 0xbb, 0xcc]),
      );

      expect(frame.length, 4 + 1 + 3);
      expect(frame.sublist(0, 4), [0x00, 0x00, 0x00, 0x04]);
      expect(frame[4], LanMessageType.hello.id);
      expect(frame.sublist(5), [0xaa, 0xbb, 0xcc]);
    });

    test('round-trips a plain frame', () {
      final payload = Uint8List.fromList(List.generate(128, (i) => i));
      final decoded = LanFrameCodec.decodePlain(
        LanFrameCodec.encodePlain(LanMessageType.offer, payload),
      );

      expect(decoded.type, LanMessageType.offer);
      expect(decoded.payload, payload);
    });

    test('rejects an unknown frame type', () {
      final frame = Uint8List.fromList([0, 0, 0, 1, 0xfe]);

      expect(
        () => LanFrameCodec.decodePlain(frame),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.protocol,
          ),
        ),
      );
    });

    test('rejects a frame longer than the protocol limit', () {
      final frame = Uint8List(4);
      frame[0] = (LanLimits.maxFrameLength >> 24) & 0xff;
      frame[1] = (LanLimits.maxFrameLength >> 16) & 0xff;
      frame[2] = (LanLimits.maxFrameLength >> 8) & 0xff;
      frame[3] = (LanLimits.maxFrameLength + 1) & 0xff;

      expect(
        () => LanFrameCodec.decodePlain(frame),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.frameTooLarge,
          ),
        ),
      );
    });

    test('rejects a truncated frame', () {
      final frame = Uint8List.fromList([0, 0, 0, 8, 0x05, 0x01]);

      expect(
        () => LanFrameCodec.decodePlain(frame),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects trailing bytes after the declared frame', () {
      final bytes = <int>[
        ...LanFrameCodec.encodePlain(LanMessageType.ping, Uint8List(0)),
        0xff,
      ];

      expect(
        () => LanFrameCodec.decodePlain(Uint8List.fromList(bytes)),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('round-trips an encrypted frame with a counter', () {
      final ciphertext = Uint8List.fromList(List.generate(64, (i) => 255 - i));
      final decoded = LanFrameCodec.decodeEncrypted(
        LanFrameCodec.encodeEncrypted(
          LanMessageType.chunk,
          0x0102030405060708,
          ciphertext,
        ),
      );

      expect(decoded.type, LanMessageType.chunk);
      expect(decoded.counter, 0x0102030405060708);
      expect(decoded.ciphertext, ciphertext);
    });

    test('rejects a truncated encrypted frame', () {
      final frame = LanFrameCodec.encodeEncrypted(
        LanMessageType.chunk,
        1,
        Uint8List(16),
      );

      expect(
        () => LanFrameCodec.decodeEncrypted(
          Uint8List.sublistView(frame, 0, frame.length - 1),
        ),
        throwsA(isA<LanProtocolException>()),
      );
    });
  });
}
