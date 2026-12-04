import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_file_source.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeSafPicker implements LanSafPicker {
  FakeSafPicker(this.bytes);

  final Uint8List bytes;
  final calls = <List<int>>[];

  @override
  Future<List<LanSafFile>> pickFiles() async => const [];

  @override
  Future<Uint8List> readAt(String uri, int offset, int length) async {
    calls.add([offset, length]);
    return Uint8List.sublistView(
      bytes,
      offset,
      (offset + length).clamp(0, bytes.length),
    );
  }
}

void main() {
  group('LanDartFileSource', () {
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('lynk-source-');
    });

    tearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    test('reads arbitrary ranges from a real file', () async {
      final data = Uint8List.fromList(utf8.encode('abcdefghij'));
      final file = File('${temp.path}/sample.bin');
      await file.writeAsBytes(data);
      final source = await LanDartFileSource.open(file);

      expect(source.length, 10);
      expect(
        await source.readAt(2, 4),
        Uint8List.fromList([99, 100, 101, 102]),
      );
      expect(await source.readAt(9, 1), Uint8List.fromList([106]));
      expect(await source.readAt(10, 0), isEmpty);
      await source.close();
    });

    test('rejects reading outside the file', () async {
      final file = File('${temp.path}/sample.bin');
      await file.writeAsBytes([1, 2, 3]);
      final source = await LanDartFileSource.open(file);

      expect(() => source.readAt(2, 2), throwsA(isA<LanProtocolException>()));
      await source.close();
    });
  });

  group('LanSafFileSource', () {
    test('delegates an exact range and enforces the declared size', () async {
      final data = Uint8List.fromList(List.generate(16, (i) => i));
      final picker = FakeSafPicker(data);
      final source = LanSafFileSource(
        file: const LanSafFile(
          uri: 'content://sample',
          name: 'sample.bin',
          size: 16,
          mime: 'application/octet-stream',
        ),
        picker: picker,
      );

      final bytes = await source.readAt(4, 4);

      expect(bytes, [4, 5, 6, 7]);
      expect(picker.calls, [
        [4, 4],
      ]);
      expect(source.length, 16);
      expect(source.name, 'sample.bin');
      await source.close();
    });

    test('rejects a range outside the declared size', () async {
      final picker = FakeSafPicker(Uint8List(4));
      final source = LanSafFileSource(
        file: const LanSafFile(
          uri: 'content://sample',
          name: 'sample.bin',
          size: 4,
          mime: 'application/octet-stream',
        ),
        picker: picker,
      );

      expect(() => source.readAt(3, 2), throwsA(isA<LanProtocolException>()));
    });

    test('rejects a short native read', () async {
      final picker = FakeSafPicker(Uint8List(2));
      final source = LanSafFileSource(
        file: const LanSafFile(
          uri: 'content://sample',
          name: 'sample.bin',
          size: 4,
          mime: 'application/octet-stream',
        ),
        picker: picker,
      );

      expect(() => source.readAt(0, 4), throwsA(isA<LanProtocolException>()));
    });
  });
}
