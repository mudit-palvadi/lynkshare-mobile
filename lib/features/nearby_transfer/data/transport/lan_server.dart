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
    required this.onCode,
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
  final void Function(String code)? onCode;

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
    void Function(String code)? onCode,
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
      onCode: onCode,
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
    final socket = await _firstSocket.future.timeout(
      const Duration(seconds: 30),
      onTimeout: () => throw LanProtocolException(
        LanErrorCode.timeout,
        'No sender connected to the LAN receiver.',
      ),
    );
    final channel = LanFrameChannel(LanTcpDuplex(socket));
    return LanHandshakeResponder.run(
      channel: channel,
      identity: identity,
      deviceName: deviceName,
      caps: caps,
      code: code,
      qrSecret: qrSecret,
      pinnedSenderIdentityKey: pinnedSenderIdentityKey,
      onCode: onCode,
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    _subscription = null;
    await server.close();
    if (_firstSocket.isCompleted && !_accepting) {
      _firstSocket.future.then((socket) => socket.destroy());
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
      );
    } catch (_) {
      await channel.close();
      rethrow;
    }
  }
}
