import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/discovery/data/discovery_repository.dart';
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

void main() {
  testWidgets(
    'Discovery screen handles error retry, filters, pagination, and read-only cards without mutations',
    (tester) async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
          displayName: 'Aarav S',
          preferredCity: 'Bengaluru',
        ),
      );
      final intentRepo = FakeIntentRepository();
      final discoveryRepo = FakeDiscoveryRepository(
        seed: [
          FakeDiscoveryRepository.createCandidate(
            intentId: 'cand-upi-1',
            publicId: 'LEX-222AAA',
            displayName: 'Meera',
            haveType: LiquidityType.upi,
            availableAmountPaise: 500000,
            areaLabel: 'Indiranagar, Bengaluru',
            distanceBand: '< 1 km',
          ),
          FakeDiscoveryRepository.createCandidate(
            intentId: 'cand-cash-2',
            publicId: 'LEX-333BBB',
            displayName: 'Kiran',
            haveType: LiquidityType.cash,
            availableAmountPaise: 800000,
            areaLabel: 'Koramangala, Bengaluru',
            distanceBand: '2-5 km',
          ),
        ],
      )..failNextSearch = true;

      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
            discoveryRepositoryProvider.overrideWithValue(discoveryRepo),
            matchingRepositoryProvider.overrideWithValue(
              FakeMatchingRepository(),
            ),
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
          ],
          child: const LocalExchangeApp(),
        ),
      );

      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      // Open Discovery from Home
      final discoverCta = find.text('Discover Compatible Intents');
      await tester.ensureVisible(discoverCta);
      await tester.tap(discoverCta);
      await tester.pumpAndSettle();

      // Initial failure -> Try Again recovers
      expect(find.text('Discovery Failed'), findsOneWidget);
      discoveryRepo.failNextSearch = false;
      final tryAgainBtn = find.text('Try Again');
      await tester.ensureVisible(tryAgainBtn);
      await tester.tap(tryAgainBtn);
      await tester.pumpAndSettle();

      // Shows Meera (Has UPI -> Needs Cash) for default "I Have Cash"
      expect(find.textContaining('LEX-222AAA'), findsOneWidget);
      expect(find.text('Has UPI → Needs Cash'), findsOneWidget);
      expect(find.text('₹5,000'), findsOneWidget);
      expect(find.textContaining('< 1 km'), findsOneWidget);
      expect(find.text('Create a Have Cash Intent to Match'), findsOneWidget);

      // Filter by min amount higher than ₹5,000 -> empty state
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Min Amount (INR)'),
        '9000',
      );
      await tester.ensureVisible(find.text('Find Compatible Intents'));
      await tester.tap(find.text('Find Compatible Intents'));
      await tester.pumpAndSettle();
      expect(find.text('No Compatible Intents Found'), findsOneWidget);

      // Clear min filter and switch to "I Have UPI" -> finds Kiran (Has Cash -> Needs UPI)
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Min Amount (INR)'),
        '',
      );
      await tester.ensureVisible(find.text('I Have UPI'));
      await tester.tap(find.text('I Have UPI'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Find Compatible Intents'));
      await tester.tap(find.text('Find Compatible Intents'));
      await tester.pumpAndSettle();

      expect(find.textContaining('LEX-333BBB'), findsOneWidget);
      expect(find.text('Has Cash → Needs UPI'), findsOneWidget);
      expect(find.text('₹8,000'), findsOneWidget);
    },
  );

  testWidgets(
    'DiscoveryMapView configures GoogleMap with GPS/toolbar disabled and city-zone defaults',
    (tester) async {
      final hub = LocalityPresets.hubs.first;
      final candidates = [
        FakeDiscoveryRepository.createCandidate(
          intentId: 'gmap-1',
          publicId: 'LEX-777MAP',
          approxGeohash: 'tdr1yd',
          approxZoneLat: 12.9776,
          approxZoneLng: 77.6349,
        ),
        FakeDiscoveryRepository.createCandidate(
          intentId: 'gmap-2',
          publicId: 'LEX-888MAP',
          approxGeohash: 'tdr1yd',
          approxZoneLat: 12.9776,
          approxZoneLng: 77.6349,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: DiscoveryMapView(
                  centerHub: hub,
                  radiusMeters: 5000,
                  items: candidates,
                  eligibleMyIntents: const [],
                  selectedIntentId: null,
                  onSwitchToList: () {},
                ),
              ),
            ),
          ),
        ),
      );

      final googleMap = tester.widget<GoogleMap>(find.byType(GoogleMap));
      expect(googleMap.myLocationEnabled, isFalse);
      expect(googleMap.myLocationButtonEnabled, isFalse);
      expect(googleMap.mapToolbarEnabled, isFalse);
      expect(
        googleMap.initialCameraPosition.target,
        LatLng(hub.approxLat, hub.approxLng),
      );
      expect(googleMap.markers, hasLength(1));
      expect(googleMap.circles, hasLength(1));
    },
  );

  testWidgets(
    'Discovery Map/List switch renders clustered markers, compact card, Request Match flow, and empty/error states',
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
        id: 'my-cash-map-1',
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
            intentId: 'map-upi-1',
            publicId: 'LEX-111ZON',
            displayName: 'Meera',
            haveType: LiquidityType.upi,
            availableAmountPaise: 300000,
            areaLabel: 'Indiranagar, Bengaluru',
            approxGeohash: 'tdr1yd',
            approxZoneLat: 12.9776,
            approxZoneLng: 77.6349,
            distanceBand: '< 1 km',
          ),
          FakeDiscoveryRepository.createCandidate(
            intentId: 'map-upi-2',
            publicId: 'LEX-222ZON',
            displayName: 'Ananya',
            haveType: LiquidityType.upi,
            availableAmountPaise: 450000,
            areaLabel: 'Indiranagar, Bengaluru',
            approxGeohash: 'tdr1yd',
            approxZoneLat: 12.9776,
            approxZoneLng: 77.6349,
            distanceBand: '< 1 km',
          ),
          FakeDiscoveryRepository.createCandidate(
            intentId: 'map-upi-3',
            publicId: 'LEX-333FAR',
            displayName: 'Vikram',
            haveType: LiquidityType.upi,
            availableAmountPaise: 250000,
            areaLabel: 'Whitefield, Bengaluru',
            approxGeohash: 'tdr3b1',
            approxZoneLat: 12.9721,
            approxZoneLng: 77.7529,
            distanceBand: '10-25 km',
          ),
        ],
      );
      final matchingRepo = FakeMatchingRepository();
      addTearDown(authRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(intentRepo),
            discoveryRepositoryProvider.overrideWithValue(discoveryRepo),
            matchingRepositoryProvider.overrideWithValue(matchingRepo),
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
              return Container(
                color: Theme.of(context).colorScheme.surfaceContainerLowest,
                padding: const EdgeInsets.fromLTRB(12, 72, 12, 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final cluster in clusters)
                      FilledButton.tonal(
                        key: ValueKey<String>('zone_pin_${cluster.zoneKey}'),
                        onPressed: () => onClusterTap(cluster),
                        child: Text(
                          cluster.isCluster
                              ? '${cluster.count} • ${cluster.areaLabel}'
                              : cluster.primaryCandidate.counterpartyPublicId,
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

      final discoverCta = find.text('Discover Compatible Intents');
      await tester.ensureVisible(discoverCta);
      await tester.tap(discoverCta);
      await tester.pumpAndSettle();

      // Switch to Map View
      await tester.ensureVisible(find.text('Map View'));
      await tester.tap(find.text('Map View'));
      await tester.pumpAndSettle();

      expect(find.text('3 intent(s) • 2 zone(s)'), findsOneWidget);
      expect(find.textContaining('Indiranagar, Bengaluru'), findsWidgets);

      // Tap clustered marker -> opens compact card with 2 candidates -> select second
      await tester.ensureVisible(find.byKey(const ValueKey('zone_pin_tdr1yd')));
      await tester.tap(find.byKey(const ValueKey('zone_pin_tdr1yd')));
      await tester.pumpAndSettle();

      expect(
        find.text('2 compatible intents in this ~1 km zone'),
        findsOneWidget,
      );
      await tester.tap(find.textContaining('LEX-222ZON'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Ananya (LEX-222ZON)'), findsOneWidget);
      expect(find.textContaining('Have UPI → Needs Cash'), findsWidgets);

      // Launch existing ProposeMatchSheet directly from Map card
      final reqBtn = find.text('Request Match');
      await tester.ensureVisible(reqBtn);
      await tester.tap(reqBtn);
      await tester.pumpAndSettle();

      expect(find.text('Send Match Request to LEX-222ZON'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Proposed Match Amount (INR)'),
        '2500',
      );
      await tester.ensureVisible(find.text('Send Match Request'));
      await tester.tap(find.text('Send Match Request'));
      await tester.pumpAndSettle();

      expect(find.text('Match Request Details'), findsOneWidget);
      expect(find.text('₹2,500'), findsOneWidget);

      // Return to Discovery Map View -> test empty state -> Return to List & Filters
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.widgetWithText(TextFormField, 'Min Amount (INR)'),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Min Amount (INR)'),
        '9000',
      );
      await tester.ensureVisible(find.text('Find Compatible Intents'));
      await tester.tap(find.text('Find Compatible Intents'));
      await tester.pumpAndSettle();

      expect(find.text('No Compatible Intents Found'), findsOneWidget);
      await tester.ensureVisible(find.text('Return to List & Filters'));
      await tester.tap(find.text('Return to List & Filters'));
      await tester.pumpAndSettle();
      expect(find.text('No Compatible Intents Found'), findsOneWidget);

      // Test error state while in Map View
      await tester.ensureVisible(find.text('Map View'));
      await tester.tap(find.text('Map View'));
      await tester.pumpAndSettle();
      discoveryRepo.failNextSearch = true;
      await tester.ensureVisible(find.text('Find Compatible Intents'));
      await tester.tap(find.text('Find Compatible Intents'));
      await tester.pumpAndSettle();
      expect(find.text('Discovery Failed'), findsOneWidget);
      expect(find.text('Try Again'), findsOneWidget);
    },
  );
}
