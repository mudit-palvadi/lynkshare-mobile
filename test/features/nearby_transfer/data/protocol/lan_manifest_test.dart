import 'dart:convert';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/protocol/lan_manifest.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(int length, [int seed = 1]) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) & 0xff));

String hex(List<int> value) =>
    value.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

LanOfferFile file({
  int id = 0,
  String name = 'holiday.mp4',
  int size = 8,
  int chunks = 1,
  Uint8List? root,
}) => LanOfferFile(
  id: id,
  name: name,
  size: size,
  mime: 'application/octet-stream',
  chunks: chunks,
  root: root ?? bytes(32, id + 1),
);

LanOffer offer({
  List<LanOfferFile>? files,
  int chunkSize = LanLimits.minChunkSize,
}) {
  final list = files ?? [file()];
  return LanOffer(
    transferId: bytes(16),
    createdAt: 1764800000000,
    chunkSize: chunkSize,
    files: list,
    totalBytes: list.fold<int>(0, (sum, f) => sum + f.size),
  );
}

void main() {
  group('LanHasher', () {
    test('hashes the empty file to the known SHA-256', () {
      expect(
        hex(LanHasher.fileRoot(Uint8List(0), 4)),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
    });

    test('hashes a single short chunk', () {
      // The file root is SHA-256 over the chunk hash list, so a one-chunk file
      // is a double hash. The inner hash is SHA-256("abc").
      expect(
        hex(LanHasher.fileRoot(Uint8List.fromList(utf8.encode('abc')), 4)),
        '4f8b42c22dd3729b519ba6f68d2da7cc5b2d606d05daed5ad5128cc03e6c6358',
      );
    });

    test('hashes two chunks and builds the root from the hash list', () {
      final data = Uint8List.fromList(utf8.encode('abcdefgh'));
      final hashes = LanHasher.chunkHashes(data, 4);

      expect(hashes.length, 2);
      expect(
        hex(hashes[0]),
        '88d4266fd4e6338d13b845fcf289579d209c897823b9217da3e161936f031589',
      );
      expect(
        hex(hashes[1]),
        'e5e088a0b66163a0a26a5e053d2a4496dc16ab6e0e3dd1adf2d16aa84a078c9d',
      );
      expect(
        hex(LanHasher.rootOfHashes(hashes)),
        '7d5473712172f9ec1494baa03da3d8734d12d385d1ca6340856771c3d93382e6',
      );
      expect(
        hex(LanHasher.fileRoot(data, 4)),
        '7d5473712172f9ec1494baa03da3d8734d12d385d1ca6340856771c3d93382e6',
      );
    });

    test('computes the transfer root from file roots', () {
      final abc = LanHasher.fileRoot(Uint8List.fromList(utf8.encode('abc')), 4);
      final empty = LanHasher.fileRoot(Uint8List(0), 4);

      expect(
        hex(LanHasher.transferRoot([abc, empty])),
        '00c1fe26766beafbcd8d96f7af403d30dc29f234584f1a1a3af7f1aa514a535d',
      );
    });

    test('computes chunk counts for empty, exact and partial files', () {
      expect(LanHasher.chunkCount(0, 4), 0);
      expect(LanHasher.chunkCount(1, 4), 1);
      expect(LanHasher.chunkCount(4, 4), 1);
      expect(LanHasher.chunkCount(5, 4), 2);
      expect(LanHasher.chunkCount(8, 4), 2);
      expect(LanHasher.chunkCount(9, 4), 3);
    });
  });

  group('LanManifestValidator', () {
    test('accepts a valid offer', () {
      expect(
        () => LanManifestValidator.validateOffer(offer()),
        returnsNormally,
      );
    });

    test('accepts a zero-byte file with zero chunks', () {
      final zero = file(size: 0, chunks: 0, name: 'empty.txt');

      expect(
        () => LanManifestValidator.validateOffer(offer(files: [zero])),
        returnsNormally,
      );
    });

    test('accepts exactly 1,000 files', () {
      final files = List.generate(
        1000,
        (i) => file(id: i, name: 'file-$i.bin', size: 0, chunks: 0),
      );

      expect(
        () => LanManifestValidator.validateOffer(offer(files: files)),
        returnsNormally,
      );
    });

    test('rejects 1,001 files', () {
      final files = List.generate(
        1001,
        (i) => file(id: i, name: 'file-$i.bin', size: 0, chunks: 0),
      );

      expect(
        () => LanManifestValidator.validateOffer(offer(files: files)),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.limit,
          ),
        ),
      );
    });

    test('rejects a chunk count that does not match the size', () {
      expect(
        () => LanManifestValidator.validateOffer(
          offer(files: [file(size: LanLimits.minChunkSize + 1, chunks: 1)]),
        ),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects a chunk size below 64 KiB', () {
      expect(
        () => LanManifestValidator.validateOffer(
          offer(chunkSize: LanLimits.minChunkSize - 1),
        ),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects a chunk size above 4 MiB', () {
      expect(
        () => LanManifestValidator.validateOffer(
          offer(chunkSize: LanLimits.maxChunkSize + 1),
        ),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects a total that is not the sum of the files', () {
      final valid = offer();
      final bad = LanOffer(
        transferId: valid.transferId,
        createdAt: valid.createdAt,
        chunkSize: valid.chunkSize,
        files: valid.files,
        totalBytes: valid.totalBytes + 1,
      );

      expect(
        () => LanManifestValidator.validateOffer(bad),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects unsafe file names', () {
      const names = [
        '',
        '   ',
        '../escape',
        'a/b',
        r'a\b',
        'a:b',
        'trailing ',
        ' leading',
        'a..b',
        'control\u0000char',
        'bidi\u202Ename',
      ];

      for (final name in names) {
        expect(
          () => LanManifestValidator.validateFileName(name),
          throwsA(isA<LanProtocolException>()),
          reason: 'expected "$name" to be rejected',
        );
      }
    });

    test('accepts ordinary, Unicode and dotfile names', () {
      const names = [
        'holiday.mp4',
        'resume.pdf',
        '.gitignore',
        '日本語.txt',
        'résumé 2026.pdf',
        'a-b_c.1.tar.gz',
      ];

      for (final name in names) {
        expect(
          () => LanManifestValidator.validateFileName(name),
          returnsNormally,
          reason: 'expected "$name" to be accepted',
        );
      }
    });

    test('rejects a name over 255 UTF-8 bytes', () {
      expect(
        () => LanManifestValidator.validateFileName('é' * 128),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects an invalid offer file id order', () {
      final files = [
        file(id: 1, name: 'one.bin', size: 0, chunks: 0),
        file(id: 0, name: 'zero.bin', size: 0, chunks: 0),
      ];

      expect(
        () => LanManifestValidator.validateOffer(offer(files: files)),
        throwsA(isA<LanProtocolException>()),
      );
    });
  });
}
