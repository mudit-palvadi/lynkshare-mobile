import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../crypto/lan_crypto.dart';
import '../protocol/lan_protocol.dart';

/// Persists the install's Ed25519 identity across launches.
class LanIdentityStore {
  LanIdentityStore({this.preferences});

  static const String storageKey = 'lan_identity_v1';

  final SharedPreferences? preferences;

  Future<LanIdentity> loadOrCreate() async {
    final prefs = await _prefs();
    final raw = prefs.getString(storageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        return await LanIdentity.fromJson(LanCodec.asMap(decoded, 'identity'));
      } on FormatException {
        // A corrupt identity is replaced below.
      } on LanProtocolException {
        // A corrupt identity is replaced below.
      }
    }
    final identity = await LanIdentity.generate();
    await prefs.setString(storageKey, jsonEncode(identity.toJson()));
    return identity;
  }

  Future<void> clear() async {
    final prefs = await _prefs();
    await prefs.remove(storageKey);
  }

  Future<SharedPreferences> _prefs() async =>
      preferences ?? await SharedPreferences.getInstance();
}
