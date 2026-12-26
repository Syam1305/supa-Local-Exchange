import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/widgets/lex_button.dart';
import '../../domain/admin_user_report_action.dart';

typedef AdminReportResolveSubmitCallback =
    Future<({bool success, String? errorMessage})> Function(
      AdminUserReportOutcome outcome,
      String resolutionNotes,
    );

/// Admin-only bottom sheet for resolving a user report using strictly
/// backend-permitted outcomes (`resolved_action_taken` or `resolved_dismissed`)
/// with explicit confirmation and generic reporter notification disclosure (`D4`).
class AdminUserReportResolveSheet extends StatefulWidget {
  const AdminUserReportResolveSheet({
    super.key,
    required this.reportId,
    required this.onSubmit,
  });

  final String reportId;
  final AdminReportResolveSubmitCallback onSubmit;

  @override
  State<AdminUserReportResolveSheet> createState() =>
      _AdminUserReportResolveSheetState();
}

class _AdminUserReportResolveSheetState
    extends State<AdminUserReportResolveSheet> {
  final _formKey = GlobalKey<FormState>();
  final _notesController = TextEditingController();
  AdminUserReportOutcome? _selectedOutcome;
  bool _isSubmitting = false;
  String? _outcomeError;
  String? _submitError;

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  String _shortId(String id) => id.length > 8 ? id.substring(0, 8) : id;

  Future<void> _handleSubmit() async {
    if (_isSubmitting) return;
    final outcomeErr = AdminUserReportResolveValidator.validateOutcome(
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
    final normalizedNotes = AdminUserReportResolveValidator.normalizeNotes(
      _notesController.text,
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text('Confirm ${outcome.label}?'),
          content: Text(
            'This will resolve report #${_shortId(widget.reportId)} as "${outcome.label}".\n\n'
            'The reporter will receive a generic status update only. Internal resolution notes and evidence remain private to administrators and are never included in notifications.',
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

    final result = await widget.onSubmit(outcome, normalizedNotes);
    if (!mounted) return;

    if (result.success) {
      Navigator.of(context).pop(true);
      return;
    }

    setState(() {
      _isSubmitting = false;
      _submitError =
          result.errorMessage ?? 'Could not resolve this report right now.';
    });
  }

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
                      'Resolve Report #${_shortId(widget.reportId)}',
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
                'Select one permitted resolution outcome and record objective internal admin notes (10–2000 characters).',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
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
                  'Privacy Notice (D4): Only a generic status notification ("Action taken." or "No action taken.") is queued for the reporter. Internal notes and evidence are never shared.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text('Resolution Outcome', style: textTheme.labelLarge),
              const SizedBox(height: AppSpacing.xs),
              for (final option in AdminUserReportOutcome.values)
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
                controller: _notesController,
                enabled: !_isSubmitting,
                minLines: 3,
                maxLines: 5,
                maxLength: AdminUserReportResolveValidator.maxNotesLength,
                decoration: const InputDecoration(
                  labelText: 'Internal Resolution Notes',
                  hintText:
                      'Summarize verified evidence, scoped chat context, and rationale (10–2000 chars).',
                  border: OutlineInputBorder(),
                ),
                validator: AdminUserReportResolveValidator.validateNotes,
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
