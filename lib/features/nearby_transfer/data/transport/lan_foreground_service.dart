import 'package:flutter/services.dart';

/// Keeps a long Nearby LAN transfer alive outside the app foreground.
class LanTransferForegroundService {
  LanTransferForegroundService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'lynk/lan';

  final MethodChannel _channel;

  Future<void> start({
    String title = 'Nearby LAN transfer',
    String text = 'Preparing files',
  }) async {
    try {
      await _channel.invokeMethod<void>('startTransferService', {
        'title': title,
        'text': text,
        'indeterminate': true,
      });
    } on MissingPluginException {
      // Tests and non-Android platforms have no foreground service.
    } on PlatformException {
      // A broken notification must not stop the transfer.
    }
  }

  Future<void> update({
    required String text,
    required int progress,
    required int max,
    String title = 'Nearby LAN transfer',
    bool indeterminate = false,
  }) async {
    try {
      await _channel.invokeMethod<void>('updateTransferService', {
        'title': title,
        'text': text,
        'progress': progress,
        'max': max,
        'indeterminate': indeterminate,
      });
    } on MissingPluginException {
      // No foreground service on this platform.
    } on PlatformException {
      // Progress updates are best-effort.
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stopTransferService');
    } on MissingPluginException {
      // No foreground service on this platform.
    } on PlatformException {
      // The service may already have stopped.
    }
  }
}
