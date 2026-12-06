import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/config_service.dart';
import '../../../../core/providers/ad_consent_provider.dart';
import '../../../../core/theme/theme_mode_provider.dart';
import '../../../nearby_transfer/presentation/providers/nearby_receive_notifier.dart';
import '../../../nearby_transfer/presentation/providers/nearby_send_notifier.dart';
import '../../../nearby_transfer/presentation/widgets/nearby_visibility_card.dart';
import '../providers/home_navigation_provider.dart';
import '../widgets/download_folder_tile.dart';

class HomeSettingsScreen extends ConsumerWidget {
  const HomeSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = ref.watch(homeVersionProvider).asData?.value ?? '';
    final consent = ref.watch(adConsentProvider);
    final mode = ref.watch(themeModeProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text('Appearance', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.contrast),
              title: const Text('Theme'),
              subtitle: Text(_themeLabel(mode)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showDialog<void>(
                context: context,
                builder: (context) => SimpleDialog(
                  title: const Text('Theme'),
                  children: [
                    for (final choice in ThemeMode.values)
                      SimpleDialogOption(
                        onPressed: () {
                          ref.read(themeModeProvider.notifier).select(choice);
                          Navigator.of(context).pop();
                        },
                        child: Row(
                          children: [
                            Expanded(child: Text(_themeLabel(choice))),
                            if (mode == choice) const Icon(Icons.check),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            Text('Saved files', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text('Choose where received files are saved.'),
            const SizedBox(height: 20),
            const DownloadFolderTile(),
            const SizedBox(height: 24),
            Text('Nearby', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text(
              'Let phones on this Wi-Fi find this phone while the app is open.',
            ),
            const SizedBox(height: 16),
            const NearbyVisibilityCard(),
            const SizedBox(height: 8),
            const _ResetNearbyIdentityTile(),
            if (consent.privacyOptionsRequired) ...[
              const SizedBox(height: 24),
              OutlinedButton.icon(
                onPressed: consent.busy
                    ? null
                    : () => ref
                          .read(adConsentProvider.notifier)
                          .showPrivacyOptions(),
                icon: const Icon(Icons.privacy_tip_outlined),
                label: const Text('Ad privacy options'),
              ),
            ],
            const SizedBox(height: 32),
            Center(
              child: GestureDetector(
                onTap: !kDebugMode
                    ? null
                    : () {
                        if (ref
                            .read(diagnosticTapProvider.notifier)
                            .registerTap()) {
                          showDialog<void>(
                            context: context,
                            builder: (_) => const _DiagnosticDialog(),
                          );
                        }
                      },
                child: Text(version),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _themeLabel(ThemeMode mode) => switch (mode) {
  ThemeMode.light => 'Light',
  ThemeMode.dark => 'Dark',
  ThemeMode.system => 'System',
};

class _ResetNearbyIdentityTile extends ConsumerWidget {
  const _ResetNearbyIdentityTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.badge_outlined),
      title: const Text('Reset nearby identity'),
      subtitle: const Text(
        'Use this if both phones show the same LynkShare name or pairing says '
        'they share an identity.',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _confirmReset(context, ref),
    );
  }

  Future<void> _confirmReset(BuildContext context, WidgetRef ref) async {
    final receivePhase = ref.read(nearbyReceiveProvider).phase;
    final sendPhase = ref.read(nearbySendProvider).phase;
    final busy =
        receivePhase == NearbyReceivePhase.transferring ||
        sendPhase == NearbySendPhase.preparing ||
        sendPhase == NearbySendPhase.pairing ||
        sendPhase == NearbySendPhase.transferring;
    if (busy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Finish or cancel the current transfer first.'),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset nearby identity?'),
        content: const Text(
          'This phone will get a new LynkShare name. The other phone can '
          'still pair with the matching code. Use this when both phones were '
          'cloned from the same app data.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Reset identity'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final identityStore = ref.read(lanIdentityStoreProvider);
    final oldIdentity = await identityStore.loadOrCreate();
    await ref.read(lanTrustedDeviceStoreProvider).remove(oldIdentity.id);
    await identityStore.clear();
    await ref.read(nearbySendProvider.notifier).resetIdentity();

    final wasVisible = ref.read(nearbyVisibilityProvider);
    final receive = ref.read(nearbyReceiveProvider.notifier);
    await receive.cancel();
    if (wasVisible) await receive.start();

    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Nearby identity reset. This phone has a new name.'),
      ),
    );
  }
}

class _DiagnosticDialog extends StatefulWidget {
  const _DiagnosticDialog();

  @override
  State<_DiagnosticDialog> createState() => _DiagnosticDialogState();
}

class _DiagnosticDialogState extends State<_DiagnosticDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('System Diagnostic Key'),
    content: TextField(
      controller: _controller,
      obscureText: true,
      decoration: const InputDecoration(hintText: 'Enter config payload'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () async {
          final success = await ConfigService.applyConfigurationKey(
            _controller.text,
          );
          if (success && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('System configuration updated.')),
            );
            Navigator.of(context).pop();
          }
        },
        child: const Text('Submit'),
      ),
    ],
  );
}
