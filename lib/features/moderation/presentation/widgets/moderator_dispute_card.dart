import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/money/paise_formatter.dart';
import '../../domain/moderator_dispute_queue.dart';
import 'moderator_mfa_gate_view.dart';

/// Compact triage card rendering only fields returned by
/// `public.get_moderator_dispute_queue(...)`.
class ModeratorDisputeCard extends StatelessWidget {
  const ModeratorDisputeCard({
    super.key,
    required this.item,
    required this.onTap,
    this.canClaim = false,
    this.isClaiming = false,
    this.onClaim,
  });

  final ModeratorDisputeQueueItem item;
  final VoidCallback onTap;
  final bool canClaim;
  final bool isClaiming;
  final VoidCallback? onClaim;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final shortRef = item.disputeId.length > 8
        ? item.disputeId.substring(0, 8)
        : item.disputeId;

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
                      'Dispute #$shortRef',
                      style: textTheme.titleMedium,
                    ),
                  ),
                  _StatusChip(
                    label: item.status.label,
                    highlighted: item.status.isActive,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '${PaiseFormatter.formatInr(item.allocatedAmountPaise)} • ${item.reasonCode.label}',
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Cash: ${item.cashProviderPublicId}  |  UPI: ${item.upiProviderPublicId}',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xxs,
                children: [
                  _MetaPill(
                    label: item.isAssignedToMe
                        ? 'Assigned to you'
                        : item.isUnclaimedOpen
                        ? 'Unclaimed • Eligible to claim'
                        : item.isClaimedByAnotherModerator
                        ? 'Claimed by another moderator'
                        : item.status.label,
                    color: item.isAssignedToMe
                        ? colorScheme.primaryContainer
                        : colorScheme.surfaceContainerHighest,
                  ),
                  _MetaPill(
                    label: 'Opened by ${item.openedByRoleLabel}',
                    color: colorScheme.surfaceContainerHighest,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Opened: ${formatModeratorTimestamp(item.createdAt)}'
                '${item.claimedAt != null ? ' • Claimed: ${formatModeratorTimestamp(item.claimedAt)}' : ''}',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              if (canClaim && item.isUnclaimedOpen && onClaim != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonalIcon(
                    onPressed: isClaiming ? null : onClaim,
                    icon: isClaiming
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.assignment_ind_outlined, size: 18),
                    label: Text(isClaiming ? 'Claiming...' : 'Claim Dispute'),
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

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.highlighted});

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: highlighted
            ? colorScheme.errorContainer
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: highlighted
              ? colorScheme.onErrorContainer
              : colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.label, required this.color});

  final String label;
  final Color color;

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
      child: Text(label, style: Theme.of(context).textTheme.bodySmall),
    );
  }
}
