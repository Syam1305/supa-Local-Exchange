import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/idempotency_key_manager.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/domain/auth_state.dart';
import '../../auth/presentation/auth_provider.dart';
import '../data/account_deletion_repository.dart';
import '../domain/account_deletion_state.dart';
import 'identity_provider.dart';

class AccountDeletionNotifier extends Notifier<AccountDeletionUiState> {
  final IdempotencyKeyManager _idempotencyManager = IdempotencyKeyManager();
  int _generation = 0;
  bool _disposed = false;

  @override
  AccountDeletionUiState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _generation++;
    });

    final authSnapshot = ref.watch(
      authProvider.select((s) => (s.status, s.session?.user.id)),
    );

    if (authSnapshot.$1 != AppAuthStatus.authenticated ||
        authSnapshot.$2 == null ||
        authSnapshot.$2!.isEmpty) {
      _generation++;
      _idempotencyManager.reset();
      return const AccountDeletionUiState();
    }

    final gen = ++_generation;
    Future<void>.microtask(() => _loadInitial(gen));
    return const AccountDeletionUiState(isLoading: true);
  }

  Future<void> _loadInitial(int expectedGen) async {
    if (_disposed || _generation != expectedGen) return;
    await refreshStatus(expectedGeneration: expectedGen);
  }

  Future<void> refreshStatus({int? expectedGeneration}) async {
    final gen = expectedGeneration ?? _generation;
    if (_disposed || _generation != gen) return;

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final snap = await ref
          .read(accountDeletionRepositoryProvider)
          .getMyDeletionStatus();
      if (_disposed || _generation != gen) return;
      state = state.copyWith(isLoading: false, snapshot: snap);
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: err.message,
        errorCode: err.code,
      );
    } catch (err) {
      if (_disposed || _generation != gen) return;
      AppLogger.error(
        'AccountDeletionNotifier',
        'Unexpected status refresh failure',
        err,
      );
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Unable to load account deletion status right now.',
        errorCode: 'deletion_status_unexpected',
      );
    }
  }

  Future<bool> sendReauthOtp(String phoneE164) async {
    if (state.isReauthenticating || state.isSubmitting) return false;
    final gen = _generation;
    final sessionPhone = ref.read(authProvider).session?.user.phone?.trim();
    if (sessionPhone != null &&
        sessionPhone.isNotEmpty &&
        sessionPhone != phoneE164) {
      state = state.copyWith(
        errorMessage:
            'Enter the mobile number currently registered to this account.',
        errorCode: 'reauth_phone_mismatch',
      );
      return false;
    }

    state = state.copyWith(isReauthenticating: true, clearError: true);
    try {
      await ref.read(accountDeletionRepositoryProvider).startReauthChallenge();
      if (_disposed || _generation != gen) return false;
      await ref
          .read(authRepositoryProvider)
          .requestPhoneOtp(phoneE164: phoneE164);
      if (_disposed || _generation != gen) return false;
      state = state.copyWith(
        isReauthenticating: false,
        reauthPhoneE164: phoneE164,
      );
      return true;
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return false;
      state = state.copyWith(
        isReauthenticating: false,
        errorMessage: err.message,
        errorCode: err.code,
      );
      return false;
    } catch (_) {
      if (_disposed || _generation != gen) return false;
      state = state.copyWith(
        isReauthenticating: false,
        errorMessage: 'Could not send verification code right now.',
        errorCode: 'reauth_otp_failed',
      );
      return false;
    }
  }

  Future<bool> verifyReauthOtp({
    required String phoneE164,
    required String otp,
  }) async {
    if (state.isReauthenticating || state.isSubmitting) return false;
    final gen = _generation;
    final expectedUserId = ref.read(authProvider).session?.user.id;
    state = state.copyWith(isReauthenticating: true, clearError: true);
    try {
      final res = await ref
          .read(authRepositoryProvider)
          .verifyPhoneOtp(phoneE164: phoneE164, otp: otp);
      if (_disposed || _generation != gen) return false;
      if (expectedUserId != null &&
          res.session?.user.id != null &&
          res.session!.user.id != expectedUserId) {
        state = state.copyWith(
          isReauthenticating: false,
          errorMessage:
              'Verification identity did not match the signed-in account.',
          errorCode: 'reauth_identity_mismatch',
        );
        return false;
      }
      state = state.copyWith(
        isReauthenticating: false,
        clearReauthPhone: true,
        clearError: true,
      );
      await refreshStatus(expectedGeneration: gen);
      return true;
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return false;
      state = state.copyWith(
        isReauthenticating: false,
        errorMessage: err.message,
        errorCode: err.code,
      );
      return false;
    } catch (_) {
      if (_disposed || _generation != gen) return false;
      state = state.copyWith(
        isReauthenticating: false,
        errorMessage: 'Could not verify OTP code. Please try again.',
        errorCode: 'reauth_verify_failed',
      );
      return false;
    }
  }

  Future<AccountDeletionOutcome?> submitDeletion({
    required String confirmationPhrase,
    String? reason,
  }) async {
    if (state.isSubmitting) return state.lastOutcome;
    final gen = _generation;
    final key = _idempotencyManager.resolveKey(
      scope: 'request_account_deletion',
      signature: '${confirmationPhrase.trim()}|${reason?.trim() ?? ''}',
    );

    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearOutcome: true,
    );

    try {
      final outcome = await ref
          .read(accountDeletionRepositoryProvider)
          .requestAccountDeletion(
            confirmationPhrase: confirmationPhrase,
            reason: reason,
            idempotencyKey: key,
          );
      if (_disposed || _generation != gen) return outcome;

      _idempotencyManager.completeSuccess('request_account_deletion');
      state = state.copyWith(isSubmitting: false, lastOutcome: outcome);

      if (outcome.status == AccountDeletionRequestStatus.completed) {
        // Clear local session cleanly after terminal Auth deletion.
        await ref.read(authProvider.notifier).signOut();
      } else {
        await refreshStatus(expectedGeneration: gen);
      }
      return outcome;
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return null;
      _idempotencyManager.handleFailure('request_account_deletion', err);
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: err.message,
        errorCode: err.code,
      );
      if (err.code == 'auth_deletion_retry_pending') {
        await refreshStatus(expectedGeneration: gen);
      } else if (err.code == 'auth_cleanup_finalization_pending') {
        // GoTrue Auth identity was already deleted; clear local session rather than
        // keeping a revoked JWT while server reconciliation finalizes DB state.
        await ref.read(authProvider.notifier).signOut();
      }
      return null;
    } catch (err) {
      if (_disposed || _generation != gen) return null;
      AppLogger.error(
        'AccountDeletionNotifier',
        'Unexpected account deletion submission error',
        err,
      );
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Unable to submit account deletion request.',
        errorCode: 'deletion_submit_unexpected',
      );
      return null;
    }
  }

  Future<bool> cancelPendingRequest() async {
    if (state.isSubmitting) return false;
    final gen = _generation;
    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      final outcome = await ref
          .read(accountDeletionRepositoryProvider)
          .cancelPendingDeletion();
      if (_disposed || _generation != gen) return false;
      state = state.copyWith(isSubmitting: false, lastOutcome: outcome);
      await refreshStatus(expectedGeneration: gen);
      await ref.read(identityProvider.notifier).refreshIdentity(silent: false);
      return true;
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return false;
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: err.message,
        errorCode: err.code,
      );
      return false;
    } catch (_) {
      if (_disposed || _generation != gen) return false;
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Could not cancel pending deletion right now.',
        errorCode: 'deletion_cancel_failed',
      );
      return false;
    }
  }
}

final accountDeletionProvider =
    NotifierProvider<AccountDeletionNotifier, AccountDeletionUiState>(
      AccountDeletionNotifier.new,
    );
