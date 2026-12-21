import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_tokens.dart';
import '../../../core/money/paise_formatter.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_text_field.dart';
import '../../../core/widgets/non_custodial_banner.dart';
import '../../identity/presentation/identity_provider.dart';
import '../domain/intent_validator.dart';
import '../domain/liquidity_intent.dart';
import '../domain/locality_presets.dart';
import 'intents_provider.dart';

/// Step 4A: Allows a provisioned user to create a new Cash <-> UPI intent
/// with an explicit Review step before submission. Does not request GPS.
class CreateIntentScreen extends ConsumerStatefulWidget {
  const CreateIntentScreen({super.key});

  @override
  ConsumerState<CreateIntentScreen> createState() => _CreateIntentScreenState();
}

class _CreateIntentScreenState extends ConsumerState<CreateIntentScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _areaLabelController = TextEditingController();
  final _notesController = TextEditingController();

  LiquidityType _haveType = LiquidityType.cash;
  late LocalityPreset _selectedHub;
  int _radiusMeters = 3000;
  int _validityHours = 24;
  bool _isReviewStep = false;
  int? _reviewedAmountPaise;
  DateTime? _reviewedAvailableUntil;

  @override
  void initState() {
    super.initState();
    final city = ref.read(identityProvider).identity?.preferredCity;
    _selectedHub = LocalityPresets.defaultForCity(city);
    _areaLabelController.text = _selectedHub.areaLabel;
  }

  @override
  void dispose() {
    _amountController.dispose();
    _areaLabelController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  LiquidityType get _needType => _haveType.opposite;

  void _enterReviewStep() {
    ref.read(intentsProvider.notifier).clearError();
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final paise = PaiseFormatter.tryParseInrToPaise(_amountController.text);
    if (paise == null) return;

    setState(() {
      _reviewedAmountPaise = paise;
      _reviewedAvailableUntil ??= DateTime.now().toUtc().add(
        Duration(hours: _validityHours),
      );
      _isReviewStep = true;
    });
  }

  Future<void> _submitIntent() async {
    final paise = _reviewedAmountPaise;
    final availableUntil =
        _reviewedAvailableUntil ??
        DateTime.now().toUtc().add(Duration(hours: _validityHours));
    if (paise == null) return;

    final created = await ref
        .read(intentsProvider.notifier)
        .createIntent(
          haveType: _haveType,
          needType: _needType,
          requestedAmountPaise: paise,
          areaLabel: _areaLabelController.text,
          approxLat: _selectedHub.approxLat,
          approxLng: _selectedHub.approxLng,
          discoveryRadiusMeters: _radiusMeters,
          availableUntil: availableUntil,
          notes: _notesController.text,
        );

    if (!mounted || created == null) return;
    if (context.canPop()) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final intentsState = ref.watch(intentsProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _isReviewStep ? 'Review Liquidity Intent' : 'Create Liquidity Intent',
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: AppSpacing.screenPadding,
          child: _isReviewStep
              ? _buildReviewView(
                  intentsState.isSubmitting,
                  intentsState.errorMessage,
                  colorScheme,
                  textTheme,
                )
              : _buildFormView(
                  intentsState.isSubmitting,
                  intentsState.errorMessage,
                  colorScheme,
                  textTheme,
                ),
        ),
      ),
    );
  }

  Widget _buildFormView(
    bool isSubmitting,
    String? errorMessage,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const NonCustodialBanner(compact: true),
          const SizedBox(height: AppSpacing.md),
          Text('What do you have?', style: textTheme.titleMedium),
          const SizedBox(height: AppSpacing.xs),
          SegmentedButton<LiquidityType>(
            segments: const [
              ButtonSegment<LiquidityType>(
                value: LiquidityType.cash,
                label: Text('Have Cash'),
                icon: Icon(Icons.payments_outlined),
              ),
              ButtonSegment<LiquidityType>(
                value: LiquidityType.upi,
                label: Text('Have UPI'),
                icon: Icon(Icons.qr_code_2_rounded),
              ),
            ],
            selected: {_haveType},
            onSelectionChanged: isSubmitting
                ? null
                : (selection) {
                    setState(() => _haveType = selection.first);
                  },
          ),
          const SizedBox(height: AppSpacing.sm),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.swap_horiz_rounded,
                color: colorScheme.primary,
              ),
              title: Text(
                'Have ${_haveType.shortLabel} → Need ${_needType.shortLabel}',
              ),
              subtitle: const Text(
                'Only opposite liquidity swaps (Cash ↔ UPI) are permitted.',
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          LexTextField(
            label: 'Amount (INR)',
            controller: _amountController,
            hintText: 'e.g. 5000',
            helperText:
                'Minimum ₹100. Stored internally in exact integer paise.',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            enabled: !isSubmitting,
            prefixIcon: Icons.currency_rupee_rounded,
            validator: (value) => IntentValidator.validateAmountText(value),
            onChanged: (_) => ref.read(intentsProvider.notifier).clearError(),
          ),
          const SizedBox(height: AppSpacing.md),
          DropdownButtonFormField<String>(
            initialValue: _selectedHub.id,
            decoration: const InputDecoration(
              labelText: 'Approximate City Zone',
              prefixIcon: Icon(Icons.map_outlined),
              helperText:
                  'Uses coarse zone centroids only — no device GPS permission needed.',
            ),
            items: LocalityPresets.hubs
                .map(
                  (hub) => DropdownMenuItem<String>(
                    value: hub.id,
                    child: Text(hub.areaLabel),
                  ),
                )
                .toList(growable: false),
            onChanged: isSubmitting
                ? null
                : (hubId) {
                    if (hubId == null) return;
                    final next = LocalityPresets.hubs.firstWhere(
                      (h) => h.id == hubId,
                    );
                    setState(() {
                      _selectedHub = next;
                      _areaLabelController.text = next.areaLabel;
                    });
                  },
          ),
          const SizedBox(height: AppSpacing.md),
          LexTextField(
            label: 'Approximate Locality Label',
            controller: _areaLabelController,
            hintText: 'e.g. Indiranagar Metro Area, Bengaluru',
            helperText:
                'Publicly visible area hint (3–120 chars). Never enter street address or phone.',
            maxLength: 120,
            enabled: !isSubmitting,
            prefixIcon: Icons.place_outlined,
            validator: IntentValidator.validateAreaLabel,
            onChanged: (_) => ref.read(intentsProvider.notifier).clearError(),
          ),
          const SizedBox(height: AppSpacing.md),
          DropdownButtonFormField<int>(
            initialValue: _radiusMeters,
            decoration: const InputDecoration(
              labelText: 'Preferred Radius Band',
              prefixIcon: Icon(Icons.radar_rounded),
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
                    if (val != null) setState(() => _radiusMeters = val);
                  },
          ),
          const SizedBox(height: AppSpacing.md),
          DropdownButtonFormField<int>(
            initialValue: _validityHours,
            decoration: const InputDecoration(
              labelText: 'Intent Validity Window',
              prefixIcon: Icon(Icons.schedule_rounded),
            ),
            items: const [
              DropdownMenuItem(value: 12, child: Text('Next 12 hours')),
              DropdownMenuItem(value: 24, child: Text('Next 24 hours')),
              DropdownMenuItem(value: 72, child: Text('Next 3 days')),
              DropdownMenuItem(value: 168, child: Text('Next 7 days')),
            ],
            onChanged: isSubmitting
                ? null
                : (val) {
                    if (val != null) setState(() => _validityHours = val);
                  },
          ),
          const SizedBox(height: AppSpacing.md),
          LexTextField(
            label: 'Notes (Optional)',
            controller: _notesController,
            hintText: 'e.g. Prefer ₹500 notes or evening meetup',
            helperText: 'Up to 280 chars. No phone numbers, links, or UPI IDs.',
            maxLength: 280,
            enabled: !isSubmitting,
            prefixIcon: Icons.notes_rounded,
            validator: IntentValidator.validateNotes,
          ),
          if (errorMessage != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              errorMessage,
              style: textTheme.bodyMedium?.copyWith(color: colorScheme.error),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          LexPrimaryButton(
            label: 'Review Intent',
            icon: Icons.preview_outlined,
            onPressed: isSubmitting ? null : _enterReviewStep,
          ),
        ],
      ),
    );
  }

  Widget _buildReviewView(
    bool isSubmitting,
    String? errorMessage,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    final amountPaise = _reviewedAmountPaise ?? 0;
    final cleanNotes = IntentValidator.normalizeSingleLine(
      _notesController.text,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const NonCustodialBanner(compact: true),
        const SizedBox(height: AppSpacing.md),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Confirm Liquidity Intent Details',
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: AppSpacing.md),
                _ReviewRow(
                  label: 'Swap Type',
                  value: 'Have ${_haveType.label} → Need ${_needType.label}',
                ),
                _ReviewRow(
                  label: 'Amount',
                  value: PaiseFormatter.formatInr(amountPaise),
                ),
                _ReviewRow(
                  label: 'Approximate Area',
                  value: IntentValidator.normalizeSingleLine(
                    _areaLabelController.text,
                  ),
                ),
                _ReviewRow(
                  label: 'Radius Band',
                  value:
                      '${(_radiusMeters / 1000).toStringAsFixed(_radiusMeters % 1000 == 0 ? 0 : 1)} km (approximate)',
                ),
                _ReviewRow(
                  label: 'Validity',
                  value: '$_validityHours hours from creation',
                ),
                if (cleanNotes.isNotEmpty)
                  _ReviewRow(label: 'Notes', value: cleanNotes),
              ],
            ),
          ),
        ),
        if (errorMessage != null) ...[
          const SizedBox(height: AppSpacing.md),
          Container(
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Text(
              errorMessage,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        LexPrimaryButton(
          label: 'Publish Intent',
          icon: Icons.check_circle_outline_rounded,
          isLoading: isSubmitting,
          onPressed: _submitIntent,
        ),
        const SizedBox(height: AppSpacing.sm),
        LexSecondaryButton(
          label: 'Back to Edit',
          icon: Icons.edit_outlined,
          onPressed: isSubmitting
              ? null
              : () => setState(() {
                  _isReviewStep = false;
                  _reviewedAvailableUntil = null;
                }),
        ),
      ],
    );
  }
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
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
