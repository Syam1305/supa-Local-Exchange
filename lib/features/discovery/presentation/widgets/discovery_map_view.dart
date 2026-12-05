import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/money/paise_formatter.dart';
import '../../../intents/domain/liquidity_intent.dart';
import '../../../intents/domain/locality_presets.dart';
import '../../../intents/presentation/widgets/intent_status_badge.dart';
import '../../data/device_location_service.dart';
import '../../domain/compatible_intent_match.dart';
import '../../domain/discovery_zone_cluster.dart';
import '../user_location_controller.dart';
import 'discovery_candidate_action_bar.dart';

/// Builder hook used by [DiscoveryMapView] so widget tests can exercise marker
/// taps, clustering, My Location gating, and defaults without a live GPU map.
typedef DiscoveryMapCanvasBuilder =
    Widget Function({
      required BuildContext context,
      required LocalityPreset centerHub,
      required double initialZoom,
      required List<DiscoveryZoneCluster> clusters,
      required String? selectedZoneKey,
      required bool myLocationEnabled,
      required void Function(DiscoveryZoneCluster cluster) onClusterTap,
      required VoidCallback onMapTap,
      required void Function(GoogleMapController controller) onMapCreated,
    });

/// Default production builder rendering the interactive Google Map.
///
/// [myLocationEnabled] remains strictly `false` until the user explicitly taps
/// the My Location control and grants foreground location consent; Google's
/// built-in MyLocationButton and navigation toolbar always stay disabled.
Widget defaultDiscoveryMapCanvasBuilder({
  required BuildContext context,
  required LocalityPreset centerHub,
  required double initialZoom,
  required List<DiscoveryZoneCluster> clusters,
  required String? selectedZoneKey,
  required bool myLocationEnabled,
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
    // Controlled strictly by explicit user consent; never auto-enabled.
    myLocationEnabled: myLocationEnabled,
    myLocationButtonEnabled: false,
    // Keep external Google Maps navigation/directions disabled.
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

/// Interactive neighborhood discovery map displaying clustered ~1 km zone pins
/// and an opt-in foreground My Location control.
class DiscoveryMapView extends ConsumerStatefulWidget {
  const DiscoveryMapView({
    super.key,
    required this.centerHub,
    required this.radiusMeters,
    required this.items,
    required this.eligibleMyIntents,
    required this.selectedIntentId,
    required this.onSwitchToList,
    this.hasLoaded = true,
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
  final bool hasLoaded;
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

  /// Readable zoom level when the user centers the camera on their device.
  static double zoomForPrecision(LocationPrecisionLevel level) {
    return level == LocationPrecisionLevel.approximate ? 13.8 : 15.0;
  }

  @override
  ConsumerState<DiscoveryMapView> createState() => _DiscoveryMapViewState();
}

class _DiscoveryMapViewState extends ConsumerState<DiscoveryMapView>
    with WidgetsBindingObserver {
  GoogleMapController? _mapController;
  Timer? _initTimeoutTimer;
  bool _mapInitialized = false;
  bool _mapInitTimedOut = false;

  String? _selectedZoneKey;
  int _selectedCandidateIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initTimeoutTimer = Timer(const Duration(seconds: 6), () {
      if (mounted && !_mapInitialized) {
        setState(() => _mapInitTimedOut = true);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final controller = ref.read(userLocationProvider.notifier);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      controller.pauseForBackground();
    } else if (state == AppLifecycleState.resumed) {
      unawaited(controller.handleAppResumed());
    }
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
    WidgetsBinding.instance.removeObserver(this);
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

  void _animateToUserLocation(UserLocationState locState) {
    final snapshot = locState.currentLocation;
    if (snapshot == null || _mapController == null) return;
    final zoom = DiscoveryMapView.zoomForPrecision(locState.precisionLevel);
    unawaited(
      _mapController!.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(
            target: LatLng(snapshot.latitude, snapshot.longitude),
            zoom: zoom,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final clusters = clusterDiscoveryCandidates(widget.items);
    final locState = ref.watch(userLocationProvider);
    final locController = ref.read(userLocationProvider.notifier);

    ref.listen<UserLocationState>(userLocationProvider, (previous, next) {
      if (next.recenterSequence != previous?.recenterSequence &&
          next.currentLocation != null) {
        _animateToUserLocation(next);
      }
    });

    final selectedCluster = _selectedZoneKey == null
        ? null
        : clusters.cast<DiscoveryZoneCluster?>().firstWhere(
            (c) => c?.zoneKey == _selectedZoneKey,
            orElse: () => null,
          );

    final canvasBuilder = ref.watch(discoveryMapCanvasBuilderProvider);
    final hasItemsWithoutCoords = widget.items.isNotEmpty && clusters.isEmpty;
    final isEmptySearch = widget.hasLoaded && widget.items.isEmpty;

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
                  locState.shouldShowBlueDot
                      ? locState.precisionLevel ==
                                LocationPrecisionLevel.approximate
                            ? 'Approximate device location active (local only, never shared) • Zone pins ~1 km'
                            : 'Device location visible to you only (never uploaded) • Zone pins ~1 km'
                      : 'Centered on ${widget.centerHub.areaLabel} • ~1 km zone pins only (no GPS or exact locations)',
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (locState.errorMessage != null) ...[
          const SizedBox(height: AppSpacing.sm),
          _LocationMessageCard(
            state: locState,
            onRetry: () => unawaited(locController.onMyLocationButtonPressed()),
            onOpenAppSettings: () => unawaited(locController.openAppSettings()),
            onOpenLocationSettings: () =>
                unawaited(locController.openLocationSettings()),
            onDismiss: locController.dismissMessage,
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          height: selectedCluster != null ? 440 : 380,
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
                    myLocationEnabled: locState.shouldShowBlueDot,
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
                  left: AppSpacing.sm,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Chip(
                        avatar: const Icon(Icons.layers_outlined, size: 16),
                        label: Text(
                          '${widget.items.length} intent(s) • ${clusters.length} zone(s)',
                        ),
                      ),
                      if (locState.shouldShowBlueDot) ...[
                        const SizedBox(height: AppSpacing.xs),
                        InputChip(
                          key: const ValueKey<String>(
                            'disable_my_location_chip',
                          ),
                          avatar: Icon(
                            Icons.my_location_rounded,
                            size: 16,
                            color: colorScheme.primary,
                          ),
                          label: const Text('My Location On'),
                          deleteButtonTooltipMessage: 'Turn off My Location',
                          onDeleted: () => locController.disable(),
                          onPressed: () => locController.disable(),
                        ),
                      ],
                    ],
                  ),
                ),
                Positioned(
                  top: AppSpacing.sm,
                  right: AppSpacing.sm,
                  child: FloatingActionButton.small(
                    key: const ValueKey<String>('my_location_button'),
                    heroTag: null,
                    tooltip: locState.shouldShowBlueDot
                        ? 'Recenter on My Location'
                        : 'My Location',
                    onPressed: locState.isBusy
                        ? null
                        : () => unawaited(
                            locController.onMyLocationButtonPressed(),
                          ),
                    child: locState.isBusy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            locState.shouldShowBlueDot
                                ? Icons.my_location_rounded
                                : Icons.location_searching_rounded,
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
                  )
                else if (isEmptySearch)
                  Positioned(
                    left: AppSpacing.sm,
                    right: AppSpacing.sm,
                    bottom: AppSpacing.sm,
                    child: Card(
                      elevation: 4,
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'No Compatible Intents Found',
                              style: textTheme.titleSmall,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: AppSpacing.xxs),
                            Text(
                              'Try widening your radius band, adjusting your INR filter, or switching zones.',
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            OutlinedButton.icon(
                              onPressed: widget.onSwitchToList,
                              icon: const Icon(Icons.view_list_rounded),
                              label: const Text('Return to List & Filters'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else if (hasItemsWithoutCoords)
                  Positioned(
                    left: AppSpacing.sm,
                    right: AppSpacing.sm,
                    bottom: AppSpacing.sm,
                    child: Card(
                      elevation: 4,
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Coarse Map Zones Unavailable for loaded results.',
                                style: textTheme.bodySmall,
                              ),
                            ),
                            TextButton(
                              onPressed: widget.onSwitchToList,
                              child: const Text('Switch to List View'),
                            ),
                          ],
                        ),
                      ),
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

class _LocationMessageCard extends StatelessWidget {
  const _LocationMessageCard({
    required this.state,
    required this.onRetry,
    required this.onOpenAppSettings,
    required this.onOpenLocationSettings,
    required this.onDismiss,
  });

  final UserLocationState state;
  final VoidCallback onRetry;
  final VoidCallback onOpenAppSettings;
  final VoidCallback onOpenLocationSettings;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    final String actionLabel;
    final VoidCallback actionCallback;
    switch (state.status) {
      case UserLocationStatus.permissionPermanentlyDenied:
        actionLabel = 'Open Settings';
        actionCallback = onOpenAppSettings;
        break;
      case UserLocationStatus.serviceDisabled:
        actionLabel = 'Location Settings';
        actionCallback = onOpenLocationSettings;
        break;
      default:
        actionLabel = 'Try Again';
        actionCallback = onRetry;
        break;
    }

    return Card(
      color: colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.location_off_outlined,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    state.errorMessage ?? '',
                    style: textTheme.bodySmall,
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss location notice',
                  visualDensity: VisualDensity.compact,
                  onPressed: onDismiss,
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: actionCallback,
                child: Text(actionLabel),
              ),
            ),
          ],
        ),
      ),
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
