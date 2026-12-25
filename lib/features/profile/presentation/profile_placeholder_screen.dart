import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../auth/domain/auth_state.dart';
import '../../auth/presentation/auth_provider.dart';
import '../../identity/domain/profile_validator.dart';
import '../../identity/presentation/identity_provider.dart';

/// Stage 4 Phase 1 Profile screen displaying provisioned `platform_users`
/// identity (`LEX-XXXXXX`), user profile fields, server-controlled reliability
/// stats, private auth phone number, Edit Profile action, and Sign Out.
class ProfilePlaceholderScreen extends ConsumerWidget {
  const ProfilePlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authProvider);
    final identityState = ref.watch(identityProvider);
    final identity = identityState.identity;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (authState.status == AppAuthStatus.loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Profile')),
        body: const LexLoadingIndicator(
          message: 'Restoring authentication session...',
        ),
      );
    }

    if (!authState.isAuthenticated) {
      return Scaffold(
        appBar: AppBar(title: const Text('Profile')),
        body: const LexEmptyState(
          icon: Icons.person_off_outlined,
          title: 'Not Signed In',
          description: 'Sign in with Phone OTP to view your account status.',
        ),
      );
    }

    final phoneDisplay =
        (authState.authenticatedPhone != null &&
            authState.authenticatedPhone!.isNotEmpty)
        ? authState.authenticatedPhone!
        : 'Authenticated via Phone OTP';

    final headingName =
        (identity != null && identity.displayName.trim().isNotEmpty)
        ? identity.displayName
        : 'Signed In';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
        actions: [
          IconButton(
            tooltip: 'Refresh Profile',
            onPressed: (identityState.isRefreshingProfile || authState.isBusy)
                ? null
                : () => ref
                      .read(identityProvider.notifier)
                      .refreshIdentity(silent: false),
            icon: const Icon(Icons.refresh_rounded),
          ),
          if (identity != null)
            IconButton(
              tooltip: 'Edit Profile',
              onPressed: () => context.push(RouteNames.profileEditPath),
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
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 26,
                        backgroundColor: colorScheme.primaryContainer,
                        child: Icon(
                          Icons.verified_user_outlined,
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(headingName, style: textTheme.titleMedium),
                            const SizedBox(height: AppSpacing.xxs),
                            Text(
                              identity != null
                                  ? 'Public ID: ${identity.publicId}'
                                  : 'Signed In',
                              style: textTheme.bodyMedium?.copyWith(
                                color: colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xxs),
                            Text(phoneDisplay, style: textTheme.bodyLarge),
                            const SizedBox(height: AppSpacing.xxs),
                            Text(
                              'Private to your account — never shown to other users.',
                              style: textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Card(
                child: Column(
                  children: [
                    const ListTile(
                      leading: Icon(Icons.check_circle_outline),
                      title: Text('Signed In'),
                      subtitle: Text(
                        'Active Supabase phone session with provisioned LocalExchange identity',
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.sms_outlined),
                      title: const Text('Verification Status'),
                      subtitle: Text(
                        identity?.basicVerificationStatus.label ??
                            'Phone OTP verified (not KYC or government ID verification)',
                      ),
                    ),
                    if (identity != null) ...[
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.location_city_outlined),
                        title: const Text('City & Language'),
                        subtitle: Text(
                          '${identity.preferredCity} • ${ProfileValidator.languageLabel(identity.preferredLanguage)}',
                        ),
                      ),
                      if (identity.bio != null &&
                          identity.bio!.trim().isNotEmpty) ...[
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.notes_rounded),
                          title: const Text('Bio'),
                          subtitle: Text(identity.bio!),
                        ),
                      ],
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.shield_outlined),
                        title: const Text('Reliability Standing'),
                        subtitle: Text(
                          '${identity.reliabilityTier.label} • ${identity.completedExchangesCount} completed exchanges (server-managed)',
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (identityState.errorMessage != null ||
                  authState.errorMessage != null) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  identityState.errorMessage ?? authState.errorMessage!,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              if (identity != null) ...[
                LexPrimaryButton(
                  label: 'Edit Profile',
                  icon: Icons.edit_outlined,
                  onPressed: () => context.push(RouteNames.profileEditPath),
                ),
                const SizedBox(height: AppSpacing.sm),
                LexSecondaryButton(
                  label: 'Blocked Users',
                  icon: Icons.block_outlined,
                  onPressed: () => context.push(RouteNames.blockedUsersPath),
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              LexSecondaryButton(
                label: authState.isBusy ? 'Signing Out...' : 'Sign Out',
                icon: Icons.logout_rounded,
                onPressed: authState.isBusy
                    ? null
                    : () => ref.read(authProvider.notifier).signOut(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
