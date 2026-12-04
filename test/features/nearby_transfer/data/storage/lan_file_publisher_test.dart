import 'dart:io';

import 'package:client/core/services/download_folder_service.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_file_publisher.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeFolderService extends DownloadFolderService {
  FakeFolderService(this.result)
    : super(channel: const MethodChannel('lynk/storage-test'));

  final PublishedFile? result;
  int calls = 0;

  @override
  Future<PublishedFile?> publishNamed({
    required String sourcePath,
    required String fileName,
  }) async {
    calls++;
    return result;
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
    expect(published.uri, 'content://folder/note.txt');
    expect(published.savedName, 'note.txt');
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
