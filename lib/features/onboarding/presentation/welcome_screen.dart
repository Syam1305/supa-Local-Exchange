import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/config/env_config.dart';
import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/non_custodial_banner.dart';
import '../../auth/presentation/auth_provider.dart';

/// Welcome screen introducing the non-custodial platform boundary and
/// launching Phone OTP Sign-In.
class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final envConfig = ref.watch(envConfigProvider);
    final authState = ref.watch(authProvider);
    final showDevDiagnostics = envConfig.isDiagnosticsEnabled;
    final authNotice = authState.statusNotice ?? authState.errorMessage;

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: AppSpacing.screenPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: AppSpacing.lg),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.xxs,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Text(
                  'Non-Custodial Peer Coordination',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Coordinate nearby cash & UPI swaps safely',
                style: textTheme.headlineMedium,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'LocalExchange helps people with opposite cash and UPI liquidity needs discover nearby matches, agree on a public meeting spot, and coordinate offline.',
                style: textTheme.bodyLarge,
              ),
              const SizedBox(height: AppSpacing.lg),
              const NonCustodialBanner(),
              const SizedBox(height: AppSpacing.lg),
              const _PrincipleTile(
                icon: Icons.account_tree_outlined,
                title: 'Flexible Partial Matching',
                subtitle:
                    'Split a larger liquidity need across multiple nearby counterparties.',
              ),
              const SizedBox(height: AppSpacing.sm),
              const _PrincipleTile(
                icon: Icons.visibility_off_outlined,
                title: 'Privacy First',
                subtitle:
                    'Discovery uses approximate zones only. Personal phone numbers are never shared.',
              ),
              const SizedBox(height: AppSpacing.sm),
              const _PrincipleTile(
                icon: Icons.place_outlined,
                title: 'Public Meeting Points',
                subtitle:
                    'Coordinate in well-lit public places and confirm completion independently.',
              ),
              const SizedBox(height: AppSpacing.xl),
              if (authNotice != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: authState.errorMessage != null
                        ? colorScheme.errorContainer
                        : colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Text(
                    authNotice,
                    style: textTheme.bodySmall?.copyWith(
                      color: authState.errorMessage != null
                          ? colorScheme.onErrorContainer
                          : colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              LexPrimaryButton(
                label: 'Sign In with Phone OTP',
                icon: Icons.phone_android_outlined,
                onPressed: () => context.push(RouteNames.phoneAuthPath),
              ),
              if (showDevDiagnostics) ...[
                const SizedBox(height: AppSpacing.sm),
                LexSecondaryButton(
                  label: 'Backend Diagnostics (Dev)',
                  icon: Icons.network_check_rounded,
                  onPressed: () => context.push(RouteNames.diagnosticsPath),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PrincipleTile extends StatelessWidget {
  const _PrincipleTile({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: colorScheme.primary),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: textTheme.titleMedium),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(subtitle, style: textTheme.bodyMedium),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
