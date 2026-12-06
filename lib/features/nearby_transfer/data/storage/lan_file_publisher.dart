import 'dart:io';

import 'package:client/core/services/download_folder_service.dart';
import 'package:client/core/utils/file_name_sanitizer.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    String? mimeType,
  }) async {
    final safeName = FileNameSanitizer.safeFileName(fileName);
    final service = folders;
    if (service != null) {
      PublishedFile? saved;
      try {
        saved = await service.publishNamed(
          sourcePath: sourcePath,
          fileName: safeName,
          localOnly: true,
        );
      } catch (_) {
        // A revoked or removed folder must not fail the transfer.
        saved = null;
      }
      if (saved != null) {
        return LanPublishedFile(uri: saved.uri, savedName: saved.name);
      }
      final media = await service.publishToMediaStore(
        sourcePath: sourcePath,
        fileName: safeName,
        mimeType: mimeType ?? DownloadFolderService.mimeTypeFor(safeName),
      );
      if (media != null) {
        return LanPublishedFile(uri: media.uri, savedName: media.name);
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

  static const String mediaMigrationKey = 'lan_media_migrated_v1';

  /// Copies media from the old private documents directory into MediaStore
  /// once, so receipts that predate the publisher move also appear in the
  /// gallery. The originals stay where the old Activity records expect them.
  static Future<void> migrateLegacyMedia(SharedPreferences prefs) async {
    if (prefs.getBool(mediaMigrationKey) == true) return;
    try {
      final documents = await getApplicationDocumentsDirectory();
      final legacy = Directory('${documents.path}/LynkShare');
      if (await legacy.exists()) {
        final folders = DownloadFolderService();
        await for (final entity in legacy.list()) {
          if (entity is! File) continue;
          final name = entity.uri.pathSegments.last;
          final mime = DownloadFolderService.mimeTypeFor(name);
          if (!mime.startsWith('video/') &&
              !mime.startsWith('image/') &&
              !mime.startsWith('audio/')) {
            continue;
          }
          await folders.publishToMediaStore(
            sourcePath: entity.path,
            fileName: name,
            mimeType: mime,
          );
        }
      }
      await prefs.setBool(mediaMigrationKey, true);
    } catch (_) {
      // Best effort; a later launch can try again.
    }
  }

  static Future<Directory> _defaultFallback() async {
    // The support directory lives under the app's files dir, which the
    // FileProvider can expose to a viewer if MediaStore is unavailable.
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/LynkShare');
  }
}
