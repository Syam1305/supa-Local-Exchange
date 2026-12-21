import 'package:flutter/foundation.dart';

import 'moderation_capability.dart';
import 'moderator_dispute_detail.dart';
import 'moderator_dispute_queue.dart';

enum ModerationCapabilityStatus { unauthenticated, loading, ready, error }

@immutable
class ModerationCapabilityState {
  const ModerationCapabilityState({
    required this.status,
    required this.capabilities,
    this.isVerifyingMfa = false,
    this.mfaHasEnrolledTotp = false,
    this.errorMessage,
    this.errorCode,
  });

  const ModerationCapabilityState.unauthenticated()
    : status = ModerationCapabilityStatus.unauthenticated,
      capabilities = const ModerationCapabilities.none(),
      isVerifyingMfa = false,
      mfaHasEnrolledTotp = false,
      errorMessage = null,
      errorCode = null;

  const ModerationCapabilityState.loading()
    : status = ModerationCapabilityStatus.loading,
      capabilities = const ModerationCapabilities.none(),
      isVerifyingMfa = false,
      mfaHasEnrolledTotp = false,
      errorMessage = null,
      errorCode = null;

  const ModerationCapabilityState.ready(
    this.capabilities, {
    this.isVerifyingMfa = false,
    this.mfaHasEnrolledTotp = false,
  }) : status = ModerationCapabilityStatus.ready,
       errorMessage = null,
       errorCode = null;

  const ModerationCapabilityState.error({
    required this.errorMessage,
    this.errorCode,
  }) : status = ModerationCapabilityStatus.error,
       capabilities = const ModerationCapabilities.none(),
       isVerifyingMfa = false,
       mfaHasEnrolledTotp = false;

  final ModerationCapabilityStatus status;
  final ModerationCapabilities capabilities;
  final bool isVerifyingMfa;
  final bool mfaHasEnrolledTotp;
  final String? errorMessage;
  final String? errorCode;

  bool get isReady => status == ModerationCapabilityStatus.ready;
  bool get isLoading => status == ModerationCapabilityStatus.loading;
  bool get canAccessModeration => isReady && capabilities.canAccessModeration;
  bool get requiresMfaStepUp => isReady && capabilities.requiresMfaStepUp;
  bool get shouldExposeEntryPoint =>
      isReady && capabilities.shouldExposeEntryPoint;
  bool get isSessionExpired => errorCode == 'session_expired';

  ModerationCapabilityState copyWith({
    ModerationCapabilityStatus? status,
    ModerationCapabilities? capabilities,
    bool? isVerifyingMfa,
    bool? mfaHasEnrolledTotp,
    String? errorMessage,
    String? errorCode,
    bool clearError = false,
  }) {
    return ModerationCapabilityState(
      status: status ?? this.status,
      capabilities: capabilities ?? this.capabilities,
      isVerifyingMfa: isVerifyingMfa ?? this.isVerifyingMfa,
      mfaHasEnrolledTotp: mfaHasEnrolledTotp ?? this.mfaHasEnrolledTotp,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
    );
  }
}

@immutable
class ModerationQueueState {
  const ModerationQueueState({
    this.items = const <ModeratorDisputeQueueItem>[],
    this.filter = ModeratorQueueFilter.active,
    this.hasMore = false,
    this.nextCursorCreatedAt,
    this.nextCursorId,
    this.isLoadingInitial = false,
    this.isLoadingMore = false,
    this.isRefreshing = false,
    this.hasLoaded = false,
    this.claimingDisputeIds = const <String>{},
    this.errorMessage,
    this.errorCode,
    this.actionErrorMessage,
    this.actionErrorCode,
    this.actionSuccessMessage,
  });

  final List<ModeratorDisputeQueueItem> items;
  final ModeratorQueueFilter filter;
  final bool hasMore;
  final DateTime? nextCursorCreatedAt;
  final String? nextCursorId;
  final bool isLoadingInitial;
  final bool isLoadingMore;
  final bool isRefreshing;
  final bool hasLoaded;
  final Set<String> claimingDisputeIds;
  final String? errorMessage;
  final String? errorCode;
  final String? actionErrorMessage;
  final String? actionErrorCode;
  final String? actionSuccessMessage;

  bool get isBusy => isLoadingInitial || isLoadingMore || isRefreshing;

  bool isClaimingDispute(String disputeId) =>
      claimingDisputeIds.contains(disputeId);

  bool get isAccessDenied =>
      errorCode == 'forbidden_moderator_only' ||
      errorCode == 'mfa_required' ||
      errorCode == 'account_suspended' ||
      actionErrorCode == 'forbidden_moderator_only' ||
      actionErrorCode == 'mfa_required' ||
      actionErrorCode == 'account_suspended';

  bool get isSessionExpired =>
      errorCode == 'session_expired' ||
      errorCode == 'unauthorized' ||
      actionErrorCode == 'session_expired' ||
      actionErrorCode == 'unauthorized';

  ModerationQueueState copyWith({
    List<ModeratorDisputeQueueItem>? items,
    ModeratorQueueFilter? filter,
    bool? hasMore,
    DateTime? nextCursorCreatedAt,
    String? nextCursorId,
    bool clearCursor = false,
    bool? isLoadingInitial,
    bool? isLoadingMore,
    bool? isRefreshing,
    bool? hasLoaded,
    Set<String>? claimingDisputeIds,
    String? errorMessage,
    String? errorCode,
    bool clearError = false,
    String? actionErrorMessage,
    String? actionErrorCode,
    bool clearActionError = false,
    String? actionSuccessMessage,
    bool clearActionSuccess = false,
  }) {
    return ModerationQueueState(
      items: items ?? this.items,
      filter: filter ?? this.filter,
      hasMore: hasMore ?? this.hasMore,
      nextCursorCreatedAt: clearCursor
          ? null
          : (nextCursorCreatedAt ?? this.nextCursorCreatedAt),
      nextCursorId: clearCursor ? null : (nextCursorId ?? this.nextCursorId),
      isLoadingInitial: isLoadingInitial ?? this.isLoadingInitial,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      claimingDisputeIds: claimingDisputeIds ?? this.claimingDisputeIds,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
      actionErrorMessage: clearActionError
          ? null
          : (actionErrorMessage ?? this.actionErrorMessage),
      actionErrorCode: clearActionError
          ? null
          : (actionErrorCode ?? this.actionErrorCode),
      actionSuccessMessage: clearActionSuccess
          ? null
          : (actionSuccessMessage ?? this.actionSuccessMessage),
    );
  }
}

@immutable
class ModerationDetailState {
  const ModerationDetailState({
    this.activeDisputeId,
    this.detail,
    this.isLoading = false,
    this.isRefreshing = false,
    this.isClaiming = false,
    this.isResolving = false,
    this.errorMessage,
    this.errorCode,
    this.actionErrorMessage,
    this.actionErrorCode,
    this.actionSuccessMessage,
  });

  final String? activeDisputeId;
  final ModeratorDisputeDetail? detail;
  final bool isLoading;
  final bool isRefreshing;
  final bool isClaiming;
  final bool isResolving;
  final String? errorMessage;
  final String? errorCode;
  final String? actionErrorMessage;
  final String? actionErrorCode;
  final String? actionSuccessMessage;

  bool get isMutating => isClaiming || isResolving;

  bool get isAccessDenied =>
      errorCode == 'dispute_access_denied' ||
      errorCode == 'forbidden_moderator_only' ||
      errorCode == 'mfa_required' ||
      errorCode == 'account_suspended' ||
      actionErrorCode == 'dispute_access_denied' ||
      actionErrorCode == 'forbidden_moderator_only' ||
      actionErrorCode == 'mfa_required' ||
      actionErrorCode == 'account_suspended';

  bool get isSessionExpired =>
      errorCode == 'session_expired' ||
      errorCode == 'unauthorized' ||
      actionErrorCode == 'session_expired' ||
      actionErrorCode == 'unauthorized';

  ModerationDetailState copyWith({
    String? activeDisputeId,
    ModeratorDisputeDetail? detail,
    bool clearDetail = false,
    bool? isLoading,
    bool? isRefreshing,
    bool? isClaiming,
    bool? isResolving,
    String? errorMessage,
    String? errorCode,
    bool clearError = false,
    String? actionErrorMessage,
    String? actionErrorCode,
    bool clearActionError = false,
    String? actionSuccessMessage,
    bool clearActionSuccess = false,
  }) {
    return ModerationDetailState(
      activeDisputeId: activeDisputeId ?? this.activeDisputeId,
      detail: clearDetail ? null : (detail ?? this.detail),
      isLoading: isLoading ?? this.isLoading,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      isClaiming: isClaiming ?? this.isClaiming,
      isResolving: isResolving ?? this.isResolving,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
      actionErrorMessage: clearActionError
          ? null
          : (actionErrorMessage ?? this.actionErrorMessage),
      actionErrorCode: clearActionError
          ? null
          : (actionErrorCode ?? this.actionErrorCode),
      actionSuccessMessage: clearActionSuccess
          ? null
          : (actionSuccessMessage ?? this.actionSuccessMessage),
    );
  }
}
