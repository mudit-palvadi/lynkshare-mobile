import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/services/download_folder_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/file_size_formatter.dart';
import '../../data/discovery/lan_platform_service.dart';
import '../../data/storage/lan_file_publisher.dart';
import '../providers/nearby_receive_notifier.dart';
import '../widgets/transfer_progress_details.dart';
import '../widgets/trust_peer_card.dart';

class NearbyReceiveScreen extends ConsumerStatefulWidget {
  const NearbyReceiveScreen({super.key});

  @override
  ConsumerState<NearbyReceiveScreen> createState() =>
      _NearbyReceiveScreenState();
}

class _NearbyReceiveScreenState extends ConsumerState<NearbyReceiveScreen> {
  bool _stopped = false;
  late final LanPlatform _platform;

  Future<void> _stopReceiving() async {
    setState(() => _stopped = true);
    await ref.read(nearbyVisibilityProvider.notifier).setVisible(false);
    await ref.read(nearbyReceiveProvider.notifier).cancel();
  }

  Future<void> _startReceiving() async {
    setState(() => _stopped = false);
    await ref.read(nearbyVisibilityProvider.notifier).setVisible(true);
    await ref.read(nearbyReceiveProvider.notifier).start();
  }

  @override
  void initState() {
    super.initState();
    _platform = ref.read(lanPlatformProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_platform.setKeepScreenOn(true));
        ref.read(nearbyVisibilityProvider.notifier).setVisible(true);
        ref.read(nearbyReceiveProvider.notifier).start();
      }
    });
  }

  @override
  void dispose() {
    unawaited(_platform.setKeepScreenOn(false));
    super.dispose();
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
              onPressed: _stopReceiving,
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
                NearbyReceivePhase.idle when _stopped => _Stopped(
                  onStart: _startReceiving,
                ),
                NearbyReceivePhase.idle ||
                NearbyReceivePhase.starting => const _Starting(),
                NearbyReceivePhase.waiting => _Waiting(
                  state: state,
                  onStop: _stopReceiving,
                ),
                NearbyReceivePhase.pairing => _Pairing(state: state),
                NearbyReceivePhase.offer => _Offer(state: state),
                NearbyReceivePhase.transferring => _Transferring(
                  state: state,
                  onStop: _stopReceiving,
                ),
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

class _Stopped extends StatelessWidget {
  const _Stopped({required this.onStart});

  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const SizedBox(height: 60),
      const Icon(Icons.wifi_tethering_off_rounded, size: 56),
      const SizedBox(height: 16),
      Text(
        'Nearby receiving is off',
        style: Theme.of(context).textTheme.titleLarge,
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 8),
      const Text(
        'Other phones cannot find this device.',
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 24),
      ElevatedButton(onPressed: onStart, child: const Text('Start receiving')),
    ],
  );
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

class _Waiting extends StatelessWidget {
  const _Waiting({required this.state, required this.onStop});

  final NearbyReceiveState state;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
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
          'New senders will show a matching code here. Trusted devices skip it.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        const Text(
          'Keep this screen open while the other phone finds this device.',
          textAlign: TextAlign.center,
        ),
        if (state.errorMessage != null) ...[
          const SizedBox(height: 12),
          Text(
            state.errorMessage!,
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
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
        ] else ...[
          const SizedBox(height: 16),
          const Text(
            'No Wi-Fi or hotspot address was found. Check that Wi-Fi or the '
            'hotspot is on, then wait a few seconds.',
            textAlign: TextAlign.center,
          ),
        ],
        const SizedBox(height: 28),
        OutlinedButton(onPressed: onStop, child: const Text('Stop receiving')),
      ],
    );
  }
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
          child: FittedBox(
            fit: BoxFit.scaleDown,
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
        ),
        const SizedBox(height: 20),
        const Text(
          'Check that the sender shows the same code. The transfer can start '
          'when both match.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            const Flexible(
              child: Text(
                'Waiting for the sender to confirm',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
        const SizedBox(height: 28),
        OutlinedButton(
          onPressed: () =>
              ref.read(nearbyReceiveProvider.notifier).cancelRequest(),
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
          onPressed: () {
            ref.read(nearbyReceiveProvider.notifier).acceptOffer();
          },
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

class _Transferring extends StatelessWidget {
  const _Transferring({required this.state, required this.onStop});

  final NearbyReceiveState state;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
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
        const SizedBox(height: 12),
        TransferProgressDetails(
          fileIndex: state.fileIndex,
          fileCount: state.fileCount,
          bytesTransferred: state.bytesTransferred,
          totalBytes: state.totalBytes,
          bytesPerSecond: state.bytesPerSecond,
          etaSeconds: state.etaSeconds,
        ),
        const SizedBox(height: 24),
        Text(
          'Keep this screen open. If the connection drops, the transfer '
          'can resume.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        OutlinedButton(onPressed: onStop, child: const Text('Cancel')),
      ],
    );
  }
}

class _Completed extends ConsumerWidget {
  const _Completed({required this.state});

  final NearbyReceiveState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
          'All files were received and verified. Tap one to open it.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        for (final file in state.published)
          ListTile(
            leading: const Icon(Icons.check_rounded),
            title: Text(file.savedName),
            subtitle: Text(DownloadFolderService.locationLabel(file.uri)),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (DownloadFolderService.needsSaveToDevice(file.uri))
                  IconButton(
                    tooltip: 'Save to device',
                    onPressed: () => _saveReceived(context, file),
                    icon: const Icon(Icons.download_rounded),
                  ),
                const Icon(Icons.open_in_new_rounded),
              ],
            ),
            onTap: () => _openReceived(context, file),
          ),
        if (state.peerId != null && state.peerName != null) ...[
          const SizedBox(height: 8),
          TrustPeerCard(
            name: state.peerName!,
            trusted: state.peerTrusted,
            autoAccept: state.peerAutoAccept,
            onTrust: () => ref.read(nearbyReceiveProvider.notifier).trustPeer(),
            onAlwaysTrust: () => ref
                .read(nearbyReceiveProvider.notifier)
                .trustPeer(autoAccept: true),
          ),
        ],
        const SizedBox(height: 20),
        ElevatedButton(
          onPressed: () async {
            await ref.read(nearbyReceiveProvider.notifier).resetToIdle();
            if (context.mounted) context.go('/home');
          },
          child: const Text('Done'),
        ),
      ],
    );
  }
}

Future<void> _openReceived(BuildContext context, LanPublishedFile file) async {
  var opened = false;
  try {
    opened = await DownloadFolderService().open(file.uri);
  } catch (_) {
    opened = false;
  }
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No app could open this file.')),
    );
  }
}

Future<void> _saveReceived(BuildContext context, LanPublishedFile file) async {
  final saved = await DownloadFolderService().saveToDevice(
    uri: file.uri,
    fileName: file.savedName,
    mimeType: DownloadFolderService.mimeTypeFor(file.savedName),
  );
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        saved == null
            ? 'Could not save this file to the device.'
            : 'Saved to ${DownloadFolderService.locationLabel(saved.uri)}.',
      ),
    ),
  );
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
          onPressed: () async {
            await ref.read(nearbyVisibilityProvider.notifier).setVisible(true);
            await ref.read(nearbyReceiveProvider.notifier).start();
          },
          child: const Text('Try again'),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: () async {
            await ref.read(nearbyReceiveProvider.notifier).resetToIdle();
            if (context.mounted) context.go('/home');
          },
          child: const Text('Back to Home'),
        ),
      ],
    );
  }
}
