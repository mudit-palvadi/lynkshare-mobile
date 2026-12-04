import 'dart:convert';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/crypto/lan_crypto.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_frame.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_messages.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(int length, [int seed = 1]) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) & 0xff));

Uint8List code(String value) => Uint8List.fromList(utf8.encode(value));

String hex(List<int> value) =>
    value.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Future<LanIdentity> newIdentity(int seed) =>
    LanIdentity.fromSeed(bytes(32, seed));

Future<LanEphemeralKeyPair> newEphemeral(int seed) =>
    LanEphemeralKeyPair.fromSeed(bytes(32, seed));

class HandshakeFixture {
  HandshakeFixture({
    required this.sender,
    required this.receiver,
    required this.senderEphemeral,
    required this.receiverEphemeral,
    required this.hello,
    required this.ack,
  });

  final LanIdentity sender;
  final LanIdentity receiver;
  final LanEphemeralKeyPair senderEphemeral;
  final LanEphemeralKeyPair receiverEphemeral;
  final LanHello hello;
  final LanHelloAck ack;
}

Future<HandshakeFixture> handshake({
  LanPairingMode mode = LanPairingMode.code,
  Uint8List? pinnedSenderKey,
  Uint8List? pinnedReceiverKey,
  Uint8List? sid,
  Uint8List? senderNonce,
  Uint8List? receiverNonce,
}) async {
  final sender = await newIdentity(1);
  final receiver = await newIdentity(2);
  final senderEphemeral = await newEphemeral(3);
  final receiverEphemeral = await newEphemeral(4);
  final hello = await LanHandshake.createHello(
    identity: sender,
    deviceName: 'Pixel Sender',
    ephemeralKeyPair: senderEphemeral,
    sid: sid ?? bytes(16, 5),
    nonce: senderNonce ?? bytes(32, 6),
    caps: const LanCapabilities(),
    mode: mode,
  );
  final ack = await LanHandshake.createHelloAck(
    hello: hello,
    identity: receiver,
    deviceName: 'Pixel Receiver',
    ephemeralKeyPair: receiverEphemeral,
    nonce: receiverNonce ?? bytes(32, 7),
    pairingSalt: bytes(16, 8),
    caps: const LanCapabilities(),
    mode: mode,
    pinnedSenderIdentityKey: pinnedSenderKey,
  );
  return HandshakeFixture(
    sender: sender,
    receiver: receiver,
    senderEphemeral: senderEphemeral,
    receiverEphemeral: receiverEphemeral,
    hello: hello,
    ack: ack,
  );
}

void main() {
  group('LanIdentity', () {
    test('derives a stable device id and verifies signatures', () async {
      final identity = await newIdentity(1);
      final message = utf8.encode('hello');
      final signature = await identity.sign(message);

      expect(identity.id, hasLength(32));
      expect(
        await LanIdentity.verify(identity.publicKey, message, signature),
        isTrue,
      );
      expect(
        await LanIdentity.verify(
          identity.publicKey,
          utf8.encode('hell0'),
          signature,
        ),
        isFalse,
      );

      final restored = await LanIdentity.fromJson(identity.toJson());
      expect(restored.id, identity.id);
      expect(restored.publicKey, identity.publicKey);
    });
  });

  group('LanHandshake', () {
    test('derives the same keys on both sides in code mode', () async {
      final fixture = await handshake();
      final initiator = await LanHandshake.deriveInitiator(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.senderEphemeral,
        pairingSecret: code('123456'),
      );
      final responder = await LanHandshake.deriveResponder(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.receiverEphemeral,
        pairingSecret: code('123456'),
      );

      expect(initiator.s2rKey, responder.s2rKey);
      expect(initiator.r2sKey, responder.r2sKey);
      expect(initiator.authKey, responder.authKey);
      expect(initiator.transcriptHash, responder.transcriptHash);
      expect(responder.verifySenderTag(initiator.senderAuthTag), isTrue);
      expect(initiator.verifyReceiverTag(responder.receiverAuthTag), isTrue);
    });

    test('matches the independent code-mode key vector', () async {
      final fixture = await handshake();
      final keys = await LanHandshake.deriveInitiator(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.senderEphemeral,
        pairingSecret: code('123456'),
      );

      // Generated with an independent X25519/HKDF-SHA256 implementation from
      // the same transcript in docs/LAN_PROTOCOL.md. A change here is a
      // protocol change and needs the spec and both clients updated together.
      expect(
        hex(keys.transcriptHash),
        'b490102ada6583c3947f718b69dec0b7cf454ea36334da70cdd90df2376012ca',
      );
      expect(
        hex(keys.s2rKey),
        '9cc90a05842403dd7b1acfc835ba1ebe10f22569d96eebf5a46e7352bb863b88',
      );
      expect(
        hex(keys.r2sKey),
        '8d0afa71f4d8732bee8ab2cff4e162d1f4fe716a3f2269a6f4adbe8be3b71827',
      );
      expect(
        hex(keys.authKey),
        '41b89c8e3ed65e77595f74dbfaf6488c80584a4b99201378746ad8ed2e31af80',
      );
      expect(
        hex(keys.senderAuthTag),
        '4d5d74866a59dae8be36e22a0a7ceed2baf7732c6d2fe66313c72e987358845d',
      );
      expect(
        hex(keys.receiverAuthTag),
        'a87c192db3cef2efc5a6487c57e310501b6871632b10573ef5839a3dec2dbc5f',
      );
    });

    test('rejects a wrong code', () async {
      final fixture = await handshake();
      final initiator = await LanHandshake.deriveInitiator(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.senderEphemeral,
        pairingSecret: code('123456'),
      );
      final responder = await LanHandshake.deriveResponder(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.receiverEphemeral,
        pairingSecret: code('654321'),
      );

      expect(responder.verifySenderTag(initiator.senderAuthTag), isFalse);
      expect(initiator.verifyReceiverTag(responder.receiverAuthTag), isFalse);
    });

    test('binds the transcript to the session id and nonces', () async {
      final first = await handshake();
      final second = await handshake(sid: bytes(16, 99));

      final firstInitiator = await LanHandshake.deriveInitiator(
        hello: first.hello,
        ack: first.ack,
        ephemeralKeyPair: first.senderEphemeral,
        pairingSecret: code('123456'),
      );
      final secondInitiator = await LanHandshake.deriveInitiator(
        hello: second.hello,
        ack: second.ack,
        ephemeralKeyPair: second.senderEphemeral,
        pairingSecret: code('123456'),
      );

      expect(firstInitiator.s2rKey, isNot(secondInitiator.s2rKey));
      expect(
        firstInitiator.transcriptHash,
        isNot(secondInitiator.transcriptHash),
      );
    });

    test('trusted mode verifies pinned identities', () async {
      final sender = await newIdentity(1);
      final receiver = await newIdentity(2);
      final fixture = await handshake(
        mode: LanPairingMode.trusted,
        pinnedSenderKey: sender.publicKey,
      );
      final initiator = await LanHandshake.deriveInitiator(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.senderEphemeral,
        pairingSecret: const [],
        pinnedReceiverIdentityKey: receiver.publicKey,
      );
      final responder = await LanHandshake.deriveResponder(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.receiverEphemeral,
        pairingSecret: const [],
        pinnedSenderIdentityKey: sender.publicKey,
      );

      expect(initiator.s2rKey, responder.s2rKey);
    });

    test('trusted mode rejects a changed identity key', () async {
      final sender = await newIdentity(1);
      final fixture = await handshake(
        mode: LanPairingMode.trusted,
        pinnedSenderKey: sender.publicKey,
      );

      expect(
        () => LanHandshake.deriveInitiator(
          hello: fixture.hello,
          ack: fixture.ack,
          ephemeralKeyPair: fixture.senderEphemeral,
          pairingSecret: const [],
          pinnedReceiverIdentityKey: bytes(32, 99),
        ),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.identityChanged,
          ),
        ),
      );
      expect(
        () => LanHandshake.deriveResponder(
          hello: fixture.hello,
          ack: fixture.ack,
          ephemeralKeyPair: fixture.receiverEphemeral,
          pairingSecret: const [],
          pinnedSenderIdentityKey: bytes(32, 98),
        ),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.identityChanged,
          ),
        ),
      );
    });

    test('validates the pairing secret length for each mode', () async {
      final fixture = await handshake();

      expect(
        () => LanHandshake.deriveInitiator(
          hello: fixture.hello,
          ack: fixture.ack,
          ephemeralKeyPair: fixture.senderEphemeral,
          pairingSecret: code('12345'),
        ),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.code,
          ),
        ),
      );
    });

    test('rejects a downgraded HELLO_ACK mode', () async {
      final fixture = await handshake();
      final downgraded = LanHelloAck(
        sid: fixture.hello.sid,
        from: fixture.ack.from,
        nonce: fixture.ack.nonce,
        caps: fixture.ack.caps,
        mode: LanPairingMode.qr,
        pairingSalt: fixture.ack.pairingSalt,
      );

      expect(
        () => LanHandshake.deriveInitiator(
          hello: fixture.hello,
          ack: downgraded,
          ephemeralKeyPair: fixture.senderEphemeral,
          pairingSecret: code('123456'),
        ),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.auth,
          ),
        ),
      );
    });

    test('trusted mode requires a pinned key', () async {
      final sender = await newIdentity(1);
      final fixture = await handshake(
        mode: LanPairingMode.trusted,
        pinnedSenderKey: sender.publicKey,
      );

      expect(
        () => LanHandshake.deriveInitiator(
          hello: fixture.hello,
          ack: fixture.ack,
          ephemeralKeyPair: fixture.senderEphemeral,
          pairingSecret: const [],
        ),
        throwsA(isA<LanProtocolException>()),
      );
    });
  });

  group('LanFrameCipher', () {
    test('encrypts and decrypts a frame in both directions', () async {
      final fixture = await handshake();
      final initiator = await LanHandshake.deriveInitiator(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.senderEphemeral,
        pairingSecret: code('123456'),
      );
      final responder = await LanHandshake.deriveResponder(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.receiverEphemeral,
        pairingSecret: code('123456'),
      );
      final sender = initiator.senderCipher();
      final receiver = responder.receiverCipher();

      final frame = await sender.encryptFrame(
        LanMessageType.ping,
        utf8.encode('hello'),
      );
      final decoded = LanFrameCodec.decodeEncrypted(frame);
      final plaintext = await receiver.decryptFrame(decoded);

      expect(utf8.decode(plaintext), 'hello');
      expect(decoded.counter, 0);

      final reply = await receiver.encryptFrame(
        LanMessageType.pong,
        utf8.encode('world'),
      );
      final replyDecoded = LanFrameCodec.decodeEncrypted(reply);
      final replyPlaintext = await sender.decryptFrame(replyDecoded);

      expect(utf8.decode(replyPlaintext), 'world');
    });

    test('rejects a tampered tag', () async {
      final fixture = await handshake();
      final initiator = await LanHandshake.deriveInitiator(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.senderEphemeral,
        pairingSecret: code('123456'),
      );
      final responder = await LanHandshake.deriveResponder(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.receiverEphemeral,
        pairingSecret: code('123456'),
      );
      final frame = await initiator.senderCipher().encryptFrame(
        LanMessageType.ping,
        utf8.encode('hello'),
      );
      final decoded = LanFrameCodec.decodeEncrypted(frame);
      final tampered = Uint8List.fromList(decoded.ciphertext);
      tampered[tampered.length - 1] ^= 0x01;
      final tamperedFrame = LanEncryptedFrame(
        type: decoded.type,
        counter: decoded.counter,
        ciphertext: tampered,
      );

      expect(
        () => responder.receiverCipher().decryptFrame(tamperedFrame),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.crypto,
          ),
        ),
      );
    });

    test('rejects a replayed frame', () async {
      final fixture = await handshake();
      final initiator = await LanHandshake.deriveInitiator(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.senderEphemeral,
        pairingSecret: code('123456'),
      );
      final responder = await LanHandshake.deriveResponder(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.receiverEphemeral,
        pairingSecret: code('123456'),
      );
      final receiver = responder.receiverCipher();
      final frame = await initiator.senderCipher().encryptFrame(
        LanMessageType.ping,
        utf8.encode('hello'),
      );
      final decoded = LanFrameCodec.decodeEncrypted(frame);

      await receiver.decryptFrame(decoded);
      expect(
        () => receiver.decryptFrame(decoded),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.crypto,
          ),
        ),
      );
    });

    test('rejects a frame type change', () async {
      final fixture = await handshake();
      final initiator = await LanHandshake.deriveInitiator(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.senderEphemeral,
        pairingSecret: code('123456'),
      );
      final responder = await LanHandshake.deriveResponder(
        hello: fixture.hello,
        ack: fixture.ack,
        ephemeralKeyPair: fixture.receiverEphemeral,
        pairingSecret: code('123456'),
      );
      final frame = await initiator.senderCipher().encryptFrame(
        LanMessageType.ping,
        utf8.encode('hello'),
      );
      final decoded = LanFrameCodec.decodeEncrypted(frame);
      final changedType = LanEncryptedFrame(
        type: LanMessageType.pong,
        counter: decoded.counter,
        ciphertext: decoded.ciphertext,
      );

      expect(
        () => responder.receiverCipher().decryptFrame(changedType),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.crypto,
          ),
        ),
      );
    });
  });
}
