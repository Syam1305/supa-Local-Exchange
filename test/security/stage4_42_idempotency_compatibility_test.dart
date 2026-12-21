import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/core/network/idempotency_key_manager.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/presentation/identity_provider.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/intents/domain/liquidity_intent.dart';
import 'package:local_exchange/features/intents/presentation/intents_provider.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/matching/domain/match_request.dart';
import 'package:local_exchange/features/matching/presentation/matches_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/auth/auth_provider_and_flow_test.dart';
import '../features/identity/identity_provider_and_flow_test.dart';
import '../features/intents/intents_provider_and_flow_test.dart';
import '../features/matching/matching_provider_and_flow_test.dart';

void main() {
  group('Stage 4.42 Idempotency client compatibility & retention', () {
    test(
      'expired keys beyond client TTL are rotated instead of reused indefinitely',
      () {
        var now = DateTime.utc(2026, 12, 10, 10, 0, 0);
        final manager = IdempotencyKeyManager(clock: () => now);

        final initialKey = manager.resolveKey(
          scope: 'update_intent:i-1',
          signature: 'u1|i-1|250000',
        );

        // Retry within server retention window (e.g., +2 hours) reuses key.
        now = now.add(const Duration(hours: 2));
        manager.handleFailure(
          'update_intent:i-1',
          const NetworkException('Timeout', code: 'timeout'),
        );
        expect(
          manager.resolveKey(
            scope: 'update_intent:i-1',
            signature: 'u1|i-1|250000',
          ),
          initialKey,
        );

        // Past client TTL (23h <= server 24h), stale key must rotate cleanly.
        now = now.add(const Duration(hours: 21));
        final rotatedKey = manager.resolveKey(
          scope: 'update_intent:i-1',
          signature: 'u1|i-1|250000',
        );
        expect(rotatedKey, isNot(initialKey));
      },
    );

    test(
      'IntentsNotifier normalizes area/notes before generating stable retry key',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'Normalization Check',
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

        final notifier = container.read(intentsProvider.notifier);
        final targetUntil = DateTime.utc(2026, 12, 12, 12, 0);

        await notifier.createIntent(
          haveType: LiquidityType.cash,
          needType: LiquidityType.upi,
          requestedAmountPaise: 150000,
          areaLabel: '  Indiranagar   Metro  ',
          approxLat: 12.9716,
          approxLng: 77.5946,
          discoveryRadiusMeters: 3000,
          availableUntil: targetUntil,
          notes: '  Near   exit   gate  ',
        );
        expect(intentRepo.capturedCreateIdempotencyKeys.length, 1);
        final firstKey = intentRepo.capturedCreateIdempotencyKeys[0]!;

        intentRepo.forcedError = null;
        final created = await notifier.createIntent(
          haveType: LiquidityType.cash,
          needType: LiquidityType.upi,
          requestedAmountPaise: 150000,
          areaLabel: 'Indiranagar Metro',
          approxLat: 12.9716,
          approxLng: 77.5946,
          discoveryRadiusMeters: 3000,
          availableUntil: targetUntil,
          notes: 'Near exit gate',
        );
        expect(created, isNotNull);
        expect(intentRepo.capturedCreateIdempotencyKeys.length, 2);
        expect(intentRepo.capturedCreateIdempotencyKeys[1], firstKey);
        expect(created!.areaLabel, 'Indiranagar Metro');
        expect(created.notes, 'Near exit gate');
      },
    );

    test(
      'account switch clears pending keys so second user receives a fresh key',
      () async {
        final sessionUserA = createTestSession(
          userId: 'user-a-uuid',
          phone: '+919999900001',
        );
        final sessionUserB = createTestSession(
          userId: 'user-b-uuid',
          phone: '+919999900002',
        );
        final authRepo = FakeAuthRepository(initialSession: sessionUserA);
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'User Switch Check',
            preferredCity: 'Bengaluru',
          ),
        );
        final matchRepo =
            FakeMatchingRepository(
                seed: [
                  FakeMatchingRepository.createRecord(
                    id: 'mr-1',
                    viewerRole: MatchViewerRole.target,
                    status: MatchRequestStatus.pending,
                  ),
                ],
              )
              ..forcedError = const NetworkException(
                'Offline',
                code: 'network_error',
              );

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            matchingRepositoryProvider.overrideWithValue(matchRepo),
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

        await container
            .read(matchesProvider.notifier)
            .respondToRequest(
              matchRequestId: 'mr-1',
              action: MatchAction.accept,
            );
        final keysAfterA =
            matchRepo.capturedIdempotencyKeys['respond_to_match_request']!;
        expect(keysAfterA.length, 1);
        final userAKey = keysAfterA[0];

        authRepo.initialSession = null;
        authRepo.controller.add(
          const AuthState(AuthChangeEvent.signedOut, null),
        );
        await Future<void>.delayed(Duration.zero);
        authRepo.initialSession = sessionUserB;
        authRepo.controller.add(
          AuthState(AuthChangeEvent.signedIn, sessionUserB),
        );
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        container.read(matchesProvider);
        await Future<void>.delayed(Duration.zero);

        matchRepo.forcedError = null;
        await container
            .read(matchesProvider.notifier)
            .respondToRequest(
              matchRequestId: 'mr-1',
              action: MatchAction.accept,
            );
        final keysAfterB =
            matchRepo.capturedIdempotencyKeys['respond_to_match_request']!;
        expect(keysAfterB.length, 2);
        expect(keysAfterB[1], isNot(userAKey));
      },
    );
  });
}
