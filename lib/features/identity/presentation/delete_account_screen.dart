import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../../core/widgets/lex_text_field.dart';
import '../../auth/domain/phone_validator.dart';
import '../../auth/presentation/auth_provider.dart';
import '../domain/account_deletion_state.dart';
import 'account_deletion_provider.dart';
import 'identity_provider.dart';

class DeleteAccountScreen extends ConsumerStatefulWidget {
  const DeleteAccountScreen({super.key});

  @override
  ConsumerState<DeleteAccountScreen> createState() =>
      _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends ConsumerState<DeleteAccountScreen> {
  final _confirmationController = TextEditingController();
  final _reasonController = TextEditingController();
  final _countryCodeController = TextEditingController(text: '+91');
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();
  bool _acknowledged = false;

  @override
  void dispose() {
    _confirmationController.dispose();
    _reasonController.dispose();
    _countryCodeController.dispose();
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  Future<void> _sendOtp() async {
    final err = PhoneValidator.validate(
      countryCode: _countryCodeController.text,
      nationalNumber: _phoneController.text,
    );
    final e164 = PhoneValidator.toE164(
      countryCode: _countryCodeController.text,
      nationalNumber: _phoneController.text,
    );
    if (err != null || e164 == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err ?? 'Enter a valid mobile number.')),
      );
      return;
    }
    await ref.read(accountDeletionProvider.notifier).sendReauthOtp(e164);
  }

  Future<void> _verifyOtp(String phoneE164) async {
    final otpErr = PhoneValidator.validateOtp(_otpController.text);
    if (otpErr != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(otpErr)));
      return;
    }
    await ref
        .read(accountDeletionProvider.notifier)
        .verifyReauthOtp(phoneE164: phoneE164, otp: _otpController.text.trim());
  }

  Future<void> _submitDeletion() async {
    final outcome = await ref
        .read(accountDeletionProvider.notifier)
        .submitDeletion(
          confirmationPhrase: _confirmationController.text.trim(),
          reason: _reasonController.text.trim(),
        );
    if (!mounted || outcome == null) return;

    if (outcome.status == AccountDeletionRequestStatus.pendingRetention) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Deletion request recorded — pending resolution of open exchanges or reviews.',
          ),
        ),
      );
    } else if (outcome.status == AccountDeletionRequestStatus.completed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your account has been deleted and anonymized.'),
        ),
      );
      context.go(RouteNames.welcomePath);
    }
  }

  Future<void> _confirmAndCancelPendingDeletion() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel Deletion Request?'),
        content: const Text(
          'Cancelling restores your account access and keeps your profile details intact.\n\n'
          'Items stopped immediately when you requested deletion — open unallocated intents, '
          'pending match requests, notification inbox items, live location shares, and device push tokens — '
          'will remain cleared and will not be restored automatically.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep Pending'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Confirm Cancellation'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await ref
        .read(accountDeletionProvider.notifier)
        .cancelPendingRequest();
    if (!ok || !mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Account deletion request cancelled. Account access and profile preserved.',
        ),
      ),
    );

    if (!Navigator.of(context).canPop() && ref.read(identityProvider).isReady) {
      context.go(RouteNames.homePath);
    }
  }

  @override
  Widget build(BuildContext context) {
    final uiState = ref.watch(accountDeletionProvider);
    final snapshot = uiState.snapshot;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final isBusy = uiState.isSubmitting || uiState.isReauthenticating;
    final canSubmitPhrase =
        _acknowledged &&
        _confirmationController.text.trim().toUpperCase() == 'DELETE';

    return PopScope(
      canPop: !isBusy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Delete Account')),
        body: SafeArea(
          child: uiState.isLoading && snapshot == null
              ? const LexLoadingIndicator(
                  message: 'Checking account deletion eligibility...',
                )
              : ListView(
                  padding: AppSpacing.screenPadding,
                  children: [
                    if (snapshot?.isPendingRetention == true) ...[
                      _PendingRetentionCard(
                        snapshot: snapshot!,
                        isSubmitting: uiState.isSubmitting,
                        onRefresh: () => ref
                            .read(accountDeletionProvider.notifier)
                            .refreshStatus(),
                        onCancel: _confirmAndCancelPendingDeletion,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                    ] else if (snapshot?.isAnonymizedPendingAuth == true) ...[
                      _AnonymizedPendingAuthCard(
                        isSubmitting: uiState.isSubmitting,
                        onRetryCleanup: () => ref
                            .read(accountDeletionProvider.notifier)
                            .submitDeletion(confirmationPhrase: 'DELETE'),
                        onSignOut: () =>
                            ref.read(authProvider.notifier).signOut(),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                    ],
                    _PrivacyDisclosureCard(
                      colorScheme: colorScheme,
                      textTheme: textTheme,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    if (uiState.errorMessage != null) ...[
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                        child: Text(
                          uiState.errorMessage!,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    if (snapshot?.isAnonymizedPendingAuth != true &&
                        uiState.needsReauthentication) ...[
                      _ReauthCard(
                        uiState: uiState,
                        countryCodeController: _countryCodeController,
                        phoneController: _phoneController,
                        otpController: _otpController,
                        onSendOtp: _sendOtp,
                        onVerifyOtp: () {
                          final phone = uiState.reauthPhoneE164 ?? '';
                          if (phone.isNotEmpty) {
                            _verifyOtp(phone);
                          }
                        },
                      ),
                      const SizedBox(height: AppSpacing.lg),
                    ],
                    if (snapshot?.isPendingRetention != true &&
                        snapshot?.isAnonymizedPendingAuth != true &&
                        snapshot?.isCompleted != true) ...[
                      Text(
                        'Confirm Account Deletion',
                        style: textTheme.titleMedium,
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _acknowledged,
                        enabled: !isBusy,
                        title: Text(
                          'I understand this permanently anonymizes my profile, stops open requests/intents immediately (even if later cancelled during retention), and deletes my sign-in access once no disputes or exchanges remain active.',
                          style: textTheme.bodyMedium,
                        ),
                        onChanged: (v) {
                          setState(() => _acknowledged = v ?? false);
                        },
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      LexTextField(
                        label: 'Type DELETE to confirm',
                        hintText: 'DELETE',
                        controller: _confirmationController,
                        enabled: !isBusy,
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      TextFormField(
                        controller: _reasonController,
                        maxLength: 300,
                        maxLines: 3,
                        enabled: !isBusy,
                        decoration: const InputDecoration(
                          labelText: 'Reason for leaving (optional)',
                          hintText: 'Optional feedback (max 300 characters)',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      SizedBox(
                        width: double.infinity,
                        height: AppSpacing.minTouchTarget,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: colorScheme.error,
                            foregroundColor: colorScheme.onError,
                          ),
                          icon: uiState.isSubmitting
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colorScheme.onError,
                                  ),
                                )
                              : const Icon(Icons.delete_forever_outlined),
                          label: Text(
                            uiState.isSubmitting
                                ? 'Processing Deletion...'
                                : 'Permanently Delete Account',
                          ),
                          onPressed: !isBusy && canSubmitPhrase
                              ? _submitDeletion
                              : null,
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

class _PrivacyDisclosureCard extends StatelessWidget {
  const _PrivacyDisclosureCard({
    required this.colorScheme,
    required this.textTheme,
  });

  final ColorScheme colorScheme;
  final TextTheme textTheme;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.privacy_tip_outlined, color: colorScheme.error),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    'Before you delete your account',
                    style: textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text('Deleted immediately:', style: textTheme.labelLarge),
            Text(
              '• Device push tokens, notification inbox items, live location shares, verification records, block-list notes, unmatched intents, and your sign-in phone identity upon completion.',
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text('Anonymized:', style: textTheme.labelLarge),
            Text(
              '• Upon finalization, your display name becomes "Deleted User", your city/bio/consents are cleared, and your public LEX handle is rotated to a new random opaque value.',
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Retained for accountability & safety:',
              style: textTheme.labelLarge,
            ),
            Text(
              '• Internal pseudonymous ledger/platform references remain linked to retained exchange allocations, dispute records, safety reports, and security audit logs under restricted access. Open exchanges (including disputed ones), disputes, or safety investigations hold final deletion in Pending Retention until resolved.',
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'If you cancel Pending Retention:',
              style: textTheme.labelLarge,
            ),
            Text(
              '• Account access and your profile details are restored, but cancelled intents, pending match requests, inbox notifications, location shares, and device tokens remain cleared.',
              style: textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingRetentionCard extends StatelessWidget {
  const _PendingRetentionCard({
    required this.snapshot,
    required this.isSubmitting,
    required this.onRefresh,
    required this.onCancel,
  });

  final AccountDeletionSnapshot snapshot;
  final bool isSubmitting;
  final VoidCallback onRefresh;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final b = snapshot.blockerSummary;
    return Card(
      color: colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Deletion Requested — Pending Retention',
              style: textTheme.titleMedium?.copyWith(
                color: colorScheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Your account is frozen from new exchanges while open items settle. Your account has not yet been permanently deleted.',
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Active blockers — Exchanges: ${b.unresolvedExchangeCount}, Disputes: ${b.openDisputeCount}, Safety Reviews: ${b.openInvestigationCount}, Appeals: ${b.openAppealCount}',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Your profile details stay intact while pending. Cancelling restores access only; cleared intents, requests, notifications, location shares, and push tokens remain stopped.',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            LexSecondaryButton(
              label: 'Recheck Deletion Status',
              icon: Icons.refresh_rounded,
              onPressed: isSubmitting ? null : onRefresh,
            ),
            const SizedBox(height: AppSpacing.xs),
            LexSecondaryButton(
              label: 'Cancel Deletion Request',
              icon: Icons.undo_rounded,
              onPressed: isSubmitting ? null : onCancel,
            ),
          ],
        ),
      ),
    );
  }
}

class _AnonymizedPendingAuthCard extends StatelessWidget {
  const _AnonymizedPendingAuthCard({
    required this.isSubmitting,
    required this.onRetryCleanup,
    required this.onSignOut,
  });

  final bool isSubmitting;
  final VoidCallback onRetryCleanup;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Card(
      color: colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Profile Anonymized — Completing Cleanup',
              style: textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Your LocalExchange profile is already anonymized and deactivated. Retry final authentication cleanup or sign out.',
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.md),
            LexPrimaryButton(
              label: 'Retry Final Cleanup',
              isLoading: isSubmitting,
              onPressed: isSubmitting ? null : onRetryCleanup,
            ),
            const SizedBox(height: AppSpacing.xs),
            LexSecondaryButton(
              label: 'Sign Out',
              onPressed: isSubmitting ? null : onSignOut,
            ),
          ],
        ),
      ),
    );
  }
}

class _ReauthCard extends StatelessWidget {
  const _ReauthCard({
    required this.uiState,
    required this.countryCodeController,
    required this.phoneController,
    required this.otpController,
    required this.onSendOtp,
    required this.onVerifyOtp,
  });

  final AccountDeletionUiState uiState;
  final TextEditingController countryCodeController;
  final TextEditingController phoneController;
  final TextEditingController otpController;
  final VoidCallback onSendOtp;
  final VoidCallback onVerifyOtp;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final otpPending = (uiState.reauthPhoneE164 ?? '').isNotEmpty;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Recent Verification Required', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'An ordinary login session is not sufficient. Verify your registered mobile number with a fresh OTP to authorize account deletion.',
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                SizedBox(
                  width: 96,
                  child: LexTextField(
                    label: 'Code',
                    controller: countryCodeController,
                    enabled: !uiState.isReauthenticating,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: TextFormField(
                    controller: phoneController,
                    keyboardType: TextInputType.phone,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    enabled: !uiState.isReauthenticating,
                    decoration: const InputDecoration(
                      labelText: 'Mobile Number',
                      hintText: '9876543210',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            LexSecondaryButton(
              label: uiState.isReauthenticating && !otpPending
                  ? 'Sending OTP...'
                  : 'Send Reauthentication OTP',
              onPressed: uiState.isReauthenticating ? null : onSendOtp,
            ),
            if (otpPending) ...[
              const SizedBox(height: AppSpacing.md),
              TextFormField(
                controller: otpController,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                enabled: !uiState.isReauthenticating,
                decoration: const InputDecoration(
                  labelText: '6-digit OTP',
                  hintText: '123456',
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              LexPrimaryButton(
                label: 'Verify Identity',
                isLoading: uiState.isReauthenticating,
                onPressed: uiState.isReauthenticating ? null : onVerifyOtp,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
