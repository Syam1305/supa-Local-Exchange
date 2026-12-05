import 'package:flutter/foundation.dart';

/// Privacy-safe approximate city/locality hub used when creating liquidity
/// intents without requesting device GPS or precise coordinates.
///
/// Server RPCs further snap the centroid onto a ~1.1 km grid before storage.
@immutable
class LocalityPreset {
  const LocalityPreset({
    required this.id,
    required this.city,
    required this.areaLabel,
    required this.approxLat,
    required this.approxLng,
  });

  final String id;
  final String city;
  final String areaLabel;
  final double approxLat;
  final double approxLng;
}

class LocalityPresets {
  const LocalityPresets._();

  static const List<LocalityPreset> hubs = [
    LocalityPreset(
      id: 'blr_indiranagar',
      city: 'Bengaluru',
      areaLabel: 'Indiranagar, Bengaluru',
      approxLat: 12.98,
      approxLng: 77.64,
    ),
    LocalityPreset(
      id: 'blr_koramangala',
      city: 'Bengaluru',
      areaLabel: 'Koramangala, Bengaluru',
      approxLat: 12.93,
      approxLng: 77.63,
    ),
    LocalityPreset(
      id: 'blr_jayanagar',
      city: 'Bengaluru',
      areaLabel: 'Jayanagar, Bengaluru',
      approxLat: 12.93,
      approxLng: 77.58,
    ),
    LocalityPreset(
      id: 'blr_whitefield',
      city: 'Bengaluru',
      areaLabel: 'Whitefield, Bengaluru',
      approxLat: 12.97,
      approxLng: 77.75,
    ),
    LocalityPreset(
      id: 'bom_bandra',
      city: 'Mumbai',
      areaLabel: 'Bandra West, Mumbai',
      approxLat: 19.06,
      approxLng: 72.83,
    ),
    LocalityPreset(
      id: 'bom_andheri',
      city: 'Mumbai',
      areaLabel: 'Andheri West, Mumbai',
      approxLat: 19.13,
      approxLng: 72.83,
    ),
    LocalityPreset(
      id: 'del_cp',
      city: 'New Delhi',
      areaLabel: 'Connaught Place, New Delhi',
      approxLat: 28.63,
      approxLng: 77.22,
    ),
    LocalityPreset(
      id: 'hyd_madhapur',
      city: 'Hyderabad',
      areaLabel: 'Madhapur, Hyderabad',
      approxLat: 17.45,
      approxLng: 78.39,
    ),
    LocalityPreset(
      id: 'maa_tnagar',
      city: 'Chennai',
      areaLabel: 'T. Nagar, Chennai',
      approxLat: 13.04,
      approxLng: 80.23,
    ),
    LocalityPreset(
      id: 'pnq_kothrud',
      city: 'Pune',
      areaLabel: 'Kothrud, Pune',
      approxLat: 18.51,
      approxLng: 73.81,
    ),
  ];

  /// Returns the closest matching preset for a user's preferred city, or the
  /// first regional hub as an initial default.
  static LocalityPreset defaultForCity(String? preferredCity) {
    final normalized = (preferredCity ?? '').trim().toLowerCase();
    if (normalized.isNotEmpty) {
      for (final hub in hubs) {
        if (hub.city.toLowerCase().contains(normalized) ||
            normalized.contains(hub.city.toLowerCase())) {
          return hub;
        }
      }
    }
    return hubs.first;
  }

  /// Resolves the closest approximate city zone preset for an intent's
  /// [areaLabel] without using device GPS.
  static LocalityPreset closestHubFor(
    String areaLabel, {
    LocalityPreset? fallback,
  }) {
    final normalized = areaLabel.trim().toLowerCase();
    if (normalized.isNotEmpty) {
      for (final hub in hubs) {
        if (normalized == hub.areaLabel.toLowerCase() ||
            normalized.contains(hub.areaLabel.toLowerCase().split(',').first)) {
          return hub;
        }
      }
      for (final hub in hubs) {
        if (normalized.contains(hub.city.toLowerCase())) {
          return hub;
        }
      }
    }
    return fallback ?? hubs.first;
  }
}
