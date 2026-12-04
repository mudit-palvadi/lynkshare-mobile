import 'dart:convert';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/protocol/lan_manifest.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_messages.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(int length, [int seed = 1]) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) & 0xff));

String idOf(String seed) =>
    seed.padRight(32, '0').substring(0, 32).toLowerCase();

LanPeerInfo peer({String name = 'Pixel 8'}) => LanPeerInfo(
  id: idOf('a1b2c3d4'),
  name: name,
  ik: bytes(32, 1),
  ek: bytes(32, 2),
);

LanCapabilities caps() => const LanCapabilities();

LanOfferFile offerFile({
  int id = 0,
  String name = 'holiday.mp4',
  int size = 1024,
  int chunks = 1,
}) => LanOfferFile(
  id: id,
  name: name,
  size: size,
  mime: 'video/mp4',
  chunks: chunks,
  root: bytes(32, 3),
);

LanOffer offer({List<LanOfferFile>? files, int? totalBytes}) {
  final list = files ?? [offerFile()];
  return LanOffer(
    transferId: bytes(16, 4),
    createdAt: 1764800000000,
    chunkSize: LanLimits.defaultChunkSize,
    files: list,
    totalBytes: totalBytes ?? list.fold<int>(0, (sum, file) => sum + file.size),
  );
}

LanMessage roundTrip(LanMessage message) =>
    LanMessageCodec.decode(LanMessageCodec.encode(message));

Map<String, Object?> payloadOf(LanMessage message) =>
    jsonDecode(utf8.decode(message.encodePayload())) as Map<String, Object?>;

void main() {
  group('LanMessages', () {
    test('round-trips HELLO', () {
      final message = LanHello(
        sid: bytes(16),
        from: peer(),
        nonce: bytes(32, 5),
        caps: caps(),
        mode: LanPairingMode.code,
        sig: bytes(64, 6),
      );

      final decoded = roundTrip(message) as LanHello;

      expect(decoded.sid, message.sid);
      expect(decoded.from.id, message.from.id);
      expect(decoded.from.name, 'Pixel 8');
      expect(decoded.nonce, message.nonce);
      expect(decoded.mode, LanPairingMode.code);
      expect(decoded.sig, message.sig);
    });

    test('round-trips HELLO_ACK', () {
      final message = LanHelloAck(
        sid: bytes(16),
        from: peer(name: 'Galaxy S24'),
        nonce: bytes(32, 7),
        caps: caps(),
        mode: LanPairingMode.trusted,
        pairingSalt: bytes(16, 8),
        sig: bytes(64, 9),
      );

      final decoded = roundTrip(message) as LanHelloAck;

      expect(decoded.sid, message.sid);
      expect(decoded.from.name, 'Galaxy S24');
      expect(decoded.mode, LanPairingMode.trusted);
      expect(decoded.pairingSalt, message.pairingSalt);
      expect(decoded.sig, message.sig);
    });

    test('round-trips AUTH and AUTH_OK', () {
      final auth = roundTrip(LanAuth(tag: bytes(32, 10))) as LanAuth;
      final ok = roundTrip(LanAuthOk(tag: bytes(32, 11))) as LanAuthOk;

      expect(auth.tag, bytes(32, 10));
      expect(ok.tag, bytes(32, 11));
    });

    test('round-trips OFFER', () {
      final message = offer();

      final decoded = roundTrip(message) as LanOffer;

      expect(decoded.transferId, message.transferId);
      expect(decoded.createdAt, message.createdAt);
      expect(decoded.chunkSize, message.chunkSize);
      expect(decoded.fileCount, 1);
      expect(decoded.totalBytes, 1024);
      expect(decoded.files.single.name, 'holiday.mp4');
      expect(decoded.files.single.root, message.files.single.root);
    });

    test('round-trips ACCEPT and REJECT', () {
      final accept =
          roundTrip(LanAccept(transferId: bytes(16), fileIds: const [0, 2]))
              as LanAccept;
      final reject =
          roundTrip(const LanReject(reason: LanRejectReason.noSpace))
              as LanReject;

      expect(accept.fileIds, [0, 2]);
      expect(reject.reason, LanRejectReason.noSpace);
    });

    test('round-trips ERROR', () {
      final decoded =
          roundTrip(
                const LanError(
                  code: LanErrorCode.noSpace,
                  message: 'Not enough free space.',
                  retryable: true,
                ),
              )
              as LanError;

      expect(decoded.code, LanErrorCode.noSpace);
      expect(decoded.retryable, isTrue);
      expect(decoded.message, 'Not enough free space.');
    });

    test('round-trips FILE_STATE, HASHES, CHUNK and ACK', () {
      final state =
          roundTrip(LanFileState(fileId: 3, base: 16, bitmap: bytes(8, 12)))
              as LanFileState;
      final hashes =
          roundTrip(
                LanHashes(
                  fileId: 3,
                  fromChunk: 0,
                  hashes: [bytes(32, 13), bytes(32, 14)],
                ),
              )
              as LanHashes;
      final chunk =
          roundTrip(
                LanChunk(
                  fileId: 3,
                  chunkIndex: 8,
                  flags: 1,
                  data: bytes(1024, 15),
                ),
              )
              as LanChunk;
      final ack =
          roundTrip(LanAck(fileId: 3, base: 8, bitmap: bytes(8, 16))) as LanAck;

      expect(state.base, 16);
      expect(state.bitmap, bytes(8, 12));
      expect(hashes.hashes.length, 2);
      expect(hashes.hashes.first, bytes(32, 13));
      expect(chunk.chunkIndex, 8);
      expect(chunk.flags, 1);
      expect(chunk.data, bytes(1024, 15));
      expect(ack.base, 8);
      expect(ack.bitmap, bytes(8, 16));
    });

    test('round-trips FILE_END, FILE_OK and COMPLETE', () {
      final end = roundTrip(const LanFileEnd(fileId: 2)) as LanFileEnd;
      final ok =
          roundTrip(
                LanFileOk(fileId: 2, savedName: 'holiday (1).mp4', bytes: 1024),
              )
              as LanFileOk;
      final complete =
          roundTrip(
                LanComplete(
                  transferId: bytes(16),
                  fileCount: 1,
                  totalBytes: 1024,
                  root: bytes(32, 17),
                ),
              )
              as LanComplete;
      final ack =
          roundTrip(LanCompleteAck(transferId: bytes(16))) as LanCompleteAck;

      expect(end.fileId, 2);
      expect(ok.savedName, 'holiday (1).mp4');
      expect(ok.bytes, 1024);
      expect(complete.fileCount, 1);
      expect(complete.root, bytes(32, 17));
      expect(ack.transferId, bytes(16));
    });

    test('round-trips PAUSE, RESUME, CANCEL and PING', () {
      final pause = roundTrip(LanPause(transferId: bytes(16))) as LanPause;
      final resume = roundTrip(LanResume(transferId: bytes(16))) as LanResume;
      final cancel =
          roundTrip(LanCancel(transferId: bytes(16), keepPartial: true))
              as LanCancel;
      final ping = roundTrip(const LanPing(nonce: 42)) as LanPing;

      expect(pause.transferId, bytes(16));
      expect(resume.transferId, bytes(16));
      expect(cancel.keepPartial, isTrue);
      expect(ping.nonce, 42);
    });

    test('rejects a HELLO with a bad device id', () {
      final json = payloadOf(
        LanHello(
          sid: bytes(16),
          from: peer(),
          nonce: bytes(32),
          caps: caps(),
          mode: LanPairingMode.code,
        ),
      );
      (json['from'] as Map<String, Object?>)['id'] = 'not-a-device-id';

      expect(
        () => LanHello.fromJson(json),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.protocol,
          ),
        ),
      );
    });

    test('rejects a HELLO with a name over 64 bytes', () {
      final json = payloadOf(
        LanHello(
          sid: bytes(16),
          from: peer(),
          nonce: bytes(32),
          caps: caps(),
          mode: LanPairingMode.code,
        ),
      );
      (json['from'] as Map<String, Object?>)['name'] = 'x' * 65;

      expect(
        () => LanHello.fromJson(json),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects a HELLO with a wrong nonce length', () {
      final json = payloadOf(
        LanHello(
          sid: bytes(16),
          from: peer(),
          nonce: bytes(32),
          caps: caps(),
          mode: LanPairingMode.code,
        ),
      );
      json['nonce'] = LanCodec.base64Url(bytes(16));

      expect(
        () => LanHello.fromJson(json),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects an OFFER whose fileCount does not match the list', () {
      final json = payloadOf(offer())..['fileCount'] = 2;

      expect(
        () => LanOffer.fromJson(json),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects an OFFER with more than 1,000 files', () {
      final json = payloadOf(offer())..['fileCount'] = 1001;

      expect(
        () => LanOffer.fromJson(json),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects an OFFER with duplicate file ids', () {
      final files = [offerFile(), offerFile(id: 0, name: 'other.bin')];
      final json = payloadOf(offer(files: files));

      expect(
        () => LanOffer.fromJson(json),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects an OFFER with non-ascending file ids', () {
      final files = [offerFile(id: 2), offerFile(id: 1, name: 'other.bin')];
      final json = payloadOf(offer(files: files));

      expect(
        () => LanOffer.fromJson(json),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects an OFFER with a total that is not the sum', () {
      final json = payloadOf(offer())..['totalBytes'] = 1025;

      expect(
        () => LanOffer.fromJson(json),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects an unsafe file name in an OFFER', () {
      final json = payloadOf(offer(files: [offerFile(name: '../escape')]));

      expect(
        () => LanOffer.fromJson(json),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects a chunk over 4 MiB', () {
      expect(
        () => LanChunk(
          fileId: 0,
          chunkIndex: 0,
          data: bytes(LanLimits.maxChunkSize + 1),
        ),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects an empty ACK bitmap', () {
      expect(
        () => LanAck(fileId: 0, base: 0, bitmap: Uint8List(0)),
        throwsA(isA<LanProtocolException>()),
      );
    });
  });
}
