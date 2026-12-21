import 'package:flutter/foundation.dart';

import 'exchange_conversation.dart';

/// Client-side normalization and length validation mirroring PostgreSQL
/// `messages` `CHECK (char_length(body_text) BETWEEN 1 AND 2000)`.
class MessageValidator {
  const MessageValidator._();

  static const int maxBodyLength = 2000;

  static String normalizeBody(String raw) {
    final normalizedNewlines = raw.replaceAll('\r\n', '\n');
    final strippedControl = normalizedNewlines.replaceAll(
      RegExp(r'[\x00-\x09\x0B-\x1F\x7F]+'),
      ' ',
    );
    return strippedControl.trim();
  }

  static String? validateBody(String? raw) {
    final normalized = normalizeBody(raw ?? '');
    if (normalized.isEmpty) {
      return 'Enter a message before sending.';
    }
    if (normalized.length > maxBodyLength) {
      return 'Message cannot exceed $maxBodyLength characters.';
    }
    return null;
  }
}

/// Server-projected exchange chat message (or failed/pending client retry item).
@immutable
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.senderPublicId,
    required this.isMine,
    this.bodyText,
    required this.clientMessageId,
    this.deletedAt,
    required this.createdAt,
    this.isPendingLocal = false,
    this.failedError,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final rawDeleted = json['deleted_at'];
    final deletedAt = rawDeleted == null
        ? null
        : DateTime.tryParse(rawDeleted.toString());
    return ChatMessage(
      id: json['id']?.toString().trim() ?? '',
      conversationId: json['conversation_id']?.toString().trim() ?? '',
      senderPublicId: json['sender_public_id']?.toString().trim() ?? '',
      isMine: json['is_mine'] == true,
      bodyText: deletedAt == null ? json['body_text']?.toString() : null,
      clientMessageId: json['client_message_id']?.toString().trim() ?? '',
      deletedAt: deletedAt,
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ?? epoch,
    );
  }

  final String id;
  final String conversationId;
  final String senderPublicId;
  final bool isMine;
  final String? bodyText;
  final String clientMessageId;
  final DateTime? deletedAt;
  final DateTime createdAt;
  final bool isPendingLocal;
  final String? failedError;

  bool get isDeleted => deletedAt != null;
  bool get hasFailed => failedError != null && failedError!.isNotEmpty;

  ChatMessage copyWith({
    String? id,
    String? bodyText,
    bool clearBodyText = false,
    DateTime? deletedAt,
    DateTime? createdAt,
    bool? isPendingLocal,
    String? failedError,
    bool clearFailedError = false,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      conversationId: conversationId,
      senderPublicId: senderPublicId,
      isMine: isMine,
      bodyText: clearBodyText ? null : (bodyText ?? this.bodyText),
      clientMessageId: clientMessageId,
      deletedAt: deletedAt ?? this.deletedAt,
      createdAt: createdAt ?? this.createdAt,
      isPendingLocal: isPendingLocal ?? this.isPendingLocal,
      failedError: clearFailedError ? null : (failedError ?? this.failedError),
    );
  }
}

/// Server-projected message page paired with current conversation metadata.
@immutable
class ChatMessagesPage {
  const ChatMessagesPage({
    required this.conversation,
    required this.messages,
    required this.hasMore,
  });

  factory ChatMessagesPage.fromJson(Map<String, dynamic> json) {
    final rawConv = json['conversation'];
    if (rawConv is! Map) {
      throw const FormatException('Missing conversation summary in chat page.');
    }
    final rawMessages = json['messages'];
    final messages = rawMessages is List
        ? rawMessages
              .whereType<Map>()
              .map(
                (item) => ChatMessage.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList(growable: false)
        : const <ChatMessage>[];
    return ChatMessagesPage(
      conversation: ExchangeConversationSummary.fromJson(
        Map<String, dynamic>.from(rawConv),
      ),
      messages: messages,
      hasMore: json['has_more'] == true,
    );
  }

  final ExchangeConversationSummary conversation;
  final List<ChatMessage> messages;
  final bool hasMore;
}
