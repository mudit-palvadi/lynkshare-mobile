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
    Future<bool> Function(String code, LanPeerInfo receiver)? confirmCode,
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
      if (ack is LanError) {
        throw LanProtocolException(
          ack.code,
          ack.message,
          retryable: ack.retryable,
        );
      }
      if (ack is! LanHelloAck) {
        throw LanProtocolException(
          LanErrorCode.protocol,
          'Expected HELLO_ACK, got ${ack.type.wire}.',
        );
      }
      final derivedCode = LanHandshake.verificationCode(hello: hello, ack: ack);
      if (mode == LanPairingMode.code) {
        if (code == null && confirmCode == null) {
          throw LanProtocolException(
            LanErrorCode.auth,
            'Code confirmation is required for a code pairing.',
          );
        }
        if (code == null && confirmCode != null) {
          final confirmed = await confirmCode(derivedCode, ack.from);
          if (!confirmed) {
            throw LanProtocolException(
              LanErrorCode.auth,
              'The pairing code was not confirmed.',
            );
          }
        }
      }
      final keys = await LanHandshake.deriveInitiator(
        hello: hello,
        ack: ack,
        ephemeralKeyPair: ephemeral,
        pairingSecret: _pairingSecret(
          mode,
          code ?? (mode == LanPairingMode.code ? derivedCode : null),
          qrSecret,
        ),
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
        peerName: ack.from.name,
        peerKey: ack.from.ik,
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
    Future<Uint8List?> Function(LanPeerInfo sender)? pinnedSenderKeyFor,
    LanEphemeralKeyPair? ephemeralKeyPair,
    Uint8List? nonce,
    Uint8List? pairingSalt,
    void Function(String code, LanPeerInfo sender)? onVerificationCode,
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
      Uint8List? resolvedSenderKey = pinnedSenderIdentityKey;
      if (mode == LanPairingMode.trusted) {
        resolvedSenderKey ??= await pinnedSenderKeyFor?.call(hello.from);
        if (resolvedSenderKey == null) {
          channel.sendFrame(
            LanMessageCodec.encode(
              const LanError(
                code: LanErrorCode.trustRequired,
                message: 'This sender is not trusted on this receiver.',
                retryable: true,
              ),
            ),
          );
          throw LanProtocolException(
            LanErrorCode.trustRequired,
            'The sender is not pinned on this receiver.',
          );
        }
        if (!_bytesEqual(hello.from.ik, resolvedSenderKey)) {
          channel.sendFrame(
            LanMessageCodec.encode(
              const LanError(
                code: LanErrorCode.identityChanged,
                message: 'The sender identity key changed.',
                retryable: false,
              ),
            ),
          );
          throw LanProtocolException(
            LanErrorCode.identityChanged,
            'The sender identity key changed.',
          );
        }
      }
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
        pinnedSenderIdentityKey: resolvedSenderKey,
      );
      channel.sendFrame(LanMessageCodec.encode(ack));

      final derivedCode = LanHandshake.verificationCode(hello: hello, ack: ack);
      final effectiveCode = mode == LanPairingMode.code
          ? (code ?? derivedCode)
          : null;
      if (mode == LanPairingMode.code) {
        onVerificationCode?.call(derivedCode, hello.from);
      }

      // The users compare the matching code out of band before the sender
      // sends AUTH, so this wait must be longer than a normal message wait.
      final auth = await _next(iterator, timeout: LanLimits.pairingWindow);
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
        pinnedSenderIdentityKey: resolvedSenderKey,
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
        peerName: hello.from.name,
        peerKey: hello.from.ik,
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

Future<LanMessage> _next(
  StreamIterator<Uint8List> iterator, {
  Duration timeout = LanLimits.handshakeTimeout,
}) async {
  final hasNext = await iterator.moveNext().timeout(
    timeout,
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

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var index = 0; index < a.length; index++) {
    difference |= a[index] ^ b[index];
  }
  return difference == 0;
}

Uint8List _randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}
