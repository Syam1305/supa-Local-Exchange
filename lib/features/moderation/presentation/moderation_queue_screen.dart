import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../auth/presentation/auth_provider.dart';
import '../domain/moderation_state.dart';
import '../domain/moderator_dispute_queue.dart';
import 'moderation_provider.dart';
import 'widgets/moderation_status_banner.dart';
import 'widgets/moderator_dispute_card.dart';

/// Reusable keyset-paginated dispute queue view backed by
/// `public.get_moderator_dispute_queue(...)`.
class ModerationQueueBody extends ConsumerWidget {
  const ModerationQueueBody({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final capState = ref.watch(moderationCapabilityProvider);
    final queueState = ref.watch(moderationQueueProvider);
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    if (capState.isLoading) {
      return const LexLoadingIndicator(message: 'Checking moderator access...');
    }

    if (queueState.isSessionExpired) {
      return ModerationAccessBlockedView(
        icon: Icons.lock_clock_outlined,
        title: 'Session Expired',
        message:
            queueState.errorMessage ??
            queueState.actionErrorMessage ??
            'Your session has expired. Please sign in again.',
        primaryLabel: 'Sign Out to Re-authenticate',
        onPrimaryAction: () => ref.read(authProvider.notifier).signOut(),
      );
    }

    if (queueState.isAccessDenied) {
      return ModerationAccessBlockedView(
        icon: Icons.block_outlined,
        title: 'Queue Access Denied',
        message:
            queueState.errorMessage ??
            queueState.actionErrorMessage ??
            'Moderator access was revoked or requires AAL2 verification.',
        primaryLabel: 'Recheck Access',
        onPrimaryAction: () =>
            ref.read(moderationCapabilityProvider.notifier).refresh(),
        secondaryLabel: 'Return to Home',
        onSecondaryAction: () => context.go(RouteNames.homePath),
      );
    }

    if (!capState.canAccessModeration) {
      return ModerationAccessBlockedView(
        icon: Icons.gpp_maybe_outlined,
        title: 'Moderator Access Unavailable',
        message: capState.requiresMfaStepUp
            ? 'Multi-factor authentication (AAL2) is required before viewing the dispute queue.'
            : (capState.errorMessage ??
                  'Your account does not hold active moderator authorization.'),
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
          child: const ModerationReadOnlyBanner(),
        ),
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            itemCount: ModeratorQueueFilter.values.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.xs),
            itemBuilder: (context, index) {
              final filter = ModeratorQueueFilter.values[index];
              final selected = queueState.filter == filter;
              return FilterChip(
                label: Text(filter.label),
                selected: selected,
                onSelected: queueState.isBusy
                    ? null
                    : (_) => ref
                          .read(moderationQueueProvider.notifier)
                          .setFilter(filter),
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
                            .read(moderationQueueProvider.notifier)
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
                            .read(moderationQueueProvider.notifier)
                            .clearActionFeedback(),
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: _buildQueueContent(
                  context,
                  ref,
                  capState,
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

  Widget _buildQueueContent(
    BuildContext context,
    WidgetRef ref,
    ModerationCapabilityState capState,
    ModerationQueueState queueState,
    TextTheme textTheme,
    ColorScheme colorScheme,
  ) {
    if (queueState.isLoadingInitial && queueState.items.isEmpty) {
      return const LexLoadingIndicator(message: 'Loading dispute queue...');
    }

    if (queueState.errorMessage != null && queueState.items.isEmpty) {
      return LexErrorState(
        title: 'Could Not Load Dispute Queue',
        message: queueState.errorMessage!,
        onRetry: () => ref.read(moderationQueueProvider.notifier).refresh(),
      );
    }

    if (queueState.items.isEmpty) {
      return LexEmptyState(
        icon: Icons.inbox_outlined,
        title: 'No Disputes in ${queueState.filter.label}',
        description:
            'There are no permitted disputes matching "${queueState.filter.label}" right now.',
        actionLabel: 'Refresh Queue',
        onAction: () => ref.read(moderationQueueProvider.notifier).refresh(),
      );
    }

    return RefreshIndicator(
      onRefresh: () => ref.read(moderationQueueProvider.notifier).refresh(),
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
            ModeratorDisputeCard(
              item: item,
              canClaim: capState.capabilities.canClaimDisputes,
              isClaiming: queueState.isClaimingDispute(item.disputeId),
              onClaim: item.isUnclaimedOpen
                  ? () => ref
                        .read(moderationQueueProvider.notifier)
                        .claimDispute(item.disputeId)
                  : null,
              onTap: () => context.push(
                RouteNames.moderationDisputeDetailPathFor(item.disputeId),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          const SizedBox(height: AppSpacing.xs),
          if (queueState.hasMore)
            LexSecondaryButton(
              label: queueState.isLoadingMore
                  ? 'Loading More...'
                  : 'Load Next Page',
              icon: Icons.expand_more_rounded,
              onPressed: queueState.isBusy
                  ? null
                  : () => ref
                        .read(moderationQueueProvider.notifier)
                        .loadNextPage(),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Text(
                'All permitted disputes in "${queueState.filter.label}" loaded.',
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

/// Standalone route screen for `/moderation/queue`.
class ModerationQueueScreen extends ConsumerWidget {
  const ModerationQueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isBusy = ref.watch(moderationQueueProvider.select((s) => s.isBusy));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dispute Queue'),
        actions: [
          IconButton(
            tooltip: 'Refresh queue',
            onPressed: isBusy
                ? null
                : () => ref.read(moderationQueueProvider.notifier).refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: const SafeArea(child: ModerationQueueBody()),
    );
  }
}
