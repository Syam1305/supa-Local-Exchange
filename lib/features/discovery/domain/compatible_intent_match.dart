import 'package:flutter/foundation.dart';

import '../../identity/domain/platform_identity.dart';
import '../../intents/domain/liquidity_intent.dart';

/// Keyset pagination cursor returned by `public.discover_compatible_intents`.
@immutable
class DiscoveryCursor {
  const DiscoveryCursor({
    required this.distanceBandRank,
    required this.createdAt,
    required this.id,
  });

  factory DiscoveryCursor.fromJson(Map<String, dynamic> json) {
    return DiscoveryCursor(
      distanceBandRank: (json['distance_band_rank'] as num).toInt(),
      createdAt: DateTime.parse(json['created_at'].toString()),
      id: json['id'].toString(),
    );
  }

  final int distanceBandRank;
  final DateTime createdAt;
  final String id;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DiscoveryCursor &&
          runtimeType == other.runtimeType &&
          distanceBandRank == other.distanceBandRank &&
          createdAt == other.createdAt &&
          id == other.id;

  @override
  int get hashCode => Object.hash(distanceBandRank, createdAt, id);
}

/// Privacy-safe projection of a complementary active liquidity intent.
///
/// Never contains phone numbers, auth UIDs, exact GPS coordinates, or private
/// user notes.
@immutable
class CompatibleIntentCandidate {
  const CompatibleIntentCandidate({
    required this.intentId,
    required this.counterpartyPublicId,
    required this.counterpartyDisplayName,
    required this.counterpartyPreferredCity,
    required this.counterpartyReliabilityTier,
    required this.counterpartyCompletedExchanges,
    required this.counterpartyVerificationStatus,
    required this.haveType,
    required this.needType,
    required this.availableAmountPaise,
    required this.isPartial,
    required this.status,
    required this.areaLabel,
    required this.approxGeohash,
    this.approxZoneLat,
    this.approxZoneLng,
    required this.distanceBand,
    required this.availableUntil,
    required this.createdAt,
  });

  factory CompatibleIntentCandidate.fromJson(Map<String, dynamic> json) {
    final intentId = json['intent_id']?.toString().trim() ?? '';
    final publicId = json['counterparty_public_id']?.toString().trim() ?? '';
    if (intentId.isEmpty || publicId.isEmpty) {
      throw const FormatException(
        'Discovery candidate payload missing intent_id or counterparty_public_id.',
      );
    }

    return CompatibleIntentCandidate(
      intentId: intentId,
      counterpartyPublicId: publicId,
      counterpartyDisplayName:
          json['counterparty_display_name']?.toString() ?? '',
      counterpartyPreferredCity:
          json['counterparty_preferred_city']?.toString() ?? '',
      counterpartyReliabilityTier: ReliabilityTier.fromString(
        json['counterparty_reliability_tier']?.toString(),
      ),
      counterpartyCompletedExchanges:
          (json['counterparty_completed_exchanges'] as num?)?.toInt() ?? 0,
      counterpartyVerificationStatus: BasicVerificationStatus.fromString(
        json['counterparty_verification_status']?.toString(),
      ),
      haveType: LiquidityType.fromString(json['have_type']?.toString()),
      needType: LiquidityType.fromString(json['need_type']?.toString()),
      availableAmountPaise: (json['available_amount_paise'] as num).toInt(),
      isPartial: json['is_partial'] == true,
      status: IntentStatus.fromString(json['status']?.toString()),
      areaLabel: json['area_label']?.toString() ?? '',
      approxGeohash: json['approx_geohash']?.toString() ?? '',
      approxZoneLat: (json['approx_zone_lat'] as num?)?.toDouble(),
      approxZoneLng: (json['approx_zone_lng'] as num?)?.toDouble(),
      distanceBand: json['distance_band']?.toString() ?? '',
      availableUntil: DateTime.parse(json['available_until'].toString()),
      createdAt: DateTime.parse(json['created_at'].toString()),
    );
  }

  final String intentId;
  final String counterpartyPublicId;
  final String counterpartyDisplayName;
  final String counterpartyPreferredCity;
  final ReliabilityTier counterpartyReliabilityTier;
  final int counterpartyCompletedExchanges;
  final BasicVerificationStatus counterpartyVerificationStatus;
  final LiquidityType haveType;
  final LiquidityType needType;
  final int availableAmountPaise;
  final bool isPartial;
  final IntentStatus status;
  final String areaLabel;
  final String approxGeohash;
  final double? approxZoneLat;
  final double? approxZoneLng;
  final String distanceBand;
  final DateTime availableUntil;
  final DateTime createdAt;

  bool get hasCoarseZoneCoordinates =>
      approxZoneLat != null &&
      approxZoneLng != null &&
      approxZoneLat!.isFinite &&
      approxZoneLng!.isFinite &&
      approxZoneLat!.abs() <= 90 &&
      approxZoneLng!.abs() <= 180;

  String get swapDirectionLabel =>
      'Has ${haveType.shortLabel} → Needs ${needType.shortLabel}';
}

/// Paginated discovery RPC response.
@immutable
class DiscoveryPage {
  const DiscoveryPage({
    required this.items,
    required this.hasMore,
    this.nextCursor,
  });

  factory DiscoveryPage.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = rawItems is List
        ? rawItems
              .whereType<Map>()
              .map(
                (item) => CompatibleIntentCandidate.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList(growable: false)
        : const <CompatibleIntentCandidate>[];

    final rawCursor = json['next_cursor'];
    final nextCursor = rawCursor is Map
        ? DiscoveryCursor.fromJson(Map<String, dynamic>.from(rawCursor))
        : null;

    return DiscoveryPage(
      items: items,
      hasMore: json['has_more'] == true,
      nextCursor: nextCursor,
    );
  }

  final List<CompatibleIntentCandidate> items;
  final bool hasMore;
  final DiscoveryCursor? nextCursor;
}
