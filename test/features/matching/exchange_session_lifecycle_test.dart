import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/theme/app_theme.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/identity/presentation/identity_provider.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/intents/domain/liquidity_intent.dart';
import 'package:local_exchange/features/intents/presentation/intents_provider.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/matching/domain/exchange_session.dart';
import 'package:local_exchange/features/matching/domain/location_proposal.dart';
import 'package:local_exchange/features/matching/domain/match_request.dart';
import 'package:local_exchange/features/matching/presentation/match_request_detail_screen.dart';
import 'package:local_exchange/features/matching/presentation/matches_provider.dart';
import 'package:local_exchange/features/matching/presentation/widgets/match_status_badge.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import 'matching_provider_and_flow_test.dart';

void main() {
  group('Stage 4.8 Model Parsing & Redaction Tests', () {
    test(
      'ExchangeSession parses complete, nullable, and unknown statuses safely',
      () {
        final full = ExchangeSession.fromJson({
          'id': 'sess-1',
          'status': 'awaiting_dual_confirmation',
          'agreed_location_proposal_id': 'prop-1',
          'scheduled_meet_at': '2026-12-06T12:00:00.000Z',
          'created_at': '2026-12-06T10:00:00.000Z',
          'updated_at': '2026-12-06T11:00:00.000Z',
        }, fallbackAllocationId: 'alloc-1');

        expect(full.id, 'sess-1');
        expect(full.allocationId, 'alloc-1');
        expect(full.status, ExchangeSessionStatus.awaitingDualConfirmation);
        expect(full.agreedLocationProposalId, 'prop-1');
        expect(full.scheduledMeetAt, isNotNull);

        final unexpected = ExchangeSession.fromJson({
          'id': 'sess-legacy',
          'status': 'future_experimental_state',
          'agreed_location_proposal_id': null,
          'scheduled_meet_at': null,
          'created_at': 'not-a-date',
          'updated_at': null,
        });

        expect(unexpected.id, 'sess-legacy');
        expect(unexpected.allocationId, isNull);
        expect(unexpected.status, ExchangeSessionStatus.unknown);
        expect(unexpected.rawStatus, 'future_experimental_state');
        expect(unexpected.scheduledMeetAt, isNull);
      },
    );

    test(
      'LocationProposal preserves redacted payloads and unknown statuses',
      () {
        final redacted = LocationProposal.fromJson({
          'id': 'prop-redacted',
          'proposed_by_me': true,
          'place_name': 'Indiranagar Metro Gate',
          'place_address': null,
          'google_place_id': null,
          'exact_lat': null,
          'exact_lng': null,
          'proposed_meet_at': '2026-12-06T13:00:00.000Z',
          'is_public_place_attested': true,
          'status': 'rejected',
          'responded_by_me': false,
          'responded_at': '2026-12-06T10:30:00.000Z',
          'created_at': '2026-12-06T10:15:00.000Z',
        }, fallbackSessionId: 'sess-1');

        expect(redacted.exchangeSessionId, 'sess-1');
        expect(redacted.status, LocationProposalStatus.rejected);
        expect(redacted.isRedacted, isTrue);
        expect(redacted.hasLocationDetails, isFalse);
        expect(redacted.exactLat, isNull);
        expect(redacted.exactLng, isNull);
        expect(redacted.placeAddress, isNull);
        expect(redacted.canWithdrawAsProposer, isFalse);
        expect(redacted.canRespondAsReceiver, isFalse);

        final openIncoming = LocationProposal.fromJson({
          'id': 'prop-open',
          'proposed_by_me': false,
          'place_name': 'Indiranagar BDA Complex',
          'place_address': '12th Main, Indiranagar, Bengaluru',
          'google_place_id': 'ChIJ123',
          'exact_lat': 12.9756,
          'exact_lng': 77.6395,
          'proposed_meet_at': '2026-12-06T13:00:00.000Z',
          'is_public_place_attested': true,
          'status': 'proposed',
          'created_at': '2026-12-06T10:20:00.000Z',
        });
        expect(openIncoming.isRedacted, isFalse);
        expect(openIncoming.canRespondAsReceiver, isTrue);
        expect(openIncoming.canWithdrawAsProposer, isFalse);

        final unknown = LocationProposal.fromJson({
          'id': 'prop-unknown',
          'place_name': 'Landmark',
          'status': 'unrecognized_value',
          'proposed_meet_at': '2026-12-06T13:00:00.000Z',
          'created_at': '2026-12-06T10:20:00.000Z',
        });
        expect(unknown.status, LocationProposalStatus.unknown);
        expect(unknown.rawStatus, 'unrecognized_value');
      },
    );

    test(
      'MatchAllocationSummary handles legacy records without session and all lifecycle states',
      () {
        final now = DateTime.utc(2026, 12, 6, 10, 0);
        final legacyAlloc = MatchAllocationSummary.fromJson({
          'id': 'alloc-legacy',
          'allocated_amount_paise': 200000,
          'status': 'reserved',
          'cash_provider_intent_id': 'i-cash',
          'upi_provider_intent_id': 'i-upi',
          'viewer_is_cash_provider': true,
          'reserved_at': '2026-12-06T09:30:00.000Z',
          'reservation_expires_at': '2026-12-06T11:30:00.000Z',
        });
        expect(legacyAlloc.exchangeSession, isNull);
        expect(legacyAlloc.locationProposals, isEmpty);
        expect(legacyAlloc.statusDisplayLabel(now), 'Match reserved');
        expect(legacyAlloc.canProposeMeetingAt(now), isTrue);

        final confirmedGraceEnd = MatchAllocationSummary(
          id: 'alloc-conf',
          allocatedAmountPaise: 200000,
          status: 'meeting_confirmed',
          cashProviderIntentId: 'i-cash',
          upiProviderIntentId: 'i-upi',
          viewerIsCashProvider: true,
          reservedAt: now.subtract(const Duration(hours: 6)),
          reservationExpiresAt: now.subtract(const Duration(hours: 4)),
          exchangeSession: ExchangeSession(
            id: 'sess-conf',
            allocationId: 'alloc-conf',
            status: ExchangeSessionStatus.meetingAgreed,
            rawStatus: 'meeting_agreed',
            scheduledMeetAt: now.subtract(
              const Duration(hours: 3, minutes: 59),
            ),
            createdAt: now.subtract(const Duration(hours: 6)),
            updatedAt: now.subtract(const Duration(hours: 5)),
          ),
        );
        expect(confirmedGraceEnd.isExpiredAt(now), isFalse);
        expect(confirmedGraceEnd.canConfirmCompletionAt(now), isTrue);
        expect(confirmedGraceEnd.statusDisplayLabel(now), 'Meeting confirmed');

        final confirmedPast4h = MatchAllocationSummary(
          id: 'alloc-conf-exp',
          allocatedAmountPaise: 200000,
          status: 'meeting_confirmed',
          cashProviderIntentId: 'i-cash',
          upiProviderIntentId: 'i-upi',
          viewerIsCashProvider: true,
          reservedAt: now.subtract(const Duration(hours: 7)),
          reservationExpiresAt: now.subtract(const Duration(hours: 5)),
          exchangeSession: ExchangeSession(
            id: 'sess-conf-exp',
            allocationId: 'alloc-conf-exp',
            status: ExchangeSessionStatus.meetingAgreed,
            rawStatus: 'meeting_agreed',
            scheduledMeetAt: now.subtract(const Duration(hours: 4, minutes: 1)),
            createdAt: now.subtract(const Duration(hours: 7)),
            updatedAt: now.subtract(const Duration(hours: 6)),
          ),
        );
        expect(confirmedPast4h.isExpiredAt(now), isTrue);
        expect(confirmedPast4h.canConfirmCompletionAt(now), isFalse);
        expect(confirmedPast4h.statusDisplayLabel(now), 'Match expired');

        final inProgress = MatchAllocationSummary(
          id: 'alloc-inprog',
          allocatedAmountPaise: 200000,
          status: 'in_progress',
          cashProviderIntentId: 'i-cash',
          upiProviderIntentId: 'i-upi',
          viewerIsCashProvider: true,
          reservedAt: now.subtract(const Duration(hours: 8)),
          reservationExpiresAt: now.subtract(const Duration(hours: 6)),
          cashProviderConfirmedAt: now.subtract(const Duration(minutes: 10)),
          viewerHasConfirmed: true,
          peerHasConfirmed: false,
        );
        expect(inProgress.isExpiredAt(now), isFalse);
        expect(inProgress.statusDisplayLabel(now), 'Exchange in progress');
        expect(inProgress.canConfirmCompletionAt(now), isFalse);
      },
    );
  });

  group('Stage 4.8 Repository Error Mapping Tests', () {
    test(
      'maps every Stage 4.7 RPC error to user-friendly AppException without leaking internals',
      () {
        final repo = _TestableMatchingRepository();

        final cases = <String, (Type, String)>{
          'CANNOT_APPROVE_OWN_PROPOSAL: Only peer': (
            ValidationException,
            'cannot_approve_own_proposal',
          ),
          'UNAUTHORIZED_ACTION: Forbidden': (
            AuthFailureException,
            'unauthorized_action',
          ),
          'UNAUTHORIZED: Missing JWT': (AuthFailureException, 'unauthorized'),
          'PUBLIC_PLACE_ATTESTATION_REQUIRED: False': (
            ValidationException,
            'public_place_attestation_required',
          ),
          'INVALID_MEETING_LOCATION: Phone number': (
            ValidationException,
            'invalid_meeting_location',
          ),
          'INVALID_MEETING_TIME: Past timestamp': (
            ValidationException,
            'invalid_meeting_time',
          ),
          'PROPOSAL_ALREADY_PENDING: Pending': (
            ValidationException,
            'proposal_already_pending',
          ),
          'PROPOSAL_NOT_PENDING: Already handled': (
            ValidationException,
            'proposal_not_pending',
          ),
          'MEETING_ALREADY_CONFIRMED: Already set': (
            ValidationException,
            'meeting_already_confirmed',
          ),
          'MEETING_NOT_CONFIRMED: Agree first': (
            ValidationException,
            'meeting_not_confirmed',
          ),
          'ALREADY_CONFIRMED: Duplicate confirm': (
            ValidationException,
            'already_confirmed',
          ),
          'ALLOCATION_NOT_COMPLETABLE: Terminal': (
            ValidationException,
            'allocation_not_completable',
          ),
          'INVALID_SESSION_STATUS: Cancelled': (
            ValidationException,
            'invalid_session_status',
          ),
          'ALLOCATION_EXPIRED: Window passed': (
            ValidationException,
            'allocation_expired',
          ),
          'IDEMPOTENCY_CONFLICT: Hash mismatch': (
            ValidationException,
            'idempotency_conflict',
          ),
        };

        for (final entry in cases.entries) {
          final mapped = repo.mapPostgrestError(
            PostgrestException(message: entry.key, code: 'P0001'),
          );
          expect(mapped.runtimeType, entry.value.$1);
          expect(mapped.code, entry.value.$2);
        }
      },
    );
  });

  group('Stage 4.8 State Management Lifecycle Tests', () {
    test(
      'propose -> reject/withdraw -> approve -> dual confirmation refreshes intents only on final completion',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'Aarav',
            preferredCity: 'Bengaluru',
          ),
        );
        final intentRepo = FakeIntentRepository();
        final incomingPending = FakeMatchingRepository.createRecord(
          id: 'mr-flow-1',
          viewerRole: MatchViewerRole.target,
          requesterIntentId: 'peer-upi-1',
          targetIntentId: 'my-cash-1',
          requesterHaveType: LiquidityType.upi,
          targetHaveType: LiquidityType.cash,
          proposedAmountPaise: 300000,
        );
        final matchingRepo = FakeMatchingRepository(seed: [incomingPending])
          ..artificialDelay = const Duration(milliseconds: 15);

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
        for (
          var i = 0;
          i < 20 && !container.read(matchesProvider).hasLoaded;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }

        // 1. Accept creates session
        final accepted = await container
            .read(matchesProvider.notifier)
            .respondToRequest(
              matchRequestId: incomingPending.id,
              action: MatchAction.accept,
            );
        expect(
          accepted?.allocation?.exchangeSession?.status,
          ExchangeSessionStatus.coordinating,
        );

        // 2. Propose meeting point (blocks duplicate in-flight submission)
        final meetAt = DateTime.now().toUtc().add(const Duration(hours: 1));
        final p1 = container
            .read(matchesProvider.notifier)
            .proposeMeetingPoint(
              allocationId: accepted!.allocation!.id,
              placeName: 'Indiranagar Metro Gate',
              placeAddress: 'CMH Road, Bengaluru',
              exactLat: 12.9784,
              exactLng: 77.6387,
              proposedMeetAt: meetAt,
              isPublicPlaceAttested: true,
            );
        final p2 = container
            .read(matchesProvider.notifier)
            .proposeMeetingPoint(
              allocationId: accepted.allocation!.id,
              placeName: 'Indiranagar Metro Gate',
              placeAddress: 'CMH Road, Bengaluru',
              exactLat: 12.9784,
              exactLng: 77.6387,
              proposedMeetAt: meetAt,
              isPublicPlaceAttested: true,
            );
        final proposed = await p1;
        final duplicateProposal = await p2;
        expect(proposed?.allocation?.status, 'meeting_proposed');
        expect(duplicateProposal, isNull);
        expect(matchingRepo.proposeMeetingCallCount, 1);
        expect(matchingRepo.lastRpcName, 'propose_meeting_point');
        expect(matchingRepo.lastRpcArgs?['p_is_public_place_attested'], isTrue);
        expect(
          matchingRepo.lastRpcArgs?['p_place_name'],
          'Indiranagar Metro Gate',
        );

        // 3. Proposer cannot approve own proposal (blocked client-side before repo)
        final propId = proposed!.allocation!.pendingProposal!.id;
        final selfApprove = await container
            .read(matchesProvider.notifier)
            .respondToMeetingProposal(
              proposalId: propId,
              action: MeetingProposalAction.approve,
            );
        expect(selfApprove, isNull);
        expect(
          container.read(matchesProvider).errorMessage,
          contains('cannot approve or reject your own'),
        );
        expect(matchingRepo.respondProposalCallCount, 0);

        // 4. Proposer withdraws -> returns to reserved & redacts location
        final withdrawn = await container
            .read(matchesProvider.notifier)
            .respondToMeetingProposal(
              proposalId: propId,
              action: MeetingProposalAction.withdraw,
            );
        expect(withdrawn?.allocation?.status, 'reserved');
        expect(
          withdrawn?.allocation?.locationProposals.first.isRedacted,
          isTrue,
        );

        // 5. Simulate incoming peer proposal and receiver approval
        final now = DateTime.now().toUtc();
        final current = container.read(matchesProvider).findById('mr-flow-1')!;
        final incomingProp = LocationProposal(
          id: 'prop-peer-1',
          exchangeSessionId: current.allocation!.exchangeSession!.id,
          proposedByMe: false,
          placeName: 'Indiranagar BDA Complex',
          placeAddress: '12th Main, Indiranagar',
          exactLat: 12.9756,
          exactLng: 77.6395,
          proposedMeetAt: meetAt,
          isPublicPlaceAttested: true,
          status: LocationProposalStatus.proposed,
          rawStatus: 'proposed',
          createdAt: now,
        );
        matchingRepo.replaceSeed([
          MatchRequestRecord(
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
            counterpartyCompletedExchanges:
                current.counterpartyCompletedExchanges,
            allocation: MatchAllocationSummary(
              id: current.allocation!.id,
              allocatedAmountPaise: current.allocation!.allocatedAmountPaise,
              status: 'meeting_proposed',
              cashProviderIntentId: current.allocation!.cashProviderIntentId,
              upiProviderIntentId: current.allocation!.upiProviderIntentId,
              viewerIsCashProvider: current.allocation!.viewerIsCashProvider,
              reservedAt: current.allocation!.reservedAt,
              reservationExpiresAt: current.allocation!.reservationExpiresAt,
              exchangeSession: current.allocation!.exchangeSession,
              locationProposals: [incomingProp],
            ),
          ),
        ]);
        await container.read(matchesProvider.notifier).refresh();

        final approved = await container
            .read(matchesProvider.notifier)
            .respondToMeetingProposal(
              proposalId: 'prop-peer-1',
              action: MeetingProposalAction.approve,
            );
        expect(approved?.allocation?.status, 'meeting_confirmed');
        expect(
          approved?.allocation?.exchangeSession?.status,
          ExchangeSessionStatus.meetingAgreed,
        );

        // 6. First confirmation -> in_progress & awaitingDualConfirmation (NOT completed)
        final firstConf = await container
            .read(matchesProvider.notifier)
            .confirmExchangeCompletion(allocationId: approved!.allocation!.id);
        expect(firstConf?.allocation?.status, 'in_progress');
        expect(
          firstConf?.allocation?.exchangeSession?.status,
          ExchangeSessionStatus.awaitingDualConfirmation,
        );
        expect(firstConf?.allocation?.viewerHasConfirmed, isTrue);
        expect(firstConf?.allocation?.isCompleted, isFalse);
        expect(identityRepo.provisionCallCount, 1);

        // 7. Second confirmation when peer already confirmed -> completed & refreshes identity
        final prevIdentity = identityRepo.storedIdentity!;
        identityRepo.storedIdentity =
            FakeIdentityRepository.createDefaultIdentity(
              platformUserId: prevIdentity.platformUserId,
              publicId: prevIdentity.publicId,
              profileCompleted: prevIdentity.profileCompleted,
              displayName: prevIdentity.displayName,
              preferredCity: prevIdentity.preferredCity,
              preferredLanguage: prevIdentity.preferredLanguage,
              bio: prevIdentity.bio,
              completedExchangesCount: 1,
            );
        matchingRepo.replaceSeed([
          MatchRequestRecord(
            id: firstConf!.id,
            viewerRole: firstConf.viewerRole,
            requesterIntentId: firstConf.requesterIntentId,
            targetIntentId: firstConf.targetIntentId,
            proposedAmountPaise: firstConf.proposedAmountPaise,
            status: firstConf.status,
            expiresAt: firstConf.expiresAt,
            respondedAt: firstConf.respondedAt,
            createdAt: firstConf.createdAt,
            updatedAt: now,
            requesterHaveType: firstConf.requesterHaveType,
            requesterNeedType: firstConf.requesterNeedType,
            requesterAreaLabel: firstConf.requesterAreaLabel,
            targetHaveType: firstConf.targetHaveType,
            targetNeedType: firstConf.targetNeedType,
            targetAreaLabel: firstConf.targetAreaLabel,
            counterpartyPublicId: firstConf.counterpartyPublicId,
            counterpartyDisplayName: firstConf.counterpartyDisplayName,
            counterpartyPreferredCity: firstConf.counterpartyPreferredCity,
            counterpartyReliabilityTier: firstConf.counterpartyReliabilityTier,
            counterpartyCompletedExchanges:
                firstConf.counterpartyCompletedExchanges,
            allocation: MatchAllocationSummary(
              id: firstConf.allocation!.id,
              allocatedAmountPaise: firstConf.allocation!.allocatedAmountPaise,
              status: 'meeting_confirmed',
              cashProviderIntentId: firstConf.allocation!.cashProviderIntentId,
              upiProviderIntentId: firstConf.allocation!.upiProviderIntentId,
              viewerIsCashProvider: firstConf.allocation!.viewerIsCashProvider,
              reservedAt: firstConf.allocation!.reservedAt,
              reservationExpiresAt: firstConf.allocation!.reservationExpiresAt,
              upiProviderConfirmedAt: now,
              peerConfirmedAt: now,
              viewerHasConfirmed: false,
              peerHasConfirmed: true,
              exchangeSession: firstConf.allocation!.exchangeSession,
              locationProposals: firstConf.allocation!.locationProposals,
            ),
          ),
        ]);
        await container.read(matchesProvider.notifier).refresh();

        final completed = await container
            .read(matchesProvider.notifier)
            .confirmExchangeCompletion(allocationId: approved.allocation!.id);
        expect(completed?.allocation?.status, 'completed');
        expect(
          completed?.allocation?.exchangeSession?.status,
          ExchangeSessionStatus.completed,
        );
        expect(completed?.allocation?.completedAt, isNotNull);
        expect(identityRepo.provisionCallCount, 2);
        expect(
          container.read(identityProvider).identity?.completedExchangesCount,
          1,
        );
      },
    );

    test(
      'cancelAllocation refreshes identityProvider so late cancellation standing updates immediately',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'Aarav',
            preferredCity: 'Bengaluru',
          ),
        );
        final intentRepo = FakeIntentRepository();
        final now = DateTime.now().toUtc();
        final confirmedRecord = FakeMatchingRepository.createRecord(
          id: 'mr-cancel-sync',
          status: MatchRequestStatus.convertedToAllocation,
          allocation: MatchAllocationSummary(
            id: 'alloc-cancel-sync',
            allocatedAmountPaise: 200000,
            status: 'meeting_confirmed',
            cashProviderIntentId: 'cash-1',
            upiProviderIntentId: 'upi-1',
            viewerIsCashProvider: true,
            reservedAt: now.subtract(const Duration(minutes: 10)),
            reservationExpiresAt: now.add(const Duration(hours: 1)),
            exchangeSession: ExchangeSession(
              id: 'sess-cancel-sync',
              allocationId: 'alloc-cancel-sync',
              status: ExchangeSessionStatus.meetingAgreed,
              rawStatus: 'meeting_agreed',
              scheduledMeetAt: now.add(const Duration(hours: 1)),
              createdAt: now,
              updatedAt: now,
            ),
          ),
        );
        final matchingRepo = FakeMatchingRepository(seed: [confirmedRecord]);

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

        container.read(identityProvider);
        container.read(matchesProvider);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(identityRepo.provisionCallCount, 1);

        final cancelled = await container
            .read(matchesProvider.notifier)
            .cancelAllocation(
              allocationId: 'alloc-cancel-sync',
              reason: 'Delay',
            );
        expect(cancelled?.allocation?.isCancelled, isTrue);
        expect(identityRepo.provisionCallCount, 2);
      },
    );
  });

  group('Stage 4.8 Status Badge & Detail UI Tests', () {
    testWidgets(
      'MatchStatusBadge distinguishes all Stage 4.8 lifecycle states',
      (tester) async {
        final now = DateTime.now().toUtc();
        final statuses = <(String, String)>[
          ('reserved', 'Match reserved'),
          ('meeting_proposed', 'Meeting proposal pending'),
          ('meeting_confirmed', 'Meeting confirmed'),
          ('in_progress', 'Exchange in progress'),
          ('completed', 'Exchange completed'),
          ('cancelled_by_cash_provider', 'Cancelled by cash provider'),
          ('cancelled_by_upi_provider', 'Cancelled by UPI provider'),
          ('expired', 'Match expired'),
        ];

        for (final pair in statuses) {
          final alloc = MatchAllocationSummary(
            id: 'alloc-${pair.$1}',
            allocatedAmountPaise: 200000,
            status: pair.$1,
            cashProviderIntentId: 'c1',
            upiProviderIntentId: 'u1',
            viewerIsCashProvider: true,
            reservedAt: now.subtract(const Duration(minutes: 10)),
            reservationExpiresAt: now.add(const Duration(hours: 1)),
            exchangeSession: ExchangeSession(
              id: 'sess-${pair.$1}',
              allocationId: 'alloc-${pair.$1}',
              status: ExchangeSessionStatus.coordinating,
              rawStatus: 'coordinating',
              scheduledMeetAt: now.add(const Duration(hours: 1)),
              createdAt: now,
              updatedAt: now,
            ),
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light,
              home: Scaffold(
                body: MatchStatusBadge(
                  status: MatchRequestStatus.convertedToAllocation,
                  allocation: alloc,
                ),
              ),
            ),
          );
          expect(
            find.text(pair.$2),
            findsOneWidget,
            reason: 'Expected badge "${pair.$2}" for status ${pair.$1}',
          );
        }
      },
    );

    testWidgets(
      'Detail screen supports proposing venue with review step, withdrawing, receiving approval, and dual confirmation UI',
      (tester) async {
        final now = DateTime.now().toUtc();
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'Aarav',
            preferredCity: 'Bengaluru',
          ),
        );
        final intentRepo = FakeIntentRepository();
        final baseRecord = MatchRequestRecord(
          id: 'mr-ui-48',
          viewerRole: MatchViewerRole.target,
          requesterIntentId: 'peer-upi',
          targetIntentId: 'my-cash',
          proposedAmountPaise: 300000,
          status: MatchRequestStatus.convertedToAllocation,
          expiresAt: now.subtract(const Duration(minutes: 5)),
          respondedAt: now.subtract(const Duration(minutes: 10)),
          createdAt: now.subtract(const Duration(minutes: 20)),
          updatedAt: now.subtract(const Duration(minutes: 10)),
          requesterHaveType: LiquidityType.upi,
          requesterNeedType: LiquidityType.cash,
          requesterAreaLabel: 'Indiranagar',
          targetHaveType: LiquidityType.cash,
          targetNeedType: LiquidityType.upi,
          targetAreaLabel: 'Indiranagar',
          counterpartyPublicId: 'LEX-888XYZ',
          counterpartyDisplayName: 'Kiran',
          counterpartyPreferredCity: 'Bengaluru',
          counterpartyReliabilityTier: ReliabilityTier.established,
          counterpartyCompletedExchanges: 5,
          allocation: MatchAllocationSummary(
            id: 'alloc-ui-48',
            allocatedAmountPaise: 300000,
            status: 'reserved',
            cashProviderIntentId: 'my-cash',
            upiProviderIntentId: 'peer-upi',
            viewerIsCashProvider: true,
            reservedAt: now.subtract(const Duration(minutes: 10)),
            reservationExpiresAt: now.add(const Duration(hours: 2)),
            exchangeSession: ExchangeSession(
              id: 'sess-ui-48',
              allocationId: 'alloc-ui-48',
              status: ExchangeSessionStatus.coordinating,
              rawStatus: 'coordinating',
              createdAt: now,
              updatedAt: now,
            ),
          ),
        );
        final matchingRepo = FakeMatchingRepository(seed: [baseRecord]);
        addTearDown(authRepo.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authRepositoryProvider.overrideWithValue(authRepo),
              identityRepositoryProvider.overrideWithValue(identityRepo),
              intentRepositoryProvider.overrideWithValue(intentRepo),
              matchingRepositoryProvider.overrideWithValue(matchingRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.light,
              home: const MatchRequestDetailScreen(requestId: 'mr-ui-48'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Propose public meeting point with explicit attestation and review step
        final proposeBtn = find.text('Propose Public Meeting Point');
        await tester.ensureVisible(proposeBtn);
        await tester.tap(proposeBtn);
        await tester.pumpAndSettle();

        expect(find.text('Propose Public Meeting Point'), findsWidgets);
        await tester.ensureVisible(find.text('Review Proposal'));
        await tester.tap(find.text('Review Proposal'));
        await tester.pumpAndSettle();
        // Blocked until public-place checkbox checked
        expect(find.text('Review Meeting Proposal'), findsNothing);
        expect(
          find.textContaining('confirm that this venue is a safe public place'),
          findsOneWidget,
        );

        await tester.ensureVisible(find.byType(CheckboxListTile));
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Review Proposal'));
        await tester.tap(find.text('Review Proposal'));
        await tester.pumpAndSettle();

        expect(find.text('Review Meeting Proposal'), findsOneWidget);
        await tester.ensureVisible(find.text('Confirm & Send Proposal'));
        await tester.tap(find.text('Confirm & Send Proposal'));
        await tester.pumpAndSettle();

        // Pending proposal UI shows Withdraw only (never Approve/Reject for proposer)
        expect(find.text('Meeting proposal pending'), findsWidgets);
        expect(find.text('Withdraw Proposal'), findsOneWidget);
        expect(find.text('Approve Venue'), findsNothing);
        expect(find.text('Reject'), findsNothing);

        // Withdraw proposal -> returns to coordinating + hides redacted location details
        await tester.ensureVisible(find.text('Withdraw Proposal'));
        await tester.tap(find.text('Withdraw Proposal'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Withdraw Proposal').last);
        await tester.pumpAndSettle();
        expect(find.textContaining('Location hidden'), findsOneWidget);

        // Simulate counterparty proposal ready for receiver approval
        final refreshed = matchingRepo.snapshot.first;
        matchingRepo.replaceSeed([
          MatchRequestRecord(
            id: refreshed.id,
            viewerRole: refreshed.viewerRole,
            requesterIntentId: refreshed.requesterIntentId,
            targetIntentId: refreshed.targetIntentId,
            proposedAmountPaise: refreshed.proposedAmountPaise,
            status: refreshed.status,
            expiresAt: refreshed.expiresAt,
            respondedAt: refreshed.respondedAt,
            createdAt: refreshed.createdAt,
            updatedAt: now,
            requesterHaveType: refreshed.requesterHaveType,
            requesterNeedType: refreshed.requesterNeedType,
            requesterAreaLabel: refreshed.requesterAreaLabel,
            targetHaveType: refreshed.targetHaveType,
            targetNeedType: refreshed.targetNeedType,
            targetAreaLabel: refreshed.targetAreaLabel,
            counterpartyPublicId: refreshed.counterpartyPublicId,
            counterpartyDisplayName: refreshed.counterpartyDisplayName,
            counterpartyPreferredCity: refreshed.counterpartyPreferredCity,
            counterpartyReliabilityTier: refreshed.counterpartyReliabilityTier,
            counterpartyCompletedExchanges:
                refreshed.counterpartyCompletedExchanges,
            allocation: MatchAllocationSummary(
              id: refreshed.allocation!.id,
              allocatedAmountPaise: refreshed.allocation!.allocatedAmountPaise,
              status: 'meeting_proposed',
              cashProviderIntentId: refreshed.allocation!.cashProviderIntentId,
              upiProviderIntentId: refreshed.allocation!.upiProviderIntentId,
              viewerIsCashProvider: refreshed.allocation!.viewerIsCashProvider,
              reservedAt: refreshed.allocation!.reservedAt,
              reservationExpiresAt: refreshed.allocation!.reservationExpiresAt,
              exchangeSession: refreshed.allocation!.exchangeSession,
              locationProposals: [
                LocationProposal(
                  id: 'prop-in-ui',
                  exchangeSessionId: 'sess-ui-48',
                  proposedByMe: false,
                  placeName: 'Nexus Mall Main Concourse',
                  placeAddress: 'Hosur Road, Koramangala',
                  exactLat: 12.9345,
                  exactLng: 77.6114,
                  proposedMeetAt: now.add(const Duration(hours: 1)),
                  isPublicPlaceAttested: true,
                  status: LocationProposalStatus.proposed,
                  rawStatus: 'proposed',
                  createdAt: now,
                ),
              ],
            ),
          ),
        ]);
        await tester.tap(find.byTooltip('Refresh Exchange Status'));
        await tester.pumpAndSettle();

        expect(find.text('Approve Venue'), findsOneWidget);
        expect(find.text('Reject'), findsOneWidget);
        await tester.ensureVisible(find.text('Approve Venue'));
        await tester.tap(find.text('Approve Venue'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm Approve'));
        await tester.pumpAndSettle();

        expect(find.text('Meeting confirmed'), findsWidgets);

        // First completion confirmation -> in_progress & awaiting peer (not completed)
        final confirmBtn = find.text('Confirm Exchange Completed');
        await tester.ensureVisible(confirmBtn);
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm Completed'));
        await tester.pumpAndSettle();

        expect(find.text('Exchange in progress'), findsWidgets);
        expect(
          find.textContaining('Your confirmation is recorded'),
          findsOneWidget,
        );
        expect(find.text('Confirm Exchange Completed'), findsNothing);

        // Second confirmation when peer confirmed -> completed UI shown
        final afterFirst = matchingRepo.snapshot.first;
        matchingRepo.replaceSeed([
          MatchRequestRecord(
            id: afterFirst.id,
            viewerRole: afterFirst.viewerRole,
            requesterIntentId: afterFirst.requesterIntentId,
            targetIntentId: afterFirst.targetIntentId,
            proposedAmountPaise: afterFirst.proposedAmountPaise,
            status: afterFirst.status,
            expiresAt: afterFirst.expiresAt,
            respondedAt: afterFirst.respondedAt,
            createdAt: afterFirst.createdAt,
            updatedAt: now,
            requesterHaveType: afterFirst.requesterHaveType,
            requesterNeedType: afterFirst.requesterNeedType,
            requesterAreaLabel: afterFirst.requesterAreaLabel,
            targetHaveType: afterFirst.targetHaveType,
            targetNeedType: afterFirst.targetNeedType,
            targetAreaLabel: afterFirst.targetAreaLabel,
            counterpartyPublicId: afterFirst.counterpartyPublicId,
            counterpartyDisplayName: afterFirst.counterpartyDisplayName,
            counterpartyPreferredCity: afterFirst.counterpartyPreferredCity,
            counterpartyReliabilityTier: afterFirst.counterpartyReliabilityTier,
            counterpartyCompletedExchanges:
                afterFirst.counterpartyCompletedExchanges,
            allocation: MatchAllocationSummary(
              id: afterFirst.allocation!.id,
              allocatedAmountPaise: afterFirst.allocation!.allocatedAmountPaise,
              status: 'meeting_confirmed',
              cashProviderIntentId: afterFirst.allocation!.cashProviderIntentId,
              upiProviderIntentId: afterFirst.allocation!.upiProviderIntentId,
              viewerIsCashProvider: afterFirst.allocation!.viewerIsCashProvider,
              reservedAt: afterFirst.allocation!.reservedAt,
              reservationExpiresAt: afterFirst.allocation!.reservationExpiresAt,
              upiProviderConfirmedAt: now,
              peerConfirmedAt: now,
              viewerHasConfirmed: false,
              peerHasConfirmed: true,
              exchangeSession: afterFirst.allocation!.exchangeSession,
              locationProposals: afterFirst.allocation!.locationProposals,
            ),
          ),
        ]);
        await tester.tap(find.byTooltip('Refresh Exchange Status'));
        await tester.pumpAndSettle();

        final secondConfirmBtn = find.text('Confirm Exchange Completed');
        await tester.ensureVisible(secondConfirmBtn);
        await tester.tap(secondConfirmBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm Completed'));
        await tester.pumpAndSettle();

        expect(find.text('Exchange completed'), findsWidgets);
        expect(
          find.textContaining(
            'Exchange Completed — Reserved capacity finalized',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Detail screen hides actions on expired meeting_confirmed and renders legacy records without session safely',
      (tester) async {
        final now = DateTime.now().toUtc();
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
            displayName: 'Aarav',
            preferredCity: 'Bengaluru',
          ),
        );
        final intentRepo = FakeIntentRepository();
        final expiredConfirmed = MatchRequestRecord(
          id: 'mr-exp-48',
          viewerRole: MatchViewerRole.requester,
          requesterIntentId: 'my-cash',
          targetIntentId: 'peer-upi',
          proposedAmountPaise: 250000,
          status: MatchRequestStatus.convertedToAllocation,
          expiresAt: now.subtract(const Duration(hours: 6)),
          respondedAt: now.subtract(const Duration(hours: 6)),
          createdAt: now.subtract(const Duration(hours: 7)),
          updatedAt: now.subtract(const Duration(hours: 5)),
          requesterHaveType: LiquidityType.cash,
          requesterNeedType: LiquidityType.upi,
          requesterAreaLabel: 'Indiranagar',
          targetHaveType: LiquidityType.upi,
          targetNeedType: LiquidityType.cash,
          targetAreaLabel: 'Indiranagar',
          counterpartyPublicId: 'LEX-777EXP',
          counterpartyDisplayName: 'Meera',
          counterpartyPreferredCity: 'Bengaluru',
          counterpartyReliabilityTier: ReliabilityTier.established,
          counterpartyCompletedExchanges: 2,
          allocation: MatchAllocationSummary(
            id: 'alloc-exp-48',
            allocatedAmountPaise: 250000,
            status: 'meeting_confirmed',
            cashProviderIntentId: 'my-cash',
            upiProviderIntentId: 'peer-upi',
            viewerIsCashProvider: true,
            reservedAt: now.subtract(const Duration(hours: 6)),
            reservationExpiresAt: now.subtract(const Duration(hours: 4)),
            exchangeSession: ExchangeSession(
              id: 'sess-exp-48',
              allocationId: 'alloc-exp-48',
              status: ExchangeSessionStatus.meetingAgreed,
              rawStatus: 'meeting_agreed',
              scheduledMeetAt: now.subtract(const Duration(hours: 5)),
              createdAt: now.subtract(const Duration(hours: 6)),
              updatedAt: now.subtract(const Duration(hours: 5)),
            ),
          ),
        );

        final legacyRecord = MatchRequestRecord(
          id: 'mr-legacy-48',
          viewerRole: MatchViewerRole.requester,
          requesterIntentId: 'my-cash',
          targetIntentId: 'peer-upi-2',
          proposedAmountPaise: 150000,
          status: MatchRequestStatus.convertedToAllocation,
          expiresAt: now.subtract(const Duration(minutes: 20)),
          createdAt: now.subtract(const Duration(minutes: 30)),
          updatedAt: now.subtract(const Duration(minutes: 20)),
          requesterHaveType: LiquidityType.cash,
          requesterNeedType: LiquidityType.upi,
          requesterAreaLabel: 'Indiranagar',
          targetHaveType: LiquidityType.upi,
          targetNeedType: LiquidityType.cash,
          targetAreaLabel: 'Indiranagar',
          counterpartyPublicId: 'LEX-666LEG',
          counterpartyDisplayName: 'Rohan',
          counterpartyPreferredCity: 'Bengaluru',
          counterpartyReliabilityTier: ReliabilityTier.established,
          counterpartyCompletedExchanges: 0,
          allocation: MatchAllocationSummary(
            id: 'alloc-legacy-48',
            allocatedAmountPaise: 150000,
            status: 'reserved',
            cashProviderIntentId: 'my-cash',
            upiProviderIntentId: 'peer-upi-2',
            viewerIsCashProvider: true,
            reservedAt: now.subtract(const Duration(minutes: 20)),
            reservationExpiresAt: now.add(const Duration(hours: 1)),
          ),
        );

        final matchingRepo = FakeMatchingRepository(
          seed: [expiredConfirmed, legacyRecord],
        );
        addTearDown(authRepo.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authRepositoryProvider.overrideWithValue(authRepo),
              identityRepositoryProvider.overrideWithValue(identityRepo),
              intentRepositoryProvider.overrideWithValue(intentRepo),
              matchingRepositoryProvider.overrideWithValue(matchingRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.light,
              home: const MatchRequestDetailScreen(requestId: 'mr-exp-48'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Match expired'), findsWidgets);
        expect(find.text('Propose Public Meeting Point'), findsNothing);
        expect(find.text('Confirm Exchange Completed'), findsNothing);
        expect(find.text('Cancel & Release Reservation'), findsNothing);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authRepositoryProvider.overrideWithValue(authRepo),
              identityRepositoryProvider.overrideWithValue(identityRepo),
              intentRepositoryProvider.overrideWithValue(intentRepo),
              matchingRepositoryProvider.overrideWithValue(matchingRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.light,
              home: const MatchRequestDetailScreen(requestId: 'mr-legacy-48'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(MatchStatusBadge),
            matching: find.text('Match reserved'),
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('Exchange session details are not attached yet'),
          findsOneWidget,
        );
      },
    );
  });
}

class _TestableMatchingRepository extends SupabaseMatchingRepository {
  _TestableMatchingRepository()
    : super(
        bootstrapResult: const SupabaseBootstrapResult(
          status: SupabaseBootstrapStatus.unconfigured,
          message: 'Unconfigured for unit test',
        ),
      );
}
