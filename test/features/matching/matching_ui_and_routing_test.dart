import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/discovery/data/discovery_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/intents/domain/liquidity_intent.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/matching/domain/match_request.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../discovery/discovery_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import 'matching_provider_and_flow_test.dart';

void main() {
  testWidgets(
    'End-to-end match request flow: discover -> send match request -> detail withdraw -> incoming accept creates reserved allocation',
    (tester) async {
      final now = DateTime.now().toUtc();
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
          displayName: 'Aarav S',
          preferredCity: 'Bengaluru',
        ),
      );
      final myCashIntent = LiquidityIntent(
        id: 'my-cash-1',
        haveType: LiquidityType.cash,
        needType: LiquidityType.upi,
        requestedAmountPaise: 500000,
        reservedAmountPaise: 0,
        completedAmountPaise: 0,
        remainingAmountPaise: 500000,
        areaLabel: 'Indiranagar, Bengaluru',
        approxGeohash: 'tdr1y9',
        discoveryRadiusMeters: 5000,
        availableFrom: now,
        availableUntil: now.add(const Duration(hours: 24)),
        status: IntentStatus.active,
        version: 1,
        createdAt: now,
        updatedAt: now,
      );
      final intentRepo = FakeIntentRepository(initialIntents: [myCashIntent]);
      final discoveryRepo = FakeDiscoveryRepository(
        seed: [
          FakeDiscoveryRepository.createCandidate(
            intentId: 'cand-upi-1',
            publicId: 'LEX-222AAA',
            displayName: 'Meera',
            haveType: LiquidityType.upi,
            availableAmountPaise: 400000,
          ),
        ],
      );
      final incoming = FakeMatchingRepository.createRecord(
        id: 'mr-incoming-1',
        viewerRole: MatchViewerRole.target,
        requesterIntentId: 'peer-upi-9',
        targetIntentId: 'my-cash-1',
        requesterHaveType: LiquidityType.upi,
        targetHaveType: LiquidityType.cash,
        proposedAmountPaise: 200000,
        counterpartyPublicId: 'LEX-999ZZZ',
        counterpartyDisplayName: 'Kiran',
      );
      final matchingRepo = FakeMatchingRepository(seed: [incoming]);
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
            discoveryRepositoryProvider.overrideWithValue(discoveryRepo),
            matchingRepositoryProvider.overrideWithValue(matchingRepo),
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
          ],
          child: const LocalExchangeApp(),
        ),
      );

      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      // 1. Discover compatible intent and send match request via sheet
      final discoverCta = find.text('Discover Compatible Intents');
      await tester.ensureVisible(discoverCta);
      await tester.tap(discoverCta);
      await tester.pumpAndSettle();

      final requestMatchBtn = find.text('Request Match');
      await tester.ensureVisible(requestMatchBtn);
      await tester.tap(requestMatchBtn);
      await tester.pumpAndSettle();

      expect(find.text('Send Match Request to LEX-222AAA'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Proposed Match Amount (INR)'),
        '3000',
      );
      await tester.ensureVisible(find.text('Send Match Request'));
      await tester.tap(find.text('Send Match Request'));
      await tester.pumpAndSettle();

      // Navigated to MatchRequestDetailScreen -> Withdraw Request
      expect(find.text('Match Request Details'), findsOneWidget);
      expect(find.text('₹3,000'), findsOneWidget);
      await tester.ensureVisible(find.text('Withdraw Request'));
      await tester.tap(find.text('Withdraw Request'));
      await tester.pumpAndSettle();
      expect(find.text('Withdrawn'), findsOneWidget);

      // Navigate back to Home then open Matches tab
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Matches'));
      await tester.pumpAndSettle();

      expect(find.text('Incoming (1)'), findsOneWidget);
      expect(find.textContaining('LEX-999ZZZ'), findsOneWidget);

      // Accept incoming request via confirmation dialog -> moves to Allocations with Reserved badge
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(find.text('Accept Match & Reserve Capacity?'), findsOneWidget);
      await tester.tap(find.text('Confirm Accept'));
      await tester.pumpAndSettle();

      expect(find.text('Incoming (0)'), findsOneWidget);
      expect(find.text('Allocations (2)'), findsOneWidget);
      await tester.tap(find.text('Allocations (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Match reserved'), findsOneWidget);
    },
  );

  testWidgets(
    'Phase 5 lifecycle UI: overdue request card, hold cancel confirmation dialog, and expired hold display',
    (tester) async {
      final now = DateTime.now().toUtc();
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
          displayName: 'Aarav S',
          preferredCity: 'Bengaluru',
        ),
      );
      final intentRepo = FakeIntentRepository();

      final overdueRequest = FakeMatchingRepository.createRecord(
        id: 'mr-overdue-ui',
        viewerRole: MatchViewerRole.target,
        requesterIntentId: 'peer-upi-1',
        targetIntentId: 'my-cash-1',
        requesterHaveType: LiquidityType.upi,
        targetHaveType: LiquidityType.cash,
        proposedAmountPaise: 150000,
        counterpartyPublicId: 'LEX-111OVR',
        counterpartyDisplayName: 'Rohan',
        expiresAt: now.subtract(const Duration(minutes: 10)),
      );

      final activeHoldRequest = MatchRequestRecord(
        id: 'mr-active-hold-ui',
        viewerRole: MatchViewerRole.requester,
        requesterIntentId: 'my-cash-1',
        targetIntentId: 'peer-upi-2',
        proposedAmountPaise: 250000,
        status: MatchRequestStatus.convertedToAllocation,
        expiresAt: now.subtract(const Duration(minutes: 5)),
        respondedAt: now.subtract(const Duration(minutes: 10)),
        createdAt: now.subtract(const Duration(minutes: 15)),
        updatedAt: now.subtract(const Duration(minutes: 10)),
        requesterHaveType: LiquidityType.cash,
        requesterNeedType: LiquidityType.upi,
        requesterAreaLabel: 'Indiranagar',
        targetHaveType: LiquidityType.upi,
        targetNeedType: LiquidityType.cash,
        targetAreaLabel: 'Koramangala',
        counterpartyPublicId: 'LEX-222ACT',
        counterpartyDisplayName: 'Meera',
        counterpartyPreferredCity: 'Bengaluru',
        counterpartyReliabilityTier: ReliabilityTier.trusted,
        counterpartyCompletedExchanges: 3,
        allocation: MatchAllocationSummary(
          id: 'alloc-active-ui',
          allocatedAmountPaise: 250000,
          status: 'reserved',
          cashProviderIntentId: 'my-cash-1',
          upiProviderIntentId: 'peer-upi-2',
          viewerIsCashProvider: true,
          reservedAt: now.subtract(const Duration(minutes: 10)),
          reservationExpiresAt: now.add(const Duration(minutes: 90)),
        ),
      );

      final expiredHoldRequest = MatchRequestRecord(
        id: 'mr-expired-hold-ui',
        viewerRole: MatchViewerRole.target,
        requesterIntentId: 'peer-upi-3',
        targetIntentId: 'my-cash-1',
        proposedAmountPaise: 180000,
        status: MatchRequestStatus.convertedToAllocation,
        expiresAt: now.subtract(const Duration(hours: 3)),
        respondedAt: now.subtract(const Duration(hours: 3)),
        createdAt: now.subtract(const Duration(hours: 4)),
        updatedAt: now.subtract(const Duration(hours: 3)),
        requesterHaveType: LiquidityType.upi,
        requesterNeedType: LiquidityType.cash,
        requesterAreaLabel: 'HSR Layout',
        targetHaveType: LiquidityType.cash,
        targetNeedType: LiquidityType.upi,
        targetAreaLabel: 'Indiranagar',
        counterpartyPublicId: 'LEX-333EXP',
        counterpartyDisplayName: 'Vikram',
        counterpartyPreferredCity: 'Bengaluru',
        counterpartyReliabilityTier: ReliabilityTier.trusted,
        counterpartyCompletedExchanges: 4,
        allocation: MatchAllocationSummary(
          id: 'alloc-expired-ui',
          allocatedAmountPaise: 180000,
          status: 'reserved',
          cashProviderIntentId: 'my-cash-1',
          upiProviderIntentId: 'peer-upi-3',
          viewerIsCashProvider: true,
          reservedAt: now.subtract(const Duration(hours: 3)),
          reservationExpiresAt: now.subtract(const Duration(minutes: 10)),
        ),
      );

      final matchingRepo = FakeMatchingRepository(
        seed: [overdueRequest, activeHoldRequest, expiredHoldRequest],
      );
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
            matchingRepositoryProvider.overrideWithValue(matchingRepo),
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
          ],
          child: const LocalExchangeApp(),
        ),
      );

      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Matches'));
      await tester.pumpAndSettle();

      expect(find.text('Incoming (0)'), findsOneWidget);
      expect(find.text('Outgoing (0)'), findsOneWidget);
      expect(find.text('Allocations (3)'), findsOneWidget);
      await tester.tap(find.text('Allocations (3)'));
      await tester.pumpAndSettle();
      expect(find.text('Expired'), findsOneWidget);
      expect(find.text('Match reserved'), findsOneWidget);

      // Inspect overdue pending request detail: no Accept/Decline/Withdraw buttons
      await tester.tap(find.textContaining('LEX-111OVR'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('This match request has expired'),
        findsOneWidget,
      );
      expect(find.text('Accept Match Request'), findsNothing);
      expect(find.text('Withdraw Request'), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();

      // Scroll to expired hold card -> verify Hold Expired badge & Cancel button hidden in detail
      final listScrollable = find.descendant(
        of: find.byType(RefreshIndicator),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.textContaining('LEX-333EXP'),
        200,
        scrollable: listScrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('Match expired'), findsOneWidget);
      await tester.tap(find.textContaining('LEX-333EXP'));
      await tester.pumpAndSettle();
      expect(find.text('Match expired'), findsWidgets);
      expect(find.text('Cancel & Release Reservation'), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();

      // Scroll to active hold card -> detail -> dialog -> Keep Hold -> Confirm Cancel
      await tester.scrollUntilVisible(
        find.textContaining('LEX-222ACT'),
        -200,
        scrollable: listScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('LEX-222ACT'));
      await tester.pumpAndSettle();
      expect(find.text('Availability Hold (Reservation)'), findsOneWidget);
      expect(
        find.textContaining('in-app availability hold only'),
        findsOneWidget,
      );

      final cancelBtn = find.text('Cancel & Release Reservation');
      await tester.ensureVisible(cancelBtn);
      await tester.tap(cancelBtn);
      await tester.pumpAndSettle();

      expect(find.text('Cancel Reservation Hold?'), findsOneWidget);
      await tester.tap(find.text('Keep Hold'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel & Release Reservation'), findsOneWidget);

      await tester.tap(cancelBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Cancelled by cash provider'), findsWidgets);
      expect(find.text('Cancel & Release Reservation'), findsNothing);
    },
  );
}
