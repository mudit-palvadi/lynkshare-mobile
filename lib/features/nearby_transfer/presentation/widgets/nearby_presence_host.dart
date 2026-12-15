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
  bool _restartingCompleted = false;
  int _requestRetries = 0;

  bool get _onReceiveScreen =>
      widget.router.routerDelegate.currentConfiguration.uri.path ==
      '/nearby-receive';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.router.routerDelegate.addListener(_onRouteChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sync();
      if (mounted) _maybeShowRequest(ref.read(nearbyReceiveProvider));
    });
  }

  @override
  void didUpdateWidget(covariant NearbyPresenceHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.router != widget.router) {
      oldWidget.router.routerDelegate.removeListener(_onRouteChanged);
      widget.router.routerDelegate.addListener(_onRouteChanged);
    }
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_onRouteChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onRouteChanged() {
    if (!mounted || _onReceiveScreen) return;
    final state = ref.read(nearbyReceiveProvider);
    if (state.phase == NearbyReceivePhase.pairing ||
        state.phase == NearbyReceivePhase.offer) {
      _maybeShowRequest(state);
      return;
    }
    if (state.phase == NearbyReceivePhase.completed) {
      _restartAfterCompleted();
    }
  }

  /// Completion keeps the receipt on screen. Once the user leaves that screen,
  /// resume advertising so "visible nearby" stays true.
  void _restartAfterCompleted() {
    if (_restartingCompleted) return;
    if (!ref.read(nearbyVisibilityProvider)) return;
    _restartingCompleted = true;
    unawaited(
      ref
          .read(nearbyReceiveProvider.notifier)
          .resetToIdle()
          .whenComplete(() => _restartingCompleted = false),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _foreground = true;
        _sync();
      case AppLifecycleState.inactive:
        // Focus can be lost while the app is still visible (notification
        // shade, split screen); keep the receiver discoverable.
        break;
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
      _requestRetries = 0;
      return;
    }
    if (_onReceiveScreen) {
      _requestRetries = 0;
      return;
    }
    if (rootNavigatorKey.currentContext == null) {
      _retryRequest();
      return;
    }
    _dialogScheduled = true;
    // Make sure a frame runs even if nothing else scheduled one, so the
    // post-frame callback opens the dialog without waiting for user input.
    WidgetsBinding.instance.scheduleFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dialogScheduled = false;
      if (!mounted || _dialogOpen) return;
      final current = ref.read(nearbyReceiveProvider);
      if (current.phase != NearbyReceivePhase.pairing &&
          current.phase != NearbyReceivePhase.offer) {
        return;
      }
      if (_onReceiveScreen) return;
      final context = rootNavigatorKey.currentContext;
      if (context == null) {
        _retryRequest();
        return;
      }
      _requestRetries = 0;
      _dialogOpen = true;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => NearbyRequestDialog(router: widget.router),
      ).whenComplete(() => _dialogOpen = false);
    });
  }

  void _retryRequest() {
    if (_requestRetries >= 20) {
      _requestRetries = 0;
      return;
    }
    _requestRetries++;
    WidgetsBinding.instance.scheduleFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _maybeShowRequest(ref.read(nearbyReceiveProvider));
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
      if (next.phase == NearbyReceivePhase.completed && !_onReceiveScreen) {
        _restartAfterCompleted();
      }
    });
    return widget.child;
  }
}
