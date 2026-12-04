import 'package:client/features/nearby_transfer/data/protocol/lan_protocol.dart';
import 'package:client/features/nearby_transfer/data/storage/lan_space_preflight.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeFreeSpace implements LanFreeSpaceProvider {
  FakeFreeSpace(this.bytes);

  final int? bytes;

  @override
  Future<int?> availableBytes(String path) async => bytes;
}

void main() {
  group('LanSpacePreflight', () {
    test('requires the transfer plus 100 MiB headroom', () {
      expect(
        LanSpacePreflight.requiredBytes(1024),
        1024 + LanSpacePreflight.headroomBytes,
      );
    });

    test('accepts exactly the required amount', () {
      final required = LanSpacePreflight.requiredBytes(1024);

      expect(
        () =>
            LanSpacePreflight.check(totalBytes: 1024, availableBytes: required),
        returnsNormally,
      );
    });

    test('throws E_NO_SPACE below the required amount', () {
      final required = LanSpacePreflight.requiredBytes(1024);

      expect(
        () => LanSpacePreflight.check(
          totalBytes: 1024,
          availableBytes: required - 1,
        ),
        throwsA(
          isA<LanProtocolException>().having(
            (e) => e.code,
            'code',
            LanErrorCode.noSpace,
          ),
        ),
      );
    });

    test('does not block when the platform cannot report free space', () {
      expect(
        () => LanSpacePreflight.check(totalBytes: 1024, availableBytes: null),
        returnsNormally,
      );
    });

    test('checks a path through the provider', () async {
      expect(
        () => LanSpacePreflight.checkPath(
          totalBytes: 1024,
          path: '/downloads',
          provider: FakeFreeSpace(LanSpacePreflight.requiredBytes(1024) - 1),
        ),
        throwsA(isA<LanProtocolException>()),
      );
    });
  });
}
