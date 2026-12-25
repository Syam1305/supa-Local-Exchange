import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../auth/presentation/auth_provider.dart';
import '../domain/identity_state.dart';
import 'identity_provider.dart';

/// Blocking setup gate shown immediately after OTP authentication or session
/// restoration while `provision_user()` completes, or when provisioning fails.
///
/// Prevents entering authenticated app screens if platform identity setup fails.
class IdentitySetupScreen extends ConsumerWidget {
  const IdentitySetupScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identityState = ref.watch(identityProvider);
    final authState = ref.watch(authProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (identityState.status == IdentityProvisioningStatus.loading ||
        identityState.status == IdentityProvisioningStatus.unauthenticated) {
      return Scaffold(
        appBar: AppBar(title: const Text('Account Setup')),
        body: const LexLoadingIndicator(
          message: 'Setting up your LocalExchange identity...',
        ),
      );
    }

    final isSuspended = identityState.errorCode == 'account_suspended';
    final isDeleted = identityState.errorCode == 'account_deleted';
    final isPendingDeletion =
        identityState.errorCode == 'account_pending_deletion';
    final isNonRetryableAccountState =
        isSuspended || isDeleted || isPendingDeletion;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Account Setup'),
        actions: [
          TextButton(
            onPressed: () => context.push(RouteNames.diagnosticsPath),
            child: const Text('Diagnostics'),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: AppSpacing.screenPadding,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(
                  isNonRetryableAccountState
                      ? Icons.block_outlined
                      : Icons.cloud_off_outlined,
                  size: 48,
                  color: colorScheme.error,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  isDeleted
                      ? 'Account Deleted'
                      : isPendingDeletion
                      ? 'Account Deletion Pending'
                      : isSuspended
                      ? 'Account Not Active'
                      : 'Could Not Complete Setup',
                  style: textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  identityState.errorMessage ??
                      'We could not verify your LocalExchange profile right now.',
                  style: textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.xl),
                if (isPendingDeletion) ...[
                  LexPrimaryButton(
                    label: 'View Deletion Status',
                    icon: Icons.privacy_tip_outlined,
                    onPressed: () => context.go(RouteNames.deleteAccountPath),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ] else if (!isNonRetryableAccountState) ...[
                  LexPrimaryButton(
                    label: 'Retry Setup',
                    icon: Icons.refresh_rounded,
                    onPressed: () =>
                        ref.read(identityProvider.notifier).retryProvisioning(),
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
      ),
    );
  }
}
