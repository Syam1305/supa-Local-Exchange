import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'compatible_intent_match.dart';

/// Groups compatible discovery results sharing the same coarse ~1 km geohash
/// zone (or closely adjacent cells) into privacy-safe map marker clusters.
@immutable
class DiscoveryZoneCluster {
  const DiscoveryZoneCluster({
    required this.zoneKey,
    required this.latitude,
    required this.longitude,
    required this.areaLabel,
    required this.distanceBand,
    required this.candidates,
  });

  final String zoneKey;
  final double latitude;
  final double longitude;
  final String areaLabel;
  final String distanceBand;
  final List<CompatibleIntentCandidate> candidates;

  bool get isCluster => candidates.length > 1;
  int get count => candidates.length;
  CompatibleIntentCandidate get primaryCandidate => candidates.first;
}

/// Clusters [items] strictly using coarse server-provided `approxZoneLat` /
/// `approxZoneLng` centroids (derived from 6-char geohash cells).
List<DiscoveryZoneCluster> clusterDiscoveryCandidates(
  List<CompatibleIntentCandidate> items, {
  double mergeThresholdDegrees = 0.0045,
}) {
  final mappable = items
      .where((c) => c.hasCoarseZoneCoordinates)
      .toList(growable: false);
  if (mappable.isEmpty) {
    return const <DiscoveryZoneCluster>[];
  }

  // First group identically snapped 6-char geohash cells together.
  final byGeohash = <String, List<CompatibleIntentCandidate>>{};
  for (final candidate in mappable) {
    final hash = candidate.approxGeohash.trim().toLowerCase();
    final key = hash.length >= 6
        ? hash.substring(0, 6)
        : '${candidate.approxZoneLat!.toStringAsFixed(3)}:'
              '${candidate.approxZoneLng!.toStringAsFixed(3)}';
    byGeohash
        .putIfAbsent(key, () => <CompatibleIntentCandidate>[])
        .add(candidate);
  }

  // Merge neighboring geohash centroids closer than mergeThresholdDegrees.
  final mergedBuckets = <_ClusterBucket>[];
  for (final entry in byGeohash.entries) {
    final group = entry.value;
    final first = group.first;
    final lat = first.approxZoneLat!;
    final lng = first.approxZoneLng!;

    _ClusterBucket? target;
    for (final bucket in mergedBuckets) {
      final dLat = bucket.latitude - lat;
      final dLng = bucket.longitude - lng;
      if (math.sqrt(dLat * dLat + dLng * dLng) <= mergeThresholdDegrees) {
        target = bucket;
        break;
      }
    }

    if (target == null) {
      mergedBuckets.add(
        _ClusterBucket(
          keys: [entry.key],
          latSum: lat * group.length,
          lngSum: lng * group.length,
          candidates: List<CompatibleIntentCandidate>.from(group),
        ),
      );
    } else {
      target.keys.add(entry.key);
      target.latSum += lat * group.length;
      target.lngSum += lng * group.length;
      target.candidates.addAll(group);
    }
  }

  return mergedBuckets
      .map(
        (b) => DiscoveryZoneCluster(
          zoneKey: b.keys.join('+'),
          latitude: b.latitude,
          longitude: b.longitude,
          areaLabel: b.candidates.first.areaLabel,
          distanceBand: b.candidates.first.distanceBand,
          candidates: List<CompatibleIntentCandidate>.unmodifiable(
            b.candidates,
          ),
        ),
      )
      .toList(growable: false);
}

class _ClusterBucket {
  _ClusterBucket({
    required this.keys,
    required this.latSum,
    required this.lngSum,
    required this.candidates,
  });

  final List<String> keys;
  double latSum;
  double lngSum;
  final List<CompatibleIntentCandidate> candidates;

  double get latitude => latSum / candidates.length;
  double get longitude => lngSum / candidates.length;
}
