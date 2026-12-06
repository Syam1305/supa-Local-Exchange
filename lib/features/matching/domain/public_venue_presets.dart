import 'package:flutter/foundation.dart';

/// Curated public landmark preset for proposing safe, well-lit public
/// meeting points without reading device GPS.
@immutable
class PublicVenuePreset {
  const PublicVenuePreset({
    required this.id,
    required this.city,
    required this.placeName,
    required this.placeAddress,
    required this.lat,
    required this.lng,
  });

  final String id;
  final String city;
  final String placeName;
  final String placeAddress;
  final double lat;
  final double lng;
}

class PublicVenuePresets {
  const PublicVenuePresets._();

  static const List<PublicVenuePreset> venues = [
    PublicVenuePreset(
      id: 'blr_indiranagar_metro',
      city: 'Bengaluru',
      placeName: 'Indiranagar Metro Station Main Gate',
      placeAddress: 'CMH Road, Indiranagar, Bengaluru 560038',
      lat: 12.9784,
      lng: 77.6387,
    ),
    PublicVenuePreset(
      id: 'blr_indiranagar_bda',
      city: 'Bengaluru',
      placeName: 'Indiranagar BDA Complex Atrium',
      placeAddress: '12th Main Road, HAL 2nd Stage, Indiranagar, Bengaluru',
      lat: 12.9756,
      lng: 77.6395,
    ),
    PublicVenuePreset(
      id: 'blr_koramangala_nexus',
      city: 'Bengaluru',
      placeName: 'Nexus Mall Main Concourse',
      placeAddress: 'Hosur Road, Koramangala 7th Block, Bengaluru',
      lat: 12.9345,
      lng: 77.6114,
    ),
    PublicVenuePreset(
      id: 'bom_bandra_station',
      city: 'Mumbai',
      placeName: 'Bandra Railway Station West Concourse',
      placeAddress: 'Station Road, Bandra West, Mumbai 400050',
      lat: 19.0544,
      lng: 72.8402,
    ),
    PublicVenuePreset(
      id: 'del_cp_central_park',
      city: 'New Delhi',
      placeName: 'Rajiv Chowk Metro Gate 6 Plaza',
      placeAddress: 'Connaught Place Inner Circle, New Delhi 110001',
      lat: 28.6328,
      lng: 77.2197,
    ),
  ];

  static List<PublicVenuePreset> suggestionsForCity(String? city) {
    final normalized = (city ?? '').trim().toLowerCase();
    if (normalized.isEmpty) return venues;
    final matching = venues
        .where(
          (v) =>
              v.city.toLowerCase().contains(normalized) ||
              normalized.contains(v.city.toLowerCase()),
        )
        .toList(growable: false);
    return matching.isEmpty ? venues : matching;
  }
}
