import 'dart:io';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/crypto/lan_crypto.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_checkpoint.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_chunk_bitmap.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_file_publisher.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_file_source.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_hash_store.dart';
import 'package:client/features/nearby_transfer/data/transport/lan_server.dart';
import 'package:client/features/nearby_transfer/data/transport/lan_transfer_engine.dart';
import 'package:client/features/nearby_transfer/data/transport/lan_transfer_preparer.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(int length, [int seed = 1]) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) & 0xff));

Future<LanIdentity> identity(int seed) => LanIdentity.fromSeed(bytes(32, seed));

class CountingSource implements LanFileSource {
  CountingSource(this.inner);

  final LanFileSource inner;
  final List<int> readOffsets = [];

  @override
  String get name => inner.name;

  @override
  String get mime => inner.mime;

  @override
  int get length => inner.length;

  @override
  Future<Uint8List> readAt(int offset, int length) {
    readOffsets.add(offset);
    return inner.readAt(offset, length);
  }

  @override
  Future<void> close() => inner.close();
}

class Harness {
  Harness({
    required this.server,
    required this.senderChannel,
    required this.receiverChannel,
    required this.sender,
    required this.receiver,
  });

  final LanReceiverServer server;
  final dynamic senderChannel;
  final dynamic receiverChannel;
  final LanIdentity sender;
  final LanIdentity receiver;

  Future<void> close() async {
    await senderChannel.close();
    await receiverChannel.close();
    await server.close();
  }
}

Future<Harness> connectHarness() async {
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
  final receiverChannel = await accept;
  final senderChannel = await connect;
  return Harness(
    server: server,
    senderChannel: senderChannel,
    receiverChannel: receiverChannel,
    sender: sender,
    receiver: receiver,
  );
}

void main() {
  late Directory temp;
  late Directory output;
  late LanCheckpointStore receiverStore;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('lynk-engine-');
    output = Directory('${temp.path}/received');
    receiverStore = LanCheckpointStore(
      root: Directory('${temp.path}/sessions'),
      now: () => DateTime(2026, 12, 4, 12),
    );
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('sends files, publishes them and verifies the receipt', () async {
    final firstData = Uint8List.fromList(
      List.generate(70 * 1024, (i) => i & 0xff),
    );
    final first = File('${temp.path}/first.bin');
    await first.writeAsBytes(firstData);
    final second = File('${temp.path}/empty.txt');
    await second.writeAsBytes([]);
    final firstSource = await LanDartFileSource.open(first);
    final secondSource = await LanDartFileSource.open(second);
    final prepared = await LanTransferPreparer.prepare(
      transferId: bytes(16, 3),
      sources: [firstSource, secondSource],
      chunkSize: LanLimits.minChunkSize,
    );
    final harness = await connectHarness();
    addTearDown(harness.close);
    final receiver = LanReceiverEngine(
      channel: harness.receiverChannel,
      store: receiverStore,
      publisher: LanFilePublisher(fallbackDirectory: () async => output),
      peerId: harness.sender.id,
    );
    final sender = LanSenderEngine(
      channel: harness.senderChannel,
      prepared: prepared,
    );

    final receiveFuture = receiver.run(onOffer: (_) async => true);
    final sendResult = await sender.run();
    final receiveResult = await receiveFuture;

    expect(sendResult.fileCount, 2);
    expect(sendResult.totalBytes, firstData.length);
    expect(receiveResult.fileCount, 2);
    expect(receiveResult.published, hasLength(2));

    final saved = await output
        .list()
        .where((entity) => entity is File)
        .cast<File>()
        .toList();
    expect(saved, hasLength(2));
    final firstSaved = saved.firstWhere(
      (file) => file.uri.pathSegments.last == 'first.bin',
    );
    expect(await firstSaved.readAsBytes(), firstData);
    final emptySaved = saved.firstWhere(
      (file) => file.uri.pathSegments.last == 'empty.txt',
    );
    expect(await emptySaved.readAsBytes(), isEmpty);
    await harness.close();
    await firstSource.close();
    await secondSource.close();
  });

  test(
    'resumes from the receiver checkpoint without resending chunks',
    () async {
      final data = Uint8List.fromList(
        List.generate(200 * 1024, (i) => (i * 3) & 0xff),
      );
      final sourceFile = File('${temp.path}/resume.bin');
      await sourceFile.writeAsBytes(data);
      final source = await LanDartFileSource.open(sourceFile);
      final prepared = await LanTransferPreparer.prepare(
        transferId: bytes(16, 4),
        sources: [source],
        chunkSize: LanLimits.minChunkSize,
      );
      final file = prepared.offer.files.single;
      final checkpoint = LanCheckpointFile(
        id: 0,
        name: file.name,
        size: file.size,
        mime: file.mime,
        chunks: file.chunks,
        root: file.root,
        partName: '0.part',
        hashesName: '0.bin',
        bitmap: LanChunkBitmap(file.chunks)
          ..set(0)
          ..set(1),
        durableBytes: 2 * LanLimits.minChunkSize,
      );
      await LanHashStore.write(
        receiverStore.hashesFile(prepared.offer.transferId, 0),
        prepared.files.single.hashes,
      );
      final part = receiverStore.partFile(prepared.offer.transferId, 0);
      await part.parent.create(recursive: true);
      await part.writeAsBytes(data.sublist(0, 2 * LanLimits.minChunkSize));
      await receiverStore.save(
        LanSessionCheckpoint(
          transferId: prepared.offer.transferId,
          peerId: (await identity(1)).id,
          createdAt: DateTime(2026, 12, 4, 12),
          chunkSize: prepared.offer.chunkSize,
          files: [checkpoint],
        ),
      );

      final counting = CountingSource(source);
      final resumedPrepared = PreparedLanTransfer(
        offer: prepared.offer,
        files: [
          PreparedLanFile(
            source: counting,
            hashes: prepared.files.single.hashes,
            root: prepared.files.single.root,
            offerFile: prepared.offer.files.single,
          ),
        ],
      );
      final harness = await connectHarness();
      addTearDown(harness.close);
      final receiver = LanReceiverEngine(
        channel: harness.receiverChannel,
        store: receiverStore,
        publisher: LanFilePublisher(fallbackDirectory: () async => output),
        peerId: harness.sender.id,
      );
      final sender = LanSenderEngine(
        channel: harness.senderChannel,
        prepared: resumedPrepared,
      );

      final receiveFuture = receiver.run(onOffer: (_) async => true);
      await sender.run();
      await receiveFuture;

      expect(counting.readOffsets, hasLength(2));
      expect(counting.readOffsets, [
        2 * LanLimits.minChunkSize,
        3 * LanLimits.minChunkSize,
      ]);
      final saved = await output
          .list()
          .where((entity) => entity is File)
          .cast<File>()
          .single;
      expect(await saved.readAsBytes(), data);
      await harness.close();
      await counting.close();
    },
  );

  test('pairs with the matching code and transfers the files', () async {
    final senderIdentity = await identity(1);
    final receiverIdentity = await identity(2);
    String? receiverCode;
    String? senderCode;
    final server = await LanReceiverServer.start(
      identity: receiverIdentity,
      deviceName: 'Receiver',
      onVerificationCode: (code, _) => receiverCode = code,
    );
    final accept = server.accept();
    final connect = LanSenderConnector.connect(
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
      identity: senderIdentity,
      deviceName: 'Sender',
      mode: LanPairingMode.code,
      confirmCode: (code, _) async {
        senderCode = code;
        return true;
      },
    );
    final receiverChannel = await accept;
    final senderChannel = await connect;
    expect(senderCode, receiverCode);

    final data = bytes(4096, 7);
    final sourceFile = File('${temp.path}/paired.bin');
    await sourceFile.writeAsBytes(data);
    final source = await LanDartFileSource.open(sourceFile);
    final prepared = await LanTransferPreparer.prepare(
      transferId: bytes(16, 8),
      sources: [source],
      chunkSize: LanLimits.minChunkSize,
    );
    final receiver = LanReceiverEngine(
      channel: receiverChannel,
      store: receiverStore,
      publisher: LanFilePublisher(fallbackDirectory: () async => output),
      peerId: senderIdentity.id,
    );
    final sender = LanSenderEngine(channel: senderChannel, prepared: prepared);

    final receiveFuture = receiver.run(onOffer: (_) async => true);
    final sendResult = await sender.run();
    final receiveResult = await receiveFuture;

    expect(sendResult.totalBytes, data.length);
    expect(receiveResult.published, hasLength(1));
    final saved = await output.list().cast<File>().single;
    expect(await saved.readAsBytes(), data);

    await senderChannel.close();
    await receiverChannel.close();
    await server.close();
    await source.close();
  });
}
