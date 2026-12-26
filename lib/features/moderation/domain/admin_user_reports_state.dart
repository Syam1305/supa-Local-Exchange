import 'package:flutter/foundation.dart';

import 'admin_user_report_detail.dart';
import 'admin_user_report_messages.dart';
import 'admin_user_report_queue.dart';

@immutable
class AdminUserReportsQueueState {
  const AdminUserReportsQueueState({
    this.items = const <AdminUserReportQueueItem>[],
    this.statusFilter = AdminUserReportStatusFilter.active,
    this.categoryFilter = AdminUserReportCategoryFilter.all,
    this.sortOrder = AdminUserReportSortOrder.priorityDesc,
    this.hasMore = false,
    this.nextCursor,
    this.isLoadingInitial = false,
    this.isLoadingMore = false,
    this.isRefreshing = false,
    this.hasLoaded = false,
    this.startingReviewReportIds = const <String>{},
    this.errorMessage,
    this.errorCode,
    this.actionErrorMessage,
    this.actionErrorCode,
    this.actionSuccessMessage,
  });

  final List<AdminUserReportQueueItem> items;
  final AdminUserReportStatusFilter statusFilter;
  final AdminUserReportCategoryFilter categoryFilter;
  final AdminUserReportSortOrder sortOrder;
  final bool hasMore;
  final AdminUserReportQueueCursor? nextCursor;
  final bool isLoadingInitial;
  final bool isLoadingMore;
  final bool isRefreshing;
  final bool hasLoaded;
  final Set<String> startingReviewReportIds;
  final String? errorMessage;
  final String? errorCode;
  final String? actionErrorMessage;
  final String? actionErrorCode;
  final String? actionSuccessMessage;

  bool get isBusy =>
      isLoadingInitial ||
      isLoadingMore ||
      isRefreshing ||
      startingReviewReportIds.isNotEmpty;

  bool isStartingReview(String reportId) =>
      startingReviewReportIds.contains(reportId);

  bool get isReportAccessDenied =>
      errorCode == 'report_access_denied' ||
      actionErrorCode == 'report_access_denied';

  bool get isCapabilityAccessDenied =>
      errorCode == 'forbidden_admin_only' ||
      errorCode == 'forbidden_moderator_only' ||
      errorCode == 'mfa_required' ||
      errorCode == 'account_suspended' ||
      actionErrorCode == 'forbidden_admin_only' ||
      actionErrorCode == 'forbidden_moderator_only' ||
      actionErrorCode == 'mfa_required' ||
      actionErrorCode == 'account_suspended';

  bool get isAccessDenied => isCapabilityAccessDenied || isReportAccessDenied;

  bool get isSessionExpired =>
      errorCode == 'session_expired' ||
      errorCode == 'unauthorized' ||
      actionErrorCode == 'session_expired' ||
      actionErrorCode == 'unauthorized';

  AdminUserReportsQueueState copyWith({
    List<AdminUserReportQueueItem>? items,
    AdminUserReportStatusFilter? statusFilter,
    AdminUserReportCategoryFilter? categoryFilter,
    AdminUserReportSortOrder? sortOrder,
    bool? hasMore,
    AdminUserReportQueueCursor? nextCursor,
    bool clearCursor = false,
    bool? isLoadingInitial,
    bool? isLoadingMore,
    bool? isRefreshing,
    bool? hasLoaded,
    Set<String>? startingReviewReportIds,
    String? errorMessage,
    String? errorCode,
    bool clearError = false,
    String? actionErrorMessage,
    String? actionErrorCode,
    bool clearActionError = false,
    String? actionSuccessMessage,
    bool clearActionSuccess = false,
  }) {
    return AdminUserReportsQueueState(
      items: items ?? this.items,
      statusFilter: statusFilter ?? this.statusFilter,
      categoryFilter: categoryFilter ?? this.categoryFilter,
      sortOrder: sortOrder ?? this.sortOrder,
      hasMore: hasMore ?? this.hasMore,
      nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
      isLoadingInitial: isLoadingInitial ?? this.isLoadingInitial,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      startingReviewReportIds:
          startingReviewReportIds ?? this.startingReviewReportIds,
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
class AdminUserReportDetailState {
  const AdminUserReportDetailState({
    this.activeReportId,
    this.detail,
    this.messagesPage,
    this.messages = const <AdminUserReportMessage>[],
    this.isLoading = false,
    this.isRefreshing = false,
    this.isLoadingMessages = false,
    this.isLoadingMoreMessages = false,
    this.isStartingReview = false,
    this.isResolving = false,
    this.errorMessage,
    this.errorCode,
    this.messagesErrorMessage,
    this.messagesErrorCode,
    this.actionErrorMessage,
    this.actionErrorCode,
    this.actionSuccessMessage,
    this.lastNotificationEnqueued,
  });

  final String? activeReportId;
  final AdminUserReportDetail? detail;
  final AdminUserReportMessagesPage? messagesPage;
  final List<AdminUserReportMessage> messages;
  final bool isLoading;
  final bool isRefreshing;
  final bool isLoadingMessages;
  final bool isLoadingMoreMessages;
  final bool isStartingReview;
  final bool isResolving;
  final String? errorMessage;
  final String? errorCode;
  final String? messagesErrorMessage;
  final String? messagesErrorCode;
  final String? actionErrorMessage;
  final String? actionErrorCode;
  final String? actionSuccessMessage;
  final bool? lastNotificationEnqueued;

  bool get isMutating => isStartingReview || isResolving;

  bool get isReportAccessDenied =>
      errorCode == 'report_access_denied' ||
      messagesErrorCode == 'report_access_denied' ||
      actionErrorCode == 'report_access_denied';

  bool get isCapabilityAccessDenied =>
      errorCode == 'forbidden_admin_only' ||
      errorCode == 'forbidden_moderator_only' ||
      errorCode == 'mfa_required' ||
      errorCode == 'account_suspended' ||
      messagesErrorCode == 'forbidden_admin_only' ||
      messagesErrorCode == 'mfa_required' ||
      messagesErrorCode == 'account_suspended' ||
      actionErrorCode == 'forbidden_admin_only' ||
      actionErrorCode == 'forbidden_moderator_only' ||
      actionErrorCode == 'mfa_required' ||
      actionErrorCode == 'account_suspended';

  bool get isAccessDenied => isCapabilityAccessDenied || isReportAccessDenied;

  bool get isSessionExpired =>
      errorCode == 'session_expired' ||
      errorCode == 'unauthorized' ||
      messagesErrorCode == 'session_expired' ||
      messagesErrorCode == 'unauthorized' ||
      actionErrorCode == 'session_expired' ||
      actionErrorCode == 'unauthorized';

  AdminUserReportDetailState copyWith({
    String? activeReportId,
    AdminUserReportDetail? detail,
    bool clearDetail = false,
    AdminUserReportMessagesPage? messagesPage,
    bool clearMessagesPage = false,
    List<AdminUserReportMessage>? messages,
    bool? isLoading,
    bool? isRefreshing,
    bool? isLoadingMessages,
    bool? isLoadingMoreMessages,
    bool? isStartingReview,
    bool? isResolving,
    String? errorMessage,
    String? errorCode,
    bool clearError = false,
    String? messagesErrorMessage,
    String? messagesErrorCode,
    bool clearMessagesError = false,
    String? actionErrorMessage,
    String? actionErrorCode,
    bool clearActionError = false,
    String? actionSuccessMessage,
    bool clearActionSuccess = false,
    bool? lastNotificationEnqueued,
    bool clearNotificationEnqueued = false,
  }) {
    return AdminUserReportDetailState(
      activeReportId: activeReportId ?? this.activeReportId,
      detail: clearDetail ? null : (detail ?? this.detail),
      messagesPage: clearMessagesPage
          ? null
          : (messagesPage ?? this.messagesPage),
      messages: messages ?? this.messages,
      isLoading: isLoading ?? this.isLoading,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      isLoadingMessages: isLoadingMessages ?? this.isLoadingMessages,
      isLoadingMoreMessages:
          isLoadingMoreMessages ?? this.isLoadingMoreMessages,
      isStartingReview: isStartingReview ?? this.isStartingReview,
      isResolving: isResolving ?? this.isResolving,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
      messagesErrorMessage: clearMessagesError
          ? null
          : (messagesErrorMessage ?? this.messagesErrorMessage),
      messagesErrorCode: clearMessagesError
          ? null
          : (messagesErrorCode ?? this.messagesErrorCode),
      actionErrorMessage: clearActionError
          ? null
          : (actionErrorMessage ?? this.actionErrorMessage),
      actionErrorCode: clearActionError
          ? null
          : (actionErrorCode ?? this.actionErrorCode),
      actionSuccessMessage: clearActionSuccess
          ? null
          : (actionSuccessMessage ?? this.actionSuccessMessage),
      lastNotificationEnqueued: clearNotificationEnqueued
          ? null
          : (lastNotificationEnqueued ?? this.lastNotificationEnqueued),
    );
  }
}
