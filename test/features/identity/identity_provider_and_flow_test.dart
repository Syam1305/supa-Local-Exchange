import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
    this.failUpdate = false,
    this.updateError = const ValidationException(
      'Server validation rejected profile field.',
      code: 'invalid_display_name',
    ),
  }) : storedIdentity = initialIdentity;

  PlatformIdentity? storedIdentity;
  bool failProvision;
  AppException provisionError;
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
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      container.read(identityProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final errState = container.read(identityProvider);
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
      identityRepo.storedIdentity = FakeIdentityRepository.createDefaultIdentity(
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
}
