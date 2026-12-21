import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import '../matching/matching_provider_and_flow_test.dart';
import 'identity_provider_and_flow_test.dart';

void main() {
  testWidgets(
    'Failed provisioning blocks access to Home, allows Retry, and opens Profile Setup',
    (tester) async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(failProvision: true);
      final intentRepo = FakeIntentRepository();
      final matchingRepo = FakeMatchingRepository();
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
            matchingRepositoryProvider.overrideWithValue(matchingRepo),
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
          ],
          child: const LocalExchangeApp(),
        ),
      );

      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      // Must NOT enter Home while provisioning failed
      expect(find.text('Home — Authenticated Shell'), findsNothing);
      expect(find.text('Could Not Complete Setup'), findsOneWidget);
      expect(find.text('Retry Setup'), findsOneWidget);

      // Recover provisioning and retry
      identityRepo.failProvision = false;
      await tester.tap(find.text('Retry Setup'));
      await tester.pumpAndSettle();

      // Incomplete profile routes to Complete Your Profile with assigned Public ID
      expect(find.text('Complete Your Profile'), findsOneWidget);
      expect(find.text('Public ID: LEX-7K9M2P'), findsOneWidget);

      // Invalid phone number in display name & missing consent are rejected
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Display Name'),
        '9876543210',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Preferred City / Town'),
        'Bengaluru',
      );
      await tester.ensureVisible(find.text('Save & Continue'));
      await tester.tap(find.text('Save & Continue'));
      await tester.pumpAndSettle();

      expect(
        find.text('Do not include phone numbers, links, or handles.'),
        findsOneWidget,
      );
      expect(
        find.text('Accept the Terms of Use and Privacy Policy to continue.'),
        findsOneWidget,
      );
      expect(find.text('Home — Authenticated Shell'), findsNothing);

      // Fix inputs, accept policy, save -> routes to Home
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Display Name'),
        'Aarav S',
      );
      final termsCheckbox = find.byType(CheckboxListTile);
      await tester.ensureVisible(termsCheckbox);
      await tester.tap(termsCheckbox);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Save & Continue'));
      await tester.tap(find.text('Save & Continue'));
      await tester.pumpAndSettle();

      expect(find.text('Home — Authenticated Shell'), findsOneWidget);
      expect(find.text('Offline Coordination Ready'), findsOneWidget);
      expect(find.textContaining('LEX-7K9M2P'), findsOneWidget);

      // Open Profile tab -> verify Public ID, display name, server reliability, private phone
      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();

      expect(find.text('Aarav S'), findsOneWidget);
      expect(find.text('Public ID: LEX-7K9M2P'), findsOneWidget);
      expect(find.text('+919876543210'), findsOneWidget);
      expect(find.textContaining('New Member'), findsOneWidget);

      // Edit profile and verify update persists on Profile screen
      final editBtn = find.text('Edit Profile');
      await tester.ensureVisible(editBtn);
      await tester.tap(editBtn);
      await tester.pumpAndSettle();

      expect(find.text('Edit Profile'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Preferred City / Town'),
        'Mysuru',
      );
      await tester.ensureVisible(find.text('Save Changes'));
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Mysuru'), findsOneWidget);

      // Simulate backend-completed exchanges and tap manual Refresh Profile button
      final prev = identityRepo.storedIdentity!;
      identityRepo.storedIdentity =
          FakeIdentityRepository.createDefaultIdentity(
            platformUserId: prev.platformUserId,
            publicId: prev.publicId,
            profileCompleted: prev.profileCompleted,
            displayName: prev.displayName,
            preferredCity: prev.preferredCity,
            preferredLanguage: prev.preferredLanguage,
            bio: prev.bio,
            completedExchangesCount: 3,
            reliabilityTier: ReliabilityTier.established,
          );
      await tester.tap(find.byTooltip('Refresh Profile'));
      await tester.pumpAndSettle();

      expect(
        find.text('Established • 3 completed exchanges (server-managed)'),
        findsOneWidget,
      );
    },
  );
}
