import 'dart:io';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_hash_store.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List hash(int seed) =>
    Uint8List.fromList(List.generate(32, (i) => (i + seed) & 0xff));

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('lynk-hashes-');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('writes and reads a hash list', () async {
    final file = File('${temp.path}/hashes/0.bin');
    final hashes = [hash(1), hash(2), hash(3)];

    await LanHashStore.write(file, hashes);
    final loaded = await LanHashStore.read(file);

    expect(loaded, hasLength(3));
    expect(loaded[0], hashes[0]);
    expect(loaded[2], hashes[2]);
    expect(LanHashStore.root(loaded), LanHashStore.root(hashes));
  });

  test('writes an empty list for a zero-chunk file', () async {
    final file = File('${temp.path}/hashes/0.bin');

    await LanHashStore.write(file, const []);
    final loaded = await LanHashStore.read(file);

    expect(loaded, isEmpty);
    expect(await file.length(), 0);
  });

  test('rejects a truncated hash file', () async {
    final file = File('${temp.path}/hashes/0.bin');
    await file.parent.create(recursive: true);
    await file.writeAsBytes([1, 2, 3]);

    expect(() => LanHashStore.read(file), throwsA(isA<LanProtocolException>()));
  });

  test('reads a missing file as an empty list', () async {
    expect(await LanHashStore.read(File('${temp.path}/missing.bin')), isEmpty);
  });
}
