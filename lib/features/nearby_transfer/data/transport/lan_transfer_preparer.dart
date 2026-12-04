import 'dart:typed_data';

import 'package:client/core/utils/file_name_sanitizer.dart';

import '../protocol/lan_manifest.dart';
import '../protocol/lan_protocol.dart';
import '../storage/lan_file_source.dart';

class PreparedLanFile {
  const PreparedLanFile({
    required this.source,
    required this.hashes,
    required this.root,
    required this.offerFile,
  });

  final LanFileSource source;
  final List<Uint8List> hashes;
  final Uint8List root;
  final LanOfferFile offerFile;
}

class PreparedLanTransfer {
  const PreparedLanTransfer({required this.offer, required this.files});

  final LanOffer offer;
  final List<PreparedLanFile> files;
}

class LanTransferPreparer {
  LanTransferPreparer._();

  static Future<PreparedLanTransfer> prepare({
    required Uint8List transferId,
    required List<LanFileSource> sources,
    int chunkSize = LanLimits.defaultChunkSize,
    DateTime Function()? now,
    void Function(int fileIndex, int processed, int total)? onProgress,
  }) async {
    LanCodec.require(
      sources.isNotEmpty && sources.length <= LanLimits.maxFiles,
      'A transfer needs 1..${LanLimits.maxFiles} files.',
      code: LanErrorCode.limit,
    );
    LanCodec.require(
      chunkSize >= LanLimits.minChunkSize &&
          chunkSize <= LanLimits.maxChunkSize,
      'Chunk size is outside the protocol range.',
    );

    final prepared = <PreparedLanFile>[];
    var total = 0;
    for (var index = 0; index < sources.length; index++) {
      final source = sources[index];
      final name = FileNameSanitizer.safeFileName(source.name);
      final hashes = <Uint8List>[];
      var offset = 0;
      while (offset < source.length) {
        final length = (offset + chunkSize <= source.length)
            ? chunkSize
            : source.length - offset;
        final data = await source.readAt(offset, length);
        LanCodec.require(
          data.length == length,
          'The source returned a short read.',
          code: LanErrorCode.io,
        );
        hashes.add(LanHasher.sha256(data));
        offset += length;
        onProgress?.call(index, offset, source.length);
      }
      final root = LanHasher.rootOfHashes(hashes);
      final mime = source.mime.isEmpty
          ? 'application/octet-stream'
          : source.mime;
      final offerFile = LanOfferFile(
        id: index,
        name: name,
        size: source.length,
        mime: mime,
        chunks: hashes.length,
        root: root,
      );
      prepared.add(
        PreparedLanFile(
          source: source,
          hashes: List<Uint8List>.unmodifiable(hashes),
          root: root,
          offerFile: offerFile,
        ),
      );
      total += source.length;
    }

    final offer = LanOffer(
      transferId: transferId,
      createdAt: (now ?? DateTime.now)().millisecondsSinceEpoch,
      chunkSize: chunkSize,
      files: [for (final file in prepared) file.offerFile],
      totalBytes: total,
    );
    LanManifestValidator.validateOffer(offer);
    return PreparedLanTransfer(
      offer: offer,
      files: List<PreparedLanFile>.unmodifiable(prepared),
    );
  }
}
