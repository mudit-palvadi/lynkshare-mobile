import '../protocol/lan_protocol.dart';

abstract class LanFreeSpaceProvider {
  /// Free bytes on the volume that owns [path], or null when the platform
  /// cannot answer.
  Future<int?> availableBytes(String path);
}

class LanSpacePreflight {
  LanSpacePreflight._();

  /// Keep this much room beyond the transfer for metadata, the final publish
  /// copy and normal device activity.
  static const int headroomBytes = 100 * 1024 * 1024;

  static int requiredBytes(int totalBytes) {
    LanCodec.require(totalBytes >= 0, 'Transfer bytes must be non-negative.');
    return totalBytes + headroomBytes;
  }

  /// Throws `E_NO_SPACE` when the target volume cannot hold the transfer plus
  /// headroom. An unknown size does not block the transfer.
  static void check({required int totalBytes, required int? availableBytes}) {
    if (availableBytes == null) return;
    final required = requiredBytes(totalBytes);
    if (availableBytes < required) {
      throw LanProtocolException(
        LanErrorCode.noSpace,
        'Not enough free space: $availableBytes bytes available, '
        '$required required.',
      );
    }
  }

  static Future<void> checkPath({
    required int totalBytes,
    required String path,
    required LanFreeSpaceProvider provider,
  }) async {
    check(
      totalBytes: totalBytes,
      availableBytes: await provider.availableBytes(path),
    );
  }
}
