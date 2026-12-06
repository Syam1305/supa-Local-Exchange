import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../auth/domain/auth_state.dart';
import '../../auth/presentation/auth_provider.dart';
import '../data/identity_repository.dart';
import '../domain/identity_state.dart';
import '../domain/profile_validator.dart';

/// Coordinates idempotent `provision_user()` execution after OTP login and
/// session restoration, plus `update_my_profile()` submissions.
class IdentityNotifier extends Notifier<IdentityState> {
  int _generation = 0;
  bool _disposed = false;
  bool _isRefreshing = false;

  @override
  IdentityState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
    });

    final authSnapshot = ref.watch(
      authProvider.select((s) => (s.status, s.session?.user.id)),
    );
    final authStatus = authSnapshot.$1;
    final authUserId = authSnapshot.$2;

    if (authStatus != AppAuthStatus.authenticated ||
        authUserId == null ||
        authUserId.isEmpty) {
      _generation++;
      return const IdentityState.unauthenticated();
    }

    final currentGeneration = ++_generation;
    Future<void>.microtask(
      () => _provisionForUser(
        expectedAuthUserId: authUserId,
        expectedGeneration: currentGeneration,
      ),
    );

    return const IdentityState.loading();
  }

  Future<void> _provisionForUser({
    required String expectedAuthUserId,
    required int expectedGeneration,
  }) async {
    if (_disposed || _generation != expectedGeneration) return;
    final currentAuth = ref.read(authProvider);
    if (!currentAuth.isAuthenticated ||
        currentAuth.session?.user.id != expectedAuthUserId) {
      return;
    }

    final repo = ref.read(identityRepositoryProvider);
    try {
      final identity = await repo.provisionUser();
      if (_disposed || _generation != expectedGeneration) return;
      final latestAuth = ref.read(authProvider);
      if (!latestAuth.isAuthenticated ||
          latestAuth.session?.user.id != expectedAuthUserId) {
        return;
      }
      state = IdentityState.ready(identity);
    } on AppException catch (err) {
      if (_disposed || _generation != expectedGeneration) return;
      AppLogger.warning(
        'IdentityNotifier',
        'Provisioning failed (${err.code ?? 'error'}).',
      );
      state = IdentityState.error(err.message, code: err.code);
    } catch (err) {
      if (_disposed || _generation != expectedGeneration) return;
      AppLogger.error('IdentityNotifier', 'Unexpected provisioning error', err);
      state = const IdentityState.error(
        'Could not complete account setup right now. Please try again.',
        code: 'unexpected',
      );
    }
  }

  /// Re-runs idempotent `provision_user()` after a recoverable setup error.
  Future<void> retryProvisioning() async {
    final currentAuth = ref.read(authProvider);
    final userId = currentAuth.session?.user.id;
    if (!currentAuth.isAuthenticated || userId == null || userId.isEmpty) {
      state = const IdentityState.unauthenticated();
      return;
    }
    final nextGeneration = ++_generation;
    state = const IdentityState.loading();
    await _provisionForUser(
      expectedAuthUserId: userId,
      expectedGeneration: nextGeneration,
    );
  }

  /// Refreshes provisioned identity and reliability counters in place without
  /// leaving [IdentityProvisioningStatus.ready] or triggering router redirects.
  Future<bool> refreshIdentity({bool silent = true}) async {
    if (_disposed || _isRefreshing) return false;

    final currentAuth = ref.read(authProvider);
    final userId = currentAuth.session?.user.id;
    if (!currentAuth.isAuthenticated || userId == null || userId.isEmpty) {
      return false;
    }

    if (!state.isReady) {
      if (silent || state.status == IdentityProvisioningStatus.loading) {
        return false;
      }
      await retryProvisioning();
      return !_disposed && state.isReady;
    }

    final expectedGen = _generation;
    _isRefreshing = true;
    if (!silent) {
      state = state.copyWith(isRefreshingProfile: true, clearError: true);
    }

    try {
      final updated = await ref.read(identityRepositoryProvider).provisionUser();
      if (_disposed || _generation != expectedGen) return false;
      final latestAuth = ref.read(authProvider);
      if (!latestAuth.isAuthenticated ||
          latestAuth.session?.user.id != userId) {
        return false;
      }
      state = IdentityState.ready(updated);
      return true;
    } on AppException catch (err) {
      if (_disposed || _generation != expectedGen) return false;
      AppLogger.warning(
        'IdentityNotifier',
        'Profile refresh failed (${err.code ?? 'error'}).',
      );
      if (!silent) {
        state = state.copyWith(
          isRefreshingProfile: false,
          errorMessage: err.message,
          errorCode: err.code,
        );
      }
      return false;
    } catch (err) {
      if (_disposed || _generation != expectedGen) return false;
      AppLogger.error('IdentityNotifier', 'Unexpected profile refresh error', err);
      if (!silent) {
        state = state.copyWith(
          isRefreshingProfile: false,
          errorMessage:
              'Could not refresh your profile right now. Please try again.',
          errorCode: 'unexpected',
        );
      }
      return false;
    } finally {
      _isRefreshing = false;
    }
  }

  /// Updates the signed-in user's non-credential profile fields.
  Future<bool> updateProfile({
    required String displayName,
    required String preferredCity,
    required String preferredLanguage,
    String? bio,
    required bool acceptTerms,
    required bool acceptPrivacy,
  }) async {
    final currentIdentity = state.identity;
    if (!state.isReady || currentIdentity == null) {
      return false;
    }

    final normalizedBio = ProfileValidator.normalizeSingleLine(bio ?? '');
    state = state.copyWith(isSavingProfile: true, clearError: true);

    try {
      final repo = ref.read(identityRepositoryProvider);
      final updated = await repo.updateMyProfile(
        displayName: ProfileValidator.normalizeSingleLine(displayName),
        preferredCity: ProfileValidator.normalizeSingleLine(preferredCity),
        preferredLanguage: preferredLanguage.trim().toLowerCase(),
        bio: normalizedBio.isEmpty ? null : normalizedBio,
        acceptTerms: acceptTerms,
        acceptPrivacy: acceptPrivacy,
      );
      if (_disposed) return false;
      state = IdentityState.ready(updated);
      return true;
    } on AppException catch (err) {
      if (_disposed) return false;
      state = state.copyWith(
        isSavingProfile: false,
        errorMessage: err.message,
        errorCode: err.code,
      );
      return false;
    } catch (err) {
      if (_disposed) return false;
      AppLogger.error('IdentityNotifier', 'Unexpected profile save error', err);
      state = state.copyWith(
        isSavingProfile: false,
        errorMessage:
            'Could not save your profile right now. Please try again.',
        errorCode: 'unexpected',
      );
      return false;
    }
  }

  void clearError() {
    if (state.errorMessage != null && state.isReady) {
      state = state.copyWith(clearError: true);
    }
  }
}

final identityProvider = NotifierProvider<IdentityNotifier, IdentityState>(
  IdentityNotifier.new,
);

/// Bridges both authentication and platform identity/profile completion state
/// to GoRouter's `refreshListenable`.
class IdentityRouterListenable extends ChangeNotifier {
  IdentityRouterListenable(Ref ref) {
    _authSub = ref.listen<AppAuthStatus>(authProvider.select((s) => s.status), (
      previous,
      next,
    ) {
      if (previous != next) {
        notifyListeners();
      }
    });
    _identitySub = ref.listen<(IdentityProvisioningStatus, bool)>(
      identityProvider.select(
        (s) => (s.status, s.identity?.profileCompleted ?? false),
      ),
      (previous, next) {
        if (previous != next) {
          notifyListeners();
        }
      },
    );
  }

  late final ProviderSubscription<AppAuthStatus> _authSub;
  late final ProviderSubscription<(IdentityProvisioningStatus, bool)>
  _identitySub;

  @override
  void dispose() {
    _authSub.close();
    _identitySub.close();
    super.dispose();
  }
}

final identityRouterListenableProvider = Provider<IdentityRouterListenable>((
  ref,
) {
  final listenable = IdentityRouterListenable(ref);
  ref.onDispose(listenable.dispose);
  return listenable;
});
