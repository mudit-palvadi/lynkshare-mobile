import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../protocol/lan_protocol.dart';

/// A bidirectional byte stream. TCP is the production implementation; tests
/// can supply an in-memory pair.
abstract class LanDuplex {
  Stream<Uint8List> get chunks;

  void add(List<int> bytes);

  Future<void> close();
}

class LanTcpDuplex implements LanDuplex {
  LanTcpDuplex(this._socket);

  final Socket _socket;

  @override
  Stream<Uint8List> get chunks => _socket;

  @override
  void add(List<int> bytes) => _socket.add(bytes);

  @override
  Future<void> close() async {
    await _socket.close();
    _socket.destroy();
  }
}

/// Splits a byte stream into `LYNK-LAN/1` length-prefixed frames and writes
/// the inverse. It does not interpret the frame payload.
class LanFrameChannel {
  LanFrameChannel(this.duplex) {
    _subscription = duplex.chunks.listen(
      _onChunk,
      onError: _onError,
      onDone: _onDone,
    );
  }

  final LanDuplex duplex;
  final StreamController<Uint8List> _frames =
      StreamController<Uint8List>.broadcast();
  final List<int> _buffer = [];
  StreamSubscription<Uint8List>? _subscription;
  bool _closed = false;

  Stream<Uint8List> get frames => _frames.stream;

  void sendFrame(List<int> frame) {
    if (_closed) {
      throw StateError('The LAN frame channel is closed.');
    }
    duplex.add(frame);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    _subscription = null;
    if (!_frames.isClosed) await _frames.close();
    await duplex.close();
  }

  void _onChunk(Uint8List chunk) {
    if (_closed) return;
    _buffer.addAll(chunk);
    while (_buffer.length >= 4) {
      final length =
          (_buffer[0] << 24) |
          (_buffer[1] << 16) |
          (_buffer[2] << 8) |
          _buffer[3];
      if (length > LanLimits.maxFrameLength) {
        _fail(
          LanProtocolException(
            LanErrorCode.frameTooLarge,
            'A LAN frame exceeded the protocol limit.',
          ),
        );
        return;
      }
      if (_buffer.length < 4 + length) return;
      final frame = Uint8List.fromList(_buffer.sublist(0, 4 + length));
      _buffer.removeRange(0, 4 + length);
      if (!_frames.isClosed) _frames.add(frame);
    }
  }

  void _onError(Object error, StackTrace stackTrace) {
    if (!_frames.isClosed) _frames.addError(error, stackTrace);
    unawaited(close());
  }

  void _onDone() {
    if (!_frames.isClosed) _frames.close();
  }

  void _fail(LanProtocolException error) {
    if (!_frames.isClosed) {
      _frames.addError(error);
    }
    unawaited(close());
  }
}
