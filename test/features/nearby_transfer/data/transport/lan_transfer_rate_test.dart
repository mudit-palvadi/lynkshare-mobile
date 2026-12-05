import 'package:client/features/nearby_transfer/data/transport/lan_transfer_rate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final start = DateTime(2026, 12, 5, 12);

  test('the first sample only starts the clock', () {
    final rate = LanTransferRate();
    expect(rate.update(bytes: 0, now: start), 0);

    expect(
      rate.update(
        bytes: 2 * 1024 * 1024,
        now: start.add(const Duration(seconds: 1)),
      ),
      2 * 1024 * 1024,
    );
  });

  test('short intervals keep the previous estimate', () {
    final rate = LanTransferRate();
    rate.update(bytes: 0, now: start);
    final first = rate.update(
      bytes: 1024 * 1024,
      now: start.add(const Duration(seconds: 1)),
    );

    expect(
      rate.update(
        bytes: 2 * 1024 * 1024,
        now: start.add(const Duration(milliseconds: 1200)),
      ),
      first,
    );
  });

  test('eta uses the remaining bytes and the current rate', () {
    expect(
      LanTransferRate.etaSeconds(
        remainingBytes: 4 * 1024 * 1024,
        bytesPerSecond: 2 * 1024 * 1024,
      ),
      2,
    );
    expect(
      LanTransferRate.etaSeconds(remainingBytes: 0, bytesPerSecond: 1000),
      0,
    );
    expect(
      LanTransferRate.etaSeconds(remainingBytes: 1000, bytesPerSecond: 0),
      0,
    );
  });
}
