import 'package:flutter/foundation.dart';

import '../../identity/domain/platform_identity.dart';
import '../../intents/domain/liquidity_intent.dart';

enum MatchViewerRole {
  requester,
  target;

  static MatchViewerRole fromString(String? raw) {
    return raw?.trim().toLowerCase() == 'requester'
        ? MatchViewerRole.requester
        : MatchViewerRole.target;
  }
}

enum MatchRequestStatus {
  pending,
  declined,
  withdrawn,
  expired,
  convertedToAllocation;

  static MatchRequestStatus fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'pending':
        return MatchRequestStatus.pending;
      case 'declined':
        return MatchRequestStatus.declined;
      case 'withdrawn':
        return MatchRequestStatus.withdrawn;
      case 'expired':
        return MatchRequestStatus.expired;
      case 'converted_to_allocation':
        return MatchRequestStatus.convertedToAllocation;
      default:
        throw FormatException('Unsupported match_request status: $raw');
    }
  }

  String get label {
    switch (this) {
      case MatchRequestStatus.pending:
        return 'Pending';
      case MatchRequestStatus.declined:
        return 'Declined';
      case MatchRequestStatus.withdrawn:
        return 'Withdrawn';
      case MatchRequestStatus.expired:
        return 'Expired';
      case MatchRequestStatus.convertedToAllocation:
        return 'Reserved';
    }
  }
}

enum MatchAction {
  accept,
  decline,
  withdraw;

  String get dbValue => name;
}

@immutable
class MatchAllocationSummary {
  const MatchAllocationSummary({
    required this.id,
    required this.allocatedAmountPaise,
    required this.status,
    required this.cashProviderIntentId,
    required this.upiProviderIntentId,
    required this.viewerIsCashProvider,
    required this.reservedAt,
    required this.reservationExpiresAt,
  });

  factory MatchAllocationSummary.fromJson(Map<String, dynamic> json) {
    return MatchAllocationSummary(
      id: json['id'].toString(),
      allocatedAmountPaise: (json['allocated_amount_paise'] as num).toInt(),
      status: json['status']?.toString() ?? 'reserved',
      cashProviderIntentId: json['cash_provider_intent_id'].toString(),
      upiProviderIntentId: json['upi_provider_intent_id'].toString(),
      viewerIsCashProvider: json['viewer_is_cash_provider'] == true,
      reservedAt: DateTime.parse(json['reserved_at'].toString()),
      reservationExpiresAt: DateTime.parse(
        json['reservation_expires_at'].toString(),
      ),
    );
  }

  final String id;
  final int allocatedAmountPaise;
  final String status;
  final String cashProviderIntentId;
  final String upiProviderIntentId;
  final bool viewerIsCashProvider;
  final DateTime reservedAt;
  final DateTime reservationExpiresAt;

  String get myRoleLabel =>
      viewerIsCashProvider ? 'Providing Cash' : 'Providing UPI';

  bool isExpiredAt(DateTime nowUtc) =>
      status == 'expired' ||
      ((status == 'reserved' || status == 'meeting_proposed') &&
          !reservationExpiresAt.toUtc().isAfter(nowUtc));

  bool get isCancelled =>
      status.startsWith('cancelled_') || status == 'resolved_cancelled';

  bool get isActiveHoldStatus =>
      status == 'reserved' ||
      status == 'meeting_proposed' ||
      status == 'meeting_confirmed';

  bool canCancelAt(DateTime nowUtc) =>
      isActiveHoldStatus && !isExpiredAt(nowUtc);

  String statusDisplayLabel(DateTime nowUtc) {
    if (isExpiredAt(nowUtc)) {
      return 'Expired (Capacity Released)';
    }
    switch (status) {
      case 'reserved':
        return 'Reserved (In-App Hold)';
      case 'meeting_proposed':
        return 'Meeting Proposed';
      case 'meeting_confirmed':
        return 'Meeting Confirmed';
      case 'cancelled_by_cash_provider':
        return 'Cancelled by Cash Provider';
      case 'cancelled_by_upi_provider':
        return 'Cancelled by UPI Provider';
      case 'cancelled_by_system':
        return 'Cancelled by System';
      case 'completed':
      case 'resolved_completed':
        return 'Completed';
      case 'disputed':
        return 'Disputed';
      default:
        return status.toUpperCase();
    }
  }
}

@immutable
class MatchEventEntry {
  const MatchEventEntry({
    required this.id,
    required this.eventType,
    required this.actorIsMe,
    required this.createdAt,
  });

  factory MatchEventEntry.fromJson(Map<String, dynamic> json) {
    return MatchEventEntry(
      id: json['id']?.toString() ?? '',
      eventType: json['event_type']?.toString() ?? '',
      actorIsMe: json['actor_is_me'] == true,
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  final String id;
  final String eventType;
  final bool actorIsMe;
  final DateTime createdAt;
}

/// Immutable user-scoped match request and linked allocation projection.
@immutable
class MatchRequestRecord {
  const MatchRequestRecord({
    required this.id,
    required this.viewerRole,
    required this.requesterIntentId,
    required this.targetIntentId,
    required this.proposedAmountPaise,
    required this.status,
    required this.expiresAt,
    required this.createdAt,
    required this.updatedAt,
    required this.requesterHaveType,
    required this.requesterNeedType,
    required this.requesterAreaLabel,
    required this.targetHaveType,
    required this.targetNeedType,
    required this.targetAreaLabel,
    required this.counterpartyPublicId,
    required this.counterpartyDisplayName,
    required this.counterpartyPreferredCity,
    required this.counterpartyReliabilityTier,
    required this.counterpartyCompletedExchanges,
    this.respondedAt,
    this.allocation,
    this.events = const [],
  });

  factory MatchRequestRecord.fromJson(Map<String, dynamic> json) {
    final rawAlloc = json['allocation'];
    final allocation = rawAlloc is Map
        ? MatchAllocationSummary.fromJson(Map<String, dynamic>.from(rawAlloc))
        : null;

    final rawEvents = json['events'];
    final events = rawEvents is List
        ? rawEvents
              .whereType<Map>()
              .map(
                (item) =>
                    MatchEventEntry.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList(growable: false)
        : const <MatchEventEntry>[];

    return MatchRequestRecord(
      id: json['id'].toString(),
      viewerRole: MatchViewerRole.fromString(json['viewer_role']?.toString()),
      requesterIntentId: json['requester_intent_id'].toString(),
      targetIntentId: json['target_intent_id'].toString(),
      proposedAmountPaise: (json['proposed_amount_paise'] as num).toInt(),
      status: MatchRequestStatus.fromString(json['status']?.toString()),
      expiresAt: DateTime.parse(json['expires_at'].toString()),
      respondedAt: json['responded_at'] == null
          ? null
          : DateTime.tryParse(json['responded_at'].toString()),
      createdAt: DateTime.parse(json['created_at'].toString()),
      updatedAt: DateTime.parse(json['updated_at'].toString()),
      requesterHaveType: LiquidityType.fromString(
        json['requester_have_type']?.toString(),
      ),
      requesterNeedType: LiquidityType.fromString(
        json['requester_need_type']?.toString(),
      ),
      requesterAreaLabel: json['requester_area_label']?.toString() ?? '',
      targetHaveType: LiquidityType.fromString(
        json['target_have_type']?.toString(),
      ),
      targetNeedType: LiquidityType.fromString(
        json['target_need_type']?.toString(),
      ),
      targetAreaLabel: json['target_area_label']?.toString() ?? '',
      counterpartyPublicId: json['counterparty_public_id']?.toString() ?? '',
      counterpartyDisplayName:
          json['counterparty_display_name']?.toString() ?? '',
      counterpartyPreferredCity:
          json['counterparty_preferred_city']?.toString() ?? '',
      counterpartyReliabilityTier: ReliabilityTier.fromString(
        json['counterparty_reliability_tier']?.toString(),
      ),
      counterpartyCompletedExchanges:
          (json['counterparty_completed_exchanges'] as num?)?.toInt() ?? 0,
      allocation: allocation,
      events: events,
    );
  }

  final String id;
  final MatchViewerRole viewerRole;
  final String requesterIntentId;
  final String targetIntentId;
  final int proposedAmountPaise;
  final MatchRequestStatus status;
  final DateTime expiresAt;
  final DateTime? respondedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final LiquidityType requesterHaveType;
  final LiquidityType requesterNeedType;
  final String requesterAreaLabel;
  final LiquidityType targetHaveType;
  final LiquidityType targetNeedType;
  final String targetAreaLabel;
  final String counterpartyPublicId;
  final String counterpartyDisplayName;
  final String counterpartyPreferredCity;
  final ReliabilityTier counterpartyReliabilityTier;
  final int counterpartyCompletedExchanges;
  final MatchAllocationSummary? allocation;
  final List<MatchEventEntry> events;

  bool get isPending => status == MatchRequestStatus.pending;

  bool isOverduePendingAt(DateTime nowUtc) =>
      isPending && !expiresAt.toUtc().isAfter(nowUtc);

  bool get isExpiredOrOverdue =>
      status == MatchRequestStatus.expired ||
      isOverduePendingAt(DateTime.now().toUtc());

  bool get isActionablePending =>
      isPending && expiresAt.toUtc().isAfter(DateTime.now().toUtc());

  bool get canRespond =>
      isActionablePending && viewerRole == MatchViewerRole.target;

  bool get canWithdraw =>
      isActionablePending && viewerRole == MatchViewerRole.requester;

  String get mySwapSummary {
    final myHave = viewerRole == MatchViewerRole.requester
        ? requesterHaveType
        : targetHaveType;
    final myNeed = viewerRole == MatchViewerRole.requester
        ? requesterNeedType
        : targetNeedType;
    return 'You provide ${myHave.shortLabel} → Receive ${myNeed.shortLabel}';
  }

  String get counterpartyArea => viewerRole == MatchViewerRole.requester
      ? targetAreaLabel
      : requesterAreaLabel;
}
