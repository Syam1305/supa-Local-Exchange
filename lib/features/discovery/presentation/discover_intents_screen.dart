import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_tokens.dart';
import '../../../core/money/paise_formatter.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../../core/widgets/lex_text_field.dart';
import '../../../core/widgets/non_custodial_banner.dart';
import '../../intents/domain/intent_validator.dart';
import '../../intents/domain/liquidity_intent.dart';
import '../../intents/domain/locality_presets.dart';
import '../../intents/presentation/intents_provider.dart';
import '../../intents/presentation/widgets/intent_status_badge.dart';
import '../../trust/presentation/widgets/block_counterparty_dialog.dart';
import '../domain/compatible_intent_match.dart';
import '../domain/discovery_state.dart';
import 'discovery_provider.dart';
import 'widgets/discovery_candidate_action_bar.dart';
import 'widgets/discovery_map_view.dart';

/// Toggle mode between list-based discovery and coarse-zone map discovery.
enum DiscoveryViewMode { list, map }

/// Stage 4 Phase 3 & 4 compatible intent discovery screen allowing the user to
/// browse complementary Cash <-> UPI intents and initiate match requests.
class DiscoverIntentsScreen extends ConsumerStatefulWidget {
  const DiscoverIntentsScreen({super.key, this.initialIntentId});

  final String? initialIntentId;

  @override
  ConsumerState<DiscoverIntentsScreen> createState() =>
      _DiscoverIntentsScreenState();
}

class _DiscoverIntentsScreenState extends ConsumerState<DiscoverIntentsScreen> {
  final _minAmountController = TextEditingController();
  final _maxAmountController = TextEditingController();

  String? _selectedIntentId;
  LiquidityType _callerHaveType = LiquidityType.cash;
  late LocalityPreset _selectedHub;
  int _radiusMeters = 5000;
  String? _amountFilterError;
  DiscoveryViewMode _viewMode = DiscoveryViewMode.list;

  @override
  void initState() {
    super.initState();
    _selectedIntentId = widget.initialIntentId;
    final initialState = ref.read(discoveryProvider);
    _selectedHub = initialState.filter.hub;
    _radiusMeters = initialState.filter.radiusMeters;
    _callerHaveType = initialState.filter.callerHaveType;

    Future<void>.microtask(_triggerInitialSearch);
  }

  void _triggerInitialSearch() {
    if (!mounted) return;
    final ownedIntent = _selectedIntentId != null
        ? ref.read(intentsProvider).findById(_selectedIntentId!)
        : null;

    if (ownedIntent != null) {
      _callerHaveType = ownedIntent.haveType;
      _radiusMeters = ownedIntent.discoveryRadiusMeters;
      _selectedHub = LocalityPresets.closestHubFor(
        ownedIntent.areaLabel,
        fallback: _selectedHub,
      );
    }

    _runSearch();
  }

  @override
  void dispose() {
    _minAmountController.dispose();
    _maxAmountController.dispose();
    super.dispose();
  }

  void _runSearch() {
    int? minPaise;
    int? maxPaise;

    final minText = _minAmountController.text.trim();
    if (minText.isNotEmpty) {
      minPaise = PaiseFormatter.tryParseInrToPaise(minText);
      if (minPaise == null || minPaise < IntentValidator.minAmountPaise) {
        setState(() {
          _amountFilterError =
              'Minimum filter must be a valid amount of at least ₹100.';
        });
        return;
      }
    }

    final maxText = _maxAmountController.text.trim();
    if (maxText.isNotEmpty) {
      maxPaise = PaiseFormatter.tryParseInrToPaise(maxText);
      if (maxPaise == null || maxPaise < IntentValidator.minAmountPaise) {
        setState(() {
          _amountFilterError =
              'Maximum filter must be a valid amount of at least ₹100.';
        });
        return;
      }
    }

    if (minPaise != null && maxPaise != null && maxPaise < minPaise) {
      setState(() {
        _amountFilterError =
            'Maximum amount cannot be less than minimum amount.';
      });
      return;
    }

    setState(() => _amountFilterError = null);

    ref
        .read(discoveryProvider.notifier)
        .search(
          filter: DiscoveryFilter(
            myIntentId: _selectedIntentId,
            callerHaveType: _callerHaveType,
            hub: _selectedHub,
            radiusMeters: _radiusMeters,
            minAmountPaise: minPaise,
            maxAmountPaise: maxPaise,
          ),
        );
  }

  @override
  Widget build(BuildContext context) {
    final discoveryState = ref.watch(discoveryProvider);
    final myIntents = ref.watch(intentsProvider).intents;
    final eligibleIntents = myIntents
        .where(
          (i) =>
              (i.status == IntentStatus.active ||
                  i.status == IntentStatus.partiallyAllocated) &&
              i.remainingAmountPaise >= IntentValidator.minAmountPaise,
        )
        .toList(growable: false);

    final effectiveIntentId =
        eligibleIntents.any((i) => i.id == _selectedIntentId)
        ? _selectedIntentId
        : null;

    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Discover Compatible Intents'),
        actions: [
          IconButton(
            tooltip: 'Refresh Discovery',
            onPressed: discoveryState.isLoading ? null : _runSearch,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: AppSpacing.screenPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const NonCustodialBanner(compact: true),
              const SizedBox(height: AppSpacing.md),
              _buildFilterCard(
                context,
                eligibleIntents,
                effectiveIntentId,
                discoveryState.isLoading,
              ),
              const SizedBox(height: AppSpacing.md),
              SegmentedButton<DiscoveryViewMode>(
                segments: const [
                  ButtonSegment<DiscoveryViewMode>(
                    value: DiscoveryViewMode.list,
                    label: Text('List View'),
                    icon: Icon(Icons.view_list_rounded),
                  ),
                  ButtonSegment<DiscoveryViewMode>(
                    value: DiscoveryViewMode.map,
                    label: Text('Map View'),
                    icon: Icon(Icons.map_outlined),
                  ),
                ],
                selected: {_viewMode},
                onSelectionChanged: (selection) {
                  setState(() => _viewMode = selection.first);
                },
              ),
              const SizedBox(height: AppSpacing.md),
              if (discoveryState.isLoading && discoveryState.items.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
                  child: LexLoadingIndicator(
                    message: 'Searching nearby compatible intents...',
                  ),
                )
              else if (discoveryState.errorMessage != null &&
                  discoveryState.items.isEmpty)
                LexErrorState(
                  title: 'Discovery Failed',
                  message: discoveryState.errorMessage!,
                  onRetry: _runSearch,
                )
              else if (_viewMode == DiscoveryViewMode.list &&
                  discoveryState.hasLoaded &&
                  discoveryState.items.isEmpty)
                const LexEmptyState(
                  icon: Icons.manage_search_rounded,
                  title: 'No Compatible Intents Found',
                  description:
                      'Try widening your radius band, adjusting your INR amount filter, or choosing another approximate city zone.',
                )
              else ...[
                if (discoveryState.errorMessage != null) ...[
                  Text(
                    discoveryState.errorMessage!,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                if (_viewMode == DiscoveryViewMode.map)
                  DiscoveryMapView(
                    centerHub: discoveryState.filter.hub,
                    radiusMeters: discoveryState.filter.radiusMeters,
                    items: discoveryState.items,
                    eligibleMyIntents: eligibleIntents,
                    selectedIntentId: effectiveIntentId,
                    hasLoaded: discoveryState.hasLoaded,
                    hasMore: discoveryState.hasMore,
                    isLoadingMore: discoveryState.isLoadingMore,
                    onLoadMore: () =>
                        ref.read(discoveryProvider.notifier).loadMore(),
                    onSwitchToList: () =>
                        setState(() => _viewMode = DiscoveryViewMode.list),
                  )
                else ...[
                  Text(
                    '${discoveryState.items.length} compatible intent(s) found',
                    style: textTheme.titleSmall,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  for (final candidate in discoveryState.items) ...[
                    _CandidateCard(
                      candidate: candidate,
                      eligibleMyIntents: eligibleIntents,
                      selectedIntentId: effectiveIntentId,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  if (discoveryState.hasMore) ...[
                    const SizedBox(height: AppSpacing.xs),
                    LexSecondaryButton(
                      label: discoveryState.isLoadingMore
                          ? 'Loading More...'
                          : 'Load More Results',
                      icon: Icons.expand_more_rounded,
                      onPressed: discoveryState.isLoadingMore
                          ? null
                          : () =>
                                ref.read(discoveryProvider.notifier).loadMore(),
                    ),
                  ],
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterCard(
    BuildContext context,
    List<LiquidityIntent> eligibleIntents,
    String? effectiveIntentId,
    bool isLoading,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Match Filters', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.sm),
            if (eligibleIntents.isNotEmpty) ...[
              DropdownButtonFormField<String?>(
                key: ValueKey<String?>(effectiveIntentId),
                initialValue: effectiveIntentId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Match Against My Intent',
                  prefixIcon: Icon(Icons.swap_vert_circle_outlined),
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Manual direction & zone'),
                  ),
                  for (final intent in eligibleIntents)
                    DropdownMenuItem<String?>(
                      value: intent.id,
                      child: Text(
                        '${intent.swapDirectionLabel} (${PaiseFormatter.formatInr(intent.remainingAmountPaise)})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: isLoading
                    ? null
                    : (val) {
                        setState(() {
                          _selectedIntentId = val;
                          if (val != null) {
                            final chosen = eligibleIntents.firstWhere(
                              (i) => i.id == val,
                            );
                            _callerHaveType = chosen.haveType;
                            _radiusMeters = chosen.discoveryRadiusMeters;
                            _selectedHub = LocalityPresets.closestHubFor(
                              chosen.areaLabel,
                              fallback: _selectedHub,
                            );
                          }
                        });
                      },
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            if (effectiveIntentId == null) ...[
              SegmentedButton<LiquidityType>(
                segments: const [
                  ButtonSegment<LiquidityType>(
                    value: LiquidityType.cash,
                    label: Text('I Have Cash'),
                    icon: Icon(Icons.payments_outlined),
                  ),
                  ButtonSegment<LiquidityType>(
                    value: LiquidityType.upi,
                    label: Text('I Have UPI'),
                    icon: Icon(Icons.qr_code_2_rounded),
                  ),
                ],
                selected: {_callerHaveType},
                onSelectionChanged: isLoading
                    ? null
                    : (selection) {
                        setState(() => _callerHaveType = selection.first);
                      },
              ),
              const SizedBox(height: AppSpacing.sm),
              DropdownButtonFormField<String>(
                key: ValueKey<String>(_selectedHub.id),
                initialValue: _selectedHub.id,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Approximate City Zone',
                  prefixIcon: Icon(Icons.place_outlined),
                ),
                items: LocalityPresets.hubs
                    .map(
                      (hub) => DropdownMenuItem<String>(
                        value: hub.id,
                        child: Text(
                          hub.areaLabel,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(growable: false),
                onChanged: isLoading
                    ? null
                    : (hubId) {
                        if (hubId == null) return;
                        setState(() {
                          _selectedHub = LocalityPresets.hubs.firstWhere(
                            (h) => h.id == hubId,
                          );
                        });
                      },
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            DropdownButtonFormField<int>(
              key: ValueKey<int>(_radiusMeters),
              initialValue: _radiusMeters,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Max Approximate Radius',
                prefixIcon: Icon(Icons.radar_rounded),
              ),
              items: const [
                DropdownMenuItem(
                  value: 1000,
                  child: Text('Within 1 km', overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 3000,
                  child: Text('Within 3 km', overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 5000,
                  child: Text('Within 5 km', overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 10000,
                  child: Text('Within 10 km', overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 25000,
                  child: Text('Within 25 km', overflow: TextOverflow.ellipsis),
                ),
              ],
              onChanged: isLoading
                  ? null
                  : (val) {
                      if (val != null) setState(() => _radiusMeters = val);
                    },
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: LexTextField(
                    label: 'Min Amount (INR)',
                    controller: _minAmountController,
                    hintText: '100',
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    enabled: !isLoading,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: LexTextField(
                    label: 'Max Amount (INR)',
                    controller: _maxAmountController,
                    hintText: 'Optional',
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    enabled: !isLoading,
                  ),
                ),
              ],
            ),
            if (_amountFilterError != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                _amountFilterError!,
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            LexPrimaryButton(
              label: 'Find Compatible Intents',
              icon: Icons.search_rounded,
              isLoading: isLoading,
              onPressed: _runSearch,
            ),
          ],
        ),
      ),
    );
  }
}

class _CandidateCard extends StatelessWidget {
  const _CandidateCard({
    required this.candidate,
    required this.eligibleMyIntents,
    required this.selectedIntentId,
  });

  final CompatibleIntentCandidate candidate;
  final List<LiquidityIntent> eligibleMyIntents;
  final String? selectedIntentId;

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
                    '${candidate.counterpartyDisplayName} (${candidate.counterpartyPublicId})',
                    style: textTheme.titleMedium,
                  ),
                ),
                IntentStatusBadge(status: candidate.status),
                PopupMenuButton<String>(
                  tooltip: 'Safety Options',
                  onSelected: (value) async {
                    if (value != 'block') return;
                    final blocked = await showBlockCounterpartyDialog(
                      context: context,
                      counterpartyPublicId: candidate.counterpartyPublicId,
                      counterpartyDisplayName:
                          candidate.counterpartyDisplayName,
                    );
                    if (blocked != null && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Blocked ${blocked.blockedPublicId}.'),
                        ),
                      );
                    }
                  },
                  itemBuilder: (ctx) => const [
                    PopupMenuItem<String>(
                      value: 'block',
                      child: Row(
                        children: [
                          Icon(Icons.block_outlined),
                          SizedBox(width: AppSpacing.sm),
                          Text('Block User'),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              candidate.swapDirectionLabel,
              style: textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              PaiseFormatter.formatInr(candidate.availableAmountPaise),
              style: textTheme.headlineSmall?.copyWith(
                color: colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
              semanticsLabel: PaiseFormatter.semanticLabelInr(
                candidate.availableAmountPaise,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Row(
              children: [
                const Icon(Icons.place_outlined, size: 16),
                const SizedBox(width: AppSpacing.xxs),
                Expanded(
                  child: Text(
                    '${candidate.areaLabel} • ${candidate.distanceBand}',
                    style: textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              '${candidate.counterpartyReliabilityTier.label} • ${candidate.counterpartyCompletedExchanges} completed • Valid until ${formatShortDateTime(candidate.availableUntil)}',
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.md),
            DiscoveryCandidateActionBar(
              candidate: candidate,
              eligibleMyIntents: eligibleMyIntents,
              selectedIntentId: selectedIntentId,
            ),
          ],
        ),
      ),
    );
  }
}
