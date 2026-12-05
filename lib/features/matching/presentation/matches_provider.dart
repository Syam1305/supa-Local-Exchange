import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../auth/domain/auth_state.dart';
import '../../auth/presentation/auth_provider.dart';
import '../../identity/domain/identity_state.dart';
import '../../identity/presentation/identity_provider.dart';
import '../../intents/presentation/intents_provider.dart';
import '../data/matching_repository.dart';
import '../domain/match_request.dart';
import '../domain/matches_state.dart';

/// Coordinates the signed-in user's match requests and resulting atomic
/// capacity allocations.
///
/// Clears all user-specific state immediately upon sign-out.
class MatchesNotifier extends Notifier<MatchesState> {
  int _generation = 0;
  bool _disposed = false;

  @override
  MatchesState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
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
      return const MatchesState.initial();
    }

    final currentGeneration = ++_generation;
    Future<void>.microtask(() => _loadRequests(expectedGen: currentGeneration));

    return const MatchesState(
      isLoading: true,
      isSubmitting: false,
      requests: <MatchRequestRecord>[],
      hasLoaded: false,
    );
  }

  Future<void> _loadRequests({required int expectedGen}) async {
    if (_disposed || _generation != expectedGen) return;
    final repo = ref.read(matchingRepositoryProvider);
    try {
      final list = await repo.fetchMyMatchRequests();
      if (_disposed || _generation != expectedGen) return;
      state = state.copyWith(
        isLoading: false,
        requests: list,
        clearError: true,
        hasLoaded: true,
      );
    } on AppException catch (err) {
      if (_disposed || _generation != expectedGen) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: err.message,
        hasLoaded: true,
      );
    } catch (err) {
      if (_disposed || _generation != expectedGen) return;
      AppLogger.error('MatchesNotifier', 'Unexpected load matches error', err);
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not load your match requests right now.',
        hasLoaded: true,
      );
    }
  }

  Future<void> refresh() async {
    final auth = ref.read(authProvider);
    final identity = ref.read(identityProvider);
    if (auth.status != AppAuthStatus.authenticated ||
        identity.status != IdentityProvisioningStatus.ready ||
        !(identity.identity?.profileCompleted ?? false)) {
      return;
    }
    final gen = ++_generation;
    state = state.copyWith(isLoading: true, clearError: true);
    await _loadRequests(expectedGen: gen);
  }

  Future<MatchRequestRecord?> sendMatchRequest({
    required String requesterIntentId,
    required String targetIntentId,
    required int proposedAmountPaise,
    String? idempotencyKey,
  }) async {
    if (state.isSubmitting) return null;
    state = state.copyWith(isSubmitting: true, clearError: true);

    try {
      final repo = ref.read(matchingRepositoryProvider);
      final created = await repo.createMatchRequest(
        requesterIntentId: requesterIntentId,
        targetIntentId: targetIntentId,
        proposedAmountPaise: proposedAmountPaise,
        idempotencyKey: idempotencyKey,
      );
      if (_disposed) return null;
      await _syncAfterMutation(fallbackRecord: created, refreshIntents: false);
      return created;
    } on AppException catch (err) {
      if (_disposed) return null;
      state = state.copyWith(isSubmitting: false, errorMessage: err.message);
      return null;
    } catch (err) {
      if (_disposed) return null;
      AppLogger.error('MatchesNotifier', 'Unexpected send match failure', err);
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Could not send match request right now.',
      );
      return null;
    }
  }

  Future<MatchRequestRecord?> respondToRequest({
    required String matchRequestId,
    required MatchAction action,
    String? idempotencyKey,
  }) async {
    if (state.isSubmitting) return null;
    state = state.copyWith(isSubmitting: true, clearError: true);

    try {
      final repo = ref.read(matchingRepositoryProvider);
      final updated = await repo.respondToMatchRequest(
        matchRequestId: matchRequestId,
        action: action,
        idempotencyKey: idempotencyKey,
      );
      if (_disposed) return null;
      await _syncAfterMutation(
        fallbackRecord: updated,
        refreshIntents: action == MatchAction.accept,
      );
      return updated;
    } on AppException catch (err) {
      if (_disposed) return null;
      if (err.code == 'request_expired' ||
          err.code == 'request_not_pending' ||
          err.code == 'insufficient_liquidity') {
        await _refreshSilently();
      }
      if (_disposed) return null;
      state = state.copyWith(isSubmitting: false, errorMessage: err.message);
      return null;
    } catch (err) {
      if (_disposed) return null;
      AppLogger.error('MatchesNotifier', 'Unexpected respond error', err);
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Could not update match request right now.',
      );
      return null;
    }
  }

  /// Cancels an active pre-coordination reservation and refreshes both
  /// match requests and underlying intent balances.
  Future<MatchRequestRecord?> cancelAllocation({
    required String allocationId,
    String? reason,
    String? idempotencyKey,
  }) async {
    if (state.isSubmitting) return null;
    state = state.copyWith(isSubmitting: true, clearError: true);

    try {
      final repo = ref.read(matchingRepositoryProvider);
      final updated = await repo.cancelAllocation(
        allocationId: allocationId,
        reason: reason,
        idempotencyKey: idempotencyKey,
      );
      if (_disposed) return null;
      await _syncAfterMutation(fallbackRecord: updated, refreshIntents: true);
      return updated;
    } on AppException catch (err) {
      if (_disposed) return null;
      if (err.code == 'allocation_expired' ||
          err.code == 'allocation_not_cancellable') {
        await _refreshSilently();
      }
      if (_disposed) return null;
      state = state.copyWith(isSubmitting: false, errorMessage: err.message);
      return null;
    } catch (err) {
      if (_disposed) return null;
      AppLogger.error(
        'MatchesNotifier',
        'Unexpected cancel allocation error',
        err,
      );
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Could not cancel reservation right now.',
      );
      return null;
    }
  }

  Future<void> _refreshSilently() async {
    try {
      await ref.read(intentsProvider.notifier).refresh();
    } catch (_) {}
    try {
      final list = await ref
          .read(matchingRepositoryProvider)
          .fetchMyMatchRequests();
      if (_disposed) return;
      state = state.copyWith(requests: list, hasLoaded: true);
    } catch (_) {}
  }

  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearError: true);
    }
  }

  Future<void> _syncAfterMutation({
    required MatchRequestRecord fallbackRecord,
    required bool refreshIntents,
  }) async {
    if (refreshIntents) {
      try {
        await ref.read(intentsProvider.notifier).refresh();
      } catch (_) {}
    }
    final repo = ref.read(matchingRepositoryProvider);
    try {
      final list = await repo.fetchMyMatchRequests();
      if (_disposed) return;
      state = state.copyWith(
        isSubmitting: false,
        isLoading: false,
        requests: list,
        clearError: true,
        hasLoaded: true,
      );
    } catch (_) {
      if (_disposed) return;
      final merged = state.requests.toList();
      final idx = merged.indexWhere((r) => r.id == fallbackRecord.id);
      if (idx >= 0) {
        merged[idx] = fallbackRecord;
      } else {
        merged.insert(0, fallbackRecord);
      }
      state = state.copyWith(
        isSubmitting: false,
        isLoading: false,
        requests: List.unmodifiable(merged),
        clearError: true,
        hasLoaded: true,
      );
    }
  }
}

final matchesProvider = NotifierProvider<MatchesNotifier, MatchesState>(
  MatchesNotifier.new,
);
