import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/idempotency_key_manager.dart';
import '../../auth/domain/auth_state.dart';
import '../../auth/presentation/auth_provider.dart';
import '../../identity/domain/identity_state.dart';
import '../../identity/presentation/identity_provider.dart';
import '../../intents/presentation/intents_provider.dart';
import '../data/matching_repository.dart';
import '../domain/exchange_dispute.dart';
import '../domain/location_proposal.dart';
import '../domain/match_request.dart';
import '../domain/matches_state.dart';

/// Coordinates the signed-in user's match requests and resulting atomic
/// capacity allocations.
///
/// Clears all user-specific state immediately upon sign-out.
class MatchesNotifier extends Notifier<MatchesState> {
  final IdempotencyKeyManager _idempotency = IdempotencyKeyManager();
  int _generation = 0;
  bool _disposed = false;

  @override
  MatchesState build() {
    _disposed = false;
    _idempotency.reset();
    ref.onDispose(() {
      _disposed = true;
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

    final authUserId = ref.read(authProvider).authUserId ?? '';
    final scope = 'create_match_request:$requesterIntentId:$targetIntentId';
    final effectiveKey = _idempotency.resolveKey(
      scope: scope,
      signature:
          '$authUserId|$requesterIntentId|$targetIntentId|$proposedAmountPaise',
      explicitKey: idempotencyKey,
    );

    try {
      final repo = ref.read(matchingRepositoryProvider);
      final created = await repo.createMatchRequest(
        requesterIntentId: requesterIntentId,
        targetIntentId: targetIntentId,
        proposedAmountPaise: proposedAmountPaise,
        idempotencyKey: effectiveKey,
      );
      if (idempotencyKey == null) {
        _idempotency.completeSuccess(scope);
      }
      if (_disposed) return null;
      await _syncAfterMutation(fallbackRecord: created, refreshIntents: false);
      return created;
    } on AppException catch (err) {
      if (idempotencyKey == null) {
        _idempotency.handleFailure(scope, err);
      }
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

    final authUserId = ref.read(authProvider).authUserId ?? '';
    final scope = 'respond_match_request:$matchRequestId';
    final effectiveKey = _idempotency.resolveKey(
      scope: scope,
      signature: '$authUserId|$matchRequestId|${action.dbValue}',
      explicitKey: idempotencyKey,
    );

    try {
      final repo = ref.read(matchingRepositoryProvider);
      final updated = await repo.respondToMatchRequest(
        matchRequestId: matchRequestId,
        action: action,
        idempotencyKey: effectiveKey,
      );
      if (idempotencyKey == null) {
        _idempotency.completeSuccess(scope);
      }
      if (_disposed) return null;
      await _syncAfterMutation(
        fallbackRecord: updated,
        refreshIntents: action == MatchAction.accept,
      );
      return updated;
    } on AppException catch (err) {
      if (idempotencyKey == null) {
        _idempotency.handleFailure(scope, err);
      }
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

  /// Proposes a public meeting point and refreshes the exchange session state.
  Future<MatchRequestRecord?> proposeMeetingPoint({
    required String allocationId,
    required String placeName,
    required String placeAddress,
    String? googlePlaceId,
    required double exactLat,
    required double exactLng,
    required DateTime proposedMeetAt,
    required bool isPublicPlaceAttested,
    String? idempotencyKey,
  }) async {
    if (state.isSubmitting) return null;
    state = state.copyWith(isSubmitting: true, clearError: true);

    final authUserId = ref.read(authProvider).authUserId ?? '';
    final scope = 'propose_meeting:$allocationId';
    final effectiveKey = _idempotency.resolveKey(
      scope: scope,
      signature:
          '$authUserId|$allocationId|$placeName|$placeAddress|'
          '${googlePlaceId ?? ''}|$exactLat|$exactLng|'
          '${proposedMeetAt.toUtc().toIso8601String()}|$isPublicPlaceAttested',
      explicitKey: idempotencyKey,
    );

    try {
      final repo = ref.read(matchingRepositoryProvider);
      final updated = await repo.proposeMeetingPoint(
        allocationId: allocationId,
        placeName: placeName,
        placeAddress: placeAddress,
        googlePlaceId: googlePlaceId,
        exactLat: exactLat,
        exactLng: exactLng,
        proposedMeetAt: proposedMeetAt,
        isPublicPlaceAttested: isPublicPlaceAttested,
        idempotencyKey: effectiveKey,
      );
      if (idempotencyKey == null) {
        _idempotency.completeSuccess(scope);
      }
      if (_disposed) return null;
      await _syncAfterMutation(fallbackRecord: updated, refreshIntents: false);
      return updated;
    } on AppException catch (err) {
      if (idempotencyKey == null) {
        _idempotency.handleFailure(scope, err);
      }
      if (_disposed) return null;
      if (err.code == 'proposal_already_pending' ||
          err.code == 'allocation_expired' ||
          err.code == 'invalid_session_status' ||
          err.code == 'meeting_already_confirmed') {
        await _refreshSilently();
      }
      if (_disposed) return null;
      state = state.copyWith(isSubmitting: false, errorMessage: err.message);
      return null;
    } catch (err) {
      if (_disposed) return null;
      AppLogger.error(
        'MatchesNotifier',
        'Unexpected propose meeting point error',
        err,
      );
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Could not propose meeting location right now.',
      );
      return null;
    }
  }

  /// Responds to a meeting location proposal (`approve`, `reject`, `withdraw`).
  Future<MatchRequestRecord?> respondToMeetingProposal({
    required String proposalId,
    required MeetingProposalAction action,
    String? idempotencyKey,
  }) async {
    if (state.isSubmitting) return null;

    // Client-side authorization guard mirroring backend self-approval block.
    final localProposal = _findProposalInState(proposalId);
    if (localProposal != null) {
      if (localProposal.proposedByMe &&
          action != MeetingProposalAction.withdraw) {
        state = state.copyWith(
          errorMessage:
              'You cannot approve or reject your own meeting proposal. Only your peer can respond.',
        );
        return null;
      }
      if (!localProposal.proposedByMe &&
          action == MeetingProposalAction.withdraw) {
        state = state.copyWith(
          errorMessage:
              'Only the user who proposed this meeting location can withdraw it.',
        );
        return null;
      }
    }

    state = state.copyWith(isSubmitting: true, clearError: true);

    final authUserId = ref.read(authProvider).authUserId ?? '';
    final scope = 'respond_proposal:$proposalId';
    final effectiveKey = _idempotency.resolveKey(
      scope: scope,
      signature: '$authUserId|$proposalId|${action.dbValue}',
      explicitKey: idempotencyKey,
    );

    try {
      final repo = ref.read(matchingRepositoryProvider);
      final updated = await repo.respondToMeetingProposal(
        proposalId: proposalId,
        action: action,
        idempotencyKey: effectiveKey,
      );
      if (idempotencyKey == null) {
        _idempotency.completeSuccess(scope);
      }
      if (_disposed) return null;
      await _syncAfterMutation(fallbackRecord: updated, refreshIntents: false);
      return updated;
    } on AppException catch (err) {
      if (idempotencyKey == null) {
        _idempotency.handleFailure(scope, err);
      }
      if (_disposed) return null;
      if (err.code == 'proposal_not_pending' ||
          err.code == 'allocation_expired' ||
          err.code == 'invalid_session_status' ||
          err.code == 'meeting_already_confirmed') {
        await _refreshSilently();
      }
      if (_disposed) return null;
      state = state.copyWith(isSubmitting: false, errorMessage: err.message);
      return null;
    } catch (err) {
      if (_disposed) return null;
      AppLogger.error(
        'MatchesNotifier',
        'Unexpected respond meeting proposal error',
        err,
      );
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Could not update meeting proposal right now.',
      );
      return null;
    }
  }

  /// Submits the caller's independent completion confirmation and refreshes
  /// intents once the backend marks the allocation completed.
  Future<MatchRequestRecord?> confirmExchangeCompletion({
    required String allocationId,
    String? idempotencyKey,
  }) async {
    if (state.isSubmitting) return null;
    state = state.copyWith(isSubmitting: true, clearError: true);

    final authUserId = ref.read(authProvider).authUserId ?? '';
    final scope = 'confirm_completion:$allocationId';
    final effectiveKey = _idempotency.resolveKey(
      scope: scope,
      signature: '$authUserId|$allocationId',
      explicitKey: idempotencyKey,
    );

    try {
      final repo = ref.read(matchingRepositoryProvider);
      final updated = await repo.confirmExchangeCompletion(
        allocationId: allocationId,
        idempotencyKey: effectiveKey,
      );
      if (idempotencyKey == null) {
        _idempotency.completeSuccess(scope);
      }
      if (_disposed) return null;
      final didComplete = updated.allocation?.isCompleted ?? false;
      await _syncAfterMutation(
        fallbackRecord: updated,
        refreshIntents: didComplete,
        refreshIdentity: didComplete,
      );
      return updated;
    } on AppException catch (err) {
      if (idempotencyKey == null) {
        _idempotency.handleFailure(scope, err);
      }
      if (_disposed) return null;
      if (err.code == 'already_confirmed' ||
          err.code == 'allocation_expired' ||
          err.code == 'allocation_not_completable' ||
          err.code == 'meeting_not_confirmed') {
        await _refreshSilently();
      }
      if (_disposed) return null;
      state = state.copyWith(isSubmitting: false, errorMessage: err.message);
      return null;
    } catch (err) {
      if (_disposed) return null;
      AppLogger.error(
        'MatchesNotifier',
        'Unexpected confirm exchange completion error',
        err,
      );
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Could not record completion confirmation right now.',
      );
      return null;
    }
  }

  LocationProposal? _findProposalInState(String proposalId) {
    for (final req in state.requests) {
      final proposals = req.allocation?.locationProposals;
      if (proposals == null) continue;
      for (final prop in proposals) {
        if (prop.id == proposalId) return prop;
      }
    }
    return null;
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

    final authUserId = ref.read(authProvider).authUserId ?? '';
    final scope = 'cancel_allocation:$allocationId';
    final effectiveKey = _idempotency.resolveKey(
      scope: scope,
      signature: '$authUserId|$allocationId|${reason ?? ''}',
      explicitKey: idempotencyKey,
    );

    try {
      final repo = ref.read(matchingRepositoryProvider);
      final updated = await repo.cancelAllocation(
        allocationId: allocationId,
        reason: reason,
        idempotencyKey: effectiveKey,
      );
      if (idempotencyKey == null) {
        _idempotency.completeSuccess(scope);
      }
      if (_disposed) return null;
      await _syncAfterMutation(
        fallbackRecord: updated,
        refreshIntents: true,
        refreshIdentity: true,
      );
      return updated;
    } on AppException catch (err) {
      if (idempotencyKey == null) {
        _idempotency.handleFailure(scope, err);
      }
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

  /// Opens a dispute for a confirmed or in-progress exchange allocation.
  Future<MatchRequestRecord?> openExchangeDispute({
    required String allocationId,
    required DisputeReasonCode reasonCode,
    required String description,
    String? idempotencyKey,
    void Function(String message)? onError,
  }) async {
    if (state.isSubmitting) return null;
    final validationError = DisputeValidator.validateDescription(description);
    if (validationError != null) {
      if (onError != null) {
        onError(validationError);
      } else {
        state = state.copyWith(errorMessage: validationError);
      }
      return null;
    }

    state = state.copyWith(isSubmitting: true, clearError: onError == null);

    final authUserId = ref.read(authProvider).authUserId ?? '';
    final normalizedDescription = DisputeValidator.normalizeDescription(
      description,
    );
    final scope = 'open_dispute:$allocationId';
    final effectiveKey = _idempotency.resolveKey(
      scope: scope,
      signature:
          '$authUserId|$allocationId|${reasonCode.dbValue}|$normalizedDescription',
      explicitKey: idempotencyKey,
    );

    try {
      final repo = ref.read(matchingRepositoryProvider);
      final updated = await repo.openExchangeDispute(
        allocationId: allocationId,
        reasonCode: reasonCode,
        description: normalizedDescription,
        idempotencyKey: effectiveKey,
      );
      if (idempotencyKey == null) {
        _idempotency.completeSuccess(scope);
      }
      if (_disposed) return null;
      await _syncAfterMutation(fallbackRecord: updated, refreshIntents: false);
      return updated;
    } on AppException catch (err) {
      if (idempotencyKey == null) {
        _idempotency.handleFailure(scope, err);
      }
      if (_disposed) return null;
      if (err.code == 'dispute_already_exists' ||
          err.code == 'dispute_not_allowed' ||
          err.code == 'allocation_expired' ||
          err.code == 'invalid_session_status') {
        await _refreshSilently();
      }
      if (_disposed) return null;
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: onError == null ? err.message : null,
      );
      onError?.call(err.message);
      return null;
    } catch (err) {
      if (_disposed) return null;
      AppLogger.error('MatchesNotifier', 'Unexpected open dispute error', err);
      const fallbackMessage = 'Could not open dispute right now.';
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: onError == null ? fallbackMessage : null,
      );
      onError?.call(fallbackMessage);
      return null;
    }
  }

  Future<void> _refreshSilently() async {
    try {
      await ref.read(intentsProvider.notifier).refresh();
    } catch (_) {}
    try {
      await ref.read(identityProvider.notifier).refreshIdentity(silent: true);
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
    bool refreshIdentity = false,
  }) async {
    if (refreshIntents) {
      try {
        await ref.read(intentsProvider.notifier).refresh();
      } catch (_) {}
    }
    if (refreshIdentity) {
      try {
        await ref.read(identityProvider.notifier).refreshIdentity(silent: true);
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
