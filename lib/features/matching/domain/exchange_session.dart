import 'package:flutter/foundation.dart';

/// Canonical backend statuses for `public.exchange_sessions`.
enum ExchangeSessionStatus {
  coordinating,
  meetingAgreed,
  readyToMeet,
  awaitingDualConfirmation,
  completed,
  cancelled,
  disputed,
  unknown;

  static ExchangeSessionStatus fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'coordinating':
        return ExchangeSessionStatus.coordinating;
      case 'meeting_agreed':
        return ExchangeSessionStatus.meetingAgreed;
      case 'ready_to_meet':
        return ExchangeSessionStatus.readyToMeet;
      case 'awaiting_dual_confirmation':
        return ExchangeSessionStatus.awaitingDualConfirmation;
      case 'completed':
        return ExchangeSessionStatus.completed;
      case 'cancelled':
        return ExchangeSessionStatus.cancelled;
      case 'disputed':
        return ExchangeSessionStatus.disputed;
      default:
        return ExchangeSessionStatus.unknown;
    }
  }

  String get dbValue {
    switch (this) {
      case ExchangeSessionStatus.coordinating:
        return 'coordinating';
      case ExchangeSessionStatus.meetingAgreed:
        return 'meeting_agreed';
      case ExchangeSessionStatus.readyToMeet:
        return 'ready_to_meet';
      case ExchangeSessionStatus.awaitingDualConfirmation:
        return 'awaiting_dual_confirmation';
      case ExchangeSessionStatus.completed:
        return 'completed';
      case ExchangeSessionStatus.cancelled:
        return 'cancelled';
      case ExchangeSessionStatus.disputed:
        return 'disputed';
      case ExchangeSessionStatus.unknown:
        return 'unknown';
    }
  }

  String get label {
    switch (this) {
      case ExchangeSessionStatus.coordinating:
        return 'Coordinating meeting point';
      case ExchangeSessionStatus.meetingAgreed:
        return 'Meeting agreed';
      case ExchangeSessionStatus.readyToMeet:
        return 'Ready to meet';
      case ExchangeSessionStatus.awaitingDualConfirmation:
        return 'Awaiting dual confirmation';
      case ExchangeSessionStatus.completed:
        return 'Session completed';
      case ExchangeSessionStatus.cancelled:
        return 'Session cancelled';
      case ExchangeSessionStatus.disputed:
        return 'Session disputed';
      case ExchangeSessionStatus.unknown:
        return 'Status unavailable';
    }
  }
}

/// Immutable representation of `public.exchange_sessions` returned inside
/// `_build_my_match_request_payload`.
@immutable
class ExchangeSession {
  const ExchangeSession({
    required this.id,
    this.allocationId,
    required this.status,
    required this.rawStatus,
    this.agreedLocationProposalId,
    this.scheduledMeetAt,
    this.cashProviderConfirmedAt,
    this.upiProviderConfirmedAt,
    this.viewerHasConfirmed,
    this.peerHasConfirmed,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ExchangeSession.fromJson(
    Map<String, dynamic> json, {
    String? fallbackAllocationId,
    DateTime? cashProviderConfirmedAt,
    DateTime? upiProviderConfirmedAt,
    bool? viewerHasConfirmed,
    bool? peerHasConfirmed,
  }) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final rawStatus = json['status']?.toString() ?? 'unknown';
    final created =
        DateTime.tryParse(json['created_at']?.toString() ?? '') ?? epoch;
    final updated =
        DateTime.tryParse(json['updated_at']?.toString() ?? '') ?? created;

    return ExchangeSession(
      id: json['id']?.toString() ?? '',
      allocationId:
          json['allocation_id']?.toString() ?? fallbackAllocationId,
      status: ExchangeSessionStatus.fromString(rawStatus),
      rawStatus: rawStatus,
      agreedLocationProposalId:
          json['agreed_location_proposal_id']?.toString(),
      scheduledMeetAt: json['scheduled_meet_at'] == null
          ? null
          : DateTime.tryParse(json['scheduled_meet_at'].toString()),
      cashProviderConfirmedAt:
          cashProviderConfirmedAt ??
          (json['cash_provider_confirmed_at'] == null
              ? null
              : DateTime.tryParse(
                  json['cash_provider_confirmed_at'].toString(),
                )),
      upiProviderConfirmedAt:
          upiProviderConfirmedAt ??
          (json['upi_provider_confirmed_at'] == null
              ? null
              : DateTime.tryParse(
                  json['upi_provider_confirmed_at'].toString(),
                )),
      viewerHasConfirmed:
          viewerHasConfirmed ??
          (json['viewer_has_confirmed'] is bool
              ? json['viewer_has_confirmed'] as bool
              : null),
      peerHasConfirmed:
          peerHasConfirmed ??
          (json['peer_has_confirmed'] is bool
              ? json['peer_has_confirmed'] as bool
              : null),
      createdAt: created,
      updatedAt: updated,
    );
  }

  final String id;
  final String? allocationId;
  final ExchangeSessionStatus status;
  final String rawStatus;
  final String? agreedLocationProposalId;
  final DateTime? scheduledMeetAt;
  final DateTime? cashProviderConfirmedAt;
  final DateTime? upiProviderConfirmedAt;
  final bool? viewerHasConfirmed;
  final bool? peerHasConfirmed;
  final DateTime createdAt;
  final DateTime updatedAt;
}
