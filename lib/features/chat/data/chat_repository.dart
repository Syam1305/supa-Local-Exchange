import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';
import '../domain/chat_message.dart';
import '../domain/exchange_conversation.dart';

typedef ChatRealtimeCallback = void Function();

/// Abstracts Day 3 conversation & messaging RPCs and Realtime change events.
abstract class ChatRepository {
  Future<List<ExchangeConversationSummary>> fetchMyConversations();

  Future<ExchangeConversationSummary> ensureExchangeConversation({
    required String allocationId,
  });

  Future<ChatMessagesPage> fetchMessages({
    required String conversationId,
    DateTime? beforeCreatedAt,
    int limit = 50,
  });

  Future<ChatMessage> sendMessage({
    required String conversationId,
    required String bodyText,
    required String clientMessageId,
  });

  Future<ChatMessage> deleteMyMessage({required String messageId});

  Future<void> markConversationRead({required String conversationId});

  /// Subscribes to Realtime changes for [conversationId] and returns an
  /// unsubscribe callback that cleans up the underlying channel.
  VoidCallback subscribeToConversation({
    required String conversationId,
    required ChatRealtimeCallback onChanged,
  });
}

typedef ChatRpcCaller =
    Future<dynamic> Function(String rpcName, Map<String, dynamic>? params);

/// Supabase RPC + Realtime implementation of [ChatRepository].
///
/// Sender and participant identities are derived strictly server-side from
/// `auth.uid()` and never passed from the client.
class SupabaseChatRepository implements ChatRepository {
  const SupabaseChatRepository({
    required this.bootstrapResult,
    this.timeout = const Duration(seconds: 15),
    @visibleForTesting this.rpcCaller,
  });

  final SupabaseBootstrapResult bootstrapResult;
  final Duration timeout;
  @visibleForTesting
  final ChatRpcCaller? rpcCaller;

  static final RegExp _jwtExpiredPattern = RegExp(
    r'\bjwt\s+expired\b',
    caseSensitive: false,
  );

  SupabaseClient _requireClient() {
    if (!bootstrapResult.isReady || bootstrapResult.client == null) {
      throw const ConfigurationException(
        'Backend service is not configured. Check environment setup.',
        code: 'supabase_unconfigured',
      );
    }
    return bootstrapResult.client!;
  }

  Future<dynamic> _invokeRpc(
    String rpcName, {
    Map<String, dynamic>? params,
    required String rejectedLabel,
    required String timeoutMessage,
    required String unexpectedLogMessage,
    required String unexpectedMessage,
    required String unexpectedCode,
  }) async {
    try {
      final override = rpcCaller;
      if (override != null) {
        return await override(rpcName, params).timeout(timeout);
      }
      final client = _requireClient();
      if (params == null) {
        return await client.rpc(rpcName).timeout(timeout);
      }
      return await client.rpc(rpcName, params: params).timeout(timeout);
    } on AppException {
      rethrow;
    } on AuthException catch (err) {
      AppLogger.warning(
        'SupabaseChatRepository',
        '$rejectedLabel auth rejected (status: ${err.statusCode}).',
      );
      throw AuthFailureException(
        'Your session has expired. Please sign in again.',
        code: err.code ?? err.statusCode ?? 'session_expired',
      );
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseChatRepository',
        '$rejectedLabel rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw NetworkException(timeoutMessage, code: 'timeout');
    } on SocketException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error('SupabaseChatRepository', unexpectedLogMessage, err);
      throw UnexpectedAppException(unexpectedMessage, code: unexpectedCode);
    }
  }

  Map<String, dynamic> _coerceJsonMap(Object? raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    throw const UnexpectedAppException(
      'Received an invalid chat response from the server.',
      code: 'invalid_payload',
    );
  }

  @override
  Future<List<ExchangeConversationSummary>> fetchMyConversations() async {
    final raw = await _invokeRpc(
      'get_my_conversations',
      rejectedLabel: 'Load conversations',
      timeoutMessage: 'Loading conversations timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error loading conversations',
      unexpectedMessage: 'Could not load conversations right now.',
      unexpectedCode: 'fetch_conversations_unexpected',
    );
    if (raw is! List) {
      throw const UnexpectedAppException(
        'Received an unexpected response while loading conversations.',
        code: 'invalid_payload',
      );
    }
    return raw
        .whereType<Map>()
        .map(
          (item) => ExchangeConversationSummary.fromJson(
            Map<String, dynamic>.from(item),
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<ExchangeConversationSummary> ensureExchangeConversation({
    required String allocationId,
  }) async {
    final trimmed = allocationId.trim();
    if (trimmed.isEmpty) {
      throw const ValidationException(
        'Allocation reference is required.',
        code: 'invalid_allocation',
      );
    }
    final raw = await _invokeRpc(
      'ensure_exchange_conversation',
      params: <String, dynamic>{'p_allocation_id': trimmed},
      rejectedLabel: 'Open conversation',
      timeoutMessage: 'Opening exchange chat timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error opening conversation',
      unexpectedMessage: 'Could not open exchange chat right now.',
      unexpectedCode: 'ensure_conversation_unexpected',
    );
    return ExchangeConversationSummary.fromJson(_coerceJsonMap(raw));
  }

  @override
  Future<ChatMessagesPage> fetchMessages({
    required String conversationId,
    DateTime? beforeCreatedAt,
    int limit = 50,
  }) async {
    final trimmed = conversationId.trim();
    if (trimmed.isEmpty) {
      throw const ValidationException(
        'Conversation reference is required.',
        code: 'invalid_conversation',
      );
    }
    final raw = await _invokeRpc(
      'get_conversation_messages',
      params: <String, dynamic>{
        'p_conversation_id': trimmed,
        'p_before_created_at': beforeCreatedAt?.toUtc().toIso8601String(),
        'p_limit': limit,
      },
      rejectedLabel: 'Load messages',
      timeoutMessage: 'Loading messages timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error loading messages',
      unexpectedMessage: 'Could not load messages right now.',
      unexpectedCode: 'fetch_messages_unexpected',
    );
    try {
      return ChatMessagesPage.fromJson(_coerceJsonMap(raw));
    } on FormatException {
      throw const UnexpectedAppException(
        'Received an invalid chat messages payload.',
        code: 'invalid_payload',
      );
    }
  }

  @override
  Future<ChatMessage> sendMessage({
    required String conversationId,
    required String bodyText,
    required String clientMessageId,
  }) async {
    final validationError = MessageValidator.validateBody(bodyText);
    if (validationError != null) {
      throw ValidationException(validationError, code: 'invalid_message_body');
    }
    final normalizedBody = MessageValidator.normalizeBody(bodyText);

    final raw = await _invokeRpc(
      'send_exchange_message',
      params: <String, dynamic>{
        'p_conversation_id': conversationId.trim(),
        'p_body_text': normalizedBody,
        'p_client_message_id': clientMessageId.trim(),
      },
      rejectedLabel: 'Send message',
      timeoutMessage: 'Sending message timed out. Retry to resend safely.',
      unexpectedLogMessage: 'Unexpected error sending message',
      unexpectedMessage: 'Could not send message right now.',
      unexpectedCode: 'send_message_unexpected',
    );
    final message = ChatMessage.fromJson(_coerceJsonMap(raw));
    AppLogger.info(
      'SupabaseChatRepository',
      'Sent message (${message.id}) in conversation ($conversationId).',
    );
    return message;
  }

  @override
  Future<ChatMessage> deleteMyMessage({required String messageId}) async {
    final raw = await _invokeRpc(
      'delete_my_exchange_message',
      params: <String, dynamic>{'p_message_id': messageId.trim()},
      rejectedLabel: 'Delete message',
      timeoutMessage: 'Deleting message timed out. Please try again.',
      unexpectedLogMessage: 'Unexpected error deleting message',
      unexpectedMessage: 'Could not delete message right now.',
      unexpectedCode: 'delete_message_unexpected',
    );
    return ChatMessage.fromJson(_coerceJsonMap(raw));
  }

  @override
  Future<void> markConversationRead({required String conversationId}) async {
    await _invokeRpc(
      'mark_conversation_read',
      params: <String, dynamic>{'p_conversation_id': conversationId.trim()},
      rejectedLabel: 'Mark conversation read',
      timeoutMessage: 'Updating read status timed out.',
      unexpectedLogMessage: 'Unexpected error marking conversation read',
      unexpectedMessage: 'Could not update read status right now.',
      unexpectedCode: 'mark_read_unexpected',
    );
  }

  @override
  VoidCallback subscribeToConversation({
    required String conversationId,
    required ChatRealtimeCallback onChanged,
  }) {
    if (!bootstrapResult.isReady || bootstrapResult.client == null) {
      return () {};
    }
    final client = bootstrapResult.client!;
    final filter = PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'conversation_id',
      value: conversationId,
    );
    final channel = client
        .channel('exchange_chat:$conversationId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'messages',
          filter: filter,
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'conversations',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: conversationId,
          ),
          callback: (_) => onChanged(),
        )
        .subscribe();

    return () {
      unawaited(client.removeChannel(channel));
    };
  }

  @visibleForTesting
  AppException mapPostgrestError(PostgrestException err) =>
      _mapPostgrestError(err);

  AppException _mapPostgrestError(PostgrestException err) {
    final msg = err.message;
    final pgCode = err.code?.trim().toUpperCase();
    if (pgCode == 'PGRST301' || _jwtExpiredPattern.hasMatch(msg)) {
      return const AuthFailureException(
        'Your session has expired. Please sign in again.',
        code: 'session_expired',
      );
    }
    if (msg.contains('ACCOUNT_SUSPENDED')) {
      return const AuthFailureException(
        'Your account is currently suspended or inactive.',
        code: 'account_suspended',
      );
    }
    if (msg.contains('UNAUTHORIZED') || msg.contains('NOT_PROVISIONED')) {
      return const AuthFailureException(
        'You do not have access to this conversation.',
        code: 'unauthorized',
      );
    }
    if (msg.contains('CONVERSATION_UNAVAILABLE')) {
      return const ValidationException(
        'Messaging is unavailable because this exchange is frozen or blocked.',
        code: 'conversation_unavailable',
      );
    }
    if (msg.contains('INVALID_MESSAGE_BODY')) {
      return const ValidationException(
        'Message must be between 1 and 2000 characters.',
        code: 'invalid_message_body',
      );
    }
    if (msg.contains('IDEMPOTENCY_CONFLICT')) {
      return const ValidationException(
        'Message conflict detected. Refresh the chat and try again.',
        code: 'idempotency_conflict',
      );
    }
    if (msg.contains('ALLOCATION_NOT_FOUND') ||
        msg.contains('INVALID_CONVERSATION') ||
        msg.contains('INVALID_ALLOCATION') ||
        msg.contains('INVALID_MESSAGE')) {
      return const ValidationException(
        'Exchange conversation could not be found.',
        code: 'conversation_not_found',
      );
    }
    return UnexpectedAppException(
      'Unable to update exchange chat right now. Please try again.',
      code: err.code ?? 'rpc_error',
    );
  }
}

final chatRepositoryProvider = Provider<ChatRepository>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapProvider);
  return SupabaseChatRepository(bootstrapResult: bootstrap);
});
