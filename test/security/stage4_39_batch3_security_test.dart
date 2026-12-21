import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/config/env_config.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/app/router/route_names.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/core/logging/app_logger.dart';
import 'package:local_exchange/core/network/idempotency_key_manager.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/auth/domain/auth_state.dart';
import 'package:local_exchange/features/auth/presentation/auth_provider.dart';
import 'package:local_exchange/features/diagnostics/data/supabase_health_repository.dart';
import 'package:local_exchange/features/diagnostics/domain/backend_health_state.dart';
import 'package:local_exchange/features/diagnostics/presentation/backend_diagnostics_screen.dart';
import 'package:local_exchange/features/diagnostics/presentation/backend_health_provider.dart';
import 'package:local_exchange/features/discovery/presentation/discovery_provider.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/identity_state.dart';
import 'package:local_exchange/features/identity/presentation/identity_provider.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/intents/domain/liquidity_intent.dart';
import 'package:local_exchange/features/intents/presentation/intents_provider.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/matching/domain/exchange_dispute.dart';
import 'package:local_exchange/features/matching/domain/exchange_session.dart';
import 'package:local_exchange/features/matching/domain/location_proposal.dart';
import 'package:local_exchange/features/matching/domain/match_request.dart';
import 'package:local_exchange/features/matching/presentation/matches_provider.dart';
import 'package:local_exchange/features/settings/presentation/settings_placeholder_screen.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/auth/auth_provider_and_flow_test.dart';
import '../features/identity/identity_provider_and_flow_test.dart';
import '../features/intents/intents_provider_and_flow_test.dart';
import '../features/matching/matching_provider_and_flow_test.dart';

String _fakeJwt(String sub) {
  final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}'));
  final payload = base64Url.encode(
    utf8.encode('{"role":"anon","sub":"$sub","exp":1893456000}'),
  );
  return '$header.$payload.sig';
}

class _OfflineHttpClient implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    throw const SocketException('Network is unreachable');
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _OfflineHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _OfflineHttpClient();
}

class _ThrowingHealthRepo implements BackendHealthRepository {
  @override
  Future<BackendHealthState> checkHealth() {
    throw StateError('Health check must not run in production.');
  }
}

EnvConfig _envConfig({
  AppEnvironment environment = AppEnvironment.development,
  bool isReleaseBuild = false,
}) {
  return EnvConfig(
    environment: environment,
    appName: 'LocalExchange',
    supabaseUrl: 'https://example.supabase.co',
    supabaseAnonKey: _fakeJwt('anon-key'),
    livekitWssUrl: '',
    isReleaseBuild: isReleaseBuild,
  );
}

void main() {
  group('F-05 International phone & secret redaction', () {
    test('redacts E.164 and formatted international numbers', () {
      const inputs = <String, String>{
        'US compact': 'Dialed +14155552671 from client',
        'US formatted': 'Phone +1 (415) 555-2671 verified',
        'UK spaced': 'Contact +44 20 7946 0958',
        'Singapore': 'User +65 8123 4567',
        'UAE': 'Peer +971 50 123 4567',
        'Japan dashed': 'Call +81-90-1234-5678',
        'Germany keyed': 'phone=+4915123456789',
        'India 10-digit': 'mobile 9876543210 failed',
        'Generic keyed mobile': 'msisdn: 07700900123',
      };

      for (final entry in inputs.entries) {
        final redacted = AppLogger.redact(entry.value);
        expect(
          redacted,
          contains('[REDACTED_PHONE]'),
          reason: 'Expected phone redaction for ${entry.key}: ${entry.value}',
        );
      }

      expect(AppLogger.redact('+14155552671'), '[REDACTED_PHONE]');
      expect(AppLogger.redact('+44 20 7946 0958'), '[REDACTED_PHONE]');
      expect(AppLogger.redact('+971 50 123 4567'), '[REDACTED_PHONE]');
      expect(
        AppLogger.redact('phone=+4915123456789'),
        isNot(contains('491512')),
      );
      expect(
        AppLogger.redact('mobile 9876543210'),
        isNot(contains('9876543210')),
      );
    });

    test(
      'redacts OTPs, authorization headers, JWTs, refresh tokens, and API keys',
      () {
        final raw = [
          'Authorization: Bearer my-secret-header-token',
          'Bearer abcdef1234567890',
          'jwt=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJ1MSJ9.sigXYZ',
          'access_token=live_access_abc123&refresh_token=live_refresh_xyz789',
          'apikey=sb_secret_superSecretKeyValue12345',
          'publishable=sb_publishable_abcdef1234567890',
          'maps=AIzaSyDummyKeyValueForTesting1234567',
          'otp=482910 otp_code=9912 verification_code: 654321 sms_code: 123456',
        ].join(' ');

        final redacted = AppLogger.redact(raw);

        expect(redacted, isNot(contains('my-secret-header-token')));
        expect(redacted, isNot(contains('abcdef1234567890')));
        expect(
          redacted,
          isNot(contains('eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9')),
        );
        expect(redacted, isNot(contains('live_access_abc123')));
        expect(redacted, isNot(contains('live_refresh_xyz789')));
        expect(redacted, isNot(contains('sb_secret_')));
        expect(redacted, isNot(contains('sb_publishable_')));
        expect(redacted, isNot(contains('AIzaSyDummy')));
        expect(redacted, isNot(contains('482910')));
        expect(redacted, isNot(contains('9912')));
        expect(redacted, isNot(contains('654321')));
        expect(redacted, isNot(contains('123456')));
        expect(redacted, contains('[REDACTED_TOKEN]'));
        expect(redacted, contains('[REDACTED_KEY]'));
        expect(redacted, contains('[REDACTED_OTP]'));
        expect(
          AppLogger.redact('statusCode=200 error_code=404'),
          'statusCode=200 error_code=404',
        );
      },
    );

    test(
      'preserves ordinary amounts, timestamps, coordinates, UUIDs, and LEX IDs',
      () {
        const benign =
            'Exchange bbbb1111-1111-4111-8111-111111111111 by LEX-8F29K7 '
            'for amount=500000 paise (₹5,000.00) at 12.9784,77.6408 on '
            '2026-12-09T16:25:32.123Z succeeded (200).';

        final redacted = AppLogger.redact(benign);
        expect(redacted, benign);
      },
    );
  });

  group('F-03 Offline sign-out reliability & state cleanup', () {
    test(
      'offline sign-out clears local session, user providers, and emits local-only notice',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(userId: 'auth-offline-1'),
        )..failSignOutOffline = true;
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'Offline Tester',
            preferredCity: 'Bengaluru',
          ),
        );
        final intentRepo = FakeIntentRepository(
          initialIntents: [
            LiquidityIntent(
              id: 'intent-offline-1',
              haveType: LiquidityType.cash,
              needType: LiquidityType.upi,
              requestedAmountPaise: 100000,
              reservedAmountPaise: 0,
              completedAmountPaise: 0,
              remainingAmountPaise: 100000,
              areaLabel: 'Indiranagar',
              approxGeohash: 'tdr1y9',
              discoveryRadiusMeters: 3000,
              availableFrom: DateTime.utc(2026, 12, 1),
              availableUntil: DateTime.utc(2026, 12, 10),
              status: IntentStatus.active,
              version: 1,
              createdAt: DateTime.utc(2026, 12, 1),
              updatedAt: DateTime.utc(2026, 12, 1),
            ),
          ],
        );
        final matchingRepo = FakeMatchingRepository(
          seed: [
            FakeMatchingRepository.createRecord(
              id: 'mr-offline-1',
              viewerRole: MatchViewerRole.requester,
            ),
          ],
        );

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
            matchingRepositoryProvider.overrideWithValue(matchingRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        // Allow initial authenticated providers to load.
        container.read(identityProvider);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(
          container.read(identityProvider).status,
          IdentityProvisioningStatus.ready,
        );

        container.read(intentsProvider);
        container.read(matchesProvider);
        container.read(discoveryProvider);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(intentsProvider).intents, isNotEmpty);
        expect(container.read(matchesProvider).requests, isNotEmpty);

        // Set pending OTP phone to ensure it is cleared too.
        container
            .read(pendingOtpPhoneProvider.notifier)
            .setPhone('+919876543210');

        await container.read(authProvider.notifier).signOut();

        expect(authRepo.signOutCallCount, 1);
        expect(authRepo.localSignOutCallCount, 1);
        expect(authRepo.currentSession, isNull);

        final authState = container.read(authProvider);
        expect(authState.status, AppAuthStatus.unauthenticated);
        expect(authState.isAuthenticated, isFalse);
        expect(authState.errorMessage, isNull);
        expect(
          authState.statusNotice,
          'Signed out on this device while offline. Server session was not revoked.',
        );
        expect(
          authState.statusNotice,
          isNot(contains('server session was revoked')),
        );
        expect(container.read(pendingOtpPhoneProvider), isNull);

        // User-specific providers reset cleanly.
        await Future<void>.delayed(Duration.zero);
        expect(
          container.read(identityProvider).status,
          IdentityProvisioningStatus.unauthenticated,
        );
        expect(container.read(intentsProvider).intents, isEmpty);
        expect(container.read(matchesProvider).requests, isEmpty);
        expect(container.read(discoveryProvider).items, isEmpty);

        // User can re-authenticate cleanly after offline sign-out.
        final reAuthOk = await container
            .read(authProvider.notifier)
            .verifyOtp(phoneE164: '+919876543210', otp: '123456');
        expect(reAuthOk, isTrue);
        expect(
          container.read(authProvider).status,
          AppAuthStatus.authenticated,
        );
        expect(container.read(authProvider).statusNotice, isNull);
      },
    );

    test(
      'unexpected auth error during sign-out still clears local session safely',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(userId: 'auth-err-1'),
        )..failSignOutAuth = true;

        final container = ProviderContainer(
          overrides: [authRepositoryProvider.overrideWithValue(authRepo)],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        await container.read(authProvider.notifier).signOut();

        expect(authRepo.signOutCallCount, 1);
        expect(authRepo.localSignOutCallCount, greaterThanOrEqualTo(1));
        final state = container.read(authProvider);
        expect(state.status, AppAuthStatus.unauthenticated);
        expect(state.errorMessage, isNotNull);
      },
    );

    test(
      'SupabaseAuthRepository falls back to SignOutScope.local when remote endpoint is unreachable',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final client = SupabaseClient(
            'http://127.0.0.1:1',
            _fakeJwt('anon-offline-test'),
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          );
          addTearDown(client.dispose);

          await client.auth.setInitialSession(
            jsonEncode(createTestSession().toJson()),
          );
          expect(client.auth.currentSession, isNotNull);

          final bootstrap = SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.initialized,
            message: 'ready',
            client: client,
          );
          final repo = SupabaseAuthRepository(
            bootstrapResult: bootstrap,
            timeout: const Duration(milliseconds: 500),
          );

          final result = await repo.signOut();
          expect(result, SignOutResult.localOnlyOffline);
          expect(repo.currentSession, isNull);
        }, _OfflineHttpOverrides());
      },
    );

    testWidgets(
      'offline sign-out routes to Welcome and displays offline notice banner',
      (tester) async {
        final authRepo = FakeAuthRepository(initialSession: createTestSession())
          ..failSignOutOffline = true;
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'Swap User',
            preferredCity: 'Bengaluru',
          ),
        );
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
        expect(find.text('Home — Authenticated Shell'), findsOneWidget);

        await tester.tap(find.text('Profile'));
        await tester.pumpAndSettle();
        final signOutBtn = find.text('Sign Out');
        await tester.ensureVisible(signOutBtn);
        await tester.pumpAndSettle();
        await tester.tap(signOutBtn);
        await tester.pumpAndSettle();

        expect(
          find.text('Coordinate nearby cash & UPI swaps safely'),
          findsOneWidget,
        );
        expect(
          find.text(
            'Signed out on this device while offline. Server session was not revoked.',
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('F-04 Production diagnostics blocking & expired session recovery', () {
    test(
      'EnvConfig enforces compile-time and environment diagnostics restrictions',
      () {
        expect(
          _envConfig(
            environment: AppEnvironment.development,
            isReleaseBuild: false,
          ).isDiagnosticsEnabled,
          isTrue,
        );
        expect(
          _envConfig(
            environment: AppEnvironment.staging,
            isReleaseBuild: false,
          ).isDiagnosticsEnabled,
          isTrue,
        );
        expect(
          _envConfig(
            environment: AppEnvironment.production,
            isReleaseBuild: false,
          ).isDiagnosticsEnabled,
          isFalse,
        );
        expect(
          _envConfig(
            environment: AppEnvironment.development,
            isReleaseBuild: true,
          ).isDiagnosticsEnabled,
          isFalse,
        );
      },
    );

    test(
      'BackendHealthNotifier ignores check requests when diagnostics are disabled',
      () async {
        final container = ProviderContainer(
          overrides: [
            envConfigProvider.overrideWithValue(
              _envConfig(environment: AppEnvironment.production),
            ),
            backendHealthRepositoryProvider.overrideWithValue(
              _ThrowingHealthRepo(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(backendHealthProvider.notifier)
            .checkConnectivity();
        final state = container.read(backendHealthProvider);
        expect(state.status, BackendHealthStatus.unavailable);
        expect(state.message, 'Diagnostics are disabled in production builds.');
      },
    );

    testWidgets(
      'Production hides diagnostics triggers, blocks /diagnostics routing, and locks screen',
      (tester) async {
        final authRepo = FakeAuthRepository();
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'Prod User',
            preferredCity: 'Bengaluru',
          ),
        );
        final intentRepo = FakeIntentRepository();
        final matchingRepo = FakeMatchingRepository();
        addTearDown(authRepo.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              envConfigProvider.overrideWithValue(
                _envConfig(environment: AppEnvironment.production),
              ),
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

        // Welcome hides diagnostics button in production.
        expect(
          find.text('Coordinate nearby cash & UPI swaps safely'),
          findsOneWidget,
        );
        expect(find.text('Backend Diagnostics (Dev)'), findsNothing);

        // Direct navigation to /diagnostics is rejected & redirected back to /welcome.
        final container = ProviderScope.containerOf(
          tester.element(find.byType(LocalExchangeApp)),
        );
        container.read(appRouterProvider).go(RouteNames.diagnosticsPath);
        await tester.pumpAndSettle();
        expect(find.text('Backend Diagnostics (Dev)'), findsNothing);
        expect(
          find.text('Coordinate nearby cash & UPI swaps safely'),
          findsOneWidget,
        );

        // Also sign in and verify SettingsPlaceholderScreen & authenticated /diagnostics redirect.
        await container
            .read(authProvider.notifier)
            .verifyOtp(phoneE164: '+919876543210', otp: '123456');
        await tester.pumpAndSettle();
        expect(find.text('Home — Authenticated Shell'), findsOneWidget);

        container.read(appRouterProvider).go(RouteNames.diagnosticsPath);
        await tester.pumpAndSettle();
        expect(find.text('Home — Authenticated Shell'), findsOneWidget);
        expect(find.text('Backend Diagnostics (Dev)'), findsNothing);
      },
    );

    testWidgets(
      'Production hides diagnostics in Settings and locks BackendDiagnosticsScreen',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              envConfigProvider.overrideWithValue(
                _envConfig(environment: AppEnvironment.production),
              ),
            ],
            child: const MaterialApp(home: SettingsPlaceholderScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Backend Diagnostics (Dev)'), findsNothing);

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              envConfigProvider.overrideWithValue(
                _envConfig(environment: AppEnvironment.production),
              ),
            ],
            child: const MaterialApp(home: BackendDiagnosticsScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Diagnostics Disabled'), findsOneWidget);
        expect(
          find.text(
            'Internal backend diagnostics are unavailable in production builds.',
          ),
          findsOneWidget,
        );
        expect(find.text('Run Connectivity Check'), findsNothing);
      },
    );

    testWidgets(
      'Expired session does not flash protected Home screen before recovery completes',
      (tester) async {
        final expired = createTestSession(expiresOffsetSeconds: -120);
        final refreshed = createTestSession(
          userId: 'recovered-user',
          expiresOffsetSeconds: 3600,
        );
        final authRepo = FakeAuthRepository(initialSession: expired)
          ..restoreDelay = const Duration(milliseconds: 80)
          ..restoredSessionOnRefresh = refreshed;
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'Recovered User',
            preferredCity: 'Bengaluru',
          ),
        );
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

        // After splash delay (20ms) while restoreSession (80ms) is still in flight,
        // user MUST remain on splash/loading — NO protected Home screen flash!
        await tester.pump(const Duration(milliseconds: 30));
        expect(find.text('Home — Authenticated Shell'), findsNothing);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(LocalExchangeApp)),
        );
        expect(container.read(authProvider).status, AppAuthStatus.loading);

        // Once restoreSession completes with a valid refreshed session, Home opens cleanly.
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pumpAndSettle();
        expect(
          container.read(authProvider).status,
          AppAuthStatus.authenticated,
        );
        expect(find.text('Home — Authenticated Shell'), findsOneWidget);
      },
    );

    testWidgets(
      'Invalid expired-session recovery exits loading and routes to Welcome safely',
      (tester) async {
        final expired = createTestSession(expiresOffsetSeconds: -120);
        final authRepo = FakeAuthRepository(initialSession: expired)
          ..restoreDelay = const Duration(milliseconds: 40)
          ..failRestoreAuth = true;
        final identityRepo = FakeIdentityRepository();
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

        // Attempt protected navigation while loading — must stay blocked.
        final container = ProviderScope.containerOf(
          tester.element(find.byType(LocalExchangeApp)),
        );
        container.read(appRouterProvider).go(RouteNames.homePath);
        await tester.pump(const Duration(milliseconds: 10));
        expect(find.text('Home — Authenticated Shell'), findsNothing);

        // Once invalid restore settles, recovers directly to Welcome (no infinite spinner).
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(
          container.read(authProvider).status,
          AppAuthStatus.unauthenticated,
        );
        expect(
          find.text('Coordinate nearby cash & UPI swaps safely'),
          findsOneWidget,
        );
      },
    );
  });

  group('F-11 Stable client idempotency keys across retries', () {
    test(
      'IdempotencyKeyManager reuses key across retries and rotates on new operations or changes',
      () {
        final manager = IdempotencyKeyManager();
        final uuidV4Pattern = RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        );

        final k1 = manager.resolveKey(scope: 'op_a', signature: 'u1|5000');
        expect(uuidV4Pattern.hasMatch(k1), isTrue);

        // Retry after transient network failure reuses exact key.
        manager.handleFailure('op_a', const NetworkException('offline'));
        final k1Retry = manager.resolveKey(scope: 'op_a', signature: 'u1|5000');
        expect(k1Retry, k1);

        // Changed parameters generate a fresh key.
        final k1Modified = manager.resolveKey(
          scope: 'op_a',
          signature: 'u1|6000',
        );
        expect(k1Modified, isNot(k1));

        // Different operation scope gets an independent key.
        final k2 = manager.resolveKey(scope: 'op_b', signature: 'u1|5000');
        expect(k2, isNot(k1Modified));
        expect(manager.activeKeyCount, 2);

        // Success clears only the completed scope.
        manager.completeSuccess('op_a');
        expect(manager.activeKeyCount, 1);
        final k1New = manager.resolveKey(scope: 'op_a', signature: 'u1|6000');
        expect(k1New, isNot(k1Modified));

        // Validation error invalidates scope key so revised retry gets a fresh key.
        manager.handleFailure('op_a', const ValidationException('bad'));
        final k1AfterValidation = manager.resolveKey(
          scope: 'op_a',
          signature: 'u1|6000',
        );
        expect(k1AfterValidation, isNot(k1New));

        // Reset clears everything (e.g. sign-out).
        manager.reset();
        expect(manager.activeKeyCount, 0);
      },
    );

    test(
      'IntentsNotifier.createIntent reuses idempotency key on network retry and rotates after success',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'Intent Creator',
            preferredCity: 'Bengaluru',
          ),
        );
        final intentRepo = FakeIntentRepository()
          ..forcedError = const NetworkException('Timeout', code: 'timeout');

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        container.read(identityProvider);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        container.read(intentsProvider);
        await Future<void>.delayed(Duration.zero);

        final deadline = DateTime.utc(2026, 12, 20, 12, 0);

        // Attempt 1 fails with timeout.
        final firstAttempt = await container
            .read(intentsProvider.notifier)
            .createIntent(
              haveType: LiquidityType.cash,
              needType: LiquidityType.upi,
              requestedAmountPaise: 250000,
              areaLabel: 'Indiranagar',
              approxLat: 12.9784,
              approxLng: 77.6408,
              discoveryRadiusMeters: 3000,
              availableUntil: deadline,
            );
        expect(firstAttempt, isNull);

        // Retry #2 succeeds with same logical parameters -> MUST reuse exact key.
        intentRepo.forcedError = null;
        final retryAttempt = await container
            .read(intentsProvider.notifier)
            .createIntent(
              haveType: LiquidityType.cash,
              needType: LiquidityType.upi,
              requestedAmountPaise: 250000,
              areaLabel: 'Indiranagar',
              approxLat: 12.9784,
              approxLng: 77.6408,
              discoveryRadiusMeters: 3000,
              availableUntil: deadline,
            );
        expect(retryAttempt, isNotNull);

        // Genuine second intent with identical fields after prior success -> MUST rotate key.
        final newOperation = await container
            .read(intentsProvider.notifier)
            .createIntent(
              haveType: LiquidityType.cash,
              needType: LiquidityType.upi,
              requestedAmountPaise: 250000,
              areaLabel: 'Indiranagar',
              approxLat: 12.9784,
              approxLng: 77.6408,
              discoveryRadiusMeters: 3000,
              availableUntil: deadline,
            );
        expect(newOperation, isNotNull);

        expect(intentRepo.capturedCreateIdempotencyKeys.length, 3);
        final k1 = intentRepo.capturedCreateIdempotencyKeys[0]!;
        final k2 = intentRepo.capturedCreateIdempotencyKeys[1]!;
        final k3 = intentRepo.capturedCreateIdempotencyKeys[2]!;
        expect(k2, k1);
        expect(k3, isNot(k1));
      },
    );

    test(
      'MatchesNotifier reuses idempotency keys on network retries across all 7 mutations',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'Match Tester',
            preferredCity: 'Bengaluru',
          ),
        );
        final intentRepo = FakeIntentRepository();
        final pendingIncoming = FakeMatchingRepository.createRecord(
          id: 'mr-accept',
          viewerRole: MatchViewerRole.target,
          status: MatchRequestStatus.pending,
        );
        final reservedAlloc = FakeMatchingRepository.createRecord(
          id: 'mr-meeting',
          viewerRole: MatchViewerRole.requester,
          status: MatchRequestStatus.convertedToAllocation,
          allocation: MatchAllocationSummary(
            id: 'alloc-meeting',
            allocatedAmountPaise: 100000,
            status: 'reserved',
            cashProviderIntentId: 'ci-1',
            upiProviderIntentId: 'ui-1',
            viewerIsCashProvider: true,
            reservedAt: DateTime.utc(2026, 12, 9, 10, 0),
            reservationExpiresAt: DateTime.now().toUtc().add(
              const Duration(hours: 2),
            ),
            exchangeSession: ExchangeSession(
              id: 'sess-meeting',
              allocationId: 'alloc-meeting',
              status: ExchangeSessionStatus.coordinating,
              rawStatus: 'coordinating',
              createdAt: DateTime.utc(2026, 12, 9, 10, 0),
              updatedAt: DateTime.utc(2026, 12, 9, 10, 0),
            ),
          ),
        );
        final cancelTarget = FakeMatchingRepository.createRecord(
          id: 'mr-cancel',
          viewerRole: MatchViewerRole.requester,
          status: MatchRequestStatus.convertedToAllocation,
          allocation: MatchAllocationSummary(
            id: 'alloc-cancel',
            allocatedAmountPaise: 100000,
            status: 'reserved',
            cashProviderIntentId: 'ci-2',
            upiProviderIntentId: 'ui-2',
            viewerIsCashProvider: true,
            reservedAt: DateTime.utc(2026, 12, 9, 10, 0),
            reservationExpiresAt: DateTime.now().toUtc().add(
              const Duration(hours: 2),
            ),
          ),
        );

        final matchingRepo = FakeMatchingRepository(
          seed: [pendingIncoming, reservedAlloc, cancelTarget],
        );

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
            matchingRepositoryProvider.overrideWithValue(matchingRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        container.read(identityProvider);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        container.read(matchesProvider);
        await Future<void>.delayed(Duration.zero);

        final notifier = container.read(matchesProvider.notifier);

        Future<void> verifyRetryReusesAndSuccessRotates(
          String opKey,
          Future<MatchRequestRecord?> Function() call, {
          bool invokeSecondOperation = true,
        }) async {
          matchingRepo.forcedError = const NetworkException(
            'offline',
            code: 'network_error',
          );
          expect(await call(), isNull);
          matchingRepo.forcedError = null;
          expect(await call(), isNotNull);
          final keys = matchingRepo.capturedIdempotencyKeys[opKey]!;
          expect(keys.length, 2, reason: '$opKey expected 2 calls');
          expect(keys[1], keys[0], reason: '$opKey retry must reuse same key');
          if (invokeSecondOperation) {
            // Slight note: only applicable when calling a second distinct op or repeatable op
            expect(await call(), isNotNull);
            expect(
              keys[2],
              isNot(keys[0]),
              reason: '$opKey new operation after success must rotate key',
            );
          }
        }

        // 1. sendMatchRequest (network retry -> reuse -> post-success new op -> rotate)
        await verifyRetryReusesAndSuccessRotates(
          'create_match_request',
          () => notifier.sendMatchRequest(
            requesterIntentId: 'req-i',
            targetIntentId: 'tgt-i',
            proposedAmountPaise: 50000,
          ),
        );

        // 2. respondToRequest
        await verifyRetryReusesAndSuccessRotates(
          'respond_to_match_request',
          () => notifier.respondToRequest(
            matchRequestId: 'mr-accept',
            action: MatchAction.accept,
          ),
          invokeSecondOperation: false,
        );

        // Seed peer proposal so approve/dispute/confirm also work smoothly:
        final meetTime = DateTime.now().toUtc().add(const Duration(hours: 1));

        // 3. proposeMeetingPoint (retry -> reuse -> after success new op -> rotate)
        matchingRepo.forcedError = const NetworkException('offline');
        expect(
          await notifier.proposeMeetingPoint(
            allocationId: 'alloc-meeting',
            placeName: 'Indiranagar Metro',
            placeAddress: '100 Feet Rd',
            exactLat: 12.9784,
            exactLng: 77.6408,
            proposedMeetAt: meetTime,
            isPublicPlaceAttested: true,
          ),
          isNull,
        );
        matchingRepo.forcedError = null;
        final afterPropose = await notifier.proposeMeetingPoint(
          allocationId: 'alloc-meeting',
          placeName: 'Indiranagar Metro',
          placeAddress: '100 Feet Rd',
          exactLat: 12.9784,
          exactLng: 77.6408,
          proposedMeetAt: meetTime,
          isPublicPlaceAttested: true,
        );
        expect(afterPropose, isNotNull);
        final proposeKeys =
            matchingRepo.capturedIdempotencyKeys['propose_meeting_point']!;
        expect(proposeKeys[1], proposeKeys[0]);

        // 4. respondToMeetingProposal (withdraw own proposal)
        final propId = afterPropose!.allocation!.locationProposals.first.id;
        await verifyRetryReusesAndSuccessRotates(
          'respond_to_meeting_proposal',
          () => notifier.respondToMeetingProposal(
            proposalId: propId,
            action: MeetingProposalAction.withdraw,
          ),
          invokeSecondOperation: false,
        );

        // Seed a peer-approved meetingConfirmed allocation for confirm & dispute tests:
        matchingRepo.replaceSeed([
          ...matchingRepo.snapshot,
          FakeMatchingRepository.createRecord(
            id: 'mr-confirm',
            viewerRole: MatchViewerRole.requester,
            status: MatchRequestStatus.convertedToAllocation,
            allocation: MatchAllocationSummary(
              id: 'alloc-confirm',
              allocatedAmountPaise: 100000,
              status: 'meeting_confirmed',
              cashProviderIntentId: 'ci-3',
              upiProviderIntentId: 'ui-3',
              viewerIsCashProvider: true,
              reservedAt: DateTime.utc(2026, 12, 9, 10, 0),
              reservationExpiresAt: DateTime.now().toUtc().add(
                const Duration(hours: 2),
              ),
              exchangeSession: ExchangeSession(
                id: 'sess-confirm',
                allocationId: 'alloc-confirm',
                status: ExchangeSessionStatus.meetingAgreed,
                rawStatus: 'meeting_agreed',
                createdAt: DateTime.utc(2026, 12, 9, 10, 0),
                updatedAt: DateTime.utc(2026, 12, 9, 10, 0),
              ),
            ),
          ),
          FakeMatchingRepository.createRecord(
            id: 'mr-dispute',
            viewerRole: MatchViewerRole.requester,
            status: MatchRequestStatus.convertedToAllocation,
            allocation: MatchAllocationSummary(
              id: 'alloc-dispute',
              allocatedAmountPaise: 100000,
              status: 'meeting_confirmed',
              cashProviderIntentId: 'ci-4',
              upiProviderIntentId: 'ui-4',
              viewerIsCashProvider: true,
              reservedAt: DateTime.utc(2026, 12, 9, 10, 0),
              reservationExpiresAt: DateTime.now().toUtc().add(
                const Duration(hours: 2),
              ),
              exchangeSession: ExchangeSession(
                id: 'sess-dispute',
                allocationId: 'alloc-dispute',
                status: ExchangeSessionStatus.meetingAgreed,
                rawStatus: 'meeting_agreed',
                createdAt: DateTime.utc(2026, 12, 9, 10, 0),
                updatedAt: DateTime.utc(2026, 12, 9, 10, 0),
              ),
            ),
          ),
        ]);
        await notifier.refresh();

        // 5. confirmExchangeCompletion
        await verifyRetryReusesAndSuccessRotates(
          'confirm_exchange_completion',
          () =>
              notifier.confirmExchangeCompletion(allocationId: 'alloc-confirm'),
          invokeSecondOperation: false,
        );

        // 6. cancelAllocation
        await verifyRetryReusesAndSuccessRotates(
          'cancel_match_allocation',
          () => notifier.cancelAllocation(
            allocationId: 'alloc-cancel',
            reason: 'Schedule conflict',
          ),
          invokeSecondOperation: false,
        );

        // 7. openExchangeDispute
        await verifyRetryReusesAndSuccessRotates(
          'open_exchange_dispute',
          () => notifier.openExchangeDispute(
            allocationId: 'alloc-dispute',
            reasonCode: DisputeReasonCode.counterpartyNoShow,
            description:
                'Counterparty did not arrive within 20 minutes at metro gate.',
          ),
          invokeSecondOperation: false,
        );
      },
    );
  });
}
