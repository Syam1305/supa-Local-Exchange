import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/theme/app_theme.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/core/widgets/lex_button.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/matching/domain/exchange_dispute.dart';
import 'package:local_exchange/features/matching/domain/exchange_session.dart';
import 'package:local_exchange/features/matching/domain/match_request.dart';
import 'package:local_exchange/features/matching/presentation/match_request_detail_screen.dart';
import 'package:local_exchange/features/matching/presentation/matches_provider.dart';
import 'package:local_exchange/features/matching/presentation/widgets/match_status_badge.dart';
import 'package:local_exchange/features/matching/presentation/widgets/open_dispute_sheet.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import 'matching_provider_and_flow_test.dart';

void main() {
  group('Stage 4.39 Batch 2 Dispute Model, Validator & Error Mapping', () {
    test(
      'ExchangeDisputeSummary parses active and resolved disputes safely',
      () {
        final open = ExchangeDisputeSummary.fromJson({
          'id': 'disp-1',
          'reason_code': 'counterparty_unresponsive_after_confirmation',
          'description': 'Peer has not confirmed completion.',
          'status': 'open',
          'opened_by_me': true,
          'resolution_summary': null,
          'resolved_at': null,
          'created_at': '2026-12-09T10:00:00.000Z',
          'updated_at': '2026-12-09T10:00:00.000Z',
        });

        expect(open.id, 'disp-1');
        expect(
          open.reasonCode,
          DisputeReasonCode.counterpartyUnresponsiveAfterConfirmation,
        );
        expect(open.status, DisputeStatus.open);
        expect(open.status.isActive, isTrue);
        expect(open.openedByMe, isTrue);

        final resolved = ExchangeDisputeSummary.fromJson({
          'id': 'disp-2',
          'reason_code': 'amount_mismatch',
          'description': 'Difference noted at venue.',
          'status': 'resolved_cancelled',
          'opened_by_me': false,
          'resolution_summary': 'Cancelled cleanly and capacity released.',
          'resolved_at': '2026-12-09T12:00:00.000Z',
          'created_at': '2026-12-09T10:00:00.000Z',
          'updated_at': '2026-12-09T12:00:00.000Z',
        });

        expect(resolved.reasonCode, DisputeReasonCode.amountMismatch);
        expect(resolved.status, DisputeStatus.resolvedCancelled);
        expect(resolved.status.isResolved, isTrue);
        expect(resolved.openedByMe, isFalse);
        expect(resolved.resolutionSummary, contains('released'));
      },
    );

    test(
      'DisputeValidator enforces normalized 10..2000 character descriptions',
      () {
        expect(DisputeValidator.validateDescription('  short  '), isNotNull);
        expect(DisputeValidator.validateDescription('x\n\t' * 3), isNotNull);
        expect(
          DisputeValidator.validateDescription(
            'Valid description >= 10 chars.',
          ),
          isNull,
        );
        expect(DisputeValidator.validateDescription('x' * 2001), isNotNull);
      },
    );

    test('MatchAllocationSummary enforces dispute guards across states', () {
      final now = DateTime.utc(2026, 12, 9, 12, 0);

      final reserved = MatchAllocationSummary(
        id: 'alloc-res',
        allocatedAmountPaise: 200000,
        status: 'reserved',
        cashProviderIntentId: 'c1',
        upiProviderIntentId: 'u1',
        viewerIsCashProvider: true,
        reservedAt: now.subtract(const Duration(minutes: 10)),
        reservationExpiresAt: now.add(const Duration(hours: 1)),
      );
      expect(reserved.canOpenDisputeAt(now), isFalse);

      final inProgress = MatchAllocationSummary(
        id: 'alloc-inprog',
        allocatedAmountPaise: 200000,
        status: 'in_progress',
        cashProviderIntentId: 'c1',
        upiProviderIntentId: 'u1',
        viewerIsCashProvider: true,
        reservedAt: now.subtract(const Duration(hours: 10)),
        reservationExpiresAt: now.subtract(const Duration(hours: 8)),
        cashProviderConfirmedAt: now.subtract(const Duration(hours: 5)),
        viewerHasConfirmed: true,
        peerHasConfirmed: false,
      );
      expect(inProgress.canOpenDisputeAt(now), isTrue);

      final disputed = MatchAllocationSummary(
        id: 'alloc-disp',
        allocatedAmountPaise: 200000,
        status: 'disputed',
        cashProviderIntentId: 'c1',
        upiProviderIntentId: 'u1',
        viewerIsCashProvider: true,
        reservedAt: now.subtract(const Duration(hours: 2)),
        reservationExpiresAt: now.add(const Duration(hours: 1)),
        viewerHasConfirmed: false,
        peerHasConfirmed: true,
      );
      expect(disputed.isDisputed, isTrue);
      expect(disputed.isConversationReadOnly, isTrue);
      expect(disputed.canConfirmCompletionAt(now), isFalse);
      expect(disputed.canCancelAt(now), isFalse);
      expect(disputed.canOpenDisputeAt(now), isFalse);
    });

    test('Repository maps Batch 2 dispute PostgREST errors safely', () {
      final repo = _TestableDisputeMatchingRepository();
      final cases = <String, String>{
        'DISPUTE_ALREADY_EXISTS: Duplicate': 'dispute_already_exists',
        'DISPUTE_NOT_ALLOWED: Bad status': 'dispute_not_allowed',
        'INVALID_DISPUTE_REASON: Bad reason': 'invalid_dispute_reason',
        'INVALID_DISPUTE_DESCRIPTION: Short': 'invalid_dispute_description',
      };
      for (final entry in cases.entries) {
        final mapped = repo.mapPostgrestError(
          PostgrestException(message: entry.key, code: 'P0001'),
        );
        expect(mapped, isA<ValidationException>());
        expect(mapped.code, entry.value);
      }
    });
  });

  group('Stage 4.39 Batch 2 Provider & Detail UI Dispute Flow', () {
    test(
      'MatchesNotifier validates locally, blocks double submission, and freezes allocation in disputed state',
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
        final inProgRecord = FakeMatchingRepository.createRecord(
          id: 'mr-disp-flow',
          status: MatchRequestStatus.convertedToAllocation,
          allocation: MatchAllocationSummary(
            id: 'alloc-disp-flow',
            allocatedAmountPaise: 300000,
            status: 'in_progress',
            cashProviderIntentId: 'c1',
            upiProviderIntentId: 'u1',
            viewerIsCashProvider: true,
            reservedAt: now.subtract(const Duration(hours: 2)),
            reservationExpiresAt: now.add(const Duration(hours: 1)),
            cashProviderConfirmedAt: now.subtract(const Duration(minutes: 30)),
            viewerHasConfirmed: true,
            peerHasConfirmed: false,
            exchangeSession: ExchangeSession(
              id: 'sess-disp-flow',
              allocationId: 'alloc-disp-flow',
              status: ExchangeSessionStatus.awaitingDualConfirmation,
              rawStatus: 'awaiting_dual_confirmation',
              scheduledMeetAt: now.subtract(const Duration(minutes: 45)),
              createdAt: now.subtract(const Duration(hours: 2)),
              updatedAt: now.subtract(const Duration(minutes: 30)),
            ),
          ),
        );
        final matchingRepo = FakeMatchingRepository(seed: [inProgRecord])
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
        addTearDown(subMatches.close);
        for (
          var i = 0;
          i < 20 && !container.read(matchesProvider).hasLoaded;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }

        // Invalid short description blocked client-side before RPC
        final tooShort = await container
            .read(matchesProvider.notifier)
            .openExchangeDispute(
              allocationId: 'alloc-disp-flow',
              reasonCode: DisputeReasonCode.amountMismatch,
              description: 'short',
            );
        expect(tooShort, isNull);
        expect(matchingRepo.openDisputeCallCount, 0);

        // Concurrent calls with identical notifier guard: only first executes
        final f1 = container
            .read(matchesProvider.notifier)
            .openExchangeDispute(
              allocationId: 'alloc-disp-flow',
              reasonCode:
                  DisputeReasonCode.counterpartyUnresponsiveAfterConfirmation,
              description:
                  'Handed over cash at Metro Gate; peer stopped responding for 30 minutes.',
              idempotencyKey: 'idem-dispute-1',
            );
        final f2 = container
            .read(matchesProvider.notifier)
            .openExchangeDispute(
              allocationId: 'alloc-disp-flow',
              reasonCode:
                  DisputeReasonCode.counterpartyUnresponsiveAfterConfirmation,
              description:
                  'Handed over cash at Metro Gate; peer stopped responding for 30 minutes.',
              idempotencyKey: 'idem-dispute-1',
            );

        final res1 = await f1;
        final res2 = await f2;
        expect(res1, isNotNull);
        expect(res2, isNull);
        expect(matchingRepo.openDisputeCallCount, 1);
        expect(res1!.allocation!.isDisputed, isTrue);
        expect(
          res1.allocation!.exchangeSession?.status,
          ExchangeSessionStatus.disputed,
        );
        expect(res1.allocation!.dispute?.status, DisputeStatus.open);
        expect(res1.allocation!.isConversationReadOnly, isTrue);
        expect(res1.allocation!.canConfirmCompletionAt(now), isFalse);
      },
    );

    testWidgets(
      'Detail screen lets participant open dispute on meeting_confirmed, locks completion, and shows read-only chat notice',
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
        final confirmedRecord = FakeMatchingRepository.createRecord(
          id: 'mr-disp-ui',
          status: MatchRequestStatus.convertedToAllocation,
          allocation: MatchAllocationSummary(
            id: 'alloc-disp-ui',
            allocatedAmountPaise: 250000,
            status: 'meeting_confirmed',
            cashProviderIntentId: 'my-cash',
            upiProviderIntentId: 'peer-upi',
            viewerIsCashProvider: true,
            reservedAt: now.subtract(const Duration(minutes: 30)),
            reservationExpiresAt: now.add(const Duration(hours: 1)),
            viewerHasConfirmed: false,
            peerHasConfirmed: false,
            exchangeSession: ExchangeSession(
              id: 'sess-disp-ui',
              allocationId: 'alloc-disp-ui',
              status: ExchangeSessionStatus.meetingAgreed,
              rawStatus: 'meeting_agreed',
              scheduledMeetAt: now.add(const Duration(minutes: 30)),
              createdAt: now.subtract(const Duration(minutes: 30)),
              updatedAt: now.subtract(const Duration(minutes: 20)),
            ),
          ),
        );
        final matchingRepo = FakeMatchingRepository(seed: [confirmedRecord]);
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
              home: const MatchRequestDetailScreen(requestId: 'mr-disp-ui'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Confirm Exchange Completed'), findsOneWidget);
        final openDisputeBtn = find.text('Open Dispute');
        expect(openDisputeBtn, findsOneWidget);
        await tester.ensureVisible(openDisputeBtn);
        await tester.tap(openDisputeBtn);
        await tester.pumpAndSettle();

        expect(find.text('Open Exchange Dispute'), findsOneWidget);

        // Short validation error rejects submission
        await tester.enterText(find.byType(TextFormField), 'Short');
        await tester.ensureVisible(find.text('Submit Dispute for Review'));
        await tester.tap(find.text('Submit Dispute for Review'));
        await tester.pumpAndSettle();
        expect(find.textContaining('at least 10 characters'), findsOneWidget);
        expect(matchingRepo.openDisputeCallCount, 0);

        // Valid factual description opens dispute cleanly
        await tester.enterText(
          find.byType(TextFormField),
          'Peer did not arrive at Metro Gate 30 minutes after scheduled time.',
        );
        await tester.ensureVisible(find.text('Submit Dispute for Review'));
        await tester.tap(find.text('Submit Dispute for Review'));
        await tester.pumpAndSettle();

        expect(matchingRepo.openDisputeCallCount, 1);
        expect(
          find.descendant(
            of: find.byType(MatchStatusBadge),
            matching: find.text('Disputed'),
          ),
          findsOneWidget,
        );
        expect(find.text('Open — Pending moderator review'), findsOneWidget);
        expect(find.textContaining('read-only mode'), findsWidgets);
        expect(find.text('Confirm Exchange Completed'), findsNothing);
        expect(find.text('Open Dispute'), findsNothing);
      },
    );
  });

  group('Stage 4.45 Batch 2B UI-01, UI-02 & QA-01', () {
    Widget buildDetailHarness({
      required FakeAuthRepository authRepo,
      required FakeIdentityRepository identityRepo,
      required FakeIntentRepository intentRepo,
      required FakeMatchingRepository matchingRepo,
      required String requestId,
    }) {
      return ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          intentRepositoryProvider.overrideWithValue(intentRepo),
          matchingRepositoryProvider.overrideWithValue(matchingRepo),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: MatchRequestDetailScreen(requestId: requestId),
        ),
      );
    }

    testWidgets(
      'UI-01: dispute error stays scoped inside sheet, clears on dismiss and retry, ignores unrelated provider errors, and preserves duplicate guard',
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
        final confirmedRecord = FakeMatchingRepository.createRecord(
          id: 'mr-ui01',
          status: MatchRequestStatus.convertedToAllocation,
          allocation: MatchAllocationSummary(
            id: 'alloc-ui01',
            allocatedAmountPaise: 200000,
            status: 'meeting_confirmed',
            cashProviderIntentId: 'my-cash',
            upiProviderIntentId: 'peer-upi',
            viewerIsCashProvider: true,
            reservedAt: now.subtract(const Duration(minutes: 25)),
            reservationExpiresAt: now.add(const Duration(hours: 2)),
            exchangeSession: ExchangeSession(
              id: 'sess-ui01',
              allocationId: 'alloc-ui01',
              status: ExchangeSessionStatus.meetingAgreed,
              rawStatus: 'meeting_agreed',
              scheduledMeetAt: now.add(const Duration(minutes: 30)),
              createdAt: now.subtract(const Duration(minutes: 25)),
              updatedAt: now.subtract(const Duration(minutes: 15)),
            ),
          ),
        );
        final matchingRepo = FakeMatchingRepository(seed: [confirmedRecord]);
        addTearDown(authRepo.dispose);

        await tester.pumpWidget(
          buildDetailHarness(
            authRepo: authRepo,
            identityRepo: identityRepo,
            intentRepo: intentRepo,
            matchingRepo: matchingRepo,
            requestId: 'mr-ui01',
          ),
        );
        await tester.pumpAndSettle();

        // Trigger an unrelated Matches provider error first (failed completion confirmation)
        matchingRepo.forcedError = const ValidationException(
          'Unrelated coordination failure.',
          code: 'unrelated_error',
        );
        final detailElement = tester.element(
          find.byType(MatchRequestDetailScreen),
        );
        final container = ProviderScope.containerOf(detailElement);
        await container
            .read(matchesProvider.notifier)
            .confirmExchangeCompletion(allocationId: 'alloc-ui01');
        await tester.pumpAndSettle();
        expect(find.text('Unrelated coordination failure.'), findsOneWidget);

        // Open dispute sheet: unrelated error must NOT render inside sheet, nor be cleared on detail screen
        await tester.ensureVisible(find.text('Open Dispute'));
        await tester.tap(find.text('Open Dispute'));
        await tester.pumpAndSettle();
        expect(find.byType(OpenDisputeSheet), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(OpenDisputeSheet),
            matching: find.text('Unrelated coordination failure.'),
          ),
          findsNothing,
        );
        expect(
          container.read(matchesProvider).errorMessage,
          'Unrelated coordination failure.',
        );

        // Submit dispute with a failure -> error renders ONLY inside OpenDisputeSheet
        matchingRepo.forcedError = const NetworkException(
          'Dispute network timeout.',
          code: 'timeout',
        );
        await tester.enterText(
          find.descendant(
            of: find.byType(OpenDisputeSheet),
            matching: find.byType(TextFormField),
          ),
          'Peer did not arrive at the agreed landmark gate.',
        );
        await tester.ensureVisible(find.text('Submit Dispute for Review'));
        await tester.tap(find.text('Submit Dispute for Review'));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(OpenDisputeSheet),
            matching: find.text('Dispute network timeout.'),
          ),
          findsOneWidget,
        );
        // Dispute error does NOT overwrite or clear the unrelated provider error
        expect(
          container.read(matchesProvider).errorMessage,
          'Unrelated coordination failure.',
        );
        expect(
          find.descendant(
            of: find.byType(MatchRequestDetailScreen),
            matching: find.text('Dispute network timeout.'),
          ),
          findsNothing,
        );
        // Clearing unrelated error leaves zero dispute error on detail screen while sheet keeps local error
        container.read(matchesProvider.notifier).clearError();
        await tester.pumpAndSettle();
        expect(find.text('Unrelated coordination failure.'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(OpenDisputeSheet),
            matching: find.text('Dispute network timeout.'),
          ),
          findsOneWidget,
        );
        expect(container.read(matchesProvider).errorMessage, isNull);

        // Starting a new submission clears the previous local error while loading,
        // and double-tapping cannot fire duplicate RPC calls.
        matchingRepo.forcedError = const NetworkException(
          'Second transient failure.',
          code: 'timeout',
        );
        matchingRepo.artificialDelay = const Duration(milliseconds: 80);
        await tester.tap(find.text('Submit Dispute for Review'));
        await tester.pump(const Duration(milliseconds: 10));
        expect(find.text('Dispute network timeout.'), findsNothing);
        await tester.tap(
          find.descendant(
            of: find.byType(OpenDisputeSheet),
            matching: find.byType(LexPrimaryButton),
          ),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        expect(matchingRepo.openDisputeCallCount, 2);
        expect(
          find.descendant(
            of: find.byType(OpenDisputeSheet),
            matching: find.text('Second transient failure.'),
          ),
          findsOneWidget,
        );

        // Dismiss sheet and verify stale local error is gone from both detail screen and reopened sheet
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.byType(OpenDisputeSheet), findsNothing);
        expect(find.text('Second transient failure.'), findsNothing);

        await tester.ensureVisible(find.text('Open Dispute'));
        await tester.tap(find.text('Open Dispute'));
        await tester.pumpAndSettle();
        expect(find.text('Second transient failure.'), findsNothing);

        // Succeeding submission still pops sheet and transitions detail screen cleanly
        matchingRepo.forcedError = null;
        matchingRepo.artificialDelay = Duration.zero;
        await tester.enterText(
          find.descendant(
            of: find.byType(OpenDisputeSheet),
            matching: find.byType(TextFormField),
          ),
          'Peer did not arrive at the agreed landmark gate.',
        );
        await tester.ensureVisible(find.text('Submit Dispute for Review'));
        await tester.tap(find.text('Submit Dispute for Review'));
        await tester.pumpAndSettle();

        expect(find.byType(OpenDisputeSheet), findsNothing);
        expect(find.text('Open — Pending moderator review'), findsOneWidget);
      },
    );

    testWidgets(
      'UI-02: resolved_completed shows completed moderator copy with no pending-confirmation text',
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
        final resolvedCompletedRecord = FakeMatchingRepository.createRecord(
          id: 'mr-res-completed',
          status: MatchRequestStatus.convertedToAllocation,
          allocation: MatchAllocationSummary(
            id: 'alloc-res-completed',
            allocatedAmountPaise: 300000,
            status: 'resolved_completed',
            cashProviderIntentId: 'my-cash',
            upiProviderIntentId: 'peer-upi',
            viewerIsCashProvider: true,
            reservedAt: now.subtract(const Duration(hours: 3)),
            reservationExpiresAt: now.subtract(const Duration(hours: 1)),
            completedAt: now.subtract(const Duration(minutes: 10)),
            cashProviderConfirmedAt: now.subtract(const Duration(minutes: 30)),
            upiProviderConfirmedAt: null,
            viewerHasConfirmed: true,
            peerHasConfirmed: false,
            exchangeSession: ExchangeSession(
              id: 'sess-res-completed',
              allocationId: 'alloc-res-completed',
              status: ExchangeSessionStatus.completed,
              rawStatus: 'completed',
              scheduledMeetAt: now.subtract(const Duration(hours: 2)),
              createdAt: now.subtract(const Duration(hours: 3)),
              updatedAt: now.subtract(const Duration(minutes: 10)),
            ),
            dispute: ExchangeDisputeSummary(
              id: 'disp-res-completed',
              reasonCode:
                  DisputeReasonCode.counterpartyUnresponsiveAfterConfirmation,
              rawReasonCode: 'counterparty_unresponsive_after_confirmation',
              description: 'Cash handed over; peer never tapped confirm.',
              status: DisputeStatus.resolvedCompleted,
              rawStatus: 'resolved_completed',
              openedByMe: true,
              resolutionSummary: 'Evidence verified and marked completed.',
              resolvedAt: now.subtract(const Duration(minutes: 10)),
              createdAt: now.subtract(const Duration(minutes: 25)),
              updatedAt: now.subtract(const Duration(minutes: 10)),
            ),
          ),
        );
        final matchingRepo = FakeMatchingRepository(
          seed: [resolvedCompletedRecord],
        );
        addTearDown(authRepo.dispose);

        await tester.pumpWidget(
          buildDetailHarness(
            authRepo: authRepo,
            identityRepo: identityRepo,
            intentRepo: intentRepo,
            matchingRepo: matchingRepo,
            requestId: 'mr-res-completed',
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(MatchStatusBadge),
            matching: find.text('Exchange resolved (completed)'),
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            'Dispute resolved as completed by moderation. Reserved capacity has been finalized.',
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            'Exchange Resolved as Completed — Reserved capacity finalized on the server.',
          ),
          findsOneWidget,
        );
        expect(
          find.text('Not required (resolved by moderator)'),
          findsOneWidget,
        );

        // Must never claim independent dual confirmation or show pending confirmation prompts
        expect(
          find.textContaining(
            'Both participants independently confirmed completion',
          ),
          findsNothing,
        );
        expect(find.text('Pending your confirmation'), findsNothing);
        expect(find.textContaining('Waiting for LEX-'), findsNothing);
        expect(find.text('Confirm Exchange Completed'), findsNothing);
      },
    );

    testWidgets(
      'UI-02: normal awaiting_dual_confirmation preserves pending confirmation state',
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
        final awaitingRecord = FakeMatchingRepository.createRecord(
          id: 'mr-awaiting-dual',
          status: MatchRequestStatus.convertedToAllocation,
          allocation: MatchAllocationSummary(
            id: 'alloc-awaiting-dual',
            allocatedAmountPaise: 250000,
            status: 'in_progress',
            cashProviderIntentId: 'my-cash',
            upiProviderIntentId: 'peer-upi',
            viewerIsCashProvider: true,
            reservedAt: now.subtract(const Duration(hours: 1)),
            reservationExpiresAt: now.add(const Duration(hours: 1)),
            upiProviderConfirmedAt: now.subtract(const Duration(minutes: 5)),
            viewerHasConfirmed: false,
            peerHasConfirmed: true,
            exchangeSession: ExchangeSession(
              id: 'sess-awaiting-dual',
              allocationId: 'alloc-awaiting-dual',
              status: ExchangeSessionStatus.awaitingDualConfirmation,
              rawStatus: 'awaiting_dual_confirmation',
              scheduledMeetAt: now.subtract(const Duration(minutes: 15)),
              createdAt: now.subtract(const Duration(hours: 1)),
              updatedAt: now.subtract(const Duration(minutes: 5)),
            ),
          ),
        );
        final matchingRepo = FakeMatchingRepository(seed: [awaitingRecord]);
        addTearDown(authRepo.dispose);

        await tester.pumpWidget(
          buildDetailHarness(
            authRepo: authRepo,
            identityRepo: identityRepo,
            intentRepo: intentRepo,
            matchingRepo: matchingRepo,
            requestId: 'mr-awaiting-dual',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Pending your confirmation'), findsOneWidget);
        expect(find.text('Confirm Exchange Completed'), findsOneWidget);
        expect(find.text('Not required (resolved by moderator)'), findsNothing);
      },
    );

    testWidgets(
      'UI-02: resolved_cancelled retains cancelled representation and hides completion card',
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
        final resolvedCancelledRecord = FakeMatchingRepository.createRecord(
          id: 'mr-res-cancelled',
          status: MatchRequestStatus.convertedToAllocation,
          allocation: MatchAllocationSummary(
            id: 'alloc-res-cancelled',
            allocatedAmountPaise: 200000,
            status: 'resolved_cancelled',
            cashProviderIntentId: 'my-cash',
            upiProviderIntentId: 'peer-upi',
            viewerIsCashProvider: true,
            reservedAt: now.subtract(const Duration(hours: 3)),
            reservationExpiresAt: now.subtract(const Duration(hours: 1)),
            cancelledAt: now.subtract(const Duration(minutes: 10)),
            cancellationReason: 'Cancelled cleanly by moderation.',
            exchangeSession: ExchangeSession(
              id: 'sess-res-cancelled',
              allocationId: 'alloc-res-cancelled',
              status: ExchangeSessionStatus.cancelled,
              rawStatus: 'cancelled',
              scheduledMeetAt: now.subtract(const Duration(hours: 2)),
              createdAt: now.subtract(const Duration(hours: 3)),
              updatedAt: now.subtract(const Duration(minutes: 10)),
            ),
            dispute: ExchangeDisputeSummary(
              id: 'disp-res-cancelled',
              reasonCode: DisputeReasonCode.counterpartyNoShow,
              rawReasonCode: 'counterparty_no_show',
              description: 'Counterparty did not show up.',
              status: DisputeStatus.resolvedCancelled,
              rawStatus: 'resolved_cancelled',
              openedByMe: true,
              resolutionSummary: 'Cancelled cleanly by moderation.',
              resolvedAt: now.subtract(const Duration(minutes: 10)),
              createdAt: now.subtract(const Duration(minutes: 25)),
              updatedAt: now.subtract(const Duration(minutes: 10)),
            ),
          ),
        );
        final matchingRepo = FakeMatchingRepository(
          seed: [resolvedCancelledRecord],
        );
        addTearDown(authRepo.dispose);

        await tester.pumpWidget(
          buildDetailHarness(
            authRepo: authRepo,
            identityRepo: identityRepo,
            intentRepo: intentRepo,
            matchingRepo: matchingRepo,
            requestId: 'mr-res-cancelled',
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(MatchStatusBadge),
            matching: find.text('Cancelled (resolved)'),
          ),
          findsOneWidget,
        );
        expect(
          find.text('Dispute resolved: Resolved — Cancelled & released.'),
          findsOneWidget,
        );
        expect(find.text('Cancelled cleanly by moderation.'), findsWidgets);
        expect(find.text('Exchange Completion'), findsNothing);
      },
    );
  });
}

class _TestableDisputeMatchingRepository extends SupabaseMatchingRepository {
  _TestableDisputeMatchingRepository()
    : super(
        bootstrapResult: const SupabaseBootstrapResult(
          status: SupabaseBootstrapStatus.unconfigured,
          message: 'Unconfigured for unit test',
        ),
      );
}
