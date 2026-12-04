import 'package:client/features/nearby_transfer/data/storage/lan_identity_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('creates and then reloads the same identity', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LanIdentityStore(preferences: prefs);

    final first = await store.loadOrCreate();
    final second = await store.loadOrCreate();

    expect(second.id, first.id);
    expect(second.publicKey, first.publicKey);
    expect(prefs.getString(LanIdentityStore.storageKey), isNotNull);
  });

  test('replaces a corrupt stored identity', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(LanIdentityStore.storageKey, 'not-json');
    final store = LanIdentityStore(preferences: prefs);

    final identity = await store.loadOrCreate();

    expect(identity.id, hasLength(32));
    expect(prefs.getString(LanIdentityStore.storageKey), isNot('not-json'));
  });

  test('clears the stored identity', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LanIdentityStore(preferences: prefs);
    await store.loadOrCreate();

    await store.clear();

    expect(prefs.getString(LanIdentityStore.storageKey), isNull);
  });
}
