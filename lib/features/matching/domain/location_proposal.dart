import 'package:flutter/foundation.dart';

/// Canonical backend statuses for `public.location_proposals`.
enum LocationProposalStatus {
  proposed,
  approved,
  rejected,
  superseded,
  withdrawn,
  unknown;

  static LocationProposalStatus fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'proposed':
        return LocationProposalStatus.proposed;
      case 'approved':
        return LocationProposalStatus.approved;
      case 'rejected':
        return LocationProposalStatus.rejected;
      case 'superseded':
        return LocationProposalStatus.superseded;
      case 'withdrawn':
        return LocationProposalStatus.withdrawn;
      default:
        return LocationProposalStatus.unknown;
    }
  }

  String get label {
    switch (this) {
      case LocationProposalStatus.proposed:
        return 'Pending Approval';
      case LocationProposalStatus.approved:
        return 'Approved';
      case LocationProposalStatus.rejected:
        return 'Rejected';
      case LocationProposalStatus.superseded:
        return 'Superseded';
      case LocationProposalStatus.withdrawn:
        return 'Withdrawn';
      case LocationProposalStatus.unknown:
        return 'Unknown';
    }
  }
}

/// Supported actions for `public.respond_to_meeting_proposal`.
enum MeetingProposalAction {
  approve,
  reject,
  withdraw;

  String get dbValue => name;
}

/// Immutable projection of `public.location_proposals` returned by
/// `_build_my_match_request_payload`, preserving server-side redaction.
@immutable
class LocationProposal {
  const LocationProposal({
    required this.id,
    this.exchangeSessionId,
    required this.proposedByMe,
    required this.placeName,
    this.placeAddress,
    this.googlePlaceId,
    this.exactLat,
    this.exactLng,
    required this.proposedMeetAt,
    required this.isPublicPlaceAttested,
    required this.status,
    required this.rawStatus,
    this.respondedByMe,
    this.respondedAt,
    required this.createdAt,
  });

  factory LocationProposal.fromJson(
    Map<String, dynamic> json, {
    String? fallbackSessionId,
  }) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final rawStatus = json['status']?.toString() ?? 'unknown';

    return LocationProposal(
      id: json['id']?.toString() ?? '',
      exchangeSessionId:
          json['exchange_session_id']?.toString() ?? fallbackSessionId,
      proposedByMe: json['proposed_by_me'] == true,
      placeName: json['place_name']?.toString() ?? 'Public Meeting Venue',
      placeAddress: _nonEmptyOrNull(json['place_address']?.toString()),
      googlePlaceId: _nonEmptyOrNull(json['google_place_id']?.toString()),
      exactLat: (json['exact_lat'] as num?)?.toDouble(),
      exactLng: (json['exact_lng'] as num?)?.toDouble(),
      proposedMeetAt:
          DateTime.tryParse(json['proposed_meet_at']?.toString() ?? '') ??
          epoch,
      isPublicPlaceAttested: json['is_public_place_attested'] == true,
      status: LocationProposalStatus.fromString(rawStatus),
      rawStatus: rawStatus,
      respondedByMe: json['responded_by_me'] is bool
          ? json['responded_by_me'] as bool
          : null,
      respondedAt: json['responded_at'] == null
          ? null
          : DateTime.tryParse(json['responded_at'].toString()),
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ?? epoch,
    );
  }

  static String? _nonEmptyOrNull(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  final String id;
  final String? exchangeSessionId;
  final bool proposedByMe;
  final String placeName;
  final String? placeAddress;
  final String? googlePlaceId;
  final double? exactLat;
  final double? exactLng;
  final DateTime proposedMeetAt;
  final bool isPublicPlaceAttested;
  final LocationProposalStatus status;
  final String rawStatus;
  final bool? respondedByMe;
  final DateTime? respondedAt;
  final DateTime createdAt;

  bool get isPending => status == LocationProposalStatus.proposed;

  bool get isApproved => status == LocationProposalStatus.approved;

  bool get hasLocationDetails =>
      (placeAddress != null && placeAddress!.isNotEmpty) ||
      (exactLat != null && exactLng != null);

  bool get isRedacted => !hasLocationDetails;

  bool get canRespondAsReceiver => isPending && !proposedByMe;

  bool get canWithdrawAsProposer => isPending && proposedByMe;

  String get proposerLabel =>
      proposedByMe ? 'Proposed by You' : 'Proposed by Peer';
}
