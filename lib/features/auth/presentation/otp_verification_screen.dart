import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_button.dart';
import '../domain/phone_validator.dart';
import 'auth_provider.dart';

/// Configurable cooldown duration in seconds before OTP resend is re-enabled.
final otpResendCooldownSecondsProvider = Provider<int>((ref) => 60);

/// Stage 3 OTP Verification screen for verifying a 6-digit SMS code.
class OtpVerificationScreen extends ConsumerStatefulWidget {
  const OtpVerificationScreen({super.key});

  @override
  ConsumerState<OtpVerificationScreen> createState() =>
      _OtpVerificationScreenState();
}

class _OtpVerificationScreenState extends ConsumerState<OtpVerificationScreen> {
  final _otpController = TextEditingController();
  String? _otpValidationError;
  Timer? _cooldownTimer;
  late int _secondsRemaining;

  @override
  void initState() {
    super.initState();
    _startCooldown();
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    _secondsRemaining = ref.read(otpResendCooldownSecondsProvider);
    if (_secondsRemaining <= 0) {
      return;
    }
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsRemaining <= 1) {
        timer.cancel();
        setState(() => _secondsRemaining = 0);
      } else {
        setState(() => _secondsRemaining -= 1);
      }
    });
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _otpController.dispose();
    super.dispose();
  }

  Future<void> _verify(String phoneE164) async {
    ref.read(authProvider.notifier).clearError();
    final validation = PhoneValidator.validateOtp(_otpController.text);
    setState(() => _otpValidationError = validation);
    if (validation != null) {
      return;
    }

    await ref
        .read(authProvider.notifier)
        .verifyOtp(phoneE164: phoneE164, otp: _otpController.text.trim());
  }

  Future<void> _resend(String phoneE164) async {
    if (_secondsRemaining > 0) {
      return;
    }
    final ok = await ref.read(authProvider.notifier).requestOtp(phoneE164);
    if (ok && mounted) {
      _startCooldown();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A new verification code has been sent.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final pendingPhone = ref.watch(pendingOtpPhoneProvider);
    final authState = ref.watch(authProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (pendingPhone == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Verify OTP')),
        body: SafeArea(
          child: Padding(
            padding: AppSpacing.screenPadding,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'Enter a mobile number first to request an OTP.',
                  style: textTheme.bodyLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.lg),
                LexPrimaryButton(
                  label: 'Back to Phone Entry',
                  onPressed: () => context.go(RouteNames.phoneAuthPath),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final maskedHint = PhoneValidator.maskPhoneForLogOrHint(pendingPhone);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Verify OTP'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          tooltip: 'Back to phone entry',
          onPressed: authState.isBusy
              ? null
              : () {
                  ref.read(authProvider.notifier).clearError();
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go(RouteNames.phoneAuthPath);
                  }
                },
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: AppSpacing.screenPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Enter 6-digit code', style: textTheme.headlineSmall),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Enter the verification code sent to $maskedHint.',
                style: textTheme.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.lg),
              TextFormField(
                controller: _otpController,
                keyboardType: TextInputType.number,
                maxLength: 6,
                enabled: !authState.isBusy,
                autofillHints: const [AutofillHints.oneTimeCode],
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: '6-digit OTP',
                  hintText: '123456',
                  errorText: _otpValidationError,
                  prefixIcon: const Icon(Icons.pin_outlined),
                ),
                onChanged: (_) {
                  if (_otpValidationError != null) {
                    setState(() => _otpValidationError = null);
                  }
                  ref.read(authProvider.notifier).clearError();
                },
              ),
              if (authState.errorMessage != null) ...[
                const SizedBox(height: AppSpacing.md),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: colorScheme.error.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    border: Border.all(
                      color: colorScheme.error.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        color: colorScheme.error,
                        size: 20,
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: Text(
                          authState.errorMessage!,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              LexPrimaryButton(
                label: 'Verify & Continue',
                icon: Icons.verified_user_outlined,
                isLoading: authState.isBusy,
                onPressed: () => _verify(pendingPhone),
              ),
              const SizedBox(height: AppSpacing.sm),
              LexSecondaryButton(
                label: _secondsRemaining > 0
                    ? 'Resend OTP in ${_secondsRemaining}s'
                    : 'Resend OTP',
                icon: Icons.refresh_rounded,
                onPressed: authState.isBusy || _secondsRemaining > 0
                    ? null
                    : () => _resend(pendingPhone),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
