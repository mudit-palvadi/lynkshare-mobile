import 'dart:io';

import 'package:client/core/services/download_folder_service.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_file_publisher.dart';
import 'package:client/features/nearby_transfer/presentation/providers/nearby_receive_notifier.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeFolderService extends DownloadFolderService {
  FakeFolderService(this.result, {this.mediaResult})
    : super(channel: const MethodChannel('lynk/storage-test'));

  final PublishedFile? result;
  final PublishedFile? mediaResult;
  int calls = 0;
  int mediaCalls = 0;
  bool? localOnly;
  String? mediaMime;

  @override
  Future<PublishedFile?> publishNamed({
    required String sourcePath,
    required String fileName,
    bool localOnly = false,
  }) async {
    calls++;
    this.localOnly = localOnly;
    return result;
  }

  @override
  Future<PublishedFile?> publishToMediaStore({
    required String sourcePath,
    required String fileName,
    required String mimeType,
  }) async {
    mediaCalls++;
    mediaMime = mimeType;
    return mediaResult;
  }
}

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('lynk-publisher-');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('the production publisher can use the chosen download folder', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(lanFilePublisherProvider).folders, isNotNull);
  });

  test('falls back to app storage and keeps names unique', () async {
    final source = File('${temp.path}/source.bin');
    await source.writeAsBytes([1, 2, 3]);
    final output = Directory('${temp.path}/out');
    final publisher = LanFilePublisher(fallbackDirectory: () async => output);

    final first = await publisher.publish(
      sourcePath: source.path,
      fileName: 'note.txt',
    );
    final second = await publisher.publish(
      sourcePath: source.path,
      fileName: 'note.txt',
    );

    expect(first.savedName, 'note.txt');
    expect(second.savedName, 'note (1).txt');
    expect(await File.fromUri(Uri.parse(first.uri)).readAsBytes(), [1, 2, 3]);
    expect(await File.fromUri(Uri.parse(second.uri)).exists(), isTrue);
  });

  test('uses the chosen folder result when available', () async {
    final source = File('${temp.path}/source.bin');
    await source.writeAsBytes([1, 2, 3]);
    final folders = FakeFolderService(
      const PublishedFile(uri: 'content://folder/note.txt', name: 'note.txt'),
    );
    final publisher = LanFilePublisher(
      folders: folders,
      fallbackDirectory: () async => throw StateError('fallback used'),
    );

    final published = await publisher.publish(
      sourcePath: source.path,
      fileName: '../note.txt',
    );

    expect(folders.calls, 1);
    expect(folders.localOnly, isTrue);
    expect(published.uri, 'content://folder/note.txt');
    expect(published.savedName, 'note.txt');
  });

  test('uses MediaStore when no folder has been chosen', () async {
    final source = File('${temp.path}/source.bin');
    await source.writeAsBytes([1, 2, 3]);
    final folders = FakeFolderService(
      null,
      mediaResult: const PublishedFile(
        uri: 'content://media/external/video/media/42',
        name: 'clip.mp4',
      ),
    );
    final publisher = LanFilePublisher(
      folders: folders,
      fallbackDirectory: () async => throw StateError('fallback used'),
    );

    final published = await publisher.publish(
      sourcePath: source.path,
      fileName: 'clip.mp4',
      mimeType: 'video/mp4',
    );

    expect(folders.mediaCalls, 1);
    expect(folders.mediaMime, 'video/mp4');
    expect(published.uri, 'content://media/external/video/media/42');
    expect(published.savedName, 'clip.mp4');
  });

  test('falls back when no folder has been chosen', () async {
    final source = File('${temp.path}/source.bin');
    await source.writeAsBytes([1]);
    final output = Directory('${temp.path}/out');
    final publisher = LanFilePublisher(
      folders: FakeFolderService(null),
      fallbackDirectory: () async => output,
    );

    final published = await publisher.publish(
      sourcePath: source.path,
      fileName: 'note.txt',
    );

    expect(published.savedName, 'note.txt');
    expect(await output.list().isEmpty, isFalse);
  });
}
