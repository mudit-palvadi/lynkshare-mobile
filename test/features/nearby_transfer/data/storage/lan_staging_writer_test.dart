import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/protocol/lan_manifest.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_checkpoint.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_chunk_bitmap.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_staging_writer.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List idBytes() =>
    Uint8List.fromList(List.generate(16, (i) => (i + 7) & 0xff));

String idOf(String seed) =>
    seed.padRight(32, '0').substring(0, 32).toLowerCase();

LanCheckpointFile makeFile({
  required Uint8List data,
  required int chunkSize,
  required LanChunkBitmap bitmap,
  required int durableBytes,
}) {
  final hashes = LanHasher.chunkHashes(data, chunkSize);
  return LanCheckpointFile(
    id: 0,
    name: 'holiday.mp4',
    size: data.length,
    mime: 'video/mp4',
    chunks: hashes.length,
    root: LanHasher.rootOfHashes(hashes),
    partName: '0.part',
    hashesName: '0.bin',
    bitmap: bitmap,
    durableBytes: durableBytes,
  );
}

void main() {
  late Directory temp;
  late LanCheckpointStore store;
  late Uint8List transferId;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('lynk-staging-');
    store = LanCheckpointStore(root: Directory('${temp.path}/sessions'));
    transferId = idBytes();
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  group('LanStagingWriter', () {
    test('appends verified chunks and verifies the file', () async {
      final data = Uint8List.fromList(utf8.encode('abcdefgh'));
      final hashes = LanHasher.chunkHashes(data, 4);
      final file = makeFile(
        data: data,
        chunkSize: 4,
        bitmap: LanChunkBitmap(2),
        durableBytes: 0,
      );
      final writer = await LanStagingWriter.open(
        store: store,
        transferId: transferId,
        file: file,
        chunkSize: 4,
        hashes: hashes,
      );

      await writer.writeChunk(0, Uint8List.sublistView(data, 0, 4));
      await writer.writeChunk(1, Uint8List.sublistView(data, 4, 8));
      await writer.flush();

      expect(writer.isComplete, isTrue);
      expect(writer.durableBytes, 8);
      expect(await writer.verify(), isTrue);
      final snapshot = writer.snapshot();
      expect(snapshot.bitmap.isComplete, isTrue);
      expect(snapshot.durableBytes, 8);
      await writer.close();

      final part = await store.partFile(transferId, 0).readAsBytes();
      expect(part, data);
    });

    test('resumes from the durable prefix and truncates extra bytes', () async {
      final data = Uint8List.fromList(utf8.encode('abcdefgh'));
      final hashes = LanHasher.chunkHashes(data, 4);
      final first = makeFile(
        data: data,
        chunkSize: 4,
        bitmap: LanChunkBitmap(2),
        durableBytes: 0,
      );
      final firstWriter = await LanStagingWriter.open(
        store: store,
        transferId: transferId,
        file: first,
        chunkSize: 4,
        hashes: hashes,
      );
      await firstWriter.writeChunk(0, Uint8List.sublistView(data, 0, 4));
      await firstWriter.flush();
      final checkpoint = firstWriter.snapshot();
      await firstWriter.close();

      // Simulate a crash that wrote an uncheckpointed half chunk.
      await store.partFile(transferId, 0).writeAsBytes([
        0xde,
        0xad,
        0xbe,
        0xef,
      ], mode: FileMode.append);

      final resumed = await LanStagingWriter.open(
        store: store,
        transferId: transferId,
        file: checkpoint,
        chunkSize: 4,
        hashes: hashes,
      );
      expect(await store.partFile(transferId, 0).length(), 4);
      await resumed.writeChunk(1, Uint8List.sublistView(data, 4, 8));
      await resumed.flush();

      expect(await resumed.verify(), isTrue);
      expect(await store.partFile(transferId, 0).readAsBytes(), data);
      await resumed.close();
    });

    test('rejects a corrupt chunk without writing it', () async {
      final data = Uint8List.fromList(utf8.encode('abcdefgh'));
      final hashes = LanHasher.chunkHashes(data, 4);
      final file = makeFile(
        data: data,
        chunkSize: 4,
        bitmap: LanChunkBitmap(2),
        durableBytes: 0,
      );
      final writer = await LanStagingWriter.open(
        store: store,
        transferId: transferId,
        file: file,
        chunkSize: 4,
        hashes: hashes,
      );

      expect(
        () => writer.writeChunk(0, Uint8List.fromList(utf8.encode('xxxx'))),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.hash,
          ),
        ),
      );
      expect(writer.durableBytes, 0);
      expect(await store.partFile(transferId, 0).length(), 0);
      await writer.close();
    });

    test('requires chunks in order', () async {
      final data = Uint8List.fromList(utf8.encode('abcdefgh'));
      final hashes = LanHasher.chunkHashes(data, 4);
      final file = makeFile(
        data: data,
        chunkSize: 4,
        bitmap: LanChunkBitmap(2),
        durableBytes: 0,
      );
      final writer = await LanStagingWriter.open(
        store: store,
        transferId: transferId,
        file: file,
        chunkSize: 4,
        hashes: hashes,
      );

      expect(
        () => writer.writeChunk(1, Uint8List.sublistView(data, 4, 8)),
        throwsA(isA<LanProtocolException>()),
      );
      await writer.close();
    });

    test('supports a zero-byte file', () async {
      final data = Uint8List(0);
      final file = makeFile(
        data: data,
        chunkSize: 4,
        bitmap: LanChunkBitmap(0),
        durableBytes: 0,
      );
      final writer = await LanStagingWriter.open(
        store: store,
        transferId: transferId,
        file: file,
        chunkSize: 4,
        hashes: const [],
      );

      expect(writer.isComplete, isTrue);
      expect(await writer.verify(), isTrue);
      expect(await store.partFile(transferId, 0).length(), 0);
      await writer.close();
    });
  });
}
