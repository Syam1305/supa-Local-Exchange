import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';
import '../domain/account_deletion_state.dart';

/// Abstracts self-service account deletion/anonymization operations for clean
/// unit/widget verification without requiring live network calls.
abstract class AccountDeletionRepository {
  Future<AccountDeletionSnapshot> getMyDeletionStatus();

  Future<void> startReauthChallenge();

  Future<AccountDeletionOutcome> requestAccountDeletion({
    required String confirmationPhrase,
    String? reason,
    required String idempotencyKey,
  });

  Future<AccountDeletionOutcome> cancelPendingDeletion();
}

/// Supabase RPC + `request-account-deletion` Edge Function repository.
class SupabaseAccountDeletionRepository implements AccountDeletionRepository {
  static const Duration defaultTimeout = Duration(seconds: 25);

  const SupabaseAccountDeletionRepository({
    required this.bootstrapResult,
    this.timeout = defaultTimeout,
  });

  final SupabaseBootstrapResult bootstrapResult;
  final Duration timeout;

  SupabaseClient _requireClient() {
    if (!bootstrapResult.isReady || bootstrapResult.client == null) {
      throw const ConfigurationException(
        'Backend service is not configured. Check environment setup.',
        code: 'supabase_unconfigured',
      );
    }
    return bootstrapResult.client!;
  }

  @override
  Future<AccountDeletionSnapshot> getMyDeletionStatus() async {
    final client = _requireClient();
    try {
      final raw = await client
          .rpc('get_my_account_deletion_status')
          .timeout(timeout);
      return AccountDeletionSnapshot.fromJson(_coerceMap(raw));
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseAccountDeletionRepository',
        'Deletion status check rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Could not check account deletion status due to timeout.',
        code: 'timeout',
      );
    } on IOException {
      throw const NetworkException(
        'Unable to reach LocalExchange backend. Check your connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseAccountDeletionRepository',
        'Unexpected deletion status check error',
        err,
      );
      throw const UnexpectedAppException(
        'Could not load account deletion status right now.',
        code: 'deletion_status_unexpected',
      );
    }
  }

  @override
  Future<void> startReauthChallenge() async {
    final client = _requireClient();
    try {
      await client.rpc('start_account_deletion_reauth').timeout(timeout);
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseAccountDeletionRepository',
        'Reauth challenge rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Could not start verification challenge due to timeout.',
        code: 'timeout',
      );
    } on IOException {
      throw const NetworkException(
        'Unable to reach LocalExchange backend. Check your connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseAccountDeletionRepository',
        'Unexpected reauth challenge error',
        err,
      );
      throw const UnexpectedAppException(
        'Could not prepare reauthentication challenge right now.',
        code: 'reauth_challenge_unexpected',
      );
    }
  }

  @override
  Future<AccountDeletionOutcome> requestAccountDeletion({
    required String confirmationPhrase,
    String? reason,
    required String idempotencyKey,
  }) async {
    final client = _requireClient();
    try {
      final response = await client.functions
          .invoke(
            'request-account-deletion',
            body: <String, dynamic>{
              'confirmationPhrase': confirmationPhrase,
              'reason': reason,
              'idempotencyKey': idempotencyKey,
            },
          )
          .timeout(timeout);

      final payload = _coerceMap(response.data);
      final outcome = AccountDeletionOutcome.fromJson(payload);
      if (response.status >= 400 || outcome.retryPending) {
        throw _mapEdgeFailure(status: response.status, payload: payload);
      }
      AppLogger.info(
        'SupabaseAccountDeletionRepository',
        'Account deletion request processed (status: ${outcome.status.name}).',
      );
      return outcome;
    } on AppException {
      rethrow;
    } on FunctionException catch (err) {
      final payload = _coerceOptionalMap(err.details);
      final code = payload['code']?.toString();
      AppLogger.warning(
        'SupabaseAccountDeletionRepository',
        'Account deletion Edge Function returned ${err.status} (code: $code).',
      );
      throw _mapEdgeFailure(status: err.status, payload: payload);
    } on TimeoutException {
      throw const NetworkException(
        'Account deletion request timed out. You can retry safely.',
        code: 'timeout',
      );
    } on IOException {
      throw const NetworkException(
        'Network error while submitting deletion request. You can retry safely.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseAccountDeletionRepository',
        'Unexpected account deletion failure',
        err,
      );
      throw const UnexpectedAppException(
        'Unable to process account deletion right now. Please try again.',
        code: 'deletion_unexpected',
      );
    }
  }

  @override
  Future<AccountDeletionOutcome> cancelPendingDeletion() async {
    final client = _requireClient();
    try {
      final raw = await client
          .rpc('cancel_my_account_deletion_request')
          .timeout(timeout);
      return AccountDeletionOutcome.fromJson(_coerceMap(raw));
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseAccountDeletionRepository',
        'Cancel deletion rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Cancel request timed out. Please try again.',
        code: 'timeout',
      );
    } on IOException {
      throw const NetworkException(
        'Network error while cancelling deletion request.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseAccountDeletionRepository',
        'Unexpected deletion cancellation failure',
        err,
      );
      throw const UnexpectedAppException(
        'Could not cancel deletion request right now.',
        code: 'deletion_cancel_unexpected',
      );
    }
  }

  Map<String, dynamic> _coerceMap(Object? raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    throw const UnexpectedAppException(
      'Received an invalid deletion response from the server.',
      code: 'invalid_payload',
    );
  }

  Map<String, dynamic> _coerceOptionalMap(Object? raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return const <String, dynamic>{};
  }

  AppException _mapEdgeFailure({
    required int status,
    required Map<String, dynamic> payload,
  }) {
    final code = payload['code']?.toString() ?? 'edge_error';
    switch (code) {
      case 'reauthentication_required':
        return const AuthFailureException(
          'Please verify a fresh OTP code to confirm account deletion.',
          code: 'reauthentication_required',
        );
      case 'invalid_confirmation_phrase':
        return const ValidationException(
          'Type DELETE exactly to confirm account deletion.',
          code: 'invalid_confirmation_phrase',
        );
      case 'invalid_deletion_reason':
        return const ValidationException(
          'Reason must be 300 characters or fewer.',
          code: 'invalid_deletion_reason',
        );
      case 'account_banned':
        return const AuthFailureException(
          'Banned accounts require support review before erasure.',
          code: 'account_banned',
        );
      case 'account_deleted':
        return const AuthFailureException(
          'This account has already been deleted and anonymized.',
          code: 'account_deleted',
        );
      case 'session_expired':
      case 'unauthorized':
        return const AuthFailureException(
          'Your authentication session has expired. Please sign in again.',
          code: 'session_expired',
        );
      case 'auth_deletion_retry_pending':
        return const NetworkException(
          'Your profile has been anonymized and deactivated. Retry final cleanup to complete sign-out.',
          code: 'auth_deletion_retry_pending',
        );
      case 'auth_cleanup_finalization_pending':
        return const NetworkException(
          'Your profile is anonymized and your sign-in access was removed; final confirmation is completing on the server.',
          code: 'auth_cleanup_finalization_pending',
        );
      default:
        if (status >= 500) {
          return NetworkException(
            'Account deletion service is temporarily unavailable. You can retry safely.',
            code: code,
          );
        }
        return ValidationException(
          payload['error']?.toString() ??
              'Unable to process account deletion right now.',
          code: code,
        );
    }
  }

  AppException _mapPostgrestError(PostgrestException err) {
    final msg = err.message;
    if (msg.contains('REAUTHENTICATION_REQUIRED')) {
      return const AuthFailureException(
        'Please verify a fresh OTP code to confirm account deletion.',
        code: 'reauthentication_required',
      );
    }
    if (msg.contains('DELETION_ALREADY_FINALIZED')) {
      return const ValidationException(
        'Account anonymization has already been finalized and cannot be cancelled.',
        code: 'deletion_already_finalized',
      );
    }
    if (msg.contains('DELETION_REQUEST_NOT_FOUND')) {
      return const ValidationException(
        'No pending account deletion request was found.',
        code: 'deletion_request_not_found',
      );
    }
    if (msg.contains('UNAUTHORIZED') ||
        msg.contains('NOT_PROVISIONED') ||
        err.code == 'PGRST301' ||
        msg.toLowerCase().contains('jwt expired')) {
      return const AuthFailureException(
        'Your authentication session is no longer valid. Please sign in again.',
        code: 'session_expired',
      );
    }
    return UnexpectedAppException(
      'Unable to complete account deletion operation right now.',
      code: err.code ?? 'rpc_error',
    );
  }
}

final accountDeletionRepositoryProvider = Provider<AccountDeletionRepository>((
  ref,
) {
  final bootstrap = ref.watch(supabaseBootstrapProvider);
  return SupabaseAccountDeletionRepository(bootstrapResult: bootstrap);
});
