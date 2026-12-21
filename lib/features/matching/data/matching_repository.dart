import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';
import '../domain/exchange_dispute.dart';
import '../domain/location_proposal.dart';
import '../domain/match_request.dart';

/// Abstracts Stage 4 match request, allocation coordination, and exchange
/// session RPCs for clean Riverpod testing.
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

  Future<MatchRequestRecord> proposeMeetingPoint({
    required String allocationId,
    required String placeName,
    required String placeAddress,
    String? googlePlaceId,
    required double exactLat,
    required double exactLng,
    required DateTime proposedMeetAt,
    required bool isPublicPlaceAttested,
    String? idempotencyKey,
  });

  Future<MatchRequestRecord> respondToMeetingProposal({
    required String proposalId,
    required MeetingProposalAction action,
    String? idempotencyKey,
  });

  Future<MatchRequestRecord> confirmExchangeCompletion({
    required String allocationId,
    String? idempotencyKey,
  });

  Future<MatchRequestRecord> cancelAllocation({
    required String allocationId,
    String? reason,
    String? idempotencyKey,
  });

  Future<MatchRequestRecord> openExchangeDispute({
    required String allocationId,
    required DisputeReasonCode reasonCode,
    required String description,
    String? idempotencyKey,
  });
}

typedef MatchingRpcCaller =
    Future<dynamic> Function(String rpcName, Map<String, dynamic>? params);

/// Supabase RPC implementation of [MatchingRepository].
class SupabaseMatchingRepository implements MatchingRepository {
  SupabaseMatchingRepository({
    required this.bootstrapResult,
    this.timeout = const Duration(seconds: 15),
    @visibleForTesting this.rpcCaller,
    @visibleForTesting this.hasAuthenticatedUserOverride,
  });

  final SupabaseBootstrapResult bootstrapResult;
  final Duration timeout;
  @visibleForTesting
  final MatchingRpcCaller? rpcCaller;
  @visibleForTesting
  final bool? hasAuthenticatedUserOverride;
  final Random _random = Random.secure();

  static final RegExp _jwtExpiredPattern = RegExp(
    r'\bjwt\s+expired\b',
    caseSensitive: false,
  );

  bool _hasAuthenticatedUser() {
    if (hasAuthenticatedUserOverride != null) {
      return hasAuthenticatedUserOverride!;
    }
    return _requireClient().auth.currentUser != null;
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
      return await client.rpc(rpcName, params: params).timeout(timeout);
    } on AppException {
      rethrow;
    } on AuthException catch (err) {
      AppLogger.warning(
        'SupabaseMatchingRepository',
        '$rejectedLabel auth rejected (status: ${err.statusCode}).',
      );
      throw AuthFailureException(
        'Your session has expired. Please sign in again.',
        code: err.code ?? err.statusCode ?? 'session_expired',
      );
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseMatchingRepository',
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
      AppLogger.error('SupabaseMatchingRepository', unexpectedLogMessage, err);
      throw UnexpectedAppException(unexpectedMessage, code: unexpectedCode);
    }
  }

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
    final raw = await _invokeRpc(
      'get_my_match_requests',
      rejectedLabel: 'Load match requests',
      timeoutMessage: 'Loading match requests timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error loading match requests',
      unexpectedMessage: 'Could not load match requests right now.',
      unexpectedCode: 'fetch_matches_unexpected',
    );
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
  }

  @override
  Future<MatchRequestRecord> createMatchRequest({
    required String requesterIntentId,
    required String targetIntentId,
    required int proposedAmountPaise,
    String? idempotencyKey,
  }) async {
    final raw = await _invokeRpc(
      'create_match_request',
      params: <String, dynamic>{
        'p_requester_intent_id': requesterIntentId,
        'p_target_intent_id': targetIntentId,
        'p_proposed_amount_paise': proposedAmountPaise,
        'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
      },
      rejectedLabel: 'Create match request',
      timeoutMessage: 'Sending match request timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error creating match request',
      unexpectedMessage: 'Could not send match request right now.',
      unexpectedCode: 'create_match_unexpected',
    );
    final record = MatchRequestRecord.fromJson(_coerceJsonMap(raw));
    AppLogger.info(
      'SupabaseMatchingRepository',
      'Created match request (${record.id}).',
    );
    return record;
  }

  @override
  Future<MatchRequestRecord> respondToMatchRequest({
    required String matchRequestId,
    required MatchAction action,
    String? idempotencyKey,
  }) async {
    final raw = await _invokeRpc(
      'respond_to_match_request',
      params: <String, dynamic>{
        'p_match_request_id': matchRequestId,
        'p_action': action.dbValue,
        'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
      },
      rejectedLabel: 'Match response',
      timeoutMessage: 'Match response timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error responding to match request',
      unexpectedMessage: 'Could not update match request right now.',
      unexpectedCode: 'respond_match_unexpected',
    );
    final record = MatchRequestRecord.fromJson(_coerceJsonMap(raw));
    AppLogger.info(
      'SupabaseMatchingRepository',
      'Match request ${action.dbValue} completed (${record.id}).',
    );
    return record;
  }

  @override
  Future<MatchRequestRecord> proposeMeetingPoint({
    required String allocationId,
    required String placeName,
    required String placeAddress,
    String? googlePlaceId,
    required double exactLat,
    required double exactLng,
    required DateTime proposedMeetAt,
    required bool isPublicPlaceAttested,
    String? idempotencyKey,
  }) async {
    if (!_hasAuthenticatedUser()) {
      throw const AuthFailureException(
        'Please sign in before proposing a meeting point.',
        code: 'unauthorized',
      );
    }
    final raw = await _invokeRpc(
      'propose_meeting_point',
      params: <String, dynamic>{
        'p_allocation_id': allocationId,
        'p_place_name': placeName,
        'p_place_address': placeAddress,
        'p_google_place_id': googlePlaceId,
        'p_exact_lat': exactLat,
        'p_exact_lng': exactLng,
        'p_proposed_meet_at': proposedMeetAt.toUtc().toIso8601String(),
        'p_is_public_place_attested': isPublicPlaceAttested,
        'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
      },
      rejectedLabel: 'Propose meeting point',
      timeoutMessage:
          'Submitting meeting proposal timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error proposing meeting point',
      unexpectedMessage: 'Could not submit meeting proposal right now.',
      unexpectedCode: 'propose_meeting_unexpected',
    );
    final record = MatchRequestRecord.fromJson(_coerceJsonMap(raw));
    AppLogger.info(
      'SupabaseMatchingRepository',
      'Proposed public meeting point for allocation ($allocationId).',
    );
    return record;
  }

  @override
  Future<MatchRequestRecord> respondToMeetingProposal({
    required String proposalId,
    required MeetingProposalAction action,
    String? idempotencyKey,
  }) async {
    if (!_hasAuthenticatedUser()) {
      throw const AuthFailureException(
        'Please sign in before responding to a meeting proposal.',
        code: 'unauthorized',
      );
    }
    final raw = await _invokeRpc(
      'respond_to_meeting_proposal',
      params: <String, dynamic>{
        'p_proposal_id': proposalId,
        'p_action': action.dbValue,
        'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
      },
      rejectedLabel: 'Respond to meeting proposal',
      timeoutMessage: 'Updating meeting proposal timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error responding to meeting proposal',
      unexpectedMessage: 'Could not update meeting proposal right now.',
      unexpectedCode: 'respond_proposal_unexpected',
    );
    final record = MatchRequestRecord.fromJson(_coerceJsonMap(raw));
    AppLogger.info(
      'SupabaseMatchingRepository',
      'Meeting proposal ${action.dbValue} completed ($proposalId).',
    );
    return record;
  }

  @override
  Future<MatchRequestRecord> confirmExchangeCompletion({
    required String allocationId,
    String? idempotencyKey,
  }) async {
    if (!_hasAuthenticatedUser()) {
      throw const AuthFailureException(
        'Please sign in before confirming exchange completion.',
        code: 'unauthorized',
      );
    }
    final raw = await _invokeRpc(
      'confirm_exchange_completion',
      params: <String, dynamic>{
        'p_allocation_id': allocationId,
        'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
      },
      rejectedLabel: 'Confirm completion',
      timeoutMessage: 'Completion confirmation timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error confirming exchange completion',
      unexpectedMessage: 'Could not confirm exchange completion right now.',
      unexpectedCode: 'confirm_completion_unexpected',
    );
    final record = MatchRequestRecord.fromJson(_coerceJsonMap(raw));
    AppLogger.info(
      'SupabaseMatchingRepository',
      'Recorded completion confirmation for allocation ($allocationId).',
    );
    return record;
  }

  @override
  Future<MatchRequestRecord> cancelAllocation({
    required String allocationId,
    String? reason,
    String? idempotencyKey,
  }) async {
    final raw = await _invokeRpc(
      'cancel_allocation',
      params: <String, dynamic>{
        'p_allocation_id': allocationId,
        'p_reason': reason,
        'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
      },
      rejectedLabel: 'Cancel allocation',
      timeoutMessage: 'Cancel reservation request timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error cancelling allocation',
      unexpectedMessage: 'Could not cancel reservation right now.',
      unexpectedCode: 'cancel_allocation_unexpected',
    );
    final record = MatchRequestRecord.fromJson(_coerceJsonMap(raw));
    AppLogger.info(
      'SupabaseMatchingRepository',
      'Cancelled allocation ($allocationId) for request ${record.id}.',
    );
    return record;
  }

  @override
  Future<MatchRequestRecord> openExchangeDispute({
    required String allocationId,
    required DisputeReasonCode reasonCode,
    required String description,
    String? idempotencyKey,
  }) async {
    if (!_hasAuthenticatedUser()) {
      throw const AuthFailureException(
        'Please sign in before opening a dispute.',
        code: 'unauthorized',
      );
    }
    final normalizedDescription = DisputeValidator.normalizeDescription(
      description,
    );
    final raw = await _invokeRpc(
      'open_exchange_dispute',
      params: <String, dynamic>{
        'p_allocation_id': allocationId,
        'p_reason_code': reasonCode.dbValue,
        'p_description': normalizedDescription,
        'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
      },
      rejectedLabel: 'Open dispute',
      timeoutMessage: 'Opening dispute timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error opening exchange dispute',
      unexpectedMessage: 'Could not open exchange dispute right now.',
      unexpectedCode: 'open_dispute_unexpected',
    );
    final record = MatchRequestRecord.fromJson(_coerceJsonMap(raw));
    AppLogger.info(
      'SupabaseMatchingRepository',
      'Opened exchange dispute for allocation ($allocationId).',
    );
    return record;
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
    if (msg.contains('CANNOT_APPROVE_OWN_PROPOSAL')) {
      return const ValidationException(
        'You cannot approve or reject your own meeting proposal. Only your peer can respond.',
        code: 'cannot_approve_own_proposal',
      );
    }
    if (msg.contains('UNAUTHORIZED_ACTION')) {
      return const AuthFailureException(
        'You are not authorized to perform this action.',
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
    if (msg.contains('PUBLIC_PLACE_ATTESTATION_REQUIRED')) {
      return const ValidationException(
        'Please confirm that the meeting venue is a safe public place.',
        code: 'public_place_attestation_required',
      );
    }
    if (msg.contains('INVALID_MEETING_LOCATION')) {
      return const ValidationException(
        'Enter a valid public place name and address without phone numbers, links, or handles.',
        code: 'invalid_meeting_location',
      );
    }
    if (msg.contains('INVALID_MEETING_TIME')) {
      return const ValidationException(
        'Choose a future meeting time within both intents availability windows.',
        code: 'invalid_meeting_time',
      );
    }
    if (msg.contains('PROPOSAL_ALREADY_PENDING')) {
      return const ValidationException(
        'Another meeting location proposal is already waiting for a response.',
        code: 'proposal_already_pending',
      );
    }
    if (msg.contains('PROPOSAL_NOT_PENDING') ||
        msg.contains('PROPOSAL_NOT_FOUND')) {
      return const ValidationException(
        'This meeting proposal is no longer available.',
        code: 'proposal_not_pending',
      );
    }
    if (msg.contains('MEETING_ALREADY_CONFIRMED')) {
      return const ValidationException(
        'A public meeting point is already confirmed for this exchange.',
        code: 'meeting_already_confirmed',
      );
    }
    if (msg.contains('MEETING_NOT_CONFIRMED')) {
      return const ValidationException(
        'Agree on a public meeting location before confirming exchange completion.',
        code: 'meeting_not_confirmed',
      );
    }
    if (msg.contains('ALREADY_CONFIRMED')) {
      return const ValidationException(
        'Your completion confirmation is already recorded. Waiting for your peer.',
        code: 'already_confirmed',
      );
    }
    if (msg.contains('ALLOCATION_NOT_COMPLETABLE')) {
      return const ValidationException(
        'This exchange can no longer be confirmed as completed.',
        code: 'allocation_not_completable',
      );
    }
    if (msg.contains('INVALID_ALLOCATION_STATUS') ||
        msg.contains('INVALID_SESSION_STATUS')) {
      return const ValidationException(
        'This action is not permitted in the current stage of the exchange.',
        code: 'invalid_session_status',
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
        'This match has expired and its reserved capacity was released.',
        code: 'allocation_expired',
      );
    }
    if (msg.contains('ALLOCATION_NOT_CANCELLABLE') ||
        msg.contains('ALLOCATION_NOT_FOUND')) {
      return const ValidationException(
        'This match can no longer be modified or cancelled.',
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
        'This peer is currently unavailable for coordination.',
        code: 'counterparty_unavailable',
      );
    }
    if (msg.contains('INVALID_AMOUNT')) {
      return const ValidationException(
        'Proposed match amount must be at least ₹100.',
        code: 'invalid_amount',
      );
    }
    if (msg.contains('INVALID_ACTION') ||
        msg.contains('INVALID_PROPOSAL') ||
        msg.contains('INVALID_ALLOCATION')) {
      return const ValidationException(
        'Invalid exchange coordination details. Refresh and try again.',
        code: 'invalid_input',
      );
    }
    if (msg.contains('DISPUTE_ALREADY_EXISTS')) {
      return const ValidationException(
        'A dispute is already open for this exchange. Refresh to view its status.',
        code: 'dispute_already_exists',
      );
    }
    if (msg.contains('DISPUTE_NOT_ALLOWED')) {
      return const ValidationException(
        'Disputes can only be opened after a meeting point is confirmed or during dual confirmation.',
        code: 'dispute_not_allowed',
      );
    }
    if (msg.contains('INVALID_DISPUTE_REASON')) {
      return const ValidationException(
        'Select a supported reason for opening this dispute.',
        code: 'invalid_dispute_reason',
      );
    }
    if (msg.contains('INVALID_DISPUTE_DESCRIPTION')) {
      return const ValidationException(
        'Describe what happened in 10 to 2000 characters.',
        code: 'invalid_dispute_description',
      );
    }
    if (msg.contains('IDEMPOTENCY_CONFLICT')) {
      return const ValidationException(
        'Duplicate request conflict detected. Refresh and try again.',
        code: 'idempotency_conflict',
      );
    }
    return UnexpectedAppException(
      'Unable to complete this exchange action right now. Please try again.',
      code: err.code ?? 'rpc_error',
    );
  }
}

final matchingRepositoryProvider = Provider<MatchingRepository>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapProvider);
  return SupabaseMatchingRepository(bootstrapResult: bootstrap);
});
