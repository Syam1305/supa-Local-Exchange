import 'package:flutter/foundation.dart';

import '../../identity/domain/platform_identity.dart';
import '../../intents/domain/liquidity_intent.dart';
import '../../chat/domain/exchange_conversation.dart';
import 'exchange_dispute.dart';
import 'exchange_session.dart';
import 'location_proposal.dart';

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
    this.completedAt,
    this.cancelledAt,
    this.cancellationReason,
    this.cashProviderConfirmedAt,
    this.upiProviderConfirmedAt,
    this.myConfirmedAt,
    this.peerConfirmedAt,
    bool? viewerHasConfirmed,
    bool? peerHasConfirmed,
    this.exchangeSession,
    this.dispute,
    this.conversation,
    this.locationProposals = const <LocationProposal>[],
  }) : _viewerHasConfirmedOverride = viewerHasConfirmed,
       _peerHasConfirmedOverride = peerHasConfirmed;

  factory MatchAllocationSummary.fromJson(Map<String, dynamic> json) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final allocId = json['id']?.toString() ?? '';
    final viewerIsCash = json['viewer_is_cash_provider'] == true;
    final cashConfirmedAt = _tryParseDateTime(
      json['cash_provider_confirmed_at'],
    );
    final upiConfirmedAt = _tryParseDateTime(json['upi_provider_confirmed_at']);
    final myConfirmedAt =
        _tryParseDateTime(json['my_confirmed_at']) ??
        (viewerIsCash ? cashConfirmedAt : upiConfirmedAt);
    final peerConfirmedAt =
        _tryParseDateTime(json['peer_confirmed_at']) ??
        (viewerIsCash ? upiConfirmedAt : cashConfirmedAt);
    final viewerHasConfirmed = json['viewer_has_confirmed'] is bool
        ? json['viewer_has_confirmed'] as bool
        : myConfirmedAt != null;
    final peerHasConfirmed = json['peer_has_confirmed'] is bool
        ? json['peer_has_confirmed'] as bool
        : peerConfirmedAt != null;

    final rawSession = json['exchange_session'];
    final session = rawSession is Map
        ? ExchangeSession.fromJson(
            Map<String, dynamic>.from(rawSession),
            fallbackAllocationId: allocId,
            cashProviderConfirmedAt: cashConfirmedAt,
            upiProviderConfirmedAt: upiConfirmedAt,
            viewerHasConfirmed: viewerHasConfirmed,
            peerHasConfirmed: peerHasConfirmed,
          )
        : null;

    final rawDispute = json['dispute'];
    final dispute = rawDispute is Map
        ? ExchangeDisputeSummary.fromJson(Map<String, dynamic>.from(rawDispute))
        : null;

    final rawConversation = json['conversation'];
    final conversation = rawConversation is Map
        ? AllocationConversationSummary.fromJson(
            Map<String, dynamic>.from(rawConversation),
          )
        : null;

    final rawProposals = json['location_proposals'];
    final proposals = rawProposals is List
        ? rawProposals
              .whereType<Map>()
              .map(
                (item) => LocationProposal.fromJson(
                  Map<String, dynamic>.from(item),
                  fallbackSessionId: session?.id,
                ),
              )
              .toList(growable: false)
        : const <LocationProposal>[];

    return MatchAllocationSummary(
      id: allocId,
      allocatedAmountPaise: (json['allocated_amount_paise'] as num).toInt(),
      status: json['status']?.toString() ?? 'reserved',
      cashProviderIntentId: json['cash_provider_intent_id'].toString(),
      upiProviderIntentId: json['upi_provider_intent_id'].toString(),
      viewerIsCashProvider: viewerIsCash,
      reservedAt: _tryParseDateTime(json['reserved_at']) ?? epoch,
      reservationExpiresAt:
          _tryParseDateTime(json['reservation_expires_at']) ?? epoch,
      completedAt: _tryParseDateTime(json['completed_at']),
      cancelledAt: _tryParseDateTime(json['cancelled_at']),
      cancellationReason: json['cancellation_reason']?.toString(),
      cashProviderConfirmedAt: cashConfirmedAt,
      upiProviderConfirmedAt: upiConfirmedAt,
      myConfirmedAt: myConfirmedAt,
      peerConfirmedAt: peerConfirmedAt,
      viewerHasConfirmed: viewerHasConfirmed,
      peerHasConfirmed: peerHasConfirmed,
      exchangeSession: session,
      dispute: dispute,
      conversation: conversation,
      locationProposals: proposals,
    );
  }

  static DateTime? _tryParseDateTime(Object? raw) {
    if (raw == null) return null;
    return DateTime.tryParse(raw.toString());
  }

  final String id;
  final int allocatedAmountPaise;
  final String status;
  final String cashProviderIntentId;
  final String upiProviderIntentId;
  final bool viewerIsCashProvider;
  final DateTime reservedAt;
  final DateTime reservationExpiresAt;
  final DateTime? completedAt;
  final DateTime? cancelledAt;
  final String? cancellationReason;
  final DateTime? cashProviderConfirmedAt;
  final DateTime? upiProviderConfirmedAt;
  final DateTime? myConfirmedAt;
  final DateTime? peerConfirmedAt;
  final bool? _viewerHasConfirmedOverride;
  final bool? _peerHasConfirmedOverride;
  final ExchangeSession? exchangeSession;
  final ExchangeDisputeSummary? dispute;
  final AllocationConversationSummary? conversation;
  final List<LocationProposal> locationProposals;

  bool get viewerHasConfirmed =>
      _viewerHasConfirmedOverride ??
      (myConfirmedAt != null ||
          (viewerIsCashProvider
              ? cashProviderConfirmedAt != null
              : upiProviderConfirmedAt != null));

  bool get peerHasConfirmed =>
      _peerHasConfirmedOverride ??
      (peerConfirmedAt != null ||
          (viewerIsCashProvider
              ? upiProviderConfirmedAt != null
              : cashProviderConfirmedAt != null));

  String get myRoleLabel =>
      viewerIsCashProvider ? 'Providing Cash' : 'Providing UPI';

  DateTime? get effectiveMeetupExpiryDeadline {
    if (status != 'meeting_confirmed') return null;
    final anchor = (exchangeSession?.scheduledMeetAt ?? reservationExpiresAt)
        .toUtc();
    return anchor.add(const Duration(hours: 4));
  }

  bool isExpiredAt(DateTime nowUtc) {
    if (status == 'expired') return true;
    if (status == 'reserved' || status == 'meeting_proposed') {
      return !reservationExpiresAt.toUtc().isAfter(nowUtc);
    }
    if (status == 'meeting_confirmed') {
      final deadline = effectiveMeetupExpiryDeadline!;
      return !deadline.isAfter(nowUtc);
    }
    return false;
  }

  bool get isCancelled =>
      status.startsWith('cancelled_') || status == 'resolved_cancelled';

  bool get isInProgress => status == 'in_progress';

  bool get isCompleted =>
      status == 'completed' || status == 'resolved_completed';

  bool get isResolvedCompleted => status == 'resolved_completed';

  bool get isDisputed => status == 'disputed';

  bool get isResolved =>
      status == 'resolved_completed' || status == 'resolved_cancelled';

  bool get isConversationReadOnly =>
      isCompleted || isCancelled || isDisputed || status == 'expired';

  bool get isTerminal => isCompleted || isCancelled || status == 'expired';

  bool get isActiveHoldStatus =>
      status == 'reserved' ||
      status == 'meeting_proposed' ||
      status == 'meeting_confirmed';

  bool canCancelAt(DateTime nowUtc) =>
      isActiveHoldStatus && !isExpiredAt(nowUtc);

  LocationProposal? get pendingProposal {
    for (final proposal in locationProposals) {
      if (proposal.isPending) return proposal;
    }
    return null;
  }

  LocationProposal? get agreedProposal {
    final agreedId = exchangeSession?.agreedLocationProposalId;
    if (agreedId != null) {
      for (final proposal in locationProposals) {
        if (proposal.id == agreedId) return proposal;
      }
    }
    for (final proposal in locationProposals) {
      if (proposal.isApproved) return proposal;
    }
    return null;
  }

  bool canProposeMeetingAt(DateTime nowUtc) {
    if (status != 'reserved' && status != 'meeting_proposed') {
      return false;
    }
    if (isExpiredAt(nowUtc) || pendingProposal != null) {
      return false;
    }
    final sessionStatus = exchangeSession?.status;
    if (sessionStatus == ExchangeSessionStatus.cancelled ||
        sessionStatus == ExchangeSessionStatus.completed ||
        sessionStatus == ExchangeSessionStatus.disputed) {
      return false;
    }
    return true;
  }

  bool canConfirmCompletionAt(DateTime nowUtc) {
    if (isDisputed ||
        exchangeSession?.status == ExchangeSessionStatus.disputed) {
      return false;
    }
    if (status != 'meeting_confirmed' && status != 'in_progress') {
      return false;
    }
    if (isExpiredAt(nowUtc)) {
      return false;
    }
    return !viewerHasConfirmed;
  }

  bool canOpenDisputeAt(DateTime nowUtc) {
    if (dispute != null ||
        isDisputed ||
        isTerminal ||
        exchangeSession?.status == ExchangeSessionStatus.disputed) {
      return false;
    }
    if (status == 'in_progress') {
      return true;
    }
    return status == 'meeting_confirmed' && !isExpiredAt(nowUtc);
  }

  String statusDisplayLabel(DateTime nowUtc) {
    if (isExpiredAt(nowUtc)) {
      return 'Match expired';
    }
    switch (status) {
      case 'reserved':
        return 'Match reserved';
      case 'meeting_proposed':
        return 'Meeting proposal pending';
      case 'meeting_confirmed':
        return 'Meeting confirmed';
      case 'in_progress':
        return 'Exchange in progress';
      case 'completed':
        return 'Exchange completed';
      case 'resolved_completed':
        return 'Exchange resolved (completed)';
      case 'cancelled_by_cash_provider':
        return 'Cancelled by cash provider';
      case 'cancelled_by_upi_provider':
        return 'Cancelled by UPI provider';
      case 'cancelled_by_system':
        return 'Cancelled by system';
      case 'resolved_cancelled':
        return 'Cancelled (resolved)';
      case 'disputed':
        return 'Disputed';
      case 'expired':
        return 'Match expired';
      default:
        return status.replaceAll('_', ' ');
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
    this.isCounterpartyBlockedByMe = false,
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
      isCounterpartyBlockedByMe: json['is_counterparty_blocked_by_me'] == true,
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
  final bool isCounterpartyBlockedByMe;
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
