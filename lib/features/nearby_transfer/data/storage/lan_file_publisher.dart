import 'dart:io';

import 'package:client/core/services/download_folder_service.dart';
import 'package:client/core/utils/file_name_sanitizer.dart';
import 'package:path_provider/path_provider.dart';

class LanPublishedFile {
  const LanPublishedFile({required this.uri, required this.savedName});

  final String uri;
  final String savedName;
}

/// Publishes a verified `.part` to the user's chosen folder, or to app
/// documents when no folder was chosen.
class LanFilePublisher {
  LanFilePublisher({
    this.folders,
    Future<Directory> Function()? fallbackDirectory,
  }) : _fallbackDirectory = fallbackDirectory ?? _defaultFallback;

  final DownloadFolderService? folders;
  final Future<Directory> Function() _fallbackDirectory;

  Future<LanPublishedFile> publish({
    required String sourcePath,
    required String fileName,
  }) async {
    final safeName = FileNameSanitizer.safeFileName(fileName);
    final service = folders;
    if (service != null) {
      final saved = await service.publishNamed(
        sourcePath: sourcePath,
        fileName: safeName,
      );
      if (saved != null) {
        return LanPublishedFile(uri: saved.uri, savedName: saved.name);
      }
    }

    final directory = await _fallbackDirectory();
    await directory.create(recursive: true);
    final existing = <String>[];
    await for (final entity in directory.list()) {
      if (entity is File) {
        existing.add(entity.uri.pathSegments.last);
      }
    }
    final savedName = FileNameSanitizer.uniqueFileName(safeName, existing);
    final target = File('${directory.path}/$savedName');
    await File(sourcePath).copy(target.path);
    return LanPublishedFile(uri: target.uri.toString(), savedName: savedName);
  }

  static Future<Directory> _defaultFallback() async {
    final documents = await getApplicationDocumentsDirectory();
    return Directory('${documents.path}/LynkShare');
  }
}
