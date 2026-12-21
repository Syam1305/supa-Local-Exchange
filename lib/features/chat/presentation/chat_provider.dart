import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/idempotency_key_manager.dart';
import '../../auth/domain/auth_state.dart';
import '../../auth/presentation/auth_provider.dart';
import '../../identity/domain/identity_state.dart';
import '../../identity/presentation/identity_provider.dart';
import '../data/chat_repository.dart';
import '../domain/chat_message.dart';
import '../domain/chat_state.dart';
import '../domain/exchange_conversation.dart';

/// Coordinates the signed-in user's conversation inbox and unread totals.
class ConversationsNotifier extends Notifier<ConversationsListState> {
  int _generation = 0;
  bool _disposed = false;

  @override
  ConversationsListState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _generation++;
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
      return const ConversationsListState.initial();
    }

    final gen = ++_generation;
    Future<void>.microtask(() => _load(expectedGen: gen, isRefresh: false));
    return const ConversationsListState(isLoading: true);
  }

  Future<void> _load({
    required int expectedGen,
    required bool isRefresh,
  }) async {
    if (_disposed || _generation != expectedGen) return;
    final repo = ref.read(chatRepositoryProvider);
    try {
      final list = await repo.fetchMyConversations();
      if (_disposed || _generation != expectedGen) return;
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        hasLoaded: true,
        conversations: List<ExchangeConversationSummary>.unmodifiable(list),
        clearError: true,
      );
    } on AppException catch (err) {
      if (_disposed || _generation != expectedGen) return;
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        hasLoaded: true,
        errorMessage: err.message,
      );
    } catch (err) {
      if (_disposed || _generation != expectedGen) return;
      AppLogger.error('ConversationsNotifier', 'Load conversations error', err);
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        hasLoaded: true,
        errorMessage: 'Could not load conversations right now.',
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
    state = state.copyWith(
      isRefreshing: state.hasLoaded,
      isLoading: !state.hasLoaded,
      clearError: true,
    );
    await _load(expectedGen: gen, isRefresh: true);
  }

  void upsertSummary(ExchangeConversationSummary summary) {
    final existing = state.conversations;
    final updated = <ExchangeConversationSummary>[
      summary,
      for (final c in existing)
        if (c.id != summary.id) c,
    ];
    state = state.copyWith(
      hasLoaded: true,
      conversations: List<ExchangeConversationSummary>.unmodifiable(updated),
    );
  }

  void clearUnreadLocally(String conversationId) {
    final updated = [
      for (final c in state.conversations)
        if (c.id == conversationId) c.copyWith(unreadCount: 0) else c,
    ];
    state = state.copyWith(
      conversations: List<ExchangeConversationSummary>.unmodifiable(updated),
    );
  }
}

final conversationsProvider =
    NotifierProvider<ConversationsNotifier, ConversationsListState>(
      ConversationsNotifier.new,
    );

/// Coordinates opening, paginating, live-updating, sending, and soft-deleting
/// messages inside a single active exchange conversation.
class ChatThreadNotifier extends Notifier<ChatThreadState> {
  final IdempotencyKeyManager _idempotency = IdempotencyKeyManager();
  int _generation = 0;
  bool _disposed = false;
  VoidCallback? _unsubscribeRealtime;
  bool _realtimeReloadInFlight = false;
  bool _realtimeReloadQueued = false;

  @override
  ChatThreadState build() {
    _disposed = false;
    _idempotency.reset();
    _detachRealtime();
    ref.onDispose(() {
      _disposed = true;
      _generation++;
      _detachRealtime();
      _idempotency.reset();
    });

    final authSnapshot = ref.watch(
      authProvider.select((s) => (s.status, s.session?.user.id)),
    );
    final identityReady = ref.watch(
      identityProvider.select(
        (s) =>
            s.status == IdentityProvisioningStatus.ready &&
            (s.identity?.profileCompleted ?? false),
      ),
    );

    if (authSnapshot.$1 != AppAuthStatus.authenticated ||
        authSnapshot.$2 == null ||
        !identityReady) {
      _generation++;
      _detachRealtime();
      return const ChatThreadState.initial();
    }

    return const ChatThreadState.initial();
  }

  void _detachRealtime() {
    final unsub = _unsubscribeRealtime;
    _unsubscribeRealtime = null;
    if (unsub != null) {
      try {
        unsub();
      } catch (_) {
        // Ignore cleanup errors during provider disposal.
      }
    }
  }

  Future<void> openByConversationId(String conversationId) async {
    final trimmed = conversationId.trim();
    if (trimmed.isEmpty) {
      state = state.copyWith(
        isLoading: false,
        hasLoaded: true,
        errorMessage: 'Invalid conversation reference.',
      );
      return;
    }
    final gen = ++_generation;
    _detachRealtime();
    state = ChatThreadState(
      activeConversationId: trimmed,
      isLoading: true,
      hasLoaded: false,
    );
    await _fetchPage1(conversationId: trimmed, expectedGen: gen);
  }

  Future<void> openByAllocationId(String allocationId) async {
    final trimmed = allocationId.trim();
    if (trimmed.isEmpty) {
      state = state.copyWith(
        isLoading: false,
        hasLoaded: true,
        errorMessage: 'Match allocation reference is missing.',
      );
      return;
    }
    final gen = ++_generation;
    _detachRealtime();
    state = const ChatThreadState(isLoading: true, hasLoaded: false);

    final repo = ref.read(chatRepositoryProvider);
    try {
      final conv = await repo.ensureExchangeConversation(allocationId: trimmed);
      if (_disposed || _generation != gen) return;
      state = state.copyWith(activeConversationId: conv.id, conversation: conv);
      ref.read(conversationsProvider.notifier).upsertSummary(conv);
      await _fetchPage1(conversationId: conv.id, expectedGen: gen);
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return;
      state = state.copyWith(
        isLoading: false,
        hasLoaded: true,
        errorMessage: err.message,
      );
    } catch (err) {
      if (_disposed || _generation != gen) return;
      AppLogger.error(
        'ChatThreadNotifier',
        'Open chat by allocation error',
        err,
      );
      state = state.copyWith(
        isLoading: false,
        hasLoaded: true,
        errorMessage: 'Could not open exchange chat right now.',
      );
    }
  }

  Future<void> refresh() async {
    final activeId = state.activeConversationId;
    if (activeId == null || activeId.isEmpty) return;
    final gen = ++_generation;
    state = state.copyWith(isLoading: !state.hasLoaded, clearError: true);
    await _fetchPage1(conversationId: activeId, expectedGen: gen);
  }

  Future<void> _fetchPage1({
    required String conversationId,
    required int expectedGen,
  }) async {
    if (_disposed || _generation != expectedGen) return;
    final repo = ref.read(chatRepositoryProvider);
    try {
      final page = await repo.fetchMessages(conversationId: conversationId);
      if (_disposed || _generation != expectedGen) return;

      final failedLocals = state.messages
          .where((m) => m.hasFailed && m.conversationId == conversationId)
          .toList(growable: false);

      final merged = _mergeMessages(page.messages, failedLocals);
      state = state.copyWith(
        activeConversationId: page.conversation.id,
        conversation: page.conversation,
        messages: merged,
        hasMore: page.hasMore,
        isLoading: false,
        hasLoaded: true,
        clearError: true,
      );
      ref.read(conversationsProvider.notifier).upsertSummary(page.conversation);
      _attachRealtime(conversationId, expectedGen);

      if (page.conversation.unreadCount > 0) {
        unawaited(_markReadSilently(conversationId, expectedGen));
      }
    } on AppException catch (err) {
      if (_disposed || _generation != expectedGen) return;
      state = state.copyWith(
        isLoading: false,
        hasLoaded: true,
        errorMessage: err.message,
      );
    } catch (err) {
      if (_disposed || _generation != expectedGen) return;
      AppLogger.error('ChatThreadNotifier', 'Fetch messages error', err);
      state = state.copyWith(
        isLoading: false,
        hasLoaded: true,
        errorMessage: 'Could not load messages right now.',
      );
    }
  }

  void _attachRealtime(String conversationId, int expectedGen) {
    if (_unsubscribeRealtime != null) return;
    final repo = ref.read(chatRepositoryProvider);
    _unsubscribeRealtime = repo.subscribeToConversation(
      conversationId: conversationId,
      onChanged: () => _handleRealtimeChange(conversationId, expectedGen),
    );
  }

  void _handleRealtimeChange(String conversationId, int expectedGen) {
    if (_disposed || _generation != expectedGen) return;
    if (_realtimeReloadInFlight) {
      _realtimeReloadQueued = true;
      return;
    }
    unawaited(_reloadRealtimeLoop(conversationId, expectedGen));
  }

  Future<void> _reloadRealtimeLoop(
    String conversationId,
    int expectedGen,
  ) async {
    _realtimeReloadInFlight = true;
    try {
      do {
        _realtimeReloadQueued = false;
        if (_disposed || _generation != expectedGen) break;
        final repo = ref.read(chatRepositoryProvider);
        try {
          final page = await repo.fetchMessages(conversationId: conversationId);
          if (_disposed || _generation != expectedGen) break;
          final merged = _mergeMessages(state.messages, page.messages);
          state = state.copyWith(
            conversation: page.conversation,
            messages: merged,
            clearError: true,
          );
          ref
              .read(conversationsProvider.notifier)
              .upsertSummary(page.conversation);
          if (page.conversation.unreadCount > 0) {
            unawaited(_markReadSilently(conversationId, expectedGen));
          }
        } catch (_) {
          // Silent background realtime sync; user retains explicit refresh.
        }
      } while (_realtimeReloadQueued);
    } finally {
      _realtimeReloadInFlight = false;
    }
  }

  Future<void> _markReadSilently(String conversationId, int expectedGen) async {
    try {
      await ref
          .read(chatRepositoryProvider)
          .markConversationRead(conversationId: conversationId);
      if (_disposed || _generation != expectedGen) return;
      ref
          .read(conversationsProvider.notifier)
          .clearUnreadLocally(conversationId);
      final conv = state.conversation;
      if (conv != null && conv.id == conversationId && conv.unreadCount > 0) {
        state = state.copyWith(conversation: conv.copyWith(unreadCount: 0));
      }
    } catch (_) {
      // Non-critical read-cursor sync; do not interrupt active chat.
    }
  }

  Future<void> loadOlderMessages() async {
    final activeId = state.activeConversationId;
    if (activeId == null ||
        state.isLoading ||
        state.isLoadingMore ||
        !state.hasMore ||
        state.messages.isEmpty) {
      return;
    }
    final oldestServer = state.messages.firstWhere(
      (m) => !m.hasFailed && !m.isPendingLocal,
      orElse: () => state.messages.first,
    );
    final gen = _generation;
    state = state.copyWith(isLoadingMore: true, clearComposerError: true);

    try {
      final page = await ref
          .read(chatRepositoryProvider)
          .fetchMessages(
            conversationId: activeId,
            beforeCreatedAt: oldestServer.createdAt,
          );
      if (_disposed || _generation != gen) return;
      final merged = _mergeMessages(page.messages, state.messages);
      state = state.copyWith(
        conversation: page.conversation,
        messages: merged,
        hasMore: page.hasMore,
        isLoadingMore: false,
      );
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return;
      state = state.copyWith(
        isLoadingMore: false,
        composerErrorMessage: err.message,
      );
    } catch (_) {
      if (_disposed || _generation != gen) return;
      state = state.copyWith(
        isLoadingMore: false,
        composerErrorMessage: 'Could not load older messages.',
      );
    }
  }

  Future<bool> sendMessage(
    String rawBody, {
    String? retryClientMessageId,
  }) async {
    final activeId = state.activeConversationId;
    if (activeId == null || state.isSending) return false;

    final validationError = MessageValidator.validateBody(rawBody);
    if (validationError != null) {
      state = state.copyWith(composerErrorMessage: validationError);
      return false;
    }

    final normalized = MessageValidator.normalizeBody(rawBody);
    final authUserId = ref.read(authProvider).authUserId ?? '';
    final scope = 'send_exchange_message:$activeId';
    final effectiveKey = _idempotency.resolveKey(
      scope: scope,
      signature: '$authUserId|$activeId|$normalized',
      explicitKey: retryClientMessageId,
    );

    final gen = _generation;
    state = state.copyWith(isSending: true, clearComposerError: true);

    try {
      final sent = await ref
          .read(chatRepositoryProvider)
          .sendMessage(
            conversationId: activeId,
            bodyText: normalized,
            clientMessageId: effectiveKey,
          );
      _idempotency.completeSuccess(scope);
      if (_disposed || _generation != gen) return false;

      final withoutRetry = state.messages
          .where((m) => m.clientMessageId != effectiveKey)
          .toList(growable: false);
      final updated = _mergeMessages(withoutRetry, <ChatMessage>[sent]);

      final updatedConv = state.conversation?.copyWith(
        lastMessagePreview: sent.bodyText,
        lastMessageAt: sent.createdAt,
        lastMessageFromMe: true,
        unreadCount: 0,
        updatedAt: sent.createdAt,
      );

      state = state.copyWith(
        messages: updated,
        conversation: updatedConv,
        isSending: false,
        clearComposerError: true,
      );
      if (updatedConv != null) {
        ref.read(conversationsProvider.notifier).upsertSummary(updatedConv);
      }
      return true;
    } on AppException catch (err) {
      _idempotency.handleFailure(scope, err);
      if (_disposed || _generation != gen) return false;

      if (err is NetworkException || err is UnexpectedAppException) {
        final failedBubble = ChatMessage(
          id: 'local-$effectiveKey',
          conversationId: activeId,
          senderPublicId:
              ref.read(identityProvider).identity?.publicId ?? 'You',
          isMine: true,
          bodyText: normalized,
          clientMessageId: effectiveKey,
          createdAt: DateTime.now().toUtc(),
          failedError: err.message,
        );
        final filtered = state.messages
            .where((m) => m.clientMessageId != effectiveKey)
            .toList(growable: false);
        state = state.copyWith(
          messages: List<ChatMessage>.unmodifiable([...filtered, failedBubble]),
          isSending: false,
          composerErrorMessage: err.message,
        );
      } else {
        if (err.code == 'conversation_unavailable') {
          unawaited(refresh());
        }
        state = state.copyWith(
          isSending: false,
          composerErrorMessage: err.message,
        );
      }
      return false;
    } catch (err) {
      if (_disposed || _generation != gen) return false;
      AppLogger.error(
        'ChatThreadNotifier',
        'Unexpected send message error',
        err,
      );
      state = state.copyWith(
        isSending: false,
        composerErrorMessage: 'Could not send message right now.',
      );
      return false;
    }
  }

  Future<bool> deleteMessage(String messageId) async {
    final activeId = state.activeConversationId;
    if (activeId == null) return false;
    final gen = _generation;
    state = state.copyWith(clearComposerError: true);

    try {
      final updatedMsg = await ref
          .read(chatRepositoryProvider)
          .deleteMyMessage(messageId: messageId);
      if (_disposed || _generation != gen) return false;

      final nextMessages = [
        for (final m in state.messages)
          if (m.id == updatedMsg.id) updatedMsg else m,
      ];
      state = state.copyWith(
        messages: List<ChatMessage>.unmodifiable(nextMessages),
      );
      unawaited(ref.read(conversationsProvider.notifier).refresh());
      return true;
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return false;
      state = state.copyWith(composerErrorMessage: err.message);
      return false;
    } catch (_) {
      if (_disposed || _generation != gen) return false;
      state = state.copyWith(
        composerErrorMessage: 'Could not delete message right now.',
      );
      return false;
    }
  }

  void clearComposerError() {
    if (state.composerErrorMessage != null) {
      state = state.copyWith(clearComposerError: true);
    }
  }

  List<ChatMessage> _mergeMessages(
    List<ChatMessage> first,
    List<ChatMessage> second,
  ) {
    final byClientOrId = <String, ChatMessage>{};
    for (final m in first) {
      byClientOrId[m.clientMessageId.isNotEmpty ? m.clientMessageId : m.id] = m;
    }
    for (final m in second) {
      final key = m.clientMessageId.isNotEmpty ? m.clientMessageId : m.id;
      final existing = byClientOrId[key];
      if (existing == null ||
          (!m.hasFailed && existing.hasFailed) ||
          !m.isPendingLocal) {
        byClientOrId[key] = m;
      }
    }
    final list = byClientOrId.values.toList(growable: false)
      ..sort((a, b) {
        final cmp = a.createdAt.compareTo(b.createdAt);
        if (cmp != 0) return cmp;
        return a.id.compareTo(b.id);
      });
    return List<ChatMessage>.unmodifiable(list);
  }
}

final chatThreadProvider =
    NotifierProvider<ChatThreadNotifier, ChatThreadState>(
      ChatThreadNotifier.new,
    );
