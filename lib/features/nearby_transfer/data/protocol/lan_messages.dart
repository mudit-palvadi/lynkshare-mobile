import 'dart:convert';
import 'dart:typed_data';

import 'lan_frame.dart';
import 'lan_manifest.dart';
import 'lan_protocol.dart';

/// The public identity a peer presents during the handshake.
class LanPeerInfo {
  LanPeerInfo({
    required this.id,
    required this.name,
    required Uint8List ik,
    required Uint8List ek,
  }) : ik = Uint8List.fromList(ik),
       ek = Uint8List.fromList(ek);

  final String id;
  final String name;
  final Uint8List ik;
  final Uint8List ek;

  factory LanPeerInfo.fromJson(Map<String, Object?> json) => LanPeerInfo(
    id: LanCodec.asDeviceId(json['id'], 'from.id'),
    name: LanCodec.asString(
      json['name'],
      'from.name',
      maxBytes: LanLimits.maxDeviceNameBytes,
    ),
    ik: LanCodec.asBytes(json['ik'], 'from.ik', length: LanLimits.keyBytes),
    ek: LanCodec.asBytes(json['ek'], 'from.ek', length: LanLimits.keyBytes),
  ).._validate();

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'ik': LanCodec.base64Url(ik),
    'ek': LanCodec.base64Url(ek),
  };

  void _validate() => LanCodec.validateDeviceName(name);
}

/// Capabilities negotiated in HELLO/HELLO_ACK.
class LanCapabilities {
  const LanCapabilities({
    this.resume = true,
    this.chunkSize = LanLimits.defaultChunkSize,
    this.maxFiles = LanLimits.maxFiles,
    this.modes = const [
      LanPairingMode.code,
      LanPairingMode.qr,
      LanPairingMode.trusted,
    ],
  });

  final bool resume;
  final int chunkSize;
  final int maxFiles;
  final List<LanPairingMode> modes;

  factory LanCapabilities.fromJson(Map<String, Object?> json) {
    final modesJson = LanCodec.asList(json['modes'], 'caps.modes');
    final modes = modesJson
        .map(
          (item) =>
              LanPairingMode.fromWire(LanCodec.asString(item, 'caps.modes[]')),
        )
        .toList(growable: false);
    LanCodec.require(modes.isNotEmpty, 'caps.modes must not be empty.');
    return LanCapabilities(
      resume: LanCodec.asBool(json['resume'], 'caps.resume'),
      chunkSize: LanCodec.asInt(
        json['chunk'],
        'caps.chunk',
        min: LanLimits.minChunkSize,
        max: LanLimits.maxChunkSize,
      ),
      maxFiles: LanCodec.asInt(
        json['files'],
        'caps.files',
        min: 1,
        max: LanLimits.maxFiles,
      ),
      modes: modes,
    );
  }

  Map<String, Object?> toJson() => {
    'resume': resume,
    'chunk': chunkSize,
    'files': maxFiles,
    'modes': [for (final mode in modes) mode.wire],
  };
}

class LanHello extends LanJsonMessage {
  LanHello({
    required Uint8List sid,
    required this.from,
    required Uint8List nonce,
    required this.caps,
    required this.mode,
    Uint8List? sig,
  }) : sid = Uint8List.fromList(sid),
       nonce = Uint8List.fromList(nonce),
       sig = sig == null ? null : Uint8List.fromList(sig);

  final Uint8List sid;
  final LanPeerInfo from;
  final Uint8List nonce;
  final LanCapabilities caps;
  final LanPairingMode mode;
  final Uint8List? sig;

  @override
  LanMessageType get type => LanMessageType.hello;

  factory LanHello.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.hello);
    final mode = LanPairingMode.fromWire(
      LanCodec.asString(json['mode'], 'mode'),
    );
    final sig = LanCodec.asOptionalBytes(
      json['sig'],
      'sig',
      length: LanLimits.signatureBytes,
    );
    if (mode == LanPairingMode.trusted) {
      LanCodec.require(sig != null, 'A trusted HELLO must carry a signature.');
    }
    return LanHello(
      sid: LanCodec.asBytes(
        json['sid'],
        'sid',
        length: LanLimits.sessionIdBytes,
      ),
      from: LanPeerInfo.fromJson(LanCodec.asMap(json['from'], 'from')),
      nonce: LanCodec.asBytes(
        json['nonce'],
        'nonce',
        length: LanLimits.nonceBytes,
      ),
      caps: LanCapabilities.fromJson(LanCodec.asMap(json['caps'], 'caps')),
      mode: mode,
      sig: sig,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'sid': LanCodec.base64Url(sid),
    'from': from.toJson(),
    'nonce': LanCodec.base64Url(nonce),
    'caps': caps.toJson(),
    'mode': mode.wire,
    'sig': sig == null ? null : LanCodec.base64Url(sig!),
  };
}

class LanHelloAck extends LanJsonMessage {
  LanHelloAck({
    required Uint8List sid,
    required this.from,
    required Uint8List nonce,
    required this.caps,
    required this.mode,
    required Uint8List pairingSalt,
    Uint8List? sig,
  }) : sid = Uint8List.fromList(sid),
       nonce = Uint8List.fromList(nonce),
       pairingSalt = Uint8List.fromList(pairingSalt),
       sig = sig == null ? null : Uint8List.fromList(sig);

  final Uint8List sid;
  final LanPeerInfo from;
  final Uint8List nonce;
  final LanCapabilities caps;
  final LanPairingMode mode;
  final Uint8List pairingSalt;
  final Uint8List? sig;

  @override
  LanMessageType get type => LanMessageType.helloAck;

  factory LanHelloAck.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.helloAck);
    final mode = LanPairingMode.fromWire(
      LanCodec.asString(json['mode'], 'mode'),
    );
    final sig = LanCodec.asOptionalBytes(
      json['sig'],
      'sig',
      length: LanLimits.signatureBytes,
    );
    if (mode == LanPairingMode.trusted) {
      LanCodec.require(
        sig != null,
        'A trusted HELLO_ACK must carry a signature.',
      );
    }
    return LanHelloAck(
      sid: LanCodec.asBytes(
        json['sid'],
        'sid',
        length: LanLimits.sessionIdBytes,
      ),
      from: LanPeerInfo.fromJson(LanCodec.asMap(json['from'], 'from')),
      nonce: LanCodec.asBytes(
        json['nonce'],
        'nonce',
        length: LanLimits.nonceBytes,
      ),
      caps: LanCapabilities.fromJson(LanCodec.asMap(json['caps'], 'caps')),
      mode: mode,
      pairingSalt: LanCodec.asBytes(
        json['pairingSalt'],
        'pairingSalt',
        length: LanLimits.pairingSaltBytes,
      ),
      sig: sig,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'sid': LanCodec.base64Url(sid),
    'from': from.toJson(),
    'nonce': LanCodec.base64Url(nonce),
    'caps': caps.toJson(),
    'mode': mode.wire,
    'pairingSalt': LanCodec.base64Url(pairingSalt),
    'sig': sig == null ? null : LanCodec.base64Url(sig!),
  };
}

class LanAuth extends LanJsonMessage {
  LanAuth({required Uint8List tag}) : tag = Uint8List.fromList(tag);

  final Uint8List tag;

  @override
  LanMessageType get type => LanMessageType.auth;

  factory LanAuth.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.auth);
    return LanAuth(
      tag: LanCodec.asBytes(json['tag'], 'tag', length: LanLimits.authTagBytes),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'tag': LanCodec.base64Url(tag),
  };
}

class LanAuthOk extends LanJsonMessage {
  LanAuthOk({required Uint8List tag}) : tag = Uint8List.fromList(tag);

  final Uint8List tag;

  @override
  LanMessageType get type => LanMessageType.authOk;

  factory LanAuthOk.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.authOk);
    return LanAuthOk(
      tag: LanCodec.asBytes(json['tag'], 'tag', length: LanLimits.authTagBytes),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'tag': LanCodec.base64Url(tag),
  };
}

class LanAccept extends LanJsonMessage {
  LanAccept({required Uint8List transferId, required List<int> fileIds})
    : transferId = Uint8List.fromList(transferId),
      fileIds = List<int>.unmodifiable(fileIds);

  final Uint8List transferId;
  final List<int> fileIds;

  @override
  LanMessageType get type => LanMessageType.accept;

  factory LanAccept.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.accept);
    final idsJson = LanCodec.asList(json['fileIds'], 'fileIds');
    final ids = idsJson
        .map((item) => LanCodec.asInt(item, 'fileIds[]'))
        .toList(growable: false);
    LanCodec.require(ids.isNotEmpty, 'At least one file must be accepted.');
    for (var i = 1; i < ids.length; i++) {
      LanCodec.require(
        ids[i] > ids[i - 1],
        'Accepted file ids must be unique and ascending.',
      );
    }
    return LanAccept(
      transferId: LanCodec.asBytes(
        json['transferId'],
        'transferId',
        length: LanLimits.transferIdBytes,
      ),
      fileIds: ids,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'transferId': LanCodec.base64Url(transferId),
    'fileIds': fileIds,
  };
}

class LanReject extends LanJsonMessage {
  const LanReject({required this.reason});

  final LanRejectReason reason;

  @override
  LanMessageType get type => LanMessageType.reject;

  factory LanReject.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.reject);
    return LanReject(
      reason: LanRejectReason.fromWire(
        LanCodec.asString(json['reason'], 'reason'),
      ),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'reason': reason.wire,
  };
}

class LanError extends LanJsonMessage {
  const LanError({
    required this.code,
    required this.message,
    required this.retryable,
  });

  final LanErrorCode code;
  final String message;
  final bool retryable;

  @override
  LanMessageType get type => LanMessageType.error;

  factory LanError.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.error);
    return LanError(
      code: LanErrorCode.fromWire(LanCodec.asString(json['code'], 'code')),
      message: LanCodec.asString(json['message'], 'message', maxBytes: 200),
      retryable: LanCodec.asBool(json['retryable'], 'retryable'),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'code': code.wire,
    'message': message,
    'retryable': retryable,
  };
}

class LanHashes extends LanMessage {
  LanHashes({
    required this.fileId,
    required this.fromChunk,
    required List<Uint8List> hashes,
  }) : hashes = List<Uint8List>.unmodifiable(hashes.map(Uint8List.fromList)) {
    LanCodec.require(
      fileId >= 0 && fileId <= 0xffff,
      'fileId is out of range.',
    );
    LanCodec.require(fromChunk >= 0, 'fromChunk must be non-negative.');
    LanCodec.require(
      this.hashes.isNotEmpty &&
          this.hashes.length <= LanLimits.maxHashesPerFrame,
      'Invalid hash count.',
    );
    for (final hash in this.hashes) {
      LanCodec.require(
        hash.length == LanLimits.hashBytes,
        'Each hash must be ${LanLimits.hashBytes} bytes.',
      );
    }
  }

  final int fileId;
  final int fromChunk;
  final List<Uint8List> hashes;

  @override
  LanMessageType get type => LanMessageType.hashes;

  @override
  Uint8List encodePayload() {
    final builder = BytesBuilder(copy: false);
    builder.add(_u16(fileId));
    builder.add(_u32(fromChunk));
    builder.add(_u32(hashes.length));
    for (final hash in hashes) {
      builder.add(hash);
    }
    return builder.takeBytes();
  }

  static LanHashes decode(Uint8List payload) {
    LanCodec.require(payload.length >= 10, 'HASHES frame is too short.');
    final fileId = _readU16(payload, 0);
    final fromChunk = _readU32(payload, 2);
    final count = _readU32(payload, 6);
    LanCodec.require(
      count > 0 && count <= LanLimits.maxHashesPerFrame,
      'Invalid hash count.',
    );
    final expected = 10 + count * LanLimits.hashBytes;
    LanCodec.require(
      payload.length == expected,
      'HASHES frame length does not match its count.',
    );
    final hashes = <Uint8List>[];
    for (var i = 0; i < count; i++) {
      final start = 10 + i * LanLimits.hashBytes;
      hashes.add(
        Uint8List.sublistView(payload, start, start + LanLimits.hashBytes),
      );
    }
    return LanHashes(fileId: fileId, fromChunk: fromChunk, hashes: hashes);
  }
}

class LanChunk extends LanMessage {
  LanChunk({
    required this.fileId,
    required this.chunkIndex,
    this.flags = 0,
    required Uint8List data,
  }) : data = Uint8List.fromList(data) {
    LanCodec.require(
      fileId >= 0 && fileId <= 0xffff,
      'fileId is out of range.',
    );
    LanCodec.require(chunkIndex >= 0, 'chunkIndex must be non-negative.');
    LanCodec.require(flags >= 0 && flags <= 0xff, 'flags is out of range.');
    LanCodec.require(
      this.data.isNotEmpty && this.data.length <= LanLimits.maxChunkSize,
      'Chunk data is empty or too large.',
    );
  }

  final int fileId;
  final int chunkIndex;
  final int flags;
  final Uint8List data;

  @override
  LanMessageType get type => LanMessageType.chunk;

  @override
  Uint8List encodePayload() {
    final builder = BytesBuilder(copy: false);
    builder.add(_u16(fileId));
    builder.add(_u32(chunkIndex));
    builder.addByte(flags);
    builder.add(data);
    return builder.takeBytes();
  }

  static LanChunk decode(Uint8List payload) {
    LanCodec.require(payload.length >= 8, 'CHUNK frame is too short.');
    final fileId = _readU16(payload, 0);
    final chunkIndex = _readU32(payload, 2);
    final flags = payload[6];
    final data = Uint8List.sublistView(payload, 7);
    return LanChunk(
      fileId: fileId,
      chunkIndex: chunkIndex,
      flags: flags,
      data: data,
    );
  }
}

class LanAck extends LanMessage {
  LanAck({required this.fileId, required this.base, required Uint8List bitmap})
    : bitmap = Uint8List.fromList(bitmap) {
    LanCodec.require(
      fileId >= 0 && fileId <= 0xffff,
      'fileId is out of range.',
    );
    LanCodec.require(base >= 0, 'base must be non-negative.');
    LanCodec.require(
      this.bitmap.isNotEmpty &&
          this.bitmap.length <= LanLimits.maxAckBitmapBytes,
      'ACK bitmap is empty or too large.',
    );
  }

  final int fileId;
  final int base;
  final Uint8List bitmap;

  @override
  LanMessageType get type => LanMessageType.ack;

  @override
  Uint8List encodePayload() {
    final builder = BytesBuilder(copy: false);
    builder.add(_u16(fileId));
    builder.add(_u32(base));
    builder.add(bitmap);
    return builder.takeBytes();
  }

  static LanAck decode(Uint8List payload) {
    LanCodec.require(payload.length >= 7, 'ACK frame is too short.');
    return LanAck(
      fileId: _readU16(payload, 0),
      base: _readU32(payload, 2),
      bitmap: Uint8List.sublistView(payload, 6),
    );
  }
}

class LanFileState extends LanMessage {
  LanFileState({
    required this.fileId,
    required this.base,
    required Uint8List bitmap,
  }) : bitmap = Uint8List.fromList(bitmap) {
    LanCodec.require(
      fileId >= 0 && fileId <= 0xffff,
      'fileId is out of range.',
    );
    LanCodec.require(base >= 0, 'base must be non-negative.');
    LanCodec.require(
      this.bitmap.isNotEmpty &&
          this.bitmap.length <= LanLimits.maxAckBitmapBytes,
      'FILE_STATE bitmap is empty or too large.',
    );
  }

  final int fileId;
  final int base;
  final Uint8List bitmap;

  @override
  LanMessageType get type => LanMessageType.fileState;

  @override
  Uint8List encodePayload() {
    final builder = BytesBuilder(copy: false);
    builder.add(_u16(fileId));
    builder.add(_u32(base));
    builder.add(bitmap);
    return builder.takeBytes();
  }

  static LanFileState decode(Uint8List payload) {
    LanCodec.require(payload.length >= 7, 'FILE_STATE frame is too short.');
    return LanFileState(
      fileId: _readU16(payload, 0),
      base: _readU32(payload, 2),
      bitmap: Uint8List.sublistView(payload, 6),
    );
  }
}

class LanFileEnd extends LanJsonMessage {
  const LanFileEnd({required this.fileId});

  final int fileId;

  @override
  LanMessageType get type => LanMessageType.fileEnd;

  factory LanFileEnd.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.fileEnd);
    return LanFileEnd(
      fileId: LanCodec.asInt(json['fileId'], 'fileId', max: 0xffff),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'fileId': fileId,
  };
}

class LanFileOk extends LanJsonMessage {
  LanFileOk({
    required this.fileId,
    required this.savedName,
    required this.bytes,
  });

  final int fileId;
  final String savedName;
  final int bytes;

  @override
  LanMessageType get type => LanMessageType.fileOk;

  factory LanFileOk.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.fileOk);
    final savedName = LanCodec.asString(
      json['savedName'],
      'savedName',
      maxBytes: LanLimits.maxFileNameBytes,
    );
    LanManifestValidator.validateFileName(savedName);
    return LanFileOk(
      fileId: LanCodec.asInt(json['fileId'], 'fileId', max: 0xffff),
      savedName: savedName,
      bytes: LanCodec.asInt(json['bytes'], 'bytes'),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'fileId': fileId,
    'savedName': savedName,
    'bytes': bytes,
  };
}

class LanComplete extends LanJsonMessage {
  LanComplete({
    required Uint8List transferId,
    required this.fileCount,
    required this.totalBytes,
    required Uint8List root,
  }) : transferId = Uint8List.fromList(transferId),
       root = Uint8List.fromList(root);

  final Uint8List transferId;
  final int fileCount;
  final int totalBytes;
  final Uint8List root;

  @override
  LanMessageType get type => LanMessageType.complete;

  factory LanComplete.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.complete);
    return LanComplete(
      transferId: LanCodec.asBytes(
        json['transferId'],
        'transferId',
        length: LanLimits.transferIdBytes,
      ),
      fileCount: LanCodec.asInt(
        json['fileCount'],
        'fileCount',
        max: LanLimits.maxFiles,
      ),
      totalBytes: LanCodec.asInt(json['totalBytes'], 'totalBytes'),
      root: LanCodec.asBytes(json['root'], 'root', length: LanLimits.hashBytes),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'transferId': LanCodec.base64Url(transferId),
    'fileCount': fileCount,
    'totalBytes': totalBytes,
    'root': LanCodec.base64Url(root),
  };
}

class LanCompleteAck extends LanJsonMessage {
  LanCompleteAck({required Uint8List transferId})
    : transferId = Uint8List.fromList(transferId);

  final Uint8List transferId;

  @override
  LanMessageType get type => LanMessageType.completeAck;

  factory LanCompleteAck.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.completeAck);
    return LanCompleteAck(
      transferId: LanCodec.asBytes(
        json['transferId'],
        'transferId',
        length: LanLimits.transferIdBytes,
      ),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'transferId': LanCodec.base64Url(transferId),
  };
}

class LanPause extends LanJsonMessage {
  LanPause({required Uint8List transferId})
    : transferId = Uint8List.fromList(transferId);

  final Uint8List transferId;

  @override
  LanMessageType get type => LanMessageType.pause;

  factory LanPause.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.pause);
    return LanPause(
      transferId: LanCodec.asBytes(
        json['transferId'],
        'transferId',
        length: LanLimits.transferIdBytes,
      ),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'transferId': LanCodec.base64Url(transferId),
  };
}

class LanResume extends LanJsonMessage {
  LanResume({required Uint8List transferId})
    : transferId = Uint8List.fromList(transferId);

  final Uint8List transferId;

  @override
  LanMessageType get type => LanMessageType.resume;

  factory LanResume.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.resume);
    return LanResume(
      transferId: LanCodec.asBytes(
        json['transferId'],
        'transferId',
        length: LanLimits.transferIdBytes,
      ),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'transferId': LanCodec.base64Url(transferId),
  };
}

class LanCancel extends LanJsonMessage {
  LanCancel({required Uint8List transferId, required this.keepPartial})
    : transferId = Uint8List.fromList(transferId);

  final Uint8List transferId;
  final bool keepPartial;

  @override
  LanMessageType get type => LanMessageType.cancel;

  factory LanCancel.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.cancel);
    return LanCancel(
      transferId: LanCodec.asBytes(
        json['transferId'],
        'transferId',
        length: LanLimits.transferIdBytes,
      ),
      keepPartial: LanCodec.asBool(json['keepPartial'], 'keepPartial'),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'transferId': LanCodec.base64Url(transferId),
    'keepPartial': keepPartial,
  };
}

class LanPing extends LanJsonMessage {
  const LanPing({required this.nonce});

  final int nonce;

  @override
  LanMessageType get type => LanMessageType.ping;

  factory LanPing.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.ping);
    return LanPing(
      nonce: LanCodec.asInt(json['nonce'], 'nonce', max: 0xffffffff),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'nonce': nonce,
  };
}

class LanPong extends LanJsonMessage {
  const LanPong({required this.nonce});

  final int nonce;

  @override
  LanMessageType get type => LanMessageType.pong;

  factory LanPong.fromJson(Map<String, Object?> json) {
    LanCodec.checkEnvelope(json, LanMessageType.pong);
    return LanPong(
      nonce: LanCodec.asInt(json['nonce'], 'nonce', max: 0xffffffff),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'v': LanLimits.protocolVersion,
    't': type.wire,
    'nonce': nonce,
  };
}

/// Encodes a message into a plaintext frame and decodes a plaintext frame back
/// into a typed message. The encrypted session wraps the payload in
/// `LanFrameCodec.encodeEncrypted`; the message shape is unchanged.
class LanMessageCodec {
  LanMessageCodec._();

  static Uint8List encode(LanMessage message) =>
      LanFrameCodec.encodePlain(message.type, message.encodePayload());

  static LanMessage decode(Uint8List frame) {
    final plain = LanFrameCodec.decodePlain(frame);
    return decodePayload(plain.type, plain.payload);
  }

  static LanMessage decodePayload(LanMessageType type, Uint8List payload) {
    switch (type) {
      case LanMessageType.hello:
        return LanHello.fromJson(_json(payload));
      case LanMessageType.helloAck:
        return LanHelloAck.fromJson(_json(payload));
      case LanMessageType.auth:
        return LanAuth.fromJson(_json(payload));
      case LanMessageType.authOk:
        return LanAuthOk.fromJson(_json(payload));
      case LanMessageType.offer:
        return LanOffer.fromJson(_json(payload));
      case LanMessageType.accept:
        return LanAccept.fromJson(_json(payload));
      case LanMessageType.reject:
        return LanReject.fromJson(_json(payload));
      case LanMessageType.error:
        return LanError.fromJson(_json(payload));
      case LanMessageType.hashes:
        return LanHashes.decode(payload);
      case LanMessageType.chunk:
        return LanChunk.decode(payload);
      case LanMessageType.ack:
        return LanAck.decode(payload);
      case LanMessageType.fileState:
        return LanFileState.decode(payload);
      case LanMessageType.fileEnd:
        return LanFileEnd.fromJson(_json(payload));
      case LanMessageType.fileOk:
        return LanFileOk.fromJson(_json(payload));
      case LanMessageType.complete:
        return LanComplete.fromJson(_json(payload));
      case LanMessageType.completeAck:
        return LanCompleteAck.fromJson(_json(payload));
      case LanMessageType.pause:
        return LanPause.fromJson(_json(payload));
      case LanMessageType.resume:
        return LanResume.fromJson(_json(payload));
      case LanMessageType.cancel:
        return LanCancel.fromJson(_json(payload));
      case LanMessageType.ping:
        return LanPing.fromJson(_json(payload));
      case LanMessageType.pong:
        return LanPong.fromJson(_json(payload));
    }
  }

  static Map<String, Object?> _json(Uint8List payload) {
    try {
      final decoded = jsonDecode(utf8.decode(payload));
      return LanCodec.asMap(decoded, 'payload');
    } on FormatException {
      LanCodec.fail('Message payload is not valid UTF-8 JSON.');
    }
  }
}

Uint8List _u16(int value) =>
    Uint8List.fromList([(value >> 8) & 0xff, value & 0xff]);

Uint8List _u32(int value) => Uint8List.fromList([
  (value >> 24) & 0xff,
  (value >> 16) & 0xff,
  (value >> 8) & 0xff,
  value & 0xff,
]);

int _readU16(Uint8List bytes, int offset) =>
    (bytes[offset] << 8) | bytes[offset + 1];

int _readU32(Uint8List bytes, int offset) =>
    (bytes[offset] << 24) |
    (bytes[offset + 1] << 16) |
    (bytes[offset + 2] << 8) |
    bytes[offset + 3];
