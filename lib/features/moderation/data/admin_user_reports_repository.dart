import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';
import '../domain/admin_user_report_action.dart';
import '../domain/admin_user_report_detail.dart';
import '../domain/admin_user_report_messages.dart';
import '../domain/admin_user_report_queue.dart';

/// Repository integrating the five CLS-02 Part 2 admin-only user-report RPCs:
///   1. `get_admin_user_reports_queue`
///   2. `get_admin_user_report_detail`
///   3. `get_admin_user_report_messages`
///   4. `start_user_report_review`
///   5. `resolve_user_report`
///
/// Separate from [ModerationRepository] so existing moderator dispute contracts
/// and tests remain untouched.
abstract class AdminUserReportsRepository {
  Future<AdminUserReportQueuePage> fetchReportsQueue({
    AdminUserReportStatusFilter statusFilter =
        AdminUserReportStatusFilter.active,
    AdminUserReportCategoryFilter categoryFilter =
        AdminUserReportCategoryFilter.all,
    AdminUserReportSortOrder sortOrder = AdminUserReportSortOrder.priorityDesc,
    int limit = 25,
    AdminUserReportQueueCursor? cursor,
  });

  Future<AdminUserReportDetail> fetchReportDetail(String reportId);

  Future<AdminUserReportMessagesPage> fetchReportMessages({
    required String reportId,
    int limit = 50,
    DateTime? beforeCreatedAt,
    String? beforeId,
  });

  Future<AdminStartReportReviewResult> startReportReview({
    required String reportId,
    String? idempotencyKey,
  });

  Future<AdminResolveReportResult> resolveReport({
    required String reportId,
    required AdminUserReportOutcome outcome,
    required String resolutionNotes,
    String? idempotencyKey,
  });
}

typedef AdminUserReportsRpcCaller =
    Future<dynamic> Function(String rpcName, Map<String, dynamic>? params);

class SupabaseAdminUserReportsRepository implements AdminUserReportsRepository {
  const SupabaseAdminUserReportsRepository({
    required this.bootstrapResult,
    this.timeout = const Duration(seconds: 15),
    @visibleForTesting this.rpcCaller,
  });

  final SupabaseBootstrapResult bootstrapResult;
  final Duration timeout;
  @visibleForTesting
  final AdminUserReportsRpcCaller? rpcCaller;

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
        'SupabaseAdminUserReportsRepository',
        '$rejectedLabel auth rejected (status: ${err.statusCode}).',
      );
      throw AuthFailureException(
        'Your session has expired. Please sign in again.',
        code: err.code ?? err.statusCode ?? 'session_expired',
      );
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseAdminUserReportsRepository',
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
        'SupabaseAdminUserReportsRepository',
        '$unexpectedLogMessage (type: ${err.runtimeType}).',
      );
      throw UnexpectedAppException(unexpectedMessage, code: unexpectedCode);
    }
  }

  Map<String, dynamic> _coerceJsonMap(Object? raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    throw const UnexpectedAppException(
      'Received an invalid response from admin reports service.',
      code: 'invalid_payload',
    );
  }

  @override
  Future<AdminUserReportQueuePage> fetchReportsQueue({
    AdminUserReportStatusFilter statusFilter =
        AdminUserReportStatusFilter.active,
    AdminUserReportCategoryFilter categoryFilter =
        AdminUserReportCategoryFilter.all,
    AdminUserReportSortOrder sortOrder = AdminUserReportSortOrder.priorityDesc,
    int limit = 25,
    AdminUserReportQueueCursor? cursor,
  }) async {
    if (limit < 1) {
      throw const ValidationException(
        'Queue page size must be at least 1.',
        code: 'invalid_limit',
      );
    }
    if (sortOrder == AdminUserReportSortOrder.priorityDesc &&
        cursor != null &&
        (cursor.priorityRank == null ||
            cursor.priorityRank! < 1 ||
            cursor.priorityRank! > 3)) {
      throw const ValidationException(
        'Queue pagination cursor is missing a valid priority rank.',
        code: 'invalid_cursor',
      );
    }

    final params = <String, dynamic>{
      'p_status_filter': statusFilter.dbValue,
      'p_category_filter': categoryFilter.dbValue,
      'p_sort_order': sortOrder.dbValue,
      'p_limit': limit,
      'p_cursor_priority_rank':
          sortOrder == AdminUserReportSortOrder.priorityDesc
          ? cursor?.priorityRank
          : null,
      'p_cursor_created_at': cursor?.createdAt.toUtc().toIso8601String(),
      'p_cursor_id': cursor?.id,
    };

    final raw = await _invokeRpc(
      'get_admin_user_reports_queue',
      params: params,
      rejectedLabel: 'Load admin user reports queue',
      timeoutMessage: 'Loading reports queue timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error loading admin user reports queue',
      unexpectedMessage: 'Could not load user reports queue right now.',
      unexpectedCode: 'admin_reports_queue_unexpected',
    );

    try {
      return AdminUserReportQueuePage.fromJson(_coerceJsonMap(raw));
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid admin reports queue response.',
        code: 'invalid_payload',
      );
    }
  }

  @override
  Future<AdminUserReportDetail> fetchReportDetail(String reportId) async {
    final trimmedId = reportId.trim();
    if (trimmedId.isEmpty) {
      throw const ValidationException(
        'Report reference is required.',
        code: 'invalid_report',
      );
    }

    final raw = await _invokeRpc(
      'get_admin_user_report_detail',
      params: <String, dynamic>{'p_report_id': trimmedId},
      rejectedLabel: 'Load admin user report detail',
      timeoutMessage: 'Loading report details timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error loading admin user report detail',
      unexpectedMessage: 'Could not load report details right now.',
      unexpectedCode: 'admin_report_detail_unexpected',
    );

    try {
      return AdminUserReportDetail.fromJson(_coerceJsonMap(raw));
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid admin report detail response.',
        code: 'invalid_payload',
      );
    }
  }

  @override
  Future<AdminUserReportMessagesPage> fetchReportMessages({
    required String reportId,
    int limit = 50,
    DateTime? beforeCreatedAt,
    String? beforeId,
  }) async {
    final trimmedId = reportId.trim();
    if (trimmedId.isEmpty) {
      throw const ValidationException(
        'Report reference is required.',
        code: 'invalid_report',
      );
    }
    if (limit < 1) {
      throw const ValidationException(
        'Message page size must be at least 1.',
        code: 'invalid_limit',
      );
    }
    final trimmedBeforeId = beforeId?.trim();
    final hasBeforeTs = beforeCreatedAt != null;
    final hasBeforeId = trimmedBeforeId != null && trimmedBeforeId.isNotEmpty;
    if (hasBeforeTs != hasBeforeId) {
      throw const ValidationException(
        'Both message cursor timestamp and message cursor ID are required together.',
        code: 'invalid_cursor',
      );
    }

    final raw = await _invokeRpc(
      'get_admin_user_report_messages',
      params: <String, dynamic>{
        'p_report_id': trimmedId,
        'p_limit': limit,
        'p_before_created_at': beforeCreatedAt?.toUtc().toIso8601String(),
        'p_before_id': hasBeforeId ? trimmedBeforeId : null,
      },
      rejectedLabel: 'Load admin user report messages',
      timeoutMessage: 'Loading scoped messages timed out. Please try again.',
      unexpectedLogMessage:
          'Unexpected error loading admin user report messages',
      unexpectedMessage: 'Could not load scoped report messages right now.',
      unexpectedCode: 'admin_report_messages_unexpected',
    );

    try {
      return AdminUserReportMessagesPage.fromJson(_coerceJsonMap(raw));
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid scoped report messages response.',
        code: 'invalid_payload',
      );
    }
  }

  @override
  Future<AdminStartReportReviewResult> startReportReview({
    required String reportId,
    String? idempotencyKey,
  }) async {
    final trimmedId = reportId.trim();
    if (trimmedId.isEmpty) {
      throw const ValidationException(
        'Report reference is required.',
        code: 'invalid_report',
      );
    }
    final trimmedKey = idempotencyKey?.trim();
    final raw = await _invokeRpc(
      'start_user_report_review',
      params: <String, dynamic>{
        'p_report_id': trimmedId,
        if (trimmedKey != null && trimmedKey.isNotEmpty)
          'p_idempotency_key': trimmedKey,
      },
      rejectedLabel: 'Start admin user report review',
      timeoutMessage: 'Starting review timed out. Retry safely to confirm.',
      unexpectedLogMessage: 'Unexpected error starting user report review',
      unexpectedMessage: 'Could not start review right now.',
      unexpectedCode: 'admin_report_start_review_unexpected',
    );

    try {
      return AdminStartReportReviewResult.fromJson(_coerceJsonMap(raw));
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid review start response.',
        code: 'invalid_payload',
      );
    }
  }

  @override
  Future<AdminResolveReportResult> resolveReport({
    required String reportId,
    required AdminUserReportOutcome outcome,
    required String resolutionNotes,
    String? idempotencyKey,
  }) async {
    final trimmedId = reportId.trim();
    if (trimmedId.isEmpty) {
      throw const ValidationException(
        'Report reference is required.',
        code: 'invalid_report',
      );
    }
    final notesError = AdminUserReportResolveValidator.validateNotes(
      resolutionNotes,
    );
    if (notesError != null) {
      throw ValidationException(notesError, code: 'invalid_resolution_notes');
    }
    final normalizedNotes = AdminUserReportResolveValidator.normalizeNotes(
      resolutionNotes,
    );
    final trimmedKey = idempotencyKey?.trim();
    final raw = await _invokeRpc(
      'resolve_user_report',
      params: <String, dynamic>{
        'p_report_id': trimmedId,
        'p_outcome': outcome.dbValue,
        'p_resolution_notes': normalizedNotes,
        if (trimmedKey != null && trimmedKey.isNotEmpty)
          'p_idempotency_key': trimmedKey,
      },
      rejectedLabel: 'Resolve admin user report',
      timeoutMessage:
          'Resolving user report timed out. Retry safely to confirm.',
      unexpectedLogMessage: 'Unexpected error resolving user report',
      unexpectedMessage: 'Could not resolve this user report right now.',
      unexpectedCode: 'admin_report_resolve_unexpected',
    );

    try {
      return AdminResolveReportResult.fromJson(_coerceJsonMap(raw));
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid user report resolution response.',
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
    if (msg.contains('UNAUTHORIZED') || msg.contains('NOT_PROVISIONED')) {
      return const AuthFailureException(
        'Your session is invalid or not provisioned. Please sign in again.',
        code: 'unauthorized',
      );
    }
    if (msg.contains('ACCOUNT_SUSPENDED')) {
      return const AuthFailureException(
        'Your administrator account is suspended or inactive.',
        code: 'account_suspended',
      );
    }
    if (msg.contains('MFA_REQUIRED')) {
      return const AuthFailureException(
        'Multi-factor authentication (AAL2) is required for administrator access.',
        code: 'mfa_required',
      );
    }
    if (msg.contains('FORBIDDEN_ADMIN_ONLY')) {
      return const AuthFailureException(
        'Active administrator authorization (AAL2) is required to triage user reports.',
        code: 'forbidden_admin_only',
      );
    }
    if (msg.contains('FORBIDDEN_MODERATOR_ONLY')) {
      return const AuthFailureException(
        'You do not have active administrator authorization.',
        code: 'forbidden_moderator_only',
      );
    }
    if (msg.contains('REPORT_ACCESS_DENIED')) {
      return const AuthFailureException(
        'This report is unavailable or restricted for your account.',
        code: 'report_access_denied',
      );
    }
    if (msg.contains('REPORT_ALREADY_IN_REVIEW')) {
      return const ValidationException(
        'This report is already under review by another administrator. Refresh to view updates.',
        code: 'report_already_in_review',
      );
    }
    if (msg.contains('REPORT_ALREADY_RESOLVED')) {
      return const ValidationException(
        'This report has already been resolved and cannot be modified again.',
        code: 'report_already_resolved',
      );
    }
    if (msg.contains('CONCURRENT_REPORT_MODIFICATION')) {
      return const ValidationException(
        'This report changed concurrently. Refresh and review the latest state before retrying.',
        code: 'concurrent_report_modification',
      );
    }
    if (msg.contains('INVALID_RESOLUTION_OUTCOME')) {
      return const ValidationException(
        'Select a permitted resolution outcome (Action Taken or No Action Taken).',
        code: 'invalid_resolution_outcome',
      );
    }
    if (msg.contains('INVALID_RESOLUTION_NOTES')) {
      return const ValidationException(
        'Resolution notes must be between 10 and 2000 characters.',
        code: 'invalid_resolution_notes',
      );
    }
    if (msg.contains('IDEMPOTENCY_CONFLICT')) {
      return const ValidationException(
        'This report action conflicted with a previous submission. Refresh before retrying.',
        code: 'idempotency_conflict',
      );
    }
    if (msg.contains('INVALID_REPORT_FILTER')) {
      return const ValidationException(
        'The requested status, category, or sort option is invalid.',
        code: 'invalid_report_filter',
      );
    }
    if (msg.contains('INVALID_LIMIT')) {
      return const ValidationException(
        'The requested page size is invalid.',
        code: 'invalid_limit',
      );
    }
    if (msg.contains('INVALID_CURSOR')) {
      return const ValidationException(
        'Pagination cursor is invalid. Refresh the list and try again.',
        code: 'invalid_cursor',
      );
    }
    if (msg.contains('INVALID_REPORT')) {
      return const ValidationException(
        'The selected report reference is invalid.',
        code: 'invalid_report',
      );
    }
    return UnexpectedAppException(
      'Unable to complete admin report request right now. Please try again.',
      code: err.code ?? 'rpc_error',
    );
  }
}

final adminUserReportsRepositoryProvider = Provider<AdminUserReportsRepository>(
  (ref) {
    final bootstrap = ref.watch(supabaseBootstrapProvider);
    return SupabaseAdminUserReportsRepository(bootstrapResult: bootstrap);
  },
);
