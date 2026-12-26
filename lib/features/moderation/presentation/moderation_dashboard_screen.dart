import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../auth/presentation/auth_provider.dart';
import '../../identity/presentation/identity_provider.dart';
import '../../matching/domain/exchange_dispute.dart';
import '../domain/moderation_state.dart';
import 'moderation_provider.dart';
import 'moderation_queue_screen.dart';
import 'widgets/moderation_status_banner.dart';
import 'widgets/moderator_mfa_gate_view.dart';

enum _DashboardSection { overview, queue, access }

/// Read-only Batch M3 moderator workspace with three sub-views:
///   1. Overview
///   2. Dispute Queue
///   3. Account & Access
class ModerationDashboardScreen extends ConsumerStatefulWidget {
  const ModerationDashboardScreen({super.key});

  @override
  ConsumerState<ModerationDashboardScreen> createState() =>
      _ModerationDashboardScreenState();
}

class _ModerationDashboardScreenState
    extends ConsumerState<ModerationDashboardScreen> {
  _DashboardSection _section = _DashboardSection.overview;

  @override
  Widget build(BuildContext context) {
    final capState = ref.watch(moderationCapabilityProvider);
    final isBusy =
        capState.isLoading ||
        ref.watch(moderationQueueProvider.select((s) => s.isBusy));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Moderator Workspace'),
        actions: [
          IconButton(
            tooltip: 'Refresh access & queue',
            onPressed: isBusy
                ? null
                : () async {
                    await ref
                        .read(moderationCapabilityProvider.notifier)
                        .refresh();
                    if (ref
                        .read(moderationCapabilityProvider)
                        .canAccessModeration) {
                      await ref
                          .read(moderationQueueProvider.notifier)
                          .refresh();
                    }
                  },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(child: _buildBody(context, capState)),
    );
  }

  Widget _buildBody(BuildContext context, ModerationCapabilityState capState) {
    if (capState.isLoading) {
      return const LexLoadingIndicator(
        message: 'Verifying moderator authorization...',
      );
    }

    if (capState.isSessionExpired) {
      return ModerationAccessBlockedView(
        icon: Icons.lock_clock_outlined,
        title: 'Session Expired',
        message:
            capState.errorMessage ??
            'Your session has expired. Sign in again to verify moderation access.',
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

    if (!capState.canAccessModeration) {
      return ModerationAccessBlockedView(
        icon: Icons.gpp_bad_outlined,
        title: capState.capabilities.isAccountBlocked
            ? 'Moderator Account Inactive'
            : 'Moderator Access Denied',
        message:
            capState.errorMessage ??
            'Your account does not currently have active AAL2 moderator permissions.',
        primaryLabel: 'Recheck Access',
        onPrimaryAction: () =>
            ref.read(moderationCapabilityProvider.notifier).refresh(),
        secondaryLabel: 'Return to Home',
        onSecondaryAction: () => context.go(RouteNames.homePath),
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
          child: SegmentedButton<_DashboardSection>(
            segments: const [
              ButtonSegment(
                value: _DashboardSection.overview,
                label: Text('Overview'),
                icon: Icon(Icons.dashboard_outlined),
              ),
              ButtonSegment(
                value: _DashboardSection.queue,
                label: Text('Queue'),
                icon: Icon(Icons.list_alt_rounded),
              ),
              ButtonSegment(
                value: _DashboardSection.access,
                label: Text('Access'),
                icon: Icon(Icons.verified_user_outlined),
              ),
            ],
            selected: {_section},
            onSelectionChanged: (selection) {
              setState(() {
                _section = selection.first;
              });
            },
          ),
        ),
        Expanded(child: _buildActiveSection(context, capState)),
      ],
    );
  }

  Widget _buildActiveSection(
    BuildContext context,
    ModerationCapabilityState capState,
  ) {
    switch (_section) {
      case _DashboardSection.overview:
        return _OverviewTab(
          capState: capState,
          onOpenQueueTab: () => setState(() {
            _section = _DashboardSection.queue;
          }),
          onOpenStandaloneQueue: () =>
              context.push(RouteNames.moderationQueuePath),
        );
      case _DashboardSection.queue:
        return const ModerationQueueBody();
      case _DashboardSection.access:
        return _AccessTab(capState: capState);
    }
  }
}

class _OverviewTab extends ConsumerWidget {
  const _OverviewTab({
    required this.capState,
    required this.onOpenQueueTab,
    required this.onOpenStandaloneQueue,
  });

  final ModerationCapabilityState capState;
  final VoidCallback onOpenQueueTab;
  final VoidCallback onOpenStandaloneQueue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identity = ref.watch(identityProvider).identity;
    final queueState = ref.watch(moderationQueueProvider);
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    final openCount = queueState.items
        .where((i) => i.status == DisputeStatus.open)
        .length;
    final assignedToMeCount = queueState.items
        .where((i) => i.isAssignedToMe)
        .length;
    final resolvedInPageCount = queueState.items
        .where((i) => !i.status.isActive)
        .length;

    return RefreshIndicator(
      onRefresh: () => ref.read(moderationQueueProvider.notifier).refresh(),
      child: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          const ModerationReadOnlyBanner(),
          const SizedBox(height: AppSpacing.md),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Moderator Identity & Status',
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Public ID: ${identity?.publicId ?? 'Unavailable'}',
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    'Role: ${capState.capabilities.roleLabel} • AAL2 Verified',
                    style: textTheme.bodySmall,
                  ),
                  Text(
                    'Scope: ${capState.capabilities.canViewAllAssigned ? 'Admin oversight across non-self disputes' : 'Open queue + disputes assigned to you'}',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Loaded Queue Snapshot (${queueState.filter.label})',
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  if (queueState.isLoadingInitial && queueState.items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
                      child: LinearProgressIndicator(),
                    )
                  else if (queueState.errorMessage != null &&
                      queueState.items.isEmpty)
                    Text(
                      queueState.errorMessage!,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.error,
                      ),
                    )
                  else ...[
                    Text(
                      'Loaded disputes: ${queueState.items.length}${queueState.hasMore ? ' (more pages available)' : ''}',
                      style: textTheme.bodyMedium,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      '• Unclaimed Open (in loaded page): $openCount',
                      style: textTheme.bodySmall,
                    ),
                    Text(
                      '• Assigned to You (in loaded page): $assignedToMeCount',
                      style: textTheme.bodySmall,
                    ),
                    if (resolvedInPageCount > 0)
                      Text(
                        '• Resolved / Closed (in loaded page): $resolvedInPageCount',
                        style: textTheme.bodySmall,
                      ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Counts reflect only records returned by the current queue query; no global aggregate endpoint is assumed.',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  LexPrimaryButton(
                    label: 'Review Dispute Queue',
                    icon: Icons.gavel_outlined,
                    onPressed: onOpenQueueTab,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  LexSecondaryButton(
                    label: 'Open Dedicated Queue View',
                    icon: Icons.open_in_new_rounded,
                    onPressed: onOpenStandaloneQueue,
                  ),
                ],
              ),
            ),
          ),
          if (capState.capabilities.isAdmin) ...[
            const SizedBox(height: AppSpacing.md),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Admin User Reports Triage',
                      style: textTheme.titleMedium,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Review user safety reports prioritized by server-computed severity with 30-day scoped chat inspection.',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    LexPrimaryButton(
                      label: 'Open User Reports Queue',
                      icon: Icons.report_problem_outlined,
                      onPressed: () =>
                          context.push(RouteNames.adminUserReportsPath),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AccessTab extends ConsumerWidget {
  const _AccessTab({required this.capState});

  final ModerationCapabilityState capState;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identity = ref.watch(identityProvider).identity;
    final caps = capState.capabilities;
    final textTheme = Theme.of(context).textTheme;

    return ListView(
      padding: AppSpacing.screenPadding,
      children: [
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: const Text('Public LocalExchange ID'),
                subtitle: Text(identity?.publicId ?? 'Unavailable'),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.security_outlined),
                title: const Text('Server Role & Assurance'),
                subtitle: Text(
                  '${caps.roleLabel} • AAL2: ${caps.aalVerified ? 'Verified' : 'Required'}',
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.rule_folder_outlined),
                title: const Text('Server-Verified Moderation Scope'),
                subtitle: Text(
                  'Dispute claiming and resolution active with server-enforced AAL2 (server flags: claim=${caps.canClaimDisputes}, resolve=${caps.canResolveDisputes}).',
                  style: textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        LexSecondaryButton(
          label: 'Recheck Server Capabilities',
          icon: Icons.refresh_rounded,
          onPressed: () =>
              ref.read(moderationCapabilityProvider.notifier).refresh(),
        ),
        const SizedBox(height: AppSpacing.sm),
        LexSecondaryButton(
          label: 'Sign Out',
          icon: Icons.logout_rounded,
          onPressed: () => ref.read(authProvider.notifier).signOut(),
        ),
      ],
    );
  }
}
