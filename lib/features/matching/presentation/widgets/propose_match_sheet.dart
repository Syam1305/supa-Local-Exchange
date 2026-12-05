import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/money/paise_formatter.dart';
import '../../../../core/widgets/lex_button.dart';
import '../../../../core/widgets/lex_text_field.dart';
import '../../../discovery/domain/compatible_intent_match.dart';
import '../../../intents/domain/intent_validator.dart';
import '../../../intents/domain/liquidity_intent.dart';
import '../matches_provider.dart';

/// Modal sheet allowing a user to propose a match against a compatible
/// discovered intent using one of their own eligible opposite-side intents.
class ProposeMatchSheet extends ConsumerStatefulWidget {
  const ProposeMatchSheet({
    super.key,
    required this.candidate,
    required this.compatibleMyIntents,
    this.preselectedIntentId,
  });

  final CompatibleIntentCandidate candidate;
  final List<LiquidityIntent> compatibleMyIntents;
  final String? preselectedIntentId;

  @override
  ConsumerState<ProposeMatchSheet> createState() => _ProposeMatchSheetState();
}

class _ProposeMatchSheetState extends ConsumerState<ProposeMatchSheet> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();

  late LiquidityIntent _selectedMyIntent;
  String? _localError;

  @override
  void initState() {
    super.initState();
    _selectedMyIntent = widget.compatibleMyIntents.firstWhere(
      (i) => i.id == widget.preselectedIntentId,
      orElse: () => widget.compatibleMyIntents.first,
    );
    _prefillSuggestedAmount();
  }

  void _prefillSuggestedAmount() {
    final maxAllowedPaise = min(
      _selectedMyIntent.remainingAmountPaise,
      widget.candidate.availableAmountPaise,
    );
    final whole = maxAllowedPaise ~/ PaiseFormatter.paisePerRupee;
    final frac = maxAllowedPaise % PaiseFormatter.paisePerRupee;
    _amountController.text = frac == 0
        ? '$whole'
        : '$whole.${frac.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  int get _maxAllowedPaise => min(
    _selectedMyIntent.remainingAmountPaise,
    widget.candidate.availableAmountPaise,
  );

  Future<void> _submit() async {
    ref.read(matchesProvider.notifier).clearError();
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final paise = PaiseFormatter.tryParseInrToPaise(_amountController.text);
    if (paise == null ||
        paise < IntentValidator.minAmountPaise ||
        paise > _maxAllowedPaise) {
      setState(() {
        _localError =
            'Enter between ₹100 and ${PaiseFormatter.formatInr(_maxAllowedPaise)}.';
      });
      return;
    }

    setState(() => _localError = null);
    final created = await ref
        .read(matchesProvider.notifier)
        .sendMatchRequest(
          requesterIntentId: _selectedMyIntent.id,
          targetIntentId: widget.candidate.intentId,
          proposedAmountPaise: paise,
        );

    if (!mounted || created == null) return;
    Navigator.of(context).pop(created);
  }

  @override
  Widget build(BuildContext context) {
    final matchesState = ref.watch(matchesProvider);
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final errorMsg = _localError ?? matchesState.errorMessage;

    return Padding(
      padding: EdgeInsets.only(
        left: AppSpacing.md,
        right: AppSpacing.md,
        top: AppSpacing.md,
        bottom: MediaQuery.of(context).viewInsets.bottom + AppSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Send Match Request to ${widget.candidate.counterpartyPublicId}',
                style: textTheme.titleLarge,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '${widget.candidate.counterpartyDisplayName} • ${widget.candidate.swapDirectionLabel} • ${PaiseFormatter.formatInr(widget.candidate.availableAmountPaise)} available',
                style: textTheme.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.md),
              DropdownButtonFormField<String>(
                key: ValueKey<String>(_selectedMyIntent.id),
                initialValue: _selectedMyIntent.id,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Your Eligible Intent',
                  prefixIcon: Icon(Icons.swap_horiz_rounded),
                ),
                items: widget.compatibleMyIntents
                    .map(
                      (intent) => DropdownMenuItem<String>(
                        value: intent.id,
                        child: Text(
                          '${intent.swapDirectionLabel} (${PaiseFormatter.formatInr(intent.remainingAmountPaise)} left)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(growable: false),
                onChanged: matchesState.isSubmitting
                    ? null
                    : (id) {
                        if (id == null) return;
                        setState(() {
                          _selectedMyIntent = widget.compatibleMyIntents
                              .firstWhere((i) => i.id == id);
                          _prefillSuggestedAmount();
                        });
                      },
              ),
              const SizedBox(height: AppSpacing.md),
              LexTextField(
                label: 'Proposed Match Amount (INR)',
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                helperText:
                    'Up to ${PaiseFormatter.formatInr(_maxAllowedPaise)} (non-custodial request; capacity reserves on mutual accept).',
                enabled: !matchesState.isSubmitting,
                prefixIcon: Icons.currency_rupee_rounded,
                validator: (value) {
                  final baseErr = IntentValidator.validateAmountText(value);
                  if (baseErr != null) return baseErr;
                  final paise = PaiseFormatter.tryParseInrToPaise(value ?? '');
                  if (paise == null || paise > _maxAllowedPaise) {
                    return 'Maximum compatible amount is ${PaiseFormatter.formatInr(_maxAllowedPaise)}.';
                  }
                  return null;
                },
              ),
              if (errorMsg != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  errorMsg,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              LexPrimaryButton(
                label: 'Send Match Request',
                icon: Icons.send_rounded,
                isLoading: matchesState.isSubmitting,
                onPressed: _submit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
