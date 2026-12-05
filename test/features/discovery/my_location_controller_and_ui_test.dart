import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/discovery/data/device_location_service.dart';
import 'package:local_exchange/features/discovery/data/discovery_repository.dart';
import 'package:local_exchange/features/discovery/presentation/user_location_controller.dart';
import 'package:local_exchange/features/discovery/presentation/widgets/discovery_map_view.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/intents/domain/liquidity_intent.dart';
import 'package:local_exchange/features/intents/domain/locality_presets.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import '../matching/matching_provider_and_flow_test.dart';
import 'discovery_provider_and_flow_test.dart';

class FakeDeviceLocationService implements DeviceLocationService {
  FakeDeviceLocationService({
    this.serviceEnabled = true,
    this.permission = DeviceLocationPermission.denied,
    this.permissionAfterRequest = DeviceLocationPermission.whileInUse,
    this.accuracyStatus = LocationPrecisionLevel.precise,
  });

  bool serviceEnabled;
  DeviceLocationPermission permission;
  DeviceLocationPermission permissionAfterRequest;
  LocationPrecisionLevel accuracyStatus;
  bool throwTimeoutOnGetCurrent = false;
  bool throwErrorOnGetCurrent = false;

  int checkPermissionCalls = 0;
  int requestPermissionCalls = 0;
  int getCurrentPositionCalls = 0;
  int openAppSettingsCalls = 0;
  int openLocationSettingsCalls = 0;
  bool? lastApproximateOnlyRequested;

  int activePositionListeners = 0;
  int cancelledPositionSubscriptions = 0;

  late final StreamController<DeviceLocationSnapshot> _posController =
      StreamController<DeviceLocationSnapshot>.broadcast(
        onListen: () => activePositionListeners++,
        onCancel: () {
          activePositionListeners--;
          cancelledPositionSubscriptions++;
        },
      );

  final StreamController<bool> _serviceController =
      StreamController<bool>.broadcast();

  DeviceLocationSnapshot nextInitialSnapshot = DeviceLocationSnapshot(
    latitude: 12.971601,
    longitude: 77.641202,
    isApproximate: false,
    capturedAt: DateTime.utc(2026, 12, 3, 7, 15),
  );

  void emitStreamUpdate(double lat, double lng, {bool isApproximate = false}) {
    _posController.add(
      DeviceLocationSnapshot(
        latitude: lat,
        longitude: lng,
        isApproximate: isApproximate,
        capturedAt: DateTime.utc(2026, 12, 3, 7, 16),
      ),
    );
  }

  void emitServiceEnabled(bool enabled) {
    serviceEnabled = enabled;
    _serviceController.add(enabled);
  }

  Future<void> dispose() async {
    await _posController.close();
    await _serviceController.close();
  }

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<DeviceLocationPermission> checkPermission() async {
    checkPermissionCalls++;
    return permission;
  }

  @override
  Future<DeviceLocationPermission> requestPermission() async {
    requestPermissionCalls++;
    permission = permissionAfterRequest;
    return permission;
  }

  @override
  Future<LocationPrecisionLevel> checkAccuracyStatus() async => accuracyStatus;

  @override
  Future<DeviceLocationSnapshot> getCurrentPosition({
    required bool approximateOnly,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    getCurrentPositionCalls++;
    lastApproximateOnlyRequested = approximateOnly;
    if (throwTimeoutOnGetCurrent) {
      throw TimeoutException('Timed out');
    }
    if (throwErrorOnGetCurrent) {
      throw StateError('GPS unavailable');
    }
    return DeviceLocationSnapshot(
      latitude: nextInitialSnapshot.latitude,
      longitude: nextInitialSnapshot.longitude,
      isApproximate: approximateOnly,
      capturedAt: nextInitialSnapshot.capturedAt,
    );
  }

  @override
  Stream<DeviceLocationSnapshot> watchPosition({
    required bool approximateOnly,
  }) {
    lastApproximateOnlyRequested = approximateOnly;
    return _posController.stream;
  }

  @override
  Stream<bool> watchServiceStatus() => _serviceController.stream;

  @override
  Future<bool> openAppSettings() async {
    openAppSettingsCalls++;
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    openLocationSettingsCalls++;
    return true;
  }
}

void main() {
  test(
    'DeviceLocationSnapshot redacts coordinates in toString and stays local-only',
    () {
      final snap = DeviceLocationSnapshot(
        latitude: 12.971601,
        longitude: 77.641202,
        isApproximate: true,
        capturedAt: DateTime.utc(2026, 12, 3, 7, 15),
      );
      final logged = snap.toString();
      expect(logged, isNot(contains('12.971601')));
      expect(logged, isNot(contains('77.641202')));
      expect(logged, contains('redacted'));
      expect(logged, contains('approximate: true'));
    },
  );

  test(
    'UserLocationController enforces explicit consent, handles approximate/denied/timeout/revoked states, and cancels streams on disable/dispose',
    () async {
      final fakeService = FakeDeviceLocationService(
        permission: DeviceLocationPermission.denied,
        permissionAfterRequest: DeviceLocationPermission.whileInUse,
        accuracyStatus: LocationPrecisionLevel.approximate,
      );
      addTearDown(fakeService.dispose);

      final container = ProviderContainer(
        overrides: [
          deviceLocationServiceProvider.overrideWithValue(fakeService),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(userLocationProvider, (_, _) {});
      addTearDown(sub.close);

      // 1. No automatic permission prompt or tracking on initialization
      expect(fakeService.checkPermissionCalls, 0);
      expect(fakeService.requestPermissionCalls, 0);
      expect(container.read(userLocationProvider).shouldShowBlueDot, isFalse);

      // 2. Tap My Location with approximate permission granted
      await container
          .read(userLocationProvider.notifier)
          .onMyLocationButtonPressed();

      final activeState = container.read(userLocationProvider);
      expect(fakeService.requestPermissionCalls, 1);
      expect(fakeService.lastApproximateOnlyRequested, isTrue);
      expect(activeState.shouldShowBlueDot, isTrue);
      expect(activeState.precisionLevel, LocationPrecisionLevel.approximate);
      expect(activeState.recenterSequence, 1);
      expect(fakeService.activePositionListeners, 1);

      // 3. Stream position update refreshes local state cleanly
      fakeService.emitStreamUpdate(12.975, 77.642, isApproximate: true);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(userLocationProvider).streamUpdateCount, 1);
      expect(
        container.read(userLocationProvider).currentLocation?.latitude,
        12.975,
      );

      // 4. Tapping My Location while active recenters without re-prompting
      await container
          .read(userLocationProvider.notifier)
          .onMyLocationButtonPressed();
      expect(container.read(userLocationProvider).recenterSequence, 2);
      expect(fakeService.requestPermissionCalls, 1);

      // 5. Background pause stops updates; resume re-checks and handles revocation
      container.read(userLocationProvider.notifier).pauseForBackground();
      await Future<void>.delayed(Duration.zero);
      expect(fakeService.activePositionListeners, 0);

      fakeService.permission = DeviceLocationPermission.denied;
      await container.read(userLocationProvider.notifier).handleAppResumed();
      expect(container.read(userLocationProvider).shouldShowBlueDot, isFalse);
      expect(
        container.read(userLocationProvider).status,
        UserLocationStatus.permissionDenied,
      );

      // 6. Re-enable and then explicitly turn off -> cancels subscription
      fakeService.permissionAfterRequest = DeviceLocationPermission.whileInUse;
      await container
          .read(userLocationProvider.notifier)
          .onMyLocationButtonPressed();
      expect(fakeService.activePositionListeners, 1);
      container.read(userLocationProvider.notifier).disable();
      await Future<void>.delayed(Duration.zero);
      expect(fakeService.activePositionListeners, 0);
      expect(container.read(userLocationProvider).shouldShowBlueDot, isFalse);
      expect(container.read(userLocationProvider).currentLocation, isNull);

      // 7. Denied forever -> surfaces permanentlyDenied status + openAppSettings
      fakeService.permission = DeviceLocationPermission.denied;
      fakeService.permissionAfterRequest =
          DeviceLocationPermission.deniedForever;
      await container
          .read(userLocationProvider.notifier)
          .onMyLocationButtonPressed();
      expect(
        container.read(userLocationProvider).status,
        UserLocationStatus.permissionPermanentlyDenied,
      );
      await container.read(userLocationProvider.notifier).openAppSettings();
      expect(fakeService.openAppSettingsCalls, 1);

      // 8. Timeout & service disabled states
      fakeService.permission = DeviceLocationPermission.whileInUse;
      fakeService.throwTimeoutOnGetCurrent = true;
      await container
          .read(userLocationProvider.notifier)
          .onMyLocationButtonPressed();
      expect(
        container.read(userLocationProvider).status,
        UserLocationStatus.unavailable,
      );
      fakeService.throwTimeoutOnGetCurrent = false;

      fakeService.serviceEnabled = false;
      await container
          .read(userLocationProvider.notifier)
          .onMyLocationButtonPressed();
      expect(
        container.read(userLocationProvider).status,
        UserLocationStatus.serviceDisabled,
      );
    },
  );

  testWidgets(
    'Map View never auto-requests GPS, shows My Location button, handles consent/denial, keeps Supabase GPS-free, and disposes cleanly',
    (tester) async {
      final now = DateTime.now().toUtc();
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
          displayName: 'Aarav S',
          preferredCity: 'Bengaluru',
        ),
      );
      final myCashIntent = LiquidityIntent(
        id: 'my-cash-loc-1',
        haveType: LiquidityType.cash,
        needType: LiquidityType.upi,
        requestedAmountPaise: 500000,
        reservedAmountPaise: 0,
        completedAmountPaise: 0,
        remainingAmountPaise: 500000,
        areaLabel: 'Indiranagar, Bengaluru',
        approxGeohash: 'tdr1y9',
        discoveryRadiusMeters: 5000,
        availableFrom: now,
        availableUntil: now.add(const Duration(hours: 24)),
        status: IntentStatus.active,
        version: 1,
        createdAt: now,
        updatedAt: now,
      );
      final intentRepo = FakeIntentRepository(initialIntents: [myCashIntent]);
      final discoveryRepo = FakeDiscoveryRepository(
        seed: [
          FakeDiscoveryRepository.createCandidate(
            intentId: 'loc-upi-1',
            publicId: 'LEX-111LOC',
            displayName: 'Meera',
            haveType: LiquidityType.upi,
            availableAmountPaise: 300000,
            areaLabel: 'Indiranagar, Bengaluru',
            approxGeohash: 'tdr1yd',
            approxZoneLat: 12.9776,
            approxZoneLng: 77.6349,
            distanceBand: '< 1 km',
          ),
        ],
      );
      final matchingRepo = FakeMatchingRepository();
      final fakeLocationService = FakeDeviceLocationService(
        permission: DeviceLocationPermission.denied,
        permissionAfterRequest: DeviceLocationPermission.denied,
      );
      addTearDown(() async {
        authRepo.dispose();
        await fakeLocationService.dispose();
      });

      var observedMyLocationEnabled = false;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
            discoveryRepositoryProvider.overrideWithValue(discoveryRepo),
            matchingRepositoryProvider.overrideWithValue(matchingRepo),
            deviceLocationServiceProvider.overrideWithValue(
              fakeLocationService,
            ),
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
            discoveryMapCanvasBuilderProvider.overrideWithValue(({
              required context,
              required centerHub,
              required initialZoom,
              required clusters,
              required selectedZoneKey,
              required myLocationEnabled,
              required onClusterTap,
              required onMapTap,
              required onMapCreated,
            }) {
              observedMyLocationEnabled = myLocationEnabled;
              return Container(
                color: Theme.of(context).colorScheme.surfaceContainerLowest,
                padding: const EdgeInsets.fromLTRB(12, 72, 12, 12),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final cluster in clusters)
                      FilledButton.tonal(
                        key: ValueKey<String>('zone_pin_${cluster.zoneKey}'),
                        onPressed: () => onClusterTap(cluster),
                        child: Text(
                          cluster.primaryCandidate.counterpartyPublicId,
                        ),
                      ),
                  ],
                ),
              );
            }),
          ],
          child: const LocalExchangeApp(),
        ),
      );

      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      // Open Discovery -> Switch to Map View
      final discoverCta = find.text('Discover Compatible Intents');
      await tester.ensureVisible(discoverCta);
      await tester.tap(discoverCta);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Map View'));
      await tester.tap(find.text('Map View'));
      await tester.pumpAndSettle();

      // Permission MUST NOT be requested automatically; blue dot stays disabled
      expect(fakeLocationService.requestPermissionCalls, 0);
      expect(observedMyLocationEnabled, isFalse);
      expect(find.byKey(const ValueKey('my_location_button')), findsOneWidget);

      // 1. Tap My Location when denied -> explanatory card shown, map still works
      await tester.ensureVisible(
        find.byKey(const ValueKey('my_location_button')),
      );
      await tester.tap(find.byKey(const ValueKey('my_location_button')));
      await tester.pumpAndSettle();

      expect(fakeLocationService.requestPermissionCalls, 1);
      expect(observedMyLocationEnabled, isFalse);
      expect(
        find.textContaining('Location permission is needed'),
        findsOneWidget,
      );

      // Intent zone marker & Request Match still work cleanly when permission denied
      await tester.ensureVisible(find.byKey(const ValueKey('zone_pin_tdr1yd')));
      await tester.tap(find.byKey(const ValueKey('zone_pin_tdr1yd')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Meera (LEX-111LOC)'), findsOneWidget);

      // 2. Grant permission and tap My Location -> blue dot turns on, stream active
      fakeLocationService.permissionAfterRequest =
          DeviceLocationPermission.whileInUse;
      await tester.ensureVisible(
        find.byKey(const ValueKey('my_location_button')),
      );
      await tester.tap(find.byKey(const ValueKey('my_location_button')));
      await tester.pumpAndSettle();

      expect(observedMyLocationEnabled, isTrue);
      expect(fakeLocationService.activePositionListeners, 1);
      expect(
        find.byKey(const ValueKey('disable_my_location_chip')),
        findsOneWidget,
      );

      // Confirm Supabase/Discovery filter NEVER received device GPS (12.971601, 77.641202)
      expect(
        discoveryRepo.lastFilter?.hub.approxLat,
        LocalityPresets.hubs.first.approxLat,
      );
      expect(
        discoveryRepo.lastFilter?.hub.approxLng,
        LocalityPresets.hubs.first.approxLng,
      );

      // 3. Leaving Map View (List View) immediately stops location subscription
      await tester.ensureVisible(find.text('List View'));
      await tester.tap(find.text('List View'));
      await tester.pumpAndSettle();

      expect(fakeLocationService.activePositionListeners, 0);
      expect(fakeLocationService.cancelledPositionSubscriptions, 1);
    },
  );
}
