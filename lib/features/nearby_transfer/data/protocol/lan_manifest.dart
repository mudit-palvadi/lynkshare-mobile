import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'lan_protocol.dart';

/// One file in a transfer offer. Names are sender-controlled input and are
/// validated before this object is trusted.
class LanOfferFile {
  LanOfferFile({
    required this.id,
    required this.name,
    required this.size,
    required this.mime,
    required this.chunks,
    required Uint8List root,
  }) : root = Uint8List.fromList(root);

  final int id;
  final String name;
  final int size;
  final String mime;
  final int chunks;
  final Uint8List root;

  factory LanOfferFile.fromJson(Map<String, Object?> json) {
    final file = LanOfferFile(
      id: LanCodec.asInt(json['id'], 'files[].id', max: LanLimits.maxFiles),
      name: LanCodec.asString(
        json['name'],
        'files[].name',
        maxBytes: LanLimits.maxFileNameBytes,
      ),
      size: LanCodec.asInt(json['size'], 'files[].size'),
      mime: LanCodec.asString(
        json['mime'],
        'files[].mime',
        maxBytes: LanLimits.maxMimeTypeBytes,
      ),
      chunks: LanCodec.asInt(json['chunks'], 'files[].chunks', max: 0xffffffff),
      root: LanCodec.asBytes(
        json['root'],
        'files[].root',
        length: LanLimits.hashBytes,
      ),
    );
    LanManifestValidator.validateFileName(file.name);
    LanManifestValidator.validateMimeType(file.mime);
    return file;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'size': size,
    'mime': mime,
    'chunks': chunks,
    'root': LanCodec.base64Url(root),
  };
}

/// The manifest a sender offers. It is validated as a whole so a receiver
/// never writes a file for an inconsistent offer.
class LanOffer extends LanJsonMessage {
  LanOffer({
    required Uint8List transferId,
    required this.createdAt,
    required this.chunkSize,
    required List<LanOfferFile> files,
    required this.totalBytes,
  }) : transferId = Uint8List.fromList(transferId),
       files = List<LanOfferFile>.unmodifiable(files);

  final Uint8List transferId;
  final int createdAt;
  final int chunkSize;
  final List<LanOfferFile> files;
  final int totalBytes;

  int get fileCount => files.length;

  @override
  LanMessageType get type => LanMessageType.offer;

  factory LanOffer.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.offer);
    final filesJson = LanCodec.asList(json['files'], 'files');
    final files = filesJson
        .map((item) => LanOfferFile.fromJson(LanCodec.asMap(item, 'files[]')))
        .toList(growable: false);
    final reportedCount = LanCodec.asInt(
      json['fileCount'],
      'fileCount',
      min: 1,
      max: LanLimits.maxFiles,
    );
    LanCodec.require(
      reportedCount == files.length,
      'fileCount does not match the file list.',
      code: LanErrorCode.manifest,
    );

    final offer = LanOffer(
      transferId: LanCodec.asBytes(
        json['transferId'],
        'transferId',
        length: LanLimits.transferIdBytes,
      ),
      createdAt: LanCodec.asInt(json['createdAt'], 'createdAt'),
      chunkSize: LanCodec.asInt(
        json['chunkSize'],
        'chunkSize',
        min: LanLimits.minChunkSize,
        max: LanLimits.maxChunkSize,
      ),
      files: files,
      totalBytes: LanCodec.asInt(json['totalBytes'], 'totalBytes'),
    );
    LanManifestValidator.validateOffer(offer);
    return offer;
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'transferId': LanCodec.base64Url(transferId),
    'createdAt': createdAt,
    'fileCount': files.length,
    'totalBytes': totalBytes,
    'chunkSize': chunkSize,
    'files': [for (final file in files) file.toJson()],
  };
}

/// Cross-field rules for an offer and strict checks for sender-controlled
/// strings. The wire format is defined in `docs/LAN_PROTOCOL.md`.
class LanManifestValidator {
  LanManifestValidator._();

  static void validateOffer(LanOffer offer) {
    LanCodec.require(
      offer.files.isNotEmpty && offer.files.length <= LanLimits.maxFiles,
      'A transfer must contain 1 to ${LanLimits.maxFiles} files.',
      code: LanErrorCode.limit,
    );
    LanCodec.require(
      offer.chunkSize >= LanLimits.minChunkSize &&
          offer.chunkSize <= LanLimits.maxChunkSize,
      'Chunk size is outside the protocol range.',
      code: LanErrorCode.manifest,
    );
    LanCodec.require(
      offer.totalBytes >= 0,
      'Total bytes must be non-negative.',
      code: LanErrorCode.manifest,
    );

    var sum = 0;
    for (var index = 0; index < offer.files.length; index++) {
      final file = offer.files[index];
      LanCodec.require(
        file.id == index,
        'File ids must be 0..n-1 in ascending order.',
        code: LanErrorCode.manifest,
      );
      validateFileName(file.name);
      validateMimeType(file.mime);
      LanCodec.require(
        file.size >= 0,
        'File size must be non-negative.',
        code: LanErrorCode.manifest,
      );
      final expectedChunks = LanHasher.chunkCount(file.size, offer.chunkSize);
      LanCodec.require(
        file.chunks == expectedChunks,
        'File chunk count does not match its size.',
        code: LanErrorCode.manifest,
      );
      LanCodec.require(
        file.root.length == LanLimits.hashBytes,
        'File root must be ${LanLimits.hashBytes} bytes.',
        code: LanErrorCode.manifest,
      );
      sum += file.size;
    }

    LanCodec.require(
      offer.totalBytes == sum,
      'totalBytes does not equal the sum of the file sizes.',
      code: LanErrorCode.manifest,
    );
  }

  static void validateFileName(String name) => LanCodec.validateFileName(name);

  static void validateMimeType(String mime) {
    if (mime.isEmpty) return;
    LanCodec.require(
      !RegExp(r'[\x00-\x1f\x7f]').hasMatch(mime),
      'MIME type must not contain control characters.',
      code: LanErrorCode.manifest,
    );
  }
}

/// SHA-256 math shared by the sender and receiver.
class LanHasher {
  LanHasher._();

  static Uint8List sha256(List<int> data) =>
      Uint8List.fromList(crypto.sha256.convert(data).bytes);

  static int chunkCount(int size, int chunkSize) {
    LanCodec.require(size >= 0, 'File size must be non-negative.');
    LanCodec.require(
      chunkSize > 0,
      'Chunk size must be positive.',
      code: LanErrorCode.manifest,
    );
    if (size == 0) return 0;
    return (size + chunkSize - 1) ~/ chunkSize;
  }

  static List<Uint8List> chunkHashes(List<int> data, int chunkSize) {
    // The offer validator enforces the 64 KiB..4 MiB protocol range. The
    // hashing helper itself accepts any positive size so small deterministic
    // vectors can be tested without allocating 64 KiB buffers.
    LanCodec.require(
      chunkSize > 0,
      'Chunk size must be positive.',
      code: LanErrorCode.manifest,
    );
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    final result = <Uint8List>[];
    for (var offset = 0; offset < bytes.length; offset += chunkSize) {
      final end = (offset + chunkSize < bytes.length)
          ? offset + chunkSize
          : bytes.length;
      result.add(sha256(Uint8List.sublistView(bytes, offset, end)));
    }
    return result;
  }

  /// SHA-256 over the concatenated chunk hashes. An empty file has no hashes,
  /// so its root is SHA-256 of the empty byte string.
  static Uint8List rootOfHashes(Iterable<Uint8List> hashes) {
    final builder = BytesBuilder(copy: false);
    for (final hash in hashes) {
      LanCodec.require(
        hash.length == LanLimits.hashBytes,
        'A chunk hash must be ${LanLimits.hashBytes} bytes.',
        code: LanErrorCode.manifest,
      );
      builder.add(hash);
    }
    return sha256(builder.takeBytes());
  }

  static Uint8List fileRoot(List<int> data, int chunkSize) =>
      rootOfHashes(chunkHashes(data, chunkSize));

  static Uint8List transferRoot(Iterable<Uint8List> fileRoots) =>
      rootOfHashes(fileRoots);
}
