import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/core/widgets/lex_state_views.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/chat/data/chat_repository.dart';
import 'package:local_exchange/features/chat/domain/chat_message.dart';
import 'package:local_exchange/features/chat/domain/exchange_conversation.dart';
import 'package:local_exchange/features/discovery/data/discovery_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/matching/domain/match_request.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../discovery/discovery_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import '../matching/matching_provider_and_flow_test.dart';
import 'chat_repository_and_provider_test.dart';

void main() {
  testWidgets(
    'Accepted match opens ExchangeChatScreen, sends message, retries failure, and enforces dispute read-only lock',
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
      final discoveryRepo = FakeDiscoveryRepository();

      final alloc = MatchAllocationSummary(
        id: 'alloc-chat-1',
        allocatedAmountPaise: 250000,
        status: 'reserved',
        cashProviderIntentId: 'ci-1',
        upiProviderIntentId: 'ui-1',
        viewerIsCashProvider: true,
        reservedAt: now,
        reservationExpiresAt: now.add(const Duration(hours: 2)),
        conversation: AllocationConversationSummary(
          id: 'conv-chat-1',
          allocationId: 'alloc-chat-1',
          status: ConversationStatus.active,
          unreadCount: 1,
          createdAt: now,
          updatedAt: now,
        ),
      );
      final matchRecord = FakeMatchingRepository.createRecord(
        id: 'mr-chat-1',
        status: MatchRequestStatus.convertedToAllocation,
        proposedAmountPaise: 250000,
        counterpartyPublicId: 'LEX-888BBB',
        counterpartyDisplayName: 'Kiran R',
        allocation: alloc,
      );
      final matchingRepo = FakeMatchingRepository(seed: [matchRecord]);

      final chatRepo = FakeChatRepository(
        initialConversations: [
          FakeChatRepository.sampleConversation(
            id: 'conv-chat-1',
            allocationId: 'alloc-chat-1',
            matchRequestId: 'mr-chat-1',
            unreadCount: 1,
            lastMessagePreview: 'Meet near metro gate?',
          ),
        ],
        initialMessages: {
          'conv-chat-1': [
            ChatMessage(
              id: 'msg-initial-1',
              conversationId: 'conv-chat-1',
              senderPublicId: 'LEX-888BBB',
              isMine: false,
              bodyText: 'Meet near metro gate?',
              clientMessageId: 'peer-init-1',
              createdAt: now.subtract(const Duration(minutes: 2)),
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
            intentRepositoryProvider.overrideWithValue(intentRepo),
            discoveryRepositoryProvider.overrideWithValue(discoveryRepo),
            matchingRepositoryProvider.overrideWithValue(matchingRepo),
            chatRepositoryProvider.overrideWithValue(chatRepo),
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
          ],
          child: const LocalExchangeApp(),
        ),
      );

      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      // Home displays Exchange Chats shortcut with unread badge
      final chatsBtn = find.text('Exchange Chats (1 unread)');
      expect(chatsBtn, findsOneWidget);
      await tester.ensureVisible(chatsBtn);
      await tester.tap(chatsBtn);
      await tester.pumpAndSettle();

      // Conversation inbox shows counterparty card -> tap opens ExchangeChatScreen
      expect(find.text('Exchange Chats'), findsOneWidget);
      expect(find.text('Kiran R (LEX-888BBB)'), findsOneWidget);
      await tester.tap(find.text('Kiran R (LEX-888BBB)'));
      await tester.pumpAndSettle();

      expect(find.text('Meet near metro gate?'), findsOneWidget);

      // Failed network send renders retry CTA reusing clientMessageId
      chatRepo.sendError = const NetworkException(
        'Offline',
        code: 'network_error',
      );
      await tester.enterText(
        find.byType(TextField),
        'Yes, Gate 2 at 4:30 PM works.',
      );
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();

      expect(find.text('Failed — Tap to Retry'), findsOneWidget);

      chatRepo.sendError = null;
      await tester.tap(find.text('Failed — Tap to Retry'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(ListView),
          matching: find.text('Yes, Gate 2 at 4:30 PM works.'),
        ),
        findsOneWidget,
      );
      expect(find.text('Failed — Tap to Retry'), findsNothing);
      expect(chatRepo.sentClientMessageIds.length, 2);
      expect(
        chatRepo.sentClientMessageIds[0],
        chatRepo.sentClientMessageIds[1],
      );

      // Dispute/read-only transition disables composer and renders read-only banner
      chatRepo.setConversationStatus(
        'conv-chat-1',
        ConversationStatus.readOnly,
        allocationStatus: 'disputed',
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('This conversation is read-only'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.send_rounded), findsNothing);
    },
  );

  testWidgets(
    'MatchRequestDetailScreen opens ExchangeChatScreen and empty/error inbox states recover cleanly',
    (tester) async {
      final now = DateTime.now().toUtc();
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
        ),
      );
      final intentRepo = FakeIntentRepository();
      final discoveryRepo = FakeDiscoveryRepository();
      final alloc = MatchAllocationSummary(
        id: 'alloc-detail-1',
        allocatedAmountPaise: 150000,
        status: 'reserved',
        cashProviderIntentId: 'ci-2',
        upiProviderIntentId: 'ui-2',
        viewerIsCashProvider: false,
        reservedAt: now,
        reservationExpiresAt: now.add(const Duration(hours: 2)),
      );
      final matchRecord = FakeMatchingRepository.createRecord(
        id: 'mr-detail-1',
        status: MatchRequestStatus.convertedToAllocation,
        proposedAmountPaise: 150000,
        counterpartyPublicId: 'LEX-777CCC',
        counterpartyDisplayName: 'Meera N',
        allocation: alloc,
      );
      final matchingRepo = FakeMatchingRepository(seed: [matchRecord]);
      final chatRepo = FakeChatRepository()
        ..forcedError = const NetworkException(
          'Offline',
          code: 'network_error',
        );
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
            discoveryRepositoryProvider.overrideWithValue(discoveryRepo),
            matchingRepositoryProvider.overrideWithValue(matchingRepo),
            chatRepositoryProvider.overrideWithValue(chatRepo),
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
          ],
          child: const LocalExchangeApp(),
        ),
      );

      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      // Open Exchange Chats -> initially error state -> Try Again recovers empty state
      await tester.ensureVisible(find.text('Exchange Chats'));
      await tester.tap(find.text('Exchange Chats'));
      await tester.pumpAndSettle();

      expect(find.byType(LexErrorState), findsOneWidget);
      chatRepo.forcedError = null;
      await tester.tap(find.text('Try Again'));
      await tester.pumpAndSettle();

      expect(find.text('No Exchange Conversations Yet'), findsOneWidget);

      // Navigate via Matches -> Allocation Detail -> Open Exchange Chat -> calls ensureExchangeConversation
      await tester.tap(find.text('View Match Requests'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Allocations'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Meera N (LEX-777CCC)'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Open Exchange Chat'));
      await tester.tap(find.text('Open Exchange Chat'));
      await tester.pumpAndSettle();

      expect(chatRepo.ensureCalls, 1);
      expect(find.text('Start Coordinating'), findsOneWidget);
    },
  );
}
