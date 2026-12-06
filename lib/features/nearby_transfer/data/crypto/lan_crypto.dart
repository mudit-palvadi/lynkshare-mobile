import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

import '../protocol/lan_frame.dart';
import '../protocol/lan_manifest.dart';
import '../protocol/lan_messages.dart';
import '../protocol/lan_protocol.dart';

/// A persistent Ed25519 identity for one install.
///
/// The seed is the only secret. The device id is a short, stable fingerprint
/// of the public key, so a peer can pin it and detect a changed identity.
class LanIdentity {
  LanIdentity._(this._keyPair, this._seed, this.publicKey, this.id);

  final SimpleKeyPair _keyPair;
  final Uint8List _seed;
  final Uint8List publicKey;
  final String id;

  static Future<LanIdentity> generate() async {
    final random = Random.secure();
    final seed = Uint8List.fromList(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
    return fromSeed(seed);
  }

  static Future<LanIdentity> fromSeed(List<int> seed) async {
    LanCodec.require(seed.length == 32, 'Identity seed must be 32 bytes.');
    final keyPair = await Ed25519().newKeyPairFromSeed(seed);
    final publicKey = await keyPair.extractPublicKey();
    final bytes = Uint8List.fromList(publicKey.bytes);
    final id = LanCodec.hex(LanHasher.sha256(bytes).sublist(0, 16));
    return LanIdentity._(keyPair, Uint8List.fromList(seed), bytes, id);
  }

  Future<Uint8List> sign(List<int> message) async {
    final signature = await Ed25519().sign(message, keyPair: _keyPair);
    return Uint8List.fromList(signature.bytes);
  }

  Future<List<int>> privateKeyBytes() async => Uint8List.fromList(_seed);

  static Future<bool> verify(
    List<int> publicKey,
    List<int> message,
    List<int> signature,
  ) async {
    if (publicKey.length != LanLimits.keyBytes ||
        signature.length != LanLimits.signatureBytes) {
      return false;
    }
    try {
      return await Ed25519().verify(
        message,
        signature: Signature(
          signature,
          publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
        ),
      );
    } catch (_) {
      return false;
    }
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'seed': LanCodec.base64Url(_seed),
  };

  static Future<LanIdentity> fromJson(Map<String, Object?> json) async {
    final seed = LanCodec.base64UrlBytes(
      LanCodec.asString(json['seed'], 'seed'),
    );
    final identity = await fromSeed(seed);
    final expectedId = LanCodec.asDeviceId(json['id'], 'id');
    LanCodec.require(
      identity.id == expectedId,
      'Stored identity id does not match its key.',
      code: LanErrorCode.identityChanged,
    );
    return identity;
  }
}

/// An ephemeral X25519 key pair for one session.
class LanEphemeralKeyPair {
  LanEphemeralKeyPair._(this.keyPair, this.publicKey);

  final SimpleKeyPair keyPair;
  final Uint8List publicKey;

  static Future<LanEphemeralKeyPair> generate() async {
    final random = Random.secure();
    final seed = Uint8List.fromList(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
    return fromSeed(seed);
  }

  static Future<LanEphemeralKeyPair> fromSeed(List<int> seed) async {
    LanCodec.require(seed.length == 32, 'Ephemeral seed must be 32 bytes.');
    final keyPair = await X25519().newKeyPairFromSeed(seed);
    final publicKey = await keyPair.extractPublicKey();
    return LanEphemeralKeyPair._(keyPair, Uint8List.fromList(publicKey.bytes));
  }
}

/// The keys and confirmation tags produced by one handshake.
class LanHandshakeKeys {
  LanHandshakeKeys._({
    required Uint8List s2rKey,
    required Uint8List r2sKey,
    required Uint8List authKey,
    required Uint8List transcriptHash,
    required Uint8List senderAuthTag,
    required Uint8List receiverAuthTag,
    required Uint8List senderNoncePrefix,
    required Uint8List receiverNoncePrefix,
  }) : s2rKey = Uint8List.fromList(s2rKey),
       r2sKey = Uint8List.fromList(r2sKey),
       authKey = Uint8List.fromList(authKey),
       transcriptHash = Uint8List.fromList(transcriptHash),
       senderAuthTag = Uint8List.fromList(senderAuthTag),
       receiverAuthTag = Uint8List.fromList(receiverAuthTag),
       senderNoncePrefix = Uint8List.fromList(senderNoncePrefix),
       receiverNoncePrefix = Uint8List.fromList(receiverNoncePrefix);

  final Uint8List s2rKey;
  final Uint8List r2sKey;
  final Uint8List authKey;
  final Uint8List transcriptHash;
  final Uint8List senderAuthTag;
  final Uint8List receiverAuthTag;
  final Uint8List senderNoncePrefix;
  final Uint8List receiverNoncePrefix;

  bool verifySenderTag(List<int> tag) =>
      _constantTimeEquals(senderAuthTag, tag);

  bool verifyReceiverTag(List<int> tag) =>
      _constantTimeEquals(receiverAuthTag, tag);

  LanFrameCipher senderCipher() => LanFrameCipher._(
    sendKey: s2rKey,
    receiveKey: r2sKey,
    sendPrefix: senderNoncePrefix,
    receivePrefix: receiverNoncePrefix,
  );

  LanFrameCipher receiverCipher() => LanFrameCipher._(
    sendKey: r2sKey,
    receiveKey: s2rKey,
    sendPrefix: receiverNoncePrefix,
    receivePrefix: senderNoncePrefix,
  );
}

/// The `LYNK-LAN/1` handshake.
///
/// Both roles use an ephemeral X25519 key and derive the same keys from the
/// same transcript. Code and QR modes are confirmed by the AUTH tags; trusted
/// mode also verifies pinned Ed25519 signatures on HELLO and HELLO_ACK.
class LanHandshake {
  LanHandshake._();

  static Future<LanHello> createHello({
    required LanIdentity identity,
    required String deviceName,
    required LanEphemeralKeyPair ephemeralKeyPair,
    required Uint8List sid,
    required Uint8List nonce,
    required LanCapabilities caps,
    required LanPairingMode mode,
  }) async {
    LanCodec.validateDeviceName(deviceName);
    LanCodec.require(
      sid.length == LanLimits.sessionIdBytes,
      'Session id must be ${LanLimits.sessionIdBytes} bytes.',
    );
    LanCodec.require(
      nonce.length == LanLimits.nonceBytes,
      'Nonce must be ${LanLimits.nonceBytes} bytes.',
    );

    Uint8List? signature;
    if (mode == LanPairingMode.trusted) {
      signature = await identity.sign(
        _helloSigningBytes(
          sid: sid,
          identityKey: identity.publicKey,
          ephemeralKey: ephemeralKeyPair.publicKey,
          nonce: nonce,
        ),
      );
    }

    return LanHello(
      sid: sid,
      from: LanPeerInfo(
        id: identity.id,
        name: deviceName,
        ik: identity.publicKey,
        ek: ephemeralKeyPair.publicKey,
      ),
      nonce: nonce,
      caps: caps,
      mode: mode,
      sig: signature,
    );
  }

  static Future<LanHelloAck> createHelloAck({
    required LanHello hello,
    required LanIdentity identity,
    required String deviceName,
    required LanEphemeralKeyPair ephemeralKeyPair,
    required Uint8List nonce,
    required Uint8List pairingSalt,
    required LanCapabilities caps,
    required LanPairingMode mode,
    Uint8List? pinnedSenderIdentityKey,
  }) async {
    LanCodec.validateDeviceName(deviceName);
    LanCodec.require(
      mode == hello.mode,
      'The receiver cannot change the pairing mode in version 1.',
    );
    LanCodec.require(
      nonce.length == LanLimits.nonceBytes,
      'Nonce must be ${LanLimits.nonceBytes} bytes.',
    );
    LanCodec.require(
      pairingSalt.length == LanLimits.pairingSaltBytes,
      'Pairing salt must be ${LanLimits.pairingSaltBytes} bytes.',
    );

    Uint8List? signature;
    if (mode == LanPairingMode.trusted) {
      final pinned = pinnedSenderIdentityKey;
      if (pinned == null) {
        throw LanProtocolException(
          LanErrorCode.auth,
          'A trusted session requires the pinned sender key.',
        );
      }
      if (!_constantTimeEquals(hello.from.ik, pinned)) {
        throw LanProtocolException(
          LanErrorCode.identityChanged,
          'The sender identity key changed.',
        );
      }
      final helloSignature = hello.sig;
      if (helloSignature == null) {
        throw LanProtocolException(
          LanErrorCode.auth,
          'A trusted HELLO must carry a signature.',
        );
      }
      final valid = await LanIdentity.verify(
        pinned,
        _helloSigningBytes(
          sid: hello.sid,
          identityKey: hello.from.ik,
          ephemeralKey: hello.from.ek,
          nonce: hello.nonce,
        ),
        helloSignature,
      );
      LanCodec.require(
        valid,
        'The sender HELLO signature is invalid.',
        code: LanErrorCode.auth,
      );
      signature = await identity.sign(
        _ackSigningBytes(
          sid: hello.sid,
          senderEphemeralKey: hello.from.ek,
          receiverEphemeralKey: ephemeralKeyPair.publicKey,
          senderNonce: hello.nonce,
          receiverNonce: nonce,
        ),
      );
    }

    return LanHelloAck(
      sid: hello.sid,
      from: LanPeerInfo(
        id: identity.id,
        name: deviceName,
        ik: identity.publicKey,
        ek: ephemeralKeyPair.publicKey,
      ),
      nonce: nonce,
      caps: caps,
      mode: mode,
      pairingSalt: pairingSalt,
      sig: signature,
    );
  }

  /// A short code both devices can display before AUTH.
  ///
  /// It is a checksum of the handshake transcript, not a password. A
  /// man-in-the-middle creates two different transcripts and therefore two
  /// different codes, which the users compare out of band.
  static String verificationCode({
    required LanHello hello,
    required LanHelloAck ack,
  }) {
    final hash = LanHasher.sha256(_transcriptBytes(hello: hello, ack: ack));
    final value = ((hash[0] << 16) | (hash[1] << 8) | hash[2]) % 1000000;
    return value.toString().padLeft(6, '0');
  }

  static Future<LanHandshakeKeys> deriveInitiator({
    required LanHello hello,
    required LanHelloAck ack,
    required LanEphemeralKeyPair ephemeralKeyPair,
    required List<int> pairingSecret,
    Uint8List? pinnedReceiverIdentityKey,
  }) async {
    _checkSides(hello: hello, ack: ack);
    _checkPairingSecret(hello.mode, pairingSecret);
    if (hello.mode == LanPairingMode.trusted) {
      final pinned = pinnedReceiverIdentityKey;
      if (pinned == null) {
        throw LanProtocolException(
          LanErrorCode.auth,
          'A trusted session requires the pinned receiver key.',
        );
      }
      if (!_constantTimeEquals(ack.from.ik, pinned)) {
        throw LanProtocolException(
          LanErrorCode.identityChanged,
          'The receiver identity key changed.',
        );
      }
      final ackSignature = ack.sig;
      if (ackSignature == null) {
        throw LanProtocolException(
          LanErrorCode.auth,
          'A trusted HELLO_ACK must carry a signature.',
        );
      }
      final valid = await LanIdentity.verify(
        pinned,
        _ackSigningBytes(
          sid: hello.sid,
          senderEphemeralKey: hello.from.ek,
          receiverEphemeralKey: ack.from.ek,
          senderNonce: hello.nonce,
          receiverNonce: ack.nonce,
        ),
        ackSignature,
      );
      LanCodec.require(
        valid,
        'The receiver HELLO_ACK signature is invalid.',
        code: LanErrorCode.auth,
      );
    }

    final shared = await X25519().sharedSecretKey(
      keyPair: ephemeralKeyPair.keyPair,
      remotePublicKey: SimplePublicKey(ack.from.ek, type: KeyPairType.x25519),
    );
    return _deriveKeys(
      sharedSecret: await shared.extractBytes(),
      pairingSecret: pairingSecret,
      hello: hello,
      ack: ack,
    );
  }

  static Future<LanHandshakeKeys> deriveResponder({
    required LanHello hello,
    required LanHelloAck ack,
    required LanEphemeralKeyPair ephemeralKeyPair,
    required List<int> pairingSecret,
    Uint8List? pinnedSenderIdentityKey,
  }) async {
    _checkSides(hello: hello, ack: ack);
    _checkPairingSecret(hello.mode, pairingSecret);
    if (hello.mode == LanPairingMode.trusted) {
      final pinned = pinnedSenderIdentityKey;
      if (pinned == null) {
        throw LanProtocolException(
          LanErrorCode.auth,
          'A trusted session requires the pinned sender key.',
        );
      }
      if (!_constantTimeEquals(hello.from.ik, pinned)) {
        throw LanProtocolException(
          LanErrorCode.identityChanged,
          'The sender identity key changed.',
        );
      }
      final helloSignature = hello.sig;
      if (helloSignature == null) {
        throw LanProtocolException(
          LanErrorCode.auth,
          'A trusted HELLO must carry a signature.',
        );
      }
      final valid = await LanIdentity.verify(
        pinned,
        _helloSigningBytes(
          sid: hello.sid,
          identityKey: hello.from.ik,
          ephemeralKey: hello.from.ek,
          nonce: hello.nonce,
        ),
        helloSignature,
      );
      LanCodec.require(
        valid,
        'The sender HELLO signature is invalid.',
        code: LanErrorCode.auth,
      );
    }

    final shared = await X25519().sharedSecretKey(
      keyPair: ephemeralKeyPair.keyPair,
      remotePublicKey: SimplePublicKey(hello.from.ek, type: KeyPairType.x25519),
    );
    return _deriveKeys(
      sharedSecret: await shared.extractBytes(),
      pairingSecret: pairingSecret,
      hello: hello,
      ack: ack,
    );
  }

  static void _checkPairingSecret(
    LanPairingMode mode,
    List<int> pairingSecret,
  ) {
    switch (mode) {
      case LanPairingMode.code:
        LanCodec.require(
          pairingSecret.length == 6 &&
              pairingSecret.every((b) => b >= 0x30 && b <= 0x39),
          'A code pairing secret must be six digits.',
          code: LanErrorCode.code,
        );
        break;
      case LanPairingMode.qr:
        LanCodec.require(
          pairingSecret.length == 32,
          'A QR pairing secret must be 32 bytes.',
          code: LanErrorCode.auth,
        );
        break;
      case LanPairingMode.trusted:
        LanCodec.require(
          pairingSecret.isEmpty,
          'A trusted pairing must not use a pairing secret.',
          code: LanErrorCode.auth,
        );
        break;
    }
  }

  static void _checkSides({required LanHello hello, required LanHelloAck ack}) {
    LanCodec.require(
      _constantTimeEquals(hello.sid, ack.sid),
      'HELLO_ACK session id does not match HELLO.',
    );
    LanCodec.require(
      hello.mode == ack.mode,
      'HELLO_ACK changed the pairing mode.',
      code: LanErrorCode.auth,
    );
    LanCodec.require(
      hello.from.id != ack.from.id,
      'Both phones are using the same LynkShare identity. Reset nearby '
      'identity on one phone in Settings, then try again.',
    );
  }

  static Future<LanHandshakeKeys> _deriveKeys({
    required List<int> sharedSecret,
    required List<int> pairingSecret,
    required LanHello hello,
    required LanHelloAck ack,
  }) async {
    LanCodec.require(
      sharedSecret.length == LanLimits.keyBytes,
      'X25519 returned an unexpected secret length.',
      code: LanErrorCode.crypto,
    );

    final transcriptHash = LanHasher.sha256(
      _transcriptBytes(hello: hello, ack: ack),
    );
    final salt = <int>[...pairingSecret, ...ack.pairingSalt];
    final info = <int>[...utf8.encode('LYNK-LAN/1'), ...transcriptHash];

    final hkdf = DartHkdf(hmac: Hmac.sha256(), outputLength: 32);
    final s2rKey = await _derive(hkdf, sharedSecret, salt, info, 1);
    final r2sKey = await _derive(hkdf, sharedSecret, salt, info, 2);
    final authKey = await _derive(hkdf, sharedSecret, salt, info, 3);

    final senderTag = Uint8List.fromList(
      crypto.Hmac(
        crypto.sha256,
        authKey,
      ).convert([...utf8.encode('LYNK-LAN/1-auth-s'), ...transcriptHash]).bytes,
    );
    final receiverTag = Uint8List.fromList(
      crypto.Hmac(
        crypto.sha256,
        authKey,
      ).convert([...utf8.encode('LYNK-LAN/1-auth-r'), ...transcriptHash]).bytes,
    );
    final senderPrefix = _prefix(authKey, 'LYNK-LAN/1-n-s');
    final receiverPrefix = _prefix(authKey, 'LYNK-LAN/1-n-r');

    return LanHandshakeKeys._(
      s2rKey: s2rKey,
      r2sKey: r2sKey,
      authKey: authKey,
      transcriptHash: transcriptHash,
      senderAuthTag: senderTag,
      receiverAuthTag: receiverTag,
      senderNoncePrefix: senderPrefix,
      receiverNoncePrefix: receiverPrefix,
    );
  }

  static Future<Uint8List> _derive(
    DartHkdf hkdf,
    List<int> sharedSecret,
    List<int> salt,
    List<int> info,
    int label,
  ) async {
    final key = await hkdf.deriveKey(
      secretKey: SecretKey(sharedSecret),
      nonce: salt,
      info: [...info, label],
    );
    return Uint8List.fromList(key.bytes);
  }

  static Uint8List _prefix(List<int> authKey, String label) {
    final mac = crypto.Hmac(crypto.sha256, authKey).convert(utf8.encode(label));
    return Uint8List.fromList(mac.bytes.sublist(0, 4));
  }
}

/// AES-256-GCM framing for one direction pair.
///
/// The nonce is `prefix (4) || counter (8)`. The counter and the frame type
/// are authenticated as AAD, so a replayed, reordered, or retyped frame fails.
class LanFrameCipher {
  LanFrameCipher._({
    required List<int> sendKey,
    required List<int> receiveKey,
    required List<int> sendPrefix,
    required List<int> receivePrefix,
  }) : _sendKey = Uint8List.fromList(sendKey),
       _receiveKey = Uint8List.fromList(receiveKey),
       _sendPrefix = Uint8List.fromList(sendPrefix),
       _receivePrefix = Uint8List.fromList(receivePrefix);

  final Uint8List _sendKey;
  final Uint8List _receiveKey;
  final Uint8List _sendPrefix;
  final Uint8List _receivePrefix;

  int _sendCounter = 0;
  int _lastReceiveCounter = -1;

  Future<Uint8List> encryptFrame(
    LanMessageType type,
    List<int> plaintext,
  ) async {
    final counter = _sendCounter;
    LanCodec.require(
      counter < 0x7fffffffffffffff,
      'Frame counter exhausted.',
      code: LanErrorCode.crypto,
    );
    final nonce = _nonce(_sendPrefix, counter);
    final box = await AesGcm.with256bits().encrypt(
      plaintext,
      secretKey: SecretKey(_sendKey),
      nonce: nonce,
      aad: _aad(type, counter, plaintext.length),
    );
    _sendCounter++;
    final ciphertext = <int>[...box.cipherText, ...box.mac.bytes];
    return LanFrameCodec.encodeEncrypted(
      type,
      counter,
      Uint8List.fromList(ciphertext),
    );
  }

  Future<Uint8List> decryptFrame(LanEncryptedFrame frame) async {
    LanCodec.require(
      frame.counter == _lastReceiveCounter + 1,
      'Frame counter is out of order or replayed.',
      code: LanErrorCode.crypto,
    );
    final aesGcm = AesGcm.with256bits();
    final tagLength = aesGcm.macAlgorithm.macLength;
    LanCodec.require(
      frame.ciphertext.length >= tagLength,
      'Encrypted frame is shorter than its tag.',
      code: LanErrorCode.crypto,
    );
    final split = frame.ciphertext.length - tagLength;
    final cipherText = Uint8List.sublistView(frame.ciphertext, 0, split);
    final tag = Uint8List.sublistView(frame.ciphertext, split);
    final box = SecretBox(
      cipherText,
      nonce: _nonce(_receivePrefix, frame.counter),
      mac: Mac(tag),
    );

    try {
      final plaintext = await aesGcm.decrypt(
        box,
        secretKey: SecretKey(_receiveKey),
        aad: _aad(frame.type, frame.counter, cipherText.length),
      );
      _lastReceiveCounter = frame.counter;
      return Uint8List.fromList(plaintext);
    } on SecretBoxAuthenticationError {
      throw LanProtocolException(
        LanErrorCode.crypto,
        'Frame authentication failed.',
      );
    }
  }

  static Uint8List _nonce(List<int> prefix, int counter) {
    final nonce = Uint8List(12);
    nonce.setRange(0, 4, prefix);
    for (var i = 0; i < 8; i++) {
      nonce[4 + i] = (counter >> (56 - i * 8)) & 0xff;
    }
    return nonce;
  }

  static Uint8List _aad(LanMessageType type, int counter, int plaintextLength) {
    final aad = Uint8List(13);
    aad[0] = type.id;
    for (var i = 0; i < 8; i++) {
      aad[1 + i] = (counter >> (56 - i * 8)) & 0xff;
    }
    aad[9] = (plaintextLength >> 24) & 0xff;
    aad[10] = (plaintextLength >> 16) & 0xff;
    aad[11] = (plaintextLength >> 8) & 0xff;
    aad[12] = plaintextLength & 0xff;
    return aad;
  }
}

Uint8List _helloSigningBytes({
  required Uint8List sid,
  required Uint8List identityKey,
  required Uint8List ephemeralKey,
  required Uint8List nonce,
}) => Uint8List.fromList([
  ...utf8.encode('LYNK-LAN/1-hello'),
  ...sid,
  ...identityKey,
  ...ephemeralKey,
  ...nonce,
]);

Uint8List _ackSigningBytes({
  required Uint8List sid,
  required Uint8List senderEphemeralKey,
  required Uint8List receiverEphemeralKey,
  required Uint8List senderNonce,
  required Uint8List receiverNonce,
}) => Uint8List.fromList([
  ...utf8.encode('LYNK-LAN/1-ack'),
  ...sid,
  ...senderEphemeralKey,
  ...receiverEphemeralKey,
  ...senderNonce,
  ...receiverNonce,
]);

Uint8List _transcriptBytes({
  required LanHello hello,
  required LanHelloAck ack,
}) {
  final zeros = Uint8List(64);
  return Uint8List.fromList([
    ...utf8.encode('LYNK-LAN/1'),
    0x00,
    ...hello.sid,
    ...LanCodec.hexBytes(hello.from.id),
    ...hello.from.ik,
    ...hello.from.ek,
    ...hello.nonce,
    ...LanCodec.hexBytes(ack.from.id),
    ...ack.from.ik,
    ...ack.from.ek,
    ...ack.nonce,
    hello.mode.id,
    ...ack.pairingSalt,
    ...(hello.sig ?? zeros),
    ...(ack.sig ?? zeros),
  ]);
}

bool _constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}
