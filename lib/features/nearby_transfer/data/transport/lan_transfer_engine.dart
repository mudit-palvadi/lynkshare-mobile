import 'dart:math';
import 'dart:typed_data';

import '../protocol/lan_manifest.dart';
import '../protocol/lan_messages.dart';
import '../protocol/lan_protocol.dart';
import '../storage/lan_checkpoint.dart';
import '../storage/lan_chunk_bitmap.dart';
import '../storage/lan_file_publisher.dart';
import '../storage/lan_hash_store.dart';
import '../storage/lan_space_preflight.dart';
import '../storage/lan_staging_writer.dart';
import 'lan_message_inbox.dart';
import 'lan_secure_channel.dart';
import 'lan_transfer_preparer.dart';

class LanSendProgress {
  const LanSendProgress({
    required this.fileIndex,
    required this.fileCount,
    required this.bytesSent,
    required this.totalBytes,
  });

  final int fileIndex;
  final int fileCount;
  final int bytesSent;
  final int totalBytes;
}

class LanSendResult {
  const LanSendResult({
    required this.fileCount,
    required this.totalBytes,
    required this.root,
  });

  final int fileCount;
  final int totalBytes;
  final Uint8List root;
}

class LanReceiveProgress {
  const LanReceiveProgress({
    required this.fileIndex,
    required this.fileCount,
    required this.bytesReceived,
    required this.totalBytes,
  });

  final int fileIndex;
  final int fileCount;
  final int bytesReceived;
  final int totalBytes;
}

class LanReceiveResult {
  const LanReceiveResult({
    required this.fileCount,
    required this.totalBytes,
    required this.root,
    required this.published,
  });

  final int fileCount;
  final int totalBytes;
  final Uint8List root;
  final List<LanPublishedFile> published;
}

class LanSenderEngine {
  LanSenderEngine({required this.channel, required this.prepared});

  final LanSecureChannel channel;
  final PreparedLanTransfer prepared;

  Future<LanSendResult> run({
    void Function(LanSendProgress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final inbox = LanMessageInbox(channel.messages);
    try {
      await channel.send(prepared.offer);
      // A person reviews the file list before accepting; this must not use
      // the short handshake timeout.
      final acceptMessage = await inbox.next(
        timeout: LanLimits.offerReviewTimeout,
      );
      if (acceptMessage is LanError) {
        throw LanProtocolException(acceptMessage.code, acceptMessage.message);
      }
      if (acceptMessage is LanReject) {
        throw LanProtocolException(
          LanErrorCode.cancelled,
          'The receiver rejected the LAN transfer (${acceptMessage.reason.wire}).',
        );
      }
      if (acceptMessage is! LanAccept) {
        throw LanProtocolException(
          LanErrorCode.protocol,
          'Expected ACCEPT, got ${acceptMessage.type.wire}.',
        );
      }
      _checkTransferId(acceptMessage.transferId, prepared.offer.transferId);
      if (acceptMessage.fileIds.isEmpty) {
        throw LanProtocolException(
          LanErrorCode.cancelled,
          'The receiver accepted no files.',
        );
      }

      final acceptedFiles = <PreparedLanFile>[];
      var sentBytes = 0;
      final totalBytes = prepared.offer.files
          .where((file) => acceptMessage.fileIds.contains(file.id))
          .fold(0, (sum, file) => sum + file.size);

      for (
        var position = 0;
        position < acceptMessage.fileIds.length;
        position++
      ) {
        final fileId = acceptMessage.fileIds[position];
        if (fileId < 0 || fileId >= prepared.files.length) {
          throw LanProtocolException(
            LanErrorCode.protocol,
            'The receiver accepted an unknown file id $fileId.',
          );
        }
        final preparedFile = prepared.files[fileId];
        final offerFile = prepared.offer.files[fileId];

        for (
          var start = 0;
          start < preparedFile.hashes.length;
          start += LanLimits.maxHashesPerFrame
        ) {
          final end = min(
            start + LanLimits.maxHashesPerFrame,
            preparedFile.hashes.length,
          );
          await channel.send(
            LanHashes(
              fileId: fileId,
              fromChunk: start,
              hashes: preparedFile.hashes.sublist(start, end),
            ),
          );
        }

        var start = 0;
        if (offerFile.chunks > 0) {
          final state = await _nextFileState(inbox, fileId);
          start = _bitmapThrough(state.base, state.bitmap, offerFile.chunks);
        }

        var next = start;
        var acked = start;
        while (next < offerFile.chunks) {
          if (isCancelled?.call() ?? false) {
            await channel.send(
              LanCancel(
                transferId: prepared.offer.transferId,
                keepPartial: true,
              ),
            );
            throw LanProtocolException(
              LanErrorCode.cancelled,
              'The LAN send was cancelled.',
            );
          }
          while (next < offerFile.chunks &&
              next < acked + LanLimits.maxInFlightChunks) {
            final offset = next * prepared.offer.chunkSize;
            final length = _chunkLength(
              next,
              prepared.offer.chunkSize,
              offerFile.size,
            );
            final data = await preparedFile.source.readAt(offset, length);
            await channel.send(
              LanChunk(
                fileId: fileId,
                chunkIndex: next,
                flags: next == offerFile.chunks - 1 ? 1 : 0,
                data: data,
              ),
            );
            next++;
            sentBytes += length;
            onProgress?.call(
              LanSendProgress(
                fileIndex: position,
                fileCount: acceptMessage.fileIds.length,
                bytesSent: sentBytes,
                totalBytes: totalBytes,
              ),
            );
          }
          if (next >= offerFile.chunks) break;

          final message = await inbox.next(
            timeout: LanLimits.transferIdleTimeout,
          );
          if (message is LanError) {
            throw LanProtocolException(message.code, message.message);
          }
          if (message is LanCancel) {
            throw LanProtocolException(
              LanErrorCode.cancelled,
              'The receiver cancelled the LAN transfer.',
            );
          }
          if (message is LanAck && message.fileId == fileId) {
            acked = _bitmapThrough(
              max(acked, message.base),
              message.bitmap,
              offerFile.chunks,
            );
          }
        }

        await channel.send(LanFileEnd(fileId: fileId));
        await _waitForFileOk(inbox, fileId);
        acceptedFiles.add(preparedFile);
      }

      final completeMessage = await inbox.next(
        timeout: LanLimits.receiptTimeout,
      );
      if (completeMessage is LanError) {
        throw LanProtocolException(
          completeMessage.code,
          completeMessage.message,
        );
      }
      if (completeMessage is! LanComplete) {
        throw LanProtocolException(
          LanErrorCode.receipt,
          'Expected COMPLETE, got ${completeMessage.type.wire}.',
        );
      }
      _checkTransferId(completeMessage.transferId, prepared.offer.transferId);
      final expectedRoot = LanHasher.transferRoot([
        for (final file in acceptedFiles) file.root,
      ]);
      final expectedBytes = acceptedFiles.fold(
        0,
        (sum, file) => sum + file.source.length,
      );
      if (completeMessage.fileCount != acceptedFiles.length ||
          completeMessage.totalBytes != expectedBytes ||
          !_bytesEqual(completeMessage.root, expectedRoot)) {
        throw LanProtocolException(
          LanErrorCode.receipt,
          'The receiver receipt does not match the sent files.',
        );
      }
      return LanSendResult(
        fileCount: acceptedFiles.length,
        totalBytes: expectedBytes,
        root: expectedRoot,
      );
    } finally {
      await inbox.close();
    }
  }

  Future<LanFileState> _nextFileState(LanMessageInbox inbox, int fileId) async {
    while (true) {
      final message = await inbox.next(timeout: LanLimits.transferIdleTimeout);
      if (message is LanError) {
        throw LanProtocolException(message.code, message.message);
      }
      if (message is LanCancel) {
        throw LanProtocolException(
          LanErrorCode.cancelled,
          'The receiver cancelled the LAN transfer.',
        );
      }
      if (message is LanFileState && message.fileId == fileId) {
        return message;
      }
    }
  }

  Future<void> _waitForFileOk(LanMessageInbox inbox, int fileId) async {
    while (true) {
      final message = await inbox.next(timeout: LanLimits.receiptTimeout);
      if (message is LanError) {
        throw LanProtocolException(message.code, message.message);
      }
      if (message is LanCancel) {
        throw LanProtocolException(
          LanErrorCode.cancelled,
          'The receiver cancelled the LAN transfer.',
        );
      }
      if (message is LanFileOk && message.fileId == fileId) return;
    }
  }
}

class LanReceiverEngine {
  LanReceiverEngine({
    required this.channel,
    required this.store,
    required this.publisher,
    required this.peerId,
    this.freeSpace,
  });

  final LanSecureChannel channel;
  final LanCheckpointStore store;
  final LanFilePublisher publisher;
  final String peerId;
  final LanFreeSpaceProvider? freeSpace;

  Future<LanReceiveResult> run({
    required Future<bool> Function(LanOffer offer) onOffer,
    void Function(LanReceiveProgress progress)? onProgress,
  }) async {
    final inbox = LanMessageInbox(channel.messages);
    try {
      final offerMessage = await inbox.next(
        timeout: LanLimits.handshakeTimeout,
      );
      if (offerMessage is! LanOffer) {
        throw LanProtocolException(
          LanErrorCode.protocol,
          'Expected OFFER, got ${offerMessage.type.wire}.',
        );
      }
      LanManifestValidator.validateOffer(offerMessage);
      final offer = offerMessage;

      if (freeSpace != null) {
        try {
          await LanSpacePreflight.checkPath(
            totalBytes: offer.totalBytes,
            path: store.root.path,
            provider: freeSpace!,
          );
        } on LanProtocolException {
          await channel.send(const LanReject(reason: LanRejectReason.noSpace));
          rethrow;
        }
      }

      if (!await onOffer(offer)) {
        await channel.send(const LanReject(reason: LanRejectReason.user));
        throw LanProtocolException(
          LanErrorCode.cancelled,
          'The receiver declined the LAN transfer.',
        );
      }

      final fileIds = [for (final file in offer.files) file.id];
      await channel.send(
        LanAccept(transferId: offer.transferId, fileIds: fileIds),
      );

      var checkpoint = await store.load(offer.transferId);
      if (checkpoint == null ||
          checkpoint.peerId != peerId ||
          !_matches(checkpoint, offer)) {
        if (checkpoint != null) await store.delete(offer.transferId);
        checkpoint = LanSessionCheckpoint(
          transferId: offer.transferId,
          peerId: peerId,
          createdAt: DateTime.now().toUtc(),
          chunkSize: offer.chunkSize,
          files: [
            for (final file in offer.files)
              LanCheckpointFile(
                id: file.id,
                name: file.name,
                size: file.size,
                mime: file.mime,
                chunks: file.chunks,
                root: file.root,
                partName: '${file.id}.part',
                hashesName: '${file.id}.bin',
                bitmap: LanChunkBitmap(file.chunks),
                durableBytes: 0,
              ),
          ],
        );
        await store.save(checkpoint);
      }

      final files = [...checkpoint.files];
      final published = <LanPublishedFile>[];
      var receivedBytes = 0;
      for (var fileIndex = 0; fileIndex < offer.files.length; fileIndex++) {
        final fileMeta = offer.files[fileIndex];
        var file = files[fileMeta.id];
        final hashes = <Uint8List>[];
        if (fileMeta.chunks > 0) {
          while (hashes.length < fileMeta.chunks) {
            final message = await inbox.next(
              timeout: LanLimits.transferIdleTimeout,
            );
            if (message is LanError) {
              throw LanProtocolException(message.code, message.message);
            }
            if (message is LanCancel) {
              throw LanProtocolException(
                LanErrorCode.cancelled,
                'The sender cancelled the LAN transfer.',
              );
            }
            if (message is! LanHashes || message.fileId != fileMeta.id) {
              throw LanProtocolException(
                LanErrorCode.protocol,
                'Expected HASHES for file ${fileMeta.id}.',
              );
            }
            if (message.fromChunk != hashes.length) {
              throw LanProtocolException(
                LanErrorCode.protocol,
                'HASHES frames arrived out of order.',
              );
            }
            hashes.addAll(message.hashes);
          }
          if (hashes.length != fileMeta.chunks ||
              !_bytesEqual(LanHasher.rootOfHashes(hashes), fileMeta.root)) {
            await channel.send(
              const LanError(
                code: LanErrorCode.hash,
                message: 'The sender hash list is invalid.',
                retryable: false,
              ),
            );
            throw LanProtocolException(
              LanErrorCode.hash,
              'The sender hash list is invalid.',
            );
          }
          await LanHashStore.write(
            store.hashesFile(offer.transferId, fileMeta.id),
            hashes,
          );
        }

        final writer = await LanStagingWriter.open(
          store: store,
          transferId: offer.transferId,
          file: file,
          chunkSize: offer.chunkSize,
          hashes: hashes,
        );

        if (fileMeta.chunks > 0) {
          await channel.send(
            LanFileState(
              fileId: fileMeta.id,
              base: writer.bitmap.contiguousCount,
              bitmap: Uint8List(1),
            ),
          );
        }

        var sinceAck = 0;
        while (true) {
          final message = await inbox.next(
            timeout: LanLimits.transferIdleTimeout,
          );
          if (message is LanError) {
            throw LanProtocolException(message.code, message.message);
          }
          if (message is LanCancel) {
            throw LanProtocolException(
              LanErrorCode.cancelled,
              'The sender cancelled the LAN transfer.',
            );
          }
          if (message is LanChunk && message.fileId == fileMeta.id) {
            await writer.writeChunk(message.chunkIndex, message.data);
            receivedBytes += message.data.length;
            onProgress?.call(
              LanReceiveProgress(
                fileIndex: fileIndex,
                fileCount: offer.files.length,
                bytesReceived: receivedBytes,
                totalBytes: offer.totalBytes,
              ),
            );
            sinceAck++;
            if (sinceAck >= LanLimits.ackBatchChunks) {
              await writer.flush();
              files[fileMeta.id] = writer.snapshot();
              await store.save(checkpoint.copyWith(files: files));
              await _sendAck(writer);
              sinceAck = 0;
            }
          } else if (message is LanFileEnd && message.fileId == fileMeta.id) {
            break;
          } else {
            throw LanProtocolException(
              LanErrorCode.protocol,
              'Unexpected ${message.type.wire} while receiving file ${fileMeta.id}.',
            );
          }
        }

        await writer.flush();
        files[fileMeta.id] = writer.snapshot();
        await store.save(checkpoint.copyWith(files: files));
        if (fileMeta.chunks > 0) await _sendAck(writer);
        if (!await writer.verify()) {
          await writer.close();
          await channel.send(
            const LanError(
              code: LanErrorCode.hash,
              message: 'A received file did not verify.',
              retryable: false,
            ),
          );
          throw LanProtocolException(
            LanErrorCode.hash,
            'A received file did not verify.',
          );
        }
        await writer.close();

        final result = await publisher.publish(
          sourcePath: store.partFile(offer.transferId, fileMeta.id).path,
          fileName: fileMeta.name,
          mimeType: fileMeta.mime,
        );
        final part = store.partFile(offer.transferId, fileMeta.id);
        if (await part.exists()) await part.delete();
        file = file.copyWith(savedName: result.savedName);
        files[fileMeta.id] = file;
        await store.save(checkpoint.copyWith(files: files));
        published.add(result);
        await channel.send(
          LanFileOk(
            fileId: fileMeta.id,
            savedName: result.savedName,
            bytes: fileMeta.size,
          ),
        );
      }

      final root = LanHasher.transferRoot([
        for (final file in offer.files) file.root,
      ]);
      final totalBytes = offer.totalBytes;
      await channel.send(
        LanComplete(
          transferId: offer.transferId,
          fileCount: offer.files.length,
          totalBytes: totalBytes,
          root: root,
        ),
      );
      await store.delete(offer.transferId);
      return LanReceiveResult(
        fileCount: offer.files.length,
        totalBytes: totalBytes,
        root: root,
        published: List<LanPublishedFile>.unmodifiable(published),
      );
    } finally {
      await inbox.close();
    }
  }

  Future<void> _sendAck(LanStagingWriter writer) => channel.send(
    LanAck(
      fileId: writer.file.id,
      base: writer.bitmap.contiguousCount,
      bitmap: Uint8List(1),
    ),
  );
}

int _bitmapThrough(int base, Uint8List bitmap, int chunks) {
  var through = min(base, chunks);
  for (var index = 0; index < bitmap.length * 8; index++) {
    final set = (bitmap[index >> 3] & (1 << (index & 7))) != 0;
    if (!set) break;
    through = min(base + index + 1, chunks);
  }
  return through;
}

int _chunkLength(int index, int chunkSize, int size) {
  final count = LanHasher.chunkCount(size, chunkSize);
  if (index == count - 1) return size - index * chunkSize;
  return chunkSize;
}

bool _matches(LanSessionCheckpoint checkpoint, LanOffer offer) {
  if (checkpoint.chunkSize != offer.chunkSize ||
      checkpoint.files.length != offer.files.length) {
    return false;
  }
  for (var index = 0; index < offer.files.length; index++) {
    final file = offer.files[index];
    final stored = checkpoint.files[index];
    if (stored.id != file.id ||
        stored.size != file.size ||
        stored.chunks != file.chunks ||
        !_bytesEqual(stored.root, file.root)) {
      return false;
    }
  }
  return true;
}

void _checkTransferId(Uint8List actual, Uint8List expected) {
  if (!_bytesEqual(actual, expected)) {
    throw LanProtocolException(
      LanErrorCode.protocol,
      'The transfer id does not match the offer.',
    );
  }
}

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}
