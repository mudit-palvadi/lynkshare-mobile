import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/crypto/lan_crypto.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_messages.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:client/features/nearby_transfer/data/transport/lan_server.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(int length, [int seed = 1]) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) & 0xff));

Future<LanIdentity> identity(int seed) => LanIdentity.fromSeed(bytes(32, seed));

void main() {
  group('LAN handshake over TCP', () {
    test('code pairing completes and encrypted messages flow', () async {
      final sender = await identity(1);
      final receiver = await identity(2);
      final server = await LanReceiverServer.start(
        identity: receiver,
        deviceName: 'Receiver',
        code: '123456',
      );
      final accept = server.accept();
      final connect = LanSenderConnector.connect(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        identity: sender,
        deviceName: 'Sender',
        mode: LanPairingMode.code,
        code: '123456',
      );

      final responder = await accept;
      final initiator = await connect;
      expect(initiator.peerId, receiver.id);
      expect(initiator.peerName, 'Receiver');
      expect(initiator.peerKey, receiver.publicKey);
      expect(responder.peerId, sender.id);
      expect(responder.peerName, 'Sender');
      expect(responder.peerKey, sender.publicKey);
      final responderMessages = StreamIterator<LanMessage>(responder.messages);
      final initiatorMessages = StreamIterator<LanMessage>(initiator.messages);

      await initiator.send(const LanPing(nonce: 7));
      expect(await responderMessages.moveNext(), isTrue);
      expect(responderMessages.current, isA<LanPing>());

      await responder.send(const LanPong(nonce: 7));
      expect(await initiatorMessages.moveNext(), isTrue);
      expect(initiatorMessages.current, isA<LanPong>());

      await responderMessages.cancel();
      await initiatorMessages.cancel();
      await initiator.close();
      await responder.close();
      await server.close();
    });

    test('a wrong code fails both sides', () async {
      final sender = await identity(1);
      final receiver = await identity(2);
      final server = await LanReceiverServer.start(
        identity: receiver,
        deviceName: 'Receiver',
        code: '123456',
      );
      final accept = server.accept();
      final connect = LanSenderConnector.connect(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        identity: sender,
        deviceName: 'Sender',
        mode: LanPairingMode.code,
        code: '654321',
      );

      await Future.wait([
        expectLater(accept, throwsA(isA<LanProtocolException>())),
        expectLater(connect, throwsA(isA<LanProtocolException>())),
      ]);
      await server.close();
    });

    test('both sides derive the same matching code', () async {
      final sender = await identity(1);
      final receiver = await identity(2);
      String? receiverCode;
      String? senderCode;
      final server = await LanReceiverServer.start(
        identity: receiver,
        deviceName: 'Receiver',
        onVerificationCode: (code, _) => receiverCode = code,
      );
      final accept = server.accept();
      final connect = LanSenderConnector.connect(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        identity: sender,
        deviceName: 'Sender',
        mode: LanPairingMode.code,
        confirmCode: (code, _) async {
          senderCode = code;
          return true;
        },
      );

      final responder = await accept;
      final initiator = await connect;

      expect(senderCode, isNotNull);
      expect(receiverCode, senderCode);

      await initiator.close();
      await responder.close();
      await server.close();
    });

    test('declining the matching code aborts the handshake', () async {
      final sender = await identity(1);
      final receiver = await identity(2);
      final server = await LanReceiverServer.start(
        identity: receiver,
        deviceName: 'Receiver',
      );
      final accept = server.accept();
      final connect = LanSenderConnector.connect(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        identity: sender,
        deviceName: 'Sender',
        mode: LanPairingMode.code,
        confirmCode: (_, _) async => false,
      );

      await Future.wait([
        expectLater(accept, throwsA(isA<LanProtocolException>())),
        expectLater(connect, throwsA(isA<LanProtocolException>())),
      ]);
      await server.close();
    });

    test('trusted pairing verifies pinned identities', () async {
      final sender = await identity(1);
      final receiver = await identity(2);
      final server = await LanReceiverServer.start(
        identity: receiver,
        deviceName: 'Receiver',
        pinnedSenderIdentityKey: sender.publicKey,
      );
      final accept = server.accept();
      final connect = LanSenderConnector.connect(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        identity: sender,
        deviceName: 'Sender',
        mode: LanPairingMode.trusted,
        pinnedReceiverIdentityKey: receiver.publicKey,
      );

      final responder = await accept;
      final initiator = await connect;

      await initiator.close();
      await responder.close();
      await server.close();
    });

    test('QR pairing uses the shared 32-byte secret', () async {
      final sender = await identity(1);
      final receiver = await identity(2);
      final secret = bytes(32, 9);
      final server = await LanReceiverServer.start(
        identity: receiver,
        deviceName: 'Receiver',
        qrSecret: secret,
      );
      final accept = server.accept();
      final connect = LanSenderConnector.connect(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        identity: sender,
        deviceName: 'Sender',
        mode: LanPairingMode.qr,
        qrSecret: secret,
      );

      final responder = await accept;
      final initiator = await connect;

      await initiator.close();
      await responder.close();
      await server.close();
    });
  });
}
