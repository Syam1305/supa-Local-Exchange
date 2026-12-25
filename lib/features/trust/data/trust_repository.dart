import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';
import '../domain/blocked_user.dart';
import '../domain/user_report.dart';

/// Abstracts Stage 4 Day 6–7 trust, blocking, and reporting RPCs.
///
/// All operations derive caller identity server-side from `auth.uid()` and
/// operate exclusively on `LEX-XXXXXX` public IDs and shared interaction IDs.
abstract class TrustRepository {
  Future<List<BlockedUser>> fetchBlockedUsers();

  Future<BlockCounterpartyResult> blockCounterparty({
    required String counterpartyPublicId,
    String? reason,
    String? idempotencyKey,
  });

  Future<UnblockCounterpartyResult> unblockCounterparty({
    required String counterpartyPublicId,
  });

  Future<SubmittedReportSummary> submitCounterpartyReport({
    required String reportedPublicId,
    required ReportCategory category,
    required String description,
    String? allocationId,
    String? conversationId,
  });

  Future<List<SubmittedReportSummary>> fetchMySubmittedReports();
}

typedef TrustRpcCaller =
    Future<dynamic> Function(String rpcName, Map<String, dynamic>? params);

/// Supabase RPC implementation of [TrustRepository].
class SupabaseTrustRepository implements TrustRepository {
  SupabaseTrustRepository({
    required this.bootstrapResult,
    this.timeout = const Duration(seconds: 15),
    @visibleForTesting this.rpcCaller,
    @visibleForTesting this.hasAuthenticatedUserOverride,
  });

  final SupabaseBootstrapResult bootstrapResult;
  final Duration timeout;
  @visibleForTesting
  final TrustRpcCaller? rpcCaller;
  @visibleForTesting
  final bool? hasAuthenticatedUserOverride;

  final Random _random = Random.secure();
  final Set<String> _inFlightActions = <String>{};

  static final RegExp _jwtExpiredPattern = RegExp(
    r'\bjwt\s+expired\b',
    caseSensitive: false,
  );

  void _requireAuthenticatedSession() {
    if (hasAuthenticatedUserOverride != null) {
      if (!hasAuthenticatedUserOverride!) {
        throw const AuthFailureException(
          'Your session has expired. Please sign in again.',
          code: 'session_expired',
        );
      }
      return;
    }
    if (rpcCaller != null) {
      return;
    }
    final client = _requireClient();
    if (client.auth.currentUser == null) {
      throw const AuthFailureException(
        'Your session has expired. Please sign in again.',
        code: 'session_expired',
      );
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

  Future<dynamic> _invokeRpc(
    String rpcName, {
    Map<String, dynamic>? params,
    required String rejectedLabel,
    required String timeoutMessage,
    required String unexpectedLogMessage,
    required String unexpectedMessage,
    required String unexpectedCode,
  }) async {
    _requireAuthenticatedSession();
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
        'SupabaseTrustRepository',
        '$rejectedLabel auth rejected (status: ${err.statusCode}).',
      );
      throw AuthFailureException(
        'Your session has expired. Please sign in again.',
        code: err.code ?? err.statusCode ?? 'session_expired',
      );
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseTrustRepository',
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
      AppLogger.error('SupabaseTrustRepository', unexpectedLogMessage, err);
      throw UnexpectedAppException(unexpectedMessage, code: unexpectedCode);
    }
  }

  Map<String, dynamic> _coerceJsonMap(Object? raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    throw const FormatException('Expected a JSON object payload.');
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
  Future<List<BlockedUser>> fetchBlockedUsers() async {
    final raw = await _invokeRpc(
      'get_my_blocked_users',
      rejectedLabel: 'Load blocked users',
      timeoutMessage: 'Loading blocked users timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error loading blocked users',
      unexpectedMessage: 'Could not load blocked users right now.',
      unexpectedCode: 'fetch_blocked_users_unexpected',
    );
    if (raw is! List) {
      throw const UnexpectedAppException(
        'Received an unexpected response while loading blocked users.',
        code: 'invalid_payload',
      );
    }
    try {
      return raw
          .whereType<Map>()
          .map((item) => BlockedUser.fromJson(Map<String, dynamic>.from(item)))
          .toList(growable: false);
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid blocked-users payload.',
        code: 'invalid_payload',
      );
    }
  }

  @override
  Future<BlockCounterpartyResult> blockCounterparty({
    required String counterpartyPublicId,
    String? reason,
    String? idempotencyKey,
  }) async {
    final normalizedId = TrustValidator.normalizePublicId(counterpartyPublicId);
    if (!TrustValidator.isValidPublicId(normalizedId)) {
      throw const ValidationException(
        'Valid LocalExchange public ID is required.',
        code: 'invalid_public_id',
      );
    }
    final reasonError = TrustValidator.validateReason(reason);
    if (reasonError != null) {
      throw ValidationException(reasonError, code: 'invalid_reason');
    }
    final normalizedReason = TrustValidator.normalizeReason(reason);

    final actionKey = 'block:$normalizedId';
    if (!_inFlightActions.add(actionKey)) {
      throw const ValidationException(
        'A block request for this user is already in progress.',
        code: 'duplicate_action',
      );
    }

    try {
      final raw = await _invokeRpc(
        'block_counterparty',
        params: <String, dynamic>{
          'p_counterparty_public_id': normalizedId,
          'p_reason': normalizedReason,
          'p_idempotency_key': idempotencyKey?.trim().isNotEmpty == true
              ? idempotencyKey!.trim()
              : _newUuidV4(),
        },
        rejectedLabel: 'Block counterparty',
        timeoutMessage: 'Blocking user timed out. Please try again.',
        unexpectedLogMessage: 'Unexpected error blocking counterparty',
        unexpectedMessage: 'Could not block user right now.',
        unexpectedCode: 'block_counterparty_unexpected',
      );
      final result = BlockCounterpartyResult.fromJson(_coerceJsonMap(raw));
      AppLogger.info(
        'SupabaseTrustRepository',
        'Blocked counterparty (${result.blockedPublicId}).',
      );
      return result;
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid block confirmation payload.',
        code: 'invalid_payload',
      );
    } finally {
      _inFlightActions.remove(actionKey);
    }
  }

  @override
  Future<UnblockCounterpartyResult> unblockCounterparty({
    required String counterpartyPublicId,
  }) async {
    final normalizedId = TrustValidator.normalizePublicId(counterpartyPublicId);
    if (!TrustValidator.isValidPublicId(normalizedId)) {
      throw const ValidationException(
        'Valid LocalExchange public ID is required.',
        code: 'invalid_public_id',
      );
    }

    final actionKey = 'unblock:$normalizedId';
    if (!_inFlightActions.add(actionKey)) {
      throw const ValidationException(
        'An unblock request for this user is already in progress.',
        code: 'duplicate_action',
      );
    }

    try {
      final raw = await _invokeRpc(
        'unblock_counterparty',
        params: <String, dynamic>{'p_counterparty_public_id': normalizedId},
        rejectedLabel: 'Unblock counterparty',
        timeoutMessage: 'Unblocking user timed out. Please try again.',
        unexpectedLogMessage: 'Unexpected error unblocking counterparty',
        unexpectedMessage: 'Could not unblock user right now.',
        unexpectedCode: 'unblock_counterparty_unexpected',
      );
      final result = UnblockCounterpartyResult.fromJson(_coerceJsonMap(raw));
      AppLogger.info(
        'SupabaseTrustRepository',
        'Unblock completed (${result.counterpartyPublicId}, unblocked=${result.unblocked}).',
      );
      return result;
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid unblock confirmation payload.',
        code: 'invalid_payload',
      );
    } finally {
      _inFlightActions.remove(actionKey);
    }
  }

  @override
  Future<SubmittedReportSummary> submitCounterpartyReport({
    required String reportedPublicId,
    required ReportCategory category,
    required String description,
    String? allocationId,
    String? conversationId,
  }) async {
    final normalizedId = TrustValidator.normalizePublicId(reportedPublicId);
    if (!TrustValidator.isValidPublicId(normalizedId)) {
      throw const ValidationException(
        'Valid LocalExchange public ID is required.',
        code: 'invalid_public_id',
      );
    }
    final descriptionError = ReportValidator.validateDescription(description);
    if (descriptionError != null) {
      throw ValidationException(
        descriptionError,
        code: 'invalid_report_description',
      );
    }
    final trimmedAlloc = allocationId?.trim();
    final trimmedConv = conversationId?.trim();
    final effectiveAlloc = (trimmedAlloc == null || trimmedAlloc.isEmpty)
        ? null
        : trimmedAlloc;
    final effectiveConv = (trimmedConv == null || trimmedConv.isEmpty)
        ? null
        : trimmedConv;
    if (effectiveAlloc == null && effectiveConv == null) {
      throw const ValidationException(
        'Reports must reference a shared exchange allocation or conversation.',
        code: 'interaction_context_required',
      );
    }
    final normalizedDescription = ReportValidator.normalizeDescription(
      description,
    );

    final actionKey =
        'report:$normalizedId:${effectiveAlloc ?? ''}:${effectiveConv ?? ''}';
    if (!_inFlightActions.add(actionKey)) {
      throw const ValidationException(
        'A report submission for this interaction is already in progress.',
        code: 'duplicate_action',
      );
    }

    try {
      final raw = await _invokeRpc(
        'submit_counterparty_report',
        params: <String, dynamic>{
          'p_reported_public_id': normalizedId,
          'p_category': category.dbValue,
          'p_description': normalizedDescription,
          'p_allocation_id': effectiveAlloc,
          'p_conversation_id': effectiveConv,
          'p_evidence_refs': const <String, dynamic>{},
        },
        rejectedLabel: 'Submit report',
        timeoutMessage: 'Submitting report timed out. Please try again.',
        unexpectedLogMessage: 'Unexpected error submitting counterparty report',
        unexpectedMessage: 'Could not submit report right now.',
        unexpectedCode: 'submit_report_unexpected',
      );
      final report = SubmittedReportSummary.fromJson(_coerceJsonMap(raw));
      AppLogger.info(
        'SupabaseTrustRepository',
        'Submitted report (${report.category.dbValue}) for ${report.reportedPublicId}.',
      );
      return report;
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid report confirmation payload.',
        code: 'invalid_payload',
      );
    } finally {
      _inFlightActions.remove(actionKey);
    }
  }

  @override
  Future<List<SubmittedReportSummary>> fetchMySubmittedReports() async {
    final raw = await _invokeRpc(
      'get_my_submitted_reports',
      rejectedLabel: 'Load submitted reports',
      timeoutMessage: 'Loading submitted reports timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error loading submitted reports',
      unexpectedMessage: 'Could not load submitted reports right now.',
      unexpectedCode: 'fetch_submitted_reports_unexpected',
    );
    if (raw is! List) {
      throw const UnexpectedAppException(
        'Received an unexpected response while loading submitted reports.',
        code: 'invalid_payload',
      );
    }
    try {
      return raw
          .whereType<Map>()
          .map(
            (item) => SubmittedReportSummary.fromJson(
              Map<String, dynamic>.from(item),
            ),
          )
          .toList(growable: false);
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid submitted-reports payload.',
        code: 'invalid_payload',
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
    if (msg.contains('ACCOUNT_SUSPENDED')) {
      return const AuthFailureException(
        'Your account is currently suspended or inactive.',
        code: 'account_suspended',
      );
    }
    if (msg.contains('UNAUTHORIZED') || msg.contains('NOT_PROVISIONED')) {
      return const AuthFailureException(
        'You must be signed in with an active profile to perform this action.',
        code: 'unauthorized',
      );
    }
    if (msg.contains('INVALID_PUBLIC_ID')) {
      return const ValidationException(
        'Enter a valid LocalExchange public ID.',
        code: 'invalid_public_id',
      );
    }
    if (msg.contains('INVALID_REASON')) {
      return const ValidationException(
        'Block reason cannot exceed 200 characters.',
        code: 'invalid_reason',
      );
    }
    if (msg.contains('SELF_BLOCK_NOT_ALLOWED')) {
      return const ValidationException(
        'You cannot block your own account.',
        code: 'self_block_not_allowed',
      );
    }
    if (msg.contains('SELF_UNBLOCK_NOT_ALLOWED')) {
      return const ValidationException(
        'You cannot unblock your own account.',
        code: 'self_unblock_not_allowed',
      );
    }
    if (msg.contains('SELF_REPORT_NOT_ALLOWED')) {
      return const ValidationException(
        'You cannot report your own account.',
        code: 'self_report_not_allowed',
      );
    }
    if (msg.contains('USER_ALREADY_BLOCKED')) {
      return const ValidationException(
        'You have already blocked this user.',
        code: 'user_already_blocked',
      );
    }
    if (msg.contains('BLOCK_RATE_LIMITED')) {
      return const ValidationException(
        'Too many block requests recently. Please wait before trying again.',
        code: 'block_rate_limited',
      );
    }
    if (msg.contains('COUNTERPARTY_NOT_FOUND') ||
        msg.contains('COUNTERPARTY_UNAVAILABLE') ||
        msg.contains('REPORTED_USER_NOT_FOUND') ||
        msg.contains('USER_BLOCKED') ||
        msg.contains('CONVERSATION_UNAVAILABLE')) {
      return const ValidationException(
        'This user or exchange interaction is currently unavailable.',
        code: 'counterparty_unavailable',
      );
    }
    if (msg.contains('INTERACTION_CONTEXT_REQUIRED') ||
        msg.contains('INVALID_ALLOCATION_REF') ||
        msg.contains('INVALID_CONVERSATION_REF') ||
        msg.contains('MISMATCHED_REPORT_REFS')) {
      return const ValidationException(
        'Reports must reference a valid shared exchange allocation or conversation.',
        code: 'invalid_interaction_context',
      );
    }
    if (msg.contains('INVALID_REPORT_CATEGORY')) {
      return const ValidationException(
        'Select a supported report category.',
        code: 'invalid_report_category',
      );
    }
    if (msg.contains('INVALID_REPORT_DESCRIPTION')) {
      return const ValidationException(
        'Describe what happened in 10 to 2000 characters.',
        code: 'invalid_report_description',
      );
    }
    if (msg.contains('INVALID_EVIDENCE_PAYLOAD')) {
      return const ValidationException(
        'Report metadata is invalid.',
        code: 'invalid_evidence_payload',
      );
    }
    if (msg.contains('DUPLICATE_OPEN_REPORT')) {
      return const ValidationException(
        'An active report for this interaction is already under review.',
        code: 'duplicate_open_report',
      );
    }
    if (msg.contains('REPORT_RATE_LIMITED')) {
      return const ValidationException(
        'Too many reports submitted recently. Please wait before submitting another report.',
        code: 'report_rate_limited',
      );
    }
    if (msg.contains('IDEMPOTENCY_CONFLICT')) {
      return const ValidationException(
        'Duplicate request conflict detected. Refresh and try again.',
        code: 'idempotency_conflict',
      );
    }
    return UnexpectedAppException(
      'Unable to complete this safety request right now. Please try again.',
      code: err.code ?? 'rpc_error',
    );
  }
}

final trustRepositoryProvider = Provider<TrustRepository>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapProvider);
  return SupabaseTrustRepository(bootstrapResult: bootstrap);
});
