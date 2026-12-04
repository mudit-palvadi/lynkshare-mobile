import 'package:client/features/nearby_transfer/data/storage/lan_free_space_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(LanFreeSpaceService.channelName);

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('returns the native available bytes', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'availableBytes') return 12345;
          return null;
        });
    final service = LanFreeSpaceService();

    expect(await service.availableBytes('/data'), 12345);
  });

  test('returns null when the platform channel is absent', () async {
    final service = LanFreeSpaceService(
      channel: const MethodChannel('lynk/lan-missing'),
    );

    expect(await service.availableBytes('/data'), isNull);
  });

  test('returns null on a platform error', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'no_stat');
        });
    final service = LanFreeSpaceService();

    expect(await service.availableBytes('/data'), isNull);
  });
}
