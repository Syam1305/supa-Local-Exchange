import 'package:flutter/foundation.dart';

import 'platform_identity.dart';

enum AccountDeletionRequestStatus {
  none,
  requested,
  pendingRetention,
  anonymizedPendingAuth,
  completed,
  cancelled,
  rejected,
  unknown;

  static AccountDeletionRequestStatus fromString(String? value) {
    switch (value?.trim().toLowerCase()) {
      case '':
      case null:
        return AccountDeletionRequestStatus.none;
      case 'requested':
        return AccountDeletionRequestStatus.requested;
      case 'pending_retention':
        return AccountDeletionRequestStatus.pendingRetention;
      case 'anonymized_pending_auth':
        return AccountDeletionRequestStatus.anonymizedPendingAuth;
      case 'completed':
        return AccountDeletionRequestStatus.completed;
      case 'cancelled':
        return AccountDeletionRequestStatus.cancelled;
      case 'rejected':
        return AccountDeletionRequestStatus.rejected;
      default:
        return AccountDeletionRequestStatus.unknown;
    }
  }
}

@immutable
class DeletionBlockerSummary {
  const DeletionBlockerSummary({
    this.unresolvedExchangeCount = 0,
    this.openDisputeCount = 0,
    this.openInvestigationCount = 0,
    this.openAppealCount = 0,
  });

  factory DeletionBlockerSummary.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const DeletionBlockerSummary();
    int toCount(Object? v) => v is num ? v.toInt().clamp(0, 999999) : 0;
    return DeletionBlockerSummary(
      unresolvedExchangeCount: toCount(json['unresolved_exchange_count']),
      openDisputeCount: toCount(json['open_dispute_count']),
      openInvestigationCount: toCount(json['open_investigation_count']),
      openAppealCount: toCount(json['open_appeal_count']),
    );
  }

  final int unresolvedExchangeCount;
  final int openDisputeCount;
  final int openInvestigationCount;
  final int openAppealCount;

  bool get hasBlockers =>
      unresolvedExchangeCount > 0 ||
      openDisputeCount > 0 ||
      openInvestigationCount > 0 ||
      openAppealCount > 0;
}

@immutable
class AccountDeletionSnapshot {
  const AccountDeletionSnapshot({
    required this.accountStatus,
    required this.reauthFresh,
    required this.reauthWindowSeconds,
    required this.blockerSummary,
    required this.hasActiveRequest,
    this.deletedAt,
    this.latestRequestId,
    this.latestRequestStatus = AccountDeletionRequestStatus.none,
    this.requestedAt,
    this.completedAt,
    this.cancelledAt,
  });

  factory AccountDeletionSnapshot.fromJson(Map<String, dynamic> json) {
    final latestRaw = json['latest_request'];
    final latestMap = latestRaw is Map<String, dynamic>
        ? latestRaw
        : (latestRaw is Map ? Map<String, dynamic>.from(latestRaw) : null);

    final blockerRaw = latestMap?['blocker_summary'] ?? json['blocker_summary'];
    final blockerMap = blockerRaw is Map<String, dynamic>
        ? blockerRaw
        : (blockerRaw is Map ? Map<String, dynamic>.from(blockerRaw) : null);

    return AccountDeletionSnapshot(
      accountStatus: AccountStatus.fromString(
        json['account_status']?.toString(),
      ),
      deletedAt: _parseTimestamp(json['deleted_at']),
      reauthFresh: json['reauth_fresh'] == true,
      reauthWindowSeconds: json['reauth_window_seconds'] is num
          ? (json['reauth_window_seconds'] as num).toInt()
          : 900,
      blockerSummary: DeletionBlockerSummary.fromJson(blockerMap),
      hasActiveRequest: json['has_active_request'] == true,
      latestRequestId: latestMap?['request_id']?.toString(),
      latestRequestStatus: AccountDeletionRequestStatus.fromString(
        latestMap?['status']?.toString(),
      ),
      requestedAt: _parseTimestamp(latestMap?['requested_at']),
      completedAt: _parseTimestamp(latestMap?['completed_at']),
      cancelledAt: _parseTimestamp(latestMap?['cancelled_at']),
    );
  }

  final AccountStatus accountStatus;
  final DateTime? deletedAt;
  final bool reauthFresh;
  final int reauthWindowSeconds;
  final DeletionBlockerSummary blockerSummary;
  final bool hasActiveRequest;
  final String? latestRequestId;
  final AccountDeletionRequestStatus latestRequestStatus;
  final DateTime? requestedAt;
  final DateTime? completedAt;
  final DateTime? cancelledAt;

  bool get isPendingRetention =>
      latestRequestStatus == AccountDeletionRequestStatus.pendingRetention ||
      accountStatus == AccountStatus.pendingDeletion;

  bool get isAnonymizedPendingAuth =>
      latestRequestStatus == AccountDeletionRequestStatus.anonymizedPendingAuth;

  bool get isCompleted =>
      latestRequestStatus == AccountDeletionRequestStatus.completed ||
      accountStatus == AccountStatus.deleted;
}

@immutable
class AccountDeletionOutcome {
  const AccountDeletionOutcome({
    required this.status,
    required this.accountStatus,
    this.requestId,
    this.readyForAuthDeletion = false,
    this.retryPending = false,
    this.idempotentReplay = false,
    this.blockerSummary = const DeletionBlockerSummary(),
    this.message,
  });

  factory AccountDeletionOutcome.fromJson(Map<String, dynamic> json) {
    final blockerRaw = json['blocker_summary'];
    final blockerMap = blockerRaw is Map<String, dynamic>
        ? blockerRaw
        : (blockerRaw is Map ? Map<String, dynamic>.from(blockerRaw) : null);

    return AccountDeletionOutcome(
      status: AccountDeletionRequestStatus.fromString(
        json['status']?.toString(),
      ),
      accountStatus: AccountStatus.fromString(
        json['account_status']?.toString(),
      ),
      requestId: json['request_id']?.toString(),
      readyForAuthDeletion: json['ready_for_auth_deletion'] == true,
      retryPending: json['retry_pending'] == true,
      idempotentReplay: json['idempotent_replay'] == true,
      blockerSummary: DeletionBlockerSummary.fromJson(blockerMap),
      message: json['error']?.toString() ?? json['message']?.toString(),
    );
  }

  final AccountDeletionRequestStatus status;
  final AccountStatus accountStatus;
  final String? requestId;
  final bool readyForAuthDeletion;
  final bool retryPending;
  final bool idempotentReplay;
  final DeletionBlockerSummary blockerSummary;
  final String? message;
}

@immutable
class AccountDeletionUiState {
  const AccountDeletionUiState({
    this.isLoading = false,
    this.isSubmitting = false,
    this.isReauthenticating = false,
    this.reauthPhoneE164,
    this.snapshot,
    this.lastOutcome,
    this.errorMessage,
    this.errorCode,
  });

  final bool isLoading;
  final bool isSubmitting;
  final bool isReauthenticating;
  final String? reauthPhoneE164;
  final AccountDeletionSnapshot? snapshot;
  final AccountDeletionOutcome? lastOutcome;
  final String? errorMessage;
  final String? errorCode;

  bool get needsReauthentication =>
      errorCode == 'reauthentication_required' ||
      (snapshot != null && !snapshot!.reauthFresh);

  AccountDeletionUiState copyWith({
    bool? isLoading,
    bool? isSubmitting,
    bool? isReauthenticating,
    String? reauthPhoneE164,
    bool clearReauthPhone = false,
    AccountDeletionSnapshot? snapshot,
    AccountDeletionOutcome? lastOutcome,
    bool clearOutcome = false,
    String? errorMessage,
    String? errorCode,
    bool clearError = false,
  }) {
    return AccountDeletionUiState(
      isLoading: isLoading ?? this.isLoading,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      isReauthenticating: isReauthenticating ?? this.isReauthenticating,
      reauthPhoneE164: clearReauthPhone
          ? null
          : (reauthPhoneE164 ?? this.reauthPhoneE164),
      snapshot: snapshot ?? this.snapshot,
      lastOutcome: clearOutcome ? null : (lastOutcome ?? this.lastOutcome),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
    );
  }
}

DateTime? _parseTimestamp(Object? raw) {
  if (raw == null) return null;
  return DateTime.tryParse(raw.toString())?.toUtc();
}
