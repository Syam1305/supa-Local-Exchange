import 'package:flutter/material.dart';

import '../../app/theme/app_tokens.dart';

/// Persistent trust & regulatory-clarity reminder reinforcing LocalExchange's
/// strictly non-custodial boundary.
class NonCustodialBanner extends StatelessWidget {
  const NonCustodialBanner({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark
        ? AppColors.warningContainerDark
        : AppColors.warningContainerLight;
    final accentColor = isDark ? AppColors.warningDark : AppColors.warningLight;
    final textTheme = Theme.of(context).textTheme;

    return Semantics(
      container: true,
      label:
          'Non-custodial platform notice. LocalExchange connects peers for offline coordination only and does not hold, verify, or transfer money.',
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.all(compact ? AppSpacing.sm : AppSpacing.md),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: accentColor.withValues(alpha: 0.35)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.shield_outlined, size: 20, color: accentColor),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'Non-custodial coordination only. LocalExchange never holds, escrows, verifies, or transfers cash or UPI funds.',
                style: textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
