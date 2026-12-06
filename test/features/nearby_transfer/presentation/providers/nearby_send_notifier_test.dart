import 'dart:typed_data';

import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_file_source.dart';
import 'package:client/features/nearby_transfer/presentation/providers/nearby_send_notifier.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class CountingNotifier extends NearbySendNotifier {
  int scans = 0;

  @override
  Future<void> startScan() async {
    scans++;
  }
}

class FakePicker implements LanSafPicker {
  FakePicker(this.files);

  final List<LanSafFile> files;

  @override
  Future<List<LanSafFile>> pickFiles() async => files;

  @override
  Future<Uint8List> readAt(String uri, int offset, int length) async =>
      Uint8List(0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('picking files moves to the nearby peer step', () async {
    final picker = FakePicker(const [
      LanSafFile(
        uri: 'content://a',
        name: 'a.txt',
        size: 10,
        mime: 'text/plain',
      ),
      LanSafFile(
        uri: 'content://b',
        name: 'b.txt',
        size: 20,
        mime: 'text/plain',
      ),
    ]);
    final notifier = CountingNotifier();
    final container = ProviderContainer(
      overrides: [
        lanSafPickerProvider.overrideWithValue(picker),
        nearbySendProvider.overrideWith(() => notifier),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(nearbySendProvider, (_, _) {});
    addTearDown(sub.close);

    await container.read(nearbySendProvider.notifier).pickFiles();

    final state = container.read(nearbySendProvider);
    expect(state.phase, NearbySendPhase.picked);
    expect(state.files.map((file) => file.name), ['a.txt', 'b.txt']);
    expect(state.peers, isEmpty);
    expect(notifier.scans, 1);
  });

  test('rejects a selection above the file cap', () async {
    final picker = FakePicker([
      for (var index = 0; index <= LanLimits.maxFiles; index++)
        LanSafFile(
          uri: 'content://$index',
          name: 'file-$index.txt',
          size: 1,
          mime: 'text/plain',
        ),
    ]);
    final container = ProviderContainer(
      overrides: [lanSafPickerProvider.overrideWithValue(picker)],
    );
    addTearDown(container.dispose);
    final sub = container.listen(nearbySendProvider, (_, _) {});
    addTearDown(sub.close);

    await container.read(nearbySendProvider.notifier).pickFiles();

    final state = container.read(nearbySendProvider);
    expect(state.phase, NearbySendPhase.failed);
    expect(state.errorMessage, contains('${LanLimits.maxFiles}'));
  });
}
