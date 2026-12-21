import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/widgets/lex_button.dart';
import '../../domain/moderator_dispute_action.dart';

typedef ModeratorResolveSubmitCallback =
    Future<({bool success, String? errorMessage})> Function(
      ModeratorResolutionOutcome outcome,
      String resolutionSummary,
    );

/// Scoped bottom sheet for resolving an assigned dispute using only backend-
/// permitted outcomes (`resolved_completed` or `resolved_cancelled`) after
/// explicit human moderator confirmation.
class ModeratorResolveSheet extends StatefulWidget {
  const ModeratorResolveSheet({
    super.key,
    required this.disputeId,
    required this.amountFormatted,
    required this.onSubmit,
  });

  final String disputeId;
  final String amountFormatted;
  final ModeratorResolveSubmitCallback onSubmit;

  @override
  State<ModeratorResolveSheet> createState() => _ModeratorResolveSheetState();
}

class _ModeratorResolveSheetState extends State<ModeratorResolveSheet> {
  final _formKey = GlobalKey<FormState>();
  final _summaryController = TextEditingController();
  ModeratorResolutionOutcome? _selectedOutcome;
  bool _isSubmitting = false;
  String? _outcomeError;
  String? _submitError;

  @override
  void dispose() {
    _summaryController.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    if (_isSubmitting) return;
    final outcomeErr = ModeratorResolutionValidator.validateOutcome(
      _selectedOutcome,
    );
    final formValid = _formKey.currentState?.validate() ?? false;
    setState(() {
      _outcomeError = outcomeErr;
      _submitError = null;
    });
    if (outcomeErr != null || !formValid || _selectedOutcome == null) {
      return;
    }

    final outcome = _selectedOutcome!;
    final normalizedSummary = ModeratorResolutionValidator.normalizeSummary(
      _summaryController.text,
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text('Confirm ${outcome.label}?'),
          content: Text(
            'This will finalize dispute #${_shortId(widget.disputeId)} (${widget.amountFormatted}) as "${outcome.shortLabel}".\n\n'
            '${outcome.description}\n\n'
            'This action is audit-logged and irreversible via this interface.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Back'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Confirm Resolution'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _isSubmitting = true;
      _submitError = null;
    });

    final result = await widget.onSubmit(outcome, normalizedSummary);
    if (!mounted) return;

    if (result.success) {
      Navigator.of(context).pop(true);
      return;
    }

    setState(() {
      _isSubmitting = false;
      _submitError =
          result.errorMessage ?? 'Could not resolve this dispute right now.';
    });
  }

  String _shortId(String id) => id.length > 8 ? id.substring(0, 8) : id;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.lg + bottomInset,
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
                    child: Text(
                      'Resolve Dispute #${_shortId(widget.disputeId)}',
                      style: textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _isSubmitting
                        ? null
                        : () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              Text(
                'Select one permitted outcome and provide an objective explanation (10–2000 characters).',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text('Resolution Outcome', style: textTheme.labelLarge),
              const SizedBox(height: AppSpacing.xs),
              for (final option in ModeratorResolutionOutcome.values)
                Card(
                  margin: const EdgeInsets.only(bottom: AppSpacing.xs),
                  color: _selectedOutcome == option
                      ? colorScheme.primaryContainer.withValues(alpha: 0.45)
                      : null,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    onTap: _isSubmitting
                        ? null
                        : () => setState(() {
                            _selectedOutcome = option;
                            _outcomeError = null;
                            _submitError = null;
                          }),
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            _selectedOutcome == option
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                            color: _selectedOutcome == option
                                ? colorScheme.primary
                                : colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(option.label, style: textTheme.titleSmall),
                                const SizedBox(height: 2),
                                Text(
                                  option.description,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (_outcomeError != null) ...[
                Text(
                  _outcomeError!,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
              const SizedBox(height: AppSpacing.sm),
              TextFormField(
                controller: _summaryController,
                enabled: !_isSubmitting,
                minLines: 3,
                maxLines: 5,
                maxLength: ModeratorResolutionValidator.maxSummaryLength,
                decoration: const InputDecoration(
                  labelText: 'Resolution Explanation',
                  hintText:
                      'Summarize evidence reviewed (e.g., timeline confirmations, venue approval, chat record).',
                  border: OutlineInputBorder(),
                ),
                validator: ModeratorResolutionValidator.validateSummary,
                onChanged: (_) {
                  if (_submitError != null) {
                    setState(() => _submitError = null);
                  }
                },
              ),
              if (_submitError != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Text(
                    _submitError!,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              LexPrimaryButton(
                label: _isSubmitting
                    ? 'Submitting Resolution...'
                    : 'Submit Resolution',
                icon: Icons.gavel_rounded,
                isLoading: _isSubmitting,
                onPressed: _isSubmitting ? null : _handleSubmit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
