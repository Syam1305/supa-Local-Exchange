import 'package:flutter/foundation.dart';

import 'liquidity_intent.dart';

/// Immutable Riverpod state for the signed-in user's liquidity intents.
@immutable
class IntentsState {
  const IntentsState({
    required this.isLoading,
    required this.isSubmitting,
    required this.intents,
    this.errorMessage,
    this.hasLoaded = false,
  });

  const IntentsState.initial()
    : this(
        isLoading: false,
        isSubmitting: false,
        intents: const <LiquidityIntent>[],
        hasLoaded: false,
      );

  final bool isLoading;
  final bool isSubmitting;
  final List<LiquidityIntent> intents;
  final String? errorMessage;
  final bool hasLoaded;

  LiquidityIntent? findById(String intentId) {
    for (final intent in intents) {
      if (intent.id == intentId) {
        return intent;
      }
    }
    return null;
  }

  int get openCount => intents
      .where(
        (i) =>
            i.status == IntentStatus.active ||
            i.status == IntentStatus.partiallyAllocated,
      )
      .length;

  IntentsState copyWith({
    bool? isLoading,
    bool? isSubmitting,
    List<LiquidityIntent>? intents,
    String? errorMessage,
    bool clearError = false,
    bool? hasLoaded,
  }) {
    return IntentsState(
      isLoading: isLoading ?? this.isLoading,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      intents: intents ?? this.intents,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      hasLoaded: hasLoaded ?? this.hasLoaded,
    );
  }
}
