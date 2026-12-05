import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../core/widgets/lex_button.dart';
import '../../../intents/domain/liquidity_intent.dart';
import '../../../matching/domain/match_request.dart';
import '../../../matching/presentation/matches_provider.dart';
import '../../../matching/presentation/widgets/propose_match_sheet.dart';
import '../../domain/compatible_intent_match.dart';

/// Shared CTA bar that connects both Discovery List cards and Discovery Map
/// marker cards to the existing [ProposeMatchSheet] and match-request routes.
class DiscoveryCandidateActionBar extends ConsumerWidget {
  const DiscoveryCandidateActionBar({
    super.key,
    required this.candidate,
    required this.eligibleMyIntents,
    required this.selectedIntentId,
  });

  final CompatibleIntentCandidate candidate;
  final List<LiquidityIntent> eligibleMyIntents;
  final String? selectedIntentId;

  Future<void> _openProposeSheet(
    BuildContext context,
    List<LiquidityIntent> compatibleMyIntents,
  ) async {
    final created = await showModalBottomSheet<MatchRequestRecord>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ProposeMatchSheet(
        candidate: candidate,
        compatibleMyIntents: compatibleMyIntents,
        preselectedIntentId: selectedIntentId,
      ),
    );
    if (created != null && context.mounted) {
      context.push(RouteNames.matchDetailPathFor(created.id));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final matchesState = ref.watch(matchesProvider);
    final compatibleIntents = eligibleMyIntents
        .where((i) => i.haveType == candidate.needType)
        .toList(growable: false);
    final hasPending = compatibleIntents.any(
      (i) => matchesState.hasPendingForPair(i.id, candidate.intentId),
    );

    if (compatibleIntents.isEmpty) {
      return LexSecondaryButton(
        label: 'Create a Have ${candidate.needType.shortLabel} Intent to Match',
        icon: Icons.add_rounded,
        onPressed: () => context.push(RouteNames.intentCreatePath),
      );
    }

    if (hasPending) {
      return LexSecondaryButton(
        label: 'Pending Match Request Active',
        icon: Icons.hourglass_top_rounded,
        onPressed: () => context.go(RouteNames.matchesPath),
      );
    }

    return LexPrimaryButton(
      label: 'Request Match',
      icon: Icons.handshake_outlined,
      onPressed: () => _openProposeSheet(context, compatibleIntents),
    );
  }
}
