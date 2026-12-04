import 'dart:async';
import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/protocol/lan_frame.dart';
import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:client/features/nearby_transfer/data/transport/lan_transport.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryDuplex implements LanDuplex {
  final StreamController<Uint8List> _controller = StreamController<Uint8List>();
  final List<int> sent = [];
  bool closed = false;

  @override
  Stream<Uint8List> get chunks => _controller.stream;

  @override
  void add(List<int> bytes) => sent.addAll(bytes);

  @override
  Future<void> close() async {
    closed = true;
    await _controller.close();
  }

  void feed(List<int> bytes) {
    _controller.add(Uint8List.fromList(bytes));
  }
}

Uint8List frame(List<int> payload) =>
    LanFrameCodec.encodePlain(LanMessageType.ping, payload);

void main() {
  group('LanFrameChannel', () {
    test('reassembles a frame split across chunks', () async {
      final duplex = MemoryDuplex();
      final channel = LanFrameChannel(duplex);
      final frames = <Uint8List>[];
      final subscription = channel.frames.listen(frames.add);
      addTearDown(subscription.cancel);

      final encoded = frame([1, 2, 3]);
      duplex.feed(encoded.sublist(0, 3));
      duplex.feed(encoded.sublist(3, 6));
      duplex.feed(encoded.sublist(6));
      await Future<void>.delayed(Duration.zero);

      expect(frames, hasLength(1));
      expect(frames.single, encoded);
      await channel.close();
    });

    test('splits coalesced frames and skips no bytes', () async {
      final duplex = MemoryDuplex();
      final channel = LanFrameChannel(duplex);
      final frames = <Uint8List>[];
      final subscription = channel.frames.listen(frames.add);
      addTearDown(subscription.cancel);

      final first = frame([1]);
      final second = frame([2, 3]);
      duplex.feed([...first, ...second]);
      await Future<void>.delayed(Duration.zero);

      expect(frames, hasLength(2));
      expect(frames[0], first);
      expect(frames[1], second);
      await channel.close();
    });

    test('writes the length prefix exactly once', () async {
      final duplex = MemoryDuplex();
      final channel = LanFrameChannel(duplex);

      channel.sendFrame(frame([9, 8, 7]));

      expect(duplex.sent, frame([9, 8, 7]));
      await channel.close();
    });

    test('reports an oversized frame and closes', () async {
      final duplex = MemoryDuplex();
      final channel = LanFrameChannel(duplex);
      final error = Completer<Object>();
      final subscription = channel.frames.listen(
        (_) {},
        onError: error.complete,
      );
      addTearDown(subscription.cancel);

      duplex.feed([0x00, 0x12, 0x00, 0x00]);
      final failure = await error.future.timeout(const Duration(seconds: 1));

      expect(
        failure,
        isA<LanProtocolException>().having(
          (e) => e.code,
          'code',
          LanErrorCode.frameTooLarge,
        ),
      );
      await channel.close();
    });
  });
}
