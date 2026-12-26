import 'package:flutter/foundation.dart';

import '../../identity/domain/platform_identity.dart';
import '../../trust/domain/user_report.dart';
import 'admin_user_report_queue.dart';

@immutable
class AdminUserReportInfo {
  const AdminUserReportInfo({
    required this.id,
    required this.category,
    required this.priority,
    required this.priorityRank,
    required this.status,
    required this.description,
    required this.evidenceRefs,
    this.resolutionNotes,
    this.reviewedByAdminPublicId,
    this.reviewStartedAt,
    this.resolvedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory AdminUserReportInfo.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    if (id.isEmpty) {
      throw const FormatException('Missing report id in detail payload.');
    }
    final category = ReportCategory.fromString(json['category']?.toString());
    final status = AdminUserReportStatus.fromString(json['status']?.toString());
    final priorityRank = (json['priority_rank'] as num?)?.toInt();
    final priority = AdminUserReportPriority.fromServer(
      priority: json['priority']?.toString(),
      priorityRank: priorityRank,
    );
    final createdAt = _parseRequiredUtcDateTime(json['created_at']);
    final updatedAt = _tryParseUtcDateTime(json['updated_at']) ?? createdAt;

    return AdminUserReportInfo(
      id: id,
      category: category,
      priority: priority,
      priorityRank: priority.rank,
      status: status,
      description: json['description']?.toString().trim() ?? '',
      evidenceRefs: _normalizeEvidenceRefs(json['evidence_refs']),
      resolutionNotes: _nullableTrimmed(json['resolution_notes']),
      reviewedByAdminPublicId: _nullableTrimmed(
        json['reviewed_by_admin_public_id'],
      ),
      reviewStartedAt: _tryParseUtcDateTime(json['review_started_at']),
      resolvedAt: _tryParseUtcDateTime(json['resolved_at']),
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  final String id;
  final ReportCategory category;
  final AdminUserReportPriority priority;
  final int priorityRank;
  final AdminUserReportStatus status;
  final String description;
  final List<String> evidenceRefs;
  final String? resolutionNotes;
  final String? reviewedByAdminPublicId;
  final DateTime? reviewStartedAt;
  final DateTime? resolvedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
}

@immutable
class AdminReportParticipantSummary {
  const AdminReportParticipantSummary({
    required this.publicId,
    required this.displayName,
    required this.preferredCity,
    required this.accountStatus,
    required this.reliabilityTier,
    required this.completedExchangesCount,
    required this.cancelledAllocationsCount,
    required this.disputedAllocationsCount,
    this.priorReportsCount,
  });

  factory AdminReportParticipantSummary.fromJson(
    Map<String, dynamic> json, {
    required bool expectPriorReportsCount,
  }) {
    final publicId = json['public_id']?.toString().trim() ?? '';
    if (publicId.isEmpty) {
      throw const FormatException(
        'Report participant summary missing public_id.',
      );
    }
    final priorRaw = (json['prior_reports_count'] as num?)?.toInt();
    if (expectPriorReportsCount && priorRaw == null) {
      throw const FormatException(
        'Reported user summary missing prior_reports_count.',
      );
    }

    return AdminReportParticipantSummary(
      publicId: publicId,
      displayName: json['display_name']?.toString().trim() ?? '',
      preferredCity: json['preferred_city']?.toString().trim() ?? '',
      accountStatus: AccountStatus.fromString(
        json['account_status']?.toString(),
      ),
      reliabilityTier: ReliabilityTier.fromString(
        json['reliability_tier']?.toString(),
      ),
      completedExchangesCount:
          (json['completed_exchanges_count'] as num?)?.toInt() ?? 0,
      cancelledAllocationsCount:
          (json['cancelled_allocations_count'] as num?)?.toInt() ?? 0,
      disputedAllocationsCount:
          (json['disputed_allocations_count'] as num?)?.toInt() ?? 0,
      priorReportsCount: priorRaw,
    );
  }

  final String publicId;
  final String displayName;
  final String preferredCity;
  final AccountStatus accountStatus;
  final ReliabilityTier reliabilityTier;
  final int completedExchangesCount;
  final int cancelledAllocationsCount;
  final int disputedAllocationsCount;
  final int? priorReportsCount;
}

@immutable
class AdminReportAllocationSummary {
  const AdminReportAllocationSummary({
    required this.id,
    required this.matchRequestId,
    required this.allocatedAmountPaise,
    required this.status,
    required this.reservedAt,
    this.completedAt,
    this.cancelledAt,
    this.cancellationReason,
    this.linkedDisputeId,
    this.linkedDisputeStatus,
  });

  factory AdminReportAllocationSummary.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final matchRequestId = json['match_request_id']?.toString().trim() ?? '';
    final amountPaise = (json['allocated_amount_paise'] as num?)?.toInt();
    if (id.isEmpty || amountPaise == null) {
      throw const FormatException('Invalid report allocation summary.');
    }
    return AdminReportAllocationSummary(
      id: id,
      matchRequestId: matchRequestId,
      allocatedAmountPaise: amountPaise,
      status: json['status']?.toString().trim() ?? 'unknown',
      reservedAt: _parseRequiredUtcDateTime(json['reserved_at']),
      completedAt: _tryParseUtcDateTime(json['completed_at']),
      cancelledAt: _tryParseUtcDateTime(json['cancelled_at']),
      cancellationReason: _nullableTrimmed(json['cancellation_reason']),
      linkedDisputeId: _nullableTrimmed(json['linked_dispute_id']),
      linkedDisputeStatus: _nullableTrimmed(json['linked_dispute_status']),
    );
  }

  final String id;
  final String matchRequestId;
  final int allocatedAmountPaise;
  final String status;
  final DateTime reservedAt;
  final DateTime? completedAt;
  final DateTime? cancelledAt;
  final String? cancellationReason;
  final String? linkedDisputeId;
  final String? linkedDisputeStatus;
}

@immutable
class AdminReportSessionProposal {
  const AdminReportSessionProposal({
    required this.id,
    required this.status,
    required this.placeName,
    required this.proposedByRole,
    this.proposedMeetAt,
    required this.isPublicPlaceAttested,
    this.respondedAt,
    required this.createdAt,
  });

  factory AdminReportSessionProposal.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    if (id.isEmpty) {
      throw const FormatException('Invalid session proposal summary.');
    }
    return AdminReportSessionProposal(
      id: id,
      status: json['status']?.toString().trim() ?? 'unknown',
      placeName:
          json['place_name']?.toString().trim() ?? 'Unspecified public venue',
      proposedByRole: json['proposed_by_role']?.toString().trim() ?? 'unknown',
      proposedMeetAt: _tryParseUtcDateTime(json['proposed_meet_at']),
      isPublicPlaceAttested: json['is_public_place_attested'] == true,
      respondedAt: _tryParseUtcDateTime(json['responded_at']),
      createdAt: _parseRequiredUtcDateTime(json['created_at']),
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
class AdminReportSessionSummary {
  const AdminReportSessionSummary({
    required this.id,
    required this.status,
    this.scheduledMeetAt,
    this.agreedLocationProposalId,
    required this.proposals,
  });

  factory AdminReportSessionSummary.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    if (id.isEmpty) {
      throw const FormatException('Invalid exchange session summary.');
    }
    final rawProposals = json['proposals'];
    final proposals = rawProposals is List
        ? rawProposals
              .whereType<Map>()
              .map(
                (item) => AdminReportSessionProposal.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList(growable: false)
        : const <AdminReportSessionProposal>[];
    return AdminReportSessionSummary(
      id: id,
      status: json['status']?.toString().trim() ?? 'unknown',
      scheduledMeetAt: _tryParseUtcDateTime(json['scheduled_meet_at']),
      agreedLocationProposalId: _nullableTrimmed(
        json['agreed_location_proposal_id'],
      ),
      proposals: proposals,
    );
  }

  final String id;
  final String status;
  final DateTime? scheduledMeetAt;
  final String? agreedLocationProposalId;
  final List<AdminReportSessionProposal> proposals;
}

@immutable
class AdminReportTimelineEvent {
  const AdminReportTimelineEvent({
    required this.id,
    required this.eventType,
    required this.actorRole,
    required this.payload,
    required this.createdAt,
  });

  factory AdminReportTimelineEvent.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final eventType = json['event_type']?.toString().trim() ?? '';
    if (id.isEmpty || eventType.isEmpty) {
      throw const FormatException('Invalid timeline event entry.');
    }
    final rawPayload = json['payload'];
    return AdminReportTimelineEvent(
      id: id,
      eventType: eventType,
      actorRole: json['actor_role']?.toString().trim() ?? 'system',
      payload: rawPayload is Map
          ? Map<String, dynamic>.from(rawPayload)
          : const <String, dynamic>{},
      createdAt: _parseRequiredUtcDateTime(json['created_at']),
    );
  }

  final String id;
  final String eventType;
  final String actorRole;
  final Map<String, dynamic> payload;
  final DateTime createdAt;
}

@immutable
class AdminReportConversationSummary {
  const AdminReportConversationSummary({
    required this.id,
    required this.status,
    required this.totalMessagesCount,
    required this.deletedMessagesCount,
    required this.hasMessages,
  });

  factory AdminReportConversationSummary.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final total = (json['total_messages_count'] as num?)?.toInt();
    final deleted = (json['deleted_messages_count'] as num?)?.toInt();
    if (id.isEmpty || total == null || deleted == null) {
      throw const FormatException('Invalid report conversation summary.');
    }
    return AdminReportConversationSummary(
      id: id,
      status: json['status']?.toString().trim() ?? 'unknown',
      totalMessagesCount: total,
      deletedMessagesCount: deleted,
      hasMessages: json['has_messages'] == true,
    );
  }

  final String id;
  final String status;
  final int totalMessagesCount;
  final int deletedMessagesCount;
  final bool hasMessages;
}

/// Admin-only report detail projection returned by
/// `public.get_admin_user_report_detail(p_report_id)`.
@immutable
class AdminUserReportDetail {
  const AdminUserReportDetail({
    required this.report,
    required this.reporter,
    required this.reportedUser,
    this.allocation,
    this.session,
    required this.timeline,
    required this.timelineTruncated,
    this.conversationSummary,
  });

  factory AdminUserReportDetail.fromJson(Map<String, dynamic> json) {
    final rawReport = json['report'];
    final rawReporter = json['reporter'];
    final rawReportedUser = json['reported_user'];
    if (rawReport is! Map || rawReporter is! Map || rawReportedUser is! Map) {
      throw const FormatException(
        'Report detail payload missing required report or participant blocks.',
      );
    }

    final rawAllocation = json['allocation'];
    final rawSession = json['session'];
    final rawTimeline = json['timeline'];
    final rawConv = json['conversation_summary'];

    final timeline = rawTimeline is List
        ? rawTimeline
              .whereType<Map>()
              .map(
                (item) => AdminReportTimelineEvent.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList(growable: false)
        : const <AdminReportTimelineEvent>[];

    return AdminUserReportDetail(
      report: AdminUserReportInfo.fromJson(
        Map<String, dynamic>.from(rawReport),
      ),
      reporter: AdminReportParticipantSummary.fromJson(
        Map<String, dynamic>.from(rawReporter),
        expectPriorReportsCount: false,
      ),
      reportedUser: AdminReportParticipantSummary.fromJson(
        Map<String, dynamic>.from(rawReportedUser),
        expectPriorReportsCount: true,
      ),
      allocation: rawAllocation is Map
          ? AdminReportAllocationSummary.fromJson(
              Map<String, dynamic>.from(rawAllocation),
            )
          : null,
      session: rawSession is Map
          ? AdminReportSessionSummary.fromJson(
              Map<String, dynamic>.from(rawSession),
            )
          : null,
      timeline: timeline,
      timelineTruncated: json['timeline_truncated'] == true,
      conversationSummary: rawConv is Map
          ? AdminReportConversationSummary.fromJson(
              Map<String, dynamic>.from(rawConv),
            )
          : null,
    );
  }

  final AdminUserReportInfo report;
  final AdminReportParticipantSummary reporter;
  final AdminReportParticipantSummary reportedUser;
  final AdminReportAllocationSummary? allocation;
  final AdminReportSessionSummary? session;
  final List<AdminReportTimelineEvent> timeline;
  final bool timelineTruncated;
  final AdminReportConversationSummary? conversationSummary;

  bool get hasVerifiedConversation => conversationSummary != null;
}

List<String> _normalizeEvidenceRefs(Object? raw) {
  if (raw == null) return const <String>[];
  if (raw is List) {
    return raw
        .map((item) => item?.toString().trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }
  if (raw is Map) {
    return raw.entries
        .map((e) => '${e.key}: ${e.value}'.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }
  final scalar = raw.toString().trim();
  return scalar.isEmpty ? const <String>[] : <String>[scalar];
}

String? _nullableTrimmed(Object? raw) {
  final text = raw?.toString().trim();
  if (text == null || text.isEmpty) return null;
  return text;
}

DateTime _parseRequiredUtcDateTime(Object? raw) {
  final parsed = _tryParseUtcDateTime(raw);
  if (parsed == null) {
    throw FormatException('Missing or invalid UTC timestamp: $raw');
  }
  return parsed;
}

DateTime? _tryParseUtcDateTime(Object? raw) {
  if (raw == null) return null;
  final text = raw.toString().trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text)?.toUtc();
}
