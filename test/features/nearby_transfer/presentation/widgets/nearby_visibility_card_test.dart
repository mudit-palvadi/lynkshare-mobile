import 'package:client/core/theme/app_theme.dart';
import 'package:client/features/nearby_transfer/presentation/providers/nearby_receive_notifier.dart';
import 'package:client/features/nearby_transfer/presentation/widgets/nearby_visibility_card.dart';
import 'package:client/features/onboarding/presentation/providers/onboarding_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeNearbyReceiveNotifier extends NearbyReceiveNotifier {
  FakeNearbyReceiveNotifier({
    this.initial = const NearbyReceiveState(phase: NearbyReceivePhase.waiting),
  });

  final NearbyReceiveState initial;
  int starts = 0;
  int cancels = 0;
  int resets = 0;

  @override
  NearbyReceiveState build() => initial;

  @override
  Future<void> start({String? notice}) async {
    starts++;
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }

  @override
  Future<void> resetToIdle() async {
    resets++;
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

  testWidgets('offers a restart after the last transfer completed', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final notifier = FakeNearbyReceiveNotifier(
      initial: const NearbyReceiveState(phase: NearbyReceivePhase.completed),
    );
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

    expect(find.textContaining('Last transfer complete'), findsOneWidget);

    await tester.tap(find.text('Start again'));
    await tester.pump();
    expect(notifier.resets, 1);
  });
}
