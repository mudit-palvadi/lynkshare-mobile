import 'package:flutter/services.dart';

/// Android-side capabilities the discovery sockets need.
///
/// The Dart discovery services are platform-neutral; this boundary owns the
/// multicast lock and the Android 17 local-network runtime permission.
abstract class LanPlatform {
  Future<bool> ensureLocalNetworkPermission();

  Future<void> acquireMulticastLock();

  Future<void> releaseMulticastLock();

  /// Keeps the screen awake while the receiver is waiting for a sender.
  Future<void> setKeepScreenOn(bool on);

  /// The Android device name, or the model when no name is configured.
  Future<String?> deviceName();
}

class LanPlatformService implements LanPlatform {
  LanPlatformService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'lynk/lan';

  final MethodChannel _channel;

  @override
  Future<bool> ensureLocalNetworkPermission() async {
    try {
      return await _channel.invokeMethod<bool>(
            'ensureLocalNetworkPermission',
          ) ??
          true;
    } on MissingPluginException {
      // Tests, desktop and older Android builds do not have the channel.
      return true;
    }
  }

  @override
  Future<void> acquireMulticastLock() async {
    try {
      await _channel.invokeMethod<void>('acquireMulticastLock');
    } on MissingPluginException {
      // No lock is needed when the platform has no channel.
    }
  }

  @override
  Future<void> releaseMulticastLock() async {
    try {
      await _channel.invokeMethod<void>('releaseMulticastLock');
    } on MissingPluginException {
      // No lock is needed when the platform has no channel.
    }
  }

  @override
  Future<void> setKeepScreenOn(bool on) async {
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', {'on': on});
    } on MissingPluginException {
      // Tests, desktop and older Android builds do not have the channel.
    }
  }

  @override
  Future<String?> deviceName() async {
    try {
      return await _channel.invokeMethod<String>('deviceName');
    } on MissingPluginException {
      return null;
    }
  }
}

class NoopLanPlatform implements LanPlatform {
  const NoopLanPlatform();

  @override
  Future<bool> ensureLocalNetworkPermission() async => true;

  @override
  Future<void> acquireMulticastLock() async {}

  @override
  Future<void> releaseMulticastLock() async {}

  @override
  Future<void> setKeepScreenOn(bool on) async {}

  @override
  Future<String?> deviceName() async => null;
}
