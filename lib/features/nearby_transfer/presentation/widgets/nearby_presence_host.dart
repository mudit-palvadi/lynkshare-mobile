import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/routing/app_router.dart';
import '../../../onboarding/presentation/providers/onboarding_provider.dart';
import '../providers/nearby_receive_notifier.dart';
import 'nearby_request_dialog.dart';

/// Starts/stops nearby visibility with the app lifecycle and shows incoming
/// requests even when the user is not on the Receive screen.
class NearbyPresenceHost extends ConsumerStatefulWidget {
  const NearbyPresenceHost({
    super.key,
    required this.router,
    required this.child,
  });

  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<NearbyPresenceHost> createState() => _NearbyPresenceHostState();
}

class _NearbyPresenceHostState extends ConsumerState<NearbyPresenceHost>
    with WidgetsBindingObserver {
  bool _foreground = true;
  bool _dialogOpen = false;
  bool _dialogScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _foreground = true;
        _sync();
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _foreground = false;
        _stopForBackground();
      case AppLifecycleState.detached:
        _foreground = false;
        unawaited(ref.read(nearbyReceiveProvider.notifier).cancel());
    }
  }

  void _sync() {
    if (!mounted || !_foreground) return;
    if (!ref.read(onboardingProvider)) return;
    if (!ref.read(nearbyVisibilityProvider)) return;
    final phase = ref.read(nearbyReceiveProvider).phase;
    if (phase == NearbyReceivePhase.idle ||
        phase == NearbyReceivePhase.waiting ||
        phase == NearbyReceivePhase.starting) {
      unawaited(ref.read(nearbyReceiveProvider.notifier).start());
    }
  }

  void _stopForBackground() {
    final phase = ref.read(nearbyReceiveProvider).phase;
    if (phase == NearbyReceivePhase.transferring) return;
    if (_dialogOpen) {
      rootNavigatorKey.currentState?.pop();
    }
    if (phase == NearbyReceivePhase.idle ||
        phase == NearbyReceivePhase.waiting ||
        phase == NearbyReceivePhase.starting ||
        phase == NearbyReceivePhase.pairing ||
        phase == NearbyReceivePhase.offer) {
      unawaited(ref.read(nearbyReceiveProvider.notifier).cancel());
    }
  }

  void _maybeShowRequest(NearbyReceiveState state) {
    if (!mounted || _dialogOpen || _dialogScheduled) return;
    if (state.phase != NearbyReceivePhase.pairing &&
        state.phase != NearbyReceivePhase.offer) {
      return;
    }
    if (widget.router.routerDelegate.currentConfiguration.uri.path ==
        '/nearby-receive') {
      return;
    }
    if (rootNavigatorKey.currentContext == null) return;
    _dialogScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dialogScheduled = false;
      if (!mounted || _dialogOpen) return;
      final current = ref.read(nearbyReceiveProvider);
      if (current.phase != NearbyReceivePhase.pairing &&
          current.phase != NearbyReceivePhase.offer) {
        return;
      }
      if (widget.router.routerDelegate.currentConfiguration.uri.path ==
          '/nearby-receive') {
        return;
      }
      final context = rootNavigatorKey.currentContext;
      if (context == null) return;
      _dialogOpen = true;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => NearbyRequestDialog(router: widget.router),
      ).whenComplete(() => _dialogOpen = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(nearbyVisibilityProvider, (previous, next) {
      if (next) {
        _sync();
      } else {
        final phase = ref.read(nearbyReceiveProvider).phase;
        if (phase != NearbyReceivePhase.transferring) {
          unawaited(ref.read(nearbyReceiveProvider.notifier).cancel());
        }
      }
    });
    ref.listen<bool>(onboardingProvider, (previous, next) {
      if (next) _sync();
    });
    ref.listen<NearbyReceiveState>(nearbyReceiveProvider, (previous, next) {
      _maybeShowRequest(next);
    });
    return widget.child;
  }
}
