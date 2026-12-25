import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/idempotency_key_manager.dart';
import '../../auth/domain/auth_state.dart';
import '../../auth/presentation/auth_provider.dart';
import '../../chat/presentation/chat_provider.dart';
import '../../discovery/presentation/discovery_provider.dart';
import '../../identity/domain/identity_state.dart';
import '../../identity/presentation/identity_provider.dart';
import '../../matching/presentation/matches_provider.dart';
import '../data/trust_repository.dart';
import '../domain/blocked_user.dart';
import '../domain/trust_state.dart';
import '../domain/user_report.dart';

/// Coordinates the signed-in user's outbound blocked-users list and block/unblock
/// actions. Never exposes or infers whether another user blocked the caller.
class BlockedUsersNotifier extends Notifier<BlockedUsersState> {
  final IdempotencyKeyManager _idempotency = IdempotencyKeyManager();
  int _generation = 0;
  bool _disposed = false;
  Future<void>? _inFlightFetch;

  @override
  BlockedUsersState build() {
    _disposed = false;
    _idempotency.reset();
    _inFlightFetch = null;
    ref.onDispose(() {
      _disposed = true;
      _generation++;
      _inFlightFetch = null;
      _idempotency.reset();
    });

    final authSnapshot = ref.watch(
      authProvider.select((s) => (s.status, s.session?.user.id)),
    );
    final identitySnapshot = ref.watch(
      identityProvider.select(
        (s) => (
          s.status,
          s.identity?.platformUserId,
          s.identity?.profileCompleted ?? false,
        ),
      ),
    );

    final isReady =
        authSnapshot.$1 == AppAuthStatus.authenticated &&
        authSnapshot.$2 != null &&
        identitySnapshot.$1 == IdentityProvisioningStatus.ready &&
        identitySnapshot.$2 != null &&
        identitySnapshot.$3;

    if (!isReady) {
      _generation++;
      return const BlockedUsersState.initial();
    }

    final gen = ++_generation;
    Future<void>.microtask(() => _ensureLoaded(expectedGen: gen));
    return const BlockedUsersState(isLoading: true);
  }

  bool _isSessionReady() {
    final auth = ref.read(authProvider);
    final identity = ref.read(identityProvider);
    return auth.status == AppAuthStatus.authenticated &&
        auth.session?.user.id != null &&
        identity.status == IdentityProvisioningStatus.ready &&
        identity.identity?.platformUserId != null &&
        (identity.identity?.profileCompleted ?? false);
  }

  Future<void> _ensureLoaded({required int expectedGen}) async {
    if (_disposed || _generation != expectedGen) return;
    if (_inFlightFetch != null) {
      await _inFlightFetch;
      return;
    }
    final future = _load(expectedGen: expectedGen);
    _inFlightFetch = future;
    try {
      await future;
    } finally {
      if (identical(_inFlightFetch, future)) {
        _inFlightFetch = null;
      }
    }
  }

  Future<void> _load({required int expectedGen}) async {
    if (_disposed || _generation != expectedGen) return;
    final repo = ref.read(trustRepositoryProvider);
    try {
      final list = await repo.fetchBlockedUsers();
      if (_disposed || _generation != expectedGen) return;
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        hasLoaded: true,
        blockedUsers: List<BlockedUser>.unmodifiable(list),
        clearError: true,
      );
    } on AppException catch (err) {
      if (_disposed || _generation != expectedGen) return;
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        hasLoaded: true,
        errorMessage: err.message,
      );
    } catch (err) {
      if (_disposed || _generation != expectedGen) return;
      AppLogger.error('BlockedUsersNotifier', 'Load blocked users error', err);
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        hasLoaded: true,
        errorMessage: 'Could not load blocked users right now.',
      );
    }
  }

  Future<void> refresh() async {
    if (!_isSessionReady()) return;
    if (_inFlightFetch != null) {
      await _inFlightFetch;
      return;
    }
    final gen = ++_generation;
    state = state.copyWith(
      isRefreshing: state.hasLoaded,
      isLoading: !state.hasLoaded,
      clearError: true,
    );
    await _ensureLoaded(expectedGen: gen);
  }

  Future<BlockCounterpartyResult?> blockCounterparty({
    required String counterpartyPublicId,
    String? reason,
    String? idempotencyKey,
  }) async {
    if (state.isSubmitting) return null;
    if (!_isSessionReady()) {
      state = state.copyWith(
        actionErrorMessage: 'Please sign in with an active profile first.',
      );
      return null;
    }

    final normalizedId = TrustValidator.normalizePublicId(counterpartyPublicId);
    final authUserId = ref.read(authProvider).authUserId ?? '';
    final normalizedReason = TrustValidator.normalizeReason(reason) ?? '';
    final scope = 'block_counterparty:$normalizedId';
    final effectiveKey = _idempotency.resolveKey(
      scope: scope,
      signature: '$authUserId|$normalizedId|$normalizedReason',
      explicitKey: idempotencyKey,
    );

    state = state.copyWith(isSubmitting: true, clearActionError: true);
    try {
      final repo = ref.read(trustRepositoryProvider);
      final result = await repo.blockCounterparty(
        counterpartyPublicId: normalizedId,
        reason: reason,
        idempotencyKey: effectiveKey,
      );
      if (idempotencyKey == null) {
        _idempotency.completeSuccess(scope);
      }
      if (_disposed) return null;

      final updated = <BlockedUser>[
        result.toBlockedUser(),
        for (final existing in state.blockedUsers)
          if (existing.blockedPublicId != result.blockedPublicId) existing,
      ];
      state = state.copyWith(
        isSubmitting: false,
        hasLoaded: true,
        blockedUsers: List<BlockedUser>.unmodifiable(updated),
        clearActionError: true,
      );
      await _refreshAfterTrustMutation();
      _syncDependentFeatures();
      return result;
    } on AppException catch (err) {
      if (idempotencyKey == null) {
        _idempotency.handleFailure(scope, err);
      }
      if (_disposed) return null;
      state = state.copyWith(
        isSubmitting: false,
        actionErrorMessage: err.message,
      );
      return null;
    } catch (err) {
      if (_disposed) return null;
      AppLogger.error(
        'BlockedUsersNotifier',
        'Unexpected block counterparty error',
        err,
      );
      state = state.copyWith(
        isSubmitting: false,
        actionErrorMessage: 'Could not block user right now.',
      );
      return null;
    }
  }

  Future<UnblockCounterpartyResult?> unblockCounterparty({
    required String counterpartyPublicId,
  }) async {
    if (state.isSubmitting) return null;
    if (!_isSessionReady()) {
      state = state.copyWith(
        actionErrorMessage: 'Please sign in with an active profile first.',
      );
      return null;
    }

    final normalizedId = TrustValidator.normalizePublicId(counterpartyPublicId);
    state = state.copyWith(isSubmitting: true, clearActionError: true);
    try {
      final repo = ref.read(trustRepositoryProvider);
      final result = await repo.unblockCounterparty(
        counterpartyPublicId: normalizedId,
      );
      if (_disposed) return null;

      final remaining = state.blockedUsers
          .where((u) => u.blockedPublicId != result.counterpartyPublicId)
          .toList(growable: false);
      state = state.copyWith(
        isSubmitting: false,
        hasLoaded: true,
        blockedUsers: List<BlockedUser>.unmodifiable(remaining),
        clearActionError: true,
      );
      await _refreshAfterTrustMutation();
      _syncDependentFeatures();
      return result;
    } on AppException catch (err) {
      if (_disposed) return null;
      state = state.copyWith(
        isSubmitting: false,
        actionErrorMessage: err.message,
      );
      return null;
    } catch (err) {
      if (_disposed) return null;
      AppLogger.error(
        'BlockedUsersNotifier',
        'Unexpected unblock counterparty error',
        err,
      );
      state = state.copyWith(
        isSubmitting: false,
        actionErrorMessage: 'Could not unblock user right now.',
      );
      return null;
    }
  }

  Future<void> _refreshAfterTrustMutation() async {
    if (_disposed || !_isSessionReady()) return;
    final gen = ++_generation;
    await _ensureLoaded(expectedGen: gen);
  }

  void _syncDependentFeatures() {
    if (_disposed) return;
    if (ref.read(discoveryProvider).hasLoaded) {
      unawaited(ref.read(discoveryProvider.notifier).search());
    }
    if (ref.read(matchesProvider).hasLoaded) {
      unawaited(ref.read(matchesProvider.notifier).refresh());
    }
    if (ref.read(conversationsProvider).hasLoaded) {
      unawaited(ref.read(conversationsProvider.notifier).refresh());
    }
    if (ref.read(chatThreadProvider).activeConversationId != null) {
      unawaited(ref.read(chatThreadProvider.notifier).refresh());
    }
  }

  void clearActionError() {
    if (state.actionErrorMessage != null) {
      state = state.copyWith(clearActionError: true);
    }
  }
}

final blockedUsersProvider =
    NotifierProvider<BlockedUsersNotifier, BlockedUsersState>(
      BlockedUsersNotifier.new,
    );

/// Coordinates the signed-in user's own submitted safety reports.
class SubmittedReportsNotifier extends Notifier<SubmittedReportsState> {
  int _generation = 0;
  bool _disposed = false;
  Future<void>? _inFlightFetch;

  @override
  SubmittedReportsState build() {
    _disposed = false;
    _inFlightFetch = null;
    ref.onDispose(() {
      _disposed = true;
      _generation++;
      _inFlightFetch = null;
    });

    final authSnapshot = ref.watch(
      authProvider.select((s) => (s.status, s.session?.user.id)),
    );
    final identitySnapshot = ref.watch(
      identityProvider.select(
        (s) => (
          s.status,
          s.identity?.platformUserId,
          s.identity?.profileCompleted ?? false,
        ),
      ),
    );

    final isReady =
        authSnapshot.$1 == AppAuthStatus.authenticated &&
        authSnapshot.$2 != null &&
        identitySnapshot.$1 == IdentityProvisioningStatus.ready &&
        identitySnapshot.$2 != null &&
        identitySnapshot.$3;

    if (!isReady) {
      _generation++;
      return const SubmittedReportsState.initial();
    }

    final gen = ++_generation;
    Future<void>.microtask(() => _ensureLoaded(expectedGen: gen));
    return const SubmittedReportsState(isLoading: true);
  }

  bool _isSessionReady() {
    final auth = ref.read(authProvider);
    final identity = ref.read(identityProvider);
    return auth.status == AppAuthStatus.authenticated &&
        auth.session?.user.id != null &&
        identity.status == IdentityProvisioningStatus.ready &&
        identity.identity?.platformUserId != null &&
        (identity.identity?.profileCompleted ?? false);
  }

  Future<void> _ensureLoaded({required int expectedGen}) async {
    if (_disposed || _generation != expectedGen) return;
    if (_inFlightFetch != null) {
      await _inFlightFetch;
      return;
    }
    final future = _load(expectedGen: expectedGen);
    _inFlightFetch = future;
    try {
      await future;
    } finally {
      if (identical(_inFlightFetch, future)) {
        _inFlightFetch = null;
      }
    }
  }

  Future<void> _load({required int expectedGen}) async {
    if (_disposed || _generation != expectedGen) return;
    final repo = ref.read(trustRepositoryProvider);
    try {
      final list = await repo.fetchMySubmittedReports();
      if (_disposed || _generation != expectedGen) return;
      state = state.copyWith(
        isLoading: false,
        hasLoaded: true,
        reports: List<SubmittedReportSummary>.unmodifiable(list),
        clearError: true,
      );
    } on AppException catch (err) {
      if (_disposed || _generation != expectedGen) return;
      state = state.copyWith(
        isLoading: false,
        hasLoaded: true,
        errorMessage: err.message,
      );
    } catch (err) {
      if (_disposed || _generation != expectedGen) return;
      AppLogger.error(
        'SubmittedReportsNotifier',
        'Load submitted reports error',
        err,
      );
      state = state.copyWith(
        isLoading: false,
        hasLoaded: true,
        errorMessage: 'Could not load submitted reports right now.',
      );
    }
  }

  Future<void> refresh() async {
    if (!_isSessionReady()) return;
    if (_inFlightFetch != null) {
      await _inFlightFetch;
      return;
    }
    final gen = ++_generation;
    state = state.copyWith(isLoading: !state.hasLoaded, clearError: true);
    await _ensureLoaded(expectedGen: gen);
  }
}

final submittedReportsProvider =
    NotifierProvider<SubmittedReportsNotifier, SubmittedReportsState>(
      SubmittedReportsNotifier.new,
    );

/// Coordinates report submission with concurrent double-tap protection.
class ReportSubmissionNotifier extends Notifier<ReportSubmissionState> {
  bool _disposed = false;
  int _generation = 0;

  @override
  ReportSubmissionState build() {
    _disposed = false;
    final gen = ++_generation;
    ref.onDispose(() {
      _disposed = true;
      if (_generation == gen) {
        _generation++;
      }
    });

    final authStatus = ref.watch(authProvider.select((s) => s.status));
    final identityReady = ref.watch(
      identityProvider.select(
        (s) =>
            s.status == IdentityProvisioningStatus.ready &&
            (s.identity?.profileCompleted ?? false),
      ),
    );
    if (authStatus != AppAuthStatus.authenticated || !identityReady) {
      return const ReportSubmissionState.initial();
    }
    return const ReportSubmissionState.initial();
  }

  Future<SubmittedReportSummary?> submitReport({
    required String reportedPublicId,
    required ReportCategory category,
    required String description,
    String? allocationId,
    String? conversationId,
  }) async {
    if (state.isSubmitting) return null;

    final auth = ref.read(authProvider);
    final identity = ref.read(identityProvider);
    if (auth.status != AppAuthStatus.authenticated ||
        auth.session?.user.id == null ||
        identity.status != IdentityProvisioningStatus.ready ||
        !(identity.identity?.profileCompleted ?? false)) {
      state = state.copyWith(
        errorMessage: 'Please sign in with an active profile first.',
      );
      return null;
    }

    final expectedGen = _generation;
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearLastSubmitted: true,
    );

    try {
      final repo = ref.read(trustRepositoryProvider);
      final report = await repo.submitCounterpartyReport(
        reportedPublicId: reportedPublicId,
        category: category,
        description: description,
        allocationId: allocationId,
        conversationId: conversationId,
      );
      if (_disposed || _generation != expectedGen) return null;
      state = state.copyWith(
        isSubmitting: false,
        lastSubmitted: report,
        clearError: true,
      );
      if (ref.read(submittedReportsProvider).hasLoaded) {
        unawaited(ref.read(submittedReportsProvider.notifier).refresh());
      }
      return report;
    } on AppException catch (err) {
      if (_disposed || _generation != expectedGen) return null;
      state = state.copyWith(isSubmitting: false, errorMessage: err.message);
      return null;
    } catch (err) {
      if (_disposed || _generation != expectedGen) return null;
      AppLogger.error(
        'ReportSubmissionNotifier',
        'Unexpected report submission error',
        err,
      );
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Could not submit report right now.',
      );
      return null;
    }
  }

  void clear() {
    // Preserve in-flight submission state so reopening or rebuilding the sheet
    // cannot unlock duplicate submissions or discard the pending result.
    if (state.isSubmitting) return;
    state = const ReportSubmissionState.initial();
  }
}

final reportSubmissionProvider =
    NotifierProvider<ReportSubmissionNotifier, ReportSubmissionState>(
      ReportSubmissionNotifier.new,
    );
