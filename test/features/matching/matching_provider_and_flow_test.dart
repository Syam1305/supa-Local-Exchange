import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/auth/presentation/auth_provider.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/intents/domain/liquidity_intent.dart';
import 'package:local_exchange/features/intents/presentation/intents_provider.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/matching/domain/exchange_dispute.dart';
import 'package:local_exchange/features/matching/domain/exchange_session.dart';
import 'package:local_exchange/features/matching/domain/location_proposal.dart';
import 'package:local_exchange/features/matching/domain/match_request.dart';
import 'package:local_exchange/features/matching/domain/matches_state.dart';
import 'package:local_exchange/features/matching/presentation/matches_provider.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';

class FakeMatchingRepository implements MatchingRepository {
  FakeMatchingRepository({List<MatchRequestRecord>? seed})
    : _store = List<MatchRequestRecord>.from(seed ?? const []);

  final List<MatchRequestRecord> _store;

  List<MatchRequestRecord> get snapshot => List<MatchRequestRecord>.unmodifiable(_store);

  void replaceSeed(List<MatchRequestRecord> records) {
    _store
      ..clear()
      ..addAll(records);
  }
  bool failFetch = false;
  bool failMutation = false;
  Object? forcedError;
  String? forcedMutationErrorCode;
  Duration artificialDelay = Duration.zero;
  int createCallCount = 0;
  int proposeMeetingCallCount = 0;
  int respondProposalCallCount = 0;
  int confirmCompletionCallCount = 0;
  int openDisputeCallCount = 0;
  String? lastRpcName;
  final Map<String, List<String?>> capturedIdempotencyKeys =
      <String, List<String?>>{};

  void _recordIdempotencyKey(String operation, String? key) {
    capturedIdempotencyKeys
        .putIfAbsent(operation, () => <String?>[])
        .add(key);
  }
  Map<String, dynamic>? lastRpcArgs;

  static MatchRequestRecord createRecord({
    required String id,
    MatchViewerRole viewerRole = MatchViewerRole.requester,
    String requesterIntentId = 'intent-1',
    String targetIntentId = 'cand-upi-1',
    int proposedAmountPaise = 300000,
    MatchRequestStatus status = MatchRequestStatus.pending,
    LiquidityType requesterHaveType = LiquidityType.cash,
    LiquidityType targetHaveType = LiquidityType.upi,
    String counterpartyPublicId = 'LEX-222AAA',
    String counterpartyDisplayName = 'Meera',
    DateTime? expiresAt,
    MatchAllocationSummary? allocation,
  }) {
    final now = DateTime.now().toUtc();
    return MatchRequestRecord(
      id: id,
      viewerRole: viewerRole,
      requesterIntentId: requesterIntentId,
      targetIntentId: targetIntentId,
      proposedAmountPaise: proposedAmountPaise,
      status: status,
      expiresAt: expiresAt ?? now.add(const Duration(minutes: 15)),
      createdAt: now,
      updatedAt: now,
      requesterHaveType: requesterHaveType,
      requesterNeedType: requesterHaveType.opposite,
      requesterAreaLabel: 'Indiranagar, Bengaluru',
      targetHaveType: targetHaveType,
      targetNeedType: targetHaveType.opposite,
      targetAreaLabel: 'Indiranagar, Bengaluru',
      counterpartyPublicId: counterpartyPublicId,
      counterpartyDisplayName: counterpartyDisplayName,
      counterpartyPreferredCity: 'Bengaluru',
      counterpartyReliabilityTier: ReliabilityTier.established,
      counterpartyCompletedExchanges: 4,
      allocation: allocation,
      events: [
        MatchEventEntry(
          id: 'evt-$id',
          eventType: 'match_request.created',
          actorIsMe: viewerRole == MatchViewerRole.requester,
          createdAt: now,
        ),
      ],
    );
  }

  @override
  Future<List<MatchRequestRecord>> fetchMyMatchRequests() async {
    if (failFetch) {
      throw const NetworkException(
        'Could not load match requests.',
        code: 'network_error',
      );
    }
    return List<MatchRequestRecord>.unmodifiable(_store);
  }

  @override
  Future<MatchRequestRecord> createMatchRequest({
    required String requesterIntentId,
    required String targetIntentId,
    required int proposedAmountPaise,
    String? idempotencyKey,
  }) async {
    createCallCount++;
    _recordIdempotencyKey('create_match_request', idempotencyKey);
    if (artificialDelay > Duration.zero) {
      await Future<void>.delayed(artificialDelay);
    }
    if (forcedError != null) {
      throw forcedError!;
    }
    if (failMutation) {
      throw const ValidationException(
        'A pending match request already exists.',
        code: 'duplicate_pending_request',
      );
    }
    final record = createRecord(
      id: 'mr-${_store.length + 1}',
      viewerRole: MatchViewerRole.requester,
      requesterIntentId: requesterIntentId,
      targetIntentId: targetIntentId,
      proposedAmountPaise: proposedAmountPaise,
    );
    _store.insert(0, record);
    return record;
  }

  @override
  Future<MatchRequestRecord> respondToMatchRequest({
    required String matchRequestId,
    required MatchAction action,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey('respond_to_match_request', idempotencyKey);
    if (forcedError != null) {
      throw forcedError!;
    }
    if (failMutation) {
      throw const ValidationException(
        'Remaining capacity on one or both intents is too low.',
        code: 'insufficient_liquidity',
      );
    }
    final idx = _store.indexWhere((r) => r.id == matchRequestId);
    final current = _store[idx];
    final nextStatus = switch (action) {
      MatchAction.accept => MatchRequestStatus.convertedToAllocation,
      MatchAction.decline => MatchRequestStatus.declined,
      MatchAction.withdraw => MatchRequestStatus.withdrawn,
    };
    final now = DateTime.now().toUtc();
    final allocation = action == MatchAction.accept
        ? MatchAllocationSummary(
            id: 'alloc-${current.id}',
            allocatedAmountPaise: current.proposedAmountPaise,
            status: 'reserved',
            cashProviderIntentId:
                current.requesterHaveType == LiquidityType.cash
                ? current.requesterIntentId
                : current.targetIntentId,
            upiProviderIntentId: current.requesterHaveType == LiquidityType.upi
                ? current.requesterIntentId
                : current.targetIntentId,
            viewerIsCashProvider:
                (current.viewerRole == MatchViewerRole.requester &&
                    current.requesterHaveType == LiquidityType.cash) ||
                (current.viewerRole == MatchViewerRole.target &&
                    current.targetHaveType == LiquidityType.cash),
            reservedAt: now,
            reservationExpiresAt: now.add(const Duration(hours: 2)),
            exchangeSession: ExchangeSession(
              id: 'sess-${current.id}',
              allocationId: 'alloc-${current.id}',
              status: ExchangeSessionStatus.coordinating,
              rawStatus: 'coordinating',
              createdAt: now,
              updatedAt: now,
            ),
          )
        : null;

    final updated = MatchRequestRecord(
      id: current.id,
      viewerRole: current.viewerRole,
      requesterIntentId: current.requesterIntentId,
      targetIntentId: current.targetIntentId,
      proposedAmountPaise: current.proposedAmountPaise,
      status: nextStatus,
      expiresAt: current.expiresAt,
      respondedAt: now,
      createdAt: current.createdAt,
      updatedAt: now,
      requesterHaveType: current.requesterHaveType,
      requesterNeedType: current.requesterNeedType,
      requesterAreaLabel: current.requesterAreaLabel,
      targetHaveType: current.targetHaveType,
      targetNeedType: current.targetNeedType,
      targetAreaLabel: current.targetAreaLabel,
      counterpartyPublicId: current.counterpartyPublicId,
      counterpartyDisplayName: current.counterpartyDisplayName,
      counterpartyPreferredCity: current.counterpartyPreferredCity,
      counterpartyReliabilityTier: current.counterpartyReliabilityTier,
      counterpartyCompletedExchanges: current.counterpartyCompletedExchanges,
      allocation: allocation,
      events: [
        MatchEventEntry(
          id: 'evt-resp-${current.id}',
          eventType: action == MatchAction.accept
              ? 'allocation.reserved'
              : 'match_request.${action.dbValue}',
          actorIsMe: true,
          createdAt: now,
        ),
        ...current.events,
      ],
    );
    _store[idx] = updated;
    return updated;
  }

  @override
  Future<MatchRequestRecord> proposeMeetingPoint({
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
    proposeMeetingCallCount++;
    _recordIdempotencyKey('propose_meeting_point', idempotencyKey);
    lastRpcName = 'propose_meeting_point';
    lastRpcArgs = {
      'p_allocation_id': allocationId,
      'p_place_name': placeName,
      'p_place_address': placeAddress,
      'p_google_place_id': googlePlaceId,
      'p_exact_lat': exactLat,
      'p_exact_lng': exactLng,
      'p_proposed_meet_at': proposedMeetAt.toUtc().toIso8601String(),
      'p_is_public_place_attested': isPublicPlaceAttested,
    };
    if (artificialDelay > Duration.zero) {
      await Future<void>.delayed(artificialDelay);
    }
    if (forcedError != null) {
      throw forcedError!;
    }
    if (failMutation) {
      throw ValidationException(
        'Meeting proposal rejected.',
        code: forcedMutationErrorCode ?? 'proposal_already_pending',
      );
    }
    final idx = _store.indexWhere((r) => r.allocation?.id == allocationId);
    final current = _store[idx];
    final currentAlloc = current.allocation!;
    final now = DateTime.now().toUtc();
    final proposal = LocationProposal(
      id: 'prop-${currentAlloc.locationProposals.length + 1}',
      exchangeSessionId: currentAlloc.exchangeSession?.id ?? 'sess-${current.id}',
      proposedByMe: true,
      placeName: placeName,
      placeAddress: placeAddress,
      googlePlaceId: googlePlaceId,
      exactLat: exactLat,
      exactLng: exactLng,
      proposedMeetAt: proposedMeetAt,
      isPublicPlaceAttested: isPublicPlaceAttested,
      status: LocationProposalStatus.proposed,
      rawStatus: 'proposed',
      createdAt: now,
    );
    final updatedAlloc = MatchAllocationSummary(
      id: currentAlloc.id,
      allocatedAmountPaise: currentAlloc.allocatedAmountPaise,
      status: 'meeting_proposed',
      cashProviderIntentId: currentAlloc.cashProviderIntentId,
      upiProviderIntentId: currentAlloc.upiProviderIntentId,
      viewerIsCashProvider: currentAlloc.viewerIsCashProvider,
      reservedAt: currentAlloc.reservedAt,
      reservationExpiresAt: currentAlloc.reservationExpiresAt,
      exchangeSession:
          currentAlloc.exchangeSession ??
          ExchangeSession(
            id: 'sess-${current.id}',
            allocationId: currentAlloc.id,
            status: ExchangeSessionStatus.coordinating,
            rawStatus: 'coordinating',
            createdAt: now,
            updatedAt: now,
          ),
      locationProposals: [proposal, ...currentAlloc.locationProposals],
    );
    final updated = _copyWithAllocation(
      current,
      updatedAlloc,
      eventType: 'meeting.proposed',
      now: now,
    );
    _store[idx] = updated;
    return updated;
  }

  @override
  Future<MatchRequestRecord> respondToMeetingProposal({
    required String proposalId,
    required MeetingProposalAction action,
    String? idempotencyKey,
  }) async {
    respondProposalCallCount++;
    _recordIdempotencyKey('respond_to_meeting_proposal', idempotencyKey);
    lastRpcName = 'respond_to_meeting_proposal';
    lastRpcArgs = {
      'p_proposal_id': proposalId,
      'p_action': action.dbValue,
    };
    if (artificialDelay > Duration.zero) {
      await Future<void>.delayed(artificialDelay);
    }
    if (forcedError != null) {
      throw forcedError!;
    }
    if (failMutation) {
      throw ValidationException(
        'Cannot respond to meeting proposal.',
        code: forcedMutationErrorCode ?? 'proposal_not_pending',
      );
    }
    final idx = _store.indexWhere(
      (r) => r.allocation?.locationProposals.any((p) => p.id == proposalId) ?? false,
    );
    final current = _store[idx];
    final currentAlloc = current.allocation!;
    final now = DateTime.now().toUtc();
    final targetProp = currentAlloc.locationProposals.firstWhere(
      (p) => p.id == proposalId,
    );
    if (targetProp.proposedByMe && action != MeetingProposalAction.withdraw) {
      throw const ValidationException(
        'You cannot approve or reject your own meeting proposal. Only your peer can respond.',
        code: 'cannot_approve_own_proposal',
      );
    }
    final nextPropStatus = switch (action) {
      MeetingProposalAction.approve => LocationProposalStatus.approved,
      MeetingProposalAction.reject => LocationProposalStatus.rejected,
      MeetingProposalAction.withdraw => LocationProposalStatus.withdrawn,
    };
    final updatedProposals = currentAlloc.locationProposals
        .map((p) {
          if (p.id != proposalId) return p;
          final isRedacted =
              nextPropStatus == LocationProposalStatus.rejected ||
              nextPropStatus == LocationProposalStatus.withdrawn;
          return LocationProposal(
            id: p.id,
            exchangeSessionId: p.exchangeSessionId,
            proposedByMe: p.proposedByMe,
            placeName: p.placeName,
            placeAddress: isRedacted ? null : p.placeAddress,
            googlePlaceId: isRedacted ? null : p.googlePlaceId,
            exactLat: isRedacted ? null : p.exactLat,
            exactLng: isRedacted ? null : p.exactLng,
            proposedMeetAt: p.proposedMeetAt,
            isPublicPlaceAttested: p.isPublicPlaceAttested,
            status: nextPropStatus,
            rawStatus: nextPropStatus.name,
            respondedByMe: true,
            respondedAt: now,
            createdAt: p.createdAt,
          );
        })
        .toList(growable: false);

    final nextAllocStatus = action == MeetingProposalAction.approve
        ? 'meeting_confirmed'
        : 'reserved';
    final nextSessionStatus = action == MeetingProposalAction.approve
        ? ExchangeSessionStatus.meetingAgreed
        : ExchangeSessionStatus.coordinating;
    final currentSession = currentAlloc.exchangeSession;
    final updatedSession = ExchangeSession(
      id: currentSession?.id ?? 'sess-${current.id}',
      allocationId: currentAlloc.id,
      status: nextSessionStatus,
      rawStatus: nextSessionStatus.dbValue,
      agreedLocationProposalId: action == MeetingProposalAction.approve
          ? proposalId
          : currentSession?.agreedLocationProposalId,
      scheduledMeetAt: action == MeetingProposalAction.approve
          ? targetProp.proposedMeetAt
          : currentSession?.scheduledMeetAt,
      createdAt: currentSession?.createdAt ?? now,
      updatedAt: now,
    );
    final updatedAlloc = MatchAllocationSummary(
      id: currentAlloc.id,
      allocatedAmountPaise: currentAlloc.allocatedAmountPaise,
      status: nextAllocStatus,
      cashProviderIntentId: currentAlloc.cashProviderIntentId,
      upiProviderIntentId: currentAlloc.upiProviderIntentId,
      viewerIsCashProvider: currentAlloc.viewerIsCashProvider,
      reservedAt: currentAlloc.reservedAt,
      reservationExpiresAt: currentAlloc.reservationExpiresAt,
      exchangeSession: updatedSession,
      locationProposals: updatedProposals,
    );
    final updated = _copyWithAllocation(
      current,
      updatedAlloc,
      eventType: 'meeting.${action.dbValue}',
      now: now,
    );
    _store[idx] = updated;
    return updated;
  }

  @override
  Future<MatchRequestRecord> confirmExchangeCompletion({
    required String allocationId,
    String? idempotencyKey,
  }) async {
    confirmCompletionCallCount++;
    _recordIdempotencyKey('confirm_exchange_completion', idempotencyKey);
    lastRpcName = 'confirm_exchange_completion';
    lastRpcArgs = {
      'p_allocation_id': allocationId,
    };
    if (artificialDelay > Duration.zero) {
      await Future<void>.delayed(artificialDelay);
    }
    if (forcedError != null) {
      throw forcedError!;
    }
    if (failMutation) {
      throw ValidationException(
        'Cannot confirm exchange completion.',
        code: forcedMutationErrorCode ?? 'already_confirmed',
      );
    }
    final idx = _store.indexWhere((r) => r.allocation?.id == allocationId);
    final current = _store[idx];
    final currentAlloc = current.allocation!;
    final now = DateTime.now().toUtc();
    if (currentAlloc.isExpiredAt(now)) {
      throw const ValidationException(
        'This match has expired and its reserved capacity was released.',
        code: 'allocation_expired',
      );
    }
    if (currentAlloc.viewerHasConfirmed) {
      throw const ValidationException(
        'Your completion confirmation is already recorded. Waiting for your peer.',
        code: 'already_confirmed',
      );
    }
    final otherAlreadyConfirmed = currentAlloc.peerHasConfirmed;
    final nextAllocStatus = otherAlreadyConfirmed ? 'completed' : 'in_progress';
    final nextSessionStatus = otherAlreadyConfirmed
        ? ExchangeSessionStatus.completed
        : ExchangeSessionStatus.awaitingDualConfirmation;
    final myCash = currentAlloc.viewerIsCashProvider
        ? now
        : currentAlloc.cashProviderConfirmedAt;
    final myUpi = !currentAlloc.viewerIsCashProvider
        ? now
        : currentAlloc.upiProviderConfirmedAt;
    final updatedSession = currentAlloc.exchangeSession == null
        ? null
        : ExchangeSession(
            id: currentAlloc.exchangeSession!.id,
            allocationId: currentAlloc.id,
            status: nextSessionStatus,
            rawStatus: nextSessionStatus.dbValue,
            agreedLocationProposalId:
                currentAlloc.exchangeSession!.agreedLocationProposalId,
            scheduledMeetAt: currentAlloc.exchangeSession!.scheduledMeetAt,
            cashProviderConfirmedAt: myCash,
            upiProviderConfirmedAt: myUpi,
            viewerHasConfirmed: true,
            peerHasConfirmed: otherAlreadyConfirmed,
            createdAt: currentAlloc.exchangeSession!.createdAt,
            updatedAt: now,
          );
    final updatedAlloc = MatchAllocationSummary(
      id: currentAlloc.id,
      allocatedAmountPaise: currentAlloc.allocatedAmountPaise,
      status: nextAllocStatus,
      cashProviderIntentId: currentAlloc.cashProviderIntentId,
      upiProviderIntentId: currentAlloc.upiProviderIntentId,
      viewerIsCashProvider: currentAlloc.viewerIsCashProvider,
      reservedAt: currentAlloc.reservedAt,
      reservationExpiresAt: currentAlloc.reservationExpiresAt,
      completedAt: otherAlreadyConfirmed ? now : null,
      cashProviderConfirmedAt: myCash,
      upiProviderConfirmedAt: myUpi,
      myConfirmedAt: now,
      peerConfirmedAt: currentAlloc.peerConfirmedAt,
      viewerHasConfirmed: true,
      peerHasConfirmed: otherAlreadyConfirmed,
      exchangeSession: updatedSession,
      locationProposals: currentAlloc.locationProposals,
    );
    final updated = _copyWithAllocation(
      current,
      updatedAlloc,
      eventType: otherAlreadyConfirmed
          ? 'exchange.completed'
          : 'exchange.first_confirmation',
      now: now,
    );
    _store[idx] = updated;
    return updated;
  }

  MatchRequestRecord _copyWithAllocation(
    MatchRequestRecord current,
    MatchAllocationSummary allocation, {
    required String eventType,
    required DateTime now,
  }) {
    return MatchRequestRecord(
      id: current.id,
      viewerRole: current.viewerRole,
      requesterIntentId: current.requesterIntentId,
      targetIntentId: current.targetIntentId,
      proposedAmountPaise: current.proposedAmountPaise,
      status: current.status,
      expiresAt: current.expiresAt,
      respondedAt: current.respondedAt,
      createdAt: current.createdAt,
      updatedAt: now,
      requesterHaveType: current.requesterHaveType,
      requesterNeedType: current.requesterNeedType,
      requesterAreaLabel: current.requesterAreaLabel,
      targetHaveType: current.targetHaveType,
      targetNeedType: current.targetNeedType,
      targetAreaLabel: current.targetAreaLabel,
      counterpartyPublicId: current.counterpartyPublicId,
      counterpartyDisplayName: current.counterpartyDisplayName,
      counterpartyPreferredCity: current.counterpartyPreferredCity,
      counterpartyReliabilityTier: current.counterpartyReliabilityTier,
      counterpartyCompletedExchanges: current.counterpartyCompletedExchanges,
      allocation: allocation,
      events: [
        MatchEventEntry(
          id: 'evt-${now.microsecondsSinceEpoch}',
          eventType: eventType,
          actorIsMe: true,
          createdAt: now,
        ),
        ...current.events,
      ],
    );
  }

  @override
  Future<MatchRequestRecord> cancelAllocation({
    required String allocationId,
    String? reason,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey('cancel_match_allocation', idempotencyKey);
    if (forcedError != null) {
      throw forcedError!;
    }
    if (failMutation) {
      throw const ValidationException(
        'This reservation has already expired and its liquidity was released.',
        code: 'allocation_expired',
      );
    }
    final idx = _store.indexWhere((r) => r.allocation?.id == allocationId);
    final current = _store[idx];
    final currentAlloc = current.allocation!;
    final now = DateTime.now().toUtc();
    if (currentAlloc.isExpiredAt(now)) {
      throw const ValidationException(
        'This reservation has already expired and its liquidity was released.',
        code: 'allocation_expired',
      );
    }
    final cancelledAlloc = MatchAllocationSummary(
      id: currentAlloc.id,
      allocatedAmountPaise: currentAlloc.allocatedAmountPaise,
      status: currentAlloc.viewerIsCashProvider
          ? 'cancelled_by_cash_provider'
          : 'cancelled_by_upi_provider',
      cashProviderIntentId: currentAlloc.cashProviderIntentId,
      upiProviderIntentId: currentAlloc.upiProviderIntentId,
      viewerIsCashProvider: currentAlloc.viewerIsCashProvider,
      reservedAt: currentAlloc.reservedAt,
      reservationExpiresAt: currentAlloc.reservationExpiresAt,
    );
    final updated = MatchRequestRecord(
      id: current.id,
      viewerRole: current.viewerRole,
      requesterIntentId: current.requesterIntentId,
      targetIntentId: current.targetIntentId,
      proposedAmountPaise: current.proposedAmountPaise,
      status: current.status,
      expiresAt: current.expiresAt,
      respondedAt: current.respondedAt,
      createdAt: current.createdAt,
      updatedAt: now,
      requesterHaveType: current.requesterHaveType,
      requesterNeedType: current.requesterNeedType,
      requesterAreaLabel: current.requesterAreaLabel,
      targetHaveType: current.targetHaveType,
      targetNeedType: current.targetNeedType,
      targetAreaLabel: current.targetAreaLabel,
      counterpartyPublicId: current.counterpartyPublicId,
      counterpartyDisplayName: current.counterpartyDisplayName,
      counterpartyPreferredCity: current.counterpartyPreferredCity,
      counterpartyReliabilityTier: current.counterpartyReliabilityTier,
      counterpartyCompletedExchanges: current.counterpartyCompletedExchanges,
      allocation: cancelledAlloc,
      events: [
        MatchEventEntry(
          id: 'evt-cancel-${currentAlloc.id}',
          eventType: 'allocation.cancelled',
          actorIsMe: true,
          createdAt: now,
        ),
        ...current.events,
      ],
    );
    _store[idx] = updated;
    return updated;
  }

  @override
  Future<MatchRequestRecord> openExchangeDispute({
    required String allocationId,
    required DisputeReasonCode reasonCode,
    required String description,
    String? idempotencyKey,
  }) async {
    openDisputeCallCount++;
    _recordIdempotencyKey('open_exchange_dispute', idempotencyKey);
    lastRpcName = 'open_exchange_dispute';
    lastRpcArgs = {
      'p_allocation_id': allocationId,
      'p_reason_code': reasonCode.dbValue,
      'p_description': DisputeValidator.normalizeDescription(description),
      'p_idempotency_key': idempotencyKey,
    };
    if (artificialDelay > Duration.zero) {
      await Future<void>.delayed(artificialDelay);
    }
    if (forcedError != null) {
      throw forcedError!;
    }
    if (failMutation) {
      throw ValidationException(
        'Dispute submission failed.',
        code: forcedMutationErrorCode ?? 'dispute_already_exists',
      );
    }
    final idx = _store.indexWhere((r) => r.allocation?.id == allocationId);
    final current = _store[idx];
    final currentAlloc = current.allocation!;
    final now = DateTime.now().toUtc();
    if (currentAlloc.isDisputed || currentAlloc.dispute != null) {
      throw const ValidationException(
        'A dispute is already open for this exchange. Refresh to view its status.',
        code: 'dispute_already_exists',
      );
    }
    if (currentAlloc.status != 'meeting_confirmed' &&
        currentAlloc.status != 'in_progress') {
      throw const ValidationException(
        'Disputes can only be opened after a meeting point is confirmed or during dual confirmation.',
        code: 'dispute_not_allowed',
      );
    }
    final dispute = ExchangeDisputeSummary(
      id: 'disp-${currentAlloc.id}',
      reasonCode: reasonCode,
      rawReasonCode: reasonCode.dbValue,
      description: DisputeValidator.normalizeDescription(description),
      status: DisputeStatus.open,
      rawStatus: 'open',
      openedByMe: true,
      createdAt: now,
      updatedAt: now,
    );
    final updatedSession = currentAlloc.exchangeSession == null
        ? null
        : ExchangeSession(
            id: currentAlloc.exchangeSession!.id,
            allocationId: currentAlloc.id,
            status: ExchangeSessionStatus.disputed,
            rawStatus: 'disputed',
            agreedLocationProposalId:
                currentAlloc.exchangeSession!.agreedLocationProposalId,
            scheduledMeetAt: currentAlloc.exchangeSession!.scheduledMeetAt,
            cashProviderConfirmedAt: currentAlloc.cashProviderConfirmedAt,
            upiProviderConfirmedAt: currentAlloc.upiProviderConfirmedAt,
            viewerHasConfirmed: currentAlloc.viewerHasConfirmed,
            peerHasConfirmed: currentAlloc.peerHasConfirmed,
            createdAt: currentAlloc.exchangeSession!.createdAt,
            updatedAt: now,
          );
    final disputedAlloc = MatchAllocationSummary(
      id: currentAlloc.id,
      allocatedAmountPaise: currentAlloc.allocatedAmountPaise,
      status: 'disputed',
      cashProviderIntentId: currentAlloc.cashProviderIntentId,
      upiProviderIntentId: currentAlloc.upiProviderIntentId,
      viewerIsCashProvider: currentAlloc.viewerIsCashProvider,
      reservedAt: currentAlloc.reservedAt,
      reservationExpiresAt: currentAlloc.reservationExpiresAt,
      cashProviderConfirmedAt: currentAlloc.cashProviderConfirmedAt,
      upiProviderConfirmedAt: currentAlloc.upiProviderConfirmedAt,
      myConfirmedAt: currentAlloc.myConfirmedAt,
      peerConfirmedAt: currentAlloc.peerConfirmedAt,
      viewerHasConfirmed: currentAlloc.viewerHasConfirmed,
      peerHasConfirmed: currentAlloc.peerHasConfirmed,
      exchangeSession: updatedSession,
      dispute: dispute,
      locationProposals: currentAlloc.locationProposals,
    );
    final updated = _copyWithAllocation(
      current,
      disputedAlloc,
      eventType: 'exchange.disputed',
      now: now,
    );
    _store[idx] = updated;
    return updated;
  }
}

void main() {
  test(
    'MatchesNotifier sends requests, accepts with allocation, declines/withdraws, prevents duplicates, and clears on sign-out',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
          displayName: 'Aarav',
          preferredCity: 'Bengaluru',
        ),
      );
      final intentRepo = FakeIntentRepository();
      final incomingPending = FakeMatchingRepository.createRecord(
        id: 'mr-in-1',
        viewerRole: MatchViewerRole.target,
        requesterIntentId: 'peer-upi-1',
        targetIntentId: 'my-cash-1',
        requesterHaveType: LiquidityType.upi,
        targetHaveType: LiquidityType.cash,
        proposedAmountPaise: 250000,
      );
      final matchingRepo = FakeMatchingRepository(seed: [incomingPending])
        ..artificialDelay = const Duration(milliseconds: 20);

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          intentRepositoryProvider.overrideWithValue(intentRepo),
          matchingRepositoryProvider.overrideWithValue(matchingRepo),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      final sub = container.listen(matchesProvider, (_, _) {});
      final subIntents = container.listen(intentsProvider, (_, _) {});
      addTearDown(() {
        sub.close();
        subIntents.close();
      });
      for (
        var i = 0;
        i < 20 && !container.read(matchesProvider).hasLoaded;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      expect(container.read(matchesProvider).hasLoaded, isTrue);
      expect(container.read(matchesProvider).incomingPending, hasLength(1));

      // Duplicate submission blocked while in flight
      final f1 = container
          .read(matchesProvider.notifier)
          .sendMatchRequest(
            requesterIntentId: 'my-cash-1',
            targetIntentId: 'peer-upi-2',
            proposedAmountPaise: 300000,
          );
      final f2 = container
          .read(matchesProvider.notifier)
          .sendMatchRequest(
            requesterIntentId: 'my-cash-1',
            targetIntentId: 'peer-upi-2',
            proposedAmountPaise: 300000,
          );
      final sent = await f1;
      final blocked = await f2;
      expect(sent, isNotNull);
      expect(blocked, isNull);
      expect(matchingRepo.createCallCount, 1);
      expect(container.read(matchesProvider).outgoingPending, hasLength(1));

      // Withdraw outgoing
      final withdrawn = await container
          .read(matchesProvider.notifier)
          .respondToRequest(
            matchRequestId: sent!.id,
            action: MatchAction.withdraw,
          );
      expect(withdrawn?.status, MatchRequestStatus.withdrawn);

      // Accept incoming creates reserved allocation
      final accepted = await container
          .read(matchesProvider.notifier)
          .respondToRequest(
            matchRequestId: incomingPending.id,
            action: MatchAction.accept,
          );
      expect(accepted?.status, MatchRequestStatus.convertedToAllocation);
      expect(accepted?.allocation?.allocatedAmountPaise, 250000);
      expect(accepted?.allocation?.status, 'reserved');
      expect(accepted?.allocation?.viewerIsCashProvider, isTrue);

      // Sign out clears match request state
      await container.read(authProvider.notifier).signOut();
      expect(container.read(matchesProvider).requests, isEmpty);
      expect(container.read(matchesProvider).hasLoaded, isFalse);
    },
  );

  test(
    'Phase 5 lifecycle helpers exclude overdue pending requests and compute hold states accurately',
    () {
      final now = DateTime.utc(2026, 12, 2, 14, 0);
      final overdueIncoming = FakeMatchingRepository.createRecord(
        id: 'mr-overdue-1',
        viewerRole: MatchViewerRole.target,
        requesterIntentId: 'peer-upi-1',
        targetIntentId: 'my-cash-1',
        requesterHaveType: LiquidityType.upi,
        targetHaveType: LiquidityType.cash,
        proposedAmountPaise: 150000,
        expiresAt: DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
      );
      expect(
        overdueIncoming.isOverduePendingAt(DateTime.now().toUtc()),
        isTrue,
      );
      expect(overdueIncoming.isActionablePending, isFalse);
      expect(overdueIncoming.canRespond, isFalse);
      expect(overdueIncoming.canWithdraw, isFalse);

      final activeHold = MatchAllocationSummary(
        id: 'alloc-active',
        allocatedAmountPaise: 200000,
        status: 'reserved',
        cashProviderIntentId: 'my-cash-1',
        upiProviderIntentId: 'peer-upi-1',
        viewerIsCashProvider: true,
        reservedAt: now.subtract(const Duration(minutes: 20)),
        reservationExpiresAt: now.add(const Duration(minutes: 90)),
      );
      expect(activeHold.isExpiredAt(now), isFalse);
      expect(activeHold.canCancelAt(now), isTrue);
      expect(activeHold.statusDisplayLabel(now), 'Match reserved');

      final expiredHold = MatchAllocationSummary(
        id: 'alloc-expired-hold',
        allocatedAmountPaise: 200000,
        status: 'reserved',
        cashProviderIntentId: 'my-cash-1',
        upiProviderIntentId: 'peer-upi-1',
        viewerIsCashProvider: true,
        reservedAt: now.subtract(const Duration(hours: 3)),
        reservationExpiresAt: now.subtract(const Duration(minutes: 5)),
      );
      expect(expiredHold.isExpiredAt(now), isTrue);
      expect(expiredHold.canCancelAt(now), isFalse);
      expect(
        expiredHold.statusDisplayLabel(now),
        'Match expired',
      );

      final state = MatchesState(
        isLoading: false,
        isSubmitting: false,
        requests: [overdueIncoming],
        hasLoaded: true,
      );
      expect(state.incomingPending, isEmpty);
      expect(state.outgoingPending, isEmpty);
      expect(state.hasPendingForPair('peer-upi-1', 'my-cash-1'), isFalse);
      expect(state.allocationsAndHistory, hasLength(1));
    },
  );

  test(
    'MatchesNotifier cancelAllocation releases reservation, updates state, and handles expired errors',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
          displayName: 'Aarav',
          preferredCity: 'Bengaluru',
        ),
      );
      final intentRepo = FakeIntentRepository();
      final pending = FakeMatchingRepository.createRecord(
        id: 'mr-to-cancel',
        viewerRole: MatchViewerRole.requester,
        requesterIntentId: 'my-cash-1',
        targetIntentId: 'peer-upi-1',
        requesterHaveType: LiquidityType.cash,
        targetHaveType: LiquidityType.upi,
        proposedAmountPaise: 300000,
      );
      final matchingRepo = FakeMatchingRepository(seed: [pending]);

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          intentRepositoryProvider.overrideWithValue(intentRepo),
          matchingRepositoryProvider.overrideWithValue(matchingRepo),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      final subMatches = container.listen(matchesProvider, (_, _) {});
      final subIntents = container.listen(intentsProvider, (_, _) {});
      addTearDown(() {
        subMatches.close();
        subIntents.close();
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final accepted = await container
          .read(matchesProvider.notifier)
          .respondToRequest(
            matchRequestId: pending.id,
            action: MatchAction.accept,
          );
      expect(accepted?.allocation?.status, 'reserved');

      final cancelled = await container
          .read(matchesProvider.notifier)
          .cancelAllocation(
            allocationId: accepted!.allocation!.id,
            reason: 'Schedule changed',
          );
      expect(cancelled?.allocation?.isCancelled, isTrue);
      expect(cancelled?.allocation?.status, 'cancelled_by_cash_provider');
      expect(container.read(matchesProvider).errorMessage, isNull);

      matchingRepo.failMutation = true;
      final failed = await container
          .read(matchesProvider.notifier)
          .cancelAllocation(allocationId: accepted.allocation!.id);
      expect(failed, isNull);
      expect(
        container.read(matchesProvider).errorMessage,
        contains('already expired'),
      );
    },
  );
}
