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
import '../../trust/presentation/trust_provider.dart';
import '../../trust/presentation/widgets/block_counterparty_dialog.dart';
import '../../trust/presentation/widgets/submit_report_sheet.dart';
import '../domain/location_proposal.dart';
import '../domain/match_request.dart';
import 'matches_provider.dart';
import 'widgets/match_status_badge.dart';
import 'widgets/open_dispute_sheet.dart';
import 'widgets/propose_meeting_sheet.dart';

/// Displays full details, exchange session coordination, meeting proposals,
/// dual-confirmation completion, cancellation, and audit events for a match
/// request owned or received by the current user.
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
    final isLateCancel = allocation.status == 'meeting_confirmed';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Cancel Reservation Hold?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isLateCancel
                  ? 'A public meeting was already confirmed. Cancelling now releases the ${PaiseFormatter.formatInr(allocation.allocatedAmountPaise)} availability hold back to both intents and records a late cancellation.'
                  : 'Cancelling releases the ${PaiseFormatter.formatInr(allocation.allocatedAmountPaise)} in-app availability hold back to both intents.',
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

  Future<void> _openProposeMeetingSheet(
    BuildContext context,
    MatchRequestRecord record,
    MatchAllocationSummary allocation,
  ) async {
    await showModalBottomSheet<MatchRequestRecord>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) =>
          ProposeMeetingSheet(record: record, allocation: allocation),
    );
  }

  Future<void> _openDisputeSheet(
    BuildContext context,
    MatchRequestRecord record,
    MatchAllocationSummary allocation,
  ) async {
    await showModalBottomSheet<MatchRequestRecord>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) =>
          OpenDisputeSheet(record: record, allocation: allocation),
    );
  }

  Future<void> _confirmProposalAction(
    BuildContext context,
    WidgetRef ref,
    LocationProposal proposal,
    MeetingProposalAction action,
  ) async {
    final title = switch (action) {
      MeetingProposalAction.approve => 'Approve Meeting Location?',
      MeetingProposalAction.reject => 'Reject Meeting Proposal?',
      MeetingProposalAction.withdraw => 'Withdraw Your Proposal?',
    };
    final body = switch (action) {
      MeetingProposalAction.approve =>
        'Confirm ${proposal.placeName} at ${formatShortDateTime(proposal.proposedMeetAt)} as your agreed public meeting point?',
      MeetingProposalAction.reject =>
        'Reject ${proposal.placeName} so either peer can propose another public venue?',
      MeetingProposalAction.withdraw =>
        'Withdraw your proposal for ${proposal.placeName}? Either peer can propose again while the hold is active.',
    };
    final confirmLabel = switch (action) {
      MeetingProposalAction.approve => 'Confirm Approve',
      MeetingProposalAction.reject => 'Confirm Reject',
      MeetingProposalAction.withdraw => 'Withdraw Proposal',
    };

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await ref
          .read(matchesProvider.notifier)
          .respondToMeetingProposal(proposalId: proposal.id, action: action);
    }
  }

  Future<void> _confirmCompletion(
    BuildContext context,
    WidgetRef ref,
    MatchRequestRecord record,
    MatchAllocationSummary allocation,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Confirm Offline Exchange Completed?'),
        content: Text(
          'Confirm only after you and ${record.counterpartyPublicId} have completed the ${PaiseFormatter.formatInr(allocation.allocatedAmountPaise)} offline Cash/UPI exchange. Both peers must independently confirm before the exchange is marked complete.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Not Yet'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Confirm Completed'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await ref
          .read(matchesProvider.notifier)
          .confirmExchangeCompletion(allocationId: allocation.id);
    }
  }

  Future<void> _handleBlockToggle(
    BuildContext context,
    WidgetRef ref,
    MatchRequestRecord record,
  ) async {
    if (record.isCounterpartyBlockedByMe) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          title: const Text('Unblock User?'),
          content: Text(
            'Unblock ${record.counterpartyDisplayName} (${record.counterpartyPublicId}) to allow matching and messaging again?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: const Text('Unblock'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      final res = await ref
          .read(blockedUsersProvider.notifier)
          .unblockCounterparty(
            counterpartyPublicId: record.counterpartyPublicId,
          );
      if (!context.mounted) return;
      final msg = res != null
          ? 'Unblocked ${record.counterpartyPublicId}.'
          : (ref.read(blockedUsersProvider).actionErrorMessage ??
                'Could not unblock user right now.');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      return;
    }

    final blocked = await showBlockCounterpartyDialog(
      context: context,
      counterpartyPublicId: record.counterpartyPublicId,
      counterpartyDisplayName: record.counterpartyDisplayName,
    );
    if (blocked != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Blocked ${blocked.blockedPublicId}.')),
      );
    }
  }

  Future<void> _openReportSheet(
    BuildContext context,
    MatchRequestRecord record,
    MatchAllocationSummary allocation,
  ) async {
    await showSubmitReportSheet(
      context: context,
      reportedPublicId: record.counterpartyPublicId,
      counterpartyDisplayName: record.counterpartyDisplayName,
      allocationId: allocation.id,
      conversationId: allocation.conversation?.id,
    );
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

    final allocation = record.allocation;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Match Request Details'),
        actions: [
          IconButton(
            tooltip: 'Refresh Exchange Status',
            onPressed: state.isLoading || state.isSubmitting
                ? null
                : () => ref.read(matchesProvider.notifier).refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          PopupMenuButton<String>(
            tooltip: 'Safety Options',
            onSelected: (value) {
              if (value == 'toggle_block') {
                _handleBlockToggle(context, ref, record);
              } else if (value == 'report' && allocation != null) {
                _openReportSheet(context, record, allocation);
              }
            },
            itemBuilder: (ctx) => [
              PopupMenuItem<String>(
                value: 'toggle_block',
                child: Row(
                  children: [
                    Icon(
                      record.isCounterpartyBlockedByMe
                          ? Icons.lock_open_rounded
                          : Icons.block_outlined,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      record.isCounterpartyBlockedByMe
                          ? 'Unblock User'
                          : 'Block User',
                    ),
                  ],
                ),
              ),
              if (allocation != null)
                const PopupMenuItem<String>(
                  value: 'report',
                  child: Row(
                    children: [
                      Icon(Icons.flag_outlined),
                      SizedBox(width: AppSpacing.sm),
                      Text('Report User'),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => ref.read(matchesProvider.notifier).refresh(),
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: AppSpacing.screenPadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const NonCustodialBanner(compact: true),
                if (record.isCounterpartyBlockedByMe) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'You blocked this user. Accepting matches, proposing meeting venues, and confirming completion are disabled while blocked. You can still decline, withdraw, cancel, or open a dispute.',
                          style: textTheme.bodySmall,
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        TextButton(
                          onPressed: () =>
                              _handleBlockToggle(context, ref, record),
                          child: const Text('Unblock User'),
                        ),
                      ],
                    ),
                  ),
                ],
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
                              allocation: allocation,
                              isOverduePending: record.isOverduePendingAt(
                                nowUtc,
                              ),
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
                if (allocation != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  _LifecycleProgressCard(
                    allocation: allocation,
                    nowUtc: nowUtc,
                  ),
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
                            value: allocation.statusDisplayLabel(nowUtc),
                          ),
                          _InfoRow(
                            label: 'Hold Amount',
                            value: PaiseFormatter.formatInr(
                              allocation.allocatedAmountPaise,
                            ),
                          ),
                          _InfoRow(
                            label: 'Your Role',
                            value: allocation.myRoleLabel,
                          ),
                          if (allocation.effectiveMeetupExpiryDeadline !=
                                  null &&
                              !allocation.isTerminal)
                            _InfoRow(
                              label: allocation.isExpiredAt(nowUtc)
                                  ? 'Window Expired At'
                                  : 'Grace Window Ends',
                              value: formatShortDateTime(
                                allocation.effectiveMeetupExpiryDeadline!,
                              ),
                            )
                          else if (!allocation.isCompleted &&
                              !allocation.isCancelled)
                            _InfoRow(
                              label: allocation.isExpiredAt(nowUtc)
                                  ? 'Hold Expired At'
                                  : 'Hold Expires',
                              value: formatShortDateTime(
                                allocation.reservationExpiresAt,
                              ),
                            ),
                          if (allocation.completedAt != null)
                            _InfoRow(
                              label: 'Completed At',
                              value: formatShortDateTime(
                                allocation.completedAt!,
                              ),
                            ),
                          if (allocation.cancelledAt != null)
                            _InfoRow(
                              label: 'Cancelled At',
                              value: formatShortDateTime(
                                allocation.cancelledAt!,
                              ),
                            ),
                          if (allocation.cancellationReason != null &&
                              allocation.cancellationReason!.trim().isNotEmpty)
                            _InfoRow(
                              label: 'Reason',
                              value: allocation.cancellationReason!,
                            ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            'A reservation is an in-app availability hold only — never an escrow or money transfer.',
                            style: textTheme.bodySmall,
                          ),
                          if (allocation.canCancelAt(nowUtc)) ...[
                            const SizedBox(height: AppSpacing.md),
                            LexSecondaryButton(
                              label: 'Cancel & Release Reservation',
                              icon: Icons.cancel_outlined,
                              onPressed: state.isSubmitting
                                  ? null
                                  : () => _confirmCancelAllocation(
                                      context,
                                      ref,
                                      allocation,
                                    ),
                            ),
                          ],
                          const SizedBox(height: AppSpacing.sm),
                          LexSecondaryButton(
                            label:
                                (allocation.conversation?.unreadCount ?? 0) > 0
                                ? 'Open Exchange Chat (${allocation.conversation!.unreadCount} unread)'
                                : 'Open Exchange Chat',
                            icon: Icons.chat_bubble_outline_rounded,
                            onPressed: () => context.push(
                              RouteNames.exchangeChatPathFor(record.id),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  _ExchangeSessionSection(
                    record: record,
                    allocation: allocation,
                    nowUtc: nowUtc,
                    isSubmitting: state.isSubmitting,
                    isBlockedByMe: record.isCounterpartyBlockedByMe,
                    onProposeMeeting: () =>
                        _openProposeMeetingSheet(context, record, allocation),
                    onRespondProposal: (proposal, action) =>
                        _confirmProposalAction(context, ref, proposal, action),
                  ),
                  if (!allocation.isExpiredAt(nowUtc) &&
                      !allocation.isCancelled &&
                      (allocation.status == 'meeting_confirmed' ||
                          allocation.isInProgress ||
                          allocation.isDisputed ||
                          allocation.isCompleted)) ...[
                    const SizedBox(height: AppSpacing.md),
                    _DualConfirmationSection(
                      record: record,
                      allocation: allocation,
                      nowUtc: nowUtc,
                      isSubmitting: state.isSubmitting,
                      isBlockedByMe: record.isCounterpartyBlockedByMe,
                      onConfirmCompletion: () =>
                          _confirmCompletion(context, ref, record, allocation),
                    ),
                  ],
                  if (allocation.dispute != null ||
                      allocation.isDisputed ||
                      allocation.canOpenDisputeAt(nowUtc)) ...[
                    const SizedBox(height: AppSpacing.md),
                    _ExchangeDisputeSection(
                      record: record,
                      allocation: allocation,
                      nowUtc: nowUtc,
                      isSubmitting: state.isSubmitting,
                      onOpenDispute: () =>
                          _openDisputeSheet(context, record, allocation),
                    ),
                  ],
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
                  if (!record.isCounterpartyBlockedByMe) ...[
                    LexPrimaryButton(
                      label: 'Accept Match Request',
                      icon: Icons.check_circle_outline_rounded,
                      isLoading: state.isSubmitting,
                      onPressed: () => _confirmAccept(context, ref, record),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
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
                            leading: const Icon(
                              Icons.history_rounded,
                              size: 20,
                            ),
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
      ),
    );
  }
}

class _LifecycleProgressCard extends StatelessWidget {
  const _LifecycleProgressCard({
    required this.allocation,
    required this.nowUtc,
  });

  final MatchAllocationSummary allocation;
  final DateTime nowUtc;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final isExpired = allocation.isExpiredAt(nowUtc);
    final isCancelled = allocation.isCancelled;
    final isDisputed = allocation.isDisputed;

    final int currentStep;
    if (allocation.isCompleted) {
      currentStep = 4;
    } else if (allocation.isInProgress) {
      currentStep = 3;
    } else if (allocation.status == 'meeting_confirmed' && !isExpired) {
      currentStep = 2;
    } else {
      currentStep = 1;
    }

    const stepLabels = [
      'Reserved',
      'Meetup Agreed',
      'Dual Confirm',
      'Completed',
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Exchange Stage', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.sm),
            if (isExpired || isCancelled || isDisputed)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: isExpired
                      ? colorScheme.surfaceContainerHighest
                      : colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  isExpired
                      ? 'Match Expired — Capacity released on the server.'
                      : allocation.statusDisplayLabel(nowUtc),
                  style: textTheme.bodyMedium?.copyWith(
                    color: isExpired
                        ? colorScheme.onSurfaceVariant
                        : colorScheme.onErrorContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            else
              Row(
                children: [
                  for (var i = 0; i < stepLabels.length; i++) ...[
                    Expanded(
                      child: Column(
                        children: [
                          Container(
                            height: 6,
                            decoration: BoxDecoration(
                              color: (i + 1) <= currentStep
                                  ? ((i + 1) == 4
                                        ? AppColors.deepPlum
                                        : AppColors.turmericYellow)
                                  : colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill,
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xxs),
                          Text(
                            stepLabels[i],
                            textAlign: TextAlign.center,
                            style: textTheme.labelSmall?.copyWith(
                              fontWeight: (i + 1) == currentStep
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (i < stepLabels.length - 1)
                      const SizedBox(width: AppSpacing.xxs),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _ExchangeSessionSection extends StatelessWidget {
  const _ExchangeSessionSection({
    required this.record,
    required this.allocation,
    required this.nowUtc,
    required this.isSubmitting,
    required this.isBlockedByMe,
    required this.onProposeMeeting,
    required this.onRespondProposal,
  });

  final MatchRequestRecord record;
  final MatchAllocationSummary allocation;
  final DateTime nowUtc;
  final bool isSubmitting;
  final bool isBlockedByMe;
  final VoidCallback onProposeMeeting;
  final void Function(LocationProposal proposal, MeetingProposalAction action)
  onRespondProposal;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final session = allocation.exchangeSession;
    final isExpired = allocation.isExpiredAt(nowUtc);
    final isCancelled = allocation.isCancelled;
    final pendingProposal = allocation.pendingProposal;
    final agreedProposal = allocation.agreedProposal;
    final historicalProposals = allocation.locationProposals
        .where((p) => p.id != pendingProposal?.id && p.id != agreedProposal?.id)
        .toList(growable: false);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Meeting Coordination', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            if (session == null)
              Text(
                'Exchange session details are not attached yet (legacy or syncing record). Tap refresh above to check latest status.',
                style: textTheme.bodySmall,
              )
            else ...[
              _InfoRow(label: 'Session Status', value: session.status.label),
              if (session.scheduledMeetAt != null)
                _InfoRow(
                  label: 'Scheduled Time',
                  value: formatShortDateTime(session.scheduledMeetAt!),
                ),
            ],
            if (isExpired) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                'This match has expired. Meeting coordination actions are closed.',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ] else if (isCancelled) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                'This reservation was cancelled. Meeting details are closed.',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ] else ...[
              if (allocation.isConversationReadOnly) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  allocation.isDisputed
                      ? 'Coordination chat is locked in read-only mode while this dispute is under review.'
                      : 'Coordination chat is closed in read-only mode.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (agreedProposal != null &&
                  (allocation.status == 'meeting_confirmed' ||
                      allocation.isInProgress ||
                      allocation.isDisputed ||
                      allocation.isCompleted)) ...[
                const SizedBox(height: AppSpacing.sm),
                _ProposalSummaryTile(
                  proposal: agreedProposal,
                  counterpartyPublicId: record.counterpartyPublicId,
                  highlight: true,
                ),
              ] else if (pendingProposal != null) ...[
                const SizedBox(height: AppSpacing.sm),
                _ProposalSummaryTile(
                  proposal: pendingProposal,
                  counterpartyPublicId: record.counterpartyPublicId,
                  highlight: false,
                ),
                const SizedBox(height: AppSpacing.sm),
                if (pendingProposal.canRespondAsReceiver) ...[
                  if (!isBlockedByMe)
                    Row(
                      children: [
                        Expanded(
                          child: LexPrimaryButton(
                            label: 'Approve Venue',
                            icon: Icons.check_rounded,
                            isLoading: isSubmitting,
                            onPressed: () => onRespondProposal(
                              pendingProposal,
                              MeetingProposalAction.approve,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: LexSecondaryButton(
                            label: 'Reject',
                            icon: Icons.close_rounded,
                            onPressed: isSubmitting
                                ? null
                                : () => onRespondProposal(
                                    pendingProposal,
                                    MeetingProposalAction.reject,
                                  ),
                          ),
                        ),
                      ],
                    ),
                ] else if (pendingProposal.canWithdrawAsProposer) ...[
                  Text(
                    'Waiting for ${record.counterpartyPublicId} to approve or reject this venue.',
                    style: textTheme.bodySmall,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  LexSecondaryButton(
                    label: 'Withdraw Proposal',
                    icon: Icons.undo_rounded,
                    onPressed: isSubmitting
                        ? null
                        : () => onRespondProposal(
                            pendingProposal,
                            MeetingProposalAction.withdraw,
                          ),
                  ),
                ],
              ] else if (allocation.canProposeMeetingAt(nowUtc) &&
                  !isBlockedByMe) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'No public venue has been proposed yet. Propose a safe, well-lit public landmark.',
                  style: textTheme.bodySmall,
                ),
                const SizedBox(height: AppSpacing.md),
                LexPrimaryButton(
                  label: 'Propose Public Meeting Point',
                  icon: Icons.add_location_alt_outlined,
                  isLoading: isSubmitting,
                  onPressed: onProposeMeeting,
                ),
              ],
            ],
            if (historicalProposals.isNotEmpty) ...[
              const Divider(height: AppSpacing.lg),
              Text('Previous Proposals', style: textTheme.labelLarge),
              const SizedBox(height: AppSpacing.xs),
              for (final oldProposal in historicalProposals)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          oldProposal.isRedacted
                              ? '${oldProposal.placeName} • ${oldProposal.status.label} (Location hidden)'
                              : '${oldProposal.placeName} • ${oldProposal.status.label}',
                          style: textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ProposalSummaryTile extends StatelessWidget {
  const _ProposalSummaryTile({
    required this.proposal,
    required this.counterpartyPublicId,
    required this.highlight,
  });

  final LocationProposal proposal;
  final String counterpartyPublicId;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: highlight
            ? AppColors.dustyCyan.withValues(alpha: 0.16)
            : AppColors.chalk,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: highlight
              ? AppColors.dustyCyan
              : AppColors.turmericYellow.withValues(alpha: 0.7),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  proposal.placeName,
                  style: textTheme.titleSmall?.copyWith(
                    color: AppColors.aubergine,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                proposal.status.label,
                style: textTheme.labelSmall?.copyWith(
                  color: AppColors.deepPlum,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxs),
          if (!proposal.isRedacted && proposal.placeAddress != null)
            Text(
              proposal.placeAddress!,
              style: textTheme.bodySmall?.copyWith(color: AppColors.aubergine),
            )
          else
            Text(
              'Address details hidden for privacy',
              style: textTheme.bodySmall?.copyWith(color: AppColors.aubergine),
            ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            'Meet: ${formatShortDateTime(proposal.proposedMeetAt)} • ${proposal.proposedByMe ? "Proposed by You" : "Proposed by $counterpartyPublicId"}',
            style: textTheme.labelSmall?.copyWith(color: AppColors.aubergine),
          ),
        ],
      ),
    );
  }
}

class _DualConfirmationSection extends StatelessWidget {
  const _DualConfirmationSection({
    required this.record,
    required this.allocation,
    required this.nowUtc,
    required this.isSubmitting,
    required this.isBlockedByMe,
    required this.onConfirmCompletion,
  });

  final MatchRequestRecord record;
  final MatchAllocationSummary allocation;
  final DateTime nowUtc;
  final bool isSubmitting;
  final bool isBlockedByMe;
  final VoidCallback onConfirmCompletion;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final canConfirm = allocation.canConfirmCompletionAt(nowUtc);
    final isResolvedCompleted = allocation.isResolvedCompleted;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Exchange Completion', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            Text(
              isResolvedCompleted
                  ? 'Dispute resolved as completed by moderation. Reserved capacity has been finalized.'
                  : allocation.isCompleted
                  ? 'Both participants independently confirmed completion of the offline exchange.'
                  : 'Both participants must independently confirm completion after meeting offline. No money moves inside LocalExchange.',
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.sm),
            _InfoRow(
              label: 'Your Confirm',
              value: allocation.viewerHasConfirmed
                  ? (allocation.myConfirmedAt != null
                        ? 'Confirmed (${formatShortDateTime(allocation.myConfirmedAt!)})'
                        : 'Confirmed')
                  : (isResolvedCompleted
                        ? 'Not required (resolved by moderator)'
                        : 'Pending your confirmation'),
            ),
            _InfoRow(
              label: 'Peer Confirm',
              value: allocation.peerHasConfirmed
                  ? (allocation.peerConfirmedAt != null
                        ? 'Confirmed (${formatShortDateTime(allocation.peerConfirmedAt!)})'
                        : 'Confirmed')
                  : (isResolvedCompleted
                        ? 'Not required (resolved by moderator)'
                        : 'Waiting for ${record.counterpartyPublicId}'),
            ),
            if (allocation.isInProgress &&
                allocation.viewerHasConfirmed &&
                !allocation.peerHasConfirmed) ...[
              const SizedBox(height: AppSpacing.xs),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: AppColors.turmericYellow.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  'Your confirmation is recorded. Awaiting dual confirmation from ${record.counterpartyPublicId} before completing.',
                  style: textTheme.bodySmall?.copyWith(
                    color: AppColors.aubergine,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (allocation.isCompleted) ...[
              const SizedBox(height: AppSpacing.xs),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: AppColors.deepPlum,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  isResolvedCompleted
                      ? 'Exchange Resolved as Completed — Reserved capacity finalized on the server.'
                      : 'Exchange Completed — Reserved capacity finalized on the server.',
                  style: textTheme.bodySmall?.copyWith(
                    color: AppColors.chalk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (allocation.isDisputed) ...[
              const SizedBox(height: AppSpacing.xs),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  'Exchange Disputed — Completion confirmation is disabled and reserved capacity remains frozen until moderator review finishes.',
                  style: textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onErrorContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (canConfirm && !isBlockedByMe) ...[
              const SizedBox(height: AppSpacing.md),
              LexPrimaryButton(
                label: 'Confirm Exchange Completed',
                icon: Icons.verified_outlined,
                isLoading: isSubmitting,
                onPressed: onConfirmCompletion,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ExchangeDisputeSection extends StatelessWidget {
  const _ExchangeDisputeSection({
    required this.record,
    required this.allocation,
    required this.nowUtc,
    required this.isSubmitting,
    required this.onOpenDispute,
  });

  final MatchRequestRecord record;
  final MatchAllocationSummary allocation;
  final DateTime nowUtc;
  final bool isSubmitting;
  final VoidCallback onOpenDispute;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final dispute = allocation.dispute;
    final canOpen = allocation.canOpenDisputeAt(nowUtc);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Dispute & Safety Escalation', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            if (dispute != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: dispute.status.isActive
                      ? colorScheme.errorContainer.withValues(alpha: 0.7)
                      : colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  dispute.status.isActive
                      ? 'Reserved capacity stays frozen and session chat is read-only until moderation completes. No automatic penalties are applied.'
                      : 'Dispute resolved: ${dispute.status.label}.',
                  style: textTheme.bodySmall?.copyWith(
                    color: dispute.status.isActive
                        ? colorScheme.onErrorContainer
                        : colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              _InfoRow(label: 'Dispute Status', value: dispute.status.label),
              _InfoRow(label: 'Reason', value: dispute.reasonCode.label),
              _InfoRow(
                label: 'Opened By',
                value: dispute.openedByMe ? 'You' : record.counterpartyPublicId,
              ),
              _InfoRow(
                label: 'Opened At',
                value: formatShortDateTime(dispute.createdAt),
              ),
              _InfoRow(label: 'Details', value: dispute.description),
              if (dispute.resolutionSummary != null &&
                  dispute.resolutionSummary!.trim().isNotEmpty)
                _InfoRow(
                  label: 'Resolution',
                  value: dispute.resolutionSummary!,
                ),
              if (dispute.resolvedAt != null)
                _InfoRow(
                  label: 'Resolved At',
                  value: formatShortDateTime(dispute.resolvedAt!),
                ),
            ] else if (allocation.isDisputed) ...[
              Text(
                'This exchange is frozen in disputed status pending moderator review. Session chat is read-only and completion actions are disabled.',
                style: textTheme.bodySmall,
              ),
            ] else if (canOpen) ...[
              Text(
                allocation.isInProgress
                    ? 'Waiting on your peer to confirm? Open a dispute if the exchange stalled, amounts differed, or a safety issue occurred. Reserved capacity remains frozen until reviewed.'
                    : 'Having a no-show, amount mismatch, or safety issue after confirming the venue? Open a dispute to freeze the hold for moderator review.',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.md),
              LexSecondaryButton(
                label: 'Open Dispute',
                icon: Icons.report_problem_outlined,
                onPressed: isSubmitting ? null : onOpenDispute,
              ),
            ],
          ],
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
