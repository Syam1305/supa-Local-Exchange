import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/app/theme/app_theme.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/chat/data/chat_repository.dart';
import 'package:local_exchange/features/chat/domain/chat_message.dart';
import 'package:local_exchange/features/chat/domain/exchange_conversation.dart';
import 'package:local_exchange/features/chat/presentation/exchange_chat_screen.dart';
import 'package:local_exchange/features/discovery/data/discovery_repository.dart';
import 'package:local_exchange/features/discovery/presentation/discover_intents_screen.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/identity_state.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/identity/presentation/identity_provider.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/intents/domain/liquidity_intent.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/matching/domain/match_request.dart';
import 'package:local_exchange/features/matching/presentation/match_request_detail_screen.dart';
import 'package:local_exchange/features/trust/data/trust_repository.dart';
import 'package:local_exchange/features/trust/domain/blocked_user.dart';
import 'package:local_exchange/features/trust/domain/user_report.dart';
import 'package:local_exchange/features/trust/presentation/blocked_users_screen.dart';
import 'package:local_exchange/features/trust/presentation/trust_provider.dart';
import 'package:local_exchange/features/trust/presentation/widgets/submit_report_sheet.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../chat/chat_repository_and_provider_test.dart';
import '../discovery/discovery_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import '../matching/matching_provider_and_flow_test.dart';
import 'trust_provider_test.dart';

Widget _settledApp(Widget child) {
  return MaterialApp(
    home: Consumer(
      builder: (context, ref, _) {
        final identityState = ref.watch(identityProvider);
        if (identityState.status != IdentityProvisioningStatus.ready) {
          return const Scaffold(body: SizedBox.shrink());
        }
        return child;
      },
    ),
  );
}

void main() {
  testWidgets(
    'BlockedUsersScreen displays blocked users without internal UUIDs, handles unblock confirmation, and handles empty/error states',
    (tester) async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
        ),
      );
      final trustRepo = FakeTrustRepository(
        initialBlockedUsers: [
          BlockedUser(
            blockId: '99999999-9999-4999-8999-999999999999',
            blockedPublicId: 'LEX-234567',
            blockedDisplayName: 'Kiran R',
            reason: 'Repeated off-app requests',
            createdAt: DateTime.utc(2026, 12, 22, 10, 0),
          ),
        ],
      );
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            trustRepositoryProvider.overrideWithValue(trustRepo),
          ],
          child: const MaterialApp(home: BlockedUsersScreen()),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Kiran R'), findsOneWidget);
      expect(find.text('LEX-234567'), findsOneWidget);
      expect(find.textContaining('Repeated off-app requests'), findsOneWidget);
      expect(
        find.textContaining('99999999-9999-4999-8999-999999999999'),
        findsNothing,
      );

      // Tap Unblock -> cancel keeps item
      await tester.tap(find.text('Unblock'));
      await tester.pumpAndSettle();
      expect(find.text('Unblock User?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Kiran R'), findsOneWidget);

      // Tap Unblock -> confirm unblocks and shows empty state
      await tester.tap(find.text('Unblock'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Unblock'),
        ),
      );
      await tester.pumpAndSettle();

      expect(trustRepo.unblockCalls, 1);
      expect(trustRepo.lastUnblockedPublicId, 'LEX-234567');
      expect(find.text('No Blocked Users'), findsOneWidget);

      // Error state + retry
      trustRepo.fetchBlockedError = const NetworkException(
        'Offline error',
        code: 'network_error',
      );
      await tester.tap(find.byIcon(Icons.refresh_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Could Not Load Blocked Users'), findsOneWidget);
      expect(find.text('Offline error'), findsOneWidget);
    },
  );

  testWidgets(
    'SubmitReportSheet validates description, shows all 6 categories, and handles loading/success',
    (tester) async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
        ),
      );
      final trustRepo = FakeTrustRepository()..reportGate = Completer<void>();
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            trustRepositoryProvider.overrideWithValue(trustRepo),
          ],
          child: _settledApp(
            const Scaffold(
              body: SubmitReportSheet(
                reportedPublicId: 'LEX-345678',
                counterpartyDisplayName: 'Meera K',
                allocationId: 'alloc-report-1',
                conversationId: 'conv-report-1',
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      for (final category in ReportCategory.values) {
        expect(find.text(category.label), findsOneWidget);
      }

      await tester.tap(find.text(ReportCategory.suspectedFraud.label));
      await tester.pumpAndSettle();

      final submitBtn = find.text('Submit Safety Report');
      await tester.enterText(find.byType(TextFormField), 'short');
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('at least 10 characters'), findsOneWidget);
      expect(trustRepo.submitReportCalls, 0);

      await tester.enterText(
        find.byType(TextFormField),
        'Peer asked for off-app transfer and declined public venue.',
      );
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(trustRepo.submitReportCalls, 1);

      trustRepo.reportGate!.complete();
      await tester.pumpAndSettle();

      expect(find.text('Report Submitted'), findsOneWidget);
      expect(find.textContaining('LEX-345678'), findsOneWidget);
      expect(trustRepo.lastReportCategory, ReportCategory.suspectedFraud);
    },
  );

  testWidgets('SubmitReportSheet surfaces submission failure cleanly', (
    tester,
  ) async {
    final authRepo = FakeAuthRepository(initialSession: createTestSession());
    final identityRepo = FakeIdentityRepository(
      initialIdentity: FakeIdentityRepository.createDefaultIdentity(
        profileCompleted: true,
      ),
    );
    final failingRepo = FakeTrustRepository()
      ..submitReportError = const ValidationException(
        'An active report for this interaction is already under review.',
        code: 'duplicate_open_report',
      );
    addTearDown(authRepo.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          trustRepositoryProvider.overrideWithValue(failingRepo),
        ],
        child: _settledApp(
          const Scaffold(
            body: SubmitReportSheet(
              reportedPublicId: 'LEX-345678',
              counterpartyDisplayName: 'Meera K',
              conversationId: 'conv-report-1',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField),
      'Submitting duplicate report test description.',
    );
    final submitBtn = find.text('Submit Safety Report');
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();
    expect(find.textContaining('already under review'), findsOneWidget);
    expect(find.text('Report Submitted'), findsNothing);
  });

  testWidgets(
    'ExchangeChatScreen disables composer when caller blocked peer while preserving history',
    (tester) async {
      final now = DateTime.utc(2026, 12, 22, 12, 0);
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
        ),
      );
      final trustRepo = FakeTrustRepository();
      final blockedConv = ExchangeConversationSummary(
        id: 'conv-blocked-1',
        allocationId: 'alloc-1',
        matchRequestId: 'mr-1',
        status: ConversationStatus.active,
        allocationStatus: 'reserved',
        allocatedAmountPaise: 200000,
        viewerIsCashProvider: true,
        counterpartyPublicId: 'LEX-888BBB',
        counterpartyDisplayName: 'Kiran R',
        counterpartyPreferredCity: 'Bengaluru',
        counterpartyReliabilityTier: ReliabilityTier.established,
        isCounterpartyBlockedByMe: true,
        createdAt: now,
        updatedAt: now,
      );
      final chatRepo = FakeChatRepository(
        initialConversations: [blockedConv],
        initialMessages: {
          'conv-blocked-1': [
            ChatMessage(
              id: 'msg-1',
              conversationId: 'conv-blocked-1',
              senderPublicId: 'LEX-888BBB',
              isMine: false,
              bodyText: 'Earlier coordination message.',
              clientMessageId: 'cid-1',
              createdAt: now,
            ),
          ],
        },
      );
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            chatRepositoryProvider.overrideWithValue(chatRepo),
            trustRepositoryProvider.overrideWithValue(trustRepo),
          ],
          child: _settledApp(
            const ExchangeChatScreen(conversationId: 'conv-blocked-1'),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Earlier coordination message.'), findsOneWidget);
      expect(find.textContaining('You blocked this user.'), findsOneWidget);
      expect(find.byIcon(Icons.send_rounded), findsNothing);
    },
  );

  testWidgets(
    'ExchangeChatScreen preserves neutral CONVERSATION_UNAVAILABLE error without revealing peer-side block',
    (tester) async {
      final now = DateTime.utc(2026, 12, 22, 12, 0);
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
        ),
      );
      final trustRepo = FakeTrustRepository();
      final unblockedByMeConv = ExchangeConversationSummary(
        id: 'conv-neutral-1',
        allocationId: 'alloc-1',
        matchRequestId: 'mr-1',
        status: ConversationStatus.active,
        allocationStatus: 'reserved',
        allocatedAmountPaise: 200000,
        viewerIsCashProvider: true,
        counterpartyPublicId: 'LEX-888BBB',
        counterpartyDisplayName: 'Kiran R',
        counterpartyPreferredCity: 'Bengaluru',
        counterpartyReliabilityTier: ReliabilityTier.established,
        isCounterpartyBlockedByMe: false,
        createdAt: now,
        updatedAt: now,
      );
      final neutralChatRepo =
          FakeChatRepository(
              initialConversations: [unblockedByMeConv],
              initialMessages: {
                'conv-neutral-1': [
                  ChatMessage(
                    id: 'msg-1',
                    conversationId: 'conv-neutral-1',
                    senderPublicId: 'LEX-888BBB',
                    isMine: false,
                    bodyText: 'Earlier coordination message.',
                    clientMessageId: 'cid-1',
                    createdAt: now,
                  ),
                ],
              },
            )
            ..sendError = const ValidationException(
              'Messaging is unavailable because this exchange is frozen or blocked.',
              code: 'conversation_unavailable',
            );
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            chatRepositoryProvider.overrideWithValue(neutralChatRepo),
            trustRepositoryProvider.overrideWithValue(trustRepo),
          ],
          child: _settledApp(
            const ExchangeChatScreen(conversationId: 'conv-neutral-1'),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.textContaining('You blocked this user.'), findsNothing);
      await tester.enterText(find.byType(TextField), 'Checking availability');
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Messaging is unavailable because this exchange is frozen or blocked.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'MatchRequestDetailScreen disables blocked coordination actions while preserving cancel and dispute',
    (tester) async {
      final now = DateTime.now().toUtc();
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
        ),
      );
      final trustRepo = FakeTrustRepository();
      final alloc = MatchAllocationSummary(
        id: 'alloc-blk-1',
        allocatedAmountPaise: 250000,
        status: 'meeting_confirmed',
        cashProviderIntentId: 'ci-1',
        upiProviderIntentId: 'ui-1',
        viewerIsCashProvider: true,
        reservedAt: now,
        reservationExpiresAt: now.add(const Duration(hours: 2)),
      );
      final blockedMatch = MatchRequestRecord(
        id: 'mr-blk-1',
        viewerRole: MatchViewerRole.target,
        requesterIntentId: 'req-i-1',
        targetIntentId: 'tgt-i-1',
        proposedAmountPaise: 250000,
        status: MatchRequestStatus.convertedToAllocation,
        expiresAt: now.add(const Duration(hours: 1)),
        createdAt: now,
        updatedAt: now,
        requesterHaveType: LiquidityType.upi,
        requesterNeedType: LiquidityType.cash,
        requesterAreaLabel: 'Indiranagar',
        targetHaveType: LiquidityType.cash,
        targetNeedType: LiquidityType.upi,
        targetAreaLabel: 'Indiranagar',
        counterpartyPublicId: 'LEX-777CCC',
        counterpartyDisplayName: 'Riya M',
        counterpartyPreferredCity: 'Bengaluru',
        counterpartyReliabilityTier: ReliabilityTier.established,
        counterpartyCompletedExchanges: 4,
        isCounterpartyBlockedByMe: true,
        allocation: alloc,
      );
      final matchingRepo = FakeMatchingRepository(seed: [blockedMatch]);
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            matchingRepositoryProvider.overrideWithValue(matchingRepo),
            trustRepositoryProvider.overrideWithValue(trustRepo),
          ],
          child: const MaterialApp(
            home: MatchRequestDetailScreen(requestId: 'mr-blk-1'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('You blocked this user.'), findsOneWidget);
      expect(find.text('Confirm Exchange Completed'), findsNothing);
      expect(find.text('Cancel & Release Reservation'), findsOneWidget);
      expect(find.text('Open Dispute'), findsOneWidget);
    },
  );

  testWidgets(
    'Settings navigates cleanly to BlockedUsersScreen and Discovery blocks candidate',
    (tester) async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
        ),
      );
      final discoveryRepo = FakeDiscoveryRepository(
        seed: [
          FakeDiscoveryRepository.createCandidate(
            intentId: 'cand-1',
            publicId: 'LEX-555DDD',
            displayName: 'Vikram P',
          ),
        ],
      );
      final trustRepo = FakeTrustRepository();
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(FakeIntentRepository()),
            discoveryRepositoryProvider.overrideWithValue(discoveryRepo),
            matchingRepositoryProvider.overrideWithValue(
              FakeMatchingRepository(),
            ),
            chatRepositoryProvider.overrideWithValue(FakeChatRepository()),
            trustRepositoryProvider.overrideWithValue(trustRepo),
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
          ],
          child: const LocalExchangeApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      final blockedTile = find.text('Blocked Users');
      await tester.scrollUntilVisible(
        blockedTile,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(blockedTile);
      await tester.pumpAndSettle();

      expect(find.byType(BlockedUsersScreen), findsOneWidget);
      expect(find.text('No Blocked Users'), findsOneWidget);

      // Also test Discovery candidate block dialog
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(FakeIntentRepository()),
            discoveryRepositoryProvider.overrideWithValue(discoveryRepo),
            matchingRepositoryProvider.overrideWithValue(
              FakeMatchingRepository(),
            ),
            chatRepositoryProvider.overrideWithValue(FakeChatRepository()),
            trustRepositoryProvider.overrideWithValue(trustRepo),
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
          ],
          child: const MaterialApp(home: DiscoverIntentsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final safetyMenu = find.byTooltip('Safety Options');
      await tester.ensureVisible(safetyMenu);
      await tester.tap(safetyMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Block User'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Block Vikram P (LEX-555DDD)?'),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Block User'),
        ),
      );
      await tester.pumpAndSettle();

      expect(trustRepo.blockCalls, 1);
      expect(trustRepo.lastBlockedPublicId, 'LEX-555DDD');
    },
  );

  group('SubmitReportSheet SEC-APP-01 lifecycle protection', () {
    Widget buildModalHost({
      required FakeAuthRepository authRepo,
      required FakeIdentityRepository identityRepo,
      required FakeTrustRepository trustRepo,
      required void Function(SubmittedReportSummary?) onResult,
    }) {
      return ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          trustRepositoryProvider.overrideWithValue(trustRepo),
        ],
        child: _settledApp(
          Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    final result = await showSubmitReportSheet(
                      context: context,
                      reportedPublicId: 'LEX-345678',
                      counterpartyDisplayName: 'Meera K',
                      allocationId: 'alloc-report-1',
                      conversationId: 'conv-report-1',
                    );
                    onResult(result);
                  },
                  child: const Text('Open Report Sheet'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets(
      'prevents backdrop, swipe-down, and system-back dismissal while submitting, and preserves idle dismissal',
      (tester) async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
          ),
        );
        final trustRepo = FakeTrustRepository()..reportGate = Completer<void>();
        SubmittedReportSummary? poppedResult;
        addTearDown(authRepo.dispose);

        await tester.pumpWidget(
          buildModalHost(
            authRepo: authRepo,
            identityRepo: identityRepo,
            trustRepo: trustRepo,
            onResult: (result) => poppedResult = result,
          ),
        );
        await tester.pumpAndSettle();

        // Idle state: Close button, backdrop tap, and system back can dismiss cleanly.
        await tester.tap(find.text('Open Report Sheet'));
        await tester.pumpAndSettle();
        expect(find.byType(SubmitReportSheet), findsOneWidget);

        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.byType(SubmitReportSheet), findsNothing);

        await tester.tap(find.text('Open Report Sheet'));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(SubmitReportSheet), findsNothing);

        await tester.tap(find.text('Open Report Sheet'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.byType(SubmitReportSheet), findsNothing);

        // Open again and start an in-flight submission.
        await tester.tap(find.text('Open Report Sheet'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextFormField),
          'Peer repeatedly requested off-app UPI payment.',
        );
        final submitBtn = find.text('Submit Safety Report');
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pump();

        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.text('Submitting safety report...'), findsOneWidget);
        expect(trustRepo.submitReportCalls, 1);

        // 1. Backdrop tap does not dismiss while submitting.
        await tester.tapAt(const Offset(10, 10));
        await tester.pump();
        expect(find.byType(SubmitReportSheet), findsOneWidget);

        // 2. Swipe-down fling does not dismiss while submitting.
        await tester.fling(
          find.byType(SubmitReportSheet),
          const Offset(0, 400),
          1000,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(SubmitReportSheet), findsOneWidget);

        // 3. Android system back does not dismiss while submitting.
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.byType(SubmitReportSheet), findsOneWidget);

        // 4. Close IconButton remains disabled while submitting.
        await tester.tap(find.byTooltip('Close'));
        await tester.pump();
        expect(find.byType(SubmitReportSheet), findsOneWidget);

        // Complete request -> transitions to Report Submitted and Done returns summary.
        trustRepo.reportGate!.complete();
        await tester.pumpAndSettle();

        expect(find.text('Report Submitted'), findsOneWidget);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(find.byType(SubmitReportSheet), findsNothing);
        expect(poppedResult, isNotNull);
        expect(poppedResult!.reportedPublicId, 'LEX-345678');
      },
    );

    testWidgets(
      'reopening sheet during active submission preserves provider state, blocks duplicates, and reflects late success',
      (tester) async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
          ),
        );
        final trustRepo = FakeTrustRepository()..reportGate = Completer<void>();
        SubmittedReportSummary? latestPopped;
        addTearDown(authRepo.dispose);

        await tester.pumpWidget(
          buildModalHost(
            authRepo: authRepo,
            identityRepo: identityRepo,
            trustRepo: trustRepo,
            onResult: (result) => latestPopped = result,
          ),
        );
        await tester.pumpAndSettle();

        // Start a submission inside the modal sheet.
        await tester.tap(find.text('Open Report Sheet'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextFormField),
          'Slow network report submission test description.',
        );
        final submitBtn = find.text('Submit Safety Report');
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pump();
        expect(trustRepo.submitReportCalls, 1);

        // Simulate route closure via non-user navigation while RPC continues in flight.
        final sheetElement = tester.element(find.byType(SubmitReportSheet));
        Navigator.of(sheetElement).pop();
        await tester.pumpAndSettle();
        expect(find.byType(SubmitReportSheet), findsNothing);

        final container = ProviderScope.containerOf(
          tester.element(find.text('Open Report Sheet')),
        );
        expect(container.read(reportSubmissionProvider).isSubmitting, isTrue);

        // Reopen sheet before original request completes.
        await tester.tap(find.text('Open Report Sheet'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byType(SubmitReportSheet), findsOneWidget);
        expect(container.read(reportSubmissionProvider).isSubmitting, isTrue);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.text('Submitting safety report...'), findsOneWidget);

        // Submit button must remain disabled and prevent duplicate requests.
        final submitElevatedBtn = tester.widget<ElevatedButton>(
          find.byType(ElevatedButton).last,
        );
        expect(submitElevatedBtn.onPressed, isNull);
        expect(trustRepo.submitReportCalls, 1);

        // Resolve original in-flight request -> reopened sheet shows Report Submitted.
        trustRepo.reportGate!.complete();
        await tester.pumpAndSettle();

        expect(find.text('Report Submitted'), findsOneWidget);
        expect(find.textContaining('LEX-345678'), findsOneWidget);

        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(latestPopped, isNotNull);
        expect(latestPopped!.reportedPublicId, 'LEX-345678');
      },
    );

    testWidgets(
      'reopening sheet during active submission surfaces late failure and allows clean retry',
      (tester) async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
          ),
        );
        final trustRepo = FakeTrustRepository()
          ..reportGate = Completer<void>()
          ..submitReportError = const NetworkException(
            'Connection timed out.',
            code: 'network_error',
          );
        addTearDown(authRepo.dispose);

        await tester.pumpWidget(
          buildModalHost(
            authRepo: authRepo,
            identityRepo: identityRepo,
            trustRepo: trustRepo,
            onResult: (_) {},
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Report Sheet'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextFormField),
          'Initial attempt before temporary network outage.',
        );
        final submitBtn = find.text('Submit Safety Report');
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pump();
        expect(trustRepo.submitReportCalls, 1);

        // Simulate forced modal pop while still in flight, then reopen.
        Navigator.of(tester.element(find.byType(SubmitReportSheet))).pop();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open Report Sheet'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // Late failure completes -> reopened sheet displays error and unlocks retry.
        trustRepo.reportGate!.complete();
        await tester.pumpAndSettle();

        expect(find.text('Connection timed out.'), findsOneWidget);
        expect(find.text('Report Submitted'), findsNothing);

        // Retry after failure succeeds cleanly.
        trustRepo
          ..reportGate = null
          ..submitReportError = null;
        await tester.enterText(
          find.byType(TextFormField),
          'Retrying safety report submission after failure.',
        );
        final retrySubmitBtn = find.text('Submit Safety Report');
        await tester.ensureVisible(retrySubmitBtn);
        await tester.tap(retrySubmitBtn);
        await tester.pumpAndSettle();

        expect(trustRepo.submitReportCalls, 2);
        expect(find.text('Report Submitted'), findsOneWidget);
      },
    );
  });

  group('BlockedUsersScreen AppTheme.light layout regression (DEF-P3C-01)', () {
    Widget themedBlockedUsersApp({
      required FakeAuthRepository authRepo,
      required FakeIdentityRepository identityRepo,
      required FakeTrustRepository trustRepo,
    }) {
      return ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          trustRepositoryProvider.overrideWithValue(trustRepo),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const BlockedUsersScreen(),
        ),
      );
    }

    testWidgets(
      'renders empty, single-user, multi-user, unblock, and error states cleanly under AppTheme.light',
      (tester) async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
          ),
        );
        final trustRepo = FakeTrustRepository(
          initialBlockedUsers: [
            BlockedUser(
              blockId: '99999999-9999-4999-8999-999999999991',
              blockedPublicId: 'LEX-234567',
              blockedDisplayName: 'Kiran R',
              reason: 'Repeated off-app requests',
              createdAt: DateTime.utc(2026, 12, 22, 10, 0),
            ),
          ],
        );
        addTearDown(authRepo.dispose);

        await tester.pumpWidget(
          themedBlockedUsersApp(
            authRepo: authRepo,
            identityRepo: identityRepo,
            trustRepo: trustRepo,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Kiran R'), findsOneWidget);
        expect(find.text('LEX-234567'), findsOneWidget);
        expect(find.text('Unblock'), findsOneWidget);

        // Multiple blocked users render cleanly and Unblock meets minimum touch target height.
        await trustRepo.blockCounterparty(
          counterpartyPublicId: 'LEX-345678',
          reason: null,
        );
        await tester.tap(find.byIcon(Icons.refresh_rounded));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Kiran R'), findsOneWidget);
        expect(find.text('Peer LEX-345678'), findsOneWidget);
        expect(find.text('Unblock'), findsNWidgets(2));
        final firstUnblockSize = tester.getSize(
          find.widgetWithText(OutlinedButton, 'Unblock').first,
        );
        expect(firstUnblockSize.height, greaterThanOrEqualTo(48));

        // Unblock first user -> transitions remaining item; unblock second -> empty state.
        await tester.tap(find.text('Unblock').first);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Unblock'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Peer LEX-345678'), findsNothing);
        expect(find.text('Kiran R'), findsOneWidget);

        await tester.tap(find.text('Unblock').first);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Unblock'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('No Blocked Users'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Error state still renders under AppTheme.light.
        trustRepo.fetchBlockedError = const NetworkException(
          'Offline error',
          code: 'network_error',
        );
        await tester.tap(find.byIcon(Icons.refresh_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Could Not Load Blocked Users'), findsOneWidget);
        expect(find.text('Offline error'), findsOneWidget);
      },
    );

    testWidgets('renders loading state cleanly under AppTheme.light', (
      tester,
    ) async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
        ),
      );
      final gate = Completer<void>();
      final trustRepo = _DelayedFetchBlockedTrustRepository(gate);
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        themedBlockedUsersApp(
          authRepo: authRepo,
          identityRepo: identityRepo,
          trustRepo: trustRepo,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.takeException(), isNull);
      expect(find.text('Loading blocked users...'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('No Blocked Users'), findsOneWidget);
    });
  });
}

class _DelayedFetchBlockedTrustRepository extends FakeTrustRepository {
  _DelayedFetchBlockedTrustRepository(this.gate);

  final Completer<void> gate;

  @override
  Future<List<BlockedUser>> fetchBlockedUsers() async {
    await gate.future;
    return super.fetchBlockedUsers();
  }
}
