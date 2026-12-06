import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/widgets/lex_button.dart';
import '../../../../core/widgets/lex_text_field.dart';
import '../../../intents/presentation/widgets/intent_status_badge.dart';
import '../../domain/match_request.dart';
import '../../domain/public_venue_presets.dart';
import '../matches_provider.dart';

/// Modal bottom sheet enabling a participant to select/enter a public venue,
/// choose a meeting time within availability bounds, attest public safety,
/// review details, and submit via `propose_meeting_point`.
class ProposeMeetingSheet extends ConsumerStatefulWidget {
  const ProposeMeetingSheet({
    super.key,
    required this.record,
    required this.allocation,
  });

  final MatchRequestRecord record;
  final MatchAllocationSummary allocation;

  @override
  ConsumerState<ProposeMeetingSheet> createState() =>
      _ProposeMeetingSheetState();
}

class _ProposeMeetingSheetState extends ConsumerState<ProposeMeetingSheet> {
  final _formKey = GlobalKey<FormState>();
  final _placeNameController = TextEditingController();
  final _placeAddressController = TextEditingController();

  late List<PublicVenuePreset> _presets;
  late PublicVenuePreset _selectedPreset;
  late DateTime _selectedMeetAtLocal;
  bool _isPublicPlaceAttested = false;
  bool _isReviewStep = false;
  String? _localError;

  @override
  void initState() {
    super.initState();
    _presets = PublicVenuePresets.suggestionsForCity(
      widget.record.counterpartyPreferredCity,
    );
    _selectedPreset = _presets.first;
    _placeNameController.text = _selectedPreset.placeName;
    _placeAddressController.text = _selectedPreset.placeAddress;

    final now = DateTime.now();
    _selectedMeetAtLocal = now.add(const Duration(minutes: 45));
  }

  @override
  void dispose() {
    _placeNameController.dispose();
    _placeAddressController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final initial = _selectedMeetAtLocal.isAfter(now)
        ? _selectedMeetAtLocal
        : now.add(const Duration(minutes: 30));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 30)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedMeetAtLocal = DateTime(
        picked.year,
        picked.month,
        picked.day,
        _selectedMeetAtLocal.hour,
        _selectedMeetAtLocal.minute,
      );
      _localError = null;
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_selectedMeetAtLocal),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedMeetAtLocal = DateTime(
        _selectedMeetAtLocal.year,
        _selectedMeetAtLocal.month,
        _selectedMeetAtLocal.day,
        picked.hour,
        picked.minute,
      );
      _localError = null;
    });
  }

  void _proceedToReview() {
    ref.read(matchesProvider.notifier).clearError();
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final now = DateTime.now();
    if (!_selectedMeetAtLocal.isAfter(now)) {
      setState(() {
        _localError = 'Please choose a future meeting date and time.';
      });
      return;
    }

    if (!_isPublicPlaceAttested) {
      setState(() {
        _localError =
            'Please confirm that this venue is a safe public place before reviewing.';
      });
      return;
    }

    setState(() {
      _localError = null;
      _isReviewStep = true;
    });
  }

  Future<void> _submitConfirmedProposal() async {
    ref.read(matchesProvider.notifier).clearError();
    final updated = await ref
        .read(matchesProvider.notifier)
        .proposeMeetingPoint(
          allocationId: widget.allocation.id,
          placeName: _placeNameController.text.trim(),
          placeAddress: _placeAddressController.text.trim(),
          exactLat: _selectedPreset.lat,
          exactLng: _selectedPreset.lng,
          proposedMeetAt: _selectedMeetAtLocal.toUtc(),
          isPublicPlaceAttested: _isPublicPlaceAttested,
        );

    if (!mounted) return;
    if (updated != null) {
      Navigator.of(context).pop(updated);
    }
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
        child: _isReviewStep
            ? _buildReviewView(context, matchesState.isSubmitting, errorMsg)
            : Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Propose Public Meeting Point',
                      style: textTheme.titleLarge,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Choose a public, well-lit venue with ${widget.record.counterpartyPublicId}. Private homes are not allowed; your peer must approve before locking.',
                      style: textTheme.bodySmall,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    DropdownButtonFormField<String>(
                      key: ValueKey<String>(_selectedPreset.id),
                      initialValue: _selectedPreset.id,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Public Landmark Hub',
                        prefixIcon: Icon(Icons.location_city_rounded),
                      ),
                      items: _presets
                          .map(
                            (preset) => DropdownMenuItem<String>(
                              value: preset.id,
                              child: Text(
                                preset.placeName,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: matchesState.isSubmitting
                          ? null
                          : (id) {
                              if (id == null) return;
                              final picked = _presets.firstWhere(
                                (p) => p.id == id,
                              );
                              setState(() {
                                _selectedPreset = picked;
                                _placeNameController.text = picked.placeName;
                                _placeAddressController.text =
                                    picked.placeAddress;
                                _localError = null;
                              });
                            },
                    ),
                    const SizedBox(height: AppSpacing.md),
                    LexTextField(
                      label: 'Public Place Name',
                      controller: _placeNameController,
                      hintText: 'e.g., Indiranagar Metro Gate',
                      enabled: !matchesState.isSubmitting,
                      prefixIcon: Icons.storefront_rounded,
                      validator: (value) {
                        final trimmed = (value ?? '').trim();
                        if (trimmed.length < 3 || trimmed.length > 160) {
                          return 'Place name must be 3 to 160 characters.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: AppSpacing.md),
                    LexTextField(
                      label: 'Public Address / Landmark',
                      controller: _placeAddressController,
                      hintText: 'e.g., CMH Road, Indiranagar, Bengaluru',
                      enabled: !matchesState.isSubmitting,
                      prefixIcon: Icons.place_outlined,
                      validator: (value) {
                        final trimmed = (value ?? '').trim();
                        if (trimmed.length < 5 || trimmed.length > 300) {
                          return 'Public address must be 5 to 300 characters.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'Meeting Date & Time',
                      style: textTheme.labelLarge,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Wrap(
                      spacing: AppSpacing.xs,
                      runSpacing: AppSpacing.xs,
                      children: [
                        ActionChip(
                          label: const Text('+30 min'),
                          onPressed: matchesState.isSubmitting
                              ? null
                              : () => setState(() {
                                  _selectedMeetAtLocal = DateTime.now().add(
                                    const Duration(minutes: 30),
                                  );
                                  _localError = null;
                                }),
                        ),
                        ActionChip(
                          label: const Text('+1 hour'),
                          onPressed: matchesState.isSubmitting
                              ? null
                              : () => setState(() {
                                  _selectedMeetAtLocal = DateTime.now().add(
                                    const Duration(hours: 1),
                                  );
                                  _localError = null;
                                }),
                        ),
                        ActionChip(
                          label: const Text('+2 hours'),
                          onPressed: matchesState.isSubmitting
                              ? null
                              : () => setState(() {
                                  _selectedMeetAtLocal = DateTime.now().add(
                                    const Duration(hours: 2),
                                  );
                                  _localError = null;
                                }),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: matchesState.isSubmitting
                                ? null
                                : _pickDate,
                            icon: const Icon(Icons.calendar_today_outlined),
                            label: Text(
                              '${_selectedMeetAtLocal.day}/${_selectedMeetAtLocal.month}/${_selectedMeetAtLocal.year}',
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: matchesState.isSubmitting
                                ? null
                                : _pickTime,
                            icon: const Icon(Icons.access_time_rounded),
                            label: Text(
                              '${_selectedMeetAtLocal.hour.toString().padLeft(2, '0')}:${_selectedMeetAtLocal.minute.toString().padLeft(2, '0')}',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _isPublicPlaceAttested,
                      onChanged: matchesState.isSubmitting
                          ? null
                          : (checked) => setState(() {
                              _isPublicPlaceAttested = checked ?? false;
                              _localError = null;
                            }),
                      title: Text(
                        'I confirm this is a safe, public place (not a private home or residential address).',
                        style: textTheme.bodySmall,
                      ),
                    ),
                    if (errorMsg != null) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        errorMsg,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.md),
                    LexPrimaryButton(
                      label: 'Review Proposal',
                      icon: Icons.fact_check_outlined,
                      isLoading: matchesState.isSubmitting,
                      onPressed: _proceedToReview,
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildReviewView(
    BuildContext context,
    bool isSubmitting,
    String? errorMsg,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Review Meeting Proposal', style: textTheme.titleLarge),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Your peer (${widget.record.counterpartyPublicId}) will need to approve this public venue before the meeting is confirmed.',
          style: textTheme.bodySmall,
        ),
        const SizedBox(height: AppSpacing.md),
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.chalk,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: AppColors.dustyCyan.withValues(alpha: 0.6),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _placeNameController.text.trim(),
                style: textTheme.titleMedium?.copyWith(
                  color: AppColors.aubergine,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                _placeAddressController.text.trim(),
                style: textTheme.bodyMedium?.copyWith(
                  color: AppColors.aubergine,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Meeting Time: ${formatShortDateTime(_selectedMeetAtLocal)}',
                style: textTheme.bodySmall?.copyWith(
                  color: AppColors.deepPlum,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                'Public-place attestation confirmed',
                style: textTheme.bodySmall?.copyWith(
                  color: AppColors.aubergine,
                ),
              ),
            ],
          ),
        ),
        if (errorMsg != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            errorMsg,
            style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        LexPrimaryButton(
          label: 'Confirm & Send Proposal',
          icon: Icons.send_rounded,
          isLoading: isSubmitting,
          onPressed: _submitConfirmedProposal,
        ),
        const SizedBox(height: AppSpacing.xs),
        LexSecondaryButton(
          label: 'Edit Details',
          onPressed: isSubmitting
              ? null
              : () => setState(() {
                  _isReviewStep = false;
                  _localError = null;
                }),
        ),
      ],
    );
  }
}
