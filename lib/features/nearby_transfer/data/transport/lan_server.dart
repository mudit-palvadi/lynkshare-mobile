import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../crypto/lan_crypto.dart';
import '../protocol/lan_messages.dart';
import '../protocol/lan_protocol.dart';
import 'lan_handshake_session.dart';
import 'lan_secure_channel.dart';
import 'lan_transport.dart';

/// Binds the receiver's data port and accepts exactly one sender.
class LanReceiverServer {
  LanReceiverServer._({
    required this.server,
    required this.identity,
    required this.deviceName,
    required this.caps,
    required this.code,
    required this.qrSecret,
    required this.pinnedSenderIdentityKey,
    required this.onVerificationCode,
  }) {
    _subscription = server.listen(_onSocket);
  }

  final ServerSocket server;
  final LanIdentity identity;
  final String deviceName;
  final LanCapabilities caps;
  final String? code;
  final Uint8List? qrSecret;
  final Uint8List? pinnedSenderIdentityKey;
  final void Function(String code, LanPeerInfo sender)? onVerificationCode;

  final Completer<Socket> _firstSocket = Completer<Socket>();
  StreamSubscription<Socket>? _subscription;
  bool _accepted = false;
  bool _accepting = false;
  bool _closed = false;

  int get port => server.port;

  static Future<LanReceiverServer> start({
    required LanIdentity identity,
    required String deviceName,
    LanCapabilities caps = const LanCapabilities(),
    String? code,
    Uint8List? qrSecret,
    Uint8List? pinnedSenderIdentityKey,
    void Function(String code, LanPeerInfo sender)? onVerificationCode,
  }) async {
    LanCodec.asDeviceId(identity.id, 'identity.id');
    LanCodec.validateDeviceName(deviceName);
    final server = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    return LanReceiverServer._(
      server: server,
      identity: identity,
      deviceName: deviceName,
      caps: caps,
      code: code,
      qrSecret: qrSecret,
      pinnedSenderIdentityKey: pinnedSenderIdentityKey,
      onVerificationCode: onVerificationCode,
    );
  }

  Future<LanSecureChannel> accept() async {
    if (_accepting) {
      throw LanProtocolException(
        LanErrorCode.busy,
        'This receiver already accepted a sender.',
      );
    }
    _accepting = true;
    // The receiver stays discoverable until a sender connects or the user
    // stops it, so there is no idle timeout here.
    final socket = await _firstSocket.future;
    final channel = LanFrameChannel(LanTcpDuplex(socket));
    return LanHandshakeResponder.run(
      channel: channel,
      identity: identity,
      deviceName: deviceName,
      caps: caps,
      code: code,
      qrSecret: qrSecret,
      pinnedSenderIdentityKey: pinnedSenderIdentityKey,
      onVerificationCode: onVerificationCode,
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    _subscription = null;
    await server.close();
    if (_firstSocket.isCompleted) {
      _firstSocket.future.then((socket) => socket.destroy());
    } else if (_accepting) {
      _firstSocket.completeError(
        LanProtocolException(
          LanErrorCode.cancelled,
          'The LAN receiver was stopped.',
        ),
      );
    }
  }

  void _onSocket(Socket socket) {
    if (_closed || _accepted) {
      socket.destroy();
      return;
    }
    _accepted = true;
    if (!_firstSocket.isCompleted) _firstSocket.complete(socket);
    unawaited(server.close());
  }
}

class LanSenderConnector {
  LanSenderConnector._();

  static Future<LanSecureChannel> connect({
    required String host,
    required int port,
    required LanIdentity identity,
    required String deviceName,
    required LanPairingMode mode,
    LanCapabilities caps = const LanCapabilities(),
    String? code,
    Uint8List? qrSecret,
    Uint8List? pinnedReceiverIdentityKey,
    Future<bool> Function(String code, LanPeerInfo receiver)? confirmCode,
  }) async {
    final socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 5),
    );
    final channel = LanFrameChannel(LanTcpDuplex(socket));
    try {
      return await LanHandshakeInitiator.run(
        channel: channel,
        identity: identity,
        deviceName: deviceName,
        caps: caps,
        mode: mode,
        code: code,
        qrSecret: qrSecret,
        pinnedReceiverIdentityKey: pinnedReceiverIdentityKey,
        confirmCode: confirmCode,
      );
    } catch (_) {
      await channel.close();
      rethrow;
    }
  }
}
