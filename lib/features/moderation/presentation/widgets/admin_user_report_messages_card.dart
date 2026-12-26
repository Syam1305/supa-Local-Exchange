import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/widgets/lex_button.dart';
import '../../domain/admin_user_report_detail.dart';
import '../../domain/admin_user_report_messages.dart';

/// Admin-only message inspection card backed strictly by
/// `public.get_admin_user_report_messages(...)` (`D2`, `D3`, `D6`).
///
/// Enforces:
///   - Verified conversation summary presence check.
///   - Explicit UTC lookback (`30` days before submission) and post-report
///     upper bound (`resolved_at` or server inspection time) disclosure.
///   - Mandatory redaction placeholder for deleted messages (`bodyText` ignored
///     when `isDeleted == true`).
///   - No arbitrary date-range pickers, lookback expanders, or deleted recovery.
class AdminUserReportMessagesCard extends StatelessWidget {
  const AdminUserReportMessagesCard({
    super.key,
    required this.conversationSummary,
    required this.messagesPage,
    required this.messages,
    required this.isLoading,
    required this.isLoadingMore,
    this.errorMessage,
    required this.onRetry,
    required this.onLoadOlder,
  });

  final AdminReportConversationSummary? conversationSummary;
  final AdminUserReportMessagesPage? messagesPage;
  final List<AdminUserReportMessage> messages;
  final bool isLoading;
  final bool isLoadingMore;
  final String? errorMessage;
  final VoidCallback onRetry;
  final VoidCallback onLoadOlder;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final summary = conversationSummary;

    if (summary == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Scoped Report Messages', style: textTheme.titleMedium),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'No verified conversation is associated with this report.',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final page = messagesPage;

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
                    'Scoped Report Messages',
                    style: textTheme.titleMedium,
                  ),
                ),
                Text(
                  summary.status,
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'In-window messages: ${summary.totalMessagesCount} (${summary.deletedMessagesCount} deleted / redacted)',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (page != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: page.hasExplicitWindowExclusion
                      ? (isDark
                            ? AppColors.warningContainerDark
                            : AppColors.warningContainerLight)
                      : colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Inspection Window (${page.lookbackDays}-Day Lookback, UTC)',
                      style: textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'From ${formatAdminReportUtcTimestamp(page.windowStart, includeSeconds: true)} to ${formatAdminReportUtcTimestamp(page.windowEnd, includeSeconds: true)} '
                      '(${page.windowEndSource == 'resolved_at' ? 'capped at resolution time' : 'current server inspection time'}).',
                      style: textTheme.bodySmall,
                    ),
                    if (page.windowDisclosure != null &&
                        page.windowDisclosure!.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        page.windowDisclosure!,
                        style: textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            if (isLoading && messages.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (errorMessage != null && messages.isEmpty)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    errorMessage!,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  LexSecondaryButton(
                    label: 'Retry Loading Messages',
                    icon: Icons.refresh_rounded,
                    onPressed: onRetry,
                  ),
                ],
              )
            else if (messages.isEmpty)
              Text(
                'No messages fall within the permitted 30-day lookback and post-report inspection window.',
                style: textTheme.bodySmall,
              )
            else ...[
              for (final msg in messages)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: AppSpacing.xs),
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${msg.senderPublicId} (${msg.senderRoleLabel})',
                              style: textTheme.labelMedium,
                            ),
                          ),
                          Text(
                            formatAdminReportUtcTimestamp(
                              msg.createdAt,
                              includeSeconds: true,
                            ),
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        msg.isDeleted
                            ? '[Message deleted by sender — content redacted]'
                            : (msg.bodyText ?? ''),
                        style: textTheme.bodyMedium?.copyWith(
                          fontStyle: msg.isDeleted
                              ? FontStyle.italic
                              : FontStyle.normal,
                          color: msg.isDeleted
                              ? colorScheme.onSurfaceVariant
                              : colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              if (errorMessage != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  errorMessage!,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
              ],
              if (page != null && page.hasMore) ...[
                const SizedBox(height: AppSpacing.xs),
                LexSecondaryButton(
                  label: isLoadingMore
                      ? 'Loading Older Messages...'
                      : 'Load Older Messages',
                  icon: Icons.history_rounded,
                  onPressed: isLoadingMore ? null : onLoadOlder,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// Formats nullable/non-null timestamps strictly in UTC (never `.toLocal()`)
/// so admin report audit views match Migration #43 UTC serialization regardless
/// of device timezone.
String formatAdminReportUtcTimestamp(
  DateTime? dt, {
  bool includeSeconds = false,
  bool includeUtcSuffix = true,
}) {
  if (dt == null) return '—';
  final utc = dt.toUtc();
  final y = utc.year.toString().padLeft(4, '0');
  final m = utc.month.toString().padLeft(2, '0');
  final d = utc.day.toString().padLeft(2, '0');
  final hh = utc.hour.toString().padLeft(2, '0');
  final mm = utc.minute.toString().padLeft(2, '0');
  final base = includeSeconds
      ? '$y-$m-$d $hh:$mm:${utc.second.toString().padLeft(2, '0')}'
      : '$y-$m-$d $hh:$mm';
  return includeUtcSuffix ? '$base UTC' : base;
}
