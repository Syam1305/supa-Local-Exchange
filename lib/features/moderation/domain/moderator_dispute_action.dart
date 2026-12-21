import 'package:flutter/foundation.dart';

import '../../matching/domain/exchange_dispute.dart';

/// Only backend-permitted dispute resolution outcomes supported by
/// `public.resolve_exchange_dispute(p_dispute_id, p_outcome, p_resolution_summary, p_idempotency_key)`.
enum ModeratorResolutionOutcome {
  resolvedCompleted,
  resolvedCancelled;

  String get dbValue {
    switch (this) {
      case ModeratorResolutionOutcome.resolvedCompleted:
        return 'resolved_completed';
      case ModeratorResolutionOutcome.resolvedCancelled:
        return 'resolved_cancelled';
    }
  }

  String get label {
    switch (this) {
      case ModeratorResolutionOutcome.resolvedCompleted:
        return 'Resolve as Completed';
      case ModeratorResolutionOutcome.resolvedCancelled:
        return 'Resolve as Cancelled';
    }
  }

  String get shortLabel {
    switch (this) {
      case ModeratorResolutionOutcome.resolvedCompleted:
        return 'Resolved — Exchange Completed';
      case ModeratorResolutionOutcome.resolvedCancelled:
        return 'Resolved — Cancelled & Released';
    }
  }

  String get description {
    switch (this) {
      case ModeratorResolutionOutcome.resolvedCompleted:
        return 'Confirm that both sides completed the offline exchange. Transfers reserved capacity to completed and updates completion reliability.';
      case ModeratorResolutionOutcome.resolvedCancelled:
        return 'Cancel the disputed allocation and release reserved liquidity back to both participants\' intents.';
    }
  }

  static ModeratorResolutionOutcome? tryFromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'resolved_completed':
        return ModeratorResolutionOutcome.resolvedCompleted;
      case 'resolved_cancelled':
        return ModeratorResolutionOutcome.resolvedCancelled;
      default:
        return null;
    }
  }
}

/// Client-side normalization and validation mirroring
/// `public.resolve_exchange_dispute` (`10..2000` normalized characters).
class ModeratorResolutionValidator {
  ModeratorResolutionValidator._();

  static const int minSummaryLength = 10;
  static const int maxSummaryLength = 2000;
  static final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]+');

  static String normalizeSummary(String raw) {
    return raw.replaceAll(_controlChars, ' ').trim();
  }

  static String? validateOutcome(ModeratorResolutionOutcome? outcome) {
    if (outcome == null) {
      return 'Select a permitted resolution outcome.';
    }
    return null;
  }

  static String? validateSummary(String? raw) {
    final normalized = normalizeSummary(raw ?? '');
    if (normalized.length < minSummaryLength) {
      return 'Provide a resolution explanation of at least $minSummaryLength characters.';
    }
    if (normalized.length > maxSummaryLength) {
      return 'Resolution explanation cannot exceed $maxSummaryLength characters.';
    }
    return null;
  }
}

/// Server-returned claim receipt from `public.claim_exchange_dispute`.
@immutable
class ModeratorClaimResult {
  const ModeratorClaimResult({
    required this.disputeId,
    required this.allocationId,
    required this.status,
    required this.assignedModeratorId,
    required this.claimedAt,
    required this.reasonCode,
    required this.cashProviderPublicId,
    required this.upiProviderPublicId,
  });

  factory ModeratorClaimResult.fromJson(Map<String, dynamic> json) {
    final disputeId = json['dispute_id']?.toString().trim() ?? '';
    final allocationId = json['allocation_id']?.toString().trim() ?? '';
    final assignedModeratorId =
        json['assigned_moderator_id']?.toString().trim() ?? '';
    final claimedAt = DateTime.tryParse(json['claimed_at']?.toString() ?? '');
    final status = DisputeStatus.fromString(json['status']?.toString());

    if (disputeId.isEmpty ||
        allocationId.isEmpty ||
        assignedModeratorId.isEmpty ||
        claimedAt == null ||
        status == DisputeStatus.unknown) {
      throw const FormatException('Invalid dispute claim response payload.');
    }

    return ModeratorClaimResult(
      disputeId: disputeId,
      allocationId: allocationId,
      status: status,
      assignedModeratorId: assignedModeratorId,
      claimedAt: claimedAt,
      reasonCode: DisputeReasonCode.fromString(json['reason_code']?.toString()),
      cashProviderPublicId:
          json['cash_provider_public_id']?.toString().trim() ?? 'Unknown',
      upiProviderPublicId:
          json['upi_provider_public_id']?.toString().trim() ?? 'Unknown',
    );
  }

  final String disputeId;
  final String allocationId;
  final DisputeStatus status;
  final String assignedModeratorId;
  final DateTime claimedAt;
  final DisputeReasonCode reasonCode;
  final String cashProviderPublicId;
  final String upiProviderPublicId;
}

/// Server-returned resolution receipt from `public.resolve_exchange_dispute`.
@immutable
class ModeratorResolveResult {
  const ModeratorResolveResult({
    required this.disputeId,
    required this.allocationId,
    required this.status,
    required this.allocationStatus,
    required this.resolvedAt,
    required this.allocatedAmountPaise,
  });

  factory ModeratorResolveResult.fromJson(Map<String, dynamic> json) {
    final disputeId = json['dispute_id']?.toString().trim() ?? '';
    final allocationId = json['allocation_id']?.toString().trim() ?? '';
    final allocationStatus = json['allocation_status']?.toString().trim() ?? '';
    final resolvedAt = DateTime.tryParse(json['resolved_at']?.toString() ?? '');
    final allocatedPaise = (json['allocated_amount_paise'] as num?)?.toInt();
    final status = DisputeStatus.fromString(json['status']?.toString());

    if (disputeId.isEmpty ||
        allocationId.isEmpty ||
        allocationStatus.isEmpty ||
        resolvedAt == null ||
        allocatedPaise == null ||
        (status != DisputeStatus.resolvedCompleted &&
            status != DisputeStatus.resolvedCancelled)) {
      throw const FormatException(
        'Invalid dispute resolution response payload.',
      );
    }

    return ModeratorResolveResult(
      disputeId: disputeId,
      allocationId: allocationId,
      status: status,
      allocationStatus: allocationStatus,
      resolvedAt: resolvedAt,
      allocatedAmountPaise: allocatedPaise,
    );
  }

  final String disputeId;
  final String allocationId;
  final DisputeStatus status;
  final String allocationStatus;
  final DateTime resolvedAt;
  final int allocatedAmountPaise;
}
