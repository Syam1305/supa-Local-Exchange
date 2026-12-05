import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/money/paise_formatter.dart';
import '../../../intents/domain/liquidity_intent.dart';
import '../../../intents/domain/locality_presets.dart';
import '../../../intents/presentation/widgets/intent_status_badge.dart';
import '../../domain/compatible_intent_match.dart';
import '../../domain/discovery_zone_cluster.dart';
import 'discovery_candidate_action_bar.dart';

/// Builder hook used by [DiscoveryMapView] so widget tests can exercise marker
/// taps, clustering, and map defaults without requiring a live GPU map view.
typedef DiscoveryMapCanvasBuilder =
    Widget Function({
      required BuildContext context,
      required LocalityPreset centerHub,
      required double initialZoom,
      required List<DiscoveryZoneCluster> clusters,
      required String? selectedZoneKey,
      required void Function(DiscoveryZoneCluster cluster) onClusterTap,
      required VoidCallback onMapTap,
      required void Function(GoogleMapController controller) onMapCreated,
    });

/// Default production builder rendering the interactive Google Map with GPS,
/// MyLocation button, and navigation map-toolbar strictly disabled.
Widget defaultDiscoveryMapCanvasBuilder({
  required BuildContext context,
  required LocalityPreset centerHub,
  required double initialZoom,
  required List<DiscoveryZoneCluster> clusters,
  required String? selectedZoneKey,
  required void Function(DiscoveryZoneCluster cluster) onClusterTap,
  required VoidCallback onMapTap,
  required void Function(GoogleMapController controller) onMapCreated,
}) {
  final colorScheme = Theme.of(context).colorScheme;
  final markers = clusters.map((cluster) {
    final isSelected = cluster.zoneKey == selectedZoneKey;
    final hue = isSelected
        ? BitmapDescriptor.hueAzure
        : cluster.isCluster
        ? BitmapDescriptor.hueOrange
        : cluster.primaryCandidate.haveType == LiquidityType.cash
        ? BitmapDescriptor.hueGreen
        : BitmapDescriptor.hueViolet;

    final infoTitle = cluster.isCluster
        ? '${cluster.count} compatible intents (${cluster.areaLabel})'
        : '${cluster.primaryCandidate.swapDirectionLabel} (${cluster.areaLabel})';

    return Marker(
      markerId: MarkerId('zone_${cluster.zoneKey}'),
      position: LatLng(cluster.latitude, cluster.longitude),
      icon: BitmapDescriptor.defaultMarkerWithHue(hue),
      infoWindow: InfoWindow(
        title: infoTitle,
        snippet: '${cluster.distanceBand} • Approximate zone',
      ),
      consumeTapEvents: true,
      onTap: () => onClusterTap(cluster),
    );
  }).toSet();

  final circles = clusters
      .map(
        (cluster) => Circle(
          circleId: CircleId('circle_${cluster.zoneKey}'),
          center: LatLng(cluster.latitude, cluster.longitude),
          radius: 650,
          strokeWidth: cluster.zoneKey == selectedZoneKey ? 2 : 1,
          strokeColor: colorScheme.primary.withValues(alpha: 0.45),
          fillColor: colorScheme.primary.withValues(alpha: 0.10),
        ),
      )
      .toSet();

  return GoogleMap(
    key: ValueKey<String>(
      'gmap_${centerHub.id}_${initialZoom.toStringAsFixed(1)}',
    ),
    initialCameraPosition: CameraPosition(
      target: LatLng(centerHub.approxLat, centerHub.approxLng),
      zoom: initialZoom,
    ),
    markers: markers,
    circles: circles,
    // Privacy & boundary guarantees: never request/display GPS or directions.
    myLocationEnabled: false,
    myLocationButtonEnabled: false,
    mapToolbarEnabled: false,
    compassEnabled: true,
    zoomControlsEnabled: true,
    onMapCreated: onMapCreated,
    onTap: (_) => onMapTap(),
  );
}

final discoveryMapCanvasBuilderProvider = Provider<DiscoveryMapCanvasBuilder>(
  (ref) => defaultDiscoveryMapCanvasBuilder,
);

/// Interactive neighborhood discovery map displaying clustered ~1 km zone pins.
class DiscoveryMapView extends ConsumerStatefulWidget {
  const DiscoveryMapView({
    super.key,
    required this.centerHub,
    required this.radiusMeters,
    required this.items,
    required this.eligibleMyIntents,
    required this.selectedIntentId,
    required this.onSwitchToList,
    this.hasMore = false,
    this.isLoadingMore = false,
    this.onLoadMore,
  });

  final LocalityPreset centerHub;
  final int radiusMeters;
  final List<CompatibleIntentCandidate> items;
  final List<LiquidityIntent> eligibleMyIntents;
  final String? selectedIntentId;
  final VoidCallback onSwitchToList;
  final bool hasMore;
  final bool isLoadingMore;
  final VoidCallback? onLoadMore;

  /// Calculates a readable neighborhood-level zoom centered on the zone hub.
  static double zoomForRadius(int radiusMeters) {
    if (radiusMeters <= 1000) return 14.2;
    if (radiusMeters <= 3000) return 13.5;
    if (radiusMeters <= 5000) return 13.0;
    if (radiusMeters <= 10000) return 12.2;
    return 11.2;
  }

  @override
  ConsumerState<DiscoveryMapView> createState() => _DiscoveryMapViewState();
}

class _DiscoveryMapViewState extends ConsumerState<DiscoveryMapView> {
  GoogleMapController? _mapController;
  Timer? _initTimeoutTimer;
  bool _mapInitialized = false;
  bool _mapInitTimedOut = false;

  String? _selectedZoneKey;
  int _selectedCandidateIndex = 0;

  @override
  void initState() {
    super.initState();
    _initTimeoutTimer = Timer(const Duration(seconds: 6), () {
      if (mounted && !_mapInitialized) {
        setState(() => _mapInitTimedOut = true);
      }
    });
  }

  @override
  void didUpdateWidget(covariant DiscoveryMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.centerHub.id != widget.centerHub.id ||
        oldWidget.radiusMeters != widget.radiusMeters) {
      unawaited(
        _mapController?.animateCamera(
          CameraUpdate.newCameraPosition(
            CameraPosition(
              target: LatLng(
                widget.centerHub.approxLat,
                widget.centerHub.approxLng,
              ),
              zoom: DiscoveryMapView.zoomForRadius(widget.radiusMeters),
            ),
          ),
        ),
      );
    }

    if (_selectedZoneKey != null) {
      final clusters = clusterDiscoveryCandidates(widget.items);
      final stillExists = clusters.any((c) => c.zoneKey == _selectedZoneKey);
      if (!stillExists) {
        _selectedZoneKey = null;
        _selectedCandidateIndex = 0;
      }
    }
  }

  @override
  void dispose() {
    _initTimeoutTimer?.cancel();
    _mapController?.dispose();
    super.dispose();
  }

  void _handleMapCreated(GoogleMapController controller) {
    _mapController = controller;
    _initTimeoutTimer?.cancel();
    if (mounted) {
      setState(() {
        _mapInitialized = true;
        _mapInitTimedOut = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final clusters = clusterDiscoveryCandidates(widget.items);

    if (clusters.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            children: [
              Icon(
                Icons.map_outlined,
                size: 40,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Coarse Map Zones Unavailable',
                style: textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'The loaded results do not include coarse zone coordinates yet. Switch to List View to inspect every intent.',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.md),
              OutlinedButton.icon(
                onPressed: widget.onSwitchToList,
                icon: const Icon(Icons.view_list_rounded),
                label: const Text('Switch to List View'),
              ),
            ],
          ),
        ),
      );
    }

    final selectedCluster = _selectedZoneKey == null
        ? null
        : clusters.cast<DiscoveryZoneCluster?>().firstWhere(
            (c) => c?.zoneKey == _selectedZoneKey,
            orElse: () => null,
          );

    final canvasBuilder = ref.watch(discoveryMapCanvasBuilderProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: colorScheme.secondaryContainer.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Row(
            children: [
              Icon(
                Icons.shield_outlined,
                size: 16,
                color: colorScheme.onSecondaryContainer,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  'Centered on ${widget.centerHub.areaLabel} • ~1 km zone pins only (no GPS or exact locations)',
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          height: selectedCluster != null ? 420 : 360,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: Stack(
              children: [
                Positioned.fill(
                  child: canvasBuilder(
                    context: context,
                    centerHub: widget.centerHub,
                    initialZoom: DiscoveryMapView.zoomForRadius(
                      widget.radiusMeters,
                    ),
                    clusters: clusters,
                    selectedZoneKey: _selectedZoneKey,
                    onClusterTap: (cluster) {
                      setState(() {
                        _selectedZoneKey = cluster.zoneKey;
                        _selectedCandidateIndex = 0;
                      });
                    },
                    onMapTap: () {
                      if (_selectedZoneKey != null) {
                        setState(() {
                          _selectedZoneKey = null;
                          _selectedCandidateIndex = 0;
                        });
                      }
                    },
                    onMapCreated: _handleMapCreated,
                  ),
                ),
                if (!_mapInitialized && _mapInitTimedOut)
                  Positioned(
                    top: AppSpacing.sm,
                    left: AppSpacing.sm,
                    right: AppSpacing.sm,
                    child: Card(
                      color: colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        child: Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 18,
                              color: colorScheme.onErrorContainer,
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            Expanded(
                              child: Text(
                                'Map tiles could not load. Verify Android Maps API key in android/key.properties or use List View.',
                                style: textTheme.labelSmall?.copyWith(
                                  color: colorScheme.onErrorContainer,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: widget.onSwitchToList,
                              child: const Text('List View'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  top: AppSpacing.sm,
                  right: AppSpacing.sm,
                  child: Chip(
                    avatar: const Icon(Icons.layers_outlined, size: 16),
                    label: Text(
                      '${widget.items.length} intent(s) • ${clusters.length} zone(s)',
                    ),
                  ),
                ),
                if (selectedCluster != null)
                  Positioned(
                    left: AppSpacing.sm,
                    right: AppSpacing.sm,
                    bottom: AppSpacing.sm,
                    child: _SelectedZoneOverlayCard(
                      cluster: selectedCluster,
                      selectedIndex: _selectedCandidateIndex,
                      eligibleMyIntents: widget.eligibleMyIntents,
                      selectedIntentId: widget.selectedIntentId,
                      onSelectIndex: (index) {
                        setState(() => _selectedCandidateIndex = index);
                      },
                      onClose: () {
                        setState(() {
                          _selectedZoneKey = null;
                          _selectedCandidateIndex = 0;
                        });
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (widget.hasMore && widget.onLoadMore != null) ...[
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: widget.isLoadingMore ? null : widget.onLoadMore,
            icon: const Icon(Icons.expand_more_rounded),
            label: Text(
              widget.isLoadingMore
                  ? 'Loading More Zone Pins...'
                  : 'Load More Results onto Map',
            ),
          ),
        ],
      ],
    );
  }
}

class _SelectedZoneOverlayCard extends StatelessWidget {
  const _SelectedZoneOverlayCard({
    required this.cluster,
    required this.selectedIndex,
    required this.eligibleMyIntents,
    required this.selectedIntentId,
    required this.onSelectIndex,
    required this.onClose,
  });

  final DiscoveryZoneCluster cluster;
  final int selectedIndex;
  final List<LiquidityIntent> eligibleMyIntents;
  final String? selectedIntentId;
  final ValueChanged<int> onSelectIndex;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final clampedIndex = selectedIndex.clamp(0, cluster.candidates.length - 1);
    final candidate = cluster.candidates[clampedIndex];

    return Card(
      elevation: 6,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (cluster.isCluster) ...[
              Text(
                '${cluster.count} compatible intents in this ~1 km zone',
                style: textTheme.labelMedium?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < cluster.candidates.length; i++) ...[
                      ChoiceChip(
                        label: Text(
                          '${cluster.candidates[i].counterpartyPublicId} • '
                          '${PaiseFormatter.formatInr(cluster.candidates[i].availableAmountPaise)}',
                        ),
                        selected: i == clampedIndex,
                        onSelected: (_) => onSelectIndex(i),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
            ],
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${candidate.counterpartyDisplayName} (${candidate.counterpartyPublicId})',
                    style: textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IntentStatusBadge(status: candidate.status),
                IconButton(
                  tooltip: 'Close zone preview',
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            Text(
              'Have ${candidate.haveType.shortLabel} → Needs ${candidate.needType.shortLabel} • '
              '${PaiseFormatter.formatInr(candidate.availableAmountPaise)}',
              style: textTheme.titleSmall?.copyWith(
                color: colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              '${candidate.areaLabel} • ${candidate.distanceBand} • '
              '${candidate.counterpartyReliabilityTier.label}',
              style: textTheme.bodySmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: AppSpacing.sm),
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
