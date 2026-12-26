import 'package:flutter/foundation.dart';

import '../../trust/domain/user_report.dart';

/// Status filters permitted by `public.get_admin_user_reports_queue`.
///
/// Matches Migration #41 (`appealed` is intentionally excluded per D4).
enum AdminUserReportStatusFilter {
  active(dbValue: 'active', label: 'Active'),
  submitted(dbValue: 'submitted', label: 'Submitted'),
  underReview(dbValue: 'under_review', label: 'Under Review'),
  resolved(dbValue: 'resolved', label: 'Resolved'),
  resolvedActionTaken(dbValue: 'resolved_action_taken', label: 'Action Taken'),
  resolvedDismissed(dbValue: 'resolved_dismissed', label: 'No Action Taken'),
  all(dbValue: 'all', label: 'All');

  const AdminUserReportStatusFilter({
    required this.dbValue,
    required this.label,
  });

  final String dbValue;
  final String label;

  static AdminUserReportStatusFilter fromString(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in AdminUserReportStatusFilter.values) {
      if (value.dbValue == normalized) return value;
    }
    throw FormatException('Unsupported admin report status filter: $raw');
  }
}

/// Category filters permitted by `public.get_admin_user_reports_queue`.
enum AdminUserReportCategoryFilter {
  all(dbValue: 'all', label: 'All Categories'),
  unsafeLocation(dbValue: 'unsafe_location', label: 'Unsafe Location'),
  suspectedFraud(dbValue: 'suspected_fraud', label: 'Suspected Fraud'),
  harassment(dbValue: 'harassment', label: 'Harassment or Abuse'),
  offPlatformSolicitation(
    dbValue: 'off_platform_solicitation',
    label: 'Off-Platform Solicitation',
  ),
  noShow(dbValue: 'no_show', label: 'Peer No-Show'),
  other(dbValue: 'other', label: 'Other Safety Concern');

  const AdminUserReportCategoryFilter({
    required this.dbValue,
    required this.label,
  });

  final String dbValue;
  final String label;

  static AdminUserReportCategoryFilter fromString(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in AdminUserReportCategoryFilter.values) {
      if (value.dbValue == normalized) return value;
    }
    throw FormatException('Unsupported admin report category filter: $raw');
  }
}

/// Queue sort modes supported by `public.get_admin_user_reports_queue`.
enum AdminUserReportSortOrder {
  priorityDesc(dbValue: 'priority_desc', label: 'Priority'),
  newest(dbValue: 'newest', label: 'Newest'),
  oldest(dbValue: 'oldest', label: 'Oldest');

  const AdminUserReportSortOrder({required this.dbValue, required this.label});

  final String dbValue;
  final String label;

  static AdminUserReportSortOrder fromString(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in AdminUserReportSortOrder.values) {
      if (value.dbValue == normalized) return value;
    }
    throw FormatException('Unsupported admin report sort order: $raw');
  }
}

/// Canonical triage statuses exposed to administrators (D4 excludes appeals).
enum AdminUserReportStatus {
  submitted(dbValue: 'submitted', label: 'Submitted'),
  underReview(dbValue: 'under_review', label: 'Under Review'),
  resolvedActionTaken(dbValue: 'resolved_action_taken', label: 'Action Taken'),
  resolvedDismissed(dbValue: 'resolved_dismissed', label: 'No Action Taken');

  const AdminUserReportStatus({required this.dbValue, required this.label});

  final String dbValue;
  final String label;

  bool get isActive => this == submitted || this == underReview;
  bool get isResolved =>
      this == resolvedActionTaken || this == resolvedDismissed;

  static AdminUserReportStatus fromString(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in AdminUserReportStatus.values) {
      if (value.dbValue == normalized) return value;
    }
    throw FormatException('Unsupported admin report status: $raw');
  }
}

/// Server-computed report priority (`_user_report_priority_rank` per D5).
///
/// Priority is never computed or edited on the client.
enum AdminUserReportPriority {
  high(dbValue: 'high', rank: 1, label: 'High Priority'),
  medium(dbValue: 'medium', rank: 2, label: 'Medium Priority'),
  standard(dbValue: 'standard', rank: 3, label: 'Standard Priority');

  const AdminUserReportPriority({
    required this.dbValue,
    required this.rank,
    required this.label,
  });

  final String dbValue;
  final int rank;
  final String label;

  static AdminUserReportPriority fromServer({
    required String? priority,
    required int? priorityRank,
  }) {
    final normalized = priority?.trim().toLowerCase();
    for (final value in AdminUserReportPriority.values) {
      if (value.dbValue == normalized && value.rank == priorityRank) {
        return value;
      }
    }
    throw FormatException(
      'Invalid server priority mapping: priority=$priority rank=$priorityRank',
    );
  }
}

/// Opaque keyset cursor returned by `public.get_admin_user_reports_queue`.
@immutable
class AdminUserReportQueueCursor {
  const AdminUserReportQueueCursor({
    this.priorityRank,
    required this.createdAt,
    required this.id,
  });

  factory AdminUserReportQueueCursor.fromJson(
    Map<String, dynamic> json, {
    required AdminUserReportSortOrder sortOrder,
  }) {
    final id = json['id']?.toString().trim() ?? '';
    final createdAt = _parseRequiredUtcDateTime(json['created_at']);
    final priorityRank = (json['priority_rank'] as num?)?.toInt();

    if (id.isEmpty) {
      throw const FormatException('Queue cursor missing id.');
    }
    if (sortOrder == AdminUserReportSortOrder.priorityDesc &&
        (priorityRank == null || priorityRank < 1 || priorityRank > 3)) {
      throw FormatException(
        'Priority queue cursor requires rank 1..3, got $priorityRank.',
      );
    }

    return AdminUserReportQueueCursor(
      priorityRank: sortOrder == AdminUserReportSortOrder.priorityDesc
          ? priorityRank
          : null,
      createdAt: createdAt,
      id: id,
    );
  }

  final int? priorityRank;
  final DateTime createdAt;
  final String id;
}

/// Triage queue item returned by `public.get_admin_user_reports_queue`.
@immutable
class AdminUserReportQueueItem {
  const AdminUserReportQueueItem({
    required this.id,
    required this.category,
    required this.priority,
    required this.priorityRank,
    required this.status,
    required this.descriptionPreview,
    required this.reporterPublicId,
    required this.reportedPublicId,
    this.allocationId,
    this.conversationId,
    required this.hasAllocationContext,
    required this.hasConversationContext,
    required this.hasLinkedDispute,
    required this.reviewedByMe,
    this.reviewedByAdminPublicId,
    this.reviewStartedAt,
    this.resolvedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory AdminUserReportQueueItem.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final reporterPublicId =
        json['reporter_public_id']?.toString().trim() ?? '';
    final reportedPublicId =
        json['reported_public_id']?.toString().trim() ?? '';
    if (id.isEmpty || reporterPublicId.isEmpty || reportedPublicId.isEmpty) {
      throw const FormatException('Invalid report queue item identifiers.');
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

    return AdminUserReportQueueItem(
      id: id,
      category: category,
      priority: priority,
      priorityRank: priority.rank,
      status: status,
      descriptionPreview: json['description_preview']?.toString().trim() ?? '',
      reporterPublicId: reporterPublicId,
      reportedPublicId: reportedPublicId,
      allocationId: _nullableTrimmed(json['allocation_id']),
      conversationId: _nullableTrimmed(json['conversation_id']),
      hasAllocationContext: json['has_allocation_context'] == true,
      hasConversationContext: json['has_conversation_context'] == true,
      hasLinkedDispute: json['has_linked_dispute'] == true,
      reviewedByMe: json['reviewed_by_me'] == true,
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
  final String descriptionPreview;
  final String reporterPublicId;
  final String reportedPublicId;
  final String? allocationId;
  final String? conversationId;
  final bool hasAllocationContext;
  final bool hasConversationContext;
  final bool hasLinkedDispute;
  final bool reviewedByMe;
  final String? reviewedByAdminPublicId;
  final DateTime? reviewStartedAt;
  final DateTime? resolvedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
}

/// Keyset-paginated response from `public.get_admin_user_reports_queue`.
@immutable
class AdminUserReportQueuePage {
  const AdminUserReportQueuePage({
    required this.items,
    required this.statusFilter,
    required this.categoryFilter,
    required this.sortOrder,
    required this.limit,
    required this.hasMore,
    this.nextCursor,
  });

  factory AdminUserReportQueuePage.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    if (rawItems is! List) {
      throw const FormatException('Queue payload missing items array.');
    }

    final statusFilter = AdminUserReportStatusFilter.fromString(
      json['status_filter']?.toString(),
    );
    final categoryFilter = AdminUserReportCategoryFilter.fromString(
      json['category_filter']?.toString(),
    );
    final sortOrder = AdminUserReportSortOrder.fromString(
      json['sort_order']?.toString(),
    );
    final limit = (json['limit'] as num?)?.toInt();
    if (limit == null || limit < 1) {
      throw const FormatException('Queue payload missing valid limit.');
    }

    final items = rawItems
        .map((item) {
          if (item is! Map) {
            throw const FormatException('Invalid item entry in report queue.');
          }
          return AdminUserReportQueueItem.fromJson(
            Map<String, dynamic>.from(item),
          );
        })
        .toList(growable: false);

    final hasMore = json['has_more'] == true;
    final rawCursor = json['next_cursor'];
    AdminUserReportQueueCursor? nextCursor;
    if (hasMore) {
      if (rawCursor is! Map) {
        throw const FormatException(
          'Queue payload indicated has_more=true without next_cursor.',
        );
      }
      nextCursor = AdminUserReportQueueCursor.fromJson(
        Map<String, dynamic>.from(rawCursor),
        sortOrder: sortOrder,
      );
    }

    return AdminUserReportQueuePage(
      items: items,
      statusFilter: statusFilter,
      categoryFilter: categoryFilter,
      sortOrder: sortOrder,
      limit: limit,
      hasMore: hasMore,
      nextCursor: nextCursor,
    );
  }

  final List<AdminUserReportQueueItem> items;
  final AdminUserReportStatusFilter statusFilter;
  final AdminUserReportCategoryFilter categoryFilter;
  final AdminUserReportSortOrder sortOrder;
  final int limit;
  final bool hasMore;
  final AdminUserReportQueueCursor? nextCursor;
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
