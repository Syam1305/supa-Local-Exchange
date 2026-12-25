import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/chat/data/chat_repository.dart';
import 'package:local_exchange/features/chat/domain/chat_message.dart';
import 'package:local_exchange/features/chat/domain/exchange_conversation.dart';
import 'package:local_exchange/features/chat/presentation/chat_provider.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/identity/presentation/identity_provider.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';

class FakeChatRepository implements ChatRepository {
  FakeChatRepository({
    List<ExchangeConversationSummary>? initialConversations,
    Map<String, List<ChatMessage>>? initialMessages,
  }) : _conversations = List<ExchangeConversationSummary>.from(
         initialConversations ?? const [],
       ),
       _messages = {
         for (final entry
             in (initialMessages ?? const <String, List<ChatMessage>>{})
                 .entries)
           entry.key: List<ChatMessage>.from(entry.value),
       };

  final List<ExchangeConversationSummary> _conversations;
  final Map<String, List<ChatMessage>> _messages;
  final Map<String, ChatRealtimeCallback> _listeners =
      <String, ChatRealtimeCallback>{};

  Object? forcedError;
  Object? sendError;
  int sendCalls = 0;
  int ensureCalls = 0;
  int unsubscribeCalls = 0;
  final List<String> sentClientMessageIds = <String>[];

  static ExchangeConversationSummary sampleConversation({
    String id = 'conv-1',
    String allocationId = 'alloc-1',
    String matchRequestId = 'mr-1',
    ConversationStatus status = ConversationStatus.active,
    String allocationStatus = 'reserved',
    int unreadCount = 0,
    String? lastMessagePreview,
  }) {
    final now = DateTime.utc(2026, 12, 20, 10, 0);
    return ExchangeConversationSummary(
      id: id,
      allocationId: allocationId,
      matchRequestId: matchRequestId,
      status: status,
      allocationStatus: allocationStatus,
      allocatedAmountPaise: 250000,
      viewerIsCashProvider: true,
      counterpartyPublicId: 'LEX-888BBB',
      counterpartyDisplayName: 'Kiran R',
      counterpartyPreferredCity: 'Bengaluru',
      counterpartyReliabilityTier: ReliabilityTier.established,
      unreadCount: unreadCount,
      lastMessagePreview: lastMessagePreview,
      lastMessageAt: lastMessagePreview != null ? now : null,
      createdAt: now,
      updatedAt: now,
    );
  }

  void pushIncomingRealtimeMessage({
    required String conversationId,
    required ChatMessage message,
  }) {
    final list = _messages.putIfAbsent(conversationId, () => <ChatMessage>[]);
    list.add(message);
    _listeners[conversationId]?.call();
  }

  void setConversationStatus(
    String conversationId,
    ConversationStatus nextStatus, {
    String? allocationStatus,
  }) {
    for (var i = 0; i < _conversations.length; i++) {
      if (_conversations[i].id == conversationId) {
        _conversations[i] = _conversations[i].copyWith(
          status: nextStatus,
          allocationStatus: allocationStatus,
        );
      }
    }
    _listeners[conversationId]?.call();
  }

  @override
  Future<List<ExchangeConversationSummary>> fetchMyConversations() async {
    if (forcedError != null) throw forcedError!;
    return List<ExchangeConversationSummary>.unmodifiable(_conversations);
  }

  @override
  Future<ExchangeConversationSummary> ensureExchangeConversation({
    required String allocationId,
  }) async {
    ensureCalls++;
    if (forcedError != null) throw forcedError!;
    for (final c in _conversations) {
      if (c.allocationId == allocationId) return c;
    }
    final created = sampleConversation(
      id: 'conv-$allocationId',
      allocationId: allocationId,
    );
    _conversations.insert(0, created);
    return created;
  }

  @override
  Future<ChatMessagesPage> fetchMessages({
    required String conversationId,
    DateTime? beforeCreatedAt,
    int limit = 50,
  }) async {
    if (forcedError != null) throw forcedError!;
    final conv = _conversations.firstWhere(
      (c) => c.id == conversationId,
      orElse: () => throw const ValidationException(
        'Exchange conversation could not be found.',
        code: 'conversation_not_found',
      ),
    );
    final all = List<ChatMessage>.from(_messages[conversationId] ?? const []);
    final filtered = beforeCreatedAt == null
        ? all
        : all
              .where((m) => m.createdAt.isBefore(beforeCreatedAt))
              .toList(growable: false);
    final hasMore = filtered.length > limit;
    final pageItems = hasMore
        ? filtered.sublist(filtered.length - limit)
        : filtered;
    return ChatMessagesPage(
      conversation: conv,
      messages: List<ChatMessage>.unmodifiable(pageItems),
      hasMore: hasMore,
    );
  }

  @override
  Future<ChatMessage> sendMessage({
    required String conversationId,
    required String bodyText,
    required String clientMessageId,
  }) async {
    sendCalls++;
    sentClientMessageIds.add(clientMessageId);
    if (sendError != null) throw sendError!;
    final conv = _conversations.firstWhere((c) => c.id == conversationId);
    if (!conv.isActive) {
      throw const ValidationException(
        'Messaging is unavailable because this exchange is frozen or blocked.',
        code: 'conversation_unavailable',
      );
    }
    final list = _messages.putIfAbsent(conversationId, () => <ChatMessage>[]);
    for (final existing in list) {
      if (existing.clientMessageId == clientMessageId && existing.isMine) {
        return existing;
      }
    }
    final msg = ChatMessage(
      id: 'msg-${list.length + 1}',
      conversationId: conversationId,
      senderPublicId: 'LEX-111AAA',
      isMine: true,
      bodyText: bodyText,
      clientMessageId: clientMessageId,
      createdAt: DateTime.now().toUtc(),
    );
    list.add(msg);
    return msg;
  }

  @override
  Future<ChatMessage> deleteMyMessage({required String messageId}) async {
    if (forcedError != null) throw forcedError!;
    for (final entry in _messages.entries) {
      final list = entry.value;
      for (var i = 0; i < list.length; i++) {
        if (list[i].id == messageId && list[i].isMine) {
          final updated = list[i].copyWith(
            clearBodyText: true,
            deletedAt: DateTime.now().toUtc(),
          );
          list[i] = updated;
          return updated;
        }
      }
    }
    throw const AuthFailureException(
      'You do not have access to this conversation.',
      code: 'unauthorized',
    );
  }

  @override
  Future<void> markConversationRead({required String conversationId}) async {
    for (var i = 0; i < _conversations.length; i++) {
      if (_conversations[i].id == conversationId) {
        _conversations[i] = _conversations[i].copyWith(unreadCount: 0);
      }
    }
  }

  @override
  VoidCallback subscribeToConversation({
    required String conversationId,
    required ChatRealtimeCallback onChanged,
  }) {
    _listeners[conversationId] = onChanged;
    return () {
      unsubscribeCalls++;
      _listeners.remove(conversationId);
    };
  }
}

void main() {
  group('MessageValidator', () {
    test('enforces trimmed 1..2000 character constraints cleanly', () {
      expect(MessageValidator.validateBody('   \n\t '), isNotNull);
      expect(MessageValidator.validateBody('Hi there'), isNull);
      expect(MessageValidator.validateBody('a' * 2000), isNull);
      expect(MessageValidator.validateBody('a' * 2001), isNotNull);
      expect(
        MessageValidator.normalizeBody('  Hello\r\nWorld  '),
        'Hello\nWorld',
      );
    });
  });

  group('SupabaseChatRepository RPC & security mapping', () {
    const readyStub = SupabaseBootstrapResult(
      status: SupabaseBootstrapStatus.unconfigured,
      message: 'test override active',
    );

    test(
      'never accepts or sends client sender_user_id and forwards idempotency key',
      () async {
        String? capturedRpc;
        Map<String, dynamic>? capturedParams;
        final repo = SupabaseChatRepository(
          bootstrapResult: readyStub,
          rpcCaller: (rpcName, params) async {
            capturedRpc = rpcName;
            capturedParams = params;
            return <String, dynamic>{
              'id': 'msg-srv-1',
              'conversation_id': 'conv-1',
              'sender_public_id': 'LEX-111AAA',
              'is_mine': true,
              'body_text': 'Meet at Metro Gate 2',
              'client_message_id': 'idem-key-1',
              'deleted_at': null,
              'created_at': '2026-12-20T11:00:00Z',
            };
          },
        );

        final result = await repo.sendMessage(
          conversationId: 'conv-1',
          bodyText: '  Meet at Metro Gate 2  ',
          clientMessageId: 'idem-key-1',
        );

        expect(capturedRpc, 'send_exchange_message');
        expect(capturedParams, <String, dynamic>{
          'p_conversation_id': 'conv-1',
          'p_body_text': 'Meet at Metro Gate 2',
          'p_client_message_id': 'idem-key-1',
        });
        expect(capturedParams!.containsKey('sender_user_id'), isFalse);
        expect(result.isMine, isTrue);
        expect(result.bodyText, 'Meet at Metro Gate 2');
      },
    );

    test(
      'maps PGRST301, CONVERSATION_UNAVAILABLE, UNAUTHORIZED, and IDEMPOTENCY_CONFLICT cleanly',
      () {
        final repo = SupabaseChatRepository(bootstrapResult: readyStub);

        expect(
          repo.mapPostgrestError(
            const PostgrestException(message: 'JWT expired', code: 'PGRST301'),
          ),
          isA<AuthFailureException>().having(
            (e) => e.code,
            'code',
            'session_expired',
          ),
        );

        final unavailable = repo.mapPostgrestError(
          const PostgrestException(
            message: 'CONVERSATION_UNAVAILABLE: Messaging is unavailable',
            code: '42501',
          ),
        );
        expect(unavailable, isA<ValidationException>());
        expect(unavailable.code, 'conversation_unavailable');
        expect(unavailable.message, isNot(contains('You were blocked')));

        expect(
          repo.mapPostgrestError(
            const PostgrestException(
              message: 'UNAUTHORIZED: You are not a participant',
              code: '42501',
            ),
          ),
          isA<AuthFailureException>().having(
            (e) => e.code,
            'code',
            'unauthorized',
          ),
        );

        expect(
          repo.mapPostgrestError(
            const PostgrestException(
              message: 'IDEMPOTENCY_CONFLICT: Client message ID reused',
              code: '23505',
            ),
          ),
          isA<ValidationException>().having(
            (e) => e.code,
            'code',
            'idempotency_conflict',
          ),
        );
      },
    );
  });

  group('ConversationsNotifier & ChatThreadNotifier lifecycle', () {
    test(
      'loads inbox, opens thread via allocation, reuses idempotency key on retry, receives realtime, and clears on sign-out',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
          ),
        );
        final chatRepo = FakeChatRepository(
          initialConversations: [
            FakeChatRepository.sampleConversation(
              id: 'conv-1',
              allocationId: 'alloc-1',
              unreadCount: 1,
            ),
          ],
          initialMessages: {
            'conv-1': [
              ChatMessage(
                id: 'msg-0',
                conversationId: 'conv-1',
                senderPublicId: 'LEX-888BBB',
                isMine: false,
                bodyText: 'On my way to gate 1.',
                clientMessageId: 'peer-msg-0',
                createdAt: DateTime.utc(2026, 12, 20, 10, 5),
              ),
            ],
          },
        );

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            chatRepositoryProvider.overrideWithValue(chatRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final subInbox = container.listen(
          conversationsProvider,
          (_, _) {},
          fireImmediately: true,
        );
        final subThread = container.listen(
          chatThreadProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(() {
          subInbox.close();
          subThread.close();
        });

        container.read(identityProvider);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        final inbox = container.read(conversationsProvider);
        expect(inbox.conversations.length, 1);
        expect(inbox.totalUnreadCount, 1);

        final threadNotifier = container.read(chatThreadProvider.notifier);
        await threadNotifier.openByAllocationId('alloc-1');
        await Future<void>.delayed(Duration.zero);

        expect(chatRepo.ensureCalls, 1);
        expect(container.read(chatThreadProvider).messages.length, 1);
        expect(container.read(conversationsProvider).totalUnreadCount, 0);

        // Transient network error produces retryable failed bubble using same clientMessageId
        chatRepo.sendError = const NetworkException(
          'Offline',
          code: 'network_error',
        );
        final ok1 = await threadNotifier.sendMessage('Here at gate 1');
        expect(ok1, isFalse);

        final failedMsg = container.read(chatThreadProvider).messages.last;
        expect(failedMsg.hasFailed, isTrue);

        chatRepo.sendError = null;
        final ok2 = await threadNotifier.sendMessage(
          failedMsg.bodyText!,
          retryClientMessageId: failedMsg.clientMessageId,
        );
        expect(ok2, isTrue);
        expect(
          chatRepo.sentClientMessageIds[0],
          chatRepo.sentClientMessageIds[1],
        );
        expect(container.read(chatThreadProvider).messages.length, 2);
        expect(
          container.read(chatThreadProvider).messages.last.hasFailed,
          isFalse,
        );

        // Incoming realtime peer message merges cleanly
        chatRepo.pushIncomingRealtimeMessage(
          conversationId: 'conv-1',
          message: ChatMessage(
            id: 'msg-3',
            conversationId: 'conv-1',
            senderPublicId: 'LEX-888BBB',
            isMine: false,
            bodyText: 'See you inside the atrium.',
            clientMessageId: 'peer-msg-3',
            createdAt: DateTime.utc(2026, 12, 20, 10, 10),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(chatThreadProvider).messages.length, 3);

        // Soft-delete own message
        final myMsg = container
            .read(chatThreadProvider)
            .messages
            .firstWhere((m) => m.isMine);
        expect(await threadNotifier.deleteMessage(myMsg.id), isTrue);
        expect(
          container
              .read(chatThreadProvider)
              .messages
              .firstWhere((m) => m.id == myMsg.id)
              .isDeleted,
          isTrue,
        );

        // Sign out resets chat state and cleans up Realtime subscription
        await authRepo.signOut();
        await Future<void>.delayed(Duration.zero);
        expect(container.read(conversationsProvider).conversations, isEmpty);
        expect(container.read(chatThreadProvider).messages, isEmpty);
        expect(chatRepo.unsubscribeCalls, greaterThanOrEqualTo(1));
      },
    );

    test(
      'conversation UPDATE realtime signal refetches and masks peer soft-deleted message',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
          ),
        );
        final chatRepo = FakeChatRepository(
          initialConversations: [
            FakeChatRepository.sampleConversation(
              id: 'conv-rt-1',
              allocationId: 'alloc-rt-1',
              unreadCount: 0,
            ),
          ],
          initialMessages: {
            'conv-rt-1': [
              ChatMessage(
                id: 'msg-peer-1',
                conversationId: 'conv-rt-1',
                senderPublicId: 'LEX-888BBB',
                isMine: false,
                bodyText: 'Before delete',
                clientMessageId: 'peer-del-1',
                createdAt: DateTime.utc(2026, 12, 20, 10, 5),
              ),
            ],
          },
        );

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            chatRepositoryProvider.overrideWithValue(chatRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final subInbox = container.listen(
          conversationsProvider,
          (_, _) {},
          fireImmediately: true,
        );
        final subThread = container.listen(
          chatThreadProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(() {
          subInbox.close();
          subThread.close();
        });

        container.read(identityProvider);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        await container
            .read(chatThreadProvider.notifier)
            .openByConversationId('conv-rt-1');
        await Future<void>.delayed(Duration.zero);
        expect(
          container.read(chatThreadProvider).messages.single.bodyText,
          'Before delete',
        );

        // Simulate server-side soft delete by peer + conversations.updated_at Realtime signal
        chatRepo._messages['conv-rt-1']![0] = chatRepo
            ._messages['conv-rt-1']![0]
            .copyWith(
              clearBodyText: true,
              deletedAt: DateTime.utc(2026, 12, 20, 10, 6),
            );
        chatRepo.setConversationStatus('conv-rt-1', ConversationStatus.active);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        final refreshed = container.read(chatThreadProvider).messages.single;
        expect(refreshed.isDeleted, isTrue);
        expect(refreshed.bodyText, isNull);
      },
    );
  });
}
