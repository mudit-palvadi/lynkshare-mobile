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
    required this.pinnedSenderKeyFor,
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
  final Future<Uint8List?> Function(LanPeerInfo sender)? pinnedSenderKeyFor;
  final void Function(String code, LanPeerInfo sender)? onVerificationCode;

  final List<Socket> _pending = <Socket>[];
  Completer<Socket>? _waiter;
  StreamSubscription<Socket>? _subscription;
  bool _accepted = false;
  bool _accepting = false;
  bool _closed = false;

  static const int preferredDataPort = 53318;

  int get port => server.port;

  static Future<LanReceiverServer> start({
    required LanIdentity identity,
    required String deviceName,
    LanCapabilities caps = const LanCapabilities(),
    String? code,
    Uint8List? qrSecret,
    Uint8List? pinnedSenderIdentityKey,
    Future<Uint8List?> Function(LanPeerInfo sender)? pinnedSenderKeyFor,
    void Function(String code, LanPeerInfo sender)? onVerificationCode,
  }) async {
    LanCodec.asDeviceId(identity.id, 'identity.id');
    LanCodec.validateDeviceName(deviceName);
    ServerSocket server;
    try {
      // A stable data port keeps a manual address valid across a receiver
      // restart. Fall back to an ephemeral port if another process owns it.
      server = await ServerSocket.bind(
        InternetAddress.anyIPv4,
        preferredDataPort,
      );
    } on SocketException {
      server = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    }
    return LanReceiverServer._(
      server: server,
      identity: identity,
      deviceName: deviceName,
      caps: caps,
      code: code,
      qrSecret: qrSecret,
      pinnedSenderIdentityKey: pinnedSenderIdentityKey,
      pinnedSenderKeyFor: pinnedSenderKeyFor,
      onVerificationCode: onVerificationCode,
    );
  }

  Future<LanSecureChannel> accept() async {
    if (_accepted || _accepting) {
      throw LanProtocolException(
        LanErrorCode.busy,
        'This receiver already accepted a sender.',
      );
    }
    _accepting = true;
    try {
      // The receiver stays discoverable until a sender connects or the user
      // stops it. A failed handshake must not close the listener, so a
      // sender can retry with the matching code.
      final socket = await _nextSocket();
      final channel = LanFrameChannel(LanTcpDuplex(socket));
      final result = await LanHandshakeResponder.run(
        channel: channel,
        identity: identity,
        deviceName: deviceName,
        caps: caps,
        code: code,
        qrSecret: qrSecret,
        pinnedSenderIdentityKey: pinnedSenderIdentityKey,
        pinnedSenderKeyFor: pinnedSenderKeyFor,
        onVerificationCode: onVerificationCode,
      );
      _accepted = true;
      await _stopListener();
      return result;
    } finally {
      _accepting = false;
    }
  }

  Future<Socket> _nextSocket() {
    if (_pending.isNotEmpty) return Future<Socket>.value(_pending.removeAt(0));
    final waiter = Completer<Socket>();
    _waiter = waiter;
    return waiter.future;
  }

  Future<void> _stopListener() async {
    await _subscription?.cancel();
    _subscription = null;
    await server.close();
    for (final socket in _pending) {
      socket.destroy();
    }
    _pending.clear();
    final waiter = _waiter;
    _waiter = null;
    if (waiter != null && !waiter.isCompleted) {
      waiter.completeError(
        LanProtocolException(
          LanErrorCode.cancelled,
          'The LAN receiver was stopped.',
        ),
      );
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _stopListener();
  }

  void _onSocket(Socket socket) {
    if (_closed || _accepted) {
      socket.destroy();
      return;
    }
    final waiter = _waiter;
    if (waiter != null && !waiter.isCompleted) {
      _waiter = null;
      waiter.complete(socket);
      return;
    }
    _pending.add(socket);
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
