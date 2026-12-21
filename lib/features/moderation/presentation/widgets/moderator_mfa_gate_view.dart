import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/money/paise_formatter.dart';
import '../../../../core/widgets/lex_button.dart';
import '../../domain/moderation_state.dart';

/// Guides an authenticated `aal1` moderator through Supabase Auth TOTP MFA
/// verification without inventing a custom auth endpoint or bypassing AAL2.
class ModeratorMfaGateView extends StatefulWidget {
  const ModeratorMfaGateView({
    super.key,
    required this.capabilityState,
    required this.onVerifyCode,
    required this.onRefresh,
    required this.onExitToHome,
  });

  final ModerationCapabilityState capabilityState;
  final Future<bool> Function(String code) onVerifyCode;
  final VoidCallback onRefresh;
  final VoidCallback onExitToHome;

  @override
  State<ModeratorMfaGateView> createState() => _ModeratorMfaGateViewState();
}

class _ModeratorMfaGateViewState extends State<ModeratorMfaGateView> {
  final _codeController = TextEditingController();

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final capState = widget.capabilityState;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Center(
      child: SingleChildScrollView(
        padding: AppSpacing.screenPadding,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.verified_user_outlined,
                      color: colorScheme.primary,
                      size: 28,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        'MFA Verification Required (AAL2)',
                        style: textTheme.titleLarge,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Your ${capState.capabilities.roleLabel.toLowerCase()} account is active, but server authorization requires multi-factor authentication (AAL2) before viewing moderation queues or dispute details.',
                  style: textTheme.bodyMedium,
                ),
                const SizedBox(height: AppSpacing.md),
                if (capState.mfaHasEnrolledTotp) ...[
                  TextField(
                    controller: _codeController,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    enabled: !capState.isVerifyingMfa,
                    decoration: const InputDecoration(
                      labelText: '6-digit authenticator code',
                      hintText: '123456',
                    ),
                  ),
                  if (capState.errorMessage != null) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      capState.errorMessage!,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.sm),
                  LexPrimaryButton(
                    label: 'Verify Authenticator Code',
                    icon: Icons.lock_open_rounded,
                    isLoading: capState.isVerifyingMfa,
                    onPressed: () => widget.onVerifyCode(_codeController.text),
                  ),
                ] else ...[
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    decoration: BoxDecoration(
                      color: AppColors.warningContainerLight,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Text(
                      'No verified TOTP authenticator is enrolled on this session yet. Complete TOTP enrollment through your approved administrative onboarding workflow, then refresh access.',
                      style: textTheme.bodySmall?.copyWith(
                        color: AppColors.textPrimaryLight,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.sm),
                LexSecondaryButton(
                  label: 'Recheck Access',
                  icon: Icons.refresh_rounded,
                  onPressed: capState.isVerifyingMfa ? null : widget.onRefresh,
                ),
                const SizedBox(height: AppSpacing.xs),
                TextButton(
                  onPressed: widget.onExitToHome,
                  child: const Text('Return to Home'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Formats timestamps into readable UTC/local strings consistent with the rest
/// of LocalExchange UI (`formatShortDateTime` / clean fallback).
String formatModeratorTimestamp(DateTime? dt) {
  if (dt == null) return '—';
  final local = dt.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm';
}

String formatModeratorPaise(int paise) => PaiseFormatter.formatInr(paise);
