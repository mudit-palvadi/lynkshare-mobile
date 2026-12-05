import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/file_size_formatter.dart';
import '../../data/discovery/lan_manual_address.dart';
import '../providers/nearby_send_notifier.dart';
import '../widgets/transfer_progress_details.dart';
import '../widgets/trust_peer_card.dart';

class NearbySendScreen extends ConsumerWidget {
  const NearbySendScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(nearbySendProvider);
    final busy =
        state.phase == NearbySendPhase.preparing ||
        state.phase == NearbySendPhase.pairing ||
        state.phase == NearbySendPhase.transferring;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Send nearby'),
        actions: [
          if (busy)
            IconButton(
              tooltip: 'Cancel',
              onPressed: () => ref.read(nearbySendProvider.notifier).cancel(),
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
                NearbySendPhase.idle => const _Pick(),
                NearbySendPhase.picked => _Picked(state: state),
                NearbySendPhase.scanning => _Scanning(state: state),
                NearbySendPhase.preparing => _Preparing(state: state),
                NearbySendPhase.pairing => _Pairing(state: state),
                NearbySendPhase.transferring => _Transferring(state: state),
                NearbySendPhase.completed => _Completed(state: state),
                NearbySendPhase.failed => _Failed(state: state),
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Pick extends ConsumerWidget {
  const _Pick();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = AppTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 40),
        Icon(Icons.near_me_rounded, size: 56, color: theme.primary),
        const SizedBox(height: 20),
        Text(
          'Send without the internet',
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        const Text(
          'Choose files, then pick a phone on the same Wi-Fi or hotspot.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 28),
        ElevatedButton.icon(
          onPressed: () => ref.read(nearbySendProvider.notifier).pickFiles(),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Choose files'),
        ),
      ],
    );
  }
}

class _Picked extends ConsumerWidget {
  const _Picked({required this.state});

  final NearbySendState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FileSummary(state: state),
        const SizedBox(height: 24),
        Text('Nearby devices', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (state.errorMessage != null) ...[
          Text(
            state.errorMessage!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 8),
        ],
        if (state.peers.isEmpty)
          const _NoPeers()
        else
          for (final peer in state.peers) _PeerTile(peer: peer),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => ref.read(nearbySendProvider.notifier).startScan(),
          icon: Icon(
            state.peers.isEmpty ? Icons.search_rounded : Icons.refresh_rounded,
          ),
          label: Text(
            state.peers.isEmpty ? 'Find nearby devices' : 'Scan again',
          ),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: () => _enterManualAddress(context, ref),
          icon: const Icon(Icons.keyboard_rounded),
          label: const Text('Enter address'),
        ),
      ],
    );
  }
}

class _Scanning extends ConsumerWidget {
  const _Scanning({required this.state});

  final NearbySendState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FileSummary(state: state),
        const SizedBox(height: 28),
        const Center(child: CircularProgressIndicator()),
        const SizedBox(height: 16),
        const Text(
          'Looking for phones near you...',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        const Text(
          'Ask the other person to open Receive nearby.',
          textAlign: TextAlign.center,
        ),
        if (state.peers.isNotEmpty) ...[
          const SizedBox(height: 20),
          for (final peer in state.peers) _PeerTile(peer: peer),
        ],
        const SizedBox(height: 20),
        OutlinedButton(
          onPressed: () => ref.read(nearbySendProvider.notifier).cancelScan(),
          child: const Text('Stop scanning'),
        ),
      ],
    );
  }
}

class _PeerTile extends ConsumerWidget {
  const _PeerTile({required this.peer});

  final NearbyPeer peer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: const Icon(Icons.phone_android_rounded),
        title: Text(peer.name),
        subtitle: Text(
          peer.isTrusted
              ? 'Trusted device - tap to send'
              : 'Tap to pair and send',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => ref.read(nearbySendProvider.notifier).selectPeer(peer),
      ),
    );
  }
}

class _NoPeers extends StatelessWidget {
  const _NoPeers();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          const Icon(Icons.wifi_find_rounded, size: 40),
          const SizedBox(height: 8),
          const Text(
            'No nearby devices yet. Make sure the receiver opened '
            'Receive nearby on the same Wi-Fi or hotspot.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _FileSummary extends ConsumerWidget {
  const _FileSummary({required this.state});

  final NearbySendState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = AppTheme.of(context);
    final total = state.files.fold<int>(0, (sum, file) => sum + file.size);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: theme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${state.files.length} file'
            '${state.files.length == 1 ? '' : 's'} '
            '(${FileSizeFormatter.format(total)})',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final file in state.files.take(4))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  const Icon(Icons.insert_drive_file_outlined, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          if (state.files.length > 4) Text('+${state.files.length - 4} more'),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () =>
                  ref.read(nearbySendProvider.notifier).pickFiles(),
              child: const Text('Change files'),
            ),
          ),
        ],
      ),
    );
  }
}

class _Preparing extends StatelessWidget {
  const _Preparing({required this.state});

  final NearbySendState state;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const SizedBox(height: 60),
        const CircularProgressIndicator(),
        const SizedBox(height: 24),
        Text(
          'Preparing files... ${(state.progress * 100).toStringAsFixed(0)}%',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 16),
        LinearProgressIndicator(value: state.progress.clamp(0, 1)),
        if (state.errorMessage != null) ...[
          const SizedBox(height: 16),
          Text(state.errorMessage!, textAlign: TextAlign.center),
        ],
      ],
    );
  }
}

class _Pairing extends ConsumerWidget {
  const _Pairing({required this.state});

  final NearbySendState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = AppTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Text(
          'Does ${state.selectedPeer?.name ?? 'the receiver'} show this code?',
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        if (state.errorMessage != null) ...[
          const SizedBox(height: 10),
          Text(state.errorMessage!, textAlign: TextAlign.center),
        ],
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
        const SizedBox(height: 16),
        const Text(
          'Compare both screens before continuing. A different code means '
          'someone may be intercepting the connection.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        ElevatedButton(
          onPressed: () => ref.read(nearbySendProvider.notifier).acceptCode(),
          child: const Text('Codes match'),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: () => ref.read(nearbySendProvider.notifier).rejectCode(),
          child: const Text("Codes don't match"),
        ),
      ],
    );
  }
}

class _Transferring extends ConsumerWidget {
  const _Transferring({required this.state});

  final NearbySendState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        const SizedBox(height: 60),
        const CircularProgressIndicator(),
        const SizedBox(height: 24),
        Text(
          'Sending to ${state.selectedPeer?.name ?? 'nearby device'}... '
          '${(state.progress * 100).toStringAsFixed(0)}%',
          style: Theme.of(context).textTheme.titleMedium,
          textAlign: TextAlign.center,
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
        const Text(
          'Keep this screen open until the receiver confirms.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        OutlinedButton(
          onPressed: () => ref.read(nearbySendProvider.notifier).cancel(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _Completed extends ConsumerWidget {
  const _Completed({required this.state});

  final NearbySendState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = AppTheme.of(context);
    final result = state.result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Icon(Icons.check_circle_rounded, size: 56, color: theme.secondary),
        const SizedBox(height: 16),
        Text(
          'Files sent',
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          '${result?.fileCount ?? state.files.length} file'
          '${(result?.fileCount ?? state.files.length) == 1 ? '' : 's'} '
          'delivered and verified'
          '${result == null ? '.' : ' (${FileSizeFormatter.format(result.totalBytes)}).'}',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        for (final file in state.files)
          ListTile(
            leading: const Icon(Icons.check_rounded),
            title: Text(
              file.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        if (state.selectedPeer != null) ...[
          const SizedBox(height: 8),
          TrustPeerCard(
            name: state.selectedPeer!.name,
            trusted: state.peerTrusted,
            onTrust: () => ref.read(nearbySendProvider.notifier).trustPeer(),
          ),
        ],
        const SizedBox(height: 16),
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

  final NearbySendState state;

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
        if (state.canResume) ...[
          ElevatedButton.icon(
            onPressed: () => ref.read(nearbySendProvider.notifier).resume(),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Resume transfer'),
          ),
          const SizedBox(height: 8),
          const Text(
            'Open Receive nearby on the other phone before resuming.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
        ],
        if (state.files.isNotEmpty) ...[
          ElevatedButton(
            onPressed: () =>
                ref.read(nearbySendProvider.notifier).tryAnotherDevice(),
            child: const Text('Try another device'),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: () async {
              final notifier = ref.read(nearbySendProvider.notifier);
              await notifier.reset();
              await notifier.pickFiles();
            },
            child: const Text('Choose files again'),
          ),
        ] else
          ElevatedButton(
            onPressed: () async {
              final notifier = ref.read(nearbySendProvider.notifier);
              await notifier.reset();
              await notifier.pickFiles();
            },
            child: const Text('Choose files again'),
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

Future<void> _enterManualAddress(BuildContext context, WidgetRef ref) async {
  final endpoint = await showDialog<LanEndpoint>(
    context: context,
    builder: (context) => const _ManualAddressDialog(),
  );
  if (endpoint == null) return;
  await ref.read(nearbySendProvider.notifier).selectManualPeer(endpoint);
}

class _ManualAddressDialog extends StatefulWidget {
  const _ManualAddressDialog();

  @override
  State<_ManualAddressDialog> createState() => _ManualAddressDialogState();
}

class _ManualAddressDialogState extends State<_ManualAddressDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final endpoint = LanAddressParser.parse(_controller.text.trim());
    if (endpoint == null) {
      setState(() {
        _error = 'Use an address like 192.168.1.5:45454.';
      });
      return;
    }
    Navigator.of(context).pop(endpoint);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Enter receiver address'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'The receiver shows this on the Receive nearby screen when '
            'discovery is unavailable.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'Address',
              hintText: '192.168.1.5:45454',
              errorText: _error,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(onPressed: _submit, child: const Text('Connect')),
      ],
    );
  }
}
