import 'package:client/features/nearby_transfer/presentation/providers/nearby_receive_notifier.dart';
import 'package:client/features/onboarding/presentation/providers/onboarding_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('nearby visibility defaults on and persists changes', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    expect(container.read(nearbyVisibilityProvider), isTrue);

    await container.read(nearbyVisibilityProvider.notifier).setVisible(false);

    expect(container.read(nearbyVisibilityProvider), isFalse);
    expect(prefs.getBool(NearbyVisibilityNotifier.storageKey), isFalse);
  });
}
