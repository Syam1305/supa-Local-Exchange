import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/money/paise_formatter.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../../core/widgets/non_custodial_banner.dart';
import '../../intents/presentation/widgets/intent_status_badge.dart';
import '../domain/match_request.dart';
import 'matches_provider.dart';
import 'widgets/match_status_badge.dart';

/// Displays the signed-in user's incoming match requests, outgoing match
/// requests, and accepted reserved allocations / historical outcomes.
class MatchesHubScreen extends ConsumerWidget {
  const MatchesHubScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(matchesProvider);

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Match Requests'),
          actions: [
            IconButton(
              tooltip: 'Refresh Matches',
              onPressed: state.isLoading
                  ? null
                  : () => ref.read(matchesProvider.notifier).refresh(),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: 'Incoming (${state.incomingPending.length})'),
              Tab(text: 'Outgoing (${state.outgoingPending.length})'),
              Tab(text: 'Allocations (${state.allocationsAndHistory.length})'),
            ],
          ),
        ),
        body: SafeArea(
          child: state.isLoading && !state.hasLoaded
              ? const LexLoadingIndicator(
                  message: 'Loading your match requests...',
                )
              : state.errorMessage != null && state.requests.isEmpty
              ? LexErrorState(
                  title: 'Could Not Load Matches',
                  message: state.errorMessage!,
                  onRetry: () => ref.read(matchesProvider.notifier).refresh(),
                )
              : Column(
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(
                        AppSpacing.md,
                        AppSpacing.md,
                        AppSpacing.md,
                        0,
                      ),
                      child: NonCustodialBanner(compact: true),
                    ),
                    if (state.errorMessage != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.md,
                          AppSpacing.sm,
                          AppSpacing.md,
                          0,
                        ),
                        child: Text(
                          state.errorMessage!,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.error,
                              ),
                        ),
                      ),
                    Expanded(
                      child: TabBarView(
                        children: [
                          _RequestListTab(
                            items: state.incomingPending,
                            emptyTitle: 'No Incoming Requests',
                            emptyDescription:
                                'Peers who want to match with your active Cash or UPI intents will appear here.',
                            actionLabel: 'Discover Peers',
                            onEmptyAction: () =>
                                context.push(RouteNames.discoverPath),
                          ),
                          _RequestListTab(
                            items: state.outgoingPending,
                            emptyTitle: 'No Outgoing Requests',
                            emptyDescription:
                                'Use Discover Compatible Intents to send a match request for full or partial liquidity.',
                            actionLabel: 'Discover Compatible Intents',
                            onEmptyAction: () =>
                                context.push(RouteNames.discoverPath),
                          ),
                          _RequestListTab(
                            items: state.allocationsAndHistory,
                            emptyTitle: 'No Allocations Yet',
                            emptyDescription:
                                'Accepted matches reserve capacity atomically on both intents and appear here.',
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _RequestListTab extends ConsumerWidget {
  const _RequestListTab({
    required this.items,
    required this.emptyTitle,
    required this.emptyDescription,
    this.actionLabel,
    this.onEmptyAction,
  });

  final List<MatchRequestRecord> items;
  final String emptyTitle;
  final String emptyDescription;
  final String? actionLabel;
  final VoidCallback? onEmptyAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (items.isEmpty) {
      return LexEmptyState(
        icon: Icons.handshake_outlined,
        title: emptyTitle,
        description: emptyDescription,
        actionLabel: actionLabel,
        onAction: onEmptyAction,
      );
    }

    return RefreshIndicator(
      onRefresh: () => ref.read(matchesProvider.notifier).refresh(),
      child: ListView.separated(
        padding: AppSpacing.screenPadding,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
        itemBuilder: (context, index) {
          final item = items[index];
          return _MatchRequestCard(
            record: item,
            onTap: () => context.push(RouteNames.matchDetailPathFor(item.id)),
          );
        },
      ),
    );
  }
}

class _MatchRequestCard extends ConsumerWidget {
  const _MatchRequestCard({required this.record, required this.onTap});

  final MatchRequestRecord record;
  final VoidCallback onTap;

  Future<void> _confirmAccept(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Accept Match & Reserve Capacity?'),
        content: Text(
          'Accepting reserves ${PaiseFormatter.formatInr(record.proposedAmountPaise)} on both your intent and ${record.counterpartyPublicId}. No money moves in the app.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Confirm Accept'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await ref
          .read(matchesProvider.notifier)
          .respondToRequest(
            matchRequestId: record.id,
            action: MatchAction.accept,
          );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isSubmitting = ref.watch(matchesProvider).isSubmitting;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${record.counterpartyDisplayName} (${record.counterpartyPublicId})',
                      style: textTheme.titleMedium,
                    ),
                  ),
                  MatchStatusBadge(
                    status: record.status,
                    allocation: record.allocation,
                    isOverduePending: record.isOverduePendingAt(
                      DateTime.now().toUtc(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(record.mySwapSummary, style: textTheme.bodyMedium),
              const SizedBox(height: AppSpacing.xs),
              Text(
                PaiseFormatter.formatInr(record.proposedAmountPaise),
                style: textTheme.headlineSmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '${record.counterpartyArea} • ${record.counterpartyReliabilityTier.label} (${record.counterpartyCompletedExchanges} completed)',
                style: textTheme.bodySmall,
              ),
              if (record.isCounterpartyBlockedByMe) ...[
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  'Blocked by you',
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (record.isActionablePending) ...[
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  'Request expires ${formatShortDateTime(record.expiresAt)}',
                  style: textTheme.bodySmall,
                ),
              ] else if (record.isExpiredOrOverdue) ...[
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  'Request expired — no liquidity was reserved.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (record.allocation != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Builder(
                  builder: (context) {
                    final nowUtc = DateTime.now().toUtc();
                    final alloc = record.allocation!;
                    final isExpiredHold = alloc.isExpiredAt(nowUtc);
                    final isCancelledHold = alloc.isCancelled;
                    final isCompleted = alloc.isCompleted;
                    final String summaryText;
                    final Color textColor;

                    if (isExpiredHold) {
                      summaryText =
                          'Match expired — reserved capacity released';
                      textColor = colorScheme.onSurfaceVariant;
                    } else if (isCancelledHold) {
                      summaryText =
                          '${alloc.statusDisplayLabel(nowUtc)} — capacity released';
                      textColor = colorScheme.onSurfaceVariant;
                    } else if (isCompleted) {
                      summaryText = alloc.completedAt != null
                          ? 'Exchange completed • ${formatShortDateTime(alloc.completedAt!)}'
                          : 'Exchange completed';
                      textColor = AppColors.deepPlum;
                    } else if (alloc.isInProgress) {
                      summaryText = alloc.viewerHasConfirmed
                          ? 'Exchange in progress • Waiting for peer confirmation'
                          : 'Exchange in progress • Your confirmation needed';
                      textColor = AppColors.aubergine;
                    } else if (alloc.status == 'meeting_confirmed') {
                      final meetAt = alloc.exchangeSession?.scheduledMeetAt;
                      summaryText = meetAt != null
                          ? 'Meeting confirmed • ${formatShortDateTime(meetAt)}'
                          : 'Meeting confirmed (${alloc.myRoleLabel})';
                      textColor = colorScheme.primary;
                    } else if (alloc.status == 'meeting_proposed') {
                      summaryText =
                          'Meeting proposal pending • Hold expires ${formatShortDateTime(alloc.reservationExpiresAt)}';
                      textColor = colorScheme.primary;
                    } else {
                      summaryText =
                          'Match reserved (${alloc.myRoleLabel}) • Expires ${formatShortDateTime(alloc.reservationExpiresAt)}';
                      textColor = colorScheme.primary;
                    }

                    return Text(
                      summaryText,
                      style: textTheme.bodySmall?.copyWith(
                        color: textColor,
                        fontWeight: FontWeight.w600,
                      ),
                    );
                  },
                ),
              ],
              if (record.canRespond) ...[
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    if (!record.isCounterpartyBlockedByMe) ...[
                      Expanded(
                        child: LexPrimaryButton(
                          label: 'Accept',
                          isLoading: isSubmitting,
                          onPressed: () => _confirmAccept(context, ref),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                    ],
                    Expanded(
                      child: LexSecondaryButton(
                        label: 'Decline',
                        onPressed: isSubmitting
                            ? null
                            : () => ref
                                  .read(matchesProvider.notifier)
                                  .respondToRequest(
                                    matchRequestId: record.id,
                                    action: MatchAction.decline,
                                  ),
                      ),
                    ),
                  ],
                ),
              ] else if (record.canWithdraw) ...[
                const SizedBox(height: AppSpacing.md),
                LexSecondaryButton(
                  label: 'Withdraw Request',
                  onPressed: isSubmitting
                      ? null
                      : () => ref
                            .read(matchesProvider.notifier)
                            .respondToRequest(
                              matchRequestId: record.id,
                              action: MatchAction.withdraw,
                            ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
