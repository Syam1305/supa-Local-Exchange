import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

/// Runtime foreground location permission state mapped cleanly for UI/tests.
enum DeviceLocationPermission { denied, deniedForever, whileInUse, always }

/// Indicates whether Android/iOS granted full GPS or approximate zone access.
enum LocationPrecisionLevel { precise, approximate, unknown }

/// Ephemeral, strictly device-local coordinate snapshot.
///
/// Intentionally omits JSON serialization and redacts coordinates in
/// [toString] so precise coordinates can never be logged or sent to Supabase.
@immutable
class DeviceLocationSnapshot {
  const DeviceLocationSnapshot({
    required this.latitude,
    required this.longitude,
    required this.isApproximate,
    required this.capturedAt,
  });

  final double latitude;
  final double longitude;
  final bool isApproximate;
  final DateTime capturedAt;

  @override
  String toString() =>
      'DeviceLocationSnapshot(redacted, approximate: $isApproximate)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DeviceLocationSnapshot &&
          runtimeType == other.runtimeType &&
          latitude == other.latitude &&
          longitude == other.longitude &&
          isApproximate == other.isApproximate &&
          capturedAt == other.capturedAt;

  @override
  int get hashCode =>
      Object.hash(latitude, longitude, isApproximate, capturedAt);
}

/// Abstract gateway for foreground-only device location and permissions.
abstract interface class DeviceLocationService {
  Future<bool> isLocationServiceEnabled();

  Future<DeviceLocationPermission> checkPermission();

  Future<DeviceLocationPermission> requestPermission();

  Future<LocationPrecisionLevel> checkAccuracyStatus();

  Future<DeviceLocationSnapshot> getCurrentPosition({
    required bool approximateOnly,
    Duration timeout = const Duration(seconds: 12),
  });

  Stream<DeviceLocationSnapshot> watchPosition({required bool approximateOnly});

  Stream<bool> watchServiceStatus();

  Future<bool> openAppSettings();

  Future<bool> openLocationSettings();
}

/// Production [DeviceLocationService] backed by `geolocator` in foreground-only
/// mode (no background service or notification config).
class GeolocatorDeviceLocationService implements DeviceLocationService {
  const GeolocatorDeviceLocationService();

  static const Duration _updateInterval = Duration(seconds: 10);
  static const int _distanceFilterMeters = 25;

  @override
  Future<bool> isLocationServiceEnabled() {
    return Geolocator.isLocationServiceEnabled();
  }

  @override
  Future<DeviceLocationPermission> checkPermission() async {
    final permission = await Geolocator.checkPermission();
    return _mapPermission(permission);
  }

  @override
  Future<DeviceLocationPermission> requestPermission() async {
    final permission = await Geolocator.requestPermission();
    return _mapPermission(permission);
  }

  @override
  Future<LocationPrecisionLevel> checkAccuracyStatus() async {
    try {
      final status = await Geolocator.getLocationAccuracy();
      return switch (status) {
        LocationAccuracyStatus.precise => LocationPrecisionLevel.precise,
        LocationAccuracyStatus.reduced => LocationPrecisionLevel.approximate,
        LocationAccuracyStatus.unknown => LocationPrecisionLevel.unknown,
      };
    } catch (_) {
      return LocationPrecisionLevel.unknown;
    }
  }

  @override
  Future<DeviceLocationSnapshot> getCurrentPosition({
    required bool approximateOnly,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final settings = _buildLocationSettings(
      approximateOnly: approximateOnly,
      timeLimit: timeout,
    );
    final position = await Geolocator.getCurrentPosition(
      locationSettings: settings,
    ).timeout(timeout);
    return DeviceLocationSnapshot(
      latitude: position.latitude,
      longitude: position.longitude,
      isApproximate: approximateOnly,
      capturedAt: position.timestamp.toUtc(),
    );
  }

  @override
  Stream<DeviceLocationSnapshot> watchPosition({
    required bool approximateOnly,
  }) {
    final settings = _buildLocationSettings(approximateOnly: approximateOnly);
    return Geolocator.getPositionStream(locationSettings: settings).map(
      (position) => DeviceLocationSnapshot(
        latitude: position.latitude,
        longitude: position.longitude,
        isApproximate: approximateOnly,
        capturedAt: position.timestamp.toUtc(),
      ),
    );
  }

  @override
  Stream<bool> watchServiceStatus() {
    try {
      return Geolocator.getServiceStatusStream().map(
        (status) => status == ServiceStatus.enabled,
      );
    } catch (_) {
      return const Stream<bool>.empty();
    }
  }

  @override
  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  @override
  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();

  LocationSettings _buildLocationSettings({
    required bool approximateOnly,
    Duration? timeLimit,
  }) {
    final accuracy = approximateOnly
        ? LocationAccuracy.low
        : LocationAccuracy.high;
    if (!kIsWeb && Platform.isAndroid) {
      return AndroidSettings(
        accuracy: accuracy,
        distanceFilter: _distanceFilterMeters,
        intervalDuration: _updateInterval,
        timeLimit: timeLimit,
      );
    }
    return LocationSettings(
      accuracy: accuracy,
      distanceFilter: _distanceFilterMeters,
      timeLimit: timeLimit,
    );
  }

  DeviceLocationPermission _mapPermission(LocationPermission permission) {
    return switch (permission) {
      LocationPermission.always => DeviceLocationPermission.always,
      LocationPermission.whileInUse => DeviceLocationPermission.whileInUse,
      LocationPermission.deniedForever =>
        DeviceLocationPermission.deniedForever,
      LocationPermission.denied ||
      LocationPermission.unableToDetermine => DeviceLocationPermission.denied,
    };
  }
}

final deviceLocationServiceProvider = Provider<DeviceLocationService>(
  (ref) => const GeolocatorDeviceLocationService(),
);
