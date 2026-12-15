import 'dart:async';
import 'dart:typed_data';

import '../crypto/lan_crypto.dart';
import '../protocol/lan_frame.dart';
import '../protocol/lan_messages.dart';
import '../protocol/lan_protocol.dart';
import 'lan_transport.dart';

/// An authenticated, encrypted message stream after `AUTH_OK`.
class LanSecureChannel {
  LanSecureChannel({
    required this.channel,
    required this.cipher,
    this.peerId,
    this.peerName,
    Uint8List? peerKey,
  }) : peerKey = peerKey == null ? null : Uint8List.fromList(peerKey) {
    _subscription = channel.frames.listen(
      _onFrame,
      onError: (Object error, StackTrace stackTrace) {
        if (!_messages.isClosed) _messages.addError(error, stackTrace);
      },
      onDone: _markClosed,
    );
  }

  final LanFrameChannel channel;
  final LanFrameCipher cipher;

  /// The authenticated device id from HELLO/HELLO_ACK.
  final String? peerId;

  /// The authenticated device name from HELLO/HELLO_ACK.
  final String? peerName;

  /// The authenticated Ed25519 identity key from HELLO/HELLO_ACK.
  final Uint8List? peerKey;
  // Single-subscription so a message that arrives before the engine creates
  // its inbox (for example OFFER while the accept loop is finishing setup) is
  // buffered instead of dropped. Only one LanMessageInbox consumes a channel.
  final StreamController<LanMessage> _messages = StreamController<LanMessage>();
  final Completer<void> _closedCompleter = Completer<void>();
  StreamSubscription<Uint8List>? _subscription;
  Future<void> _receiveTail = Future<void>.value();
  Future<void> _sendTail = Future<void>.value();
  bool _closed = false;
  bool _closedNotified = false;

  Stream<LanMessage> get messages => _messages.stream;

  /// Completes when the peer closes the channel or [close] runs.
  Future<void> get closed => _closedCompleter.future;

  /// Whether [closed] has completed.
  bool get isClosed => _closedNotified;

  void _markClosed() {
    if (_closedNotified) return;
    _closedNotified = true;
    if (!_messages.isClosed) unawaited(_messages.close());
    if (!_closedCompleter.isCompleted) _closedCompleter.complete();
  }

  /// Sends in submission order, even when AES-GCM completes out of order.
  Future<void> send(LanMessage message) {
    final payload = message.encodePayload();
    final future = _sendTail.then((_) async {
      final frame = await cipher.encryptFrame(message.type, payload);
      channel.sendFrame(frame);
    });
    _sendTail = future.catchError((Object _) {});
    return future;
  }

  void _onFrame(Uint8List frame) {
    _receiveTail = _receiveTail.then((_) => _decrypt(frame)).catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      if (!_messages.isClosed) {
        _messages.addError(error, stackTrace);
      }
    });
  }

  Future<void> _decrypt(Uint8List frame) async {
    final encrypted = LanFrameCodec.decodeEncrypted(frame);
    final plaintext = await cipher.decryptFrame(encrypted);
    final message = LanMessageCodec.decodePayload(encrypted.type, plaintext);
    if (!_messages.isClosed) _messages.add(message);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    _subscription = null;
    _markClosed();
    await channel.close();
  }
}
