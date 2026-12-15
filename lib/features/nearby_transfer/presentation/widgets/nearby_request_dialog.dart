import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/file_size_formatter.dart';
import '../providers/nearby_receive_notifier.dart';

/// Pairing/offer request shown while the app is open outside Receive nearby.
class NearbyRequestDialog extends ConsumerStatefulWidget {
  const NearbyRequestDialog({super.key, required this.router});

  final GoRouter router;

  @override
  ConsumerState<NearbyRequestDialog> createState() =>
      _NearbyRequestDialogState();
}

class _NearbyRequestDialogState extends ConsumerState<NearbyRequestDialog> {
  bool _closed = false;

  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  void _acceptOffer() {
    final accepted = ref.read(nearbyReceiveProvider.notifier).acceptOffer();
    _close();
    if (!accepted) return;
    // Let the dialog leave the stack before pushing the progress screen, so a
    // late phase notification cannot pop the wrong route.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.router.push('/nearby-receive');
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<NearbyReceiveState>(nearbyReceiveProvider, (previous, next) {
      if (next.phase != NearbyReceivePhase.pairing &&
          next.phase != NearbyReceivePhase.offer) {
        _close();
      }
    });
    final state = ref.watch(nearbyReceiveProvider);
    if (state.phase == NearbyReceivePhase.pairing) {
      return PopScope(canPop: false, child: _PairingRequest(state: state));
    }
    if (state.phase == NearbyReceivePhase.offer) {
      return PopScope(
        canPop: false,
        child: _OfferRequest(state: state, onAccept: _acceptOffer),
      );
    }
    return const SizedBox.shrink();
  }
}

class _PairingRequest extends ConsumerWidget {
  const _PairingRequest({required this.state});

  final NearbyReceiveState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = AppTheme.of(context);
    return AlertDialog(
      scrollable: true,
      title: const Text('Nearby pairing request'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${state.peerName ?? 'A nearby device'} wants to send files.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
            decoration: BoxDecoration(
              color: theme.cardBg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: theme.border),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                state.pairingCode ?? '------',
                style: Theme.of(context).textTheme.displaySmall?.copyWith(
                  letterSpacing: 8,
                  fontWeight: FontWeight.w700,
                  color: theme.primary,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Check that the sender shows the same code. The transfer starts '
            'after they confirm.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () =>
              ref.read(nearbyReceiveProvider.notifier).cancelRequest(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _OfferRequest extends ConsumerWidget {
  const _OfferRequest({required this.state, required this.onAccept});

  final NearbyReceiveState state;
  final VoidCallback onAccept;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offer = state.offer;
    if (offer == null) return const SizedBox.shrink();
    return AlertDialog(
      scrollable: true,
      title: const Text('Incoming files'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${state.peerName ?? 'A nearby device'} wants to send '
            '${offer.fileCount} file${offer.fileCount == 1 ? '' : 's'} '
            '(${FileSizeFormatter.format(offer.totalBytes)}).',
          ),
          const SizedBox(height: 12),
          for (final file in offer.files.take(6))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.insert_drive_file_outlined),
              title: Text(
                file.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Text(FileSizeFormatter.format(file.size)),
            ),
          if (offer.files.length > 6)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'and ${offer.files.length - 6} more '
                'file${offer.files.length - 6 == 1 ? '' : 's'}',
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () =>
              ref.read(nearbyReceiveProvider.notifier).declineOffer(),
          child: const Text('Decline'),
        ),
        ElevatedButton(
          onPressed: onAccept,
          child: const Text('Accept transfer'),
        ),
      ],
    );
  }
}
