import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_chunk_bitmap.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LanChunkBitmap', () {
    test('sets, clears and counts bits', () {
      final bitmap = LanChunkBitmap(10);
      bitmap.set(0);
      bitmap.set(1);
      bitmap.set(3);

      expect(bitmap.isSet(0), isTrue);
      expect(bitmap.isSet(2), isFalse);
      expect(bitmap.receivedCount, 3);
      expect(bitmap.contiguousCount, 2);
      expect(bitmap.missingIndexes, [2, 4, 5, 6, 7, 8, 9]);

      bitmap.set(2);
      expect(bitmap.contiguousCount, 4);

      bitmap.set(1, false);
      expect(bitmap.isSet(1), isFalse);
      expect(bitmap.contiguousCount, 1);
    });

    test('is complete only when every bit is set', () {
      final bitmap = LanChunkBitmap(3);
      bitmap.set(0);
      bitmap.set(1);
      bitmap.set(2);

      expect(bitmap.isComplete, isTrue);
      expect(bitmap.missingIndexes, isEmpty);
    });

    test('round-trips through base64', () {
      final bitmap = LanChunkBitmap(9);
      bitmap.set(0);
      bitmap.set(4);
      bitmap.set(8);

      final decoded = LanChunkBitmap.fromBase64(9, bitmap.toBase64());

      expect(decoded.bytes, bitmap.bytes);
      expect(decoded.isSet(4), isTrue);
    });

    test('rejects an index outside the chunk count', () {
      final bitmap = LanChunkBitmap(2);

      expect(() => bitmap.set(2), throwsA(isA<LanProtocolException>()));
      expect(() => bitmap.isSet(-1), throwsA(isA<LanProtocolException>()));
    });

    test('rejects a bitmap length that does not match the chunk count', () {
      expect(
        () => LanChunkBitmap.fromBytes(9, [0]),
        throwsA(isA<LanProtocolException>()),
      );
    });

    test('handles an empty bitmap', () {
      final bitmap = LanChunkBitmap(0);

      expect(bitmap.isComplete, isTrue);
      expect(bitmap.receivedCount, 0);
      expect(bitmap.toBase64(), isEmpty);
    });
  });
}
