import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_text_field.dart';
import '../domain/phone_validator.dart';
import 'auth_provider.dart';

/// Stage 3 Phone Number Entry screen for Supabase Phone OTP authentication.
class PhoneEntryScreen extends ConsumerStatefulWidget {
  const PhoneEntryScreen({super.key});

  @override
  ConsumerState<PhoneEntryScreen> createState() => _PhoneEntryScreenState();
}

class _PhoneEntryScreenState extends ConsumerState<PhoneEntryScreen> {
  final _formKey = GlobalKey<FormState>();
  final _countryCodeController = TextEditingController(text: '+91');
  final _phoneController = TextEditingController();
  String? _validationError;

  @override
  void dispose() {
    _countryCodeController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    ref.read(authProvider.notifier).clearError();
    final validation = PhoneValidator.validate(
      countryCode: _countryCodeController.text,
      nationalNumber: _phoneController.text,
    );
    setState(() => _validationError = validation);
    if (validation != null) {
      return;
    }

    final e164Phone = PhoneValidator.toE164(
      countryCode: _countryCodeController.text,
      nationalNumber: _phoneController.text,
    );
    if (e164Phone == null) {
      return;
    }

    final sent = await ref.read(authProvider.notifier).requestOtp(e164Phone);
    if (sent && mounted) {
      context.push(RouteNames.otpVerifyPath);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Phone Sign-In')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: AppSpacing.screenPadding,
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Enter your mobile number',
                  style: textTheme.headlineSmall,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'We will send a one-time verification code via Supabase Auth. Your phone number is never displayed to other users.',
                  style: textTheme.bodyMedium,
                ),
                const SizedBox(height: AppSpacing.lg),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 104,
                      child: LexTextField(
                        label: 'Code',
                        controller: _countryCodeController,
                        hintText: '+91',
                        keyboardType: TextInputType.phone,
                        enabled: !authState.isBusy,
                        onChanged: (_) {
                          if (_validationError != null) {
                            setState(() => _validationError = null);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: TextFormField(
                        controller: _phoneController,
                        keyboardType: TextInputType.phone,
                        enabled: !authState.isBusy,
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp(r'[\d\s\-]'),
                          ),
                        ],
                        decoration: InputDecoration(
                          labelText: 'Mobile Number',
                          hintText: '9876543210',
                          errorText: _validationError,
                          prefixIcon: const Icon(Icons.phone_android_outlined),
                        ),
                        onChanged: (_) {
                          if (_validationError != null) {
                            setState(() => _validationError = null);
                          }
                          ref.read(authProvider.notifier).clearError();
                        },
                      ),
                    ),
                  ],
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
                const SizedBox(height: AppSpacing.xl),
                LexPrimaryButton(
                  label: 'Send OTP',
                  icon: Icons.sms_outlined,
                  isLoading: authState.isBusy,
                  onPressed: _submit,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Phone verification confirms access to your mobile number only and does not represent KYC or government identity verification.',
                  style: textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
