import 'package:flutter/foundation.dart';

import 'admin_user_report_queue.dart';

/// Only backend-permitted resolution outcomes for CLS-02 Part 2 (`D4`).
///
/// Appeals are explicitly excluded (`resolved_action_taken` / `resolved_dismissed` only).
enum AdminUserReportOutcome {
  resolvedActionTaken(
    dbValue: 'resolved_action_taken',
    label: 'Action Taken',
    description:
        'Record substantiated violation findings. Enqueues a generic "Action taken." status update to the reporter without exposing internal notes or evidence.',
  ),
  resolvedDismissed(
    dbValue: 'resolved_dismissed',
    label: 'No Action Taken (Dismiss)',
    description:
        'Close report with no enforcement action. Enqueues a generic "No action taken." status update to the reporter without exposing internal notes.',
  );

  const AdminUserReportOutcome({
    required this.dbValue,
    required this.label,
    required this.description,
  });

  final String dbValue;
  final String label;
  final String description;

  static AdminUserReportOutcome? tryFromString(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in AdminUserReportOutcome.values) {
      if (value.dbValue == normalized) return value;
    }
    return null;
  }
}

/// Client-side normalization and validation mirroring `public.resolve_user_report`
/// (`[[:cntrl:]]+` collapsed to spaces, trimmed, `10..2000` characters).
class AdminUserReportResolveValidator {
  const AdminUserReportResolveValidator._();

  static const int minNotesLength = 10;
  static const int maxNotesLength = 2000;
  static final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]+');

  static String normalizeNotes(String raw) {
    return raw.replaceAll(_controlChars, ' ').trim();
  }

  static String? validateOutcome(AdminUserReportOutcome? outcome) {
    if (outcome == null) {
      return 'Select a permitted resolution outcome.';
    }
    return null;
  }

  static String? validateNotes(String? raw) {
    final normalized = normalizeNotes(raw ?? '');
    if (normalized.length < minNotesLength) {
      return 'Provide internal resolution notes of at least $minNotesLength characters.';
    }
    if (normalized.length > maxNotesLength) {
      return 'Resolution notes cannot exceed $maxNotesLength characters.';
    }
    return null;
  }
}

/// Receipt returned by `public.start_user_report_review(p_report_id, p_idempotency_key)`.
@immutable
class AdminStartReportReviewResult {
  const AdminStartReportReviewResult({
    required this.reportId,
    required this.status,
    required this.reviewedByAdminPublicId,
    required this.reviewStartedAt,
  });

  factory AdminStartReportReviewResult.fromJson(Map<String, dynamic> json) {
    final reportId = json['report_id']?.toString().trim() ?? '';
    final status = AdminUserReportStatus.fromString(json['status']?.toString());
    final adminPublicId =
        json['reviewed_by_admin_public_id']?.toString().trim() ?? '';
    final reviewStartedAt = DateTime.tryParse(
      json['review_started_at']?.toString() ?? '',
    )?.toUtc();

    if (reportId.isEmpty ||
        status != AdminUserReportStatus.underReview ||
        adminPublicId.isEmpty ||
        reviewStartedAt == null) {
      throw const FormatException(
        'Invalid start_user_report_review response payload.',
      );
    }

    return AdminStartReportReviewResult(
      reportId: reportId,
      status: status,
      reviewedByAdminPublicId: adminPublicId,
      reviewStartedAt: reviewStartedAt,
    );
  }

  final String reportId;
  final AdminUserReportStatus status;
  final String reviewedByAdminPublicId;
  final DateTime reviewStartedAt;
}

/// Receipt returned by `public.resolve_user_report(p_report_id, p_outcome, p_resolution_notes, p_idempotency_key)`.
@immutable
class AdminResolveReportResult {
  const AdminResolveReportResult({
    required this.reportId,
    required this.status,
    required this.reviewStartedAt,
    required this.resolvedAt,
    required this.reviewedByAdminPublicId,
    required this.resolutionNotes,
    required this.notificationEnqueued,
  });

  factory AdminResolveReportResult.fromJson(Map<String, dynamic> json) {
    final reportId = json['report_id']?.toString().trim() ?? '';
    final status = AdminUserReportStatus.fromString(json['status']?.toString());
    final reviewStartedAt = DateTime.tryParse(
      json['review_started_at']?.toString() ?? '',
    )?.toUtc();
    final resolvedAt = DateTime.tryParse(
      json['resolved_at']?.toString() ?? '',
    )?.toUtc();
    final adminPublicId =
        json['reviewed_by_admin_public_id']?.toString().trim() ?? '';
    final resolutionNotes = json['resolution_notes']?.toString().trim() ?? '';
    final notificationEnqueuedRaw = json['notification_enqueued'];

    if (reportId.isEmpty ||
        !status.isResolved ||
        reviewStartedAt == null ||
        resolvedAt == null ||
        adminPublicId.isEmpty ||
        resolutionNotes.isEmpty ||
        notificationEnqueuedRaw is! bool) {
      throw const FormatException(
        'Invalid resolve_user_report response payload.',
      );
    }

    return AdminResolveReportResult(
      reportId: reportId,
      status: status,
      reviewStartedAt: reviewStartedAt,
      resolvedAt: resolvedAt,
      reviewedByAdminPublicId: adminPublicId,
      resolutionNotes: resolutionNotes,
      notificationEnqueued: notificationEnqueuedRaw,
    );
  }

  final String reportId;
  final AdminUserReportStatus status;
  final DateTime reviewStartedAt;
  final DateTime resolvedAt;
  final String reviewedByAdminPublicId;
  final String resolutionNotes;
  final bool notificationEnqueued;
}
