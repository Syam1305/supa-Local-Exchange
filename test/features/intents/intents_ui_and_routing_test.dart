import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import '../matching/matching_provider_and_flow_test.dart';
import 'intents_provider_and_flow_test.dart';

void main() {
  testWidgets(
    'Full intent UI lifecycle: empty -> create with review -> edit -> pause/resume -> cancel confirmation',
    (tester) async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
          displayName: 'Aarav S',
          preferredCity: 'Bengaluru',
        ),
      );
      final intentRepo = FakeIntentRepository();
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
            matchingRepositoryProvider.overrideWithValue(
              FakeMatchingRepository(),
            ),
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
          ],
          child: const LocalExchangeApp(),
        ),
      );

      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      // Switch to Intents tab -> empty state
      await tester.tap(find.text('Intents'));
      await tester.pumpAndSettle();
      expect(find.text('No Liquidity Intents Yet'), findsOneWidget);

      // Open Create Intent screen
      await tester.tap(find.text('Create Liquidity Intent'));
      await tester.pumpAndSettle();
      expect(find.text('Create Liquidity Intent'), findsOneWidget);

      // Toggle Have UPI -> verifies Need Cash automatically
      await tester.tap(find.text('Have UPI'));
      await tester.pumpAndSettle();
      expect(find.text('Have UPI → Need Cash'), findsOneWidget);

      // Invalid amount (< 100) rejected on review step
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount (INR)'),
        '50',
      );
      await tester.ensureVisible(find.text('Review Intent'));
      await tester.tap(find.text('Review Intent'));
      await tester.pumpAndSettle();
      expect(find.text('Minimum intent amount is ₹100.'), findsOneWidget);

      // Enter valid amount -> Review step -> Publish
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount (INR)'),
        '5000',
      );
      await tester.ensureVisible(find.text('Review Intent'));
      await tester.tap(find.text('Review Intent'));
      await tester.pumpAndSettle();

      expect(find.text('Confirm Liquidity Intent Details'), findsOneWidget);
      expect(find.text('₹5,000'), findsOneWidget);

      await tester.ensureVisible(find.text('Publish Intent'));
      await tester.tap(find.text('Publish Intent'));
      await tester.pumpAndSettle();

      // Back on My Intents list with populated card
      expect(find.text('My Liquidity Intents'), findsOneWidget);
      expect(find.text('Have UPI → Need Cash'), findsOneWidget);
      expect(find.text('₹5,000'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);

      // Open Intent Details
      await tester.tap(find.text('₹5,000'));
      await tester.pumpAndSettle();
      expect(find.text('Intent Details'), findsOneWidget);

      // Pause & Resume
      await tester.ensureVisible(find.text('Pause Intent'));
      await tester.tap(find.text('Pause Intent'));
      await tester.pumpAndSettle();
      expect(find.text('Paused'), findsOneWidget);

      await tester.ensureVisible(find.text('Resume Intent'));
      await tester.tap(find.text('Resume Intent'));
      await tester.pumpAndSettle();
      expect(find.text('Active'), findsOneWidget);

      // Edit Intent Details
      await tester.ensureVisible(find.text('Edit Intent Details'));
      await tester.tap(find.text('Edit Intent Details'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Requested Amount (INR)'),
        '6500',
      );
      await tester.ensureVisible(find.text('Save Changes'));
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();
      expect(find.text('₹6,500'), findsOneWidget);

      // Cancel confirmation dialog -> Keep Intent -> Cancel -> Confirm Cancel
      await tester.ensureVisible(find.text('Cancel Intent'));
      await tester.tap(find.text('Cancel Intent'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel Liquidity Intent?'), findsOneWidget);

      await tester.tap(find.text('Keep Intent'));
      await tester.pumpAndSettle();
      expect(find.text('Active'), findsOneWidget);

      await tester.ensureVisible(find.text('Cancel Intent'));
      await tester.tap(find.text('Cancel Intent'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('Status History'), findsOneWidget);
    },
  );
}
