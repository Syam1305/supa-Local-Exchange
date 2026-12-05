import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/money/paise_formatter.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../../core/widgets/non_custodial_banner.dart';
import '../domain/liquidity_intent.dart';
import 'intents_provider.dart';
import 'widgets/intent_status_badge.dart';

/// Step 4B: Lists only the authenticated user's own liquidity intents with
/// loading, empty, error, refresh, and navigation to Create / Details.
class MyIntentsScreen extends ConsumerWidget {
  const MyIntentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(intentsProvider);
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('My Liquidity Intents'),
        actions: [
          IconButton(
            tooltip: 'Refresh Intents',
            onPressed: state.isLoading
                ? null
                : () => ref.read(intentsProvider.notifier).refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(child: _buildBody(context, ref, state, textTheme)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push(RouteNames.intentCreatePath),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New Intent'),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    WidgetRef ref,
    dynamic state,
    TextTheme textTheme,
  ) {
    if (state.isLoading && !state.hasLoaded) {
      return const LexLoadingIndicator(
        message: 'Loading your liquidity intents...',
      );
    }

    if (state.errorMessage != null && state.intents.isEmpty) {
      return LexErrorState(
        title: 'Could Not Load Intents',
        message: state.errorMessage!,
        onRetry: () => ref.read(intentsProvider.notifier).refresh(),
      );
    }

    if (state.intents.isEmpty) {
      return Padding(
        padding: AppSpacing.screenPadding,
        child: Column(
          children: [
            const NonCustodialBanner(compact: true),
            Expanded(
              child: LexEmptyState(
                icon: Icons.swap_vert_circle_outlined,
                title: 'No Liquidity Intents Yet',
                description:
                    'Create a Cash ↔ UPI intent with your preferred amount and approximate area. Discovery and matching arrive in Phase 3.',
                actionLabel: 'Create Liquidity Intent',
                onAction: () => context.push(RouteNames.intentCreatePath),
              ),
            ),
          ],
        ),
      );
    }

    final intents = state.intents as List<LiquidityIntent>;
    return RefreshIndicator(
      onRefresh: () => ref.read(intentsProvider.notifier).refresh(),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md,
          88,
        ),
        itemCount: intents.length + 1,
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
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.xs),
                LexPrimaryButton(
                  label: 'Create Liquidity Intent',
                  icon: Icons.add_rounded,
                  onPressed: () => context.push(RouteNames.intentCreatePath),
                ),
              ],
            );
          }

          final intent = intents[index - 1];
          return _IntentSummaryCard(
            intent: intent,
            onTap: () =>
                context.push(RouteNames.intentDetailPathFor(intent.id)),
          );
        },
      ),
    );
  }
}

class _IntentSummaryCard extends StatelessWidget {
  const _IntentSummaryCard({required this.intent, required this.onTap});

  final LiquidityIntent intent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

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
                      intent.swapDirectionLabel,
                      style: textTheme.titleMedium,
                    ),
                  ),
                  IntentStatusBadge(status: intent.status),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                PaiseFormatter.formatInr(intent.requestedAmountPaise),
                style: textTheme.headlineSmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w700,
                ),
                semanticsLabel: PaiseFormatter.semanticLabelInr(
                  intent.requestedAmountPaise,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  const Icon(Icons.place_outlined, size: 16),
                  const SizedBox(width: AppSpacing.xxs),
                  Expanded(
                    child: Text(intent.areaLabel, style: textTheme.bodyMedium),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                'Created ${formatShortDateTime(intent.createdAt)} • Remaining ${PaiseFormatter.formatInr(intent.remainingAmountPaise)}',
                style: textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
