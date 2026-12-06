import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_theme.dart';
import '../providers/nearby_receive_notifier.dart';

/// Home-level control for automatic nearby visibility while the app is open.
class NearbyVisibilityCard extends ConsumerWidget {
  const NearbyVisibilityCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visible = ref.watch(nearbyVisibilityProvider);
    final receive = ref.watch(nearbyReceiveProvider);
    final busy =
        receive.phase == NearbyReceivePhase.pairing ||
        receive.phase == NearbyReceivePhase.offer ||
        receive.phase == NearbyReceivePhase.transferring;
    final theme = AppTheme.of(context);
    return Material(
      color: theme.cardBg,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: theme.border),
      ),
      child: SwitchListTile(
        value: visible,
        onChanged: busy
            ? null
            : (value) async {
                final visibility = ref.read(nearbyVisibilityProvider.notifier);
                final notifier = ref.read(nearbyReceiveProvider.notifier);
                await visibility.setVisible(value);
                if (value) {
                  await notifier.start();
                } else {
                  await notifier.cancel();
                }
              },
        secondary: Icon(
          visible ? Icons.wifi_tethering_rounded : Icons.wifi_tethering_off,
          color: visible ? theme.primary : theme.textSecondary,
        ),
        title: const Text('Visible nearby'),
        subtitle: Text(_subtitle(visible, receive)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      ),
    );
  }

  String _subtitle(bool visible, NearbyReceiveState state) {
    if (!visible) return 'Off. Other phones cannot find this device.';
    switch (state.phase) {
      case NearbyReceivePhase.pairing:
        return 'Pairing request from ${state.peerName ?? 'a nearby device'}.';
      case NearbyReceivePhase.offer:
        return 'Incoming files from ${state.peerName ?? 'a nearby device'}.';
      case NearbyReceivePhase.transferring:
        return 'Receiving files...';
      case NearbyReceivePhase.starting:
        return 'Starting nearby visibility...';
      case NearbyReceivePhase.completed:
        return 'Last transfer complete. Toggle off and on to stay visible.';
      case NearbyReceivePhase.failed:
        return 'Last request failed. Toggle off and on to retry.';
      case NearbyReceivePhase.idle:
      case NearbyReceivePhase.waiting:
        return 'Other phones on this Wi-Fi can find this device.';
    }
  }
}
