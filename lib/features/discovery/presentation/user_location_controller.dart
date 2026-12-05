import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logging/app_logger.dart';
import '../data/device_location_service.dart';

/// User-facing outcome of the last My Location interaction or stream status.
enum UserLocationStatus {
  idle,
  requestingPermission,
  locating,
  active,
  permissionDenied,
  permissionPermanentlyDenied,
  serviceDisabled,
  unavailable,
}

/// Immutable state for the user-controlled foreground My Location toggle.
@immutable
class UserLocationState {
  const UserLocationState({
    required this.isEnabled,
    required this.hasLocationPermission,
    required this.status,
    required this.precisionLevel,
    this.currentLocation,
    this.errorMessage,
    this.recenterSequence = 0,
    this.streamUpdateCount = 0,
  });

  const UserLocationState.initial()
    : this(
        isEnabled: false,
        hasLocationPermission: false,
        status: UserLocationStatus.idle,
        precisionLevel: LocationPrecisionLevel.unknown,
      );

  final bool isEnabled;
  final bool hasLocationPermission;
  final UserLocationStatus status;
  final LocationPrecisionLevel precisionLevel;
  final DeviceLocationSnapshot? currentLocation;
  final String? errorMessage;
  final int recenterSequence;
  final int streamUpdateCount;

  bool get shouldShowBlueDot => isEnabled && hasLocationPermission;

  bool get isBusy =>
      status == UserLocationStatus.requestingPermission ||
      status == UserLocationStatus.locating;

  UserLocationState copyWith({
    bool? isEnabled,
    bool? hasLocationPermission,
    UserLocationStatus? status,
    LocationPrecisionLevel? precisionLevel,
    DeviceLocationSnapshot? currentLocation,
    bool clearLocation = false,
    String? errorMessage,
    bool clearError = false,
    int? recenterSequence,
    int? streamUpdateCount,
  }) {
    return UserLocationState(
      isEnabled: isEnabled ?? this.isEnabled,
      hasLocationPermission:
          hasLocationPermission ?? this.hasLocationPermission,
      status: status ?? this.status,
      precisionLevel: precisionLevel ?? this.precisionLevel,
      currentLocation: clearLocation
          ? null
          : (currentLocation ?? this.currentLocation),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      recenterSequence: recenterSequence ?? this.recenterSequence,
      streamUpdateCount: streamUpdateCount ?? this.streamUpdateCount,
    );
  }
}

/// Lifecycle-safe autoDispose controller for foreground-only My Location.
///
/// Automatically cancels location streams whenever the Map View unmounts or the
/// user disables My Location, never requests permissions automatically, and
/// never transmits or logs raw coordinates.
class UserLocationController extends Notifier<UserLocationState> {
  StreamSubscription<DeviceLocationSnapshot>? _positionSubscription;
  StreamSubscription<bool>? _serviceStatusSubscription;
  bool _disposed = false;
  bool _pausedInBackground = false;
  int _activationGeneration = 0;

  @override
  UserLocationState build() {
    _disposed = false;
    _pausedInBackground = false;
    ref.onDispose(() {
      _disposed = true;
      _pausedInBackground = false;
      _activationGeneration++;
      _cancelSubscriptions();
    });
    return const UserLocationState.initial();
  }

  /// Handles tapping the My Location button: enables + centers when off, or
  /// recenters the camera on the user's current position when already active.
  Future<void> onMyLocationButtonPressed() async {
    if (state.isBusy) return;
    if (state.isEnabled && state.currentLocation != null) {
      state = state.copyWith(
        recenterSequence: state.recenterSequence + 1,
        clearError: true,
      );
      return;
    }
    await enableAndLocate();
  }

  /// Requests consent if needed, fetches initial position, and begins
  /// foreground-only position stream updates.
  Future<void> enableAndLocate() async {
    final service = ref.read(deviceLocationServiceProvider);
    final gen = ++_activationGeneration;

    state = state.copyWith(
      status: UserLocationStatus.locating,
      clearError: true,
    );

    try {
      final serviceEnabled = await service.isLocationServiceEnabled();
      if (_disposed || _activationGeneration != gen) return;
      if (!serviceEnabled) {
        _cancelSubscriptions();
        state = state.copyWith(
          isEnabled: false,
          status: UserLocationStatus.serviceDisabled,
          clearLocation: true,
          errorMessage:
              'Location services are turned off on this device. Turn on Location to view your position.',
        );
        return;
      }

      var permission = await service.checkPermission();
      if (_disposed || _activationGeneration != gen) return;

      if (permission == DeviceLocationPermission.denied) {
        state = state.copyWith(status: UserLocationStatus.requestingPermission);
        permission = await service.requestPermission();
        if (_disposed || _activationGeneration != gen) return;
      }

      if (permission == DeviceLocationPermission.denied) {
        _cancelSubscriptions();
        state = state.copyWith(
          isEnabled: false,
          hasLocationPermission: false,
          status: UserLocationStatus.permissionDenied,
          clearLocation: true,
          errorMessage:
              'Location permission is needed to show your current position on the map. Discovery zone markers still work normally.',
        );
        return;
      }

      if (permission == DeviceLocationPermission.deniedForever) {
        _cancelSubscriptions();
        state = state.copyWith(
          isEnabled: false,
          hasLocationPermission: false,
          status: UserLocationStatus.permissionPermanentlyDenied,
          clearLocation: true,
          errorMessage:
              'Location permission was permanently denied. Open Android Settings to allow foreground location access.',
        );
        return;
      }

      final precision = await service.checkAccuracyStatus();
      if (_disposed || _activationGeneration != gen) return;

      final approximateOnly = precision == LocationPrecisionLevel.approximate;
      state = state.copyWith(
        status: UserLocationStatus.locating,
        hasLocationPermission: true,
        precisionLevel: precision,
      );

      final initialPosition = await service.getCurrentPosition(
        approximateOnly: approximateOnly,
      );
      if (_disposed || _activationGeneration != gen) return;

      state = state.copyWith(
        isEnabled: true,
        hasLocationPermission: true,
        status: UserLocationStatus.active,
        precisionLevel: precision,
        currentLocation: initialPosition,
        recenterSequence: state.recenterSequence + 1,
        clearError: true,
      );

      _startForegroundSubscriptions(
        service: service,
        approximateOnly: approximateOnly,
        generation: gen,
      );
    } on TimeoutException {
      if (_disposed || _activationGeneration != gen) return;
      _cancelSubscriptions();
      state = state.copyWith(
        isEnabled: false,
        status: UserLocationStatus.unavailable,
        clearLocation: true,
        errorMessage:
            'Timed out while waiting for a device location fix. Move near an open area or retry.',
      );
    } catch (err) {
      if (_disposed || _activationGeneration != gen) return;
      AppLogger.warning(
        'UserLocationController',
        'Location lookup failed (${err.runtimeType}).',
      );
      _cancelSubscriptions();
      state = state.copyWith(
        isEnabled: false,
        status: UserLocationStatus.unavailable,
        clearLocation: true,
        errorMessage:
            'Current device location is temporarily unavailable. Intent zone markers remain available.',
      );
    }
  }

  /// Stops real-time updates and disables the blue location indicator.
  void disable({String? reason, UserLocationStatus? status}) {
    _pausedInBackground = false;
    _activationGeneration++;
    _cancelSubscriptions();
    state = state.copyWith(
      isEnabled: false,
      status: status ?? UserLocationStatus.idle,
      clearLocation: true,
      errorMessage: reason,
      clearError: reason == null,
    );
  }

  /// Pauses active foreground location streaming when the app leaves the
  /// foreground so no background tracking ever occurs.
  void pauseForBackground() {
    if (_disposed || !state.isEnabled) return;
    _pausedInBackground = true;
    _activationGeneration++;
    _cancelSubscriptions();
  }

  /// Dismisses non-blocking location notices while preserving map functionality.
  void dismissMessage() {
    if (state.errorMessage != null ||
        state.status != UserLocationStatus.idle && !state.isEnabled) {
      state = state.copyWith(
        status: state.isEnabled ? state.status : UserLocationStatus.idle,
        clearError: true,
      );
    }
  }

  /// Called when the app returns to foreground so permission revocations in
  /// Android Settings immediately disable tracking.
  Future<void> handleAppResumed() async {
    if (_disposed) return;
    final service = ref.read(deviceLocationServiceProvider);
    try {
      final permission = await service.checkPermission();
      if (_disposed) return;

      final granted =
          permission == DeviceLocationPermission.whileInUse ||
          permission == DeviceLocationPermission.always;

      if (state.isEnabled && !granted) {
        disable(
          status: permission == DeviceLocationPermission.deniedForever
              ? UserLocationStatus.permissionPermanentlyDenied
              : UserLocationStatus.permissionDenied,
          reason:
              'Location permission was revoked in system settings. My Location has been turned off.',
        );
        return;
      }

      if (state.isEnabled) {
        final serviceEnabled = await service.isLocationServiceEnabled();
        if (_disposed) return;
        if (!serviceEnabled) {
          disable(
            status: UserLocationStatus.serviceDisabled,
            reason:
                'Device location services were turned off. My Location has been disabled.',
          );
          return;
        }
        final precision = await service.checkAccuracyStatus();
        if (!_disposed &&
            (_pausedInBackground || precision != state.precisionLevel)) {
          _pausedInBackground = false;
          final gen = _activationGeneration;
          state = state.copyWith(precisionLevel: precision);
          _startForegroundSubscriptions(
            service: service,
            approximateOnly: precision == LocationPrecisionLevel.approximate,
            generation: gen,
          );
        } else {
          _pausedInBackground = false;
        }
      } else if (state.status ==
              UserLocationStatus.permissionPermanentlyDenied &&
          granted) {
        _pausedInBackground = false;
        state = state.copyWith(
          hasLocationPermission: true,
          status: UserLocationStatus.idle,
          clearError: true,
        );
      }
    } catch (err) {
      AppLogger.warning(
        'UserLocationController',
        'Failed to re-check permission on resume (${err.runtimeType}).',
      );
    }
  }

  Future<bool> openAppSettings() {
    return ref.read(deviceLocationServiceProvider).openAppSettings();
  }

  Future<bool> openLocationSettings() {
    return ref.read(deviceLocationServiceProvider).openLocationSettings();
  }

  void _startForegroundSubscriptions({
    required DeviceLocationService service,
    required bool approximateOnly,
    required int generation,
  }) {
    _cancelSubscriptions();

    _positionSubscription = service
        .watchPosition(approximateOnly: approximateOnly)
        .listen(
          (snapshot) {
            if (_disposed || _activationGeneration != generation) return;
            state = state.copyWith(
              isEnabled: true,
              status: UserLocationStatus.active,
              currentLocation: snapshot,
              streamUpdateCount: state.streamUpdateCount + 1,
              clearError: true,
            );
          },
          onError: (Object err) {
            if (_disposed || _activationGeneration != generation) return;
            AppLogger.warning(
              'UserLocationController',
              'Location stream interrupted (${err.runtimeType}).',
            );
            disable(
              status: UserLocationStatus.unavailable,
              reason:
                  'Live location updates paused because device location became unavailable.',
            );
          },
          cancelOnError: true,
        );

    _serviceStatusSubscription = service.watchServiceStatus().listen((enabled) {
      if (_disposed || _activationGeneration != generation) return;
      if (!enabled && state.isEnabled) {
        disable(
          status: UserLocationStatus.serviceDisabled,
          reason:
              'Device location services were disabled. My Location has been turned off.',
        );
      }
    });
  }

  void _cancelSubscriptions() {
    unawaited(_positionSubscription?.cancel());
    _positionSubscription = null;
    unawaited(_serviceStatusSubscription?.cancel());
    _serviceStatusSubscription = null;
  }
}

final userLocationProvider =
    NotifierProvider.autoDispose<UserLocationController, UserLocationState>(
      UserLocationController.new,
    );
