import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../domain/match_request.dart';

/// Accessible status pill for [MatchRequestRecord] reflecting request and
/// allocation expiry/cancellation states accurately.
class MatchStatusBadge extends StatelessWidget {
  const MatchStatusBadge({
    super.key,
    required this.status,
    this.allocation,
    this.isOverduePending = false,
  });

  final MatchRequestStatus status;
  final MatchAllocationSummary? allocation;
  final bool isOverduePending;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final nowUtc = DateTime.now().toUtc();

    final String label;
    final (Color, Color) colors;

    if (isOverduePending || status == MatchRequestStatus.expired) {
      label = 'Expired';
      colors = (
        colorScheme.surfaceContainerHighest,
        colorScheme.onSurfaceVariant,
      );
    } else if (status == MatchRequestStatus.convertedToAllocation &&
        allocation != null) {
      if (allocation!.isExpiredAt(nowUtc)) {
        label = 'Hold Expired';
        colors = (
          colorScheme.surfaceContainerHighest,
          colorScheme.onSurfaceVariant,
        );
      } else if (allocation!.isCancelled) {
        label = 'Cancelled';
        colors = (colorScheme.errorContainer, colorScheme.onErrorContainer);
      } else {
        label = 'Reserved Hold';
        colors = (colorScheme.primaryContainer, colorScheme.onPrimaryContainer);
      }
    } else {
      label = status.label;
      colors = switch (status) {
        MatchRequestStatus.pending => (
          colorScheme.tertiaryContainer,
          colorScheme.onTertiaryContainer,
        ),
        MatchRequestStatus.convertedToAllocation => (
          colorScheme.primaryContainer,
          colorScheme.onPrimaryContainer,
        ),
        MatchRequestStatus.declined => (
          colorScheme.errorContainer,
          colorScheme.onErrorContainer,
        ),
        MatchRequestStatus.withdrawn => (
          colorScheme.surfaceContainerHighest,
          colorScheme.onSurfaceVariant,
        ),
        MatchRequestStatus.expired => (
          colorScheme.surfaceContainerHighest,
          colorScheme.onSurfaceVariant,
        ),
      };
    }

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: colors.$1,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: colors.$2,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
