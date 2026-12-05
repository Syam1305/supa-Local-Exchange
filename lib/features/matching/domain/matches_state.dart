import 'package:flutter/foundation.dart';

import 'match_request.dart';

/// Immutable Riverpod state for the caller's match requests and allocations.
@immutable
class MatchesState {
  const MatchesState({
    required this.isLoading,
    required this.isSubmitting,
    required this.requests,
    required this.hasLoaded,
    this.errorMessage,
  });

  const MatchesState.initial()
    : this(
        isLoading: false,
        isSubmitting: false,
        requests: const <MatchRequestRecord>[],
        hasLoaded: false,
      );

  final bool isLoading;
  final bool isSubmitting;
  final List<MatchRequestRecord> requests;
  final String? errorMessage;
  final bool hasLoaded;

  List<MatchRequestRecord> get incomingPending =>
      requests.where((r) => r.canRespond).toList(growable: false);

  List<MatchRequestRecord> get outgoingPending =>
      requests.where((r) => r.canWithdraw).toList(growable: false);

  List<MatchRequestRecord> get allocationsAndHistory =>
      requests.where((r) => !r.isActionablePending).toList(growable: false);

  MatchRequestRecord? findById(String requestId) {
    for (final req in requests) {
      if (req.id == requestId) return req;
    }
    return null;
  }

  bool hasPendingForPair(String intentA, String intentB) {
    for (final req in requests) {
      if (!req.isActionablePending) continue;
      final sameOrder =
          req.requesterIntentId == intentA && req.targetIntentId == intentB;
      final reverseOrder =
          req.requesterIntentId == intentB && req.targetIntentId == intentA;
      if (sameOrder || reverseOrder) return true;
    }
    return false;
  }

  MatchesState copyWith({
    bool? isLoading,
    bool? isSubmitting,
    List<MatchRequestRecord>? requests,
    String? errorMessage,
    bool clearError = false,
    bool? hasLoaded,
  }) {
    return MatchesState(
      isLoading: isLoading ?? this.isLoading,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      requests: requests ?? this.requests,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      hasLoaded: hasLoaded ?? this.hasLoaded,
    );
  }
}
