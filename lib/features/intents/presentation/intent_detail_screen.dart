import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/money/paise_formatter.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../../core/widgets/lex_text_field.dart';
import '../domain/intent_validator.dart';
import '../domain/liquidity_intent.dart';
import 'intents_provider.dart';
import 'widgets/intent_status_badge.dart';

/// Steps 4C, 4D, 4E: Displays full intent state, capacity counters, safe field
/// edits, Pause/Resume actions, Cancel confirmation dialog, and status history.
class IntentDetailScreen extends ConsumerStatefulWidget {
  const IntentDetailScreen({super.key, required this.intentId});

  final String intentId;

  @override
  ConsumerState<IntentDetailScreen> createState() => _IntentDetailScreenState();
}

class _IntentDetailScreenState extends ConsumerState<IntentDetailScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _areaController = TextEditingController();
  final _notesController = TextEditingController();

  bool _isEditing = false;
  int _editRadiusMeters = 3000;

  @override
  void dispose() {
    _amountController.dispose();
    _areaController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _beginEditing(LiquidityIntent intent) {
    ref.read(intentsProvider.notifier).clearError();
    _amountController.text =
        (intent.requestedAmountPaise ~/ PaiseFormatter.paisePerRupee)
            .toString();
    if (intent.requestedAmountPaise % PaiseFormatter.paisePerRupee != 0) {
      final whole = intent.requestedAmountPaise ~/ PaiseFormatter.paisePerRupee;
      final frac = (intent.requestedAmountPaise % PaiseFormatter.paisePerRupee)
          .toString()
          .padLeft(2, '0');
      _amountController.text = '$whole.$frac';
    }
    _areaController.text = intent.areaLabel;
    _notesController.text = intent.notes ?? '';
    _editRadiusMeters = intent.discoveryRadiusMeters;
    setState(() => _isEditing = true);
  }

  Future<void> _saveEdits(LiquidityIntent intent) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final paise = PaiseFormatter.tryParseInrToPaise(_amountController.text);
    if (paise == null) return;

    final updated = await ref
        .read(intentsProvider.notifier)
        .updateIntent(
          intentId: intent.id,
          requestedAmountPaise: paise,
          areaLabel: intent.isLocalityLocked ? null : _areaController.text,
          discoveryRadiusMeters: _editRadiusMeters,
          notes: _notesController.text,
          clearNotes: _notesController.text.trim().isEmpty,
        );

    if (!mounted || updated == null) return;
    setState(() => _isEditing = false);
  }

  Future<void> _confirmAndCancel(LiquidityIntent intent) async {
    final reasonController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Cancel Liquidity Intent?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Cancelling ${intent.swapDirectionLabel} (${PaiseFormatter.formatInr(intent.requestedAmountPaise)}) is permanent and cannot be undone.',
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: reasonController,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'Cancellation reason (optional)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Keep Intent'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Confirm Cancel'),
            ),
          ],
        );
      },
    );

    final reason = reasonController.text;
    reasonController.dispose();

    if (confirmed != true || !mounted) return;
    await ref
        .read(intentsProvider.notifier)
        .cancelIntent(intentId: intent.id, reason: reason);
  }

  @override
  Widget build(BuildContext context) {
    final intentsState = ref.watch(intentsProvider);
    final intent = intentsState.findById(widget.intentId);
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    if (intentsState.isLoading && intent == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Intent Details')),
        body: const LexLoadingIndicator(message: 'Loading intent details...'),
      );
    }

    if (intent == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Intent Details')),
        body: LexEmptyState(
          icon: Icons.search_off_rounded,
          title: 'Intent Not Found',
          description: 'This liquidity intent is not in your account list.',
          actionLabel: 'Back',
          onAction: () {
            if (context.canPop()) context.pop();
          },
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Intent Details'),
        actions: [
          if (intent.status.isEditable && !_isEditing)
            IconButton(
              tooltip: 'Edit Intent',
              onPressed: intentsState.isSubmitting
                  ? null
                  : () => _beginEditing(intent),
              icon: const Icon(Icons.edit_outlined),
            ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: AppSpacing.screenPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              intent.swapDirectionLabel,
                              style: textTheme.titleLarge,
                            ),
                          ),
                          IntentStatusBadge(status: intent.status),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        PaiseFormatter.formatInr(intent.requestedAmountPaise),
                        style: textTheme.headlineMedium?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        'Remaining: ${PaiseFormatter.formatInr(intent.remainingAmountPaise)} • Reserved: ${PaiseFormatter.formatInr(intent.reservedAmountPaise)} • Completed: ${PaiseFormatter.formatInr(intent.completedAmountPaise)}',
                        style: textTheme.bodySmall,
                      ),
                      const Divider(height: AppSpacing.lg),
                      _DetailRow(label: 'Area', value: intent.areaLabel),
                      _DetailRow(
                        label: 'Approx Zone Code',
                        value: intent.approxGeohash,
                      ),
                      _DetailRow(
                        label: 'Radius Band',
                        value:
                            '${(intent.discoveryRadiusMeters / 1000).toStringAsFixed(intent.discoveryRadiusMeters % 1000 == 0 ? 0 : 1)} km',
                      ),
                      _DetailRow(
                        label: 'Valid Until',
                        value: formatShortDateTime(intent.availableUntil),
                      ),
                      _DetailRow(
                        label: 'Created',
                        value: formatShortDateTime(intent.createdAt),
                      ),
                      if (intent.notes != null && intent.notes!.isNotEmpty)
                        _DetailRow(label: 'Notes', value: intent.notes!),
                    ],
                  ),
                ),
              ),
              if (intentsState.errorMessage != null) ...[
                const SizedBox(height: AppSpacing.md),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Text(
                    intentsState.errorMessage!,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              if (_isEditing)
                _buildEditCard(intent, intentsState.isSubmitting)
              else
                _buildActionButtons(intent, intentsState.isSubmitting),
              if (intent.statusHistory.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                Text('Status History', style: textTheme.titleMedium),
                const SizedBox(height: AppSpacing.xs),
                Card(
                  child: Column(
                    children: [
                      for (var i = 0; i < intent.statusHistory.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.history_rounded, size: 20),
                          title: Text(
                            intent.statusHistory[i].previousStatus == null
                                ? 'Created (${intent.statusHistory[i].newStatus})'
                                : '${intent.statusHistory[i].previousStatus} → ${intent.statusHistory[i].newStatus}',
                          ),
                          subtitle: Text(
                            '${intent.statusHistory[i].reason ?? ''} • ${formatShortDateTime(intent.statusHistory[i].createdAt)}',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEditCard(LiquidityIntent intent, bool isSubmitting) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Edit Intent',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.md),
              LexTextField(
                label: 'Requested Amount (INR)',
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                helperText: intent.allocatedFloorPaise > 0
                    ? 'Cannot be less than allocated ${PaiseFormatter.formatInr(intent.allocatedFloorPaise)}.'
                    : 'Minimum ₹100.',
                enabled: !isSubmitting,
                validator: (value) => IntentValidator.validateAmountText(
                  value,
                  minAllocatedPaise: intent.allocatedFloorPaise,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              LexTextField(
                label: 'Approximate Locality Label',
                controller: _areaController,
                enabled: !isSubmitting && !intent.isLocalityLocked,
                readOnly: intent.isLocalityLocked,
                helperText: intent.isLocalityLocked
                    ? 'Locality is locked while allocations exist.'
                    : '3 to 120 characters.',
                validator: intent.isLocalityLocked
                    ? null
                    : IntentValidator.validateAreaLabel,
              ),
              const SizedBox(height: AppSpacing.md),
              DropdownButtonFormField<int>(
                initialValue: _editRadiusMeters,
                decoration: const InputDecoration(
                  labelText: 'Preferred Radius Band',
                ),
                items: const [
                  DropdownMenuItem(value: 1000, child: Text('Within 1 km')),
                  DropdownMenuItem(value: 3000, child: Text('Within 3 km')),
                  DropdownMenuItem(value: 5000, child: Text('Within 5 km')),
                  DropdownMenuItem(value: 10000, child: Text('Within 10 km')),
                  DropdownMenuItem(value: 25000, child: Text('Within 25 km')),
                ],
                onChanged: isSubmitting
                    ? null
                    : (val) {
                        if (val != null) {
                          setState(() => _editRadiusMeters = val);
                        }
                      },
              ),
              const SizedBox(height: AppSpacing.md),
              LexTextField(
                label: 'Notes (Optional)',
                controller: _notesController,
                maxLength: 280,
                enabled: !isSubmitting,
                validator: IntentValidator.validateNotes,
              ),
              const SizedBox(height: AppSpacing.md),
              LexPrimaryButton(
                label: 'Save Changes',
                isLoading: isSubmitting,
                icon: Icons.check_rounded,
                onPressed: () => _saveEdits(intent),
              ),
              const SizedBox(height: AppSpacing.sm),
              LexSecondaryButton(
                label: 'Discard Edits',
                onPressed: isSubmitting
                    ? null
                    : () => setState(() => _isEditing = false),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActionButtons(LiquidityIntent intent, bool isSubmitting) {
    final canDiscover =
        (intent.status == IntentStatus.active ||
            intent.status == IntentStatus.partiallyAllocated) &&
        intent.remainingAmountPaise >= IntentValidator.minAmountPaise;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (canDiscover) ...[
          LexPrimaryButton(
            label: 'Find Compatible Intents',
            icon: Icons.manage_search_rounded,
            onPressed: isSubmitting
                ? null
                : () =>
                      context.push(RouteNames.discoverForIntentPath(intent.id)),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (intent.status.isEditable) ...[
          LexSecondaryButton(
            label: 'Edit Intent Details',
            icon: Icons.edit_outlined,
            onPressed: isSubmitting ? null : () => _beginEditing(intent),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (intent.status.canPause) ...[
          LexSecondaryButton(
            label: 'Pause Intent',
            icon: Icons.pause_circle_outline_rounded,
            onPressed: isSubmitting
                ? null
                : () => ref
                      .read(intentsProvider.notifier)
                      .togglePause(intentId: intent.id, pause: true),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (intent.status.canResume) ...[
          LexPrimaryButton(
            label: 'Resume Intent',
            icon: Icons.play_circle_outline_rounded,
            isLoading: isSubmitting,
            onPressed: () => ref
                .read(intentsProvider.notifier)
                .togglePause(intentId: intent.id, pause: false),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (!intent.status.isTerminal)
          LexSecondaryButton(
            label: intent.reservedAmountPaise > 0
                ? 'Cannot Cancel (Reserved Funds)'
                : 'Cancel Intent',
            icon: Icons.cancel_outlined,
            onPressed:
                isSubmitting ||
                    !intent.status.canCancel(intent.reservedAmountPaise)
                ? null
                : () => _confirmAndCancel(intent),
          ),
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Text(value, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
