import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/money/paise_formatter.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../auth/presentation/auth_provider.dart';
import '../../identity/presentation/identity_provider.dart';
import '../../matching/domain/exchange_dispute.dart';
import '../domain/moderation_state.dart';
import '../domain/moderator_dispute_detail.dart';
import '../domain/moderator_dispute_queue.dart';
import 'moderation_provider.dart';
import 'widgets/moderation_status_banner.dart';
import 'widgets/moderator_mfa_gate_view.dart';
import 'widgets/moderator_resolve_sheet.dart';

/// Read-only detail screen displaying the server-authorized projection from
/// `public.get_moderator_dispute_detail(p_dispute_id)`.
class ModeratorDisputeDetailScreen extends ConsumerStatefulWidget {
  const ModeratorDisputeDetailScreen({super.key, required this.disputeId});

  final String disputeId;

  @override
  ConsumerState<ModeratorDisputeDetailScreen> createState() =>
      _ModeratorDisputeDetailScreenState();
}

class _ModeratorDisputeDetailScreenState
    extends ConsumerState<ModeratorDisputeDetailScreen> {
  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() {
      if (!mounted) return;
      if (ref.read(moderationCapabilityProvider).canAccessModeration) {
        ref
            .read(moderationDetailProvider.notifier)
            .loadDispute(widget.disputeId);
      }
    });
  }

  @override
  void didUpdateWidget(covariant ModeratorDisputeDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.disputeId != widget.disputeId) {
      Future<void>.microtask(() {
        if (!mounted) return;
        if (ref.read(moderationCapabilityProvider).canAccessModeration) {
          ref
              .read(moderationDetailProvider.notifier)
              .loadDispute(widget.disputeId);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(
      moderationCapabilityProvider.select((s) => s.canAccessModeration),
      (previous, next) {
        if (next && previous != true) {
          Future<void>.microtask(() {
            if (!mounted) return;
            ref
                .read(moderationDetailProvider.notifier)
                .loadDispute(widget.disputeId);
          });
        }
      },
    );

    final capState = ref.watch(moderationCapabilityProvider);
    final detailState = ref.watch(moderationDetailProvider);
    final queueState = ref.watch(moderationQueueProvider);
    final identity = ref.watch(identityProvider).identity;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dispute Case Detail'),
        actions: [
          IconButton(
            tooltip: 'Refresh case details',
            onPressed:
                detailState.isLoading ||
                    detailState.isRefreshing ||
                    detailState.isMutating
                ? null
                : () => ref
                      .read(moderationDetailProvider.notifier)
                      .loadDispute(widget.disputeId, isRefresh: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: _buildBody(
          context,
          capState,
          detailState,
          queueState,
          identity?.platformUserId,
          identity?.publicId,
        ),
      ),
    );
  }

  ModeratorDisputeQueueItem? _findUnclaimedQueueItem(
    ModerationQueueState queueState,
  ) {
    for (final item in queueState.items) {
      if (item.disputeId == widget.disputeId && item.isUnclaimedOpen) {
        return item;
      }
    }
    return null;
  }

  Future<void> _openResolveSheet(
    BuildContext context,
    ModeratorDisputeDetail detail,
  ) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return ModeratorResolveSheet(
          disputeId: detail.dispute.id,
          amountFormatted: PaiseFormatter.formatInr(
            detail.allocation.allocatedAmountPaise,
          ),
          onSubmit: (outcome, summary) async {
            final ok = await ref
                .read(moderationDetailProvider.notifier)
                .resolveDispute(
                  disputeId: detail.dispute.id,
                  outcome: outcome,
                  resolutionSummary: summary,
                );
            final updated = ref.read(moderationDetailProvider);
            return (
              success: ok,
              errorMessage: ok ? null : updated.actionErrorMessage,
            );
          },
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    ModerationCapabilityState capState,
    ModerationDetailState detailState,
    ModerationQueueState queueState,
    String? callerPlatformUserId,
    String? callerPublicId,
  ) {
    if (capState.isLoading) {
      return const LexLoadingIndicator(message: 'Checking moderator access...');
    }

    if (detailState.isSessionExpired) {
      return ModerationAccessBlockedView(
        icon: Icons.lock_clock_outlined,
        title: 'Session Expired',
        message:
            detailState.errorMessage ??
            detailState.actionErrorMessage ??
            'Your session has expired. Please sign in again.',
        primaryLabel: 'Sign Out to Re-authenticate',
        onPrimaryAction: () => ref.read(authProvider.notifier).signOut(),
      );
    }

    if (detailState.isAccessDenied) {
      final unclaimedItem =
          detailState.errorCode == 'dispute_access_denied' &&
              detailState.actionErrorCode == null &&
              capState.canAccessModeration
          ? _findUnclaimedQueueItem(queueState)
          : null;
      if (unclaimedItem != null && capState.capabilities.canClaimDisputes) {
        return _UnclaimedDisputeClaimView(
          item: unclaimedItem,
          isClaiming: detailState.isClaiming,
          actionErrorMessage: detailState.actionErrorMessage,
          onClaim: () => ref
              .read(moderationDetailProvider.notifier)
              .claimDispute(widget.disputeId),
          onBack: () => context.pop(),
        );
      }

      return ModerationAccessBlockedView(
        icon: Icons.lock_outline_rounded,
        title: 'Case Access Denied',
        message:
            detailState.errorMessage ??
            detailState.actionErrorMessage ??
            'This dispute is not assigned to your account or is no longer accessible.',
        primaryLabel: 'Back to Queue',
        onPrimaryAction: () => context.pop(),
        secondaryLabel: 'Refresh Access',
        onSecondaryAction: () =>
            ref.read(moderationCapabilityProvider.notifier).refresh(),
      );
    }

    if (!capState.canAccessModeration) {
      return ModerationAccessBlockedView(
        icon: Icons.gpp_maybe_outlined,
        title: 'Moderator Access Unavailable',
        message: capState.requiresMfaStepUp
            ? 'Multi-factor authentication (AAL2) is required to view dispute details.'
            : (capState.errorMessage ??
                  'Your account does not hold active moderator authorization.'),
        primaryLabel: 'Recheck Access',
        onPrimaryAction: () =>
            ref.read(moderationCapabilityProvider.notifier).refresh(),
        secondaryLabel: 'Return to Home',
        onSecondaryAction: () => context.go(RouteNames.homePath),
      );
    }

    if (detailState.isLoading && detailState.detail == null) {
      return const LexLoadingIndicator(message: 'Loading case details...');
    }

    if (detailState.errorMessage != null && detailState.detail == null) {
      return LexErrorState(
        title: 'Could Not Load Dispute Detail',
        message: detailState.errorMessage!,
        onRetry: () => ref
            .read(moderationDetailProvider.notifier)
            .loadDispute(widget.disputeId),
      );
    }

    final detail = detailState.detail;
    if (detail == null) {
      return const LexLoadingIndicator(message: 'Preparing dispute view...');
    }

    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return RefreshIndicator(
      onRefresh: () => ref
          .read(moderationDetailProvider.notifier)
          .loadDispute(widget.disputeId, isRefresh: true),
      child: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          const ModerationReadOnlyBanner(),
          if (detailState.actionSuccessMessage != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(
                detailState.actionSuccessMessage!,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ],
          if (detailState.actionErrorMessage != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(
                detailState.actionErrorMessage!,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
          if (detailState.errorMessage != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(
                detailState.errorMessage!,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          _DisputeSummaryCard(detail: detail),
          const SizedBox(height: AppSpacing.md),
          _ModeratorDecisionCard(
            detail: detail,
            canClaimCapability: capState.capabilities.canClaimDisputes,
            canResolveCapability: capState.capabilities.canResolveDisputes,
            callerPlatformUserId: callerPlatformUserId,
            callerPublicId: callerPublicId,
            isClaiming: detailState.isClaiming,
            isResolving: detailState.isResolving,
            onClaim: () => ref
                .read(moderationDetailProvider.notifier)
                .claimDispute(detail.dispute.id),
            onResolve: () => _openResolveSheet(context, detail),
          ),
          const SizedBox(height: AppSpacing.md),
          _ParticipantCardsRow(detail: detail),
          const SizedBox(height: AppSpacing.md),
          _AllocationAndSessionCard(detail: detail),
          const SizedBox(height: AppSpacing.md),
          _TimelineCard(events: detail.timeline),
          const SizedBox(height: AppSpacing.md),
          _MessagesCard(
            conversation: detail.conversation,
            messages: detail.messages,
            messagesTruncated: detail.messagesTruncated,
            messagesLimit: detail.messagesLimit,
          ),
        ],
      ),
    );
  }
}

class _DisputeSummaryCard extends StatelessWidget {
  const _DisputeSummaryCard({required this.detail});

  final ModeratorDisputeDetail detail;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final d = detail.dispute;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Dispute Summary', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            _KeyValueRow(label: 'Dispute ID', value: d.id),
            _KeyValueRow(label: 'Status', value: d.status.label),
            _KeyValueRow(label: 'Reason', value: d.reasonCode.label),
            _KeyValueRow(
              label: 'Opened By',
              value: '${d.openedByPublicId} (${d.openedByRole})',
            ),
            _KeyValueRow(
              label: 'Opened At',
              value: formatModeratorTimestamp(d.createdAt),
            ),
            if (d.claimedAt != null)
              _KeyValueRow(
                label: 'Claimed At',
                value: formatModeratorTimestamp(d.claimedAt),
              ),
            const SizedBox(height: AppSpacing.xs),
            Text('Participant Statement', style: textTheme.labelLarge),
            const SizedBox(height: AppSpacing.xxs),
            Text(d.description, style: textTheme.bodyMedium),
            if (d.resolutionSummary != null &&
                d.resolutionSummary!.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text('Resolution Summary', style: textTheme.labelLarge),
              const SizedBox(height: AppSpacing.xxs),
              Text(d.resolutionSummary!, style: textTheme.bodyMedium),
              _KeyValueRow(
                label: 'Resolved At',
                value: formatModeratorTimestamp(d.resolvedAt),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ParticipantCardsRow extends StatelessWidget {
  const _ParticipantCardsRow({required this.detail});

  final ModeratorDisputeDetail detail;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ParticipantCard(
          roleTitle: 'Cash Provider',
          participant: detail.cashProvider,
        ),
        const SizedBox(height: AppSpacing.sm),
        _ParticipantCard(
          roleTitle: 'UPI Provider',
          participant: detail.upiProvider,
        ),
      ],
    );
  }
}

class _ParticipantCard extends StatelessWidget {
  const _ParticipantCard({required this.roleTitle, required this.participant});

  final String roleTitle;
  final ModeratorParticipantSummary participant;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$roleTitle • ${participant.publicId}',
              style: textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.xs),
            if (participant.displayName.isNotEmpty)
              _KeyValueRow(
                label: 'Display Name',
                value: participant.displayName,
              ),
            if (participant.preferredCity.isNotEmpty)
              _KeyValueRow(label: 'City', value: participant.preferredCity),
            if (participant.areaLabel != null &&
                participant.areaLabel!.isNotEmpty)
              _KeyValueRow(label: 'Coarse Area', value: participant.areaLabel!),
            _KeyValueRow(
              label: 'Reliability Tier',
              value: participant.reliabilityTier.label,
            ),
            _KeyValueRow(
              label: 'History',
              value:
                  '${participant.completedExchangesCount} completed • ${participant.cancelledAllocationsCount} cancelled • ${participant.disputedAllocationsCount} disputed',
            ),
          ],
        ),
      ),
    );
  }
}

class _AllocationAndSessionCard extends StatelessWidget {
  const _AllocationAndSessionCard({required this.detail});

  final ModeratorDisputeDetail detail;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final alloc = detail.allocation;
    final session = detail.session;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Allocation & Session Summary', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            _KeyValueRow(
              label: 'Hold Amount',
              value: PaiseFormatter.formatInr(alloc.allocatedAmountPaise),
            ),
            _KeyValueRow(label: 'Allocation Status', value: alloc.status),
            _KeyValueRow(
              label: 'Reserved At',
              value: formatModeratorTimestamp(alloc.reservedAt),
            ),
            _KeyValueRow(
              label: 'Cash Confirmed',
              value: formatModeratorTimestamp(alloc.cashProviderConfirmedAt),
            ),
            _KeyValueRow(
              label: 'UPI Confirmed',
              value: formatModeratorTimestamp(alloc.upiProviderConfirmedAt),
            ),
            if (session != null) ...[
              const Divider(height: AppSpacing.md),
              _KeyValueRow(label: 'Session Status', value: session.status),
              _KeyValueRow(
                label: 'Scheduled Meetup',
                value: formatModeratorTimestamp(session.scheduledMeetAt),
              ),
            ],
            if (detail.locationProposals.isNotEmpty) ...[
              const Divider(height: AppSpacing.md),
              Text(
                'Public Venue Proposals (Exact GPS Redacted)',
                style: textTheme.labelLarge,
              ),
              const SizedBox(height: AppSpacing.xs),
              for (final prop in detail.locationProposals)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: Text(
                    '• ${prop.placeName} (${prop.status}, ${prop.proposedByRole}, meet: ${formatModeratorTimestamp(prop.proposedMeetAt)})',
                    style: textTheme.bodySmall,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TimelineCard extends StatelessWidget {
  const _TimelineCard({required this.events});

  final List<ModeratorTimelineEvent> events;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Objective Event Timeline', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            if (events.isEmpty)
              Text('No timeline events recorded.', style: textTheme.bodySmall)
            else
              for (final event in events)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          '${event.eventType} (${event.actorRole})',
                          style: textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        formatModeratorTimestamp(event.createdAt),
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _MessagesCard extends StatelessWidget {
  const _MessagesCard({
    required this.conversation,
    required this.messages,
    required this.messagesTruncated,
    required this.messagesLimit,
  });

  final ModeratorConversationSummary? conversation;
  final List<ModeratorChatMessage> messages;
  final bool messagesTruncated;
  final int messagesLimit;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Scoped Exchange Messages',
                    style: textTheme.titleMedium,
                  ),
                ),
                if (conversation != null)
                  Text(
                    conversation!.status,
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            if (messagesTruncated) ...[
              Text(
                'Showing the first $messagesLimit messages returned by the server for this disputed session.',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
            ],
            if (messages.isEmpty)
              Text(
                'No chat messages recorded for this disputed conversation.',
                style: textTheme.bodySmall,
              )
            else
              for (final msg in messages)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: AppSpacing.xs),
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${msg.senderPublicId} (${msg.senderRole})',
                              style: textTheme.labelMedium,
                            ),
                          ),
                          Text(
                            formatModeratorTimestamp(msg.createdAt),
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        msg.isDeleted
                            ? '[Message deleted by sender]'
                            : (msg.bodyText ?? ''),
                        style: textTheme.bodyMedium?.copyWith(
                          fontStyle: msg.isDeleted
                              ? FontStyle.italic
                              : FontStyle.normal,
                        ),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _KeyValueRow extends StatelessWidget {
  const _KeyValueRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 132,
            child: Text(
              label,
              style: textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(child: Text(value, style: textTheme.bodySmall)),
        ],
      ),
    );
  }
}

class _UnclaimedDisputeClaimView extends StatelessWidget {
  const _UnclaimedDisputeClaimView({
    required this.item,
    required this.isClaiming,
    this.actionErrorMessage,
    required this.onClaim,
    required this.onBack,
  });

  final ModeratorDisputeQueueItem item;
  final bool isClaiming;
  final String? actionErrorMessage;
  final VoidCallback onClaim;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final shortRef = item.disputeId.length > 8
        ? item.disputeId.substring(0, 8)
        : item.disputeId;

    return ListView(
      padding: AppSpacing.screenPadding,
      children: [
        const ModerationReadOnlyBanner(),
        const SizedBox(height: AppSpacing.md),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Unclaimed Dispute #$shortRef',
                  style: textTheme.titleLarge,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'This dispute is currently open and unassigned. Claim it to inspect full evidence, timeline events, and scoped chat messages.',
                  style: textTheme.bodyMedium,
                ),
                const SizedBox(height: AppSpacing.md),
                _KeyValueRow(
                  label: 'Hold Amount',
                  value: PaiseFormatter.formatInr(item.allocatedAmountPaise),
                ),
                _KeyValueRow(label: 'Reason', value: item.reasonCode.label),
                _KeyValueRow(
                  label: 'Participants',
                  value:
                      'Cash: ${item.cashProviderPublicId} • UPI: ${item.upiProviderPublicId}',
                ),
                _KeyValueRow(label: 'Opened By', value: item.openedByRoleLabel),
                _KeyValueRow(
                  label: 'Opened At',
                  value: formatModeratorTimestamp(item.createdAt),
                ),
                if (actionErrorMessage != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    decoration: BoxDecoration(
                      color: colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Text(
                      actionErrorMessage!,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.md),
                LexPrimaryButton(
                  label: isClaiming
                      ? 'Claiming Dispute...'
                      : 'Claim Dispute to Review',
                  icon: Icons.assignment_ind_outlined,
                  isLoading: isClaiming,
                  onPressed: isClaiming ? null : onClaim,
                ),
                const SizedBox(height: AppSpacing.xs),
                LexSecondaryButton(
                  label: 'Back to Queue',
                  onPressed: isClaiming ? null : onBack,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ModeratorDecisionCard extends StatelessWidget {
  const _ModeratorDecisionCard({
    required this.detail,
    required this.canClaimCapability,
    required this.canResolveCapability,
    this.callerPlatformUserId,
    this.callerPublicId,
    required this.isClaiming,
    required this.isResolving,
    required this.onClaim,
    required this.onResolve,
  });

  final ModeratorDisputeDetail detail;
  final bool canClaimCapability;
  final bool canResolveCapability;
  final String? callerPlatformUserId;
  final String? callerPublicId;
  final bool isClaiming;
  final bool isResolving;
  final VoidCallback onClaim;
  final VoidCallback onResolve;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final d = detail.dispute;
    final isAssignedToMe = detail.isAssignedToPlatformUser(
      callerPlatformUserId,
    );
    final isSelfInvolved = detail.isCallerInvolved(callerPublicId);
    final canResolve =
        canResolveCapability &&
        detail.canResolveBy(
          callerPlatformUserId: callerPlatformUserId,
          callerPublicId: callerPublicId,
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Moderation Assignment & Action',
              style: textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.xs),
            if (d.status.isResolved) ...[
              Text(
                'Final Status: ${d.status.label}',
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (d.resolvedAt != null)
                Text(
                  'Resolved at ${formatModeratorTimestamp(d.resolvedAt)}',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
            ] else if (isSelfInvolved) ...[
              Text(
                'Self-moderation restricted: you are a participant in this dispute and cannot claim or resolve it.',
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ] else if (canResolve) ...[
              Text(
                'Assigned to you for review (${d.status.label}). Review all timeline, venue, and chat evidence below before finalizing.',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.md),
              LexPrimaryButton(
                label: isResolving ? 'Resolving...' : 'Resolve Dispute',
                icon: Icons.gavel_rounded,
                isLoading: isResolving,
                onPressed: (isClaiming || isResolving) ? null : onResolve,
              ),
            ] else if (!isAssignedToMe &&
                d.status == DisputeStatus.open &&
                d.assignedModeratorId == null &&
                canClaimCapability) ...[
              Text(
                'This dispute is currently unassigned.',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.md),
              LexPrimaryButton(
                label: isClaiming ? 'Claiming...' : 'Claim Dispute',
                icon: Icons.assignment_ind_outlined,
                isLoading: isClaiming,
                onPressed: (isClaiming || isResolving) ? null : onClaim,
              ),
            ] else ...[
              Text(
                isAssignedToMe
                    ? 'Assigned to you. Resolution is unavailable for current state (${d.status.label}).'
                    : 'Assigned to another moderator or unavailable for resolution.',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
