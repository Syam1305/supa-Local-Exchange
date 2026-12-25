import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/money/paise_formatter.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../../core/widgets/non_custodial_banner.dart';
import '../../intents/presentation/widgets/intent_status_badge.dart';
import '../domain/chat_state.dart';
import '../domain/exchange_conversation.dart';
import 'chat_provider.dart';

/// Displays the authenticated participant's active and historical exchange
/// conversations (scoped strictly via server RLS and RPCs).
class ConversationsScreen extends ConsumerWidget {
  const ConversationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(conversationsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Exchange Chats'),
        actions: [
          IconButton(
            tooltip: 'Refresh Chats',
            onPressed: (state.isLoading || state.isRefreshing)
                ? null
                : () => ref.read(conversationsProvider.notifier).refresh(),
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
    ConversationsListState state,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    if (state.isLoading && !state.hasLoaded) {
      return const LexLoadingIndicator(
        message: 'Loading your exchange conversations...',
      );
    }

    if (state.errorMessage != null && state.conversations.isEmpty) {
      return LexErrorState(
        title: 'Could Not Load Chats',
        message: state.errorMessage!,
        onRetry: () => ref.read(conversationsProvider.notifier).refresh(),
      );
    }

    final conversations = state.conversations;

    if (conversations.isEmpty) {
      return Padding(
        padding: AppSpacing.screenPadding,
        child: Column(
          children: [
            const NonCustodialBanner(compact: true),
            Expanded(
              child: LexEmptyState(
                icon: Icons.chat_bubble_outline_rounded,
                title: 'No Exchange Conversations Yet',
                description:
                    'When a Cash ↔ UPI match request is accepted, a private coordination chat opens automatically for both participants.',
                actionLabel: 'View Match Requests',
                onAction: () => context.go(RouteNames.matchesPath),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => ref.read(conversationsProvider.notifier).refresh(),
      child: ListView.separated(
        padding: AppSpacing.screenPadding,
        itemCount: conversations.length + 1,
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
              ],
            );
          }

          final conv = conversations[index - 1];
          return _ConversationCard(
            conversation: conv,
            onTap: () => context.push(RouteNames.chatThreadPathFor(conv.id)),
          );
        },
      ),
    );
  }
}

class _ConversationCard extends StatelessWidget {
  const _ConversationCard({required this.conversation, required this.onTap});

  final ExchangeConversationSummary conversation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final (badgeBg, badgeFg) = conversation.isActive
        ? (colorScheme.primaryContainer, colorScheme.onPrimaryContainer)
        : (colorScheme.surfaceContainerHighest, colorScheme.onSurfaceVariant);

    final preview = conversation.lastMessagePreview;
    final subtitleText = preview != null && preview.isNotEmpty
        ? (conversation.lastMessageFromMe == true ? 'You: $preview' : preview)
        : 'No messages yet • Coordinate your public meeting point';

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
                      '${conversation.counterpartyDisplayName} (${conversation.counterpartyPublicId})',
                      style: textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (conversation.hasUnread) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.primary,
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      child: Text(
                        '${conversation.unreadCount} new',
                        style: textTheme.labelSmall?.copyWith(
                          color: colorScheme.onPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.xxs,
                    ),
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Text(
                      conversation.isActive ? 'Active' : 'Read-only',
                      style: textTheme.labelMedium?.copyWith(
                        color: badgeFg,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                '${PaiseFormatter.formatInr(conversation.allocatedAmountPaise)} • ${conversation.swapRoleLabel}',
                style: textTheme.labelLarge?.copyWith(
                  color: colorScheme.primary,
                ),
              ),
              if (conversation.isCounterpartyBlockedByMe) ...[
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  'Blocked by you',
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.xs),
              Text(
                subtitleText,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                conversation.lastMessageAt != null
                    ? 'Updated ${formatShortDateTime(conversation.lastMessageAt!)}'
                    : 'Opened ${formatShortDateTime(conversation.createdAt)}',
                style: textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
