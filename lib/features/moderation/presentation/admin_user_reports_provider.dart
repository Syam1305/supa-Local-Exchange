import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/idempotency_key_manager.dart';
import '../../auth/presentation/auth_provider.dart';
import '../data/admin_user_reports_repository.dart';
import '../domain/admin_user_report_action.dart';
import '../domain/admin_user_report_messages.dart';
import '../domain/admin_user_report_queue.dart';
import '../domain/admin_user_reports_state.dart';
import 'moderation_provider.dart';

/// Admin-only keyset-paginated user-report triage queue controller backed by
/// `public.get_admin_user_reports_queue(...)` and `public.start_user_report_review(...)`.
class AdminUserReportsQueueNotifier
    extends Notifier<AdminUserReportsQueueState> {
  static const int defaultPageSize = 25;

  final IdempotencyKeyManager _idempotency = IdempotencyKeyManager();
  int _generation = 0;
  bool _disposed = false;
  String? _lastAuthUserId;
  ({
    String? errorCode,
    String? errorMessage,
    String? actionErrorCode,
    String? actionErrorMessage,
  })?
  _revocationSnapshot;

  @override
  AdminUserReportsQueueState build() {
    _disposed = false;
    _idempotency.reset();
    ref.onDispose(() {
      _disposed = true;
      _generation++;
      _idempotency.reset();
    });

    final isAdminAuthorized = ref.watch(
      moderationCapabilityProvider.select((s) => s.capabilities.isAdmin),
    );
    final authUserId = ref.watch(
      authProvider.select((s) => s.session?.user.id),
    );

    if (authUserId == null ||
        authUserId.isEmpty ||
        authUserId != _lastAuthUserId) {
      _lastAuthUserId = authUserId;
      _revocationSnapshot = null;
      _generation++;
      if (!isAdminAuthorized || authUserId == null || authUserId.isEmpty) {
        return const AdminUserReportsQueueState();
      }
    }

    if (!isAdminAuthorized) {
      _generation++;
      final snap = _revocationSnapshot;
      if (snap != null) {
        return AdminUserReportsQueueState(
          items: const <AdminUserReportQueueItem>[],
          errorCode: snap.errorCode,
          errorMessage: snap.errorMessage,
          actionErrorCode: snap.actionErrorCode,
          actionErrorMessage: snap.actionErrorMessage,
        );
      }
      return const AdminUserReportsQueueState();
    }

    _revocationSnapshot = null;
    final gen = ++_generation;
    Future<void>.microtask(
      () => _fetchPage(
        statusFilter: AdminUserReportStatusFilter.active,
        categoryFilter: AdminUserReportCategoryFilter.all,
        sortOrder: AdminUserReportSortOrder.priorityDesc,
        append: false,
        expectedGen: gen,
      ),
    );
    return const AdminUserReportsQueueState(isLoadingInitial: true);
  }

  Future<void> refresh() async {
    if (!ref.read(moderationCapabilityProvider).capabilities.isAdmin) return;
    if (state.isLoadingInitial || state.isLoadingMore) return;
    final gen = ++_generation;
    state = state.copyWith(isRefreshing: true, clearError: true);
    await _fetchPage(
      statusFilter: state.statusFilter,
      categoryFilter: state.categoryFilter,
      sortOrder: state.sortOrder,
      append: false,
      expectedGen: gen,
    );
  }

  Future<void> setStatusFilter(AdminUserReportStatusFilter filter) async {
    if (!ref.read(moderationCapabilityProvider).capabilities.isAdmin) return;
    if (filter == state.statusFilter &&
        state.hasLoaded &&
        state.errorMessage == null) {
      return;
    }
    final gen = ++_generation;
    state = AdminUserReportsQueueState(
      statusFilter: filter,
      categoryFilter: state.categoryFilter,
      sortOrder: state.sortOrder,
      isLoadingInitial: true,
    );
    await _fetchPage(
      statusFilter: filter,
      categoryFilter: state.categoryFilter,
      sortOrder: state.sortOrder,
      append: false,
      expectedGen: gen,
    );
  }

  Future<void> setCategoryFilter(AdminUserReportCategoryFilter filter) async {
    if (!ref.read(moderationCapabilityProvider).capabilities.isAdmin) return;
    if (filter == state.categoryFilter &&
        state.hasLoaded &&
        state.errorMessage == null) {
      return;
    }
    final gen = ++_generation;
    state = AdminUserReportsQueueState(
      statusFilter: state.statusFilter,
      categoryFilter: filter,
      sortOrder: state.sortOrder,
      isLoadingInitial: true,
    );
    await _fetchPage(
      statusFilter: state.statusFilter,
      categoryFilter: filter,
      sortOrder: state.sortOrder,
      append: false,
      expectedGen: gen,
    );
  }

  Future<void> setSortOrder(AdminUserReportSortOrder sortOrder) async {
    if (!ref.read(moderationCapabilityProvider).capabilities.isAdmin) return;
    if (sortOrder == state.sortOrder &&
        state.hasLoaded &&
        state.errorMessage == null) {
      return;
    }
    final gen = ++_generation;
    state = AdminUserReportsQueueState(
      statusFilter: state.statusFilter,
      categoryFilter: state.categoryFilter,
      sortOrder: sortOrder,
      isLoadingInitial: true,
    );
    await _fetchPage(
      statusFilter: state.statusFilter,
      categoryFilter: state.categoryFilter,
      sortOrder: sortOrder,
      append: false,
      expectedGen: gen,
    );
  }

  Future<void> loadNextPage() async {
    if (!ref.read(moderationCapabilityProvider).capabilities.isAdmin) return;
    if (state.isBusy || !state.hasMore || state.nextCursor == null) return;
    final gen = ++_generation;
    state = state.copyWith(isLoadingMore: true, clearError: true);
    await _fetchPage(
      statusFilter: state.statusFilter,
      categoryFilter: state.categoryFilter,
      sortOrder: state.sortOrder,
      append: true,
      cursor: state.nextCursor,
      expectedGen: gen,
    );
  }

  void clearActionFeedback() {
    if (_disposed) return;
    if (state.actionErrorMessage != null ||
        state.actionSuccessMessage != null) {
      state = state.copyWith(clearActionError: true, clearActionSuccess: true);
    }
  }

  Future<AdminStartReportReviewResult?> startReview(String reportId) async {
    final normalizedId = reportId.trim();
    if (normalizedId.isEmpty) return null;

    if (!ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
      state = state.copyWith(
        actionErrorMessage:
            'Active administrator AAL2 authorization is required to start report review.',
        actionErrorCode: 'forbidden_admin_only',
        clearActionSuccess: true,
      );
      return null;
    }

    if (state.isStartingReview(normalizedId)) return null;

    final gen = _generation;
    state = state.copyWith(
      startingReviewReportIds: <String>{
        ...state.startingReviewReportIds,
        normalizedId,
      },
      clearActionError: true,
      clearActionSuccess: true,
    );

    final repo = ref.read(adminUserReportsRepositoryProvider);
    try {
      final result = await _runWithReportIdempotency(
        manager: _idempotency,
        scope: 'start_review:$normalizedId',
        signature: normalizedId,
        action: (key) =>
            repo.startReportReview(reportId: normalizedId, idempotencyKey: key),
      );
      if (_disposed) return null;

      final remaining = _withoutStartingReviewId(normalizedId);
      if (!ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        state = state.copyWith(startingReviewReportIds: remaining);
        return null;
      }

      if (_generation != gen) {
        state = state.copyWith(
          startingReviewReportIds: remaining,
          actionSuccessMessage: 'Report review started.',
          clearActionError: true,
        );
        await refresh();
        final detailState = ref.read(adminUserReportDetailProvider);
        if (detailState.activeReportId == normalizedId) {
          await ref
              .read(adminUserReportDetailProvider.notifier)
              .loadReport(normalizedId, isRefresh: true);
        }
        return result;
      }

      state = state.copyWith(
        startingReviewReportIds: remaining,
        actionSuccessMessage: 'Report review started.',
        clearActionError: true,
      );

      final refreshGen = ++_generation;
      await _fetchPage(
        statusFilter: state.statusFilter,
        categoryFilter: state.categoryFilter,
        sortOrder: state.sortOrder,
        append: false,
        expectedGen: refreshGen,
      );

      final detailState = ref.read(adminUserReportDetailProvider);
      if (detailState.activeReportId == normalizedId) {
        await ref
            .read(adminUserReportDetailProvider.notifier)
            .loadReport(normalizedId, isRefresh: true);
      }

      return result;
    } on AppException catch (err) {
      if (_disposed) return null;
      final remaining = _withoutStartingReviewId(normalizedId);
      final isRevocation = _isAdminRevocationCode(err.code);
      if (isRevocation) {
        _revocationSnapshot = (
          errorCode: null,
          errorMessage: null,
          actionErrorCode: err.code,
          actionErrorMessage: err.message,
        );
        state = state.copyWith(
          items: const <AdminUserReportQueueItem>[],
          clearCursor: true,
          hasMore: false,
          startingReviewReportIds: remaining,
          actionErrorMessage: err.message,
          actionErrorCode: err.code,
          clearActionSuccess: true,
        );
        ref
            .read(moderationCapabilityProvider.notifier)
            .invalidateOnAuthorizationFailure(
              errorCode: err.code,
              errorMessage: err.message,
            );
        return null;
      }

      if (_generation != gen ||
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        state = state.copyWith(startingReviewReportIds: remaining);
        return null;
      }

      state = state.copyWith(
        startingReviewReportIds: remaining,
        actionErrorMessage: err.message,
        actionErrorCode: err.code,
        clearActionSuccess: true,
      );
      if (_isStaleReportConflict(err.code)) {
        final refreshGen = ++_generation;
        await _fetchPage(
          statusFilter: state.statusFilter,
          categoryFilter: state.categoryFilter,
          sortOrder: state.sortOrder,
          append: false,
          expectedGen: refreshGen,
        );
      }
      return null;
    } catch (err) {
      if (_disposed) return null;
      final remaining = _withoutStartingReviewId(normalizedId);
      AppLogger.error(
        'AdminUserReportsQueueNotifier',
        'Start report review failed (type: ${err.runtimeType}).',
      );
      if (_generation != gen ||
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        state = state.copyWith(startingReviewReportIds: remaining);
        return null;
      }
      state = state.copyWith(
        startingReviewReportIds: remaining,
        actionErrorMessage: 'Could not start review right now.',
        actionErrorCode: 'unexpected',
        clearActionSuccess: true,
      );
      return null;
    }
  }

  Set<String> _withoutStartingReviewId(String reportId) {
    if (!state.startingReviewReportIds.contains(reportId)) {
      return state.startingReviewReportIds;
    }
    final remaining = Set<String>.from(state.startingReviewReportIds)
      ..remove(reportId);
    return Set<String>.unmodifiable(remaining);
  }

  Future<void> _fetchPage({
    required AdminUserReportStatusFilter statusFilter,
    required AdminUserReportCategoryFilter categoryFilter,
    required AdminUserReportSortOrder sortOrder,
    required bool append,
    AdminUserReportQueueCursor? cursor,
    required int expectedGen,
  }) async {
    final repo = ref.read(adminUserReportsRepositoryProvider);
    try {
      final page = await repo.fetchReportsQueue(
        statusFilter: statusFilter,
        categoryFilter: categoryFilter,
        sortOrder: sortOrder,
        limit: defaultPageSize,
        cursor: cursor,
      );
      if (_disposed ||
          _generation != expectedGen ||
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return;
      }

      final merged = append
          ? _mergeUniqueItems(state.items, page.items)
          : page.items;

      state = state.copyWith(
        items: List<AdminUserReportQueueItem>.unmodifiable(merged),
        statusFilter: page.statusFilter,
        categoryFilter: page.categoryFilter,
        sortOrder: page.sortOrder,
        hasMore: page.hasMore,
        nextCursor: page.nextCursor,
        clearCursor: !page.hasMore,
        isLoadingInitial: false,
        isLoadingMore: false,
        isRefreshing: false,
        hasLoaded: true,
        clearError: true,
      );
    } on AppException catch (err) {
      if (_disposed || _generation != expectedGen) return;
      final isRevocation = _isAdminRevocationCode(err.code);
      if (!isRevocation &&
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return;
      }
      if (isRevocation) {
        _revocationSnapshot = (
          errorCode: err.code,
          errorMessage: err.message,
          actionErrorCode: null,
          actionErrorMessage: null,
        );
      }
      state = state.copyWith(
        items: isRevocation ? const <AdminUserReportQueueItem>[] : state.items,
        hasMore: isRevocation ? false : state.hasMore,
        clearCursor: isRevocation,
        isLoadingInitial: false,
        isLoadingMore: false,
        isRefreshing: false,
        hasLoaded: true,
        errorMessage: err.message,
        errorCode: err.code,
      );
      if (isRevocation) {
        ref
            .read(moderationCapabilityProvider.notifier)
            .invalidateOnAuthorizationFailure(
              errorCode: err.code,
              errorMessage: err.message,
            );
      }
    } catch (err) {
      if (_disposed ||
          _generation != expectedGen ||
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return;
      }
      AppLogger.error(
        'AdminUserReportsQueueNotifier',
        'Fetch reports queue failed (type: ${err.runtimeType}).',
      );
      state = state.copyWith(
        isLoadingInitial: false,
        isLoadingMore: false,
        isRefreshing: false,
        hasLoaded: true,
        errorMessage: 'Could not load user reports queue right now.',
        errorCode: 'unexpected',
      );
    }
  }

  List<AdminUserReportQueueItem> _mergeUniqueItems(
    List<AdminUserReportQueueItem> existing,
    List<AdminUserReportQueueItem> incoming,
  ) {
    final seen = <String>{for (final item in existing) item.id};
    final result = List<AdminUserReportQueueItem>.from(existing);
    for (final item in incoming) {
      if (seen.add(item.id)) {
        result.add(item);
      }
    }
    return result;
  }
}

final adminUserReportsQueueProvider =
    NotifierProvider<AdminUserReportsQueueNotifier, AdminUserReportsQueueState>(
      AdminUserReportsQueueNotifier.new,
    );

/// Admin-only detail, scoped message inspection, review start, and resolution
/// controller backed by CLS-02 Part 2 RPCs.
class AdminUserReportDetailNotifier
    extends Notifier<AdminUserReportDetailState> {
  static const int defaultMessagesPageSize = 50;

  final IdempotencyKeyManager _idempotency = IdempotencyKeyManager();
  int _generation = 0;
  int _messagesGeneration = 0;
  bool _disposed = false;
  String? _lastAuthUserId;
  ({
    String? reportId,
    String? errorCode,
    String? errorMessage,
    String? actionErrorCode,
    String? actionErrorMessage,
  })?
  _revocationSnapshot;

  @override
  AdminUserReportDetailState build() {
    _disposed = false;
    _idempotency.reset();
    ref.onDispose(() {
      _disposed = true;
      _generation++;
      _messagesGeneration++;
      _idempotency.reset();
    });

    final isAdminAuthorized = ref.watch(
      moderationCapabilityProvider.select((s) => s.capabilities.isAdmin),
    );
    final authUserId = ref.watch(
      authProvider.select((s) => s.session?.user.id),
    );

    if (authUserId == null ||
        authUserId.isEmpty ||
        authUserId != _lastAuthUserId) {
      _lastAuthUserId = authUserId;
      _revocationSnapshot = null;
      _generation++;
      _messagesGeneration++;
      return const AdminUserReportDetailState();
    }

    if (!isAdminAuthorized) {
      _generation++;
      _messagesGeneration++;
      final snap = _revocationSnapshot;
      if (snap != null) {
        return AdminUserReportDetailState(
          activeReportId: snap.reportId,
          detail: null,
          messagesPage: null,
          messages: const <AdminUserReportMessage>[],
          errorCode: snap.errorCode,
          errorMessage: snap.errorMessage,
          actionErrorCode: snap.actionErrorCode,
          actionErrorMessage: snap.actionErrorMessage,
        );
      }
      return const AdminUserReportDetailState();
    }

    _revocationSnapshot = null;
    return const AdminUserReportDetailState();
  }

  void clearActionFeedback() {
    if (_disposed) return;
    if (state.actionErrorMessage != null ||
        state.actionSuccessMessage != null ||
        state.lastNotificationEnqueued != null) {
      state = state.copyWith(
        clearActionError: true,
        clearActionSuccess: true,
        clearNotificationEnqueued: true,
      );
    }
  }

  Future<void> loadReport(
    String reportId, {
    bool isRefresh = false,
    bool preserveActionState = false,
  }) async {
    final normalizedId = reportId.trim();
    if (normalizedId.isEmpty) {
      state = const AdminUserReportDetailState(
        errorMessage: 'Invalid report reference.',
        errorCode: 'invalid_report',
      );
      return;
    }
    if (!ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
      state = AdminUserReportDetailState(
        activeReportId: normalizedId,
        errorMessage: 'Active administrator AAL2 authorization is required.',
        errorCode: 'forbidden_admin_only',
      );
      return;
    }

    final gen = ++_generation;
    final msgGen = ++_messagesGeneration;
    final sameReport = state.activeReportId == normalizedId;
    final existingSuccess = preserveActionState
        ? state.actionSuccessMessage
        : null;
    final existingNotif = preserveActionState
        ? state.lastNotificationEnqueued
        : null;

    state = AdminUserReportDetailState(
      activeReportId: normalizedId,
      detail: (isRefresh && sameReport) ? state.detail : null,
      messagesPage: (isRefresh && sameReport) ? state.messagesPage : null,
      messages: (isRefresh && sameReport)
          ? state.messages
          : const <AdminUserReportMessage>[],
      isLoading: !(isRefresh && sameReport),
      isRefreshing: isRefresh && sameReport,
      actionSuccessMessage: existingSuccess,
      lastNotificationEnqueued: existingNotif,
    );

    final repo = ref.read(adminUserReportsRepositoryProvider);
    try {
      final detail = await repo.fetchReportDetail(normalizedId);
      if (_disposed ||
          _generation != gen ||
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return;
      }

      final hasConv = detail.hasVerifiedConversation;
      state = AdminUserReportDetailState(
        activeReportId: normalizedId,
        detail: detail,
        messagesPage: hasConv && isRefresh && sameReport
            ? state.messagesPage
            : null,
        messages: hasConv && isRefresh && sameReport
            ? state.messages
            : const <AdminUserReportMessage>[],
        isLoadingMessages: hasConv,
        actionSuccessMessage: existingSuccess,
        lastNotificationEnqueued: existingNotif,
      );

      if (hasConv) {
        await _fetchMessagesPage(
          reportId: normalizedId,
          appendOlder: false,
          expectedDetailGen: gen,
          expectedMessagesGen: msgGen,
        );
      }
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return;
      final isRevocation = _isAdminRevocationCode(err.code);
      if (!isRevocation &&
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return;
      }
      if (isRevocation) {
        _revocationSnapshot = (
          reportId: normalizedId,
          errorCode: err.code,
          errorMessage: err.message,
          actionErrorCode: null,
          actionErrorMessage: null,
        );
      }
      state = AdminUserReportDetailState(
        activeReportId: normalizedId,
        detail: err is AuthFailureException
            ? null
            : ((isRefresh && sameReport) ? state.detail : null),
        messagesPage: err is AuthFailureException
            ? null
            : ((isRefresh && sameReport) ? state.messagesPage : null),
        messages: err is AuthFailureException
            ? const <AdminUserReportMessage>[]
            : ((isRefresh && sameReport)
                  ? state.messages
                  : const <AdminUserReportMessage>[]),
        errorMessage: err.message,
        errorCode: err.code,
        actionSuccessMessage: existingSuccess,
        lastNotificationEnqueued: existingNotif,
      );
      if (isRevocation) {
        ref
            .read(moderationCapabilityProvider.notifier)
            .invalidateOnAuthorizationFailure(
              errorCode: err.code,
              errorMessage: err.message,
            );
      }
    } catch (err) {
      if (_disposed ||
          _generation != gen ||
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return;
      }
      AppLogger.error(
        'AdminUserReportDetailNotifier',
        'Load report detail failed (type: ${err.runtimeType}).',
      );
      state = AdminUserReportDetailState(
        activeReportId: normalizedId,
        detail: (isRefresh && sameReport) ? state.detail : null,
        messagesPage: (isRefresh && sameReport) ? state.messagesPage : null,
        messages: (isRefresh && sameReport)
            ? state.messages
            : const <AdminUserReportMessage>[],
        errorMessage: 'Could not load report details right now.',
        errorCode: 'unexpected',
        actionSuccessMessage: existingSuccess,
        lastNotificationEnqueued: existingNotif,
      );
    }
  }

  Future<void> reloadMessages() async {
    final reportId = state.activeReportId;
    final detail = state.detail;
    if (reportId == null || detail == null || !detail.hasVerifiedConversation) {
      return;
    }
    if (!ref.read(moderationCapabilityProvider).capabilities.isAdmin) return;
    if (state.isLoadingMessages || state.isLoadingMoreMessages) return;

    final detailGen = _generation;
    final msgGen = ++_messagesGeneration;
    state = state.copyWith(isLoadingMessages: true, clearMessagesError: true);
    await _fetchMessagesPage(
      reportId: reportId,
      appendOlder: false,
      expectedDetailGen: detailGen,
      expectedMessagesGen: msgGen,
    );
  }

  Future<void> loadOlderMessages() async {
    final reportId = state.activeReportId;
    final page = state.messagesPage;
    if (reportId == null || page == null || !page.hasMore) return;
    if (page.nextBeforeCreatedAt == null || page.nextBeforeId == null) return;
    if (!ref.read(moderationCapabilityProvider).capabilities.isAdmin) return;
    if (state.isLoadingMessages || state.isLoadingMoreMessages) return;

    final detailGen = _generation;
    final msgGen = ++_messagesGeneration;
    state = state.copyWith(
      isLoadingMoreMessages: true,
      clearMessagesError: true,
    );
    await _fetchMessagesPage(
      reportId: reportId,
      appendOlder: true,
      beforeCreatedAt: page.nextBeforeCreatedAt,
      beforeId: page.nextBeforeId,
      expectedDetailGen: detailGen,
      expectedMessagesGen: msgGen,
    );
  }

  Future<void> _fetchMessagesPage({
    required String reportId,
    required bool appendOlder,
    DateTime? beforeCreatedAt,
    String? beforeId,
    required int expectedDetailGen,
    required int expectedMessagesGen,
  }) async {
    final repo = ref.read(adminUserReportsRepositoryProvider);
    try {
      final page = await repo.fetchReportMessages(
        reportId: reportId,
        limit: defaultMessagesPageSize,
        beforeCreatedAt: beforeCreatedAt,
        beforeId: beforeId,
      );
      if (_disposed ||
          _generation != expectedDetailGen ||
          _messagesGeneration != expectedMessagesGen ||
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return;
      }

      if (!page.hasConversation) {
        state = state.copyWith(
          messagesPage: page,
          messages: const <AdminUserReportMessage>[],
          isLoadingMessages: false,
          isLoadingMoreMessages: false,
          clearMessagesError: true,
        );
        return;
      }

      final merged = appendOlder
          ? _mergeUniqueMessages(state.messages, page.messages)
          : page.messages;

      state = state.copyWith(
        messagesPage: page,
        messages: List<AdminUserReportMessage>.unmodifiable(merged),
        isLoadingMessages: false,
        isLoadingMoreMessages: false,
        clearMessagesError: true,
      );
    } on AppException catch (err) {
      if (_disposed ||
          _generation != expectedDetailGen ||
          _messagesGeneration != expectedMessagesGen) {
        return;
      }
      final isRevocation = _isAdminRevocationCode(err.code);
      if (!isRevocation &&
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return;
      }
      if (isRevocation) {
        _revocationSnapshot = (
          reportId: reportId,
          errorCode: err.code,
          errorMessage: err.message,
          actionErrorCode: null,
          actionErrorMessage: null,
        );
      }
      state = state.copyWith(
        clearDetail: err is AuthFailureException,
        clearMessagesPage: err is AuthFailureException,
        messages: err is AuthFailureException
            ? const <AdminUserReportMessage>[]
            : state.messages,
        isLoadingMessages: false,
        isLoadingMoreMessages: false,
        messagesErrorMessage: err.message,
        messagesErrorCode: err.code,
      );
      if (isRevocation) {
        ref
            .read(moderationCapabilityProvider.notifier)
            .invalidateOnAuthorizationFailure(
              errorCode: err.code,
              errorMessage: err.message,
            );
      }
    } catch (err) {
      if (_disposed ||
          _generation != expectedDetailGen ||
          _messagesGeneration != expectedMessagesGen ||
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return;
      }
      AppLogger.error(
        'AdminUserReportDetailNotifier',
        'Load scoped messages failed (type: ${err.runtimeType}).',
      );
      state = state.copyWith(
        isLoadingMessages: false,
        isLoadingMoreMessages: false,
        messagesErrorMessage: 'Could not load scoped messages right now.',
        messagesErrorCode: 'unexpected',
      );
    }
  }

  Future<bool> startReview(String reportId) async {
    final normalizedId = reportId.trim();
    if (normalizedId.isEmpty || state.isMutating) return false;

    if (!ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
      state = state.copyWith(
        actionErrorMessage:
            'Active administrator AAL2 authorization is required to start report review.',
        actionErrorCode: 'forbidden_admin_only',
        clearActionSuccess: true,
      );
      return false;
    }

    final gen = ++_generation;
    state = state.copyWith(
      activeReportId: normalizedId,
      isStartingReview: true,
      clearActionError: true,
      clearActionSuccess: true,
    );

    final repo = ref.read(adminUserReportsRepositoryProvider);
    try {
      await _runWithReportIdempotency(
        manager: _idempotency,
        scope: 'start_review:$normalizedId',
        signature: normalizedId,
        action: (key) =>
            repo.startReportReview(reportId: normalizedId, idempotencyKey: key),
      );
      if (_disposed ||
          _generation != gen ||
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return false;
      }

      state = state.copyWith(
        isStartingReview: false,
        actionSuccessMessage: 'Report moved to under review.',
        clearError: true,
        clearActionError: true,
      );

      await ref.read(adminUserReportsQueueProvider.notifier).refresh();
      await loadReport(
        normalizedId,
        isRefresh: true,
        preserveActionState: true,
      );
      return true;
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return false;
      final isRevocation = _isAdminRevocationCode(err.code);
      if (!isRevocation &&
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return false;
      }
      if (isRevocation) {
        _revocationSnapshot = (
          reportId: normalizedId,
          errorCode: null,
          errorMessage: null,
          actionErrorCode: err.code,
          actionErrorMessage: err.message,
        );
      }
      state = state.copyWith(
        isStartingReview: false,
        clearDetail:
            err is AuthFailureException || err.code == 'report_access_denied',
        clearMessagesPage:
            err is AuthFailureException || err.code == 'report_access_denied',
        messages:
            err is AuthFailureException || err.code == 'report_access_denied'
            ? const <AdminUserReportMessage>[]
            : state.messages,
        actionErrorMessage: err.message,
        actionErrorCode: err.code,
        clearActionSuccess: true,
      );
      if (isRevocation) {
        ref
            .read(moderationCapabilityProvider.notifier)
            .invalidateOnAuthorizationFailure(
              errorCode: err.code,
              errorMessage: err.message,
            );
        return false;
      }
      if (_isStaleReportConflict(err.code)) {
        await ref.read(adminUserReportsQueueProvider.notifier).refresh();
        if (err is! AuthFailureException) {
          final existingMsg = err.message;
          final existingCode = err.code;
          await loadReport(normalizedId, isRefresh: true);
          if (!_disposed) {
            state = state.copyWith(
              actionErrorMessage: existingMsg,
              actionErrorCode: existingCode,
            );
          }
        }
      }
      return false;
    } catch (err) {
      if (_disposed ||
          _generation != gen ||
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return false;
      }
      AppLogger.error(
        'AdminUserReportDetailNotifier',
        'Start review error (type: ${err.runtimeType}).',
      );
      state = state.copyWith(
        isStartingReview: false,
        actionErrorMessage: 'Could not start review right now.',
        actionErrorCode: 'unexpected',
        clearActionSuccess: true,
      );
      return false;
    }
  }

  Future<bool> resolveReport({
    required String reportId,
    required AdminUserReportOutcome outcome,
    required String resolutionNotes,
  }) async {
    final normalizedId = reportId.trim();
    if (normalizedId.isEmpty || state.isMutating) return false;

    if (!ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
      state = state.copyWith(
        actionErrorMessage:
            'Active administrator AAL2 authorization is required to resolve user reports.',
        actionErrorCode: 'forbidden_admin_only',
        clearActionSuccess: true,
      );
      return false;
    }

    final notesError = AdminUserReportResolveValidator.validateNotes(
      resolutionNotes,
    );
    if (notesError != null) {
      state = state.copyWith(
        actionErrorMessage: notesError,
        actionErrorCode: 'invalid_resolution_notes',
        clearActionSuccess: true,
      );
      return false;
    }

    final loadedDetail = state.detail;
    if (loadedDetail == null || loadedDetail.report.id != normalizedId) {
      state = state.copyWith(
        actionErrorMessage: 'Reload report details before resolving.',
        actionErrorCode: 'report_not_loaded',
        clearActionSuccess: true,
      );
      return false;
    }

    if (!loadedDetail.report.status.isActive) {
      state = state.copyWith(
        actionErrorMessage:
            'This report is already resolved and cannot be modified again.',
        actionErrorCode: 'report_already_resolved',
        clearActionSuccess: true,
      );
      return false;
    }

    final normalizedNotes = AdminUserReportResolveValidator.normalizeNotes(
      resolutionNotes,
    );
    final gen = ++_generation;
    state = state.copyWith(
      activeReportId: normalizedId,
      isResolving: true,
      clearActionError: true,
      clearActionSuccess: true,
      clearNotificationEnqueued: true,
    );

    final repo = ref.read(adminUserReportsRepositoryProvider);
    try {
      final result = await _runWithReportIdempotency(
        manager: _idempotency,
        scope: 'resolve:$normalizedId',
        signature: '$normalizedId|${outcome.dbValue}|$normalizedNotes',
        action: (key) => repo.resolveReport(
          reportId: normalizedId,
          outcome: outcome,
          resolutionNotes: normalizedNotes,
          idempotencyKey: key,
        ),
      );
      if (_disposed ||
          _generation != gen ||
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return false;
      }

      final successMessage = result.notificationEnqueued
          ? 'Report finalized as ${outcome.label}. Generic resolution update queued in notification outbox.'
          : 'Report finalized as ${outcome.label}. Notification outbox enqueue failed cleanly and can be retried; resolution remains committed.';

      state = state.copyWith(
        isResolving: false,
        actionSuccessMessage: successMessage,
        lastNotificationEnqueued: result.notificationEnqueued,
        clearError: true,
        clearActionError: true,
      );

      await ref.read(adminUserReportsQueueProvider.notifier).refresh();
      await loadReport(
        normalizedId,
        isRefresh: true,
        preserveActionState: true,
      );
      return true;
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return false;
      final isRevocation = _isAdminRevocationCode(err.code);
      if (!isRevocation &&
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return false;
      }
      if (isRevocation) {
        _revocationSnapshot = (
          reportId: normalizedId,
          errorCode: null,
          errorMessage: null,
          actionErrorCode: err.code,
          actionErrorMessage: err.message,
        );
      }
      state = state.copyWith(
        isResolving: false,
        clearDetail:
            err is AuthFailureException || err.code == 'report_access_denied',
        clearMessagesPage:
            err is AuthFailureException || err.code == 'report_access_denied',
        messages:
            err is AuthFailureException || err.code == 'report_access_denied'
            ? const <AdminUserReportMessage>[]
            : state.messages,
        actionErrorMessage: err.message,
        actionErrorCode: err.code,
        clearActionSuccess: true,
      );
      if (isRevocation) {
        ref
            .read(moderationCapabilityProvider.notifier)
            .invalidateOnAuthorizationFailure(
              errorCode: err.code,
              errorMessage: err.message,
            );
        return false;
      }
      if (_isStaleReportConflict(err.code)) {
        await ref.read(adminUserReportsQueueProvider.notifier).refresh();
        if (err is! AuthFailureException) {
          final existingMsg = err.message;
          final existingCode = err.code;
          await loadReport(normalizedId, isRefresh: true);
          if (!_disposed) {
            state = state.copyWith(
              actionErrorMessage: existingMsg,
              actionErrorCode: existingCode,
            );
          }
        }
      }
      return false;
    } catch (err) {
      if (_disposed ||
          _generation != gen ||
          !ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        return false;
      }
      AppLogger.error(
        'AdminUserReportDetailNotifier',
        'Resolve report error (type: ${err.runtimeType}).',
      );
      state = state.copyWith(
        isResolving: false,
        actionErrorMessage: 'Could not resolve this user report right now.',
        actionErrorCode: 'unexpected',
        clearActionSuccess: true,
      );
      return false;
    }
  }

  List<AdminUserReportMessage> _mergeUniqueMessages(
    List<AdminUserReportMessage> existing,
    List<AdminUserReportMessage> olderIncoming,
  ) {
    final seen = <String>{for (final msg in existing) msg.id};
    final result = List<AdminUserReportMessage>.from(existing);
    for (final msg in olderIncoming) {
      if (seen.add(msg.id)) {
        result.add(msg);
      }
    }
    return result;
  }
}

final adminUserReportDetailProvider =
    NotifierProvider<AdminUserReportDetailNotifier, AdminUserReportDetailState>(
      AdminUserReportDetailNotifier.new,
    );

Future<T> _runWithReportIdempotency<T>({
  required IdempotencyKeyManager manager,
  required String scope,
  required String signature,
  required Future<T> Function(String idempotencyKey) action,
}) async {
  final key = manager.resolveKey(scope: scope, signature: signature);
  try {
    final result = await action(key);
    manager.completeSuccess(scope);
    return result;
  } catch (err) {
    manager.handleFailure(scope, err);
    rethrow;
  }
}

bool _isAdminRevocationCode(String? code) {
  return code == 'forbidden_admin_only' ||
      code == 'forbidden_moderator_only' ||
      code == 'mfa_required' ||
      code == 'account_suspended' ||
      code == 'unauthorized' ||
      code == 'session_expired';
}

bool _isStaleReportConflict(String? code) {
  return code == 'report_already_in_review' ||
      code == 'report_already_resolved' ||
      code == 'concurrent_report_modification';
}
