import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/auth/presentation/auth_provider.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/presentation/identity_provider.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/intents/domain/liquidity_intent.dart';
import 'package:local_exchange/features/intents/presentation/intents_provider.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/auth/auth_provider_and_flow_test.dart';
import '../features/identity/identity_provider_and_flow_test.dart';
import '../features/intents/intents_provider_and_flow_test.dart';

LiquidityIntent _seedIntent({
  String id = 'intent-440-1',
  IntentStatus status = IntentStatus.active,
  int requestedAmountPaise = 500000,
}) {
  final now = DateTime.utc(2026, 12, 10, 9, 0);
  return LiquidityIntent(
    id: id,
    haveType: LiquidityType.cash,
    needType: LiquidityType.upi,
    requestedAmountPaise: requestedAmountPaise,
    reservedAmountPaise: 0,
    completedAmountPaise: 0,
    remainingAmountPaise: requestedAmountPaise,
    areaLabel: 'Indiranagar, Bengaluru',
    approxGeohash: 'tdr1y9',
    discoveryRadiusMeters: 3000,
    availableFrom: now,
    availableUntil: now.add(const Duration(days: 5)),
    notes: 'Initial note',
    status: status,
    version: 1,
    createdAt: now,
    updatedAt: now,
  );
}

final RegExp _uuidV4Regex = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

class _RealHttpOverrides extends HttpOverrides {}

Future<(ProviderContainer, FakeAuthRepository, FakeIntentRepository)>
_createReadyIntentsHarness({String userId = 'auth-user-440-a'}) async {
  final authRepo = FakeAuthRepository(
    initialSession: createTestSession(userId: userId),
  );
  final identityRepo = FakeIdentityRepository(
    initialIdentity: FakeIdentityRepository.createDefaultIdentity(
      profileCompleted: true,
      displayName: 'Intent Owner',
      preferredCity: 'Bengaluru',
    ),
  );
  final intentRepo = FakeIntentRepository(initialIntents: [_seedIntent()]);

  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(authRepo),
      identityRepositoryProvider.overrideWithValue(identityRepo),
      intentRepositoryProvider.overrideWithValue(intentRepo),
    ],
  );

  container.read(identityProvider);
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
  container.read(intentsProvider);
  await Future<void>.delayed(Duration.zero);

  return (container, authRepo, intentRepo);
}

void main() {
  group('Stage 4.40 — Intent Lifecycle Idempotency (update / pause / cancel)', () {
    test(
      'updateIntent generates UUIDv4 key, reuses on network/timeout/ambiguous errors, rotates on change or success, clears on validation error',
      () async {
        final (container, authRepo, intentRepo) =
            await _createReadyIntentsHarness();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final notifier = container.read(intentsProvider.notifier);
        final deadline = DateTime.utc(2026, 12, 20, 12, 0);

        // 1. Offline failure + 2. Ambiguous timeout both preserve original key.
        intentRepo.forcedError = const NetworkException(
          'Offline',
          code: 'network_error',
        );
        expect(
          await notifier.updateIntent(
            intentId: 'intent-440-1',
            requestedAmountPaise: 600000,
            notes: 'Updated notes',
            availableUntil: deadline,
          ),
          isNull,
        );

        intentRepo.forcedError = const NetworkException(
          'Timed out',
          code: 'timeout',
        );
        expect(
          await notifier.updateIntent(
            intentId: 'intent-440-1',
            requestedAmountPaise: 600000,
            notes: 'Updated notes',
            availableUntil: deadline,
          ),
          isNull,
        );

        // 3. Ambiguous unexpected failure preserves original key.
        intentRepo.forcedError = const UnexpectedAppException(
          'Gateway 502',
          code: '502',
        );
        expect(
          await notifier.updateIntent(
            intentId: 'intent-440-1',
            requestedAmountPaise: 600000,
            notes: 'Updated notes',
            availableUntil: deadline,
          ),
          isNull,
        );

        // 4. Retry succeeds -> forwards the exact same key.
        intentRepo.forcedError = null;
        final ok = await notifier.updateIntent(
          intentId: 'intent-440-1',
          requestedAmountPaise: 600000,
          notes: 'Updated notes',
          availableUntil: deadline,
        );
        expect(ok, isNotNull);

        final kInitial = intentRepo.capturedUpdateIdempotencyKeys[0]!;
        expect(_uuidV4Regex.hasMatch(kInitial), isTrue);
        expect(intentRepo.capturedUpdateIdempotencyKeys[1], kInitial);
        expect(intentRepo.capturedUpdateIdempotencyKeys[2], kInitial);
        expect(intentRepo.capturedUpdateIdempotencyKeys[3], kInitial);

        // 5. New logical update after confirmed success rotates to a new key.
        final secondOk = await notifier.updateIntent(
          intentId: 'intent-440-1',
          requestedAmountPaise: 600000,
          notes: 'Updated notes',
          availableUntil: deadline,
        );
        expect(secondOk, isNotNull);
        final kPostSuccess = intentRepo.capturedUpdateIdempotencyKeys[4]!;
        expect(_uuidV4Regex.hasMatch(kPostSuccess), isTrue);
        expect(kPostSuccess, isNot(kInitial));

        // 6. Changing parameters rotates fingerprint immediately even on failed attempt.
        intentRepo.forcedError = const NetworkException(
          'Timeout',
          code: 'timeout',
        );
        await notifier.updateIntent(
          intentId: 'intent-440-1',
          requestedAmountPaise: 650000,
          notes: 'Updated notes',
          availableUntil: deadline,
        );
        final kChangedAmt = intentRepo.capturedUpdateIdempotencyKeys[5]!;
        expect(kChangedAmt, isNot(kPostSuccess));

        // Subsequent parameter change (clearNotes) rotates again rather than reusing kChangedAmt.
        await notifier.updateIntent(
          intentId: 'intent-440-1',
          requestedAmountPaise: 650000,
          clearNotes: true,
          availableUntil: deadline,
        );
        final kChangedClear = intentRepo.capturedUpdateIdempotencyKeys[6]!;
        expect(kChangedClear, isNot(kChangedAmt));

        // 7. Terminal ValidationException clears active key so subsequent retry gets a fresh key.
        intentRepo.forcedError = const ValidationException(
          'Rejected',
          code: 'invalid_amount',
        );
        expect(
          await notifier.updateIntent(
            intentId: 'intent-440-1',
            requestedAmountPaise: 700000,
          ),
          isNull,
        );
        final kBeforeValidation = intentRepo.capturedUpdateIdempotencyKeys[7]!;

        intentRepo.forcedError = null;
        await notifier.updateIntent(
          intentId: 'intent-440-1',
          requestedAmountPaise: 700000,
        );
        final kAfterValidation = intentRepo.capturedUpdateIdempotencyKeys[8]!;
        expect(kAfterValidation, isNot(kBeforeValidation));
      },
    );

    test(
      'togglePause reuses key on transient failure, rotates when pause direction flips or succeeds, clears on validation failure',
      () async {
        final (container, authRepo, intentRepo) =
            await _createReadyIntentsHarness();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final notifier = container.read(intentsProvider.notifier);

        // Pause attempt fails with timeout then succeeds -> reuses exact key.
        intentRepo.forcedError = const NetworkException(
          'Timed out',
          code: 'timeout',
        );
        expect(
          await notifier.togglePause(intentId: 'intent-440-1', pause: true),
          isFalse,
        );
        intentRepo.forcedError = null;
        expect(
          await notifier.togglePause(intentId: 'intent-440-1', pause: true),
          isTrue,
        );
        final kPause1 = intentRepo.capturedPauseIdempotencyKeys[0]!;
        expect(_uuidV4Regex.hasMatch(kPause1), isTrue);
        expect(intentRepo.capturedPauseIdempotencyKeys[1], kPause1);

        // Switching to resume after success gets a new key; changing direction while failing also rotates.
        intentRepo.forcedError = const NetworkException(
          'Offline',
          code: 'network_error',
        );
        expect(
          await notifier.togglePause(intentId: 'intent-440-1', pause: false),
          isFalse,
        );
        final kResumeFail = intentRepo.capturedPauseIdempotencyKeys[2]!;
        expect(kResumeFail, isNot(kPause1));

        // Retry resume with same direction reuses kResumeFail.
        intentRepo.forcedError = null;
        expect(
          await notifier.togglePause(intentId: 'intent-440-1', pause: false),
          isTrue,
        );
        expect(intentRepo.capturedPauseIdempotencyKeys[3], kResumeFail);

        // Terminal ValidationException clears pause key.
        intentRepo.forcedError = const ValidationException(
          'Cannot pause',
          code: 'invalid_transition',
        );
        expect(
          await notifier.togglePause(intentId: 'intent-440-1', pause: true),
          isFalse,
        );
        final kTermFail = intentRepo.capturedPauseIdempotencyKeys[4]!;
        intentRepo.forcedError = null;
        expect(
          await notifier.togglePause(intentId: 'intent-440-1', pause: true),
          isTrue,
        );
        expect(intentRepo.capturedPauseIdempotencyKeys[5], isNot(kTermFail));
      },
    );

    test(
      'cancelIntent reuses key across retries, rotates on reason change or success, and resets on sign-out / account switch',
      () async {
        final (container, authRepo, intentRepo) =
            await _createReadyIntentsHarness();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final notifier = container.read(intentsProvider.notifier);

        // Cancel fails with NetworkException -> retry reuses exact key.
        intentRepo.forcedError = const NetworkException(
          'Offline',
          code: 'network_error',
        );
        expect(
          await notifier.cancelIntent(
            intentId: 'intent-440-1',
            reason: 'Plans changed',
          ),
          isFalse,
        );
        final kCancel1 = intentRepo.capturedCancelIdempotencyKeys[0]!;
        expect(_uuidV4Regex.hasMatch(kCancel1), isTrue);

        // Ambiguous timeout preserves same key.
        intentRepo.forcedError = const NetworkException(
          'Timeout',
          code: 'timeout',
        );
        expect(
          await notifier.cancelIntent(
            intentId: 'intent-440-1',
            reason: 'Plans changed',
          ),
          isFalse,
        );
        expect(intentRepo.capturedCancelIdempotencyKeys[1], kCancel1);

        // Changing cancellation reason rotates key immediately.
        expect(
          await notifier.cancelIntent(
            intentId: 'intent-440-1',
            reason: 'Different reason',
          ),
          isFalse,
        );
        final kCancelReasonChanged =
            intentRepo.capturedCancelIdempotencyKeys[2]!;
        expect(kCancelReasonChanged, isNot(kCancel1));

        // Sign out and re-authenticate as a different user -> pending cached keys MUST reset!
        await container.read(authProvider.notifier).signOut();
        await Future<void>.delayed(Duration.zero);

        await authRepo.verifyPhoneOtp(
          phoneE164: '+919876500002',
          otp: '123456',
        );
        for (var i = 0; i < 10; i++) {
          await Future<void>.delayed(Duration.zero);
          if (container.read(intentsProvider).hasLoaded) break;
        }

        // Re-trying same cancel parameters under new user gets a brand-new key
        // rather than reusing the prior user's key, and succeeds when network recovers.
        intentRepo.forcedError = const NetworkException(
          'Timeout',
          code: 'timeout',
        );
        expect(
          await container
              .read(intentsProvider.notifier)
              .cancelIntent(
                intentId: 'intent-440-1',
                reason: 'Different reason',
              ),
          isFalse,
        );
        final kUserBRetryFail = intentRepo.capturedCancelIdempotencyKeys[3]!;
        expect(kUserBRetryFail, isNot(kCancelReasonChanged));

        // Retry succeeds -> forwards kUserBRetryFail cleanly.
        intentRepo.forcedError = null;
        expect(
          await container
              .read(intentsProvider.notifier)
              .cancelIntent(
                intentId: 'intent-440-1',
                reason: 'Different reason',
              ),
          isTrue,
        );
        expect(intentRepo.capturedCancelIdempotencyKeys[4], kUserBRetryFail);

        // Subsequent new cancel after success generates a new key (and clears on validation error).
        intentRepo.forcedError = const ValidationException(
          'Cannot cancel',
          code: 'active_reservations',
        );
        expect(
          await container
              .read(intentsProvider.notifier)
              .cancelIntent(
                intentId: 'intent-440-1',
                reason: 'Different reason',
              ),
          isFalse,
        );
        final kAfterSuccessAndValidation =
            intentRepo.capturedCancelIdempotencyKeys[5]!;
        expect(kAfterSuccessAndValidation, isNot(kUserBRetryFail));
      },
    );

    test(
      'SupabaseIntentRepository forwards exact p_idempotency_key on update, pause, and cancel RPC retries',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final capturedBodies = <Map<String, dynamic>>[];
          final capturedPaths = <String>[];
          var failFirstUpdate = true;

          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));

          server.listen((request) async {
            capturedPaths.add(request.uri.path);
            final rawBody = await utf8.decoder.bind(request).join();
            capturedBodies.add(
              Map<String, dynamic>.from(jsonDecode(rawBody) as Map),
            );

            if (request.uri.path.endsWith('/update_my_liquidity_intent') &&
                failFirstUpdate) {
              failFirstUpdate = false;
              // Drop socket abruptly to trigger a retryable transport error.
              await request.response.close();
              return;
            }

            request.response.statusCode = 200;
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode({
                'id': 'intent-srv-1',
                'have_type': 'cash',
                'need_type': 'upi',
                'requested_amount_paise': 500000,
                'reserved_amount_paise': 0,
                'completed_amount_paise': 0,
                'remaining_amount_paise': 500000,
                'area_label': 'Indiranagar, Bengaluru',
                'approx_geohash': 'tdr1y9',
                'discovery_radius_meters': 3000,
                'available_from': '2026-12-10T09:00:00.000Z',
                'available_until': '2026-12-15T09:00:00.000Z',
                'notes': null,
                'status': 'active',
                'version': 2,
                'created_at': '2026-12-10T09:00:00.000Z',
                'updated_at': '2026-12-10T09:01:00.000Z',
                'status_history': const <dynamic>[],
              }),
            );
            await request.response.close();
          });

          final header = base64Url.encode(utf8.encode('{"alg":"HS256"}'));
          final payload = base64Url.encode(utf8.encode('{"role":"anon"}'));
          final client = SupabaseClient(
            'http://127.0.0.1:${server.port}',
            '$header.$payload.sig',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          );
          addTearDown(client.dispose);

          final repo = SupabaseIntentRepository(
            bootstrapResult: SupabaseBootstrapResult(
              status: SupabaseBootstrapStatus.initialized,
              message: 'ready',
              client: client,
            ),
          );

          const updKey = '11111111-1111-4111-8111-111111111111';
          await expectLater(
            () => repo.updateIntent(
              intentId: 'intent-srv-1',
              requestedAmountPaise: 500000,
              idempotencyKey: updKey,
            ),
            throwsA(isA<AppException>()),
          );
          await repo.updateIntent(
            intentId: 'intent-srv-1',
            requestedAmountPaise: 500000,
            idempotencyKey: updKey,
          );

          const pauseKey = '22222222-2222-4222-8222-222222222222';
          await repo.setIntentPaused(
            intentId: 'intent-srv-1',
            pause: true,
            idempotencyKey: pauseKey,
          );

          const cancelKey = '33333333-3333-4333-8333-333333333333';
          await repo.cancelIntent(
            intentId: 'intent-srv-1',
            reason: 'Done',
            idempotencyKey: cancelKey,
          );

          expect(capturedPaths, [
            '/rest/v1/rpc/update_my_liquidity_intent',
            '/rest/v1/rpc/update_my_liquidity_intent',
            '/rest/v1/rpc/pause_my_liquidity_intent',
            '/rest/v1/rpc/cancel_my_liquidity_intent',
          ]);
          expect(capturedBodies[0]['p_idempotency_key'], updKey);
          expect(capturedBodies[1]['p_idempotency_key'], updKey);
          expect(capturedBodies[2]['p_idempotency_key'], pauseKey);
          expect(capturedBodies[3]['p_idempotency_key'], cancelKey);
        }, _RealHttpOverrides());
      },
    );
  });
}
