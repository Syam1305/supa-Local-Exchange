import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';
import '../domain/moderation_capability.dart';
import '../domain/moderator_dispute_action.dart';
import '../domain/moderator_dispute_detail.dart';
import '../domain/moderator_dispute_queue.dart';

/// Moderation repository integrating Stage 4.45 M1/M2 RPCs.
abstract class ModerationRepository {
  Future<ModerationCapabilities> fetchMyCapabilities();

  Future<ModeratorDisputeQueuePage> fetchDisputeQueue({
    ModeratorQueueFilter filter = ModeratorQueueFilter.active,
    int limit = 25,
    DateTime? cursorCreatedAt,
    String? cursorId,
  });

  Future<ModeratorDisputeDetail> fetchDisputeDetail(String disputeId);

  Future<ModeratorClaimResult> claimDispute({
    required String disputeId,
    String? idempotencyKey,
  });

  Future<ModeratorResolveResult> resolveDispute({
    required String disputeId,
    required ModeratorResolutionOutcome outcome,
    required String resolutionSummary,
    String? idempotencyKey,
  });

  Future<bool> hasVerifiedTotpFactor();

  Future<void> verifyTotpMfaCode(String code);
}

typedef ModerationRpcCaller =
    Future<dynamic> Function(String rpcName, Map<String, dynamic>? params);

class SupabaseModerationRepository implements ModerationRepository {
  const SupabaseModerationRepository({
    required this.bootstrapResult,
    this.timeout = const Duration(seconds: 15),
    @visibleForTesting this.rpcCaller,
  });

  final SupabaseBootstrapResult bootstrapResult;
  final Duration timeout;
  @visibleForTesting
  final ModerationRpcCaller? rpcCaller;

  static final RegExp _jwtExpiredPattern = RegExp(
    r'\bjwt\s+expired\b',
    caseSensitive: false,
  );

  SupabaseClient _requireClient() {
    if (!bootstrapResult.isReady || bootstrapResult.client == null) {
      throw const ConfigurationException(
        'Backend service is not configured. Check environment setup.',
        code: 'supabase_unconfigured',
      );
    }
    return bootstrapResult.client!;
  }

  Future<dynamic> _invokeRpc(
    String rpcName, {
    Map<String, dynamic>? params,
    required String rejectedLabel,
    required String timeoutMessage,
    required String unexpectedLogMessage,
    required String unexpectedMessage,
    required String unexpectedCode,
  }) async {
    try {
      final override = rpcCaller;
      if (override != null) {
        return await override(rpcName, params).timeout(timeout);
      }
      final client = _requireClient();
      if (params == null) {
        return await client.rpc(rpcName).timeout(timeout);
      }
      return await client.rpc(rpcName, params: params).timeout(timeout);
    } on AppException {
      rethrow;
    } on AuthException catch (err) {
      AppLogger.warning(
        'SupabaseModerationRepository',
        '$rejectedLabel auth rejected (status: ${err.statusCode}).',
      );
      throw AuthFailureException(
        'Your session has expired. Please sign in again.',
        code: err.code ?? err.statusCode ?? 'session_expired',
      );
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseModerationRepository',
        '$rejectedLabel rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw NetworkException(timeoutMessage, code: 'timeout');
    } on SocketException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseModerationRepository',
        unexpectedLogMessage,
        err,
      );
      throw UnexpectedAppException(unexpectedMessage, code: unexpectedCode);
    }
  }

  Map<String, dynamic> _coerceJsonMap(Object? raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    throw const UnexpectedAppException(
      'Received an invalid response from moderation service.',
      code: 'invalid_payload',
    );
  }

  @override
  Future<ModerationCapabilities> fetchMyCapabilities() async {
    final raw = await _invokeRpc(
      'get_my_moderation_capabilities',
      rejectedLabel: 'Load moderation capabilities',
      timeoutMessage: 'Checking moderation access timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error loading moderation capabilities',
      unexpectedMessage: 'Could not verify moderation access right now.',
      unexpectedCode: 'moderation_capabilities_unexpected',
    );
    try {
      return ModerationCapabilities.fromJson(_coerceJsonMap(raw));
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid moderation capability response.',
        code: 'invalid_payload',
      );
    }
  }

  @override
  Future<ModeratorDisputeQueuePage> fetchDisputeQueue({
    ModeratorQueueFilter filter = ModeratorQueueFilter.active,
    int limit = 25,
    DateTime? cursorCreatedAt,
    String? cursorId,
  }) async {
    final params = <String, dynamic>{
      'p_status_filter': filter.dbValue,
      'p_limit': limit,
      'p_cursor_created_at': cursorCreatedAt?.toUtc().toIso8601String(),
      'p_cursor_id': cursorId,
    };
    final raw = await _invokeRpc(
      'get_moderator_dispute_queue',
      params: params,
      rejectedLabel: 'Load moderator dispute queue',
      timeoutMessage: 'Loading dispute queue timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error loading moderator dispute queue',
      unexpectedMessage: 'Could not load the dispute queue right now.',
      unexpectedCode: 'moderation_queue_unexpected',
    );
    try {
      return ModeratorDisputeQueuePage.fromJson(_coerceJsonMap(raw));
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid dispute queue response.',
        code: 'invalid_payload',
      );
    }
  }

  @override
  Future<ModeratorDisputeDetail> fetchDisputeDetail(String disputeId) async {
    final trimmedId = disputeId.trim();
    if (trimmedId.isEmpty) {
      throw const ValidationException(
        'Dispute reference is required.',
        code: 'invalid_dispute',
      );
    }
    final raw = await _invokeRpc(
      'get_moderator_dispute_detail',
      params: <String, dynamic>{'p_dispute_id': trimmedId},
      rejectedLabel: 'Load moderator dispute detail',
      timeoutMessage: 'Loading dispute details timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error loading moderator dispute detail',
      unexpectedMessage: 'Could not load dispute details right now.',
      unexpectedCode: 'moderation_detail_unexpected',
    );
    try {
      return ModeratorDisputeDetail.fromJson(_coerceJsonMap(raw));
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid dispute detail response.',
        code: 'invalid_payload',
      );
    }
  }

  @override
  Future<ModeratorClaimResult> claimDispute({
    required String disputeId,
    String? idempotencyKey,
  }) async {
    final trimmedId = disputeId.trim();
    if (trimmedId.isEmpty) {
      throw const ValidationException(
        'Dispute reference is required.',
        code: 'invalid_dispute',
      );
    }
    final trimmedKey = idempotencyKey?.trim();
    final raw = await _invokeRpc(
      'claim_exchange_dispute',
      params: <String, dynamic>{
        'p_dispute_id': trimmedId,
        if (trimmedKey != null && trimmedKey.isNotEmpty)
          'p_idempotency_key': trimmedKey,
      },
      rejectedLabel: 'Claim exchange dispute',
      timeoutMessage: 'Claiming dispute timed out. Retry safely to confirm.',
      unexpectedLogMessage: 'Unexpected error claiming exchange dispute',
      unexpectedMessage: 'Could not claim this dispute right now.',
      unexpectedCode: 'moderation_claim_unexpected',
    );
    try {
      return ModeratorClaimResult.fromJson(_coerceJsonMap(raw));
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid dispute claim response.',
        code: 'invalid_payload',
      );
    }
  }

  @override
  Future<ModeratorResolveResult> resolveDispute({
    required String disputeId,
    required ModeratorResolutionOutcome outcome,
    required String resolutionSummary,
    String? idempotencyKey,
  }) async {
    final trimmedId = disputeId.trim();
    if (trimmedId.isEmpty) {
      throw const ValidationException(
        'Dispute reference is required.',
        code: 'invalid_dispute',
      );
    }
    final summaryError = ModeratorResolutionValidator.validateSummary(
      resolutionSummary,
    );
    if (summaryError != null) {
      throw ValidationException(
        summaryError,
        code: 'invalid_resolution_summary',
      );
    }
    final normalizedSummary = ModeratorResolutionValidator.normalizeSummary(
      resolutionSummary,
    );
    final trimmedKey = idempotencyKey?.trim();
    final raw = await _invokeRpc(
      'resolve_exchange_dispute',
      params: <String, dynamic>{
        'p_dispute_id': trimmedId,
        'p_outcome': outcome.dbValue,
        'p_resolution_summary': normalizedSummary,
        if (trimmedKey != null && trimmedKey.isNotEmpty)
          'p_idempotency_key': trimmedKey,
      },
      rejectedLabel: 'Resolve exchange dispute',
      timeoutMessage: 'Resolving dispute timed out. Retry safely to confirm.',
      unexpectedLogMessage: 'Unexpected error resolving exchange dispute',
      unexpectedMessage: 'Could not resolve this dispute right now.',
      unexpectedCode: 'moderation_resolve_unexpected',
    );
    try {
      return ModeratorResolveResult.fromJson(_coerceJsonMap(raw));
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid dispute resolution response.',
        code: 'invalid_payload',
      );
    }
  }

  @override
  Future<bool> hasVerifiedTotpFactor() async {
    final client = bootstrapResult.client;
    if (!bootstrapResult.isReady || client == null) return false;
    try {
      final factors = await client.auth.mfa.listFactors().timeout(timeout);
      return factors.totp.any((f) => f.status == FactorStatus.verified);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> verifyTotpMfaCode(String code) async {
    final client = _requireClient();
    final trimmed = code.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(trimmed)) {
      throw const ValidationException(
        'Enter the 6-digit authenticator verification code.',
        code: 'invalid_mfa_code',
      );
    }
    try {
      final factors = await client.auth.mfa.listFactors().timeout(timeout);
      final verifiedTotp = factors.totp.where(
        (f) => f.status == FactorStatus.verified,
      );
      if (verifiedTotp.isEmpty) {
        throw const AuthFailureException(
          'No verified TOTP authenticator is enrolled on this account.',
          code: 'mfa_not_enrolled',
        );
      }
      final factor = verifiedTotp.first;
      await client.auth.mfa
          .challengeAndVerify(factorId: factor.id, code: trimmed)
          .timeout(timeout);
      AppLogger.info(
        'SupabaseModerationRepository',
        'Moderator TOTP MFA verified.',
      );
    } on AppException {
      rethrow;
    } on AuthException catch (err) {
      AppLogger.warning(
        'SupabaseModerationRepository',
        'MFA verification rejected (status: ${err.statusCode}).',
      );
      throw AuthFailureException(
        'Invalid or expired verification code. Try again.',
        code: err.code ?? err.statusCode ?? 'mfa_verify_failed',
      );
    } on TimeoutException {
      throw const NetworkException(
        'MFA verification timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const NetworkException(
        'Unable to reach authentication server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseModerationRepository',
        'Unexpected MFA verification error',
        err,
      );
      throw const UnexpectedAppException(
        'Could not verify authenticator code right now.',
        code: 'mfa_unexpected',
      );
    }
  }

  @visibleForTesting
  AppException mapPostgrestError(PostgrestException err) =>
      _mapPostgrestError(err);

  AppException _mapPostgrestError(PostgrestException err) {
    final msg = err.message;
    final pgCode = err.code?.trim().toUpperCase();
    if (pgCode == 'PGRST301' || _jwtExpiredPattern.hasMatch(msg)) {
      return const AuthFailureException(
        'Your session has expired. Please sign in again.',
        code: 'session_expired',
      );
    }
    if (msg.contains('UNAUTHORIZED') || msg.contains('NOT_PROVISIONED')) {
      return const AuthFailureException(
        'Your session is invalid or not provisioned. Please sign in again.',
        code: 'unauthorized',
      );
    }
    if (msg.contains('ACCOUNT_SUSPENDED')) {
      return const AuthFailureException(
        'Your moderator account is suspended or inactive.',
        code: 'account_suspended',
      );
    }
    if (msg.contains('MFA_REQUIRED')) {
      return const AuthFailureException(
        'Multi-factor authentication (AAL2) is required to view moderation data.',
        code: 'mfa_required',
      );
    }
    if (msg.contains('FORBIDDEN_MODERATOR_ONLY')) {
      return const AuthFailureException(
        'You do not have active moderator authorization.',
        code: 'forbidden_moderator_only',
      );
    }
    if (msg.contains('SELF_MODERATION_FORBIDDEN') ||
        msg.contains('SELF_RESOLUTION_FORBIDDEN')) {
      return const AuthFailureException(
        'You cannot claim or resolve a dispute you opened or participated in.',
        code: 'self_moderation_forbidden',
      );
    }
    if (msg.contains('DISPUTE_ACCESS_DENIED')) {
      return const AuthFailureException(
        'This dispute is unavailable or not assigned to your account.',
        code: 'dispute_access_denied',
      );
    }
    if (msg.contains('DISPUTE_CLAIMED_BY_OTHER_MODERATOR')) {
      return const ValidationException(
        'This dispute is currently claimed by another moderator.',
        code: 'dispute_claimed_by_other',
      );
    }
    if (msg.contains('DISPUTE_ALREADY_CLAIMED')) {
      return const ValidationException(
        'This dispute has already been claimed. Refresh to see the latest assignment.',
        code: 'dispute_already_claimed',
      );
    }
    if (msg.contains('DISPUTE_NOT_CLAIMABLE')) {
      return const ValidationException(
        'Only unclaimed open disputes can be claimed. Refresh to check the latest status.',
        code: 'dispute_not_claimable',
      );
    }
    if (msg.contains('DISPUTE_ALREADY_RESOLVED')) {
      return const ValidationException(
        'This dispute has already been resolved and cannot be modified again.',
        code: 'dispute_already_resolved',
      );
    }
    if (msg.contains('INVALID_ALLOCATION_STATUS')) {
      return const ValidationException(
        'This exchange allocation is no longer in a disputed state.',
        code: 'invalid_allocation_status',
      );
    }
    if (msg.contains('DISPUTE_NOT_FOUND')) {
      return const ValidationException(
        'The dispute record could not be found.',
        code: 'dispute_not_found',
      );
    }
    if (msg.contains('INVALID_RESOLUTION_OUTCOME')) {
      return const ValidationException(
        'Select a supported resolution outcome (Completed or Cancelled).',
        code: 'invalid_resolution_outcome',
      );
    }
    if (msg.contains('INVALID_RESOLUTION_SUMMARY')) {
      return const ValidationException(
        'Resolution explanation must be between 10 and 2000 characters.',
        code: 'invalid_resolution_summary',
      );
    }
    if (msg.contains('IDEMPOTENCY_CONFLICT')) {
      return const ValidationException(
        'This moderation request conflicted with a previous submission. Refresh before retrying.',
        code: 'idempotency_conflict',
      );
    }
    if (msg.contains('INVALID_STATUS_FILTER') ||
        msg.contains('INVALID_LIMIT') ||
        msg.contains('INVALID_CURSOR') ||
        msg.contains('INVALID_DISPUTE')) {
      return const ValidationException(
        'The requested dispute filter, reference, or pagination cursor is invalid.',
        code: 'invalid_query',
      );
    }
    return UnexpectedAppException(
      'Unable to complete moderation request right now. Please try again.',
      code: err.code ?? 'rpc_error',
    );
  }
}

final moderationRepositoryProvider = Provider<ModerationRepository>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapProvider);
  return SupabaseModerationRepository(bootstrapResult: bootstrap);
});
