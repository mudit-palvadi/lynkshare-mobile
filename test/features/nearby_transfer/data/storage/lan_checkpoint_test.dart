import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/protocol/lan_manifest.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_checkpoint.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_chunk_bitmap.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(int length, [int seed = 1]) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) & 0xff));

String idOf(String seed) =>
    seed.padRight(32, '0').substring(0, 32).toLowerCase();

LanCheckpointFile checkpointFile({
  int id = 0,
  String name = 'holiday.mp4',
  int size = 8,
  int chunkSize = LanLimits.minChunkSize,
  LanChunkBitmap? bitmap,
  int durableBytes = 0,
  int? chunksOverride,
}) {
  final chunks = chunksOverride ?? LanHasher.chunkCount(size, chunkSize);
  return LanCheckpointFile(
    id: id,
    name: name,
    size: size,
    mime: 'video/mp4',
    chunks: chunks,
    root: bytes(32, id + 1),
    partName: '$id.part',
    hashesName: '$id.bin',
    bitmap: bitmap ?? LanChunkBitmap(chunks),
    durableBytes: durableBytes,
  );
}

LanSessionCheckpoint checkpoint({
  LanCheckpointFile? file,
  DateTime? createdAt,
}) => LanSessionCheckpoint(
  transferId: bytes(16),
  peerId: idOf('a1b2'),
  createdAt: createdAt ?? DateTime(2026, 12, 4, 12),
  chunkSize: LanLimits.minChunkSize,
  files: [file ?? checkpointFile()],
);

void main() {
  group('LanCheckpoint models', () {
    test('round-tripping preserves the file state', () {
      final bitmap = LanChunkBitmap(1)..set(0);
      final original = checkpoint(
        file: checkpointFile(bitmap: bitmap, durableBytes: 8),
      );

      final decoded = LanSessionCheckpoint.fromJson(original.toJson());

      expect(decoded.transferId, original.transferId);
      expect(decoded.peerId, original.peerId);
      expect(decoded.files.single.name, 'holiday.mp4');
      expect(decoded.files.single.bitmap.isComplete, isTrue);
      expect(decoded.files.single.durableBytes, 8);
      expect(decoded.totalBytes, 8);
    });

    test('rejects a chunk count that does not match the size', () {
      expect(
        () => LanSessionCheckpoint(
          transferId: bytes(16),
          peerId: idOf('a1b2'),
          createdAt: DateTime(2026, 12, 4),
          chunkSize: LanLimits.minChunkSize,
          files: [
            checkpointFile(size: LanLimits.minChunkSize + 1, chunksOverride: 1),
          ],
        ),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('rejects a version that is not supported', () {
      final json = checkpoint().toJson()..['v'] = 2;

      expect(
        () => LanSessionCheckpoint.fromJson(json),
        throwsA(isA<LanProtocolException>()),
      );
    });
  });

  group('LanCheckpointStore', () {
    late Directory temp;
    late LanCheckpointStore store;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('lynk-checkpoints-');
      store = LanCheckpointStore(
        root: Directory('${temp.path}/sessions'),
        now: () => DateTime(2026, 12, 4, 12),
      );
    });

    tearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    test('saves, loads and overwrites a checkpoint', () async {
      await store.save(checkpoint());
      expect((await store.load(bytes(16)))?.files.single.name, 'holiday.mp4');

      await store.save(checkpoint(file: checkpointFile(name: 'new-name.mp4')));
      expect((await store.load(bytes(16)))?.files.single.name, 'new-name.mp4');
    });

    test(
      'falls back to the previous checkpoint when the target is missing',
      () async {
        await store.save(checkpoint());
        final target = store.checkpointFile(bytes(16));
        await target.rename('${target.path}.bak');

        expect(await store.load(bytes(16)), isNotNull);
      },
    );

    test('returns null for corrupt JSON', () async {
      final target = store.checkpointFile(bytes(16));
      await target.parent.create(recursive: true);
      await target.writeAsString('not-json');

      expect(await store.load(bytes(16)), isNull);
    });

    test('deletes the checkpoint and its staging directory', () async {
      await store.save(checkpoint());
      final part = store.partFile(bytes(16), 0);
      await part.parent.create(recursive: true);
      await part.writeAsBytes([1, 2, 3]);

      await store.delete(bytes(16));

      expect(await store.load(bytes(16)), isNull);
      expect(await store.sessionDirectory(bytes(16)).exists(), isFalse);
    });

    test('lists checkpoints and ignores corrupt files', () async {
      await store.save(checkpoint());
      await store.save(
        LanSessionCheckpoint(
          transferId: bytes(16, 9),
          peerId: idOf('b2c3'),
          createdAt: DateTime(2026, 12, 3),
          chunkSize: LanLimits.minChunkSize,
          files: [checkpointFile(name: 'other.bin')],
        ),
      );
      await File('${store.root.path}/broken.json').writeAsString('{');

      final list = await store.list();

      expect(list, hasLength(2));
      expect(list.first.createdAt.isAfter(list.last.createdAt), isTrue);
    });

    test('prunes sessions older than seven days', () async {
      await store.save(checkpoint(createdAt: DateTime(2026, 11, 1, 12)));

      await store.prune();

      expect(await store.load(bytes(16)), isNull);
    });

    test('serializes a readable JSON document', () async {
      await store.save(checkpoint());
      final text = await store.checkpointFile(bytes(16)).readAsString();
      final decoded = jsonDecode(text) as Map<String, Object?>;

      expect(decoded['v'], 1);
      expect((decoded['files'] as List).length, 1);
    });
  });
}
