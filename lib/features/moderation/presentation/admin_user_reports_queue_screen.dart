import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../auth/presentation/auth_provider.dart';
import '../domain/admin_user_report_queue.dart';
import '../domain/admin_user_reports_state.dart';
import '../domain/moderation_state.dart';
import 'admin_user_reports_provider.dart';
import 'moderation_provider.dart';
import 'widgets/admin_user_report_card.dart';
import 'widgets/moderation_status_banner.dart';
import 'widgets/moderator_mfa_gate_view.dart';

/// Admin-only user-reports triage queue backed by
/// `public.get_admin_user_reports_queue(...)` (`D1`, `D4`, `D5`).
class AdminUserReportsQueueScreen extends ConsumerWidget {
  const AdminUserReportsQueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final capState = ref.watch(moderationCapabilityProvider);
    final queueState = ref.watch(adminUserReportsQueueProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin User Reports'),
        actions: [
          IconButton(
            tooltip: 'Refresh reports queue',
            onPressed: capState.capabilities.isAdmin && !queueState.isBusy
                ? () =>
                      ref.read(adminUserReportsQueueProvider.notifier).refresh()
                : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(child: _buildBody(context, ref, capState, queueState)),
    );
  }

  Widget _buildBody(
    BuildContext context,
    WidgetRef ref,
    ModerationCapabilityState capState,
    AdminUserReportsQueueState queueState,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    if (capState.isLoading) {
      return const LexLoadingIndicator(
        message: 'Verifying administrator AAL2 access...',
      );
    }

    if (capState.isSessionExpired || queueState.isSessionExpired) {
      return ModerationAccessBlockedView(
        icon: Icons.lock_clock_outlined,
        title: 'Session Expired',
        message:
            queueState.errorMessage ??
            queueState.actionErrorMessage ??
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

    if (!capState.capabilities.isAdmin || queueState.isCapabilityAccessDenied) {
      return ModerationAccessBlockedView(
        icon: Icons.admin_panel_settings_outlined,
        title: 'Administrator Access Only',
        message:
            queueState.errorMessage ??
            queueState.actionErrorMessage ??
            'Active administrator AAL2 authorization is required to triage user reports.',
        primaryLabel: 'Recheck Access',
        onPrimaryAction: () =>
            ref.read(moderationCapabilityProvider.notifier).refresh(),
        secondaryLabel: 'Back to Moderation Workspace',
        onSecondaryAction: () => context.go(RouteNames.moderationPath),
      );
    }

    if (queueState.isReportAccessDenied && queueState.items.isEmpty) {
      return ModerationAccessBlockedView(
        icon: Icons.lock_outline_rounded,
        title: 'Report Access Denied',
        message:
            queueState.errorMessage ??
            queueState.actionErrorMessage ??
            'This report is unavailable or restricted for your account.',
        primaryLabel: 'Refresh Reports Queue',
        onPrimaryAction: () =>
            ref.read(adminUserReportsQueueProvider.notifier).refresh(),
        secondaryLabel: 'Back to Moderation Workspace',
        onSecondaryAction: () => context.go(RouteNames.moderationPath),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.md,
            AppSpacing.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<AdminUserReportCategoryFilter>(
                  key: ValueKey(queueState.categoryFilter),
                  initialValue: queueState.categoryFilter,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final category in AdminUserReportCategoryFilter.values)
                      DropdownMenuItem(
                        value: category,
                        child: Text(
                          category.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: queueState.isBusy
                      ? null
                      : (selected) {
                          if (selected != null) {
                            ref
                                .read(adminUserReportsQueueProvider.notifier)
                                .setCategoryFilter(selected);
                          }
                        },
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: DropdownButtonFormField<AdminUserReportSortOrder>(
                  key: ValueKey(queueState.sortOrder),
                  initialValue: queueState.sortOrder,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Sort Order',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final sort in AdminUserReportSortOrder.values)
                      DropdownMenuItem(
                        value: sort,
                        child: Text(
                          sort.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: queueState.isBusy
                      ? null
                      : (selected) {
                          if (selected != null) {
                            ref
                                .read(adminUserReportsQueueProvider.notifier)
                                .setSortOrder(selected);
                          }
                        },
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            itemCount: AdminUserReportStatusFilter.values.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.xs),
            itemBuilder: (context, index) {
              final filter = AdminUserReportStatusFilter.values[index];
              final selected = queueState.statusFilter == filter;
              return FilterChip(
                label: Text(filter.label),
                selected: selected,
                onSelected: queueState.isBusy
                    ? null
                    : (_) => ref
                          .read(adminUserReportsQueueProvider.notifier)
                          .setStatusFilter(filter),
              );
            },
          ),
        ),
        Expanded(
          child: Column(
            children: [
              if (queueState.actionSuccessMessage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.xs,
                    AppSpacing.md,
                    0,
                  ),
                  child: MaterialBanner(
                    backgroundColor: colorScheme.primaryContainer,
                    content: Text(
                      queueState.actionSuccessMessage!,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => ref
                            .read(adminUserReportsQueueProvider.notifier)
                            .clearActionFeedback(),
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                ),
              if (queueState.actionErrorMessage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.xs,
                    AppSpacing.md,
                    0,
                  ),
                  child: MaterialBanner(
                    backgroundColor: colorScheme.errorContainer,
                    content: Text(
                      queueState.actionErrorMessage!,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onErrorContainer,
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => ref
                            .read(adminUserReportsQueueProvider.notifier)
                            .clearActionFeedback(),
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: _buildListContent(
                  context,
                  ref,
                  queueState,
                  textTheme,
                  colorScheme,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildListContent(
    BuildContext context,
    WidgetRef ref,
    AdminUserReportsQueueState queueState,
    TextTheme textTheme,
    ColorScheme colorScheme,
  ) {
    if (queueState.isLoadingInitial && queueState.items.isEmpty) {
      return const LexLoadingIndicator(
        message: 'Loading user reports queue...',
      );
    }

    if (queueState.errorMessage != null && queueState.items.isEmpty) {
      return LexErrorState(
        title: 'Could Not Load Reports Queue',
        message: queueState.errorMessage!,
        onRetry: () =>
            ref.read(adminUserReportsQueueProvider.notifier).refresh(),
      );
    }

    if (queueState.items.isEmpty) {
      return LexEmptyState(
        icon: Icons.fact_check_outlined,
        title: 'No Reports in ${queueState.statusFilter.label}',
        description:
            'There are no permitted user reports matching "${queueState.statusFilter.label}" (${queueState.categoryFilter.label}).',
        actionLabel: 'Refresh Queue',
        onAction: () =>
            ref.read(adminUserReportsQueueProvider.notifier).refresh(),
      );
    }

    return RefreshIndicator(
      onRefresh: () =>
          ref.read(adminUserReportsQueueProvider.notifier).refresh(),
      child: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          if (queueState.errorMessage != null) ...[
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              margin: const EdgeInsets.only(bottom: AppSpacing.sm),
              decoration: BoxDecoration(
                color: colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(
                queueState.errorMessage!,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
          for (final item in queueState.items) ...[
            AdminUserReportCard(
              item: item,
              isStartingReview: queueState.isStartingReview(item.id),
              onStartReview: item.status == AdminUserReportStatus.submitted
                  ? () => ref
                        .read(adminUserReportsQueueProvider.notifier)
                        .startReview(item.id)
                  : null,
              onTap: () => context.push(
                RouteNames.adminUserReportDetailPathFor(item.id),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          const SizedBox(height: AppSpacing.xs),
          if (queueState.hasMore)
            LexSecondaryButton(
              label: queueState.isLoadingMore
                  ? 'Loading Next Page...'
                  : 'Load Next Page',
              icon: Icons.expand_more_rounded,
              onPressed: queueState.isBusy
                  ? null
                  : () => ref
                        .read(adminUserReportsQueueProvider.notifier)
                        .loadNextPage(),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Text(
                'All permitted reports for "${queueState.statusFilter.label}" loaded.',
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
