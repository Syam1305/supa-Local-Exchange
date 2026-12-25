import 'package:flutter/foundation.dart';

import 'blocked_user.dart';

/// Canonical `public.user_reports.category` values enforced by the database.
enum ReportCategory {
  noShow(
    dbValue: 'no_show',
    label: 'Peer No-Show',
    helperDescription:
        'Your peer did not arrive at the agreed public meeting spot.',
  ),
  harassment(
    dbValue: 'harassment',
    label: 'Harassment or Abuse',
    helperDescription:
        'Abusive, threatening, or inappropriate conduct in chat or in person.',
  ),
  suspectedFraud(
    dbValue: 'suspected_fraud',
    label: 'Suspected Fraud',
    helperDescription:
        'Counterfeit cash, reversed UPI attempt, or deceptive behavior.',
  ),
  unsafeLocation(
    dbValue: 'unsafe_location',
    label: 'Unsafe Location',
    helperDescription:
        'Peer insisted on a private, secluded, or unsafe meeting location.',
  ),
  offPlatformSolicitation(
    dbValue: 'off_platform_solicitation',
    label: 'Off-Platform Solicitation',
    helperDescription:
        'Spam, commercial promotion, or solicitation outside the exchange.',
  ),
  other(
    dbValue: 'other',
    label: 'Other Safety Concern',
    helperDescription: 'Another trust or safety issue requiring review.',
  );

  const ReportCategory({
    required this.dbValue,
    required this.label,
    required this.helperDescription,
  });

  final String dbValue;
  final String label;
  final String helperDescription;

  static ReportCategory? tryParse(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final category in ReportCategory.values) {
      if (category.dbValue == normalized) return category;
    }
    return null;
  }

  static ReportCategory fromString(String? raw) {
    final parsed = tryParse(raw);
    if (parsed == null) {
      throw FormatException('Unsupported report category: $raw');
    }
    return parsed;
  }
}

/// Canonical `public.user_reports.status` values.
enum UserReportStatus {
  submitted,
  underReview,
  resolvedActionTaken,
  resolvedDismissed,
  appealed,
  unknown;

  static UserReportStatus fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'submitted':
        return UserReportStatus.submitted;
      case 'under_review':
        return UserReportStatus.underReview;
      case 'resolved_action_taken':
        return UserReportStatus.resolvedActionTaken;
      case 'resolved_dismissed':
        return UserReportStatus.resolvedDismissed;
      case 'appealed':
        return UserReportStatus.appealed;
      default:
        return UserReportStatus.unknown;
    }
  }

  String get label {
    switch (this) {
      case UserReportStatus.submitted:
        return 'Submitted';
      case UserReportStatus.underReview:
        return 'Under Review';
      case UserReportStatus.resolvedActionTaken:
        return 'Action Taken';
      case UserReportStatus.resolvedDismissed:
        return 'Closed';
      case UserReportStatus.appealed:
        return 'Appealed';
      case UserReportStatus.unknown:
        return 'Unknown';
    }
  }
}

/// Client-side normalization and validation mirroring `public.submit_user_report`.
class ReportValidator {
  const ReportValidator._();

  static const int minDescriptionLength = 10;
  static const int maxDescriptionLength = 2000;

  static final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]+');

  static String normalizeDescription(String raw) {
    return raw.replaceAll(_controlChars, ' ').trim();
  }

  static String? validateDescription(String? raw) {
    final normalized = normalizeDescription(raw ?? '');
    if (normalized.length < minDescriptionLength) {
      return 'Describe what happened in at least $minDescriptionLength characters.';
    }
    if (normalized.length > maxDescriptionLength) {
      return 'Description cannot exceed $maxDescriptionLength characters.';
    }
    return null;
  }
}

/// Privacy-safe summary of a report submitted by the signed-in user, returned
/// by `public.submit_counterparty_report` and `public.get_my_submitted_reports`.
///
/// Never contains internal platform user UUIDs or other users' reports.
@immutable
class SubmittedReportSummary {
  const SubmittedReportSummary({
    required this.id,
    required this.reportedPublicId,
    this.allocationId,
    this.conversationId,
    required this.category,
    required this.status,
    this.descriptionPreview,
    required this.createdAt,
    this.updatedAt,
  });

  factory SubmittedReportSummary.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final reportedPublicId = TrustValidator.normalizePublicId(
      json['reported_public_id']?.toString() ?? '',
    );
    if (id.isEmpty || !TrustValidator.isValidPublicId(reportedPublicId)) {
      throw const FormatException(
        'Submitted report payload missing id or valid reported_public_id.',
      );
    }

    final category = ReportCategory.fromString(json['category']?.toString());
    final rawStatus = json['status']?.toString().trim() ?? '';
    final status = UserReportStatus.fromString(rawStatus);
    if (rawStatus.isEmpty || status == UserReportStatus.unknown) {
      throw FormatException('Unsupported report status: $rawStatus');
    }

    final createdAt = DateTime.tryParse(json['created_at']?.toString() ?? '');
    if (createdAt == null) {
      throw const FormatException(
        'Submitted report payload missing valid created_at.',
      );
    }

    final rawUpdated = json['updated_at']?.toString();
    final updatedAt = rawUpdated == null ? null : DateTime.tryParse(rawUpdated);

    final rawAlloc = json['allocation_id']?.toString().trim();
    final rawConv = json['conversation_id']?.toString().trim();
    final rawPreview = json['description_preview']?.toString().trim();

    return SubmittedReportSummary(
      id: id,
      reportedPublicId: reportedPublicId,
      allocationId: (rawAlloc == null || rawAlloc.isEmpty) ? null : rawAlloc,
      conversationId: (rawConv == null || rawConv.isEmpty) ? null : rawConv,
      category: category,
      status: status,
      descriptionPreview: (rawPreview == null || rawPreview.isEmpty)
          ? null
          : rawPreview,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  final String id;
  final String reportedPublicId;
  final String? allocationId;
  final String? conversationId;
  final ReportCategory category;
  final UserReportStatus status;
  final String? descriptionPreview;
  final DateTime createdAt;
  final DateTime? updatedAt;
}
