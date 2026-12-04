import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../crypto/lan_crypto.dart';
import '../protocol/lan_messages.dart';
import '../protocol/lan_protocol.dart';
import 'lan_secure_channel.dart';
import 'lan_transport.dart';

/// Runs the initiator half of `LYNK-LAN/1` over an already-connected channel.
class LanHandshakeInitiator {
  LanHandshakeInitiator._();

  static Future<LanSecureChannel> run({
    required LanFrameChannel channel,
    required LanIdentity identity,
    required String deviceName,
    required LanCapabilities caps,
    required LanPairingMode mode,
    String? code,
    Uint8List? qrSecret,
    Uint8List? pinnedReceiverIdentityKey,
    LanEphemeralKeyPair? ephemeralKeyPair,
    Uint8List? sid,
    Uint8List? nonce,
  }) async {
    final ephemeral = ephemeralKeyPair ?? await LanEphemeralKeyPair.generate();
    final sessionId = sid ?? _randomBytes(16);
    final clientNonce = nonce ?? _randomBytes(32);
    final hello = await LanHandshake.createHello(
      identity: identity,
      deviceName: deviceName,
      ephemeralKeyPair: ephemeral,
      sid: sessionId,
      nonce: clientNonce,
      caps: caps,
      mode: mode,
    );
    final iterator = StreamIterator<Uint8List>(channel.frames);
    try {
      channel.sendFrame(LanMessageCodec.encode(hello));
      final ack = await _next(iterator);
      if (ack is! LanHelloAck) {
        throw LanProtocolException(
          LanErrorCode.protocol,
          'Expected HELLO_ACK, got ${ack.type.wire}.',
        );
      }
      final keys = await LanHandshake.deriveInitiator(
        hello: hello,
        ack: ack,
        ephemeralKeyPair: ephemeral,
        pairingSecret: _pairingSecret(mode, code, qrSecret),
        pinnedReceiverIdentityKey: pinnedReceiverIdentityKey,
      );
      channel.sendFrame(
        LanMessageCodec.encode(LanAuth(tag: keys.senderAuthTag)),
      );
      final authOk = await _next(iterator);
      if (authOk is LanError) {
        throw LanProtocolException(authOk.code, authOk.message);
      }
      if (authOk is! LanAuthOk) {
        throw LanProtocolException(
          LanErrorCode.protocol,
          'Expected AUTH_OK, got ${authOk.type.wire}.',
        );
      }
      if (!keys.verifyReceiverTag(authOk.tag)) {
        throw LanProtocolException(
          LanErrorCode.auth,
          'The receiver AUTH_OK tag is invalid.',
        );
      }
      await iterator.cancel();
      return LanSecureChannel(
        channel: channel,
        cipher: keys.senderCipher(),
        peerId: ack.from.id,
      );
    } catch (_) {
      await iterator.cancel();
      await channel.close();
      rethrow;
    }
  }
}

/// Runs the responder half and exposes the code the user should read out.
class LanHandshakeResponder {
  LanHandshakeResponder._();

  static Future<LanSecureChannel> run({
    required LanFrameChannel channel,
    required LanIdentity identity,
    required String deviceName,
    required LanCapabilities caps,
    String? code,
    Uint8List? qrSecret,
    Uint8List? pinnedSenderIdentityKey,
    LanEphemeralKeyPair? ephemeralKeyPair,
    Uint8List? nonce,
    Uint8List? pairingSalt,
    void Function(String code)? onCode,
  }) async {
    final iterator = StreamIterator<Uint8List>(channel.frames);
    try {
      final hello = await _next(iterator);
      if (hello is! LanHello) {
        throw LanProtocolException(
          LanErrorCode.protocol,
          'Expected HELLO, got ${hello.type.wire}.',
        );
      }
      final mode = hello.mode;
      final effectiveCode = mode == LanPairingMode.code
          ? (code ?? _randomCode())
          : null;
      if (effectiveCode != null) onCode?.call(effectiveCode);

      final ephemeral =
          ephemeralKeyPair ?? await LanEphemeralKeyPair.generate();
      final receiverNonce = nonce ?? _randomBytes(32);
      final salt = pairingSalt ?? _randomBytes(LanLimits.pairingSaltBytes);
      final ack = await LanHandshake.createHelloAck(
        hello: hello,
        identity: identity,
        deviceName: deviceName,
        ephemeralKeyPair: ephemeral,
        nonce: receiverNonce,
        pairingSalt: salt,
        caps: caps,
        mode: mode,
        pinnedSenderIdentityKey: pinnedSenderIdentityKey,
      );
      channel.sendFrame(LanMessageCodec.encode(ack));

      final auth = await _next(iterator);
      if (auth is! LanAuth) {
        throw LanProtocolException(
          LanErrorCode.protocol,
          'Expected AUTH, got ${auth.type.wire}.',
        );
      }
      final keys = await LanHandshake.deriveResponder(
        hello: hello,
        ack: ack,
        ephemeralKeyPair: ephemeral,
        pairingSecret: _pairingSecret(mode, effectiveCode, qrSecret),
        pinnedSenderIdentityKey: pinnedSenderIdentityKey,
      );
      if (!keys.verifySenderTag(auth.tag)) {
        channel.sendFrame(
          LanMessageCodec.encode(
            const LanError(
              code: LanErrorCode.auth,
              message: 'The pairing code or identity is wrong.',
              retryable: false,
            ),
          ),
        );
        throw LanProtocolException(
          LanErrorCode.auth,
          'The sender AUTH tag is invalid.',
        );
      }
      channel.sendFrame(
        LanMessageCodec.encode(LanAuthOk(tag: keys.receiverAuthTag)),
      );
      await iterator.cancel();
      return LanSecureChannel(
        channel: channel,
        cipher: keys.receiverCipher(),
        peerId: hello.from.id,
      );
    } catch (_) {
      await iterator.cancel();
      await channel.close();
      rethrow;
    }
  }
}

List<int> _pairingSecret(
  LanPairingMode mode,
  String? code,
  Uint8List? qrSecret,
) {
  switch (mode) {
    case LanPairingMode.code:
      final value = code;
      if (value == null) {
        throw LanProtocolException(
          LanErrorCode.code,
          'A code is required for code pairing.',
        );
      }
      return utf8.encode(value);
    case LanPairingMode.qr:
      final value = qrSecret;
      if (value == null) {
        throw LanProtocolException(
          LanErrorCode.auth,
          'The QR pairing secret is missing.',
        );
      }
      return value;
    case LanPairingMode.trusted:
      return const [];
  }
}

Future<LanMessage> _next(StreamIterator<Uint8List> iterator) async {
  final hasNext = await iterator.moveNext().timeout(
    LanLimits.handshakeTimeout,
    onTimeout: () => throw LanProtocolException(
      LanErrorCode.timeout,
      'The LAN handshake timed out.',
    ),
  );
  if (!hasNext) {
    throw LanProtocolException(
      LanErrorCode.timeout,
      'The peer closed the LAN handshake.',
    );
  }
  try {
    return LanMessageCodec.decode(iterator.current);
  } on LanProtocolException {
    rethrow;
  }
}

Uint8List _randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

String _randomCode() =>
    Random.secure().nextInt(1000000).toString().padLeft(6, '0');
