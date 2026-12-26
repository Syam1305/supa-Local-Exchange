import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/money/paise_formatter.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../auth/presentation/auth_provider.dart';
import '../../identity/domain/platform_identity.dart';
import '../domain/admin_user_report_detail.dart';
import '../domain/admin_user_report_queue.dart';
import '../domain/admin_user_reports_state.dart';
import '../domain/moderation_state.dart';
import 'admin_user_reports_provider.dart';
import 'moderation_provider.dart';
import 'widgets/admin_user_report_messages_card.dart';
import 'widgets/admin_user_report_resolve_sheet.dart';
import 'widgets/moderation_status_banner.dart';
import 'widgets/moderator_mfa_gate_view.dart';

/// Admin-only report detail screen backed by
/// `public.get_admin_user_report_detail(p_report_id)` and
/// `public.get_admin_user_report_messages(...)` (`D1`–`D6`).
class AdminUserReportDetailScreen extends ConsumerStatefulWidget {
  const AdminUserReportDetailScreen({super.key, required this.reportId});

  final String reportId;

  @override
  ConsumerState<AdminUserReportDetailScreen> createState() =>
      _AdminUserReportDetailScreenState();
}

class _AdminUserReportDetailScreenState
    extends ConsumerState<AdminUserReportDetailScreen> {
  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() {
      if (!mounted) return;
      if (ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
        ref
            .read(adminUserReportDetailProvider.notifier)
            .loadReport(widget.reportId);
      }
    });
  }

  @override
  void didUpdateWidget(covariant AdminUserReportDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reportId != widget.reportId) {
      Future<void>.microtask(() {
        if (!mounted) return;
        if (ref.read(moderationCapabilityProvider).capabilities.isAdmin) {
          ref
              .read(adminUserReportDetailProvider.notifier)
              .loadReport(widget.reportId);
        }
      });
    }
  }

  Future<void> _openResolveSheet(
    BuildContext context,
    AdminUserReportDetail detail,
  ) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return AdminUserReportResolveSheet(
          reportId: detail.report.id,
          onSubmit: (outcome, notes) async {
            final ok = await ref
                .read(adminUserReportDetailProvider.notifier)
                .resolveReport(
                  reportId: detail.report.id,
                  outcome: outcome,
                  resolutionNotes: notes,
                );
            final updated = ref.read(adminUserReportDetailProvider);
            return (
              success: ok,
              errorMessage: ok ? null : updated.actionErrorMessage,
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(
      moderationCapabilityProvider.select((s) => s.capabilities.isAdmin),
      (previous, next) {
        if (next && previous != true) {
          Future<void>.microtask(() {
            if (!mounted) return;
            ref
                .read(adminUserReportDetailProvider.notifier)
                .loadReport(widget.reportId);
          });
        }
      },
    );

    final capState = ref.watch(moderationCapabilityProvider);
    final detailState = ref.watch(adminUserReportDetailProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Report Triage Detail'),
        actions: [
          IconButton(
            tooltip: 'Refresh report details',
            onPressed:
                !capState.capabilities.isAdmin ||
                    detailState.isLoading ||
                    detailState.isRefreshing ||
                    detailState.isMutating
                ? null
                : () => ref
                      .read(adminUserReportDetailProvider.notifier)
                      .loadReport(widget.reportId, isRefresh: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(child: _buildBody(context, capState, detailState)),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ModerationCapabilityState capState,
    AdminUserReportDetailState detailState,
  ) {
    if (capState.isLoading) {
      return const LexLoadingIndicator(
        message: 'Verifying administrator AAL2 access...',
      );
    }

    if (capState.isSessionExpired || detailState.isSessionExpired) {
      return ModerationAccessBlockedView(
        icon: Icons.lock_clock_outlined,
        title: 'Session Expired',
        message:
            detailState.errorMessage ??
            detailState.actionErrorMessage ??
            capState.errorMessage ??
            'Your session has expired. Please sign in again.',
        primaryLabel: 'Sign Out to Re-authenticate',
        onPrimaryAction: () => ref.read(authProvider.notifier).signOut(),
      );
    }

    if (capState.requiresMfaStepUp) {
      return ModeratorMfaGateView(
        capabilityState: capState,
        onVerifyCode: (code) => ref
            .read(moderationCapabilityProvider.notifier)
            .verifyTotpCode(code),
        onRefresh: () =>
            ref.read(moderationCapabilityProvider.notifier).refresh(),
        onExitToHome: () => context.go(RouteNames.homePath),
      );
    }

    if (!capState.capabilities.isAdmin ||
        detailState.isCapabilityAccessDenied) {
      return ModerationAccessBlockedView(
        icon: Icons.admin_panel_settings_outlined,
        title: 'Administrator Access Only',
        message:
            detailState.errorMessage ??
            detailState.actionErrorMessage ??
            'This report is restricted to active AAL2 administrators.',
        primaryLabel: 'Back to Moderation Workspace',
        onPrimaryAction: () => context.go(RouteNames.moderationPath),
        secondaryLabel: 'Recheck Access',
        onSecondaryAction: () =>
            ref.read(moderationCapabilityProvider.notifier).refresh(),
      );
    }

    if (detailState.activeReportId != widget.reportId) {
      return const LexLoadingIndicator(message: 'Loading report details...');
    }

    if (detailState.isReportAccessDenied) {
      return ModerationAccessBlockedView(
        icon: Icons.gpp_maybe_outlined,
        title: 'Report Access Denied',
        message:
            detailState.errorMessage ??
            detailState.actionErrorMessage ??
            'You are not authorized to inspect this report.',
        primaryLabel: 'Back to Reports Queue',
        onPrimaryAction: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go(RouteNames.adminUserReportsPath);
          }
        },
        secondaryLabel: 'Recheck Access',
        onSecondaryAction: () => ref
            .read(adminUserReportDetailProvider.notifier)
            .loadReport(widget.reportId, isRefresh: true),
      );
    }

    if (detailState.isLoading && detailState.detail == null) {
      return const LexLoadingIndicator(message: 'Loading report details...');
    }

    if (detailState.errorMessage != null && detailState.detail == null) {
      return LexErrorState(
        title: 'Could Not Load Report Detail',
        message: detailState.errorMessage!,
        onRetry: () => ref
            .read(adminUserReportDetailProvider.notifier)
            .loadReport(widget.reportId),
      );
    }

    final detail = detailState.detail;
    if (detail == null || detail.report.id != widget.reportId) {
      return const LexLoadingIndicator(message: 'Preparing report view...');
    }

    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return RefreshIndicator(
      onRefresh: () => ref
          .read(adminUserReportDetailProvider.notifier)
          .loadReport(widget.reportId, isRefresh: true),
      child: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          if (detailState.actionSuccessMessage != null) ...[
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
            const SizedBox(height: AppSpacing.sm),
          ],
          if (detailState.actionErrorMessage != null) ...[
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
            const SizedBox(height: AppSpacing.sm),
          ],
          if (detailState.errorMessage != null) ...[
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
            const SizedBox(height: AppSpacing.sm),
          ],
          _ReportSummaryCard(detail: detail),
          const SizedBox(height: AppSpacing.md),
          _AdminActionCard(
            report: detail.report,
            isStartingReview: detailState.isStartingReview,
            isResolving: detailState.isResolving,
            onStartReview: () => ref
                .read(adminUserReportDetailProvider.notifier)
                .startReview(detail.report.id),
            onResolve: () => _openResolveSheet(context, detail),
          ),
          const SizedBox(height: AppSpacing.md),
          _ReportParticipantCard(
            title: 'Reporter',
            participant: detail.reporter,
          ),
          const SizedBox(height: AppSpacing.sm),
          _ReportParticipantCard(
            title: 'Reported User',
            participant: detail.reportedUser,
          ),
          if (detail.allocation != null || detail.session != null) ...[
            const SizedBox(height: AppSpacing.md),
            _ReportAllocationSessionCard(
              allocation: detail.allocation,
              session: detail.session,
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          _ReportTimelineCard(
            events: detail.timeline,
            truncated: detail.timelineTruncated,
          ),
          const SizedBox(height: AppSpacing.md),
          AdminUserReportMessagesCard(
            conversationSummary: detail.conversationSummary,
            messagesPage: detailState.messagesPage,
            messages: detailState.messages,
            isLoading: detailState.isLoadingMessages,
            isLoadingMore: detailState.isLoadingMoreMessages,
            errorMessage: detailState.messagesErrorMessage,
            onRetry: () => ref
                .read(adminUserReportDetailProvider.notifier)
                .reloadMessages(),
            onLoadOlder: () => ref
                .read(adminUserReportDetailProvider.notifier)
                .loadOlderMessages(),
          ),
        ],
      ),
    );
  }
}

class _ReportSummaryCard extends StatelessWidget {
  const _ReportSummaryCard({required this.detail});

  final AdminUserReportDetail detail;

  @override
  Widget build(BuildContext context) {
    final r = detail.report;
    final textTheme = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Report Summary', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            _DetailRow(label: 'Report ID', value: r.id),
            _DetailRow(label: 'Computed Priority', value: r.priority.label),
            _DetailRow(label: 'Category', value: r.category.label),
            _DetailRow(label: 'Status', value: r.status.label),
            _DetailRow(
              label: 'Submitted At',
              value: formatAdminReportUtcTimestamp(r.createdAt),
            ),
            if (r.reviewedByAdminPublicId != null)
              _DetailRow(label: 'Reviewer', value: r.reviewedByAdminPublicId!),
            if (r.reviewStartedAt != null)
              _DetailRow(
                label: 'Review Started',
                value: formatAdminReportUtcTimestamp(r.reviewStartedAt),
              ),
            const SizedBox(height: AppSpacing.xs),
            Text('Reporter Description', style: textTheme.labelLarge),
            const SizedBox(height: AppSpacing.xxs),
            Text(r.description, style: textTheme.bodyMedium),
            if (r.evidenceRefs.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text('Evidence References', style: textTheme.labelLarge),
              const SizedBox(height: AppSpacing.xxs),
              for (final refText in r.evidenceRefs)
                Text('• $refText', style: textTheme.bodySmall),
            ],
            if (r.resolutionNotes != null && r.resolutionNotes!.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text('Internal Resolution Notes', style: textTheme.labelLarge),
              const SizedBox(height: AppSpacing.xxs),
              Text(r.resolutionNotes!, style: textTheme.bodyMedium),
              if (r.resolvedAt != null)
                _DetailRow(
                  label: 'Resolved At',
                  value: formatAdminReportUtcTimestamp(r.resolvedAt),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AdminActionCard extends StatelessWidget {
  const _AdminActionCard({
    required this.report,
    required this.isStartingReview,
    required this.isResolving,
    required this.onStartReview,
    required this.onResolve,
  });

  final AdminUserReportInfo report;
  final bool isStartingReview;
  final bool isResolving;
  final VoidCallback onStartReview;
  final VoidCallback onResolve;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final isBusy = isStartingReview || isResolving;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Administrative Actions', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            if (report.status.isResolved) ...[
              Text(
                'Finalized Status: ${report.status.label}',
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (report.resolvedAt != null)
                Text(
                  'Resolved at ${formatAdminReportUtcTimestamp(report.resolvedAt)}. Resolved reports are final in this workflow.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
            ] else ...[
              Text(
                report.status == AdminUserReportStatus.submitted
                    ? 'Start review to claim triage ownership, or resolve directly after verifying evidence and scoped chat context.'
                    : 'This report is under review. Resolve with a permitted outcome after reviewing all evidence and scoped chat messages.',
                style: textTheme.bodySmall,
              ),
              if (report.status == AdminUserReportStatus.submitted) ...[
                const SizedBox(height: AppSpacing.md),
                LexSecondaryButton(
                  label: isStartingReview
                      ? 'Starting Review...'
                      : 'Start Review',
                  icon: Icons.rate_review_outlined,
                  onPressed: isBusy ? null : onStartReview,
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              LexPrimaryButton(
                label: isResolving ? 'Resolving...' : 'Resolve Report',
                icon: Icons.gavel_rounded,
                isLoading: isResolving,
                onPressed: isBusy ? null : onResolve,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReportParticipantCard extends StatelessWidget {
  const _ReportParticipantCard({
    required this.title,
    required this.participant,
  });

  final String title;
  final AdminReportParticipantSummary participant;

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
              '$title • ${participant.publicId}',
              style: textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.xs),
            if (participant.displayName.isNotEmpty)
              _DetailRow(label: 'Display Name', value: participant.displayName),
            if (participant.preferredCity.isNotEmpty)
              _DetailRow(label: 'City', value: participant.preferredCity),
            _DetailRow(
              label: 'Account Status',
              value: _formatAccountStatus(participant.accountStatus),
            ),
            _DetailRow(
              label: 'Reliability Tier',
              value: participant.reliabilityTier.label,
            ),
            _DetailRow(
              label: 'History',
              value:
                  '${participant.completedExchangesCount} completed • ${participant.cancelledAllocationsCount} cancelled • ${participant.disputedAllocationsCount} disputed',
            ),
            if (participant.priorReportsCount != null)
              _DetailRow(
                label: 'Prior Reports',
                value: '${participant.priorReportsCount} other report(s)',
              ),
          ],
        ),
      ),
    );
  }
}

class _ReportAllocationSessionCard extends StatelessWidget {
  const _ReportAllocationSessionCard({
    required this.allocation,
    required this.session,
  });

  final AdminReportAllocationSummary? allocation;
  final AdminReportSessionSummary? session;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Exchange Context', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            if (allocation != null) ...[
              _DetailRow(
                label: 'Hold Amount',
                value: PaiseFormatter.formatInr(
                  allocation!.allocatedAmountPaise,
                ),
              ),
              _DetailRow(label: 'Allocation Status', value: allocation!.status),
              _DetailRow(
                label: 'Reserved At',
                value: formatAdminReportUtcTimestamp(allocation!.reservedAt),
              ),
              if (allocation!.completedAt != null)
                _DetailRow(
                  label: 'Completed At',
                  value: formatAdminReportUtcTimestamp(allocation!.completedAt),
                ),
              if (allocation!.cancelledAt != null)
                _DetailRow(
                  label: 'Cancelled At',
                  value: formatAdminReportUtcTimestamp(allocation!.cancelledAt),
                ),
              if (allocation!.cancellationReason != null &&
                  allocation!.cancellationReason!.isNotEmpty)
                _DetailRow(
                  label: 'Cancellation Reason',
                  value: allocation!.cancellationReason!,
                ),
              if (allocation!.linkedDisputeStatus != null)
                _DetailRow(
                  label: 'Linked Dispute',
                  value: allocation!.linkedDisputeStatus!,
                ),
            ],
            if (session != null) ...[
              if (allocation != null) const Divider(height: AppSpacing.md),
              _DetailRow(label: 'Session Status', value: session!.status),
              if (session!.scheduledMeetAt != null)
                _DetailRow(
                  label: 'Scheduled Meetup',
                  value: formatAdminReportUtcTimestamp(
                    session!.scheduledMeetAt,
                  ),
                ),
              if (session!.proposals.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Public Venue Proposals (Exact GPS Redacted)',
                  style: textTheme.labelLarge,
                ),
                const SizedBox(height: AppSpacing.xxs),
                for (final prop in session!.proposals)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
                    child: Text(
                      '• ${prop.placeName} (${prop.status}, ${prop.proposedByRole})',
                      style: textTheme.bodySmall,
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _ReportTimelineCard extends StatelessWidget {
  const _ReportTimelineCard({required this.events, required this.truncated});

  final List<AdminReportTimelineEvent> events;
  final bool truncated;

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
            Text('Exchange Event Timeline', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            if (truncated) ...[
              Text(
                'Showing the first 100 events returned by the server.',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
            ],
            if (events.isEmpty)
              Text('No exchange timeline events.', style: textTheme.bodySmall)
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
                        formatAdminReportUtcTimestamp(event.createdAt),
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

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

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
            width: 136,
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

String _formatAccountStatus(AccountStatus status) {
  switch (status) {
    case AccountStatus.active:
      return 'Active';
    case AccountStatus.suspended:
      return 'Suspended';
    case AccountStatus.banned:
      return 'Banned';
    case AccountStatus.pendingDeletion:
      return 'Pending Deletion';
    case AccountStatus.deleted:
      return 'Deleted';
    case AccountStatus.unknown:
      return 'Unknown';
  }
}
