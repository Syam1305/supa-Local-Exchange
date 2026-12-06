import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../domain/match_request.dart';

/// Accessible status pill for [MatchRequestRecord] reflecting request and
/// allocation lifecycle, coordination, completion, expiry, and cancellation states.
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
      final alloc = allocation!;
      label = alloc.statusDisplayLabel(nowUtc);
      if (alloc.isExpiredAt(nowUtc)) {
        colors = (
          colorScheme.surfaceContainerHighest,
          colorScheme.onSurfaceVariant,
        );
      } else if (alloc.isCancelled || alloc.isDisputed) {
        colors = (colorScheme.errorContainer, colorScheme.onErrorContainer);
      } else if (alloc.isCompleted) {
        colors = (AppColors.deepPlum, AppColors.chalk);
      } else if (alloc.isInProgress) {
        colors = (
          AppColors.turmericYellow.withValues(alpha: 0.24),
          AppColors.aubergine,
        );
      } else if (alloc.status == 'meeting_confirmed') {
        colors = (
          AppColors.dustyCyan.withValues(alpha: 0.28),
          AppColors.aubergine,
        );
      } else if (alloc.status == 'meeting_proposed') {
        colors = (
          AppColors.turmericYellow.withValues(alpha: 0.16),
          AppColors.deepPlum,
        );
      } else {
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
