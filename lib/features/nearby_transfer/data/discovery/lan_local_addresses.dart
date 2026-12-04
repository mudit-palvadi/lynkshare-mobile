import 'dart:io';

/// Picks usable IPv4 addresses for the manual `host:port` fallback.
class LanLocalAddresses {
  LanLocalAddresses._();

  /// Removes loopback, link-local and duplicate addresses, then puts private
  /// LAN ranges first. The receiver may have a VPN or cellular interface too,
  /// so the first entry is a best effort, not a guarantee.
  static List<String> preferred(Iterable<InternetAddress> addresses) {
    final unique = <String>{};
    for (final address in addresses) {
      if (address.type != InternetAddressType.IPv4) continue;
      if (address.isLoopback) continue;
      if (address.address.startsWith('169.254.')) continue;
      unique.add(address.address);
    }
    final result = unique.toList()
      ..sort((a, b) {
        final byRank = _rank(a).compareTo(_rank(b));
        return byRank != 0 ? byRank : a.compareTo(b);
      });
    return result;
  }

  static int _rank(String address) {
    if (address.startsWith('192.168.')) return 0;
    if (address.startsWith('10.')) return 1;
    if (_isPrivate172(address)) return 2;
    return 3;
  }

  static bool _isPrivate172(String address) {
    if (!address.startsWith('172.')) return false;
    final parts = address.split('.');
    if (parts.length != 4) return false;
    final second = int.tryParse(parts[1]) ?? 0;
    return second >= 16 && second <= 31;
  }
}
