import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../../core/widgets/non_custodial_banner.dart';
import '../../intents/presentation/widgets/intent_status_badge.dart';
import '../domain/blocked_user.dart';
import '../domain/trust_state.dart';
import 'trust_provider.dart';

/// Displays only users blocked by the current user (`public.get_my_blocked_users`).
///
/// Never exposes internal database UUIDs or reveals users who blocked the caller.
class BlockedUsersScreen extends ConsumerWidget {
  const BlockedUsersScreen({super.key});

  Future<void> _confirmUnblock(
    BuildContext context,
    WidgetRef ref,
    BlockedUser user,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Unblock User?'),
        content: Text(
          'Unblock ${user.blockedDisplayName} (${user.blockedPublicId})? '
          'Unblocking allows matching and messaging with this user again if both accounts are active.',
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
        .unblockCounterparty(counterpartyPublicId: user.blockedPublicId);
    if (!context.mounted) return;

    if (res != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Unblocked ${user.blockedDisplayName} (${user.blockedPublicId}).',
          ),
        ),
      );
    } else {
      final err = ref.read(blockedUsersProvider).actionErrorMessage;
      if (err != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(err)));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(blockedUsersProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Blocked Users'),
        actions: [
          IconButton(
            tooltip: 'Refresh Blocked Users',
            onPressed: (state.isLoading || state.isRefreshing)
                ? null
                : () => ref.read(blockedUsersProvider.notifier).refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(child: _buildBody(context, ref, state)),
    );
  }

  Widget _buildBody(
    BuildContext context,
    WidgetRef ref,
    BlockedUsersState state,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    if (state.isLoading && !state.hasLoaded) {
      return const LexLoadingIndicator(message: 'Loading blocked users...');
    }

    if (state.errorMessage != null && state.blockedUsers.isEmpty) {
      return LexErrorState(
        title: 'Could Not Load Blocked Users',
        message: state.errorMessage!,
        onRetry: () => ref.read(blockedUsersProvider.notifier).refresh(),
      );
    }

    if (state.blockedUsers.isEmpty) {
      return Padding(
        padding: AppSpacing.screenPadding,
        child: Column(
          children: [
            const NonCustodialBanner(compact: true),
            const Expanded(
              child: LexEmptyState(
                icon: Icons.block_outlined,
                title: 'No Blocked Users',
                description:
                    'Users you block from discovery, match details, or exchange chat will appear here. Blocking hides new matching and messaging while preserving dispute and cancellation options.',
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => ref.read(blockedUsersProvider.notifier).refresh(),
      child: ListView.separated(
        padding: AppSpacing.screenPadding,
        itemCount: state.blockedUsers.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const NonCustodialBanner(compact: true),
                if (state.errorMessage != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    state.errorMessage!,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                    ),
                  ),
                ],
                if (state.actionErrorMessage != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    state.actionErrorMessage!,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                    ),
                  ),
                ],
              ],
            );
          }

          final user = state.blockedUsers[index - 1];
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    backgroundColor: colorScheme.surfaceContainerHighest,
                    child: Icon(
                      Icons.person_off_outlined,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user.blockedDisplayName,
                          style: textTheme.titleMedium,
                        ),
                        const SizedBox(height: AppSpacing.xxs),
                        Text(
                          user.blockedPublicId,
                          style: textTheme.labelMedium?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (user.reason != null && user.reason!.isNotEmpty) ...[
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            'Reason: ${user.reason!}',
                            style: textTheme.bodySmall,
                          ),
                        ],
                        const SizedBox(height: AppSpacing.xxs),
                        Text(
                          'Blocked ${formatShortDateTime(user.createdAt)}',
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(
                        AppSpacing.minTouchTarget,
                        AppSpacing.minTouchTarget,
                      ),
                    ),
                    onPressed: state.isSubmitting
                        ? null
                        : () => _confirmUnblock(context, ref, user),
                    child: const Text('Unblock'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
