import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../auth/domain/auth_state.dart';
import '../../auth/presentation/auth_provider.dart';
import '../../identity/domain/identity_state.dart';
import '../../identity/presentation/identity_provider.dart';
import '../../intents/domain/locality_presets.dart';
import '../data/discovery_repository.dart';
import '../domain/compatible_intent_match.dart';
import '../domain/discovery_state.dart';

/// Coordinates paginated read-only discovery of complementary intents.
///
/// Clears all discovered candidates immediately on sign-out and ignores stale
/// async responses from superseded filter queries.
class DiscoveryNotifier extends Notifier<DiscoveryState> {
  int _generation = 0;
  bool _disposed = false;

  @override
  DiscoveryState build() {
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
          s.identity?.preferredCity,
        ),
      ),
    );

    final isReady =
        authSnapshot.$1 == AppAuthStatus.authenticated &&
        authSnapshot.$2 != null &&
        identitySnapshot.$1 == IdentityProvisioningStatus.ready &&
        identitySnapshot.$2 != null &&
        identitySnapshot.$3;

    _generation++;
    if (!isReady) {
      return DiscoveryState.initial();
    }

    return DiscoveryState.initial(
      defaultHub: LocalityPresets.defaultForCity(identitySnapshot.$4),
    );
  }

  /// Runs a fresh page-1 discovery query with [filter] (or current filter).
  Future<void> search({DiscoveryFilter? filter, int limit = 20}) async {
    final activeFilter = filter ?? state.filter;
    final gen = ++_generation;

    state = state.copyWith(
      filter: activeFilter,
      isLoading: true,
      isLoadingMore: false,
      clearError: true,
      clearCursor: true,
      items: const <CompatibleIntentCandidate>[],
      hasMore: false,
    );

    final repo = ref.read(discoveryRepositoryProvider);
    try {
      final page = await repo.discoverCompatibleIntents(
        filter: activeFilter,
        limit: limit,
      );
      if (_disposed || _generation != gen) return;
      state = state.copyWith(
        isLoading: false,
        items: page.items,
        hasMore: page.hasMore,
        nextCursor: page.nextCursor,
        clearCursor: page.nextCursor == null,
        clearError: true,
        hasLoaded: true,
      );
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: err.message,
        hasLoaded: true,
      );
    } catch (err) {
      if (_disposed || _generation != gen) return;
      AppLogger.error('DiscoveryNotifier', 'Unexpected search failure', err);
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not load compatible intents right now.',
        hasLoaded: true,
      );
    }
  }

  /// Fetches the next page using keyset cursor pagination and deduplicates rows.
  Future<void> loadMore({int limit = 20}) async {
    if (state.isLoading ||
        state.isLoadingMore ||
        !state.hasMore ||
        state.nextCursor == null) {
      return;
    }

    final gen = _generation;
    final cursor = state.nextCursor!;
    final filter = state.filter;

    state = state.copyWith(isLoadingMore: true, clearError: true);

    final repo = ref.read(discoveryRepositoryProvider);
    try {
      final page = await repo.discoverCompatibleIntents(
        filter: filter,
        limit: limit,
        cursor: cursor,
      );
      if (_disposed || _generation != gen) return;

      final existingIds = state.items.map((item) => item.intentId).toSet();
      final merged = <CompatibleIntentCandidate>[
        ...state.items,
        ...page.items.where((item) => !existingIds.contains(item.intentId)),
      ];

      state = state.copyWith(
        isLoadingMore: false,
        items: List.unmodifiable(merged),
        hasMore: page.hasMore,
        nextCursor: page.nextCursor,
        clearCursor: page.nextCursor == null,
        clearError: true,
        hasLoaded: true,
      );
    } on AppException catch (err) {
      if (_disposed || _generation != gen) return;
      state = state.copyWith(isLoadingMore: false, errorMessage: err.message);
    } catch (err) {
      if (_disposed || _generation != gen) return;
      AppLogger.error('DiscoveryNotifier', 'Unexpected pagination error', err);
      state = state.copyWith(
        isLoadingMore: false,
        errorMessage: 'Could not load additional compatible intents.',
      );
    }
  }

  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearError: true);
    }
  }
}

final discoveryProvider = NotifierProvider<DiscoveryNotifier, DiscoveryState>(
  DiscoveryNotifier.new,
);
