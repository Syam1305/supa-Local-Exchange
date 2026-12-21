import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/auth/presentation/auth_provider.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/intents/domain/liquidity_intent.dart';
import 'package:local_exchange/features/intents/presentation/intents_provider.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';

class FakeIntentRepository implements IntentRepository {
  FakeIntentRepository({List<LiquidityIntent>? initialIntents})
    : _store = List<LiquidityIntent>.from(initialIntents ?? const []);

  final List<LiquidityIntent> _store;
  bool failFetch = false;
  bool failMutation = false;
  Object? forcedError;
  Duration artificialDelay = Duration.zero;
  int createCallCount = 0;
  final List<String?> capturedCreateIdempotencyKeys = <String?>[];
  final List<String?> capturedUpdateIdempotencyKeys = <String?>[];
  final List<String?> capturedPauseIdempotencyKeys = <String?>[];
  final List<String?> capturedCancelIdempotencyKeys = <String?>[];

  @override
  Future<List<LiquidityIntent>> fetchMyIntents({
    bool includeHistory = true,
  }) async {
    if (failFetch) {
      throw const NetworkException(
        'Could not reach intents backend.',
        code: 'network_error',
      );
    }
    return List<LiquidityIntent>.unmodifiable(_store);
  }

  @override
  Future<LiquidityIntent> createIntent({
    required LiquidityType haveType,
    required LiquidityType needType,
    required int requestedAmountPaise,
    required String areaLabel,
    required double approxLat,
    required double approxLng,
    required int discoveryRadiusMeters,
    required DateTime availableUntil,
    String? notes,
    String? idempotencyKey,
  }) async {
    createCallCount++;
    capturedCreateIdempotencyKeys.add(idempotencyKey);
    if (artificialDelay > Duration.zero) {
      await Future<void>.delayed(artificialDelay);
    }
    if (forcedError != null) {
      throw forcedError!;
    }
    if (failMutation) {
      throw const ValidationException(
        'Intent creation rejected by server.',
        code: 'invalid_amount',
      );
    }
    if (haveType == needType) {
      throw const ValidationException(
        'Choose opposite liquidity types.',
        code: 'invalid_liquidity_types',
      );
    }
    final now = DateTime.utc(2026, 11, 30, 12, 0);
    final created = LiquidityIntent(
      id: 'intent-${_store.length + 1}',
      haveType: haveType,
      needType: needType,
      requestedAmountPaise: requestedAmountPaise,
      reservedAmountPaise: 0,
      completedAmountPaise: 0,
      remainingAmountPaise: requestedAmountPaise,
      areaLabel: areaLabel,
      approxGeohash: 'tdr1y9',
      discoveryRadiusMeters: discoveryRadiusMeters,
      availableFrom: now,
      availableUntil: availableUntil,
      notes: notes,
      status: IntentStatus.active,
      version: 1,
      createdAt: now,
      updatedAt: now,
      statusHistory: [
        IntentStatusHistoryEntry(
          id: 'hist-create-${_store.length + 1}',
          newStatus: 'active',
          reason: 'Intent created by owner',
          snapshotRequestedPaise: requestedAmountPaise,
          snapshotReservedPaise: 0,
          snapshotCompletedPaise: 0,
          createdAt: now,
        ),
      ],
    );
    _store.insert(0, created);
    return created;
  }

  @override
  Future<LiquidityIntent> updateIntent({
    required String intentId,
    int? requestedAmountPaise,
    String? areaLabel,
    double? approxLat,
    double? approxLng,
    int? discoveryRadiusMeters,
    DateTime? availableUntil,
    String? notes,
    bool clearNotes = false,
    String? idempotencyKey,
  }) async {
    capturedUpdateIdempotencyKeys.add(idempotencyKey);
    if (forcedError != null) {
      throw forcedError!;
    }
    if (failMutation) {
      throw const ValidationException(
        'Update rejected.',
        code: 'invalid_transition',
      );
    }
    final idx = _store.indexWhere((i) => i.id == intentId);
    final current = _store[idx];
    if (current.status.isTerminal) {
      throw const ValidationException(
        'Terminal intent cannot be edited.',
        code: 'invalid_transition',
      );
    }
    final nextRequested = requestedAmountPaise ?? current.requestedAmountPaise;
    if (nextRequested < current.allocatedFloorPaise) {
      throw const ValidationException(
        'Amount below allocated capacity.',
        code: 'amount_below_allocated',
      );
    }
    final now = DateTime.utc(2026, 11, 30, 12, 10);
    final updated = LiquidityIntent(
      id: current.id,
      haveType: current.haveType,
      needType: current.needType,
      requestedAmountPaise: nextRequested,
      reservedAmountPaise: current.reservedAmountPaise,
      completedAmountPaise: current.completedAmountPaise,
      remainingAmountPaise:
          nextRequested -
          current.reservedAmountPaise -
          current.completedAmountPaise,
      areaLabel: areaLabel ?? current.areaLabel,
      approxGeohash: current.approxGeohash,
      discoveryRadiusMeters:
          discoveryRadiusMeters ?? current.discoveryRadiusMeters,
      availableFrom: current.availableFrom,
      availableUntil: availableUntil ?? current.availableUntil,
      notes: clearNotes ? null : (notes ?? current.notes),
      status: current.status,
      version: current.version + 1,
      createdAt: current.createdAt,
      updatedAt: now,
      statusHistory: [
        IntentStatusHistoryEntry(
          id: 'hist-upd-${current.version + 1}',
          previousStatus: current.status.dbValue,
          newStatus: current.status.dbValue,
          reason: 'Intent details updated by owner',
          snapshotRequestedPaise: nextRequested,
          snapshotReservedPaise: current.reservedAmountPaise,
          snapshotCompletedPaise: current.completedAmountPaise,
          createdAt: now,
        ),
        ...current.statusHistory,
      ],
    );
    _store[idx] = updated;
    return updated;
  }

  @override
  Future<LiquidityIntent> setIntentPaused({
    required String intentId,
    required bool pause,
    String? idempotencyKey,
  }) async {
    capturedPauseIdempotencyKeys.add(idempotencyKey);
    if (forcedError != null) {
      throw forcedError!;
    }
    final idx = _store.indexWhere((i) => i.id == intentId);
    final current = _store[idx];
    final nextStatus = pause ? IntentStatus.paused : IntentStatus.active;
    final now = DateTime.utc(2026, 11, 30, 12, 15);
    final updated = LiquidityIntent(
      id: current.id,
      haveType: current.haveType,
      needType: current.needType,
      requestedAmountPaise: current.requestedAmountPaise,
      reservedAmountPaise: current.reservedAmountPaise,
      completedAmountPaise: current.completedAmountPaise,
      remainingAmountPaise: current.remainingAmountPaise,
      areaLabel: current.areaLabel,
      approxGeohash: current.approxGeohash,
      discoveryRadiusMeters: current.discoveryRadiusMeters,
      availableFrom: current.availableFrom,
      availableUntil: current.availableUntil,
      notes: current.notes,
      status: nextStatus,
      version: current.version + 1,
      createdAt: current.createdAt,
      updatedAt: now,
      statusHistory: [
        IntentStatusHistoryEntry(
          id: 'hist-pause-${current.version + 1}',
          previousStatus: current.status.dbValue,
          newStatus: nextStatus.dbValue,
          reason: pause ? 'Paused by owner' : 'Resumed by owner',
          snapshotRequestedPaise: current.requestedAmountPaise,
          snapshotReservedPaise: current.reservedAmountPaise,
          snapshotCompletedPaise: current.completedAmountPaise,
          createdAt: now,
        ),
        ...current.statusHistory,
      ],
    );
    _store[idx] = updated;
    return updated;
  }

  @override
  Future<LiquidityIntent> cancelIntent({
    required String intentId,
    String? reason,
    String? idempotencyKey,
  }) async {
    capturedCancelIdempotencyKeys.add(idempotencyKey);
    if (forcedError != null) {
      throw forcedError!;
    }
    final idx = _store.indexWhere((i) => i.id == intentId);
    final current = _store[idx];
    if (current.reservedAmountPaise > 0) {
      throw const ValidationException(
        'Cannot cancel while funds reserved.',
        code: 'active_reservations',
      );
    }
    final now = DateTime.utc(2026, 11, 30, 12, 20);
    final updated = LiquidityIntent(
      id: current.id,
      haveType: current.haveType,
      needType: current.needType,
      requestedAmountPaise: current.requestedAmountPaise,
      reservedAmountPaise: current.reservedAmountPaise,
      completedAmountPaise: current.completedAmountPaise,
      remainingAmountPaise: current.remainingAmountPaise,
      areaLabel: current.areaLabel,
      approxGeohash: current.approxGeohash,
      discoveryRadiusMeters: current.discoveryRadiusMeters,
      availableFrom: current.availableFrom,
      availableUntil: current.availableUntil,
      notes: current.notes,
      status: IntentStatus.cancelled,
      version: current.version + 1,
      createdAt: current.createdAt,
      updatedAt: now,
      statusHistory: [
        IntentStatusHistoryEntry(
          id: 'hist-cancel-${current.version + 1}',
          previousStatus: current.status.dbValue,
          newStatus: 'cancelled',
          reason: (reason != null && reason.isNotEmpty) ? reason : 'Cancelled',
          snapshotRequestedPaise: current.requestedAmountPaise,
          snapshotReservedPaise: current.reservedAmountPaise,
          snapshotCompletedPaise: current.completedAmountPaise,
          createdAt: now,
        ),
        ...current.statusHistory,
      ],
    );
    _store[idx] = updated;
    return updated;
  }
}

void main() {
  test(
    'IntentsNotifier creates, edits, pauses, resumes, cancels, prevents duplicate submit, and clears on sign-out',
    () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
          displayName: 'Aarav',
          preferredCity: 'Bengaluru',
        ),
      );
      final intentRepo = FakeIntentRepository()
        ..artificialDelay = const Duration(milliseconds: 20);

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          identityRepositoryProvider.overrideWithValue(identityRepo),
          intentRepositoryProvider.overrideWithValue(intentRepo),
        ],
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      // Initialize identity + intents load
      container.read(intentsProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(intentsProvider).intents, isEmpty);

      // Duplicate submission prevention while in flight
      final until = DateTime.utc(2026, 12, 1, 12, 0);
      final future1 = container
          .read(intentsProvider.notifier)
          .createIntent(
            haveType: LiquidityType.cash,
            needType: LiquidityType.upi,
            requestedAmountPaise: 500000,
            areaLabel: 'Indiranagar, Bengaluru',
            approxLat: 12.98,
            approxLng: 77.64,
            discoveryRadiusMeters: 3000,
            availableUntil: until,
          );
      final future2 = container
          .read(intentsProvider.notifier)
          .createIntent(
            haveType: LiquidityType.cash,
            needType: LiquidityType.upi,
            requestedAmountPaise: 500000,
            areaLabel: 'Indiranagar, Bengaluru',
            approxLat: 12.98,
            approxLng: 77.64,
            discoveryRadiusMeters: 3000,
            availableUntil: until,
          );

      final created = await future1;
      final blockedDuplicate = await future2;

      expect(created, isNotNull);
      expect(blockedDuplicate, isNull);
      expect(intentRepo.createCallCount, 1);
      expect(container.read(intentsProvider).intents, hasLength(1));

      // Pause & resume
      final paused = await container
          .read(intentsProvider.notifier)
          .togglePause(intentId: created!.id, pause: true);
      expect(paused, isTrue);
      expect(
        container.read(intentsProvider).intents.first.status,
        IntentStatus.paused,
      );

      final resumed = await container
          .read(intentsProvider.notifier)
          .togglePause(intentId: created.id, pause: false);
      expect(resumed, isTrue);
      expect(
        container.read(intentsProvider).intents.first.status,
        IntentStatus.active,
      );

      // Edit
      final updated = await container
          .read(intentsProvider.notifier)
          .updateIntent(
            intentId: created.id,
            requestedAmountPaise: 700000,
            areaLabel: 'Koramangala, Bengaluru',
          );
      expect(updated?.requestedAmountPaise, 700000);

      // Cancel
      final cancelled = await container
          .read(intentsProvider.notifier)
          .cancelIntent(intentId: created.id, reason: 'Done elsewhere');
      expect(cancelled, isTrue);
      expect(
        container.read(intentsProvider).intents.first.status,
        IntentStatus.cancelled,
      );

      // Sign-out clears user-specific intent state
      await container.read(authProvider.notifier).signOut();
      expect(container.read(intentsProvider).intents, isEmpty);
      expect(container.read(intentsProvider).hasLoaded, isFalse);
    },
  );
}
