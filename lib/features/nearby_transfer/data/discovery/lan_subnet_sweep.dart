import 'dart:io';
import 'dart:typed_data';

/// Candidates for the multicast-blocked fallback.
///
/// Dart does not expose a netmask, so the sweep assumes the common /24 home
/// network. A device on a different prefix still has the manual address and
/// QR paths.
class LanSubnetSweep {
  LanSubnetSweep._();

  static List<InternetAddress> addresses(InternetAddress local) {
    if (local.type != InternetAddressType.IPv4) return const [];
    final raw = local.rawAddress;
    if (raw.length != 4) return const [];
    if (raw[0] == 0 && raw[1] == 0 && raw[2] == 0 && raw[3] == 0) {
      return const [];
    }

    final result = <InternetAddress>[];
    for (var host = 1; host <= 254; host++) {
      if (host == raw[3]) continue;
      result.add(
        InternetAddress.fromRawAddress(
          Uint8List.fromList([raw[0], raw[1], raw[2], host]),
          type: InternetAddressType.IPv4,
        ),
      );
    }
    return result;
  }
}
