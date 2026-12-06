import 'package:client/core/theme/app_theme.dart';
import 'package:client/features/nearby_transfer/presentation/providers/nearby_receive_notifier.dart';
import 'package:client/features/nearby_transfer/presentation/widgets/nearby_visibility_card.dart';
import 'package:client/features/onboarding/presentation/providers/onboarding_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeNearbyReceiveNotifier extends NearbyReceiveNotifier {
  int starts = 0;
  int cancels = 0;

  @override
  NearbyReceiveState build() =>
      const NearbyReceiveState(phase: NearbyReceivePhase.waiting);

  @override
  Future<void> start({String? notice}) async {
    starts++;
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('toggles nearby visibility and starts or stops the receiver', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final notifier = FakeNearbyReceiveNotifier();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          nearbyReceiveProvider.overrideWith(() => notifier),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: NearbyVisibilityCard()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Visible nearby'), findsOneWidget);
    expect(find.textContaining('Other phones on this Wi-Fi'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(notifier.cancels, 1);
    expect(find.textContaining('Off.'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(notifier.starts, 1);
  });
}
