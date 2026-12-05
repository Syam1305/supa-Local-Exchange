import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_text_field.dart';
import '../../../core/widgets/non_custodial_banner.dart';
import '../../auth/presentation/auth_provider.dart';
import '../domain/profile_validator.dart';
import 'identity_provider.dart';

/// Profile creation (first-time onboarding after OTP + provisioning) and edit
/// screen backed by `public.update_my_profile(...)`.
class ProfileFormScreen extends ConsumerStatefulWidget {
  const ProfileFormScreen({super.key, required this.isOnboarding});

  final bool isOnboarding;

  @override
  ConsumerState<ProfileFormScreen> createState() => _ProfileFormScreenState();
}

class _ProfileFormScreenState extends ConsumerState<ProfileFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _displayNameController;
  late final TextEditingController _cityController;
  late final TextEditingController _bioController;
  late String _selectedLanguage;
  late bool _acceptedPolicies;
  bool _initializedFromState = false;
  String? _policyError;

  @override
  void initState() {
    super.initState();
    _displayNameController = TextEditingController();
    _cityController = TextEditingController();
    _bioController = TextEditingController();
    _selectedLanguage = 'en';
    _acceptedPolicies = false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initializedFromState) return;
    final identity = ref.read(identityProvider).identity;
    if (identity != null) {
      _displayNameController.text = identity.displayName;
      _cityController.text = identity.preferredCity;
      _bioController.text = identity.bio ?? '';
      _selectedLanguage =
          ProfileValidator.supportedLanguages.containsKey(
            identity.preferredLanguage,
          )
          ? identity.preferredLanguage
          : 'en';
      _acceptedPolicies = identity.hasAcceptedPolicies;
    }
    _initializedFromState = true;
  }

  @override
  void dispose() {
    _displayNameController.dispose();
    _cityController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    ref.read(identityProvider.notifier).clearError();
    final formValid = _formKey.currentState?.validate() ?? false;
    final policyValid = _acceptedPolicies;

    setState(() {
      _policyError = policyValid
          ? null
          : 'Accept the Terms of Use and Privacy Policy to continue.';
    });

    if (!formValid || !policyValid) {
      return;
    }

    final saved = await ref
        .read(identityProvider.notifier)
        .updateProfile(
          displayName: _displayNameController.text,
          preferredCity: _cityController.text,
          preferredLanguage: _selectedLanguage,
          bio: _bioController.text,
          acceptTerms: _acceptedPolicies,
          acceptPrivacy: _acceptedPolicies,
        );

    if (!mounted || !saved) return;

    if (!widget.isOnboarding && context.canPop()) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final identityState = ref.watch(identityProvider);
    final identity = identityState.identity;
    final authState = ref.watch(authProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.isOnboarding ? 'Complete Your Profile' : 'Edit Profile',
        ),
        actions: [
          if (widget.isOnboarding)
            TextButton(
              onPressed: authState.isBusy
                  ? null
                  : () => ref.read(authProvider.notifier).signOut(),
              child: const Text('Sign Out'),
            ),
        ],
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            padding: AppSpacing.screenPadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const NonCustodialBanner(compact: true),
                const SizedBox(height: AppSpacing.md),
                if (identity != null)
                  Card(
                    child: ListTile(
                      leading: Icon(
                        Icons.badge_outlined,
                        color: colorScheme.primary,
                      ),
                      title: Text('Public ID: ${identity.publicId}'),
                      subtitle: const Text(
                        'Assigned automatically. Matched peers see your Public ID and display name — never your phone number.',
                      ),
                    ),
                  ),
                const SizedBox(height: AppSpacing.md),
                LexTextField(
                  label: 'Display Name',
                  controller: _displayNameController,
                  hintText: 'e.g. Aarav S.',
                  helperText: '2 to 40 characters. No phone numbers or links.',
                  maxLength: 40,
                  enabled: !identityState.isSavingProfile,
                  prefixIcon: Icons.person_outline_rounded,
                  validator: ProfileValidator.validateDisplayName,
                  onChanged: (_) =>
                      ref.read(identityProvider.notifier).clearError(),
                ),
                const SizedBox(height: AppSpacing.md),
                LexTextField(
                  label: 'Preferred City / Town',
                  controller: _cityController,
                  hintText: 'e.g. Bengaluru',
                  helperText:
                      'Used for regional context only — never shares precise GPS coordinates.',
                  maxLength: 80,
                  enabled: !identityState.isSavingProfile,
                  prefixIcon: Icons.location_city_outlined,
                  validator: ProfileValidator.validatePreferredCity,
                  onChanged: (_) =>
                      ref.read(identityProvider.notifier).clearError(),
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<String>(
                  initialValue: _selectedLanguage,
                  decoration: const InputDecoration(
                    labelText: 'Preferred Language',
                    prefixIcon: Icon(Icons.translate_rounded),
                  ),
                  items: ProfileValidator.supportedLanguages.entries
                      .map(
                        (entry) => DropdownMenuItem<String>(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: identityState.isSavingProfile
                      ? null
                      : (value) {
                          if (value != null) {
                            setState(() => _selectedLanguage = value);
                          }
                        },
                  validator: ProfileValidator.validateLanguage,
                ),
                const SizedBox(height: AppSpacing.md),
                LexTextField(
                  label: 'Short Bio (Optional)',
                  controller: _bioController,
                  hintText: 'Preferred exchange hours or general notes',
                  helperText:
                      'Up to 200 characters. No phone numbers or UPI IDs.',
                  maxLength: 200,
                  enabled: !identityState.isSavingProfile,
                  prefixIcon: Icons.notes_rounded,
                  validator: ProfileValidator.validateBio,
                  onChanged: (_) =>
                      ref.read(identityProvider.notifier).clearError(),
                ),
                const SizedBox(height: AppSpacing.md),
                if (identity?.hasAcceptedPolicies ?? false)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.check_circle_outline,
                      color: colorScheme.primary,
                    ),
                    title: const Text('Terms of Use & Privacy Policy accepted'),
                  )
                else
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _acceptedPolicies,
                    onChanged: identityState.isSavingProfile
                        ? null
                        : (checked) {
                            setState(() {
                              _acceptedPolicies = checked ?? false;
                              if (_acceptedPolicies) _policyError = null;
                            });
                          },
                    title: const Text(
                      'I accept the Terms of Use and Privacy Policy',
                    ),
                    subtitle: const Text(
                      'LocalExchange only connects peers for offline cash/UPI coordination and never holds or guarantees money.',
                    ),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                if (_policyError != null) ...[
                  Text(
                    _policyError!,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                if (identityState.errorMessage != null) ...[
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    decoration: BoxDecoration(
                      color: colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Text(
                      identityState.errorMessage!,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                const SizedBox(height: AppSpacing.sm),
                LexPrimaryButton(
                  label: widget.isOnboarding
                      ? 'Save & Continue'
                      : 'Save Changes',
                  isLoading: identityState.isSavingProfile,
                  icon: Icons.check_rounded,
                  onPressed: _submit,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
