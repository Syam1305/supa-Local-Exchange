import 'package:flutter/foundation.dart';

/// Single redacted chat message projection returned by
/// `public.get_admin_user_report_messages(...)`.
@immutable
class AdminUserReportMessage {
  const AdminUserReportMessage({
    required this.id,
    required this.senderPublicId,
    required this.senderRole,
    required this.bodyText,
    required this.isDeleted,
    required this.createdAt,
  });

  factory AdminUserReportMessage.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final createdAt = _tryParseUtcDateTime(json['created_at']);
    if (id.isEmpty || createdAt == null) {
      throw const FormatException('Invalid message entry in report messages.');
    }

    // D2 defense-in-depth: deleted messages NEVER expose bodyText, even if
    // malformed or tampered test data carries a non-null `body_text` field.
    final isDeleted = json['is_deleted'] == true;
    final bodyText = isDeleted ? null : json['body_text']?.toString();

    return AdminUserReportMessage(
      id: id,
      senderPublicId: json['sender_public_id']?.toString().trim() ?? 'Unknown',
      senderRole: json['sender_role']?.toString().trim() ?? 'unknown',
      bodyText: bodyText,
      isDeleted: isDeleted,
      createdAt: createdAt,
    );
  }

  final String id;
  final String senderPublicId;
  final String senderRole;
  final String? bodyText;
  final bool isDeleted;
  final DateTime createdAt;

  String get senderRoleLabel {
    switch (senderRole) {
      case 'reporter':
        return 'Reporter';
      case 'reported_user':
        return 'Reported User';
      default:
        return 'Participant';
    }
  }
}

/// Server-scoped D3/D6 message inspection response returned by
/// `public.get_admin_user_report_messages(p_report_id, p_limit, p_before_created_at, p_before_id)`.
@immutable
class AdminUserReportMessagesPage {
  const AdminUserReportMessagesPage({
    required this.reportId,
    this.conversationId,
    this.conversationStatus,
    required this.hasConversation,
    required this.lookbackDays,
    required this.windowStart,
    required this.windowEnd,
    required this.windowEndSource,
    required this.reportAgeExceeds30Days,
    required this.hasMessagesOutsideLookback,
    required this.hasMessagesAfterWindowEnd,
    this.windowDisclosure,
    required this.limit,
    required this.hasMore,
    this.nextBeforeCreatedAt,
    this.nextBeforeId,
    required this.messages,
  });

  factory AdminUserReportMessagesPage.fromJson(Map<String, dynamic> json) {
    final reportId = json['report_id']?.toString().trim() ?? '';
    final lookbackDays = (json['lookback_days'] as num?)?.toInt();
    final windowStart = _tryParseUtcDateTime(json['window_start']);
    final windowEnd = _tryParseUtcDateTime(json['window_end']);
    final windowEndSource = json['window_end_source']?.toString().trim() ?? '';
    final limit = (json['limit'] as num?)?.toInt();
    final rawMessages = json['messages'];

    if (reportId.isEmpty ||
        lookbackDays != 30 ||
        windowStart == null ||
        windowEnd == null ||
        (windowEndSource != 'resolved_at' && windowEndSource != 'now') ||
        limit == null ||
        limit < 1 ||
        rawMessages is! List) {
      throw const FormatException(
        'Invalid window metadata or messages payload from server.',
      );
    }

    final hasConversation = json['has_conversation'] == true;
    final conversationId = _nullableTrimmed(json['conversation_id']);
    if (hasConversation && conversationId == null) {
      throw const FormatException(
        'Message payload claims has_conversation=true without conversation_id.',
      );
    }

    final hasMore = json['has_more'] == true;
    final nextBeforeCreatedAt = hasMore
        ? _tryParseUtcDateTime(json['next_before_created_at'])
        : null;
    final nextBeforeId = hasMore
        ? _nullableTrimmed(json['next_before_id'])
        : null;
    if (hasMore && (nextBeforeCreatedAt == null || nextBeforeId == null)) {
      throw const FormatException(
        'Message payload indicated has_more=true without pagination cursor.',
      );
    }

    final messages = rawMessages
        .map((item) {
          if (item is! Map) {
            throw const FormatException('Invalid message element.');
          }
          return AdminUserReportMessage.fromJson(
            Map<String, dynamic>.from(item),
          );
        })
        .toList(growable: false);

    return AdminUserReportMessagesPage(
      reportId: reportId,
      conversationId: hasConversation ? conversationId : null,
      conversationStatus: hasConversation
          ? _nullableTrimmed(json['conversation_status'])
          : null,
      hasConversation: hasConversation,
      lookbackDays: lookbackDays!,
      windowStart: windowStart,
      windowEnd: windowEnd,
      windowEndSource: windowEndSource,
      reportAgeExceeds30Days: json['report_age_exceeds_30_days'] == true,
      hasMessagesOutsideLookback: json['has_messages_outside_lookback'] == true,
      hasMessagesAfterWindowEnd: json['has_messages_after_window_end'] == true,
      windowDisclosure: _nullableTrimmed(json['window_disclosure']),
      limit: limit,
      hasMore: hasMore,
      nextBeforeCreatedAt: nextBeforeCreatedAt,
      nextBeforeId: nextBeforeId,
      messages: messages,
    );
  }

  final String reportId;
  final String? conversationId;
  final String? conversationStatus;
  final bool hasConversation;
  final int lookbackDays;
  final DateTime windowStart;
  final DateTime windowEnd;
  final String windowEndSource;
  final bool reportAgeExceeds30Days;
  final bool hasMessagesOutsideLookback;
  final bool hasMessagesAfterWindowEnd;
  final String? windowDisclosure;
  final int limit;
  final bool hasMore;
  final DateTime? nextBeforeCreatedAt;
  final String? nextBeforeId;
  final List<AdminUserReportMessage> messages;

  bool get hasExplicitWindowExclusion =>
      (windowDisclosure != null && windowDisclosure!.isNotEmpty) ||
      reportAgeExceeds30Days ||
      hasMessagesOutsideLookback ||
      hasMessagesAfterWindowEnd;
}

String? _nullableTrimmed(Object? raw) {
  final text = raw?.toString().trim();
  if (text == null || text.isEmpty) return null;
  return text;
}

DateTime? _tryParseUtcDateTime(Object? raw) {
  if (raw == null) return null;
  final text = raw.toString().trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text)?.toUtc();
}
