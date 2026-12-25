import 'package:flutter/foundation.dart';

import '../../identity/domain/platform_identity.dart';

/// Canonical `public.conversations.status` lifecycle states.
enum ConversationStatus {
  active,
  readOnly,
  closed,
  blocked;

  static ConversationStatus fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'active':
        return ConversationStatus.active;
      case 'read_only':
        return ConversationStatus.readOnly;
      case 'closed':
        return ConversationStatus.closed;
      case 'blocked':
        return ConversationStatus.blocked;
      default:
        return ConversationStatus.readOnly;
    }
  }

  String get label {
    switch (this) {
      case ConversationStatus.active:
        return 'Active';
      case ConversationStatus.readOnly:
        return 'Read-only';
      case ConversationStatus.closed:
        return 'Closed';
      case ConversationStatus.blocked:
        return 'Unavailable';
    }
  }
}

/// Compact conversation reference attached to [MatchAllocationSummary] inside
/// `get_my_match_requests` and `respond_to_match_request` payloads.
@immutable
class AllocationConversationSummary {
  const AllocationConversationSummary({
    required this.id,
    required this.allocationId,
    required this.status,
    this.unreadCount = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  factory AllocationConversationSummary.fromJson(Map<String, dynamic> json) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return AllocationConversationSummary(
      id: json['id']?.toString().trim() ?? '',
      allocationId: json['allocation_id']?.toString().trim() ?? '',
      status: ConversationStatus.fromString(json['status']?.toString()),
      unreadCount: (json['unread_count'] as num?)?.toInt() ?? 0,
      createdAt: _tryParseDateTime(json['created_at']) ?? epoch,
      updatedAt: _tryParseDateTime(json['updated_at']) ?? epoch,
    );
  }

  static DateTime? _tryParseDateTime(Object? raw) {
    if (raw == null) return null;
    return DateTime.tryParse(raw.toString());
  }

  final String id;
  final String allocationId;
  final ConversationStatus status;
  final int unreadCount;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isActive => status == ConversationStatus.active;
  bool get isReadOnly => !isActive;

  AllocationConversationSummary copyWith({
    ConversationStatus? status,
    int? unreadCount,
    DateTime? updatedAt,
  }) {
    return AllocationConversationSummary(
      id: id,
      allocationId: allocationId,
      status: status ?? this.status,
      unreadCount: unreadCount ?? this.unreadCount,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Server-projected conversation summary returned by `get_my_conversations`,
/// `ensure_exchange_conversation`, and `get_conversation_messages`.
@immutable
class ExchangeConversationSummary {
  const ExchangeConversationSummary({
    required this.id,
    required this.allocationId,
    required this.matchRequestId,
    required this.status,
    required this.allocationStatus,
    required this.allocatedAmountPaise,
    required this.viewerIsCashProvider,
    required this.counterpartyPublicId,
    required this.counterpartyDisplayName,
    required this.counterpartyPreferredCity,
    required this.counterpartyReliabilityTier,
    this.isCounterpartyBlockedByMe = false,
    this.lastReadAt,
    this.isMuted = false,
    this.unreadCount = 0,
    this.lastMessagePreview,
    this.lastMessageAt,
    this.lastMessageFromMe,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ExchangeConversationSummary.fromJson(Map<String, dynamic> json) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return ExchangeConversationSummary(
      id: json['id']?.toString().trim() ?? '',
      allocationId: json['allocation_id']?.toString().trim() ?? '',
      matchRequestId: json['match_request_id']?.toString().trim() ?? '',
      status: ConversationStatus.fromString(json['status']?.toString()),
      allocationStatus:
          json['allocation_status']?.toString().trim() ?? 'reserved',
      allocatedAmountPaise:
          (json['allocated_amount_paise'] as num?)?.toInt() ?? 0,
      viewerIsCashProvider: json['viewer_is_cash_provider'] == true,
      counterpartyPublicId:
          json['counterparty_public_id']?.toString().trim() ?? '',
      counterpartyDisplayName:
          json['counterparty_display_name']?.toString().trim() ?? '',
      counterpartyPreferredCity:
          json['counterparty_preferred_city']?.toString().trim() ?? '',
      counterpartyReliabilityTier: ReliabilityTier.fromString(
        json['counterparty_reliability_tier']?.toString(),
      ),
      isCounterpartyBlockedByMe: json['is_counterparty_blocked_by_me'] == true,
      lastReadAt: _tryParseDateTime(json['last_read_at']),
      isMuted: json['is_muted'] == true,
      unreadCount: (json['unread_count'] as num?)?.toInt() ?? 0,
      lastMessagePreview: json['last_message_preview']?.toString(),
      lastMessageAt: _tryParseDateTime(json['last_message_at']),
      lastMessageFromMe: json['last_message_from_me'] is bool
          ? json['last_message_from_me'] as bool
          : null,
      createdAt: _tryParseDateTime(json['created_at']) ?? epoch,
      updatedAt: _tryParseDateTime(json['updated_at']) ?? epoch,
    );
  }

  static DateTime? _tryParseDateTime(Object? raw) {
    if (raw == null) return null;
    return DateTime.tryParse(raw.toString());
  }

  final String id;
  final String allocationId;
  final String matchRequestId;
  final ConversationStatus status;
  final String allocationStatus;
  final int allocatedAmountPaise;
  final bool viewerIsCashProvider;
  final String counterpartyPublicId;
  final String counterpartyDisplayName;
  final String counterpartyPreferredCity;
  final ReliabilityTier counterpartyReliabilityTier;
  final bool isCounterpartyBlockedByMe;
  final DateTime? lastReadAt;
  final bool isMuted;
  final int unreadCount;
  final String? lastMessagePreview;
  final DateTime? lastMessageAt;
  final bool? lastMessageFromMe;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isActive =>
      status == ConversationStatus.active &&
      const {
        'reserved',
        'meeting_proposed',
        'meeting_confirmed',
        'in_progress',
      }.contains(allocationStatus);

  bool get isReadOnly => !isActive;

  bool get canSendMessage => isActive && !isCounterpartyBlockedByMe;

  bool get hasUnread => unreadCount > 0;

  String get swapRoleLabel =>
      viewerIsCashProvider ? 'Providing Cash' : 'Providing UPI';

  ExchangeConversationSummary copyWith({
    ConversationStatus? status,
    String? allocationStatus,
    bool? isCounterpartyBlockedByMe,
    DateTime? lastReadAt,
    int? unreadCount,
    String? lastMessagePreview,
    bool clearLastMessagePreview = false,
    DateTime? lastMessageAt,
    bool? lastMessageFromMe,
    DateTime? updatedAt,
  }) {
    return ExchangeConversationSummary(
      id: id,
      allocationId: allocationId,
      matchRequestId: matchRequestId,
      status: status ?? this.status,
      allocationStatus: allocationStatus ?? this.allocationStatus,
      allocatedAmountPaise: allocatedAmountPaise,
      viewerIsCashProvider: viewerIsCashProvider,
      counterpartyPublicId: counterpartyPublicId,
      counterpartyDisplayName: counterpartyDisplayName,
      counterpartyPreferredCity: counterpartyPreferredCity,
      counterpartyReliabilityTier: counterpartyReliabilityTier,
      isCounterpartyBlockedByMe:
          isCounterpartyBlockedByMe ?? this.isCounterpartyBlockedByMe,
      lastReadAt: lastReadAt ?? this.lastReadAt,
      isMuted: isMuted,
      unreadCount: unreadCount ?? this.unreadCount,
      lastMessagePreview: clearLastMessagePreview
          ? null
          : (lastMessagePreview ?? this.lastMessagePreview),
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
      lastMessageFromMe: lastMessageFromMe ?? this.lastMessageFromMe,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
