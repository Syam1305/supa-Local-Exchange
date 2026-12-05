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
  bool failFetch = false;
  bool failMutation = false;
  Duration artificialDelay = Duration.zero;
  int createCallCount = 0;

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
    if (artificialDelay > Duration.zero) {
      await Future<void>.delayed(artificialDelay);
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
  Future<MatchRequestRecord> cancelAllocation({
    required String allocationId,
    String? reason,
    String? idempotencyKey,
  }) async {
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
      expect(activeHold.statusDisplayLabel(now), 'Reserved (In-App Hold)');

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
        'Expired (Capacity Released)',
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
