import 'dart:io';
import 'dart:typed_data';

import '../protocol/lan_manifest.dart';
import '../protocol/lan_protocol.dart';
import 'lan_checkpoint.dart';
import 'lan_chunk_bitmap.dart';

/// Appends verified chunks to a `.part` file in order.
///
/// The receiver's v1 checkpoint is a contiguous prefix, so the writer never
/// seeks backwards. On resume it truncates anything written after the last
/// durable checkpoint and appends from there.
class LanStagingWriter {
  LanStagingWriter._({
    required this.store,
    required this.transferId,
    required this.file,
    required this.chunkSize,
    required this.bitmap,
    required this.hashes,
    required this.handle,
    required this.durableBytes,
  });

  final LanCheckpointStore store;
  final Uint8List transferId;
  final LanCheckpointFile file;
  final int chunkSize;
  final LanChunkBitmap bitmap;
  final List<Uint8List> hashes;
  final RandomAccessFile handle;
  int durableBytes;

  static Future<LanStagingWriter> open({
    required LanCheckpointStore store,
    required Uint8List transferId,
    required LanCheckpointFile file,
    required int chunkSize,
    required List<Uint8List> hashes,
  }) async {
    LanCodec.require(
      hashes.length == file.chunks,
      'Hash count does not match the checkpoint.',
    );
    LanCodec.require(
      file.bitmap.receivedCount == file.bitmap.contiguousCount,
      'Version 1 checkpoints must be a contiguous prefix.',
    );
    final expectedDurable = bytesForChunks(
      file.bitmap.contiguousCount,
      chunkSize,
      file.size,
    );
    LanCodec.require(
      file.durableBytes == expectedDurable,
      'Durable bytes do not match the checkpoint bitmap.',
    );
    LanCodec.require(
      _bytesEqual(LanHasher.rootOfHashes(hashes), file.root),
      'Hash list does not match the file root.',
    );

    final part = store.partFile(transferId, file.id);
    await part.parent.create(recursive: true);
    final handle = await part.open(mode: FileMode.append);
    await handle.truncate(file.durableBytes);
    await handle.setPosition(file.durableBytes);

    return LanStagingWriter._(
      store: store,
      transferId: transferId,
      file: file,
      chunkSize: chunkSize,
      bitmap: file.bitmap.copy(),
      hashes: List<Uint8List>.unmodifiable(hashes),
      handle: handle,
      durableBytes: file.durableBytes,
    );
  }

  bool get isComplete => bitmap.isComplete;

  /// Appends the next sequential chunk after verifying it.
  Future<void> writeChunk(int index, Uint8List data) async {
    final expectedIndex = bitmap.contiguousCount;
    LanCodec.require(
      index == expectedIndex,
      'Chunks must be written in order; expected $expectedIndex, got $index.',
    );
    final expectedLength = chunkLength(index, chunkSize, file.size);
    LanCodec.require(
      data.length == expectedLength,
      'Chunk $index has the wrong length.',
    );
    final expectedHash = hashes[index];
    final actualHash = LanHasher.sha256(data);
    LanCodec.require(
      _bytesEqual(expectedHash, actualHash),
      'Chunk $index failed SHA-256 verification.',
      code: LanErrorCode.hash,
    );

    await handle.writeFrom(data);
    bitmap.set(index);
    durableBytes += data.length;
  }

  /// Flushes the OS buffer before the caller advances its durable checkpoint.
  Future<void> flush() => handle.flush();

  LanCheckpointFile snapshot() =>
      file.copyWith(bitmap: bitmap, durableBytes: durableBytes);

  /// Checks that every chunk is present and the `.part` has the exact size.
  Future<bool> verify() async {
    if (!bitmap.isComplete) return false;
    if (await handle.length() != file.size) return false;
    return _bytesEqual(LanHasher.rootOfHashes(hashes), file.root);
  }

  Future<void> close() => handle.close();

  Future<void> delete() async {
    await close();
    final part = store.partFile(transferId, file.id);
    if (await part.exists()) await part.delete();
  }

  static int bytesForChunks(int count, int chunkSize, int size) {
    if (count <= 0) return 0;
    if (count >= LanHasher.chunkCount(size, chunkSize)) return size;
    return count * chunkSize;
  }

  static int chunkLength(int index, int chunkSize, int size) {
    final total = LanHasher.chunkCount(size, chunkSize);
    LanCodec.require(
      index >= 0 && index < total,
      'Chunk index is outside the file.',
    );
    if (index == total - 1) {
      return size - index * chunkSize;
    }
    return chunkSize;
  }

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }
}
