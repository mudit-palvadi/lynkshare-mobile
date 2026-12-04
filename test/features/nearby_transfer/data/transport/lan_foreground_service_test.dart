import 'package:client/features/nearby_transfer/data/transport/lan_foreground_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(LanTransferForegroundService.channelName);

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('forwards start, update and stop', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
    final service = LanTransferForegroundService();

    await service.start(title: 'Transfer', text: 'Preparing');
    await service.update(
      title: 'Transfer',
      text: 'Sending',
      progress: 3,
      max: 10,
    );
    await service.stop();

    expect(calls.map((call) => call.method), [
      'startTransferService',
      'updateTransferService',
      'stopTransferService',
    ]);
    final start = calls[0].arguments as Map<Object?, Object?>;
    expect(start['title'], 'Transfer');
    expect(start['indeterminate'], isTrue);
    final update = calls[1].arguments as Map<Object?, Object?>;
    expect(update['progress'], 3);
    expect(update['max'], 10);
  });

  test('a missing platform channel is a no-op', () async {
    final service = LanTransferForegroundService(
      channel: const MethodChannel('lynk/lan-missing'),
    );

    await service.start();
    await service.update(text: 'x', progress: 1, max: 2);
    await service.stop();
  });
}
