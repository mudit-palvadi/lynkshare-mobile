import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/file_size_formatter.dart';
import '../providers/nearby_receive_notifier.dart';

class NearbyReceiveScreen extends ConsumerStatefulWidget {
  const NearbyReceiveScreen({super.key});

  @override
  ConsumerState<NearbyReceiveScreen> createState() =>
      _NearbyReceiveScreenState();
}

class _NearbyReceiveScreenState extends ConsumerState<NearbyReceiveScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(nearbyReceiveProvider.notifier).start();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(nearbyReceiveProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Receive nearby'),
        actions: [
          if (state.phase == NearbyReceivePhase.waiting ||
              state.phase == NearbyReceivePhase.offer)
            IconButton(
              tooltip: 'Cancel',
              onPressed: () =>
                  ref.read(nearbyReceiveProvider.notifier).cancel(),
              icon: const Icon(Icons.close_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: switch (state.phase) {
                NearbyReceivePhase.idle ||
                NearbyReceivePhase.starting => const _Starting(),
                NearbyReceivePhase.waiting => _Waiting(state: state),
                NearbyReceivePhase.pairing => _Pairing(state: state),
                NearbyReceivePhase.offer => _Offer(state: state),
                NearbyReceivePhase.transferring => _Transferring(state: state),
                NearbyReceivePhase.completed => _Completed(state: state),
                NearbyReceivePhase.failed => _Failed(state: state),
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Starting extends StatelessWidget {
  const _Starting();

  @override
  Widget build(BuildContext context) => const Column(
    children: [
      SizedBox(height: 80),
      CircularProgressIndicator(),
      SizedBox(height: 20),
      Text('Starting the nearby receiver...'),
    ],
  );
}

class _Waiting extends ConsumerWidget {
  const _Waiting({required this.state});

  final NearbyReceiveState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 60),
        const CircularProgressIndicator(),
        const SizedBox(height: 24),
        Text(
          'Waiting for a nearby sender',
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(
          state.deviceName == null
              ? 'Both phones must be on the same Wi-Fi or hotspot.'
              : '${state.deviceName} is visible on this network.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        const Text(
          'A matching code will appear here when a sender selects this device.',
          textAlign: TextAlign.center,
        ),
        if (state.qrUri != null) ...[
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: () => _showPairingQr(context, state.qrUri!),
            icon: const Icon(Icons.qr_code_2_rounded),
            label: const Text('Show pairing QR'),
          ),
        ],
        if (state.connectionAddress != null) ...[
          const SizedBox(height: 20),
          const Text(
            "Sender can't find this phone in the list?",
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          SelectableText(
            state.connectionAddress!,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          const Text(
            'Enter the address on the sender screen.',
            textAlign: TextAlign.center,
          ),
        ],
        const SizedBox(height: 28),
        OutlinedButton(
          onPressed: () => ref.read(nearbyReceiveProvider.notifier).cancel(),
          child: const Text('Stop receiving'),
        ),
      ],
    );
  }
}

Future<void> _showPairingQr(BuildContext context, String uri) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Scan this QR'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(12),
            // qr_flutter uses a LayoutBuilder, which cannot report intrinsics
            // to the dialog's measurement pass.
            child: SizedBox.square(
              dimension: 240,
              child: QrImageView(
                data: uri,
                version: QrVersions.auto,
                size: 240,
                backgroundColor: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'On the sender: Send nearby > Scan QR.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}

class _Pairing extends ConsumerWidget {
  const _Pairing({required this.state});

  final NearbyReceiveState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = AppTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Text(
          '${state.peerName ?? 'A device'} wants to pair',
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
          decoration: BoxDecoration(
            color: theme.cardBg,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: theme.border),
          ),
          child: Text(
            state.pairingCode ?? '------',
            style: Theme.of(context).textTheme.displaySmall?.copyWith(
              letterSpacing: 8,
              fontWeight: FontWeight.w700,
              color: theme.primary,
            ),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'Check that the sender shows the same code. The transfer can start '
          'when both match.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text('Waiting for the sender to confirm'),
          ],
        ),
        const SizedBox(height: 28),
        OutlinedButton(
          onPressed: () => ref.read(nearbyReceiveProvider.notifier).cancel(),
          child: const Text('Cancel pairing'),
        ),
      ],
    );
  }
}

class _Offer extends ConsumerWidget {
  const _Offer({required this.state});

  final NearbyReceiveState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offer = state.offer!;
    final theme = AppTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Incoming files', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(
          '${offer.fileCount} file${offer.fileCount == 1 ? '' : 's'} '
          '(${FileSizeFormatter.format(offer.totalBytes)})',
        ),
        const SizedBox(height: 20),
        Container(
          constraints: const BoxConstraints(maxHeight: 260),
          decoration: BoxDecoration(
            color: theme.cardBg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: theme.border),
          ),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: offer.files.length,
            itemBuilder: (context, index) {
              final file = offer.files[index];
              return ListTile(
                dense: true,
                leading: const Icon(Icons.insert_drive_file_outlined),
                title: Text(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Text(FileSizeFormatter.format(file.size)),
              );
            },
          ),
        ),
        const SizedBox(height: 24),
        ElevatedButton(
          onPressed: () =>
              ref.read(nearbyReceiveProvider.notifier).acceptOffer(),
          child: const Text('Accept transfer'),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: () =>
              ref.read(nearbyReceiveProvider.notifier).declineOffer(),
          child: const Text('Decline'),
        ),
      ],
    );
  }
}

class _Transferring extends ConsumerWidget {
  const _Transferring({required this.state});

  final NearbyReceiveState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        const SizedBox(height: 60),
        const CircularProgressIndicator(),
        const SizedBox(height: 24),
        Text(
          'Receiving files... ${(state.progress * 100).toStringAsFixed(0)}%',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 16),
        LinearProgressIndicator(value: state.progress.clamp(0, 1)),
        const SizedBox(height: 24),
        Text(
          'Keep this screen open. If the connection drops, the transfer '
          'can resume.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        OutlinedButton(
          onPressed: () => ref.read(nearbyReceiveProvider.notifier).cancel(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _Completed extends StatelessWidget {
  const _Completed({required this.state});

  final NearbyReceiveState state;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Icon(Icons.check_circle_rounded, size: 56, color: theme.secondary),
        const SizedBox(height: 16),
        Text(
          'Transfer completed successfully',
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        const Text(
          'All files were received and verified.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        for (final file in state.published)
          ListTile(
            leading: const Icon(Icons.check_rounded),
            title: Text(file.savedName),
          ),
        const SizedBox(height: 20),
        ElevatedButton(
          onPressed: () => context.go('/home'),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _Failed extends ConsumerWidget {
  const _Failed({required this.state});

  final NearbyReceiveState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        const SizedBox(height: 60),
        const Icon(Icons.error_outline_rounded, size: 56),
        const SizedBox(height: 16),
        Text(
          state.errorMessage ?? 'Nearby transfer failed.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        ElevatedButton(
          onPressed: () => ref.read(nearbyReceiveProvider.notifier).start(),
          child: const Text('Try again'),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: () => context.go('/home'),
          child: const Text('Back to Home'),
        ),
      ],
    );
  }
}
