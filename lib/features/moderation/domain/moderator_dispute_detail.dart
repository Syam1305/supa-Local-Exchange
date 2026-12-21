import 'package:flutter/foundation.dart';

import '../../identity/domain/platform_identity.dart';
import '../../matching/domain/exchange_dispute.dart';

@immutable
class ModeratorDisputeInfo {
  const ModeratorDisputeInfo({
    required this.id,
    required this.allocationId,
    required this.status,
    required this.reasonCode,
    required this.description,
    required this.openedByPublicId,
    required this.openedByRole,
    this.assignedModeratorId,
    this.claimedAt,
    this.resolutionSummary,
    this.resolvedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ModeratorDisputeInfo.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final allocationId = json['allocation_id']?.toString().trim() ?? '';
    final createdAt = _tryParseDateTime(json['created_at']);
    if (id.isEmpty || allocationId.isEmpty || createdAt == null) {
      throw const FormatException(
        'Invalid dispute metadata in detail payload.',
      );
    }
    return ModeratorDisputeInfo(
      id: id,
      allocationId: allocationId,
      status: DisputeStatus.fromString(json['status']?.toString()),
      reasonCode: DisputeReasonCode.fromString(json['reason_code']?.toString()),
      description: json['description']?.toString().trim() ?? '',
      openedByPublicId:
          json['opened_by_public_id']?.toString().trim() ?? 'Unknown',
      openedByRole: json['opened_by_role']?.toString().trim() ?? 'unknown',
      assignedModeratorId: json['assigned_moderator_id']?.toString().trim(),
      claimedAt: _tryParseDateTime(json['claimed_at']),
      resolutionSummary: json['resolution_summary']?.toString().trim(),
      resolvedAt: _tryParseDateTime(json['resolved_at']),
      createdAt: createdAt,
      updatedAt: _tryParseDateTime(json['updated_at']) ?? createdAt,
    );
  }

  final String id;
  final String allocationId;
  final DisputeStatus status;
  final DisputeReasonCode reasonCode;
  final String description;
  final String openedByPublicId;
  final String openedByRole;
  final String? assignedModeratorId;
  final DateTime? claimedAt;
  final String? resolutionSummary;
  final DateTime? resolvedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
}

@immutable
class ModeratorAllocationInfo {
  const ModeratorAllocationInfo({
    required this.id,
    required this.matchRequestId,
    required this.allocatedAmountPaise,
    required this.status,
    required this.reservedAt,
    required this.reservationExpiresAt,
    this.cashProviderConfirmedAt,
    this.upiProviderConfirmedAt,
    this.completedAt,
    this.cancelledAt,
    this.cancellationReason,
  });

  factory ModeratorAllocationInfo.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final matchRequestId = json['match_request_id']?.toString().trim() ?? '';
    final amountPaise = (json['allocated_amount_paise'] as num?)?.toInt();
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    if (id.isEmpty || amountPaise == null) {
      throw const FormatException('Invalid allocation metadata.');
    }
    return ModeratorAllocationInfo(
      id: id,
      matchRequestId: matchRequestId,
      allocatedAmountPaise: amountPaise,
      status: json['status']?.toString().trim() ?? 'unknown',
      reservedAt: _tryParseDateTime(json['reserved_at']) ?? epoch,
      reservationExpiresAt:
          _tryParseDateTime(json['reservation_expires_at']) ?? epoch,
      cashProviderConfirmedAt: _tryParseDateTime(
        json['cash_provider_confirmed_at'],
      ),
      upiProviderConfirmedAt: _tryParseDateTime(
        json['upi_provider_confirmed_at'],
      ),
      completedAt: _tryParseDateTime(json['completed_at']),
      cancelledAt: _tryParseDateTime(json['cancelled_at']),
      cancellationReason: json['cancellation_reason']?.toString().trim(),
    );
  }

  final String id;
  final String matchRequestId;
  final int allocatedAmountPaise;
  final String status;
  final DateTime reservedAt;
  final DateTime reservationExpiresAt;
  final DateTime? cashProviderConfirmedAt;
  final DateTime? upiProviderConfirmedAt;
  final DateTime? completedAt;
  final DateTime? cancelledAt;
  final String? cancellationReason;
}

@immutable
class ModeratorSessionInfo {
  const ModeratorSessionInfo({
    required this.id,
    required this.status,
    this.scheduledMeetAt,
    this.agreedLocationProposalId,
  });

  factory ModeratorSessionInfo.fromJson(Map<String, dynamic> json) {
    return ModeratorSessionInfo(
      id: json['id']?.toString().trim() ?? '',
      status: json['status']?.toString().trim() ?? 'unknown',
      scheduledMeetAt: _tryParseDateTime(json['scheduled_meet_at']),
      agreedLocationProposalId: json['agreed_location_proposal_id']
          ?.toString()
          .trim(),
    );
  }

  final String id;
  final String status;
  final DateTime? scheduledMeetAt;
  final String? agreedLocationProposalId;
}

@immutable
class ModeratorParticipantSummary {
  const ModeratorParticipantSummary({
    required this.publicId,
    required this.displayName,
    required this.preferredCity,
    required this.reliabilityTier,
    required this.completedExchangesCount,
    required this.cancelledAllocationsCount,
    required this.disputedAllocationsCount,
    this.areaLabel,
  });

  factory ModeratorParticipantSummary.fromJson(Map<String, dynamic> json) {
    final publicId = json['public_id']?.toString().trim() ?? '';
    return ModeratorParticipantSummary(
      publicId: publicId.isEmpty ? 'Unknown' : publicId,
      displayName: json['display_name']?.toString().trim() ?? '',
      preferredCity: json['preferred_city']?.toString().trim() ?? '',
      reliabilityTier: ReliabilityTier.fromString(
        json['reliability_tier']?.toString(),
      ),
      completedExchangesCount:
          (json['completed_exchanges_count'] as num?)?.toInt() ?? 0,
      cancelledAllocationsCount:
          (json['cancelled_allocations_count'] as num?)?.toInt() ?? 0,
      disputedAllocationsCount:
          (json['disputed_allocations_count'] as num?)?.toInt() ?? 0,
      areaLabel: json['area_label']?.toString().trim(),
    );
  }

  final String publicId;
  final String displayName;
  final String preferredCity;
  final ReliabilityTier reliabilityTier;
  final int completedExchangesCount;
  final int cancelledAllocationsCount;
  final int disputedAllocationsCount;
  final String? areaLabel;
}

@immutable
class ModeratorLocationSummary {
  const ModeratorLocationSummary({
    required this.id,
    required this.status,
    required this.placeName,
    required this.proposedByRole,
    this.proposedMeetAt,
    required this.isPublicPlaceAttested,
    this.respondedAt,
    required this.createdAt,
  });

  factory ModeratorLocationSummary.fromJson(Map<String, dynamic> json) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return ModeratorLocationSummary(
      id: json['id']?.toString().trim() ?? '',
      status: json['status']?.toString().trim() ?? 'unknown',
      placeName: json['place_name']?.toString().trim() ?? 'Public venue',
      proposedByRole: json['proposed_by_role']?.toString().trim() ?? 'unknown',
      proposedMeetAt: _tryParseDateTime(json['proposed_meet_at']),
      isPublicPlaceAttested: json['is_public_place_attested'] == true,
      respondedAt: _tryParseDateTime(json['responded_at']),
      createdAt: _tryParseDateTime(json['created_at']) ?? epoch,
    );
  }

  final String id;
  final String status;
  final String placeName;
  final String proposedByRole;
  final DateTime? proposedMeetAt;
  final bool isPublicPlaceAttested;
  final DateTime? respondedAt;
  final DateTime createdAt;
}

@immutable
class ModeratorTimelineEvent {
  const ModeratorTimelineEvent({
    required this.id,
    required this.eventType,
    required this.actorRole,
    required this.payload,
    required this.createdAt,
  });

  factory ModeratorTimelineEvent.fromJson(Map<String, dynamic> json) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final rawPayload = json['payload'];
    return ModeratorTimelineEvent(
      id: json['id']?.toString().trim() ?? '',
      eventType: json['event_type']?.toString().trim() ?? 'event',
      actorRole: json['actor_role']?.toString().trim() ?? 'system',
      payload: rawPayload is Map
          ? Map<String, dynamic>.from(rawPayload)
          : const <String, dynamic>{},
      createdAt: _tryParseDateTime(json['created_at']) ?? epoch,
    );
  }

  final String id;
  final String eventType;
  final String actorRole;
  final Map<String, dynamic> payload;
  final DateTime createdAt;
}

@immutable
class ModeratorConversationSummary {
  const ModeratorConversationSummary({required this.id, required this.status});

  factory ModeratorConversationSummary.fromJson(Map<String, dynamic> json) {
    return ModeratorConversationSummary(
      id: json['id']?.toString().trim() ?? '',
      status: json['status']?.toString().trim() ?? 'unknown',
    );
  }

  final String id;
  final String status;
}

@immutable
class ModeratorChatMessage {
  const ModeratorChatMessage({
    required this.id,
    required this.senderPublicId,
    required this.senderRole,
    this.bodyText,
    required this.isDeleted,
    required this.createdAt,
  });

  factory ModeratorChatMessage.fromJson(Map<String, dynamic> json) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final isDeleted = json['is_deleted'] == true;
    return ModeratorChatMessage(
      id: json['id']?.toString().trim() ?? '',
      senderPublicId: json['sender_public_id']?.toString().trim() ?? 'Unknown',
      senderRole: json['sender_role']?.toString().trim() ?? 'unknown',
      bodyText: isDeleted ? null : json['body_text']?.toString(),
      isDeleted: isDeleted,
      createdAt: _tryParseDateTime(json['created_at']) ?? epoch,
    );
  }

  final String id;
  final String senderPublicId;
  final String senderRole;
  final String? bodyText;
  final bool isDeleted;
  final DateTime createdAt;
}

/// Assignment-scoped, privacy-redacted dispute detail payload returned by
/// `public.get_moderator_dispute_detail(p_dispute_id)`.
@immutable
class ModeratorDisputeDetail {
  const ModeratorDisputeDetail({
    required this.dispute,
    required this.allocation,
    this.session,
    required this.cashProvider,
    required this.upiProvider,
    required this.locationProposals,
    required this.timeline,
    this.conversation,
    required this.messages,
    this.messagesTruncated = false,
    this.messagesLimit = 200,
    int? returnedMessageCount,
  }) : returnedMessageCount = returnedMessageCount ?? messages.length;

  factory ModeratorDisputeDetail.fromJson(Map<String, dynamic> json) {
    final rawDispute = json['dispute'];
    final rawAllocation = json['allocation'];
    final rawParticipants = json['participants'];
    if (rawDispute is! Map ||
        rawAllocation is! Map ||
        rawParticipants is! Map) {
      throw const FormatException(
        'Missing required sections in dispute detail payload.',
      );
    }

    final rawCash = rawParticipants['cash_provider'];
    final rawUpi = rawParticipants['upi_provider'];
    if (rawCash is! Map || rawUpi is! Map) {
      throw const FormatException('Missing participant summaries in detail.');
    }

    final rawSession = json['session'];
    final rawProposals = json['location_proposals'];
    final rawTimeline = json['timeline'];
    final rawConversation = json['conversation'];
    final rawMessages = json['messages'];

    final proposals = rawProposals is List
        ? rawProposals
              .whereType<Map>()
              .map(
                (item) => ModeratorLocationSummary.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList(growable: false)
        : const <ModeratorLocationSummary>[];

    final timeline = rawTimeline is List
        ? rawTimeline
              .whereType<Map>()
              .map(
                (item) => ModeratorTimelineEvent.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList(growable: false)
        : const <ModeratorTimelineEvent>[];

    final messages = rawMessages is List
        ? rawMessages
              .whereType<Map>()
              .map(
                (item) => ModeratorChatMessage.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList(growable: false)
        : const <ModeratorChatMessage>[];

    final parsedLimit = (json['messages_limit'] as num?)?.toInt();
    final parsedReturnedCount = (json['returned_message_count'] as num?)
        ?.toInt();

    return ModeratorDisputeDetail(
      dispute: ModeratorDisputeInfo.fromJson(
        Map<String, dynamic>.from(rawDispute),
      ),
      allocation: ModeratorAllocationInfo.fromJson(
        Map<String, dynamic>.from(rawAllocation),
      ),
      session: rawSession is Map
          ? ModeratorSessionInfo.fromJson(Map<String, dynamic>.from(rawSession))
          : null,
      cashProvider: ModeratorParticipantSummary.fromJson(
        Map<String, dynamic>.from(rawCash),
      ),
      upiProvider: ModeratorParticipantSummary.fromJson(
        Map<String, dynamic>.from(rawUpi),
      ),
      locationProposals: proposals,
      timeline: timeline,
      conversation: rawConversation is Map
          ? ModeratorConversationSummary.fromJson(
              Map<String, dynamic>.from(rawConversation),
            )
          : null,
      messages: messages,
      messagesTruncated: json['messages_truncated'] == true,
      messagesLimit: (parsedLimit != null && parsedLimit > 0)
          ? parsedLimit
          : 200,
      returnedMessageCount: parsedReturnedCount ?? messages.length,
    );
  }

  final ModeratorDisputeInfo dispute;
  final ModeratorAllocationInfo allocation;
  final ModeratorSessionInfo? session;
  final ModeratorParticipantSummary cashProvider;
  final ModeratorParticipantSummary upiProvider;
  final List<ModeratorLocationSummary> locationProposals;
  final List<ModeratorTimelineEvent> timeline;
  final ModeratorConversationSummary? conversation;
  final List<ModeratorChatMessage> messages;
  final bool messagesTruncated;
  final int messagesLimit;
  final int returnedMessageCount;

  bool isAssignedToPlatformUser(String? platformUserId) {
    final normalized = platformUserId?.trim();
    if (normalized == null || normalized.isEmpty) return false;
    return dispute.assignedModeratorId == normalized;
  }

  bool isCallerInvolved(String? callerPublicId) {
    final normalized = callerPublicId?.trim();
    if (normalized == null || normalized.isEmpty) return false;
    return normalized == cashProvider.publicId ||
        normalized == upiProvider.publicId ||
        normalized == dispute.openedByPublicId;
  }

  bool canResolveBy({
    required String? callerPlatformUserId,
    required String? callerPublicId,
  }) {
    if (!isAssignedToPlatformUser(callerPlatformUserId)) return false;
    if (isCallerInvolved(callerPublicId)) return false;
    return dispute.status == DisputeStatus.underReview ||
        dispute.status == DisputeStatus.appealed;
  }
}

DateTime? _tryParseDateTime(Object? raw) {
  if (raw == null) return null;
  final text = raw.toString().trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text);
}
