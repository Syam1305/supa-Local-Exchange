import 'package:flutter/foundation.dart';

import 'blocked_user.dart';
import 'user_report.dart';

@immutable
class BlockedUsersState {
  const BlockedUsersState({
    this.isLoading = false,
    this.isRefreshing = false,
    this.isSubmitting = false,
    this.hasLoaded = false,
    this.blockedUsers = const <BlockedUser>[],
    this.errorMessage,
    this.actionErrorMessage,
  });

  const BlockedUsersState.initial()
    : isLoading = false,
      isRefreshing = false,
      isSubmitting = false,
      hasLoaded = false,
      blockedUsers = const <BlockedUser>[],
      errorMessage = null,
      actionErrorMessage = null;

  final bool isLoading;
  final bool isRefreshing;
  final bool isSubmitting;
  final bool hasLoaded;
  final List<BlockedUser> blockedUsers;
  final String? errorMessage;
  final String? actionErrorMessage;

  bool isPublicIdBlocked(String publicId) {
    final normalized = TrustValidator.normalizePublicId(publicId);
    return blockedUsers.any((u) => u.blockedPublicId == normalized);
  }

  BlockedUsersState copyWith({
    bool? isLoading,
    bool? isRefreshing,
    bool? isSubmitting,
    bool? hasLoaded,
    List<BlockedUser>? blockedUsers,
    String? errorMessage,
    bool clearError = false,
    String? actionErrorMessage,
    bool clearActionError = false,
  }) {
    return BlockedUsersState(
      isLoading: isLoading ?? this.isLoading,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      blockedUsers: blockedUsers ?? this.blockedUsers,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      actionErrorMessage: clearActionError
          ? null
          : (actionErrorMessage ?? this.actionErrorMessage),
    );
  }
}

@immutable
class SubmittedReportsState {
  const SubmittedReportsState({
    this.isLoading = false,
    this.hasLoaded = false,
    this.reports = const <SubmittedReportSummary>[],
    this.errorMessage,
  });

  const SubmittedReportsState.initial()
    : isLoading = false,
      hasLoaded = false,
      reports = const <SubmittedReportSummary>[],
      errorMessage = null;

  final bool isLoading;
  final bool hasLoaded;
  final List<SubmittedReportSummary> reports;
  final String? errorMessage;

  SubmittedReportsState copyWith({
    bool? isLoading,
    bool? hasLoaded,
    List<SubmittedReportSummary>? reports,
    String? errorMessage,
    bool clearError = false,
  }) {
    return SubmittedReportsState(
      isLoading: isLoading ?? this.isLoading,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      reports: reports ?? this.reports,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

@immutable
class ReportSubmissionState {
  const ReportSubmissionState({
    this.isSubmitting = false,
    this.lastSubmitted,
    this.errorMessage,
  });

  const ReportSubmissionState.initial()
    : isSubmitting = false,
      lastSubmitted = null,
      errorMessage = null;

  final bool isSubmitting;
  final SubmittedReportSummary? lastSubmitted;
  final String? errorMessage;

  ReportSubmissionState copyWith({
    bool? isSubmitting,
    SubmittedReportSummary? lastSubmitted,
    bool clearLastSubmitted = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return ReportSubmissionState(
      isSubmitting: isSubmitting ?? this.isSubmitting,
      lastSubmitted: clearLastSubmitted
          ? null
          : (lastSubmitted ?? this.lastSubmitted),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}
