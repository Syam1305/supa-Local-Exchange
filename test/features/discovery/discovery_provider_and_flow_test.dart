import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/auth/presentation/auth_provider.dart';
import 'package:local_exchange/features/discovery/data/discovery_repository.dart';
import 'package:local_exchange/features/discovery/domain/compatible_intent_match.dart';
import 'package:local_exchange/features/discovery/domain/discovery_state.dart';
import 'package:local_exchange/features/discovery/domain/discovery_zone_cluster.dart';
import 'package:local_exchange/features/discovery/presentation/discovery_provider.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/intents/domain/liquidity_intent.dart';
import 'package:local_exchange/features/intents/domain/locality_presets.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';

class FakeDiscoveryRepository implements DiscoveryRepository {
  FakeDiscoveryRepository({List<CompatibleIntentCandidate>? seed})
    : _items = List<CompatibleIntentCandidate>.from(seed ?? const []);

  final List<CompatibleIntentCandidate> _items;
  bool failNextSearch = false;
  bool failLoadMore = false;
  int callCount = 0;
  DiscoveryFilter? lastFilter;

  static CompatibleIntentCandidate createCandidate({
    required String intentId,
    required String publicId,
    String displayName = 'Meera N',
    LiquidityType haveType = LiquidityType.upi,
    int availableAmountPaise = 500000,
    bool isPartial = false,
    String areaLabel = 'Indiranagar, Bengaluru',
    String approxGeohash = 'tdr1y9',
    double? approxZoneLat = 12.9721,
    double? approxZoneLng = 77.6349,
    String distanceBand = '< 1 km',
    DateTime? createdAt,
  }) {
    final now = createdAt ?? DateTime.utc(2026, 12, 2, 10, 0);
    return CompatibleIntentCandidate(
      intentId: intentId,
      counterpartyPublicId: publicId,
      counterpartyDisplayName: displayName,
      counterpartyPreferredCity: 'Bengaluru',
      counterpartyReliabilityTier: ReliabilityTier.established,
      counterpartyCompletedExchanges: 4,
      counterpartyVerificationStatus: BasicVerificationStatus.phoneVerified,
      haveType: haveType,
      needType: haveType.opposite,
      availableAmountPaise: availableAmountPaise,
      isPartial: isPartial,
      status: isPartial ? IntentStatus.partiallyAllocated : IntentStatus.active,
      areaLabel: areaLabel,
      approxGeohash: approxGeohash,
      approxZoneLat: approxZoneLat,
      approxZoneLng: approxZoneLng,
      distanceBand: distanceBand,
      availableUntil: now.add(const Duration(hours: 24)),
      createdAt: now,
    );
  }

  @override
  Future<DiscoveryPage> discoverCompatibleIntents({
    required DiscoveryFilter filter,
    int limit = 20,
    DiscoveryCursor? cursor,
  }) async {
    callCount++;
    lastFilter = filter;
    if (cursor == null && failNextSearch) {
      throw const NetworkException(
        'Could not reach discovery backend.',
        code: 'network_error',
      );
    }
    if (cursor != null && failLoadMore) {
      throw const NetworkException(
        'Failed to load next page.',
        code: 'network_error',
      );
    }

    final targetHave = filter.callerHaveType.opposite;
    final filtered = _items
        .where((item) {
          if (item.haveType != targetHave) return false;
          if (filter.minAmountPaise != null &&
              item.availableAmountPaise < filter.minAmountPaise!) {
            return false;
          }
          if (filter.maxAmountPaise != null &&
              item.availableAmountPaise > filter.maxAmountPaise!) {
            return false;
          }
          return true;
        })
        .toList(growable: false);

    final startIndex = cursor == null
        ? 0
        : (filtered.indexWhere((i) => i.intentId == cursor.id) + 1);
    final safeStart = startIndex < 0 ? 0 : startIndex;
    final slice = filtered.skip(safeStart).take(limit).toList(growable: false);
    final hasMore = safeStart + slice.length < filtered.length;
    final last = slice.isNotEmpty ? slice.last : null;

    return DiscoveryPage(
      items: slice,
      hasMore: hasMore,
      nextCursor: hasMore && last != null
          ? DiscoveryCursor(
              distanceBandRank: 1,
              createdAt: last.createdAt,
              id: last.intentId,
            )
          : null,
    );
  }
}

void main() {
  test('CompatibleIntentCandidate.fromJson parses safe projection cleanly', () {
    final page = DiscoveryPage.fromJson(<String, dynamic>{
      'items': [
        {
          'intent_id': 'cand-1',
          'counterparty_public_id': 'LEX-8P2M4K',
          'counterparty_display_name': 'Rohan',
          'counterparty_preferred_city': 'Bengaluru',
          'counterparty_reliability_tier': 'trusted',
          'counterparty_completed_exchanges': 9,
          'counterparty_verification_status': 'phone_verified',
          'have_type': 'upi',
          'need_type': 'cash',
          'available_amount_paise': 300000,
          'is_partial': true,
          'status': 'partially_allocated',
          'area_label': 'Indiranagar, Bengaluru',
          'approx_geohash': 'tdr1y9',
          'approx_zone_lat': 12.9721,
          'approx_zone_lng': 77.6349,
          'distance_band': '< 1 km',
          // Simulate stray keys to confirm model ignores unknown private fields
          'phone': '+919999999999',
          'approx_location': 'POINT(77.640812 12.978432)',
          'distance_band_rank': 1,
          'available_until': '2026-12-03T10:00:00.000Z',
          'created_at': '2026-12-02T10:00:00.000Z',
        },
      ],
      'has_more': true,
      'next_cursor': {
        'distance_band_rank': 1,
        'created_at': '2026-12-02T10:00:00.000Z',
        'id': 'cand-1',
      },
    });

    expect(page.items, hasLength(1));
    expect(page.items.first.counterpartyPublicId, 'LEX-8P2M4K');
    expect(page.items.first.isPartial, isTrue);
    expect(page.items.first.hasCoarseZoneCoordinates, isTrue);
    expect(page.items.first.approxZoneLat, 12.9721);
    expect(page.items.first.approxZoneLng, 77.6349);
    expect(page.hasMore, isTrue);
    expect(page.nextCursor?.id, 'cand-1');
  });

  test(
    'clusterDiscoveryCandidates groups shared geohash zones and skips missing coords',
    () {
      final zoneA1 = FakeDiscoveryRepository.createCandidate(
        intentId: 'a1',
        publicId: 'LEX-AAA111',
        approxGeohash: 'tdr1yd',
        approxZoneLat: 12.9776,
        approxZoneLng: 77.6349,
      );
      final zoneA2 = FakeDiscoveryRepository.createCandidate(
        intentId: 'a2',
        publicId: 'LEX-AAA222',
        approxGeohash: 'tdr1yd',
        approxZoneLat: 12.9776,
        approxZoneLng: 77.6349,
      );
      final zoneB = FakeDiscoveryRepository.createCandidate(
        intentId: 'b1',
        publicId: 'LEX-BBB111',
        areaLabel: 'Whitefield, Bengaluru',
        approxGeohash: 'tdr3b1',
        approxZoneLat: 12.9721,
        approxZoneLng: 77.7529,
        distanceBand: '10-25 km',
      );
      final noCoords = FakeDiscoveryRepository.createCandidate(
        intentId: 'c1',
        publicId: 'LEX-CCC111',
        approxZoneLat: null,
        approxZoneLng: null,
      );

      final clusters = clusterDiscoveryCandidates([
        zoneA1,
        zoneA2,
        zoneB,
        noCoords,
      ]);

      expect(clusters, hasLength(2));
      expect(clusters.first.isCluster, isTrue);
      expect(clusters.first.count, 2);
      expect(clusters.last.isCluster, isFalse);
      expect(clusters.last.primaryCandidate.intentId, 'b1');
    },
  );

  test(
    'LocalityPresets.closestHubFor maps owned area labels and Android manifests declare minimal foreground-only permissions',
    () {
      final hub = LocalityPresets.closestHubFor('Koramangala 4th Block');
      expect(hub.id, 'blr_koramangala');

      final mainManifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      final debugManifest = File(
        'android/app/src/debug/AndroidManifest.xml',
      ).readAsStringSync();
      final combined = '$mainManifest\n$debugManifest';

      expect(combined, contains('android.permission.INTERNET'));
      expect(combined, contains('android.permission.ACCESS_COARSE_LOCATION'));
      expect(combined, contains('android.permission.ACCESS_FINE_LOCATION'));
      expect(combined, contains('com.google.android.geo.API_KEY'));
      expect(combined, isNot(contains('ACCESS_BACKGROUND_LOCATION')));
      expect(combined, isNot(contains('READ_SMS')));
      expect(combined, isNot(contains('SEND_SMS')));
      expect(combined, isNot(contains('READ_CONTACTS')));
      expect(combined, isNot(contains('WRITE_EXTERNAL_STORAGE')));
      expect(combined, isNot(contains('MANAGE_EXTERNAL_STORAGE')));
    },
  );

  test(
    'DiscoveryNotifier searches, paginates without duplicates, handles errors, and clears on sign-out',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
          displayName: 'Aarav',
          preferredCity: 'Bengaluru',
        ),
      );
      final discoveryRepo = FakeDiscoveryRepository(
        seed: [
          FakeDiscoveryRepository.createCandidate(
            intentId: 'i-1',
            publicId: 'LEX-222AAA',
            availableAmountPaise: 500000,
          ),
          FakeDiscoveryRepository.createCandidate(
            intentId: 'i-2',
            publicId: 'LEX-333BBB',
            availableAmountPaise: 250000,
            isPartial: true,
          ),
          FakeDiscoveryRepository.createCandidate(
            intentId: 'i-3',
            publicId: 'LEX-444CCC',
            haveType: LiquidityType.cash,
            availableAmountPaise: 400000,
          ),
        ],
      );

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          discoveryRepositoryProvider.overrideWithValue(discoveryRepo),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      container.read(discoveryProvider);
      await Future<void>.delayed(Duration.zero);

      final defaultFilter = DiscoveryFilter(
        callerHaveType: LiquidityType.cash,
        hub: LocalityPresets.hubs.first,
        radiusMeters: 5000,
      );

      await container
          .read(discoveryProvider.notifier)
          .search(filter: defaultFilter, limit: 1);

      final page1State = container.read(discoveryProvider);
      expect(page1State.items.map((e) => e.intentId), ['i-1']);
      expect(page1State.hasMore, isTrue);
      expect(page1State.errorMessage, isNull);

      await container.read(discoveryProvider.notifier).loadMore(limit: 1);
      final page2State = container.read(discoveryProvider);
      expect(page2State.items.map((e) => e.intentId), ['i-1', 'i-2']);
      expect(page2State.hasMore, isFalse);

      // Error handling on failed search
      discoveryRepo.failNextSearch = true;
      await container
          .read(discoveryProvider.notifier)
          .search(filter: defaultFilter);
      expect(container.read(discoveryProvider).errorMessage, isNotNull);
      expect(container.read(discoveryProvider).items, isEmpty);

      // Recover and then sign out -> clears discovery state
      discoveryRepo.failNextSearch = false;
      await container
          .read(discoveryProvider.notifier)
          .search(filter: defaultFilter);
      expect(container.read(discoveryProvider).items, hasLength(2));

      await container.read(authProvider.notifier).signOut();
      expect(container.read(discoveryProvider).items, isEmpty);
      expect(container.read(discoveryProvider).hasLoaded, isFalse);
    },
  );
}
