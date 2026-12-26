import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/idempotency_key_manager.dart';
import '../../auth/domain/auth_state.dart';
import '../../auth/presentation/auth_provider.dart';
import '../../identity/domain/identity_state.dart';
import '../../identity/presentation/identity_provider.dart';
import '../../matching/domain/exchange_dispute.dart';
import '../data/moderation_repository.dart';
import '../domain/moderation_capability.dart';
import '../domain/moderation_state.dart';
import '../domain/moderator_dispute_action.dart';
import '../domain/moderator_dispute_queue.dart';

/// Server-derived moderation capability state.
///
/// Always fails closed whenever unauthenticated, loading, inactive, missing
/// `aal2`, or encountering a capability check error.
class ModerationCapabilityNotifier extends Notifier<ModerationCapabilityState> {
  int _generation = 0;
  bool _disposed = false;

  @override
  ModerationCapabilityState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _generation++;
    });

    final authSnapshot = ref.watch(
      authProvider.select(
        (s) => (
          s.status,
          s.session?.user.id,
          s.session?.accessToken,
          s.session?.expiresAt,
        ),
      ),
    );
    final identityStatus = ref.watch(identityProvider.select((s) => s.status));

    final authStatus = authSnapshot.$1;
    final authUserId = authSnapshot.$2;

    if (authStatus != AppAuthStatus.authenticated ||
        authUserId == null ||
        authUserId.isEmpty) {
      _generation++;
      return const ModerationCapabilityState.unauthenticated();
    }

    if (identityStatus != IdentityProvisioningStatus.ready) {
      _generation++;
      return const ModerationCapabilityState.loading();
    }

    final gen = ++_generation;
    Future<void>.microtask(
      () => _loadCapabilities(
        expectedAuthUserId: authUserId,
        expectedGeneration: gen,
      ),
    );
    return const ModerationCapabilityState.loading();
  }

  bool _isStillValid({
    required String expectedAuthUserId,
    required int expectedGeneration,
  }) {
    if (_disposed || _generation != expectedGeneration) return false;
    final auth = ref.read(authProvider);
    return auth.isAuthenticated && auth.session?.user.id == expectedAuthUserId;
  }

  Future<void> _loadCapabilities({
    required String expectedAuthUserId,
    required int expectedGeneration,
  }) async {
    if (!_isStillValid(
      expectedAuthUserId: expectedAuthUserId,
      expectedGeneration: expectedGeneration,
    )) {
      return;
    }

    final repo = ref.read(moderationRepositoryProvider);
    try {
      final caps = await repo.fetchMyCapabilities();
      var hasTotp = false;
      if (caps.requiresMfaStepUp) {
        hasTotp = await repo.hasVerifiedTotpFactor();
      }
      if (!_isStillValid(
        expectedAuthUserId: expectedAuthUserId,
        expectedGeneration: expectedGeneration,
      )) {
        return;
      }
      state = ModerationCapabilityState.ready(
        caps,
        mfaHasEnrolledTotp: hasTotp,
      );
    } on AppException catch (err) {
      if (!_isStillValid(
        expectedAuthUserId: expectedAuthUserId,
        expectedGeneration: expectedGeneration,
      )) {
        return;
      }
      AppLogger.warning(
        'ModerationCapabilityNotifier',
        'Moderation capability check failed (${err.code ?? 'error'}).',
      );
      state = ModerationCapabilityState.error(
        errorMessage: err.message,
        errorCode: err.code,
      );
    } catch (err) {
      if (!_isStillValid(
        expectedAuthUserId: expectedAuthUserId,
        expectedGeneration: expectedGeneration,
      )) {
        return;
      }
      AppLogger.error(
        'ModerationCapabilityNotifier',
        'Unexpected capability failure',
        err,
      );
      state = const ModerationCapabilityState.error(
        errorMessage: 'Unable to verify moderation access right now.',
        errorCode: 'unexpected',
      );
    }
  }

  Future<void> refresh() async {
    final auth = ref.read(authProvider);
    final identity = ref.read(identityProvider);
    if (!auth.isAuthenticated ||
        auth.session?.user.id == null ||
        identity.status != IdentityProvisioningStatus.ready) {
      return;
    }
    final gen = ++_generation;
    state = const ModerationCapabilityState.loading();
    await _loadCapabilities(
      expectedAuthUserId: auth.session!.user.id,
      expectedGeneration: gen,
    );
  }

  Future<bool> verifyTotpCode(String code) async {
    if (state.isVerifyingMfa) return false;
    final auth = ref.read(authProvider);
    final authUserId = auth.session?.user.id;
    if (!auth.isAuthenticated || authUserId == null) return false;

    state = state.copyWith(isVerifyingMfa: true, clearError: true);
    final repo = ref.read(moderationRepositoryProvider);
    try {
      await repo.verifyTotpMfaCode(code);
      if (_disposed) return false;
      final gen = ++_generation;
      await _loadCapabilities(
        expectedAuthUserId: authUserId,
        expectedGeneration: gen,
      );
      return !_disposed && state.canAccessModeration;
    } on AppException catch (err) {
      if (_disposed) return false;
      state = state.copyWith(
        isVerifyingMfa: false,
        errorMessage: err.message,
        errorCode: err.code,
      );
      return false;
    } catch (err) {
      if (_disposed) return false;
      AppLogger.error(
        'ModerationCapabilityNotifier',
        'Unexpected MFA challenge error',
        err,
      );
      state = state.copyWith(
        isVerifyingMfa: false,
        errorMessage: 'Could not verify MFA code right now.',
        errorCode: 'mfa_unexpected',
      );
      return false;
    }
  }

  /// Synchronously clears cached moderator capabilities whenever a privileged
  /// RPC returns an authorization, suspension, MFA-required, or session error.
  void invalidateOnAuthorizationFailure({
    required String? errorCode,
    String? errorMessage,
  }) {
    if (_disposed || !_isCapabilityRevocationCode(errorCode)) return;
    _generation++;
    state = ModerationCapabilityState.error(
      errorMessage:
          errorMessage ??
          'Moderator access could not be verified. Please recheck access.',
      errorCode: errorCode,
    );
  }
}

final moderationCapabilityProvider =
    NotifierProvider<ModerationCapabilityNotifier, ModerationCapabilityState>(
      ModerationCapabilityNotifier.new,
    );

/// Bridges authentication, identity readiness, and moderation capability changes
/// for `GoRouter.refreshListenable`.
class ModerationRouterListenable extends ChangeNotifier {
  ModerationRouterListenable(Ref ref) {
    _identityListenable = ref.read(identityRouterListenableProvider);
    _identityListenable.addListener(_notifyIfActive);
    _identitySub = ref.listen<IdentityRouterListenable>(
      identityRouterListenableProvider,
      (previous, next) {
        if (_disposed) return;
        if (!identical(_identityListenable, next)) {
          _identityListenable.removeListener(_notifyIfActive);
          if (previous != null && !identical(previous, _identityListenable)) {
            previous.removeListener(_notifyIfActive);
          }
          _identityListenable = next;
          _identityListenable.addListener(_notifyIfActive);
          _notifyIfActive();
        }
      },
    );
    _modSub = ref
        .listen<
          (ModerationCapabilityStatus, bool, bool, bool, ModerationAccessReason)
        >(
          moderationCapabilityProvider.select(
            (s) => (
              s.status,
              s.canAccessModeration,
              s.requiresMfaStepUp,
              s.capabilities.isAdmin,
              s.capabilities.reason,
            ),
          ),
          (previous, next) {
            if (!_disposed && previous != next) {
              _notifyIfActive();
            }
          },
        );
  }

  late IdentityRouterListenable _identityListenable;
  late final ProviderSubscription<IdentityRouterListenable> _identitySub;
  late final ProviderSubscription<
    (ModerationCapabilityStatus, bool, bool, bool, ModerationAccessReason)
  >
  _modSub;
  bool _disposed = false;

  void _notifyIfActive() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _identityListenable.removeListener(_notifyIfActive);
    _identitySub.close();
    _modSub.close();
    super.dispose();
  }
}

final moderationRouterListenableProvider = Provider<ModerationRouterListenable>(
  (ref) {
    final listenable = ModerationRouterListenable(ref);
    ref.onDispose(listenable.dispose);
    return listenable;
  },
);

/// Manages keyset-paginated dispute queue loading and filtering using
/// `get_moderator_dispute_queue`.
class ModerationQueueNotifier extends Notifier<ModerationQueueState> {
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
  ModerationQueueState build() {
    _disposed = false;
    _idempotency.reset();
    ref.onDispose(() {
      _disposed = true;
      _generation++;
      _idempotency.reset();
    });

    final authorized = ref.watch(
      moderationCapabilityProvider.select((s) => s.canAccessModeration),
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
      if (!authorized || authUserId == null || authUserId.isEmpty) {
        return const ModerationQueueState();
      }
    }

    if (!authorized) {
      _generation++;
      final snap = _revocationSnapshot;
      if (snap != null) {
        return ModerationQueueState(
          items: const <ModeratorDisputeQueueItem>[],
          filter: ModeratorQueueFilter.active,
          errorCode: snap.errorCode,
          errorMessage: snap.errorMessage,
          actionErrorCode: snap.actionErrorCode,
          actionErrorMessage: snap.actionErrorMessage,
        );
      }
      return const ModerationQueueState();
    }

    _revocationSnapshot = null;
    final gen = ++_generation;
    Future<void>.microtask(
      () => _fetchPage(
        filter: ModeratorQueueFilter.active,
        append: false,
        expectedGen: gen,
      ),
    );
    return const ModerationQueueState(isLoadingInitial: true);
  }

  Future<void> loadInitial() async {
    if (!ref.read(moderationCapabilityProvider).canAccessModeration) return;
    if (state.isBusy) return;
    final gen = ++_generation;
    state = state.copyWith(isLoadingInitial: true, clearError: true);
    await _fetchPage(filter: state.filter, append: false, expectedGen: gen);
  }

  Future<void> refresh() async {
    if (!ref.read(moderationCapabilityProvider).canAccessModeration) return;
    if (state.isLoadingInitial || state.isLoadingMore) return;
    final gen = ++_generation;
    state = state.copyWith(isRefreshing: true, clearError: true);
    await _fetchPage(filter: state.filter, append: false, expectedGen: gen);
  }

  Future<void> setFilter(ModeratorQueueFilter filter) async {
    if (!ref.read(moderationCapabilityProvider).canAccessModeration) return;
    if (filter == state.filter &&
        state.hasLoaded &&
        state.errorMessage == null) {
      return;
    }
    final gen = ++_generation;
    state = ModerationQueueState(filter: filter, isLoadingInitial: true);
    await _fetchPage(filter: filter, append: false, expectedGen: gen);
  }

  void clearActionFeedback() {
    if (_disposed) return;
    if (state.actionErrorMessage != null ||
        state.actionSuccessMessage != null) {
      state = state.copyWith(clearActionError: true, clearActionSuccess: true);
    }
  }

  Future<ModeratorClaimResult?> claimDispute(String disputeId) async {
    final normalizedId = disputeId.trim();
    if (normalizedId.isEmpty) return null;

    final caps = ref.read(moderationCapabilityProvider);
    if (!caps.canAccessModeration || !caps.capabilities.canClaimDisputes) {
      state = state.copyWith(
        actionErrorMessage:
            'Active AAL2 moderator authorization is required to claim disputes.',
        actionErrorCode: 'forbidden_moderator_only',
        clearActionSuccess: true,
      );
      return null;
    }

    if (state.isClaimingDispute(normalizedId)) return null;

    final gen = _generation;
    state = state.copyWith(
      claimingDisputeIds: <String>{...state.claimingDisputeIds, normalizedId},
      clearActionError: true,
      clearActionSuccess: true,
    );

    final repo = ref.read(moderationRepositoryProvider);
    try {
      final result = await _runWithIdempotency(
        manager: _idempotency,
        scope: 'claim:$normalizedId',
        signature: normalizedId,
        action: (key) =>
            repo.claimDispute(disputeId: normalizedId, idempotencyKey: key),
      );
      if (_disposed || _generation != gen) return null;

      final remainingClaiming = Set<String>.from(state.claimingDisputeIds)
        ..remove(normalizedId);
      state = state.copyWith(
        claimingDisputeIds: Set<String>.unmodifiable(remainingClaiming),
        actionSuccessMessage:
            'Dispute claimed and assigned to your review queue.',
        clearActionError: true,
      );

      final refreshGen = ++_generation;
      await _fetchPage(
        filter: state.filter,
        append: false,
        expectedGen: refreshGen,
      );

      final detailState = ref.read(moderationDetailProvider);
      if (detailState.activeDisputeId == normalizedId) {
        await ref
            .read(moderationDetailProvider.notifier)
            .loadDispute(normalizedId, isRefresh: true);
      }

      return result;
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return null;
      final remainingClaiming = Set<String>.from(state.claimingDisputeIds)
        ..remove(normalizedId);
      final isRevocation = _isCapabilityRevocationCode(err.code);
      if (isRevocation) {
        _revocationSnapshot = (
          errorCode: null,
          errorMessage: null,
          actionErrorCode: err.code,
          actionErrorMessage: err.message,
        );
      }
      state = state.copyWith(
        items: isRevocation ? const <ModeratorDisputeQueueItem>[] : state.items,
        clearCursor: isRevocation,
        hasMore: isRevocation ? false : state.hasMore,
        claimingDisputeIds: Set<String>.unmodifiable(remainingClaiming),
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
        return null;
      }
      if (_isStaleDisputeConflict(err.code)) {
        final refreshGen = ++_generation;
        await _fetchPage(
          filter: state.filter,
          append: false,
          expectedGen: refreshGen,
        );
      }
      return null;
    } catch (err) {
      if (_disposed || _generation != gen) return null;
      AppLogger.error('ModerationQueueNotifier', 'Claim dispute error', err);
      final remainingClaiming = Set<String>.from(state.claimingDisputeIds)
        ..remove(normalizedId);
      state = state.copyWith(
        claimingDisputeIds: Set<String>.unmodifiable(remainingClaiming),
        actionErrorMessage: 'Could not claim this dispute right now.',
        actionErrorCode: 'unexpected',
        clearActionSuccess: true,
      );
      return null;
    }
  }

  Future<void> loadNextPage() async {
    if (!ref.read(moderationCapabilityProvider).canAccessModeration) return;
    if (state.isBusy || !state.hasMore) return;
    if (state.nextCursorCreatedAt == null || state.nextCursorId == null) return;
    final gen = ++_generation;
    state = state.copyWith(isLoadingMore: true, clearError: true);
    await _fetchPage(
      filter: state.filter,
      append: true,
      cursorCreatedAt: state.nextCursorCreatedAt,
      cursorId: state.nextCursorId,
      expectedGen: gen,
    );
  }

  Future<void> _fetchPage({
    required ModeratorQueueFilter filter,
    required bool append,
    DateTime? cursorCreatedAt,
    String? cursorId,
    required int expectedGen,
  }) async {
    final repo = ref.read(moderationRepositoryProvider);
    try {
      final page = await repo.fetchDisputeQueue(
        filter: filter,
        limit: defaultPageSize,
        cursorCreatedAt: cursorCreatedAt,
        cursorId: cursorId,
      );
      if (_disposed || _generation != expectedGen) return;

      final merged = append
          ? _mergeWithoutDuplicates(state.items, page.items)
          : page.items;

      state = state.copyWith(
        items: List<ModeratorDisputeQueueItem>.unmodifiable(merged),
        filter: page.statusFilter,
        hasMore: page.hasMore,
        nextCursorCreatedAt: page.nextCursorCreatedAt,
        nextCursorId: page.nextCursorId,
        clearCursor: !page.hasMore,
        isLoadingInitial: false,
        isLoadingMore: false,
        isRefreshing: false,
        hasLoaded: true,
        clearError: true,
      );
    } on AppException catch (err) {
      if (_disposed || _generation != expectedGen) return;
      final isRevocation = _isCapabilityRevocationCode(err.code);
      if (isRevocation) {
        _revocationSnapshot = (
          errorCode: err.code,
          errorMessage: err.message,
          actionErrorCode: null,
          actionErrorMessage: null,
        );
      }
      state = state.copyWith(
        items: isRevocation ? const <ModeratorDisputeQueueItem>[] : state.items,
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
      if (_disposed || _generation != expectedGen) return;
      AppLogger.error('ModerationQueueNotifier', 'Queue fetch error', err);
      state = state.copyWith(
        isLoadingInitial: false,
        isLoadingMore: false,
        isRefreshing: false,
        hasLoaded: true,
        errorMessage: 'Could not load dispute queue right now.',
        errorCode: 'unexpected',
      );
    }
  }

  List<ModeratorDisputeQueueItem> _mergeWithoutDuplicates(
    List<ModeratorDisputeQueueItem> existing,
    List<ModeratorDisputeQueueItem> incoming,
  ) {
    final seenIds = <String>{for (final item in existing) item.disputeId};
    final result = List<ModeratorDisputeQueueItem>.from(existing);
    for (final item in incoming) {
      if (seenIds.add(item.disputeId)) {
        result.add(item);
      }
    }
    return result;
  }
}

final moderationQueueProvider =
    NotifierProvider<ModerationQueueNotifier, ModerationQueueState>(
      ModerationQueueNotifier.new,
    );

/// Loads, claims, and resolves an individual dispute via M1/M2 moderator RPCs.
class ModerationDetailNotifier extends Notifier<ModerationDetailState> {
  final IdempotencyKeyManager _idempotency = IdempotencyKeyManager();
  int _generation = 0;
  bool _disposed = false;
  String? _lastAuthUserId;
  ({
    String? disputeId,
    String? errorCode,
    String? errorMessage,
    String? actionErrorCode,
    String? actionErrorMessage,
  })?
  _revocationSnapshot;

  @override
  ModerationDetailState build() {
    _disposed = false;
    _idempotency.reset();
    ref.onDispose(() {
      _disposed = true;
      _generation++;
      _idempotency.reset();
    });

    final authorized = ref.watch(
      moderationCapabilityProvider.select((s) => s.canAccessModeration),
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
      return const ModerationDetailState();
    }
    if (!authorized) {
      _generation++;
      final snap = _revocationSnapshot;
      if (snap != null) {
        return ModerationDetailState(
          activeDisputeId: snap.disputeId,
          detail: null,
          errorCode: snap.errorCode,
          errorMessage: snap.errorMessage,
          actionErrorCode: snap.actionErrorCode,
          actionErrorMessage: snap.actionErrorMessage,
        );
      }
      return const ModerationDetailState();
    }
    _revocationSnapshot = null;
    return const ModerationDetailState();
  }

  void clearActionFeedback() {
    if (_disposed) return;
    if (state.actionErrorMessage != null ||
        state.actionSuccessMessage != null) {
      state = state.copyWith(clearActionError: true, clearActionSuccess: true);
    }
  }

  Future<void> loadDispute(
    String disputeId, {
    bool isRefresh = false,
    bool preserveSuccessMessage = false,
  }) async {
    final normalizedId = disputeId.trim();
    if (!ref.read(moderationCapabilityProvider).canAccessModeration) {
      state = ModerationDetailState(
        activeDisputeId: normalizedId,
        errorMessage: 'Active moderator AAL2 authorization is required.',
        errorCode: 'forbidden_moderator_only',
      );
      return;
    }

    final gen = ++_generation;
    final sameDispute = state.activeDisputeId == normalizedId;
    final existingSuccess = preserveSuccessMessage
        ? state.actionSuccessMessage
        : null;
    state = ModerationDetailState(
      activeDisputeId: normalizedId,
      detail: (isRefresh && sameDispute) ? state.detail : null,
      isLoading: !(isRefresh && sameDispute),
      isRefreshing: isRefresh && sameDispute,
      actionSuccessMessage: existingSuccess,
    );

    final repo = ref.read(moderationRepositoryProvider);
    try {
      final detail = await repo.fetchDisputeDetail(normalizedId);
      if (_disposed || _generation != gen) return;
      state = ModerationDetailState(
        activeDisputeId: normalizedId,
        detail: detail,
        actionSuccessMessage: existingSuccess,
      );
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return;
      final isRevocation = _isCapabilityRevocationCode(err.code);
      if (isRevocation) {
        _revocationSnapshot = (
          disputeId: normalizedId,
          errorCode: err.code,
          errorMessage: err.message,
          actionErrorCode: null,
          actionErrorMessage: null,
        );
      }
      state = ModerationDetailState(
        activeDisputeId: normalizedId,
        detail: err is AuthFailureException
            ? null
            : ((isRefresh && sameDispute) ? state.detail : null),
        errorMessage: err.message,
        errorCode: err.code,
        actionSuccessMessage: existingSuccess,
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
      if (_disposed || _generation != gen) return;
      AppLogger.error('ModerationDetailNotifier', 'Detail fetch error', err);
      state = ModerationDetailState(
        activeDisputeId: normalizedId,
        detail: (isRefresh && sameDispute) ? state.detail : null,
        errorMessage: 'Could not load dispute details right now.',
        errorCode: 'unexpected',
        actionSuccessMessage: existingSuccess,
      );
    }
  }

  Future<bool> claimDispute(String disputeId) async {
    final normalizedId = disputeId.trim();
    if (normalizedId.isEmpty || state.isMutating) return false;

    final caps = ref.read(moderationCapabilityProvider);
    if (!caps.canAccessModeration || !caps.capabilities.canClaimDisputes) {
      state = state.copyWith(
        actionErrorMessage:
            'Active AAL2 moderator authorization is required to claim disputes.',
        actionErrorCode: 'forbidden_moderator_only',
        clearActionSuccess: true,
      );
      return false;
    }

    final gen = ++_generation;
    state = state.copyWith(
      activeDisputeId: normalizedId,
      isClaiming: true,
      clearActionError: true,
      clearActionSuccess: true,
    );

    final repo = ref.read(moderationRepositoryProvider);
    try {
      await _runWithIdempotency(
        manager: _idempotency,
        scope: 'claim:$normalizedId',
        signature: normalizedId,
        action: (key) =>
            repo.claimDispute(disputeId: normalizedId, idempotencyKey: key),
      );
      if (_disposed || _generation != gen) return false;

      state = state.copyWith(
        isClaiming: false,
        actionSuccessMessage: 'Dispute claimed and assigned to your review.',
        clearError: true,
        clearActionError: true,
      );

      await ref.read(moderationQueueProvider.notifier).refresh();
      await loadDispute(normalizedId, preserveSuccessMessage: true);
      return true;
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return false;
      final isRevocation = _isCapabilityRevocationCode(err.code);
      if (isRevocation) {
        _revocationSnapshot = (
          disputeId: normalizedId,
          errorCode: null,
          errorMessage: null,
          actionErrorCode: err.code,
          actionErrorMessage: err.message,
        );
      }
      state = state.copyWith(
        isClaiming: false,
        clearDetail:
            err is AuthFailureException || err.code == 'dispute_access_denied',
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
      if (_isStaleDisputeConflict(err.code)) {
        await ref.read(moderationQueueProvider.notifier).refresh();
      }
      return false;
    } catch (err) {
      if (_disposed || _generation != gen) return false;
      AppLogger.error('ModerationDetailNotifier', 'Claim dispute error', err);
      state = state.copyWith(
        isClaiming: false,
        actionErrorMessage: 'Could not claim this dispute right now.',
        actionErrorCode: 'unexpected',
        clearActionSuccess: true,
      );
      return false;
    }
  }

  Future<bool> resolveDispute({
    required String disputeId,
    required ModeratorResolutionOutcome outcome,
    required String resolutionSummary,
  }) async {
    final normalizedId = disputeId.trim();
    if (normalizedId.isEmpty || state.isMutating) return false;

    final caps = ref.read(moderationCapabilityProvider);
    if (!caps.canAccessModeration || !caps.capabilities.canResolveDisputes) {
      state = state.copyWith(
        actionErrorMessage:
            'Active AAL2 moderator authorization is required to resolve disputes.',
        actionErrorCode: 'forbidden_moderator_only',
        clearActionSuccess: true,
      );
      return false;
    }

    final summaryError = ModeratorResolutionValidator.validateSummary(
      resolutionSummary,
    );
    if (summaryError != null) {
      state = state.copyWith(
        actionErrorMessage: summaryError,
        actionErrorCode: 'invalid_resolution_summary',
        clearActionSuccess: true,
      );
      return false;
    }

    final loadedDetail = state.detail;
    final identity = ref.read(identityProvider).identity;
    if (loadedDetail == null || loadedDetail.dispute.id != normalizedId) {
      state = state.copyWith(
        actionErrorMessage:
            'Load the assigned dispute details before resolving.',
        actionErrorCode: 'dispute_not_loaded',
        clearActionSuccess: true,
      );
      return false;
    }
    if (loadedDetail.isCallerInvolved(identity?.publicId)) {
      state = state.copyWith(
        actionErrorMessage:
            'You cannot resolve a dispute you opened or participated in.',
        actionErrorCode: 'self_moderation_forbidden',
        clearActionSuccess: true,
      );
      return false;
    }
    if (!loadedDetail.canResolveBy(
      callerPlatformUserId: identity?.platformUserId,
      callerPublicId: identity?.publicId,
    )) {
      state = state.copyWith(
        actionErrorMessage:
            'Only the currently assigned active moderator can resolve this open review.',
        actionErrorCode: 'dispute_not_resolvable',
        clearActionSuccess: true,
      );
      return false;
    }

    final normalizedSummary = ModeratorResolutionValidator.normalizeSummary(
      resolutionSummary,
    );
    final gen = ++_generation;
    state = state.copyWith(
      isResolving: true,
      clearActionError: true,
      clearActionSuccess: true,
    );

    final repo = ref.read(moderationRepositoryProvider);
    try {
      final result = await _runWithIdempotency(
        manager: _idempotency,
        scope: 'resolve:$normalizedId',
        signature: '$normalizedId|${outcome.dbValue}|$normalizedSummary',
        action: (key) => repo.resolveDispute(
          disputeId: normalizedId,
          outcome: outcome,
          resolutionSummary: normalizedSummary,
          idempotencyKey: key,
        ),
      );
      if (_disposed || _generation != gen) return false;

      state = state.copyWith(
        isResolving: false,
        actionSuccessMessage: result.status == DisputeStatus.resolvedCompleted
            ? 'Dispute resolved as Completed.'
            : 'Dispute resolved as Cancelled and reserved capacity released.',
        clearActionError: true,
      );

      await ref.read(moderationQueueProvider.notifier).refresh();
      await loadDispute(
        normalizedId,
        isRefresh: true,
        preserveSuccessMessage: true,
      );
      return true;
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return false;
      final isRevocation = _isCapabilityRevocationCode(err.code);
      if (isRevocation) {
        _revocationSnapshot = (
          disputeId: normalizedId,
          errorCode: null,
          errorMessage: null,
          actionErrorCode: err.code,
          actionErrorMessage: err.message,
        );
      }
      state = state.copyWith(
        isResolving: false,
        clearDetail:
            err is AuthFailureException || err.code == 'dispute_access_denied',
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
      if (_isStaleDisputeConflict(err.code)) {
        await ref.read(moderationQueueProvider.notifier).refresh();
        if (err is! AuthFailureException) {
          final existingMsg = err.message;
          final existingCode = err.code;
          await loadDispute(normalizedId, isRefresh: true);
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
      if (_disposed || _generation != gen) return false;
      AppLogger.error('ModerationDetailNotifier', 'Resolve dispute error', err);
      state = state.copyWith(
        isResolving: false,
        actionErrorMessage: 'Could not resolve this dispute right now.',
        actionErrorCode: 'unexpected',
        clearActionSuccess: true,
      );
      return false;
    }
  }
}

final moderationDetailProvider =
    NotifierProvider<ModerationDetailNotifier, ModerationDetailState>(
      ModerationDetailNotifier.new,
    );

Future<T> _runWithIdempotency<T>({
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

bool _isCapabilityRevocationCode(String? code) {
  return code == 'forbidden_moderator_only' ||
      code == 'forbidden_admin_only' ||
      code == 'mfa_required' ||
      code == 'account_suspended' ||
      code == 'unauthorized' ||
      code == 'session_expired';
}

bool _isStaleDisputeConflict(String? code) {
  return code == 'dispute_already_claimed' ||
      code == 'dispute_claimed_by_other' ||
      code == 'dispute_not_claimable' ||
      code == 'dispute_already_resolved' ||
      code == 'invalid_allocation_status';
}
