import 'package:flutter/foundation.dart';

import '../../matching/domain/exchange_dispute.dart';

/// Filter options supported by `public.get_moderator_dispute_queue`.
enum ModeratorQueueFilter {
  active,
  open,
  underReview,
  appealed,
  resolvedCompleted,
  resolvedCancelled,
  closed;

  String get dbValue {
    switch (this) {
      case ModeratorQueueFilter.active:
        return 'active';
      case ModeratorQueueFilter.open:
        return 'open';
      case ModeratorQueueFilter.underReview:
        return 'under_review';
      case ModeratorQueueFilter.appealed:
        return 'appealed';
      case ModeratorQueueFilter.resolvedCompleted:
        return 'resolved_completed';
      case ModeratorQueueFilter.resolvedCancelled:
        return 'resolved_cancelled';
      case ModeratorQueueFilter.closed:
        return 'closed';
    }
  }

  String get label {
    switch (this) {
      case ModeratorQueueFilter.active:
        return 'Active';
      case ModeratorQueueFilter.open:
        return 'Open';
      case ModeratorQueueFilter.underReview:
        return 'Under Review';
      case ModeratorQueueFilter.appealed:
        return 'Appealed';
      case ModeratorQueueFilter.resolvedCompleted:
        return 'Resolved Completed';
      case ModeratorQueueFilter.resolvedCancelled:
        return 'Resolved Cancelled';
      case ModeratorQueueFilter.closed:
        return 'Closed';
    }
  }

  static ModeratorQueueFilter fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'open':
        return ModeratorQueueFilter.open;
      case 'under_review':
        return ModeratorQueueFilter.underReview;
      case 'appealed':
        return ModeratorQueueFilter.appealed;
      case 'resolved_completed':
        return ModeratorQueueFilter.resolvedCompleted;
      case 'resolved_cancelled':
        return ModeratorQueueFilter.resolvedCancelled;
      case 'closed':
        return ModeratorQueueFilter.closed;
      case 'active':
      default:
        return ModeratorQueueFilter.active;
    }
  }
}

/// Triage queue item returned by `public.get_moderator_dispute_queue`.
///
/// Uses public `LEX-XXXXXX` identifiers only and omits PII and exact GPS.
@immutable
class ModeratorDisputeQueueItem {
  const ModeratorDisputeQueueItem({
    required this.disputeId,
    required this.allocationId,
    required this.status,
    required this.reasonCode,
    required this.allocatedAmountPaise,
    required this.allocationStatus,
    this.sessionStatus,
    required this.cashProviderPublicId,
    required this.upiProviderPublicId,
    required this.openedByRole,
    required this.isAssignedToMe,
    this.claimedAt,
    this.resolvedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ModeratorDisputeQueueItem.fromJson(Map<String, dynamic> json) {
    final disputeId = json['dispute_id']?.toString().trim() ?? '';
    final allocationId = json['allocation_id']?.toString().trim() ?? '';
    final cashPublicId =
        json['cash_provider_public_id']?.toString().trim() ?? '';
    final upiPublicId = json['upi_provider_public_id']?.toString().trim() ?? '';
    final createdAt = _parseRequiredDateTime(json['created_at']);
    final updatedAt = _tryParseDateTime(json['updated_at']) ?? createdAt;
    final allocatedPaise = (json['allocated_amount_paise'] as num?)?.toInt();

    if (disputeId.isEmpty || allocationId.isEmpty || allocatedPaise == null) {
      throw const FormatException('Invalid moderator dispute queue item.');
    }

    return ModeratorDisputeQueueItem(
      disputeId: disputeId,
      allocationId: allocationId,
      status: DisputeStatus.fromString(json['status']?.toString()),
      reasonCode: DisputeReasonCode.fromString(json['reason_code']?.toString()),
      allocatedAmountPaise: allocatedPaise,
      allocationStatus:
          json['allocation_status']?.toString().trim() ?? 'unknown',
      sessionStatus: json['session_status']?.toString().trim(),
      cashProviderPublicId: cashPublicId.isEmpty ? 'Unknown' : cashPublicId,
      upiProviderPublicId: upiPublicId.isEmpty ? 'Unknown' : upiPublicId,
      openedByRole: json['opened_by_role']?.toString().trim() ?? 'unknown',
      isAssignedToMe: json['is_assigned_to_me'] == true,
      claimedAt: _tryParseDateTime(json['claimed_at']),
      resolvedAt: _tryParseDateTime(json['resolved_at']),
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  final String disputeId;
  final String allocationId;
  final DisputeStatus status;
  final DisputeReasonCode reasonCode;
  final int allocatedAmountPaise;
  final String allocationStatus;
  final String? sessionStatus;
  final String cashProviderPublicId;
  final String upiProviderPublicId;
  final String openedByRole;
  final bool isAssignedToMe;
  final DateTime? claimedAt;
  final DateTime? resolvedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isUnclaimedOpen =>
      status == DisputeStatus.open && !isAssignedToMe && claimedAt == null;

  bool get isClaimedByAnotherModerator =>
      !isAssignedToMe &&
      (status == DisputeStatus.underReview ||
          status == DisputeStatus.appealed ||
          claimedAt != null);

  bool get isResolvableByMe =>
      isAssignedToMe &&
      (status == DisputeStatus.underReview || status == DisputeStatus.appealed);

  String get openedByRoleLabel {
    switch (openedByRole) {
      case 'cash_provider':
        return 'Cash Provider ($cashProviderPublicId)';
      case 'upi_provider':
        return 'UPI Provider ($upiProviderPublicId)';
      default:
        return 'Participant';
    }
  }
}

/// Keyset-paginated queue response from `public.get_moderator_dispute_queue`.
@immutable
class ModeratorDisputeQueuePage {
  const ModeratorDisputeQueuePage({
    required this.items,
    required this.statusFilter,
    required this.limit,
    required this.hasMore,
    this.nextCursorCreatedAt,
    this.nextCursorId,
  });

  factory ModeratorDisputeQueuePage.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = rawItems is List
        ? rawItems
              .whereType<Map>()
              .map(
                (item) => ModeratorDisputeQueueItem.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList(growable: false)
        : const <ModeratorDisputeQueueItem>[];

    final hasMore = json['has_more'] == true;
    final nextCreatedAt = hasMore
        ? _tryParseDateTime(json['next_cursor_created_at'])
        : null;
    final nextId = hasMore ? json['next_cursor_id']?.toString().trim() : null;

    return ModeratorDisputeQueuePage(
      items: items,
      statusFilter: ModeratorQueueFilter.fromString(
        json['status_filter']?.toString(),
      ),
      limit: (json['limit'] as num?)?.toInt() ?? 25,
      hasMore:
          hasMore &&
          nextCreatedAt != null &&
          nextId != null &&
          nextId.isNotEmpty,
      nextCursorCreatedAt: nextCreatedAt,
      nextCursorId: nextId,
    );
  }

  final List<ModeratorDisputeQueueItem> items;
  final ModeratorQueueFilter statusFilter;
  final int limit;
  final bool hasMore;
  final DateTime? nextCursorCreatedAt;
  final String? nextCursorId;
}

DateTime _parseRequiredDateTime(Object? raw) {
  final parsed = _tryParseDateTime(raw);
  if (parsed == null) {
    throw const FormatException('Missing or invalid timestamp in queue item.');
  }
  return parsed;
}

DateTime? _tryParseDateTime(Object? raw) {
  if (raw == null) return null;
  final text = raw.toString().trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text);
}
