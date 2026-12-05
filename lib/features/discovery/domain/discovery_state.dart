import 'package:flutter/foundation.dart';

import '../../intents/domain/liquidity_intent.dart';
import '../../intents/domain/locality_presets.dart';
import 'compatible_intent_match.dart';

/// Read-only discovery search criteria.
@immutable
class DiscoveryFilter {
  const DiscoveryFilter({
    this.myIntentId,
    this.callerHaveType = LiquidityType.cash,
    required this.hub,
    this.radiusMeters = 5000,
    this.minAmountPaise,
    this.maxAmountPaise,
  });

  final String? myIntentId;
  final LiquidityType callerHaveType;
  final LocalityPreset hub;
  final int radiusMeters;
  final int? minAmountPaise;
  final int? maxAmountPaise;

  DiscoveryFilter copyWith({
    String? myIntentId,
    bool clearMyIntentId = false,
    LiquidityType? callerHaveType,
    LocalityPreset? hub,
    int? radiusMeters,
    int? minAmountPaise,
    bool clearMinAmount = false,
    int? maxAmountPaise,
    bool clearMaxAmount = false,
  }) {
    return DiscoveryFilter(
      myIntentId: clearMyIntentId ? null : (myIntentId ?? this.myIntentId),
      callerHaveType: callerHaveType ?? this.callerHaveType,
      hub: hub ?? this.hub,
      radiusMeters: radiusMeters ?? this.radiusMeters,
      minAmountPaise: clearMinAmount
          ? null
          : (minAmountPaise ?? this.minAmountPaise),
      maxAmountPaise: clearMaxAmount
          ? null
          : (maxAmountPaise ?? this.maxAmountPaise),
    );
  }
}

/// Immutable Riverpod state for paginated compatible intent discovery.
@immutable
class DiscoveryState {
  const DiscoveryState({
    required this.isLoading,
    required this.isLoadingMore,
    required this.items,
    required this.hasMore,
    required this.filter,
    required this.hasLoaded,
    this.nextCursor,
    this.errorMessage,
  });

  factory DiscoveryState.initial({LocalityPreset? defaultHub}) {
    return DiscoveryState(
      isLoading: false,
      isLoadingMore: false,
      items: const <CompatibleIntentCandidate>[],
      hasMore: false,
      filter: DiscoveryFilter(hub: defaultHub ?? LocalityPresets.hubs.first),
      hasLoaded: false,
    );
  }

  final bool isLoading;
  final bool isLoadingMore;
  final List<CompatibleIntentCandidate> items;
  final bool hasMore;
  final DiscoveryCursor? nextCursor;
  final DiscoveryFilter filter;
  final String? errorMessage;
  final bool hasLoaded;

  DiscoveryState copyWith({
    bool? isLoading,
    bool? isLoadingMore,
    List<CompatibleIntentCandidate>? items,
    bool? hasMore,
    DiscoveryCursor? nextCursor,
    bool clearCursor = false,
    DiscoveryFilter? filter,
    String? errorMessage,
    bool clearError = false,
    bool? hasLoaded,
  }) {
    return DiscoveryState(
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      items: items ?? this.items,
      hasMore: hasMore ?? this.hasMore,
      nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
      filter: filter ?? this.filter,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      hasLoaded: hasLoaded ?? this.hasLoaded,
    );
  }
}
