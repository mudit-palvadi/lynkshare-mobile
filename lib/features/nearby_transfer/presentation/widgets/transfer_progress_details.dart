import 'package:flutter/material.dart';

import '../../../../core/utils/file_size_formatter.dart';

/// Current file, bytes, speed and ETA for a running nearby transfer.
class TransferProgressDetails extends StatelessWidget {
  const TransferProgressDetails({
    super.key,
    required this.fileIndex,
    required this.fileCount,
    required this.bytesTransferred,
    required this.totalBytes,
    required this.bytesPerSecond,
    required this.etaSeconds,
  });

  final int fileIndex;
  final int fileCount;
  final int bytesTransferred;
  final int totalBytes;
  final int bytesPerSecond;
  final int etaSeconds;

  @override
  Widget build(BuildContext context) {
    if (fileCount <= 0 && totalBytes <= 0) {
      return const SizedBox.shrink();
    }
    final style = Theme.of(context).textTheme.bodySmall;
    final currentFile = (fileIndex + 1).clamp(1, fileCount > 0 ? fileCount : 1);
    return Column(
      children: [
        if (fileCount > 0)
          Text(
            'File $currentFile of $fileCount',
            textAlign: TextAlign.center,
            style: style,
          ),
        if (totalBytes > 0) ...[
          const SizedBox(height: 2),
          Text(
            '${FileSizeFormatter.format(bytesTransferred)} of '
            '${FileSizeFormatter.format(totalBytes)}',
            textAlign: TextAlign.center,
            style: style,
          ),
        ],
        const SizedBox(height: 2),
        Text(
          bytesPerSecond > 0
              ? '${FileSizeFormatter.format(bytesPerSecond)}/s'
                    ' · ETA ${_formatEta(etaSeconds)}'
              : 'Calculating speed...',
          textAlign: TextAlign.center,
          style: style,
        ),
      ],
    );
  }

  String _formatEta(int seconds) {
    if (seconds <= 0) return '0s';
    if (seconds < 60) return '${seconds}s';
    final minutes = seconds ~/ 60;
    final remainder = seconds % 60;
    return remainder == 0 ? '${minutes}m' : '${minutes}m ${remainder}s';
  }
}
