import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../domain/admin_user_report_queue.dart';
import 'admin_user_report_messages_card.dart';

/// Compact queue card rendering only fields returned by
/// `public.get_admin_user_reports_queue(...)`.
class AdminUserReportCard extends StatelessWidget {
  const AdminUserReportCard({
    super.key,
    required this.item,
    required this.onTap,
    this.isStartingReview = false,
    this.onStartReview,
  });

  final AdminUserReportQueueItem item;
  final VoidCallback onTap;
  final bool isStartingReview;
  final VoidCallback? onStartReview;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final shortRef = item.id.length > 8 ? item.id.substring(0, 8) : item.id;

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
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
                      'Report #$shortRef',
                      style: textTheme.titleMedium,
                    ),
                  ),
                  _PriorityBadge(priority: item.priority),
                  const SizedBox(width: AppSpacing.xs),
                  _StatusBadge(status: item.status),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                item.category.label,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (item.descriptionPreview.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  item.descriptionPreview,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Reporter: ${item.reporterPublicId}  ->  Reported: ${item.reportedPublicId}',
                style: textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xxs,
                children: [
                  if (item.hasConversationContext)
                    _ContextChip(
                      label: 'Verified Conversation',
                      color: colorScheme.primaryContainer,
                      textColor: colorScheme.onPrimaryContainer,
                    ),
                  if (item.hasAllocationContext)
                    _ContextChip(
                      label: 'Exchange Allocation',
                      color: colorScheme.secondaryContainer,
                      textColor: colorScheme.onSecondaryContainer,
                    ),
                  if (item.hasLinkedDispute)
                    _ContextChip(
                      label: 'Linked Dispute',
                      color: colorScheme.surfaceContainerHighest,
                      textColor: colorScheme.onSurfaceVariant,
                    ),
                  if (item.reviewedByAdminPublicId != null)
                    _ContextChip(
                      label: item.reviewedByMe
                          ? 'Reviewer: You'
                          : 'Reviewer: ${item.reviewedByAdminPublicId}',
                      color: colorScheme.surfaceContainerHighest,
                      textColor: colorScheme.onSurfaceVariant,
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Submitted: ${formatAdminReportUtcTimestamp(item.createdAt)}'
                '${item.resolvedAt != null ? ' • Resolved: ${formatAdminReportUtcTimestamp(item.resolvedAt)}' : ''}',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              if (item.status == AdminUserReportStatus.submitted &&
                  onStartReview != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonalIcon(
                    onPressed: isStartingReview ? null : onStartReview,
                    icon: isStartingReview
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.rate_review_outlined, size: 18),
                    label: Text(
                      isStartingReview ? 'Starting Review...' : 'Start Review',
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PriorityBadge extends StatelessWidget {
  const _PriorityBadge({required this.priority});

  final AdminUserReportPriority priority;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Color bg;
    final Color fg;

    switch (priority) {
      case AdminUserReportPriority.high:
        bg = colorScheme.errorContainer;
        fg = colorScheme.onErrorContainer;
      case AdminUserReportPriority.medium:
        bg = isDark
            ? AppColors.warningContainerDark
            : AppColors.warningContainerLight;
        fg = isDark ? AppColors.warningDark : AppColors.warningLight;
      case AdminUserReportPriority.standard:
        bg = colorScheme.surfaceContainerHighest;
        fg = colorScheme.onSurfaceVariant;
    }

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        priority.label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final AdminUserReportStatus status;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: status.isActive
            ? colorScheme.primaryContainer
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        status.label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: status.isActive
              ? colorScheme.onPrimaryContainer
              : colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _ContextChip extends StatelessWidget {
  const _ContextChip({
    required this.label,
    required this.color,
    required this.textColor,
  });

  final String label;
  final Color color;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: textColor),
      ),
    );
  }
}
