import 'package:flutter/foundation.dart';

/// Canonical backend reason codes for `public.disputes.reason_code`.
enum DisputeReasonCode {
  counterpartyUnresponsiveAfterConfirmation,
  amountMismatch,
  counterpartyNoShow,
  safetyIncident,
  other;

  static DisputeReasonCode fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'counterparty_unresponsive_after_confirmation':
        return DisputeReasonCode.counterpartyUnresponsiveAfterConfirmation;
      case 'amount_mismatch':
        return DisputeReasonCode.amountMismatch;
      case 'counterparty_no_show':
        return DisputeReasonCode.counterpartyNoShow;
      case 'safety_incident':
        return DisputeReasonCode.safetyIncident;
      case 'other':
        return DisputeReasonCode.other;
      default:
        return DisputeReasonCode.other;
    }
  }

  String get dbValue {
    switch (this) {
      case DisputeReasonCode.counterpartyUnresponsiveAfterConfirmation:
        return 'counterparty_unresponsive_after_confirmation';
      case DisputeReasonCode.amountMismatch:
        return 'amount_mismatch';
      case DisputeReasonCode.counterpartyNoShow:
        return 'counterparty_no_show';
      case DisputeReasonCode.safetyIncident:
        return 'safety_incident';
      case DisputeReasonCode.other:
        return 'other';
    }
  }

  String get label {
    switch (this) {
      case DisputeReasonCode.counterpartyUnresponsiveAfterConfirmation:
        return 'Peer unresponsive after confirmation';
      case DisputeReasonCode.amountMismatch:
        return 'Amount mismatch';
      case DisputeReasonCode.counterpartyNoShow:
        return 'Peer no-show at meeting';
      case DisputeReasonCode.safetyIncident:
        return 'Safety concern or incident';
      case DisputeReasonCode.other:
        return 'Other exchange issue';
    }
  }

  String get helperDescription {
    switch (this) {
      case DisputeReasonCode.counterpartyUnresponsiveAfterConfirmation:
        return 'One participant confirmed completion but the peer has not responded.';
      case DisputeReasonCode.amountMismatch:
        return 'Delivered cash or UPI amount did not match the agreed hold amount.';
      case DisputeReasonCode.counterpartyNoShow:
        return 'Your peer did not show up at the confirmed public meeting venue.';
      case DisputeReasonCode.safetyIncident:
        return 'Report an unsafe meeting situation or behavior during exchange coordination.';
      case DisputeReasonCode.other:
        return 'Any other issue that requires human moderator review.';
    }
  }
}

/// Canonical backend status values for `public.disputes.status`.
enum DisputeStatus {
  open,
  underReview,
  resolvedCompleted,
  resolvedCancelled,
  appealed,
  closed,
  unknown;

  static DisputeStatus fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'open':
        return DisputeStatus.open;
      case 'under_review':
        return DisputeStatus.underReview;
      case 'resolved_completed':
        return DisputeStatus.resolvedCompleted;
      case 'resolved_cancelled':
        return DisputeStatus.resolvedCancelled;
      case 'appealed':
        return DisputeStatus.appealed;
      case 'closed':
        return DisputeStatus.closed;
      default:
        return DisputeStatus.unknown;
    }
  }

  String get dbValue {
    switch (this) {
      case DisputeStatus.open:
        return 'open';
      case DisputeStatus.underReview:
        return 'under_review';
      case DisputeStatus.resolvedCompleted:
        return 'resolved_completed';
      case DisputeStatus.resolvedCancelled:
        return 'resolved_cancelled';
      case DisputeStatus.appealed:
        return 'appealed';
      case DisputeStatus.closed:
        return 'closed';
      case DisputeStatus.unknown:
        return 'unknown';
    }
  }

  bool get isActive =>
      this == DisputeStatus.open ||
      this == DisputeStatus.underReview ||
      this == DisputeStatus.appealed;

  bool get isResolved =>
      this == DisputeStatus.resolvedCompleted ||
      this == DisputeStatus.resolvedCancelled ||
      this == DisputeStatus.closed;

  String get label {
    switch (this) {
      case DisputeStatus.open:
        return 'Open — Pending moderator review';
      case DisputeStatus.underReview:
        return 'Under moderator review';
      case DisputeStatus.resolvedCompleted:
        return 'Resolved — Exchange completed';
      case DisputeStatus.resolvedCancelled:
        return 'Resolved — Cancelled & released';
      case DisputeStatus.appealed:
        return 'Appealed — Under review';
      case DisputeStatus.closed:
        return 'Closed';
      case DisputeStatus.unknown:
        return 'Status unavailable';
    }
  }
}

/// Client-side normalization and length checks matching `public.disputes` constraints.
class DisputeValidator {
  DisputeValidator._();

  static final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]+');

  static String normalizeDescription(String raw) {
    return raw.replaceAll(_controlChars, ' ').trim();
  }

  static String? validateDescription(String? raw) {
    final normalized = normalizeDescription(raw ?? '');
    if (normalized.length < 10) {
      return 'Describe what happened in at least 10 characters.';
    }
    if (normalized.length > 2000) {
      return 'Description cannot exceed 2000 characters.';
    }
    return null;
  }
}

/// Immutable participant-safe summary of `public.disputes` attached to an allocation.
@immutable
class ExchangeDisputeSummary {
  const ExchangeDisputeSummary({
    required this.id,
    required this.reasonCode,
    required this.rawReasonCode,
    required this.description,
    required this.status,
    required this.rawStatus,
    required this.openedByMe,
    this.resolutionSummary,
    this.resolvedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ExchangeDisputeSummary.fromJson(Map<String, dynamic> json) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final rawReason = json['reason_code']?.toString() ?? 'other';
    final rawStatus = json['status']?.toString() ?? 'open';
    final created =
        DateTime.tryParse(json['created_at']?.toString() ?? '') ?? epoch;
    final updated =
        DateTime.tryParse(json['updated_at']?.toString() ?? '') ?? created;

    return ExchangeDisputeSummary(
      id: json['id']?.toString() ?? '',
      reasonCode: DisputeReasonCode.fromString(rawReason),
      rawReasonCode: rawReason,
      description: json['description']?.toString() ?? '',
      status: DisputeStatus.fromString(rawStatus),
      rawStatus: rawStatus,
      openedByMe: json['opened_by_me'] == true,
      resolutionSummary: json['resolution_summary']?.toString(),
      resolvedAt: json['resolved_at'] == null
          ? null
          : DateTime.tryParse(json['resolved_at'].toString()),
      createdAt: created,
      updatedAt: updated,
    );
  }

  final String id;
  final DisputeReasonCode reasonCode;
  final String rawReasonCode;
  final String description;
  final DisputeStatus status;
  final String rawStatus;
  final bool openedByMe;
  final String? resolutionSummary;
  final DateTime? resolvedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
}
