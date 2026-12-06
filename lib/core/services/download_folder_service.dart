import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The folder finished downloads are written to, chosen by the user.
///
/// Android's scoped storage does not allow writing into a public folder by
/// path, so the folder is picked once through the storage access framework and
/// its tree URI is kept. Every finished file is then copied into it by the
/// native side, which holds the grant.
class PublishedFile {
  const PublishedFile({required this.uri, required this.name});

  final String uri;
  final String name;
}

class DownloadFolderService {
  DownloadFolderService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'lynk/storage';
  static const String _treeKey = 'lynk_download_tree_uri';

  final MethodChannel _channel;

  /// The chosen folder, or null while downloads stay in app storage.
  Future<String?> treeUri() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_treeKey);
    return (value == null || value.isEmpty) ? null : value;
  }

  /// Opens the system folder picker and remembers the choice.
  ///
  /// Returns the chosen tree URI, or null when the user backed out.
  Future<String?> choose() async {
    final picked = await _channel.invokeMethod<String>('pickFolder');
    if (picked == null || picked.isEmpty) return null;
    if (!isLocalTree(picked)) {
      throw PlatformException(
        code: 'cloud_folder',
        message: 'Choose a folder on this device.',
      );
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_treeKey, picked);
    return picked;
  }

  /// Copies [sourcePath] into the chosen local folder.
  ///
  /// Returns the new document URI, or null when no local folder has been
  /// chosen. Cloud folders are never used for received files.
  Future<String?> publish({
    required String sourcePath,
    required String fileName,
  }) async {
    final tree = await treeUri();
    if (tree == null || !isLocalTree(tree)) return null;
    return _channel.invokeMethod<String>('publish', {
      'treeUri': tree,
      'sourcePath': sourcePath,
      'fileName': fileName,
      'mimeType': mimeTypeFor(fileName),
    });
  }

  /// Copies [sourcePath] into the chosen local folder and returns the actual,
  /// collision-safe document name chosen by the provider.
  Future<PublishedFile?> publishNamed({
    required String sourcePath,
    required String fileName,
    bool localOnly = true,
  }) async {
    final tree = await treeUri();
    if (tree == null) return null;
    // Received files must stay on this device. A cloud folder chosen for
    // other apps must not swallow a LynkShare receipt.
    if (localOnly && !isLocalTree(tree)) return null;
    final result = await _channel
        .invokeMapMethod<String, Object?>('publishNamed', {
          'treeUri': tree,
          'sourcePath': sourcePath,
          'fileName': fileName,
          'mimeType': mimeTypeFor(fileName),
        });
    if (result == null) return null;
    final uri = result['uri'] as String?;
    final name = result['name'] as String?;
    if (uri == null || name == null) return null;
    return PublishedFile(uri: uri, name: name);
  }

  /// Publishes into Android's public Downloads/Movies/Pictures/Music
  /// collections when no download folder was chosen.
  ///
  /// Returns null when MediaStore is unavailable (older Android, non-Android
  /// or a platform error); callers then keep the file in app storage.
  Future<PublishedFile?> publishToMediaStore({
    required String sourcePath,
    required String fileName,
    required String mimeType,
  }) async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'publishToMediaStore',
        {'sourcePath': sourcePath, 'fileName': fileName, 'mimeType': mimeType},
      );
      if (result == null) return null;
      final uri = result['uri'] as String?;
      final name = result['name'] as String?;
      if (uri == null || name == null) return null;
      return PublishedFile(uri: uri, name: name);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Whether a chosen tree is local storage rather than a cloud provider.
  static bool isLocalTree(String? treeUri) {
    final authority = treeUri == null ? null : Uri.tryParse(treeUri)?.authority;
    return authority == 'com.android.externalstorage.documents' ||
        authority == 'com.android.providers.downloads.documents' ||
        authority == 'com.android.providers.media.documents';
  }

  /// A content URI that belongs to a cloud document provider, not local
  /// storage or MediaStore.
  static bool isCloudDocumentUri(String uri) {
    if (!uri.startsWith('content://')) return false;
    if (uri.startsWith('content://media/')) return false;
    return !isLocalTree(uri);
  }

  /// True when this receipt should be copied out to local public storage
  /// before the user can find it in Files/gallery.
  static bool needsSaveToDevice(String uri) =>
      uri.startsWith('file://') || isCloudDocumentUri(uri);

  /// A short, human-readable destination for a published receipt.
  static String locationLabel(String uri) {
    if (uri.startsWith('content://media/external/downloads')) {
      return 'Downloads / LynkShare';
    }
    if (uri.startsWith('content://media/external/video')) {
      return 'Movies / LynkShare';
    }
    if (uri.startsWith('content://media/external/images')) {
      return 'Pictures / LynkShare';
    }
    if (uri.startsWith('content://media/external/audio')) {
      return 'Music / LynkShare';
    }
    if (uri.startsWith('content://media/')) return 'Device media';
    if (uri.startsWith('content://')) {
      final authority = Uri.tryParse(uri)?.authority ?? '';
      if (authority.contains('docs')) return 'Google Drive';
      if (isLocalTree(uri)) {
        final label = displayName(uri);
        return label == 'Chosen folder' ? 'Device storage' : label;
      }
      return 'Cloud folder';
    }
    if (uri.startsWith('file://')) return 'App storage';
    return 'Device storage';
  }

  /// Copies a receipt that is still app-private or in a cloud folder into
  /// MediaStore, so it becomes visible in Files/gallery.
  Future<PublishedFile?> saveToDevice({
    required String uri,
    required String fileName,
    required String mimeType,
  }) async {
    if (uri.startsWith('content://media/')) {
      return PublishedFile(uri: uri, name: fileName);
    }
    if (uri.startsWith('file://')) {
      try {
        final file = File.fromUri(Uri.parse(uri));
        if (!await file.exists()) return null;
        return await publishToMediaStore(
          sourcePath: file.path,
          fileName: fileName,
          mimeType: mimeType,
        );
      } catch (_) {
        return null;
      }
    }
    if (!isCloudDocumentUri(uri)) return null;
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'saveDocumentToMediaStore',
        {'uri': uri, 'fileName': fileName, 'mimeType': mimeType},
      );
      if (result == null) return null;
      final savedUri = result['uri'] as String?;
      final name = result['name'] as String?;
      if (savedUri == null || name == null) return null;
      return PublishedFile(uri: savedUri, name: name);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Opens a delivered document with whatever app handles its type.
  ///
  /// Legacy receipts can still point at the old documents directory. Copy
  /// those files under the support directory first, where the FileProvider
  /// can serve them, so they stay openable after the publisher move.
  Future<bool> open(String uri) async {
    var target = uri;
    if (uri.startsWith('file://')) {
      try {
        final file = File.fromUri(Uri.parse(uri));
        if (await file.exists()) {
          final support = await getApplicationSupportDirectory();
          final cache = await getTemporaryDirectory();
          final path = file.path;
          if (!path.startsWith(support.path) && !path.startsWith(cache.path)) {
            final directory = Directory('${support.path}/LynkShare');
            await directory.create(recursive: true);
            final copy = File(
              '${directory.path}/${file.uri.pathSegments.last}',
            );
            if (!await copy.exists()) await file.copy(copy.path);
            target = copy.uri.toString();
          }
        }
      } catch (_) {
        // Keep the original URI; the native opener reports the real failure.
      }
    }
    final opened = await _channel.invokeMethod<bool>('open', {'uri': target});
    return opened ?? false;
  }

  /// A short, human name for a tree URI.
  ///
  /// `content://com.android.externalstorage.documents/tree/primary%3ADownload%2FLynk`
  /// reads as `Download / Lynk`.
  static String displayName(String treeUri) {
    final decoded = Uri.decodeFull(treeUri);
    final marker = decoded.indexOf('/tree/');
    if (marker < 0) return 'Chosen folder';
    var id = decoded.substring(marker + '/tree/'.length);
    final document = id.indexOf('/document/');
    if (document >= 0) id = id.substring(0, document);
    final colon = id.indexOf(':');
    final path = colon >= 0 ? id.substring(colon + 1) : id;
    if (path.isEmpty) return 'Device storage';
    return path.split('/').where((part) => part.isNotEmpty).join(' / ');
  }

  /// The MIME type a document should be created with, so that the system can
  /// open it again from the folder.
  static String mimeTypeFor(String fileName) {
    final dot = fileName.lastIndexOf('.');
    final extension = dot < 0 ? '' : fileName.substring(dot + 1).toLowerCase();
    switch (extension) {
      case 'pdf':
        return 'application/pdf';
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'mp4':
        return 'video/mp4';
      case 'mp3':
        return 'audio/mpeg';
      case 'wav':
        return 'audio/wav';
      case 'zip':
        return 'application/zip';
      case 'txt':
        return 'text/plain';
      case 'json':
        return 'application/json';
      case 'csv':
        return 'text/csv';
      case 'doc':
        return 'application/msword';
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'xls':
        return 'application/vnd.ms-excel';
      case 'xlsx':
        return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'ppt':
        return 'application/vnd.ms-powerpoint';
      case 'pptx':
        return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      default:
        return 'application/octet-stream';
    }
  }
}
