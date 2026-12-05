import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';
import '../domain/match_request.dart';

/// Abstracts Stage 4 Phase 4 match request creation, response, and retrieval
/// for clean Riverpod testing.
abstract class MatchingRepository {
  Future<List<MatchRequestRecord>> fetchMyMatchRequests();

  Future<MatchRequestRecord> createMatchRequest({
    required String requesterIntentId,
    required String targetIntentId,
    required int proposedAmountPaise,
    String? idempotencyKey,
  });

  Future<MatchRequestRecord> respondToMatchRequest({
    required String matchRequestId,
    required MatchAction action,
    String? idempotencyKey,
  });

  Future<MatchRequestRecord> cancelAllocation({
    required String allocationId,
    String? reason,
    String? idempotencyKey,
  });
}

/// Supabase RPC implementation of [MatchingRepository].
class SupabaseMatchingRepository implements MatchingRepository {
  SupabaseMatchingRepository({
    required this.bootstrapResult,
    this.timeout = const Duration(seconds: 15),
  });

  final SupabaseBootstrapResult bootstrapResult;
  final Duration timeout;
  final Random _random = Random.secure();

  SupabaseClient _requireClient() {
    if (!bootstrapResult.isReady || bootstrapResult.client == null) {
      throw const ConfigurationException(
        'Backend service is not configured. Check environment setup.',
        code: 'supabase_unconfigured',
      );
    }
    return bootstrapResult.client!;
  }

  String _newUuidV4() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    return '${hex(bytes[0])}${hex(bytes[1])}${hex(bytes[2])}${hex(bytes[3])}-'
        '${hex(bytes[4])}${hex(bytes[5])}-'
        '${hex(bytes[6])}${hex(bytes[7])}-'
        '${hex(bytes[8])}${hex(bytes[9])}-'
        '${hex(bytes[10])}${hex(bytes[11])}${hex(bytes[12])}'
        '${hex(bytes[13])}${hex(bytes[14])}${hex(bytes[15])}';
  }

  @override
  Future<List<MatchRequestRecord>> fetchMyMatchRequests() async {
    final client = _requireClient();
    try {
      final raw = await client.rpc('get_my_match_requests').timeout(timeout);
      if (raw is! List) {
        throw const UnexpectedAppException(
          'Received an unexpected response while loading match requests.',
          code: 'invalid_payload',
        );
      }
      return raw
          .whereType<Map>()
          .map(
            (item) =>
                MatchRequestRecord.fromJson(Map<String, dynamic>.from(item)),
          )
          .toList(growable: false);
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseMatchingRepository',
        'Load match requests rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Loading match requests timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseMatchingRepository',
        'Unexpected error loading match requests',
        err,
      );
      throw const UnexpectedAppException(
        'Could not load match requests right now.',
        code: 'fetch_matches_unexpected',
      );
    }
  }

  @override
  Future<MatchRequestRecord> createMatchRequest({
    required String requesterIntentId,
    required String targetIntentId,
    required int proposedAmountPaise,
    String? idempotencyKey,
  }) async {
    final client = _requireClient();
    try {
      final raw = await client
          .rpc(
            'create_match_request',
            params: <String, dynamic>{
              'p_requester_intent_id': requesterIntentId,
              'p_target_intent_id': targetIntentId,
              'p_proposed_amount_paise': proposedAmountPaise,
              'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
            },
          )
          .timeout(timeout);
      final record = MatchRequestRecord.fromJson(_coerceJsonMap(raw));
      AppLogger.info(
        'SupabaseMatchingRepository',
        'Created match request (${record.id}).',
      );
      return record;
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseMatchingRepository',
        'Create match request rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Sending match request timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseMatchingRepository',
        'Unexpected error creating match request',
        err,
      );
      throw const UnexpectedAppException(
        'Could not send match request right now.',
        code: 'create_match_unexpected',
      );
    }
  }

  @override
  Future<MatchRequestRecord> respondToMatchRequest({
    required String matchRequestId,
    required MatchAction action,
    String? idempotencyKey,
  }) async {
    final client = _requireClient();
    try {
      final raw = await client
          .rpc(
            'respond_to_match_request',
            params: <String, dynamic>{
              'p_match_request_id': matchRequestId,
              'p_action': action.dbValue,
              'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
            },
          )
          .timeout(timeout);
      final record = MatchRequestRecord.fromJson(_coerceJsonMap(raw));
      AppLogger.info(
        'SupabaseMatchingRepository',
        'Match request ${action.dbValue} completed (${record.id}).',
      );
      return record;
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseMatchingRepository',
        'Match response rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Match response timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseMatchingRepository',
        'Unexpected error responding to match request',
        err,
      );
      throw const UnexpectedAppException(
        'Could not update match request right now.',
        code: 'respond_match_unexpected',
      );
    }
  }

  @override
  Future<MatchRequestRecord> cancelAllocation({
    required String allocationId,
    String? reason,
    String? idempotencyKey,
  }) async {
    final client = _requireClient();
    try {
      final raw = await client
          .rpc(
            'cancel_allocation',
            params: <String, dynamic>{
              'p_allocation_id': allocationId,
              'p_reason': reason,
              'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
            },
          )
          .timeout(timeout);
      final record = MatchRequestRecord.fromJson(_coerceJsonMap(raw));
      AppLogger.info(
        'SupabaseMatchingRepository',
        'Cancelled allocation ($allocationId) for request ${record.id}.',
      );
      return record;
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseMatchingRepository',
        'Cancel allocation rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Cancel reservation request timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseMatchingRepository',
        'Unexpected error cancelling allocation',
        err,
      );
      throw const UnexpectedAppException(
        'Could not cancel reservation right now.',
        code: 'cancel_allocation_unexpected',
      );
    }
  }

  Map<String, dynamic> _coerceJsonMap(Object? raw) {
    if (raw is Map<String, dynamic>) {
      return raw;
    }
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    throw const UnexpectedAppException(
      'Received an invalid response from the server.',
      code: 'invalid_payload',
    );
  }

  AppException _mapPostgrestError(PostgrestException err) {
    final msg = err.message;
    if (msg.contains('UNAUTHORIZED_ACTION')) {
      return const AuthFailureException(
        'You are not authorized to perform this action on that request.',
        code: 'unauthorized_action',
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
        'Your account is currently suspended or inactive.',
        code: 'account_suspended',
      );
    }
    if (msg.contains('DUPLICATE_PENDING_REQUEST')) {
      return const ValidationException(
        'A pending match request already exists between these two intents.',
        code: 'duplicate_pending_request',
      );
    }
    if (msg.contains('INSUFFICIENT_REMAINING_LIQUIDITY')) {
      return const ValidationException(
        'Remaining capacity on one or both intents is no longer sufficient.',
        code: 'insufficient_liquidity',
      );
    }
    if (msg.contains('SELF_MATCH_NOT_ALLOWED')) {
      return const ValidationException(
        'You cannot match with your own liquidity intent.',
        code: 'self_match',
      );
    }
    if (msg.contains('INCOMPATIBLE_INTENTS')) {
      return const ValidationException(
        'Only opposite Cash ↔ UPI intents can be matched.',
        code: 'incompatible_intents',
      );
    }
    if (msg.contains('INTENT_NOT_ELIGIBLE')) {
      return const ValidationException(
        'One or both intents are no longer active or have expired.',
        code: 'intent_not_eligible',
      );
    }
    if (msg.contains('REQUEST_EXPIRED')) {
      return const ValidationException(
        'This match request has expired.',
        code: 'request_expired',
      );
    }
    if (msg.contains('ALLOCATION_EXPIRED')) {
      return const ValidationException(
        'This reservation has already expired and its liquidity was released.',
        code: 'allocation_expired',
      );
    }
    if (msg.contains('ALLOCATION_NOT_CANCELLABLE') ||
        msg.contains('ALLOCATION_NOT_FOUND')) {
      return const ValidationException(
        'This reservation can no longer be cancelled.',
        code: 'allocation_not_cancellable',
      );
    }
    if (msg.contains('REQUEST_NOT_PENDING')) {
      return const ValidationException(
        'This match request has already been handled.',
        code: 'request_not_pending',
      );
    }
    if (msg.contains('USER_BLOCKED') ||
        msg.contains('COUNTERPARTY_UNAVAILABLE')) {
      return const ValidationException(
        'This peer is currently unavailable for matching.',
        code: 'counterparty_unavailable',
      );
    }
    if (msg.contains('INVALID_AMOUNT')) {
      return const ValidationException(
        'Proposed match amount must be at least ₹100.',
        code: 'invalid_amount',
      );
    }
    if (msg.contains('IDEMPOTENCY_CONFLICT')) {
      return const ValidationException(
        'Duplicate request conflict detected. Refresh and try again.',
        code: 'idempotency_conflict',
      );
    }
    return UnexpectedAppException(
      'Unable to complete match request action right now. Please try again.',
      code: err.code ?? 'rpc_error',
    );
  }
}

final matchingRepositoryProvider = Provider<MatchingRepository>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapProvider);
  return SupabaseMatchingRepository(bootstrapResult: bootstrap);
});
