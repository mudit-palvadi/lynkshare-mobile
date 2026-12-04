import 'dart:io';
import 'dart:typed_data';

import '../protocol/lan_manifest.dart';
import '../protocol/lan_protocol.dart';

/// Reads and writes the per-file SHA-256 chunk list.
class LanHashStore {
  LanHashStore._();

  static Future<void> write(File file, List<Uint8List> hashes) async {
    final builder = BytesBuilder(copy: false);
    for (final hash in hashes) {
      LanCodec.require(
        hash.length == LanLimits.hashBytes,
        'A chunk hash must be ${LanLimits.hashBytes} bytes.',
      );
      builder.add(hash);
    }
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(builder.takeBytes(), flush: true);
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }

  static Future<List<Uint8List>> read(File file) async {
    if (!await file.exists()) return const [];
    final bytes = await file.readAsBytes();
    LanCodec.require(
      bytes.length % LanLimits.hashBytes == 0,
      'Hash file length is not a multiple of ${LanLimits.hashBytes}.',
    );
    final result = <Uint8List>[];
    for (var offset = 0; offset < bytes.length; offset += LanLimits.hashBytes) {
      result.add(
        Uint8List.sublistView(bytes, offset, offset + LanLimits.hashBytes),
      );
    }
    return result;
  }

  static Uint8List root(List<Uint8List> hashes) =>
      LanHasher.rootOfHashes(hashes);
}
