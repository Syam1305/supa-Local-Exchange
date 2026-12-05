import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/app/router/route_names.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/auth/presentation/otp_verification_screen.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';

import '../identity/identity_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import '../matching/matching_provider_and_flow_test.dart';
import 'auth_provider_and_flow_test.dart';

void main() {
  testWidgets(
    'Unauthenticated protected route redirects to Welcome and full OTP flow signs in and signs out',
    (tester) async {
      final repo = FakeAuthRepository();
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
          displayName: 'Test User',
          preferredCity: 'Bengaluru',
        ),
      );
      final intentRepo = FakeIntentRepository();
      final matchingRepo = FakeMatchingRepository();
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(repo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
            matchingRepositoryProvider.overrideWithValue(matchingRepo),
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
            otpResendCooldownSecondsProvider.overrideWithValue(2),
          ],
          child: const LocalExchangeApp(),
        ),
      );

      // Splash -> Welcome
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      expect(
        find.text('Coordinate nearby cash & UPI swaps safely'),
        findsOneWidget,
      );

      // Attempting to open protected /home while unauthenticated redirects back to /welcome
      final container = ProviderScope.containerOf(
        tester.element(find.byType(LocalExchangeApp)),
      );
      container.read(appRouterProvider).go(RouteNames.homePath);
      await tester.pumpAndSettle();
      expect(
        find.text('Coordinate nearby cash & UPI swaps safely'),
        findsOneWidget,
      );

      // Navigate to Phone Entry
      final signInBtn = find.text('Sign In with Phone OTP');
      await tester.ensureVisible(signInBtn);
      await tester.pumpAndSettle();
      await tester.tap(signInBtn);
      await tester.pumpAndSettle();
      expect(find.text('Enter your mobile number'), findsOneWidget);

      // Submit invalid phone -> shows validation error
      await tester.tap(find.text('Send OTP'));
      await tester.pump();
      expect(find.text('Enter your mobile number.'), findsOneWidget);

      // Enter valid Indian mobile number -> Send OTP -> navigates to OTP screen
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Mobile Number'),
        '9876543210',
      );
      await tester.tap(find.text('Send OTP'));
      await tester.pumpAndSettle();

      expect(find.text('Enter 6-digit code'), findsOneWidget);
      expect(find.textContaining('••••••3210'), findsOneWidget);

      // Cooldown blocks immediate resend, then enables after 2s
      expect(find.text('Resend OTP in 2s'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Resend OTP'), findsOneWidget);

      // Enter wrong OTP -> stays on OTP screen with error
      await tester.enterText(
        find.widgetWithText(TextFormField, '6-digit OTP'),
        '000000',
      );
      await tester.tap(find.text('Verify & Continue'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Invalid OTP code'), findsOneWidget);

      // Enter valid OTP -> signs in and redirects to /home
      await tester.enterText(
        find.widgetWithText(TextFormField, '6-digit OTP'),
        '123456',
      );
      await tester.tap(find.text('Verify & Continue'));
      await tester.pumpAndSettle();

      expect(find.text('Home — Authenticated Shell'), findsOneWidget);

      // Profile shows signed-in phone number and Sign Out button
      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      expect(find.text('Signed In'), findsOneWidget);
      expect(find.text('+919876543210'), findsOneWidget);

      final signOutBtn = find.text('Sign Out');
      await tester.ensureVisible(signOutBtn);
      await tester.pumpAndSettle();
      await tester.tap(signOutBtn);
      await tester.pumpAndSettle();

      // Redirected back to Welcome after sign-out
      expect(
        find.text('Coordinate nearby cash & UPI swaps safely'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'App restores valid session at startup and routes straight to Home',
    (tester) async {
      final repo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
          displayName: 'Test User',
          preferredCity: 'Bengaluru',
        ),
      );
      final intentRepo = FakeIntentRepository();
      final matchingRepo = FakeMatchingRepository();
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(repo),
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

      expect(find.text('Home — Authenticated Shell'), findsOneWidget);
    },
  );
}
