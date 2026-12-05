import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../domain/liquidity_intent.dart';

/// Accessible status chip reflecting canonical `liquidity_intents.status`.
class IntentStatusBadge extends StatelessWidget {
  const IntentStatusBadge({super.key, required this.status});

  final IntentStatus status;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final (bg, fg) = switch (status) {
      IntentStatus.active => (
        colorScheme.primaryContainer,
        colorScheme.onPrimaryContainer,
      ),
      IntentStatus.partiallyAllocated => (
        colorScheme.tertiaryContainer,
        colorScheme.onTertiaryContainer,
      ),
      IntentStatus.fullyAllocated => (
        colorScheme.secondaryContainer,
        colorScheme.onSecondaryContainer,
      ),
      IntentStatus.paused => (
        colorScheme.surfaceContainerHighest,
        colorScheme.onSurfaceVariant,
      ),
      IntentStatus.cancelled => (
        colorScheme.errorContainer,
        colorScheme.onErrorContainer,
      ),
      IntentStatus.expired => (
        colorScheme.surfaceContainerHighest,
        colorScheme.onSurfaceVariant,
      ),
      IntentStatus.completed => (
        colorScheme.primaryContainer,
        colorScheme.onPrimaryContainer,
      ),
      IntentStatus.draft => (
        colorScheme.surfaceContainerHighest,
        colorScheme.onSurfaceVariant,
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        status.label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: fg,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Concise deterministic local date formatting without requiring `intl`.
String formatShortDateTime(DateTime dt) {
  final local = dt.toLocal();
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final month = months[local.month - 1];
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '${local.day} $month ${local.year}, $hour:$minute';
}
