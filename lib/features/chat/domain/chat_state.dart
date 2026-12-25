import 'package:flutter/foundation.dart';

import 'chat_message.dart';
import 'exchange_conversation.dart';

/// Immutable Riverpod state for the signed-in user's conversation inbox.
@immutable
class ConversationsListState {
  const ConversationsListState({
    this.isLoading = false,
    this.isRefreshing = false,
    this.hasLoaded = false,
    this.conversations = const <ExchangeConversationSummary>[],
    this.errorMessage,
  });

  const ConversationsListState.initial() : this();

  final bool isLoading;
  final bool isRefreshing;
  final bool hasLoaded;
  final List<ExchangeConversationSummary> conversations;
  final String? errorMessage;

  int get totalUnreadCount {
    var sum = 0;
    for (final c in conversations) {
      sum += c.unreadCount;
    }
    return sum;
  }

  ExchangeConversationSummary? findById(String conversationId) {
    for (final c in conversations) {
      if (c.id == conversationId) return c;
    }
    return null;
  }

  ExchangeConversationSummary? findByMatchRequestId(String matchRequestId) {
    for (final c in conversations) {
      if (c.matchRequestId == matchRequestId) return c;
    }
    return null;
  }

  ConversationsListState copyWith({
    bool? isLoading,
    bool? isRefreshing,
    bool? hasLoaded,
    List<ExchangeConversationSummary>? conversations,
    String? errorMessage,
    bool clearError = false,
  }) {
    return ConversationsListState(
      isLoading: isLoading ?? this.isLoading,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      conversations: conversations ?? this.conversations,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Immutable Riverpod state for the currently open conversation thread.
@immutable
class ChatThreadState {
  const ChatThreadState({
    this.activeConversationId,
    this.conversation,
    this.messages = const <ChatMessage>[],
    this.hasMore = false,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.isSending = false,
    this.hasLoaded = false,
    this.errorMessage,
    this.composerErrorMessage,
  });

  const ChatThreadState.initial() : this();

  final String? activeConversationId;
  final ExchangeConversationSummary? conversation;
  final List<ChatMessage> messages;
  final bool hasMore;
  final bool isLoading;
  final bool isLoadingMore;
  final bool isSending;
  final bool hasLoaded;
  final String? errorMessage;
  final String? composerErrorMessage;

  bool get canSendMessages => conversation?.canSendMessage ?? false;

  ChatThreadState copyWith({
    String? activeConversationId,
    bool clearActiveConversationId = false,
    ExchangeConversationSummary? conversation,
    bool clearConversation = false,
    List<ChatMessage>? messages,
    bool? hasMore,
    bool? isLoading,
    bool? isLoadingMore,
    bool? isSending,
    bool? hasLoaded,
    String? errorMessage,
    bool clearError = false,
    String? composerErrorMessage,
    bool clearComposerError = false,
  }) {
    return ChatThreadState(
      activeConversationId: clearActiveConversationId
          ? null
          : (activeConversationId ?? this.activeConversationId),
      conversation: clearConversation
          ? null
          : (conversation ?? this.conversation),
      messages: messages ?? this.messages,
      hasMore: hasMore ?? this.hasMore,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      isSending: isSending ?? this.isSending,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      composerErrorMessage: clearComposerError
          ? null
          : (composerErrorMessage ?? this.composerErrorMessage),
    );
  }
}
