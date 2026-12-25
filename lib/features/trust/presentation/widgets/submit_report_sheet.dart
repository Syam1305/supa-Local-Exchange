import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/widgets/lex_button.dart';
import '../../domain/user_report.dart';
import '../trust_provider.dart';

/// Opens a reusable modal bottom sheet to submit a safety report against a
/// counterparty inside a verified shared allocation or conversation context.
Future<SubmittedReportSummary?> showSubmitReportSheet({
  required BuildContext context,
  required String reportedPublicId,
  required String counterpartyDisplayName,
  String? allocationId,
  String? conversationId,
}) {
  return showModalBottomSheet<SubmittedReportSummary>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // BottomSheet drag handlers call Navigator.pop directly, bypassing PopScope;
    // disable drag-to-dismiss so in-flight submissions cannot be swiped away.
    enableDrag: false,
    builder: (ctx) => SubmitReportSheet(
      reportedPublicId: reportedPublicId,
      counterpartyDisplayName: counterpartyDisplayName,
      allocationId: allocationId,
      conversationId: conversationId,
    ),
  );
}

/// Reusable safety reporting bottom sheet displaying the 6 backend categories,
/// enforcing description constraints (10–2000 chars), blocking double-taps,
/// and never permitting arbitrary evidence URLs.
class SubmitReportSheet extends ConsumerStatefulWidget {
  const SubmitReportSheet({
    super.key,
    required this.reportedPublicId,
    required this.counterpartyDisplayName,
    this.allocationId,
    this.conversationId,
  });

  final String reportedPublicId;
  final String counterpartyDisplayName;
  final String? allocationId;
  final String? conversationId;

  @override
  ConsumerState<SubmitReportSheet> createState() => _SubmitReportSheetState();
}

class _SubmitReportSheetState extends ConsumerState<SubmitReportSheet> {
  final _formKey = GlobalKey<FormState>();
  final _descriptionController = TextEditingController();
  ReportCategory _selectedCategory = ReportCategory.noShow;
  SubmittedReportSummary? _submittedSummary;
  late bool _tracksActiveProviderState;

  @override
  void initState() {
    super.initState();
    final initialState = ref.read(reportSubmissionProvider);
    _tracksActiveProviderState = initialState.isSubmitting;
    if (!initialState.isSubmitting) {
      Future<void>.microtask(() {
        if (mounted && !ref.read(reportSubmissionProvider).isSubmitting) {
          ref.read(reportSubmissionProvider.notifier).clear();
        }
      });
    }
  }

  @override
  void dispose() {
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (ref.read(reportSubmissionProvider).isSubmitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (!_tracksActiveProviderState) {
      setState(() => _tracksActiveProviderState = true);
    }

    final result = await ref
        .read(reportSubmissionProvider.notifier)
        .submitReport(
          reportedPublicId: widget.reportedPublicId,
          category: _selectedCategory,
          description: _descriptionController.text,
          allocationId: widget.allocationId,
          conversationId: widget.conversationId,
        );

    if (result != null && mounted) {
      setState(() => _submittedSummary = result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final submissionState = ref.watch(reportSubmissionProvider);
    final isSubmitting = submissionState.isSubmitting;
    final submittedSummary =
        _submittedSummary ??
        (_tracksActiveProviderState ? submissionState.lastSubmitted : null);
    final visibleError = _tracksActiveProviderState
        ? submissionState.errorMessage
        : null;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    if (submittedSummary != null) {
      return PopScope(
        canPop: !isSubmitting,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.md + bottomInset,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.check_circle_outline_rounded,
                    color: colorScheme.primary,
                    size: 28,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'Report Submitted',
                      style: textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Thank you. Your report regarding ${submittedSummary.reportedPublicId} (${submittedSummary.category.label}) has been recorded for safety review. Reports are confidential and other users cannot view your submission.',
                style: textTheme.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.lg),
              LexPrimaryButton(
                label: 'Done',
                onPressed: () => Navigator.of(context).pop(submittedSummary),
              ),
            ],
          ),
        ),
      );
    }

    return PopScope(
      canPop: !isSubmitting,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md + bottomInset,
        ),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('Report User', style: textTheme.titleLarge),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: isSubmitting
                          ? null
                          : () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Reporting ${widget.counterpartyDisplayName} (${widget.reportedPublicId})',
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Text(
                    'Reports are confidential and reviewed by platform safety reviewers. Do not include external links, phone numbers, or UPI IDs.',
                    style: textTheme.bodySmall,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text('Select Category', style: textTheme.labelLarge),
                const SizedBox(height: AppSpacing.xs),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final category in ReportCategory.values)
                      ChoiceChip(
                        label: Text(category.label),
                        selected: _selectedCategory == category,
                        onSelected: isSubmitting
                            ? null
                            : (selected) {
                                if (!selected) return;
                                setState(() => _selectedCategory = category);
                              },
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  _selectedCategory.helperDescription,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                TextFormField(
                  controller: _descriptionController,
                  enabled: !isSubmitting,
                  minLines: 3,
                  maxLines: 5,
                  maxLength: ReportValidator.maxDescriptionLength,
                  validator: ReportValidator.validateDescription,
                  decoration: const InputDecoration(
                    labelText: 'What happened? (10–2000 characters)',
                    hintText:
                        'Describe the factual incident clearly (minimum 10 characters).',
                    alignLabelWithHint: true,
                  ),
                ),
                if (visibleError != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    visibleError,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                    ),
                  ),
                ],
                if (isSubmitting) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'Submitting safety report...',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.md),
                LexPrimaryButton(
                  label: 'Submit Safety Report',
                  icon: Icons.flag_outlined,
                  isLoading: isSubmitting,
                  onPressed: _submit,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
