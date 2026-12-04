import 'dart:io';

import 'package:flutter/services.dart';

import '../protocol/lan_protocol.dart';

abstract class LanFileSource {
  String get name;

  String get mime;

  int get length;

  Future<Uint8List> readAt(int offset, int length);

  Future<void> close();
}

/// A real file path, used by tests and by non-SAF sources.
class LanDartFileSource implements LanFileSource {
  LanDartFileSource._(this._handle, this.name, this.length);

  final RandomAccessFile _handle;
  @override
  final String name;
  @override
  String get mime => 'application/octet-stream';
  @override
  final int length;

  static Future<LanDartFileSource> open(File file) async {
    final handle = await file.open(mode: FileMode.read);
    final length = await handle.length();
    return LanDartFileSource._(handle, file.uri.pathSegments.last, length);
  }

  @override
  Future<Uint8List> readAt(int offset, int length) async {
    LanCodec.require(
      offset >= 0 && length >= 0,
      'Read offset and length must be non-negative.',
    );
    LanCodec.require(
      offset + length <= this.length,
      'Read is outside the file.',
      code: LanErrorCode.io,
    );
    if (length == 0) return Uint8List(0);
    await _handle.setPosition(offset);
    final bytes = await _handle.read(length);
    LanCodec.require(
      bytes.length == length,
      'The file ended before the requested range.',
      code: LanErrorCode.io,
    );
    return bytes;
  }

  @override
  Future<void> close() => _handle.close();
}

class LanSafFile {
  const LanSafFile({
    required this.uri,
    required this.name,
    required this.size,
    required this.mime,
  });

  final String uri;
  final String name;
  final int size;
  final String mime;
}

/// The native Android picker and seekable reader.
abstract class LanSafPicker {
  Future<List<LanSafFile>> pickFiles();

  Future<Uint8List> readAt(String uri, int offset, int length);
}

class MethodChannelLanSafPicker implements LanSafPicker {
  MethodChannelLanSafPicker({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'lynk/lan';

  final MethodChannel _channel;

  @override
  Future<List<LanSafFile>> pickFiles() async {
    final result = await _channel.invokeMethod<List<Object?>>('pickFiles');
    if (result == null) return const [];
    return [
      for (final item in result)
        _fileFromMap(LanCodec.asMap(item, 'picked file')),
    ];
  }

  @override
  Future<Uint8List> readAt(String uri, int offset, int length) async {
    final result = await _channel.invokeMethod<Uint8List>('readAt', {
      'uri': uri,
      'offset': offset,
      'length': length,
    });
    if (result == null) {
      throw LanProtocolException(
        LanErrorCode.io,
        'The SAF reader returned no bytes.',
      );
    }
    return result;
  }

  static LanSafFile _fileFromMap(Map<String, Object?> json) {
    final uri = LanCodec.asString(json['uri'], 'uri', maxBytes: 2048);
    final name = LanCodec.asString(
      json['name'],
      'name',
      maxBytes: LanLimits.maxFileNameBytes,
    );
    final size = LanCodec.asInt(json['size'], 'size');
    final mime = LanCodec.asString(
      json['mime'],
      'mime',
      maxBytes: LanLimits.maxMimeTypeBytes,
    );
    LanCodec.require(uri.isNotEmpty, 'Picked file URI is empty.');
    LanCodec.require(name.isNotEmpty, 'Picked file name is empty.');
    return LanSafFile(uri: uri, name: name, size: size, mime: mime);
  }
}

class LanSafFileSource implements LanFileSource {
  LanSafFileSource({required this.file, required this.picker});

  final LanSafFile file;
  final LanSafPicker picker;

  @override
  String get name => file.name;

  @override
  String get mime => file.mime;

  @override
  int get length => file.size;

  @override
  Future<Uint8List> readAt(int offset, int length) async {
    LanCodec.require(
      offset >= 0 && length >= 0 && offset + length <= file.size,
      'Read is outside the SAF file.',
      code: LanErrorCode.io,
    );
    if (length == 0) return Uint8List(0);
    final bytes = await picker.readAt(file.uri, offset, length);
    LanCodec.require(
      bytes.length == length,
      'The SAF file ended before the requested range.',
      code: LanErrorCode.io,
    );
    return bytes;
  }

  @override
  Future<void> close() async {}
}
