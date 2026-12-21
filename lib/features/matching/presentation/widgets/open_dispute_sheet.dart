import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/money/paise_formatter.dart';
import '../../../../core/widgets/lex_button.dart';
import '../../domain/exchange_dispute.dart';
import '../../domain/match_request.dart';
import '../matches_provider.dart';

/// Modal bottom sheet enabling an exchange participant to open a dispute
/// on a `meeting_confirmed` or `in_progress` allocation without auto-releasing
/// liquidity or applying automatic penalties.
class OpenDisputeSheet extends ConsumerStatefulWidget {
  const OpenDisputeSheet({
    super.key,
    required this.record,
    required this.allocation,
  });

  final MatchRequestRecord record;
  final MatchAllocationSummary allocation;

  @override
  ConsumerState<OpenDisputeSheet> createState() => _OpenDisputeSheetState();
}

class _OpenDisputeSheetState extends ConsumerState<OpenDisputeSheet> {
  final _formKey = GlobalKey<FormState>();
  final _descriptionController = TextEditingController();

  late DisputeReasonCode _selectedReason;
  String? _localError;

  @override
  void initState() {
    super.initState();
    _selectedReason = widget.allocation.isInProgress
        ? DisputeReasonCode.counterpartyUnresponsiveAfterConfirmation
        : DisputeReasonCode.counterpartyNoShow;
  }

  @override
  void dispose() {
    _localError = null;
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (ref.read(matchesProvider).isSubmitting) return;
    setState(() {
      _localError = null;
    });
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final normalized = DisputeValidator.normalizeDescription(
      _descriptionController.text,
    );

    final updated = await ref
        .read(matchesProvider.notifier)
        .openExchangeDispute(
          allocationId: widget.allocation.id,
          reasonCode: _selectedReason,
          description: normalized,
          onError: (message) {
            if (!mounted) return;
            setState(() {
              _localError = message;
            });
          },
        );

    if (updated != null && mounted) {
      Navigator.of(context).pop(updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isSubmitting = ref.watch(
      matchesProvider.select((s) => s.isSubmitting),
    );
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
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
                    child: Text(
                      'Open Exchange Dispute',
                      style: textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: isSubmitting
                        ? null
                        : () {
                            setState(() {
                              _localError = null;
                            });
                            Navigator.of(context).pop();
                          },
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Hold: ${PaiseFormatter.formatInr(widget.allocation.allocatedAmountPaise)} with ${widget.record.counterpartyPublicId}',
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Text(
                  'Opening a dispute freezes this availability hold, sets session chat to read-only, disables completion confirmation, and sends the case to human moderation. Reserved capacity is not released or completed automatically.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              DropdownButtonFormField<DisputeReasonCode>(
                initialValue: _selectedReason,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Dispute Reason',
                ),
                items: [
                  for (final reason in DisputeReasonCode.values)
                    DropdownMenuItem<DisputeReasonCode>(
                      value: reason,
                      child: Text(reason.label),
                    ),
                ],
                onChanged: isSubmitting
                    ? null
                    : (value) {
                        if (value == null) return;
                        setState(() {
                          _selectedReason = value;
                          _localError = null;
                        });
                      },
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                _selectedReason.helperDescription,
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.md),
              TextFormField(
                controller: _descriptionController,
                enabled: !isSubmitting,
                minLines: 3,
                maxLines: 5,
                maxLength: 2000,
                validator: DisputeValidator.validateDescription,
                decoration: const InputDecoration(
                  labelText: 'What happened? (10–2000 characters)',
                  hintText:
                      'Describe factual timeline, venue status, or confirmation mismatch without sharing phone numbers or UPI IDs.',
                  alignLabelWithHint: true,
                ),
              ),
              if (_localError != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  _localError!,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              LexPrimaryButton(
                label: 'Submit Dispute for Review',
                icon: Icons.gavel_outlined,
                isLoading: isSubmitting,
                onPressed: isSubmitting ? null : _submit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
