import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../../core/widgets/non_custodial_banner.dart';
import '../../chat/presentation/chat_provider.dart';
import '../../identity/presentation/identity_provider.dart';
import '../../intents/presentation/intents_provider.dart';
import '../../matching/presentation/matches_provider.dart';

/// Stage 4 Phase 4 Home screen showing provisioned identity, intents summary,
/// discovery shortcut, and match request status.
class HomePlaceholderScreen extends ConsumerWidget {
  const HomePlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identity = ref.watch(identityProvider).identity;
    final intentsState = ref.watch(intentsProvider);
    final matchesState = ref.watch(matchesProvider);
    final unreadChats = ref.watch(
      conversationsProvider.select((s) => s.totalUnreadCount),
    );
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('LocalExchange')),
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
                      Text(
                        'Home — Authenticated Shell',
                        style: textTheme.titleMedium,
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      if (identity != null) ...[
                        Text(
                          'Welcome, ${identity.displayName} (${identity.publicId}) • ${identity.preferredCity}',
                          style: textTheme.bodyMedium,
                        ),
                        const SizedBox(height: AppSpacing.xxs),
                      ],
                      Text(
                        'Open intents: ${intentsState.openCount} • Incoming requests: ${matchesState.incomingPending.length}. Manage Cash ↔ UPI intents, discover peers, and confirm non-custodial matches.',
                        style: textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              LexPrimaryButton(
                label: 'Create Liquidity Intent',
                icon: Icons.add_rounded,
                onPressed: () => context.push(RouteNames.intentCreatePath),
              ),
              const SizedBox(height: AppSpacing.sm),
              LexSecondaryButton(
                label: 'Manage My Intents',
                icon: Icons.swap_vert_circle_outlined,
                onPressed: () => context.go(RouteNames.intentsPath),
              ),
              const SizedBox(height: AppSpacing.sm),
              LexSecondaryButton(
                label: 'Discover Compatible Intents',
                icon: Icons.manage_search_rounded,
                onPressed: () => context.push(RouteNames.discoverPath),
              ),
              const SizedBox(height: AppSpacing.sm),
              LexSecondaryButton(
                label:
                    'Match Requests (${matchesState.incomingPending.length} incoming)',
                icon: Icons.handshake_outlined,
                onPressed: () => context.go(RouteNames.matchesPath),
              ),
              const SizedBox(height: AppSpacing.sm),
              LexSecondaryButton(
                label: unreadChats > 0
                    ? 'Exchange Chats ($unreadChats unread)'
                    : 'Exchange Chats',
                icon: Icons.chat_bubble_outline_rounded,
                onPressed: () => context.push(RouteNames.conversationsPath),
              ),
              const SizedBox(height: AppSpacing.md),
              const LexEmptyState(
                icon: Icons.explore_outlined,
                title: 'Offline Coordination Ready',
                description:
                    'Accepted match requests reserve capacity atomically on both intents. Propose a public meeting point, get peer approval, and confirm completion independently offline.',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
