import 'package:client/features/nearby_transfer/data/discovery/lan_platform_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(LanPlatformService.channelName);

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('forwards the permission and lock calls to the platform', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'ensureLocalNetworkPermission') return false;
          return null;
        });
    final service = LanPlatformService();

    expect(await service.ensureLocalNetworkPermission(), isFalse);
    await service.acquireMulticastLock();
    await service.releaseMulticastLock();

    expect(calls, [
      'ensureLocalNetworkPermission',
      'acquireMulticastLock',
      'releaseMulticastLock',
    ]);
  });

  test('is a no-op when the platform channel is absent', () async {
    final service = LanPlatformService(
      channel: const MethodChannel('lynk/lan-missing'),
    );

    expect(await service.ensureLocalNetworkPermission(), isTrue);
    await service.acquireMulticastLock();
    await service.releaseMulticastLock();
  });
}
