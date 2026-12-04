import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../protocol/lan_manifest.dart';
import '../protocol/lan_protocol.dart';
import 'lan_chunk_bitmap.dart';

class LanCheckpointFile {
  LanCheckpointFile({
    required this.id,
    required this.name,
    required this.size,
    required this.mime,
    required this.chunks,
    required Uint8List root,
    required this.partName,
    required this.hashesName,
    required LanChunkBitmap bitmap,
    required this.durableBytes,
    this.savedName,
  }) : root = Uint8List.fromList(root),
       bitmap = bitmap.copy() {
    LanManifestValidator.validateFileName(name);
    LanManifestValidator.validateMimeType(mime);
    LanCodec.require(id >= 0, 'File id must be non-negative.');
    LanCodec.require(size >= 0, 'File size must be non-negative.');
    LanCodec.require(chunks >= 0, 'Chunk count must be non-negative.');
    LanCodec.require(
      this.root.length == LanLimits.hashBytes,
      'File root must be ${LanLimits.hashBytes} bytes.',
    );
    LanCodec.require(
      bitmap.chunkCount == chunks,
      'Checkpoint bitmap does not match the chunk count.',
    );
    LanCodec.require(
      durableBytes >= 0 && durableBytes <= size,
      'Durable bytes are outside the file.',
    );
    LanCodec.require(
      partName.isNotEmpty &&
          !partName.contains('/') &&
          !partName.contains('\\'),
      'Part name must be a single path segment.',
    );
    LanCodec.require(
      hashesName.isNotEmpty &&
          !hashesName.contains('/') &&
          !hashesName.contains('\\'),
      'Hashes name must be a single path segment.',
    );
  }

  final int id;
  final String name;
  final int size;
  final String mime;
  final int chunks;
  final Uint8List root;
  final String partName;
  final String hashesName;
  final LanChunkBitmap bitmap;
  final int durableBytes;
  final String? savedName;

  LanCheckpointFile copyWith({
    LanChunkBitmap? bitmap,
    int? durableBytes,
    String? savedName,
  }) => LanCheckpointFile(
    id: id,
    name: name,
    size: size,
    mime: mime,
    chunks: chunks,
    root: root,
    partName: partName,
    hashesName: hashesName,
    bitmap: bitmap ?? this.bitmap,
    durableBytes: durableBytes ?? this.durableBytes,
    savedName: savedName ?? this.savedName,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'size': size,
    'mime': mime,
    'chunks': chunks,
    'root': LanCodec.base64Url(root),
    'partName': partName,
    'hashesName': hashesName,
    'bitmap': bitmap.toBase64(),
    'durableBytes': durableBytes,
    'savedName': savedName,
  };

  factory LanCheckpointFile.fromJson(Map<String, Object?> json) {
    final chunks = LanCodec.asInt(json['chunks'], 'chunks');
    return LanCheckpointFile(
      id: LanCodec.asInt(json['id'], 'id', max: LanLimits.maxFiles),
      name: LanCodec.asString(
        json['name'],
        'name',
        maxBytes: LanLimits.maxFileNameBytes,
      ),
      size: LanCodec.asInt(json['size'], 'size'),
      mime: LanCodec.asString(
        json['mime'],
        'mime',
        maxBytes: LanLimits.maxMimeTypeBytes,
      ),
      chunks: chunks,
      root: LanCodec.asBytes(json['root'], 'root', length: LanLimits.hashBytes),
      partName: LanCodec.asString(json['partName'], 'partName', maxBytes: 80),
      hashesName: LanCodec.asString(
        json['hashesName'],
        'hashesName',
        maxBytes: 80,
      ),
      bitmap: LanChunkBitmap.fromBase64(
        chunks,
        LanCodec.asString(json['bitmap'], 'bitmap'),
      ),
      durableBytes: LanCodec.asInt(json['durableBytes'], 'durableBytes'),
      savedName: json['savedName'] == null
          ? null
          : LanCodec.asString(
              json['savedName'],
              'savedName',
              maxBytes: LanLimits.maxFileNameBytes,
            ),
    );
  }
}

class LanSessionCheckpoint {
  LanSessionCheckpoint({
    required Uint8List transferId,
    required this.peerId,
    required this.createdAt,
    required this.chunkSize,
    required List<LanCheckpointFile> files,
  }) : transferId = Uint8List.fromList(transferId),
       files = List<LanCheckpointFile>.unmodifiable(files) {
    LanCodec.require(
      this.transferId.length == LanLimits.transferIdBytes,
      'Transfer id must be ${LanLimits.transferIdBytes} bytes.',
    );
    LanCodec.asDeviceId(peerId, 'peerId');
    LanCodec.require(
      chunkSize >= LanLimits.minChunkSize &&
          chunkSize <= LanLimits.maxChunkSize,
      'Chunk size is outside the protocol range.',
    );
    LanCodec.require(
      files.isNotEmpty && files.length <= LanLimits.maxFiles,
      'Checkpoint needs 1..${LanLimits.maxFiles} files.',
      code: LanErrorCode.limit,
    );
    for (var index = 0; index < files.length; index++) {
      final file = files[index];
      LanCodec.require(file.id == index, 'Checkpoint file ids must be 0..n-1.');
      LanCodec.require(
        file.chunks == LanHasher.chunkCount(file.size, chunkSize),
        'Checkpoint chunk count does not match its size.',
      );
    }
  }

  final Uint8List transferId;
  final String peerId;
  final DateTime createdAt;
  final int chunkSize;
  final List<LanCheckpointFile> files;

  int get fileCount => files.length;

  int get totalBytes => files.fold(0, (sum, file) => sum + file.size);

  LanSessionCheckpoint copyWith({List<LanCheckpointFile>? files}) =>
      LanSessionCheckpoint(
        transferId: transferId,
        peerId: peerId,
        createdAt: createdAt,
        chunkSize: chunkSize,
        files: files ?? this.files,
      );

  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    'transferId': LanCodec.base64Url(transferId),
    'peerId': peerId,
    'createdAt': createdAt.toUtc().millisecondsSinceEpoch,
    'chunkSize': chunkSize,
    'files': [for (final file in files) file.toJson()],
  };

  factory LanSessionCheckpoint.fromJson(Map<String, Object?> json) {
    final version = LanCodec.asInt(json['v'], 'v', min: 1);
    if (version != LanLimits.protocolVersion) {
      throw LanProtocolException(
        LanErrorCode.version,
        'Unsupported checkpoint version $version.',
      );
    }
    final filesJson = LanCodec.asList(json['files'], 'files');
    return LanSessionCheckpoint(
      transferId: LanCodec.asBytes(
        json['transferId'],
        'transferId',
        length: LanLimits.transferIdBytes,
      ),
      peerId: LanCodec.asDeviceId(json['peerId'], 'peerId'),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        LanCodec.asInt(json['createdAt'], 'createdAt'),
        isUtc: true,
      ),
      chunkSize: LanCodec.asInt(
        json['chunkSize'],
        'chunkSize',
        min: LanLimits.minChunkSize,
        max: LanLimits.maxChunkSize,
      ),
      files: [
        for (final item in filesJson)
          LanCheckpointFile.fromJson(LanCodec.asMap(item, 'files[]')),
      ],
    );
  }
}

/// Atomic, crash-tolerant checkpoint and staging layout.
class LanCheckpointStore {
  LanCheckpointStore({
    required this.root,
    DateTime Function()? now,
    this.maxAge = const Duration(days: 7),
  }) : _now = now ?? DateTime.now;

  final Directory root;
  final DateTime Function() _now;
  final Duration maxAge;

  String get _rootPath => root.path;

  Directory sessionDirectory(Uint8List transferId) =>
      Directory('$_rootPath/${LanCodec.base64Url(transferId)}');

  File checkpointFile(Uint8List transferId) =>
      File('$_rootPath/${LanCodec.base64Url(transferId)}.json');

  File partFile(Uint8List transferId, int fileId) =>
      File('${sessionDirectory(transferId).path}/parts/$fileId.part');

  File hashesFile(Uint8List transferId, int fileId) =>
      File('${sessionDirectory(transferId).path}/hashes/$fileId.bin');

  Future<LanSessionCheckpoint?> load(Uint8List transferId) async {
    final target = checkpointFile(transferId);
    final backup = File('${target.path}.bak');
    final source = await target.exists()
        ? target
        : (await backup.exists() ? backup : null);
    if (source == null) return null;
    try {
      final text = await source.readAsString();
      final decoded = jsonDecode(text);
      return LanSessionCheckpoint.fromJson(
        LanCodec.asMap(decoded, 'checkpoint'),
      );
    } on FormatException {
      return null;
    } on LanProtocolException {
      return null;
    }
  }

  Future<void> save(LanSessionCheckpoint checkpoint) async {
    await root.create(recursive: true);
    final target = checkpointFile(checkpoint.transferId);
    final temp = File('${target.path}.tmp');
    final backup = File('${target.path}.bak');

    await temp.writeAsString(jsonEncode(checkpoint.toJson()), flush: true);
    if (await backup.exists()) await backup.delete();
    if (await target.exists()) await target.rename(backup.path);
    try {
      await temp.rename(target.path);
    } catch (_) {
      if (await backup.exists() && !await target.exists()) {
        await backup.rename(target.path);
      }
      rethrow;
    }
    if (await backup.exists()) await backup.delete();
  }

  Future<void> delete(Uint8List transferId) async {
    final target = checkpointFile(transferId);
    for (final path in [
      target.path,
      '${target.path}.bak',
      '${target.path}.tmp',
    ]) {
      final file = File(path);
      if (await file.exists()) await file.delete();
    }
    final directory = sessionDirectory(transferId);
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  Future<List<LanSessionCheckpoint>> list() async {
    if (!await root.exists()) return const [];
    final entries = <LanSessionCheckpoint>[];
    await for (final entity in root.list()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final text = await entity.readAsString();
        entries.add(
          LanSessionCheckpoint.fromJson(
            LanCodec.asMap(jsonDecode(text), 'checkpoint'),
          ),
        );
      } on FormatException {
        // A corrupt checkpoint is ignored, not fatal.
      } on LanProtocolException {
        // A checkpoint from another version is ignored.
      }
    }
    entries.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return entries;
  }

  Future<void> prune() async {
    if (!await root.exists()) return;
    final cutoff = _now().toUtc().subtract(maxAge);
    final sessions = await list();
    for (final session in sessions) {
      if (session.createdAt.toUtc().isBefore(cutoff)) {
        await delete(session.transferId);
      }
    }
  }
}
