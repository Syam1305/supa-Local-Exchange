import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/matching/domain/exchange_dispute.dart';
import 'package:local_exchange/features/matching/domain/exchange_session.dart';
import 'package:local_exchange/features/matching/domain/match_request.dart';
import 'package:local_exchange/features/matching/presentation/matches_provider.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import 'matching_provider_and_flow_test.dart';

void main() {
  const unconfigured = SupabaseBootstrapResult(
    status: SupabaseBootstrapStatus.unconfigured,
    message: 'Unconfigured for unit test',
  );

  group('Stage 4.45 Batch 2A REL-01 Expired JWT Error Handling', () {
    test(
      'maps PostgREST PGRST301 (case-insensitive) to AuthFailureException',
      () async {
        var rpcCalls = 0;
        final repo = SupabaseMatchingRepository(
          bootstrapResult: unconfigured,
          hasAuthenticatedUserOverride: true,
          rpcCaller: (rpcName, params) async {
            rpcCalls++;
            throw const PostgrestException(
              message: 'JWSError (CompactDecodeError)',
              code: 'PGRST301',
            );
          },
        );

        final directUpper = repo.mapPostgrestError(
          const PostgrestException(message: 'JWT expired', code: 'PGRST301'),
        );
        expect(directUpper, isA<AuthFailureException>());
        expect(directUpper.code, 'session_expired');

        final directLower = repo.mapPostgrestError(
          const PostgrestException(message: 'JWS invalid', code: ' pgrst301 '),
        );
        expect(directLower, isA<AuthFailureException>());
        expect(directLower.code, 'session_expired');

        await expectLater(
          () => repo.openExchangeDispute(
            allocationId: 'alloc-1',
            reasonCode: DisputeReasonCode.counterpartyNoShow,
            description: 'Peer did not show up at the confirmed location.',
            idempotencyKey: '11111111-1111-4111-8111-111111111111',
          ),
          throwsA(
            isA<AuthFailureException>().having(
              (e) => e.code,
              'code',
              'session_expired',
            ),
          ),
        );
        // Must fail cleanly without silent RPC auto-retry
        expect(rpcCalls, 1);

        await expectLater(
          () => repo.fetchMyMatchRequests(),
          throwsA(
            isA<AuthFailureException>().having(
              (e) => e.code,
              'code',
              'session_expired',
            ),
          ),
        );
        expect(rpcCalls, 2);
      },
    );

    test(
      'maps JWT expired message to AuthFailureException without misclassifying unrelated expiry errors',
      () async {
        final repo = SupabaseMatchingRepository(
          bootstrapResult: unconfigured,
          hasAuthenticatedUserOverride: true,
          rpcCaller: (rpcName, params) async {
            if (rpcName == 'confirm_exchange_completion') {
              throw const AuthException(
                'JWT expired',
                statusCode: '401',
                code: 'session_expired',
              );
            }
            throw const PostgrestException(message: 'JWT expired', code: null);
          },
        );

        final noCodeJwtExpired = repo.mapPostgrestError(
          const PostgrestException(message: 'JWT expired'),
        );
        expect(noCodeJwtExpired, isA<AuthFailureException>());
        expect(noCodeJwtExpired.code, 'session_expired');

        final mixedCaseJwtExpired = repo.mapPostgrestError(
          const PostgrestException(
            message: 'Upstream error: jwt   expired on gateway',
            code: '401',
          ),
        );
        expect(mixedCaseJwtExpired, isA<AuthFailureException>());
        expect(mixedCaseJwtExpired.code, 'session_expired');

        await expectLater(
          () => repo.confirmExchangeCompletion(
            allocationId: 'alloc-2',
            idempotencyKey: '22222222-2222-4222-8222-222222222222',
          ),
          throwsA(
            isA<AuthFailureException>().having(
              (e) => e.code,
              'code',
              'session_expired',
            ),
          ),
        );

        // Unrelated domain expiry messages must NOT become AuthFailureException
        final allocExpired = repo.mapPostgrestError(
          const PostgrestException(
            message: 'ALLOCATION_EXPIRED: Scheduled meetup window has expired',
            code: '55000',
          ),
        );
        expect(allocExpired, isA<ValidationException>());
        expect(allocExpired.code, 'allocation_expired');

        final reqExpired = repo.mapPostgrestError(
          const PostgrestException(
            message: 'REQUEST_EXPIRED: Match request expired',
            code: '55000',
          ),
        );
        expect(reqExpired, isA<ValidationException>());
        expect(reqExpired.code, 'request_expired');
      },
    );

    test('preserves unrelated PostgREST error mappings', () {
      final repo = SupabaseMatchingRepository(bootstrapResult: unconfigured);

      final disputeExists = repo.mapPostgrestError(
        const PostgrestException(
          message: 'DISPUTE_ALREADY_EXISTS: Duplicate dispute',
          code: '23505',
        ),
      );
      expect(disputeExists, isA<ValidationException>());
      expect(disputeExists.code, 'dispute_already_exists');

      final unauthorized = repo.mapPostgrestError(
        const PostgrestException(
          message: 'UNAUTHORIZED: Authentication required',
          code: '42501',
        ),
      );
      expect(unauthorized, isA<AuthFailureException>());
      expect(unauthorized.code, 'unauthorized');

      final unknown = repo.mapPostgrestError(
        const PostgrestException(
          message: 'insert or update on table violates foreign key constraint',
          code: '23503',
        ),
      );
      expect(unknown, isA<UnexpectedAppException>());
      expect(unknown.code, '23503');
    });

    test(
      'preserves network failure mappings (SocketException and TimeoutException)',
      () async {
        final socketRepo = SupabaseMatchingRepository(
          bootstrapResult: unconfigured,
          hasAuthenticatedUserOverride: true,
          rpcCaller: (_, _) async => throw const SocketException('Offline'),
        );
        await expectLater(
          () => socketRepo.openExchangeDispute(
            allocationId: 'alloc-net',
            reasonCode: DisputeReasonCode.amountMismatch,
            description: 'Agreed amount mismatch observed during coordination.',
            idempotencyKey: '33333333-3333-4333-8333-333333333333',
          ),
          throwsA(
            isA<NetworkException>().having(
              (e) => e.code,
              'code',
              'network_error',
            ),
          ),
        );

        final timeoutRepo = SupabaseMatchingRepository(
          bootstrapResult: unconfigured,
          hasAuthenticatedUserOverride: true,
          rpcCaller: (_, _) async =>
              throw TimeoutException('Request timed out'),
        );
        await expectLater(
          () => timeoutRepo.openExchangeDispute(
            allocationId: 'alloc-timeout',
            reasonCode: DisputeReasonCode.safetyIncident,
            description: 'Safety concern reported at confirmed public venue.',
            idempotencyKey: '44444444-4444-4444-8444-444444444444',
          ),
          throwsA(
            isA<NetworkException>().having((e) => e.code, 'code', 'timeout'),
          ),
        );
      },
    );

    test(
      'never leaks JWT tokens or authorization headers in exposed error messages',
      () async {
        const fakeJwt = 'eyJhbGciOiJIUzI1NiJ9.secretPayload123.signature456';
        const fakeHeader = 'Authorization: Bearer $fakeJwt';
        final repo = SupabaseMatchingRepository(
          bootstrapResult: unconfigured,
          hasAuthenticatedUserOverride: true,
          rpcCaller: (_, _) async => throw const PostgrestException(
            message: 'JWT expired while validating $fakeHeader',
            code: 'PGRST301',
            details: 'Header rejected: $fakeHeader',
            hint: 'Refresh $fakeJwt',
          ),
        );

        AuthFailureException? caught;
        try {
          await repo.openExchangeDispute(
            allocationId: 'alloc-secret-check',
            reasonCode: DisputeReasonCode.other,
            description:
                'Checking that expired token errors never leak headers.',
            idempotencyKey: '55555555-5555-4555-8555-555555555555',
          );
        } on AuthFailureException catch (err) {
          caught = err;
        }

        expect(caught, isNotNull);
        expect(caught!.code, 'session_expired');
        expect(caught.message, isNot(contains('eyJ')));
        expect(caught.message, isNot(contains('Bearer')));
        expect(caught.message, isNot(contains('Authorization')));
        expect(caught.message, isNot(contains('secretPayload123')));
        expect(caught.toString(), isNot(contains('eyJ')));
        expect(caught.toString(), isNot(contains('Bearer')));
      },
    );

    test(
      'MatchesNotifier surfaces AuthFailureException without side-effect sign-out or auto-retry',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'Aarav',
            preferredCity: 'Bengaluru',
          ),
        );
        final intentRepo = FakeIntentRepository();
        final now = DateTime.now().toUtc();
        final record = FakeMatchingRepository.createRecord(
          id: 'mr-jwt-exp',
          status: MatchRequestStatus.convertedToAllocation,
          allocation: MatchAllocationSummary(
            id: 'alloc-jwt-exp',
            allocatedAmountPaise: 150000,
            status: 'meeting_confirmed',
            cashProviderIntentId: 'c1',
            upiProviderIntentId: 'u1',
            viewerIsCashProvider: true,
            reservedAt: now.subtract(const Duration(minutes: 20)),
            reservationExpiresAt: now.add(const Duration(hours: 2)),
            exchangeSession: ExchangeSession(
              id: 'sess-jwt-exp',
              allocationId: 'alloc-jwt-exp',
              status: ExchangeSessionStatus.meetingAgreed,
              rawStatus: 'meeting_agreed',
              scheduledMeetAt: now.add(const Duration(minutes: 30)),
              createdAt: now.subtract(const Duration(minutes: 20)),
              updatedAt: now.subtract(const Duration(minutes: 10)),
            ),
          ),
        );
        final matchingRepo = FakeMatchingRepository(seed: [record])
          ..forcedError = const AuthFailureException(
            'Your session has expired. Please sign in again.',
            code: 'session_expired',
          );

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
            matchingRepositoryProvider.overrideWithValue(matchingRepo),
          ],
        );
        addTearDown(() {
          container.dispose();
          authRepo.dispose();
        });

        final sub = container.listen(matchesProvider, (_, _) {});
        addTearDown(sub.close);
        for (
          var i = 0;
          i < 20 && !container.read(matchesProvider).hasLoaded;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }

        final result = await container
            .read(matchesProvider.notifier)
            .openExchangeDispute(
              allocationId: 'alloc-jwt-exp',
              reasonCode: DisputeReasonCode.counterpartyNoShow,
              description:
                  'Attempted dispute submission with an expired session.',
            );

        expect(result, isNull);
        expect(matchingRepo.openDisputeCallCount, 1);
        expect(authRepo.signOutCallCount, 0);
        expect(
          container.read(matchesProvider).errorMessage,
          'Your session has expired. Please sign in again.',
        );

        // Next retry generates a fresh idempotency key after AuthFailureException cleared the failed key
        matchingRepo.forcedError = null;
        final retryResult = await container
            .read(matchesProvider.notifier)
            .openExchangeDispute(
              allocationId: 'alloc-jwt-exp',
              reasonCode: DisputeReasonCode.counterpartyNoShow,
              description:
                  'Attempted dispute submission with an expired session.',
            );
        expect(retryResult, isNotNull);
        final disputeKeys =
            matchingRepo.capturedIdempotencyKeys['open_exchange_dispute']!;
        expect(disputeKeys.length, 2);
        expect(disputeKeys[1], isNot(disputeKeys[0]));
      },
    );
  });
}
