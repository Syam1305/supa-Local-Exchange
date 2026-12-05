import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../auth/domain/auth_state.dart';
import '../../auth/presentation/auth_provider.dart';
import '../../identity/domain/identity_state.dart';
import '../../identity/presentation/identity_provider.dart';
import '../data/intent_repository.dart';
import '../domain/intent_validator.dart';
import '../domain/intents_state.dart';
import '../domain/liquidity_intent.dart';

/// Manages the signed-in user's liquidity intents lifecycle.
///
/// Clears all user-specific state immediately upon sign-out or unprovisioned
/// identity, and guards against duplicate submissions.
class IntentsNotifier extends Notifier<IntentsState> {
  int _generation = 0;
  bool _disposed = false;

  @override
  IntentsState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
    });

    final authSnapshot = ref.watch(
      authProvider.select((s) => (s.status, s.session?.user.id)),
    );
    final identitySnapshot = ref.watch(
      identityProvider.select(
        (s) => (
          s.status,
          s.identity?.platformUserId,
          s.identity?.profileCompleted ?? false,
        ),
      ),
    );

    final isSignedInAndReady =
        authSnapshot.$1 == AppAuthStatus.authenticated &&
        authSnapshot.$2 != null &&
        identitySnapshot.$1 == IdentityProvisioningStatus.ready &&
        identitySnapshot.$2 != null &&
        identitySnapshot.$3;

    if (!isSignedInAndReady) {
      _generation++;
      return const IntentsState.initial();
    }

    final currentGeneration = ++_generation;
    Future<void>.microtask(() => _loadIntents(expectedGen: currentGeneration));

    return const IntentsState(
      isLoading: true,
      isSubmitting: false,
      intents: <LiquidityIntent>[],
      hasLoaded: false,
    );
  }

  Future<void> _loadIntents({required int expectedGen}) async {
    if (_disposed || _generation != expectedGen) return;
    final repo = ref.read(intentRepositoryProvider);
    try {
      final list = await repo.fetchMyIntents(includeHistory: true);
      if (_disposed || _generation != expectedGen) return;
      state = state.copyWith(
        isLoading: false,
        intents: list,
        clearError: true,
        hasLoaded: true,
      );
    } on AppException catch (err) {
      if (_disposed || _generation != expectedGen) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: err.message,
        hasLoaded: true,
      );
    } catch (err) {
      if (_disposed || _generation != expectedGen) return;
      AppLogger.error(
        'IntentsNotifier',
        'Unexpected load intents failure',
        err,
      );
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not load your intents right now.',
        hasLoaded: true,
      );
    }
  }

  Future<void> refresh() async {
    if (!_hasActiveProvisionedProfile()) return;
    final gen = ++_generation;
    state = state.copyWith(isLoading: true, clearError: true);
    await _loadIntents(expectedGen: gen);
  }

  Future<LiquidityIntent?> createIntent({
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
    if (state.isSubmitting) return null;
    state = state.copyWith(isSubmitting: true, clearError: true);

    try {
      final repo = ref.read(intentRepositoryProvider);
      final normalizedNotes = IntentValidator.normalizeSingleLine(notes ?? '');
      final created = await repo.createIntent(
        haveType: haveType,
        needType: needType,
        requestedAmountPaise: requestedAmountPaise,
        areaLabel: IntentValidator.normalizeSingleLine(areaLabel),
        approxLat: approxLat,
        approxLng: approxLng,
        discoveryRadiusMeters: discoveryRadiusMeters,
        availableUntil: availableUntil,
        notes: normalizedNotes.isEmpty ? null : normalizedNotes,
        idempotencyKey: idempotencyKey,
      );
      if (_disposed) return null;
      await _refreshAfterMutation(fallbackItem: created);
      return created;
    } on AppException catch (err) {
      if (_disposed) return null;
      state = state.copyWith(isSubmitting: false, errorMessage: err.message);
      return null;
    } catch (err) {
      if (_disposed) return null;
      AppLogger.error('IntentsNotifier', 'Unexpected create failure', err);
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Could not create intent right now.',
      );
      return null;
    }
  }

  Future<LiquidityIntent?> updateIntent({
    required String intentId,
    int? requestedAmountPaise,
    String? areaLabel,
    double? approxLat,
    double? approxLng,
    int? discoveryRadiusMeters,
    DateTime? availableUntil,
    String? notes,
    bool clearNotes = false,
  }) async {
    if (state.isSubmitting) return null;
    state = state.copyWith(isSubmitting: true, clearError: true);

    try {
      final repo = ref.read(intentRepositoryProvider);
      final normalizedArea = areaLabel == null
          ? null
          : IntentValidator.normalizeSingleLine(areaLabel);
      final normalizedNotes = notes == null
          ? null
          : IntentValidator.normalizeSingleLine(notes);

      final updated = await repo.updateIntent(
        intentId: intentId,
        requestedAmountPaise: requestedAmountPaise,
        areaLabel: normalizedArea,
        approxLat: approxLat,
        approxLng: approxLng,
        discoveryRadiusMeters: discoveryRadiusMeters,
        availableUntil: availableUntil,
        notes: (normalizedNotes != null && normalizedNotes.isNotEmpty)
            ? normalizedNotes
            : null,
        clearNotes:
            clearNotes || (normalizedNotes != null && normalizedNotes.isEmpty),
      );
      if (_disposed) return null;
      await _refreshAfterMutation(fallbackItem: updated);
      return updated;
    } on AppException catch (err) {
      if (_disposed) return null;
      state = state.copyWith(isSubmitting: false, errorMessage: err.message);
      return null;
    } catch (err) {
      if (_disposed) return null;
      AppLogger.error('IntentsNotifier', 'Unexpected update failure', err);
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Could not update intent right now.',
      );
      return null;
    }
  }

  Future<bool> togglePause({
    required String intentId,
    required bool pause,
  }) async {
    if (state.isSubmitting) return false;
    state = state.copyWith(isSubmitting: true, clearError: true);

    try {
      final repo = ref.read(intentRepositoryProvider);
      final updated = await repo.setIntentPaused(
        intentId: intentId,
        pause: pause,
      );
      if (_disposed) return false;
      await _refreshAfterMutation(fallbackItem: updated);
      return true;
    } on AppException catch (err) {
      if (_disposed) return false;
      state = state.copyWith(isSubmitting: false, errorMessage: err.message);
      return false;
    } catch (err) {
      if (_disposed) return false;
      AppLogger.error(
        'IntentsNotifier',
        'Unexpected pause toggle failure',
        err,
      );
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Could not change intent status right now.',
      );
      return false;
    }
  }

  Future<bool> cancelIntent({required String intentId, String? reason}) async {
    if (state.isSubmitting) return false;
    state = state.copyWith(isSubmitting: true, clearError: true);

    try {
      final repo = ref.read(intentRepositoryProvider);
      final normalizedReason = IntentValidator.normalizeSingleLine(
        reason ?? '',
      );
      final updated = await repo.cancelIntent(
        intentId: intentId,
        reason: normalizedReason.isEmpty ? null : normalizedReason,
      );
      if (_disposed) return false;
      await _refreshAfterMutation(fallbackItem: updated);
      return true;
    } on AppException catch (err) {
      if (_disposed) return false;
      state = state.copyWith(isSubmitting: false, errorMessage: err.message);
      return false;
    } catch (err) {
      if (_disposed) return false;
      AppLogger.error('IntentsNotifier', 'Unexpected cancel failure', err);
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Could not cancel intent right now.',
      );
      return false;
    }
  }

  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearError: true);
    }
  }

  Future<void> _refreshAfterMutation({
    required LiquidityIntent fallbackItem,
  }) async {
    final repo = ref.read(intentRepositoryProvider);
    try {
      final refreshed = await repo.fetchMyIntents(includeHistory: true);
      if (_disposed) return;
      state = state.copyWith(
        isSubmitting: false,
        isLoading: false,
        intents: refreshed,
        clearError: true,
        hasLoaded: true,
      );
    } catch (_) {
      if (_disposed) return;
      final existing = state.intents.toList();
      final idx = existing.indexWhere((item) => item.id == fallbackItem.id);
      if (idx >= 0) {
        existing[idx] = fallbackItem;
      } else {
        existing.insert(0, fallbackItem);
      }
      state = state.copyWith(
        isSubmitting: false,
        isLoading: false,
        intents: List.unmodifiable(existing),
        clearError: true,
        hasLoaded: true,
      );
    }
  }

  bool _hasActiveProvisionedProfile() {
    final auth = ref.read(authProvider);
    final identity = ref.read(identityProvider);
    return auth.status == AppAuthStatus.authenticated &&
        identity.status == IdentityProvisioningStatus.ready &&
        (identity.identity?.profileCompleted ?? false);
  }
}

final intentsProvider = NotifierProvider<IntentsNotifier, IntentsState>(
  IntentsNotifier.new,
);
