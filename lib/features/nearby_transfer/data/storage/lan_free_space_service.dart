import 'package:flutter/services.dart';

import 'lan_space_preflight.dart';

class LanFreeSpaceService implements LanFreeSpaceProvider {
  LanFreeSpaceService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'lynk/lan';

  final MethodChannel _channel;

  @override
  Future<int?> availableBytes(String path) async {
    try {
      return await _channel.invokeMethod<int>('availableBytes', {'path': path});
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
