import 'dart:typed_data';

import '../protocol/lan_protocol.dart';

/// A compact received-chunk map.
///
/// The receiver writes chunks sequentially, so in practice the set bits form a
/// prefix. The full bitmap is kept because the wire protocol and future
/// out-of-order transfers use it.
class LanChunkBitmap {
  LanChunkBitmap(this.chunkCount) : _bytes = Uint8List((chunkCount + 7) ~/ 8) {
    LanCodec.require(chunkCount >= 0, 'Chunk count must be non-negative.');
  }

  LanChunkBitmap.fromBytes(this.chunkCount, List<int> bytes)
    : _bytes = Uint8List.fromList(bytes) {
    LanCodec.require(chunkCount >= 0, 'Chunk count must be non-negative.');
    LanCodec.require(
      _bytes.length == (chunkCount + 7) ~/ 8,
      'Bitmap length does not match the chunk count.',
    );
  }

  factory LanChunkBitmap.fromBase64(int chunkCount, String value) {
    final bytes = LanCodec.base64UrlBytes(value);
    return LanChunkBitmap.fromBytes(chunkCount, bytes);
  }

  final int chunkCount;
  final Uint8List _bytes;

  Uint8List get bytes => Uint8List.fromList(_bytes);

  bool isSet(int index) {
    _checkIndex(index);
    return (_bytes[index >> 3] & (1 << (index & 7))) != 0;
  }

  void set(int index, [bool value = true]) {
    _checkIndex(index);
    final mask = 1 << (index & 7);
    if (value) {
      _bytes[index >> 3] |= mask;
    } else {
      _bytes[index >> 3] &= ~mask;
    }
  }

  int get receivedCount {
    var count = 0;
    for (var index = 0; index < chunkCount; index++) {
      if (isSet(index)) count++;
    }
    return count;
  }

  /// Number of set bits starting at chunk 0 with no gaps.
  int get contiguousCount {
    var count = 0;
    while (count < chunkCount && isSet(count)) {
      count++;
    }
    return count;
  }

  bool get isComplete => contiguousCount == chunkCount;

  List<int> get missingIndexes => [
    for (var index = 0; index < chunkCount; index++)
      if (!isSet(index)) index,
  ];

  String toBase64() => LanCodec.base64Url(_bytes);

  LanChunkBitmap copy() => LanChunkBitmap.fromBytes(chunkCount, _bytes);

  void _checkIndex(int index) {
    LanCodec.require(
      index >= 0 && index < chunkCount,
      'Chunk index is outside the bitmap.',
    );
  }
}
