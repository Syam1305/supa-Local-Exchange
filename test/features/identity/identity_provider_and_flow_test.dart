import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/auth/presentation/auth_provider.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/identity_state.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/identity/presentation/identity_provider.dart';

import '../auth/auth_provider_and_flow_test.dart';

class FakeIdentityRepository implements IdentityRepository {
  FakeIdentityRepository({
    PlatformIdentity? initialIdentity,
    this.failProvision = false,
    this.provisionError = const NetworkException(
      'Unable to reach server.',
      code: 'network_error',
    ),
    this.onProvision,
    this.failUpdate = false,
    this.updateError = const ValidationException(
      'Server validation rejected profile field.',
      code: 'invalid_display_name',
    ),
  }) : storedIdentity = initialIdentity;

  PlatformIdentity? storedIdentity;
  bool failProvision;
  AppException provisionError;
  Future<PlatformIdentity> Function(int attempt)? onProvision;
  bool failUpdate;
  AppException updateError;

  int provisionCallCount = 0;
  int updateCallCount = 0;
  String? lastSubmittedDisplayName;

  static PlatformIdentity createDefaultIdentity({
    String platformUserId = 'pu-1',
    String publicId = 'LEX-7K9M2P',
    bool profileCompleted = false,
    String displayName = '',
    String preferredCity = '',
    String preferredLanguage = 'en',
    String? bio,
    int completedExchangesCount = 0,
    ReliabilityTier reliabilityTier = ReliabilityTier.newMember,
  }) {
    final now = DateTime.utc(2026, 11, 30, 10, 0);
    return PlatformIdentity(
      platformUserId: platformUserId,
      publicId: publicId,
      accountStatus: AccountStatus.active,
      displayName: displayName,
      preferredCity: preferredCity,
      preferredLanguage: preferredLanguage,
      bio: bio,
      profileCompleted: profileCompleted,
      basicVerificationStatus: BasicVerificationStatus.phoneVerified,
      completedExchangesCount: completedExchangesCount,
      reliabilityTier: reliabilityTier,
      termsAcceptedAt: profileCompleted ? now : null,
      privacyAcceptedAt: profileCompleted ? now : null,
    );
  }

  @override
  Future<PlatformIdentity> provisionUser() async {
    provisionCallCount++;
    final handler = onProvision;
    if (handler != null) {
      return handler(provisionCallCount);
    }
    if (failProvision) {
      throw provisionError;
    }
    storedIdentity ??= createDefaultIdentity();
    return storedIdentity!;
  }

  @override
  Future<PlatformIdentity> updateMyProfile({
    required String displayName,
    required String preferredCity,
    required String preferredLanguage,
    String? bio,
    required bool acceptTerms,
    required bool acceptPrivacy,
  }) async {
    updateCallCount++;
    lastSubmittedDisplayName = displayName;
    if (failUpdate) {
      throw updateError;
    }
    if (!acceptTerms || !acceptPrivacy) {
      throw const ValidationException(
        'Terms and privacy acceptance required.',
        code: 'terms_required',
      );
    }

    final base = storedIdentity ?? createDefaultIdentity();
    final now = DateTime.utc(2026, 11, 30, 10, 5);
    storedIdentity = base.copyWith(
      displayName: displayName.trim(),
      preferredCity: preferredCity.trim(),
      preferredLanguage: preferredLanguage.trim(),
      bio: (bio == null || bio.trim().isEmpty) ? null : bio.trim(),
      clearBio: bio == null || bio.trim().isEmpty,
      profileCompleted: true,
      termsAcceptedAt: base.termsAcceptedAt ?? now,
      privacyAcceptedAt: base.privacyAcceptedAt ?? now,
    );
    return storedIdentity!;
  }
}

void main() {
  test(
    'Provisioning runs after session restoration and preserves data across retries',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository();
      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      expect(
        container.read(identityProvider).status,
        IdentityProvisioningStatus.loading,
      );

      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final firstState = container.read(identityProvider);
      expect(firstState.status, IdentityProvisioningStatus.ready);
      expect(firstState.identity?.publicId, 'LEX-7K9M2P');
      expect(firstState.identity?.profileCompleted, isFalse);
      expect(identityRepo.provisionCallCount, 1);

      final saved = await container
          .read(identityProvider.notifier)
          .updateProfile(
            displayName: '  Aarav   S  ',
            preferredCity: ' Bengaluru ',
            preferredLanguage: 'en',
            bio: 'Evening slots',
            acceptTerms: true,
            acceptPrivacy: true,
          );
      expect(saved, isTrue);
      expect(identityRepo.lastSubmittedDisplayName, 'Aarav S');
      expect(
        container.read(identityProvider).identity?.profileCompleted,
        isTrue,
      );

      // Re-provisioning (e.g. retry or restart) must not reset profile or public ID
      await container.read(identityProvider.notifier).retryProvisioning();
      final reprovisioned = container.read(identityProvider);
      expect(identityRepo.provisionCallCount, 2);
      expect(reprovisioned.identity?.publicId, 'LEX-7K9M2P');
      expect(reprovisioned.identity?.displayName, 'Aarav S');
      expect(reprovisioned.identity?.profileCompleted, isTrue);
      expect(
        reprovisioned.identity?.reliabilityTier,
        ReliabilityTier.newMember,
      );
      expect(reprovisioned.identity?.completedExchangesCount, 0);
    },
  );

  test(
    'Provisioning failure blocks ready state and recovers on retry',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(failProvision: true);
      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          identityProvisionRetryBackoffProvider.overrideWithValue(
            Duration.zero,
          ),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      container.read(identityProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final errState = container.read(identityProvider);
      expect(identityRepo.provisionCallCount, 2);
      expect(errState.status, IdentityProvisioningStatus.error);
      expect(errState.identity, isNull);
      expect(errState.errorMessage, contains('Unable to reach server'));

      identityRepo.failProvision = false;
      await container.read(identityProvider.notifier).retryProvisioning();

      final recovered = container.read(identityProvider);
      expect(recovered.status, IdentityProvisioningStatus.ready);
      expect(recovered.identity?.publicId, 'LEX-7K9M2P');
    },
  );

  test('Sign-out resets IdentityState to unauthenticated', () async {
    final authRepo = FakeAuthRepository(initialSession: createTestSession());
    final identityRepo = FakeIdentityRepository();
    final container = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(authRepo),
        identityRepositoryProvider.overrideWithValue(identityRepo),
      ],
    );
    addTearDown(() {
      container.dispose();
      authRepo.dispose();
    });

    container.read(identityProvider);
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(identityProvider).status,
      IdentityProvisioningStatus.ready,
    );

    await container.read(authProvider.notifier).signOut();
    expect(
      container.read(identityProvider).status,
      IdentityProvisioningStatus.unauthenticated,
    );
    expect(container.read(identityProvider).identity, isNull);
  });

  test(
    'refreshIdentity updates reliability standing in place without leaving ready state',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
          displayName: 'Aarav',
          preferredCity: 'Bengaluru',
        ),
      );
      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      final statusChanges = <IdentityProvisioningStatus>[];
      container.listen<IdentityState>(
        identityProvider,
        (prev, next) => statusChanges.add(next.status),
      );

      container.read(identityProvider);
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(identityProvider).status,
        IdentityProvisioningStatus.ready,
      );
      statusChanges.clear();

      // Simulate server updating completed exchanges count & reliability tier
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

      final refreshed = await container
          .read(identityProvider.notifier)
          .refreshIdentity(silent: true);
      expect(refreshed, isTrue);
      expect(
        container.read(identityProvider).status,
        IdentityProvisioningStatus.ready,
      );
      expect(
        container.read(identityProvider).identity?.completedExchangesCount,
        3,
      );
      expect(
        container.read(identityProvider).identity?.reliabilityTier,
        ReliabilityTier.established,
      );
      // Must stay ready throughout so router never triggers an unwanted redirect loop.
      expect(
        statusChanges.every((s) => s == IdentityProvisioningStatus.ready),
        isTrue,
      );

      // Silent failure preserves identity with no error banner; explicit failure surfaces message while keeping ready state.
      identityRepo.failProvision = true;
      final silentFailed = await container
          .read(identityProvider.notifier)
          .refreshIdentity(silent: true);
      expect(silentFailed, isFalse);
      expect(container.read(identityProvider).errorMessage, isNull);
      expect(
        container.read(identityProvider).identity?.completedExchangesCount,
        3,
      );

      final manualFailed = await container
          .read(identityProvider.notifier)
          .refreshIdentity(silent: false);
      expect(manualFailed, isFalse);
      expect(
        container.read(identityProvider).status,
        IdentityProvisioningStatus.ready,
      );
      expect(
        container.read(identityProvider).errorMessage,
        contains('Unable to reach server'),
      );
    },
  );

  test(
    'First provisioning attempt succeeds without invoking retry or backoff',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository();
      var delayCallCount = 0;

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          identityProvisionDelayProvider.overrideWithValue((_) async {
            delayCallCount++;
          }),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      container.read(identityProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final state = container.read(identityProvider);
      expect(state.status, IdentityProvisioningStatus.ready);
      expect(state.identity?.publicId, 'LEX-7K9M2P');
      expect(identityRepo.provisionCallCount, 1);
      expect(delayCallCount, 0);
    },
  );

  test(
    'First attempt times out and second attempt recovers automatically without intermediate error state',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final observedStatuses = <IdentityProvisioningStatus>[];
      final recordedBackoffs = <Duration>[];
      final identityRepo = FakeIdentityRepository(
        onProvision: (attempt) async {
          if (attempt == 1) {
            throw TimeoutException('Timed out');
          }
          return FakeIdentityRepository.createDefaultIdentity(
            publicId: 'LEX-MFD6BB',
          );
        },
      );

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          identityProvisionDelayProvider.overrideWithValue((delay) async {
            recordedBackoffs.add(delay);
          }),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      container.listen<IdentityState>(
        identityProvider,
        (prev, next) => observedStatuses.add(next.status),
        fireImmediately: true,
      );

      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final state = container.read(identityProvider);
      expect(identityRepo.provisionCallCount, 2);
      expect(recordedBackoffs, [IdentityNotifier.defaultRetryBackoff]);
      expect(state.status, IdentityProvisioningStatus.ready);
      expect(state.identity?.publicId, 'LEX-MFD6BB');
      expect(
        observedStatuses,
        isNot(contains(IdentityProvisioningStatus.error)),
      );
      expect(observedStatuses.first, IdentityProvisioningStatus.loading);
      expect(observedStatuses.last, IdentityProvisioningStatus.ready);
    },
  );

  test(
    'First attempt transient network error triggers one automatic retry and recovers',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final observedStatuses = <IdentityProvisioningStatus>[];
      final identityRepo = FakeIdentityRepository(
        onProvision: (attempt) async {
          if (attempt == 1) {
            throw const SocketException('Temporary DNS glitch');
          }
          return FakeIdentityRepository.createDefaultIdentity(
            publicId: 'LEX-RJM9SD',
          );
        },
      );

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          identityProvisionDelayProvider.overrideWithValue((_) async {}),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      container.listen<IdentityState>(
        identityProvider,
        (prev, next) => observedStatuses.add(next.status),
        fireImmediately: true,
      );

      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final state = container.read(identityProvider);
      expect(identityRepo.provisionCallCount, 2);
      expect(state.status, IdentityProvisioningStatus.ready);
      expect(state.identity?.publicId, 'LEX-RJM9SD');
      expect(
        observedStatuses,
        isNot(contains(IdentityProvisioningStatus.error)),
      );
    },
  );

  test(
    'Both provisioning attempts time out and surface error state after exactly two attempts',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      var delayCallCount = 0;
      final identityRepo = FakeIdentityRepository(
        onProvision: (attempt) async {
          throw const NetworkException(
            'Account setup timed out. Check your connection and retry.',
            code: 'timeout',
          );
        },
      );

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          identityProvisionDelayProvider.overrideWithValue((_) async {
            delayCallCount++;
          }),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      container.read(identityProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final state = container.read(identityProvider);
      expect(identityRepo.provisionCallCount, 2);
      expect(delayCallCount, 1);
      expect(state.status, IdentityProvisioningStatus.error);
      expect(state.errorCode, 'timeout');

      // Manual Retry Setup recovers cleanly after both automatic attempts fail
      identityRepo.onProvision = (attempt) async {
        return FakeIdentityRepository.createDefaultIdentity(
          publicId: 'LEX-MFD6BB',
          profileCompleted: true,
          displayName: 'UserA',
          preferredCity: 'Mumbai',
        );
      };

      await container.read(identityProvider.notifier).retryProvisioning();
      final recovered = container.read(identityProvider);
      expect(identityRepo.provisionCallCount, 3);
      expect(recovered.status, IdentityProvisioningStatus.ready);
      expect(recovered.identity?.publicId, 'LEX-MFD6BB');
      expect(recovered.identity?.displayName, 'UserA');
    },
  );

  test(
    'Permanent validation error does not retry and surfaces error immediately',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      var delayCallCount = 0;
      final identityRepo = FakeIdentityRepository(
        failProvision: true,
        provisionError: const ValidationException(
          'Invalid profile payload.',
          code: 'invalid_display_name',
        ),
      );

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          identityProvisionDelayProvider.overrideWithValue((_) async {
            delayCallCount++;
          }),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      container.read(identityProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final state = container.read(identityProvider);
      expect(identityRepo.provisionCallCount, 1);
      expect(delayCallCount, 0);
      expect(state.status, IdentityProvisioningStatus.error);
      expect(state.errorCode, 'invalid_display_name');
    },
  );

  test(
    'Authentication or authorization error does not retry and surfaces error immediately',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      var delayCallCount = 0;
      final identityRepo = FakeIdentityRepository(
        failProvision: true,
        provisionError: const AuthFailureException(
          'Your authentication session is no longer valid.',
          code: 'unauthorized',
        ),
      );

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          identityProvisionDelayProvider.overrideWithValue((_) async {
            delayCallCount++;
          }),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      container.read(identityProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final state = container.read(identityProvider);
      expect(identityRepo.provisionCallCount, 1);
      expect(delayCallCount, 0);
      expect(state.status, IdentityProvisioningStatus.error);
      expect(state.errorCode, 'unauthorized');
    },
  );

  test(
    'Notifier disposed during retry backoff aborts second attempt cleanly',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final backoffCompleter = Completer<void>();
      final identityRepo = FakeIdentityRepository(
        failProvision: true,
        provisionError: const NetworkException('Timed out', code: 'timeout'),
      );

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          identityProvisionDelayProvider.overrideWithValue((_) {
            return backoffCompleter.future;
          }),
        ],
      );
      addTearDown(authRepo.dispose);

      container.read(identityProvider);
      await Future<void>.delayed(Duration.zero);
      expect(identityRepo.provisionCallCount, 1);

      container.dispose();
      backoffCompleter.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(identityRepo.provisionCallCount, 1);
    },
  );

  test(
    'Generation increment during retry backoff aborts stale retry cleanly',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final delayCompleters = <Completer<void>>[];
      final identityRepo = FakeIdentityRepository(
        onProvision: (attempt) async {
          if (attempt == 1) {
            throw const NetworkException('Timed out', code: 'timeout');
          }
          return FakeIdentityRepository.createDefaultIdentity(
            publicId: 'LEX-GEN2OK',
          );
        },
      );

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          identityProvisionDelayProvider.overrideWithValue((_) {
            final completer = Completer<void>();
            delayCompleters.add(completer);
            return completer.future;
          }),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      container.read(identityProvider);
      await Future<void>.delayed(Duration.zero);
      expect(identityRepo.provisionCallCount, 1);
      expect(delayCompleters, hasLength(1));

      // Trigger manual retry while attempt 1 is waiting in backoff
      final manualFuture = container
          .read(identityProvider.notifier)
          .retryProvisioning();
      await manualFuture;

      expect(identityRepo.provisionCallCount, 2);
      expect(
        container.read(identityProvider).status,
        IdentityProvisioningStatus.ready,
      );
      expect(container.read(identityProvider).identity?.publicId, 'LEX-GEN2OK');

      // Releasing stale backoff completer must NOT trigger a 3rd attempt
      delayCompleters.first.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(identityRepo.provisionCallCount, 2);
      expect(container.read(identityProvider).identity?.publicId, 'LEX-GEN2OK');
    },
  );

  test(
    'User sign-out during retry backoff aborts second attempt and stays unauthenticated',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final backoffCompleter = Completer<void>();
      final identityRepo = FakeIdentityRepository(
        failProvision: true,
        provisionError: const NetworkException('Timed out', code: 'timeout'),
      );

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          identityProvisionDelayProvider.overrideWithValue((_) {
            return backoffCompleter.future;
          }),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      container.read(identityProvider);
      await Future<void>.delayed(Duration.zero);
      expect(identityRepo.provisionCallCount, 1);

      await container.read(authProvider.notifier).signOut();
      expect(
        container.read(identityProvider).status,
        IdentityProvisioningStatus.unauthenticated,
      );

      backoffCompleter.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(identityRepo.provisionCallCount, 1);
      expect(
        container.read(identityProvider).status,
        IdentityProvisioningStatus.unauthenticated,
      );
      expect(container.read(identityProvider).identity, isNull);
    },
  );

  test(
    'Account switch during retry backoff prevents old user retry or result from affecting new user',
    () async {
      final sessionA = createTestSession(
        userId: 'auth-user-a',
        phone: '+919876543210',
      );
      final sessionB = createTestSession(
        userId: 'auth-user-b',
        phone: '+919876543211',
      );
      final authRepo = FakeAuthRepository(initialSession: sessionA);
      final backoffCompleter = Completer<void>();

      final identityRepo = FakeIdentityRepository(
        onProvision: (attempt) async {
          final currentUid = authRepo.currentSession?.user.id;
          if (attempt == 1) {
            throw const NetworkException('Timed out', code: 'timeout');
          }
          return FakeIdentityRepository.createDefaultIdentity(
            platformUserId: currentUid == 'auth-user-b' ? 'pu-b' : 'pu-a',
            publicId: currentUid == 'auth-user-b' ? 'LEX-USERB2' : 'LEX-USERA1',
            displayName: currentUid == 'auth-user-b' ? 'UserB' : 'UserA',
            profileCompleted: true,
            preferredCity: 'Pune',
          );
        },
      );

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          identityProvisionDelayProvider.overrideWithValue((_) {
            return backoffCompleter.future;
          }),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      final sub = container.listen<IdentityState>(
        identityProvider,
        (prev, next) {},
        fireImmediately: true,
      );
      addTearDown(sub.close);

      await Future<void>.delayed(Duration.zero);
      expect(identityRepo.provisionCallCount, 1);

      // Switch account from User A to User B while User A is paused in backoff
      authRepo.initialSession = sessionB;
      authRepo.controller.add(AuthState(AuthChangeEvent.signedIn, sessionB));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(identityRepo.provisionCallCount, 2);
      expect(
        container.read(identityProvider).status,
        IdentityProvisioningStatus.ready,
      );
      expect(container.read(identityProvider).identity?.publicId, 'LEX-USERB2');
      expect(container.read(identityProvider).identity?.displayName, 'UserB');

      // Releasing User A's stale backoff completer must NOT call provisionUser again or overwrite User B
      backoffCompleter.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(identityRepo.provisionCallCount, 2);
      expect(container.read(identityProvider).identity?.publicId, 'LEX-USERB2');
      expect(container.read(identityProvider).identity?.displayName, 'UserB');
    },
  );
}
