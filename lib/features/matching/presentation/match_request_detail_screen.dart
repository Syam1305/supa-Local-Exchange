import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_tokens.dart';
import '../../../core/money/paise_formatter.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../../core/widgets/non_custodial_banner.dart';
import '../../intents/presentation/widgets/intent_status_badge.dart';
import '../domain/match_request.dart';
import 'matches_provider.dart';
import 'widgets/match_status_badge.dart';

/// Displays full details, reserved allocation summary, actions, and event
/// history for a single match request owned/received by the current user.
class MatchRequestDetailScreen extends ConsumerWidget {
  const MatchRequestDetailScreen({super.key, required this.requestId});

  final String requestId;

  Future<void> _confirmAccept(
    BuildContext context,
    WidgetRef ref,
    MatchRequestRecord record,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Accept Match & Reserve Capacity?'),
        content: Text(
          'This atomically reserves ${PaiseFormatter.formatInr(record.proposedAmountPaise)} on both intents. Cash/UPI settlement stays strictly offline between peers.',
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

  Future<void> _confirmCancelAllocation(
    BuildContext context,
    WidgetRef ref,
    MatchAllocationSummary allocation,
  ) async {
    final reasonController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Cancel Reservation Hold?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Cancelling releases the ${PaiseFormatter.formatInr(allocation.allocatedAmountPaise)} in-app availability hold back to both intents and records a post-reservation cancellation.',
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: reasonController,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Cancellation reason (optional)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Keep Hold'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Confirm Cancel'),
          ),
        ],
      ),
    );
    final reason = reasonController.text;
    reasonController.dispose();

    if (confirmed == true && context.mounted) {
      await ref
          .read(matchesProvider.notifier)
          .cancelAllocation(allocationId: allocation.id, reason: reason);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(matchesProvider);
    final record = state.findById(requestId);
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final nowUtc = DateTime.now().toUtc();

    if (state.isLoading && record == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Match Request')),
        body: const LexLoadingIndicator(
          message: 'Loading match request details...',
        ),
      );
    }

    if (record == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Match Request')),
        body: LexEmptyState(
          icon: Icons.search_off_rounded,
          title: 'Request Not Found',
          description: 'This match request is not available for your account.',
          actionLabel: 'Back',
          onAction: () {
            if (context.canPop()) context.pop();
          },
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Match Request Details')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: AppSpacing.screenPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const NonCustodialBanner(compact: true),
              const SizedBox(height: AppSpacing.md),
              Card(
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
                              style: textTheme.titleLarge,
                            ),
                          ),
                          MatchStatusBadge(
                            status: record.status,
                            allocation: record.allocation,
                            isOverduePending: record.isOverduePendingAt(nowUtc),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        PaiseFormatter.formatInr(record.proposedAmountPaise),
                        style: textTheme.headlineMedium?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(record.mySwapSummary, style: textTheme.bodyMedium),
                      const Divider(height: AppSpacing.lg),
                      _InfoRow(
                        label: 'Role',
                        value: record.viewerRole == MatchViewerRole.requester
                            ? 'Sent by You'
                            : 'Received Request',
                      ),
                      _InfoRow(
                        label: 'Peer City',
                        value: record.counterpartyPreferredCity,
                      ),
                      _InfoRow(
                        label: 'Peer Area',
                        value: record.counterpartyArea,
                      ),
                      _InfoRow(
                        label: 'Peer Standing',
                        value:
                            '${record.counterpartyReliabilityTier.label} (${record.counterpartyCompletedExchanges} completed)',
                      ),
                      _InfoRow(
                        label: record.isExpiredOrOverdue
                            ? 'Expired At'
                            : 'Request Expires',
                        value: formatShortDateTime(record.expiresAt),
                      ),
                      _InfoRow(
                        label: 'Created',
                        value: formatShortDateTime(record.createdAt),
                      ),
                    ],
                  ),
                ),
              ),
              if (record.isExpiredOrOverdue) ...[
                const SizedBox(height: AppSpacing.md),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Text(
                      'This match request has expired and can no longer be accepted or withdrawn. No liquidity capacity was reserved.',
                      style: textTheme.bodyMedium,
                    ),
                  ),
                ),
              ],
              if (record.allocation != null) ...[
                const SizedBox(height: AppSpacing.md),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Availability Hold (Reservation)',
                          style: textTheme.titleMedium,
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        _InfoRow(
                          label: 'Status',
                          value: record.allocation!.statusDisplayLabel(nowUtc),
                        ),
                        _InfoRow(
                          label: 'Hold Amount',
                          value: PaiseFormatter.formatInr(
                            record.allocation!.allocatedAmountPaise,
                          ),
                        ),
                        _InfoRow(
                          label: 'Your Role',
                          value: record.allocation!.myRoleLabel,
                        ),
                        _InfoRow(
                          label: record.allocation!.isExpiredAt(nowUtc)
                              ? 'Hold Expired At'
                              : 'Hold Expires',
                          value: formatShortDateTime(
                            record.allocation!.reservationExpiresAt,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'A reservation is an in-app availability hold only — never an escrow or money transfer.',
                          style: textTheme.bodySmall,
                        ),
                        if (record.allocation!.canCancelAt(nowUtc)) ...[
                          const SizedBox(height: AppSpacing.md),
                          LexSecondaryButton(
                            label: 'Cancel & Release Reservation',
                            icon: Icons.cancel_outlined,
                            onPressed: state.isSubmitting
                                ? null
                                : () => _confirmCancelAllocation(
                                    context,
                                    ref,
                                    record.allocation!,
                                  ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              if (state.errorMessage != null) ...[
                const SizedBox(height: AppSpacing.md),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Text(
                    state.errorMessage!,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              if (record.canRespond) ...[
                LexPrimaryButton(
                  label: 'Accept Match Request',
                  icon: Icons.check_circle_outline_rounded,
                  isLoading: state.isSubmitting,
                  onPressed: () => _confirmAccept(context, ref, record),
                ),
                const SizedBox(height: AppSpacing.sm),
                LexSecondaryButton(
                  label: 'Decline Request',
                  icon: Icons.close_rounded,
                  onPressed: state.isSubmitting
                      ? null
                      : () => ref
                            .read(matchesProvider.notifier)
                            .respondToRequest(
                              matchRequestId: record.id,
                              action: MatchAction.decline,
                            ),
                ),
              ] else if (record.canWithdraw) ...[
                LexSecondaryButton(
                  label: 'Withdraw Request',
                  icon: Icons.undo_rounded,
                  onPressed: state.isSubmitting
                      ? null
                      : () => ref
                            .read(matchesProvider.notifier)
                            .respondToRequest(
                              matchRequestId: record.id,
                              action: MatchAction.withdraw,
                            ),
                ),
              ],
              if (record.events.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                Text('Audit Timeline', style: textTheme.titleMedium),
                const SizedBox(height: AppSpacing.xs),
                Card(
                  child: Column(
                    children: [
                      for (var i = 0; i < record.events.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.history_rounded, size: 20),
                          title: Text(record.events[i].eventType),
                          subtitle: Text(
                            '${record.events[i].actorIsMe ? "You" : record.counterpartyPublicId} • ${formatShortDateTime(record.events[i].createdAt)}',
                          ),
                        ),
                      ],
                    ],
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

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Text(value, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
