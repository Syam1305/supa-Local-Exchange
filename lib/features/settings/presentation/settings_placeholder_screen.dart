import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/config/env_config.dart';
import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../app/theme/theme_provider.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/non_custodial_banner.dart';
import '../../../services/supabase_bootstrap.dart';
import '../../auth/presentation/auth_provider.dart';
import '../../moderation/presentation/moderation_provider.dart';

/// Stage 1 & 2 Settings placeholder screen with live ThemeMode switching and
/// non-secret environment & Supabase foundation status.
class SettingsPlaceholderScreen extends ConsumerWidget {
  const SettingsPlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final envConfig = ref.watch(envConfigProvider);
    final bootstrap = ref.watch(supabaseBootstrapProvider);
    final authState = ref.watch(authProvider);
    final modCapState = ref.watch(moderationCapabilityProvider);
    final textTheme = Theme.of(context).textTheme;
    final showDevDiagnostics = envConfig.isDiagnosticsEnabled;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(
        child: ListView(
          padding: AppSpacing.screenPadding,
          children: [
            Text('Appearance', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Theme Mode', style: textTheme.labelLarge),
                    const SizedBox(height: AppSpacing.sm),
                    SegmentedButton<ThemeMode>(
                      segments: const [
                        ButtonSegment(
                          value: ThemeMode.system,
                          label: Text('System'),
                          icon: Icon(Icons.brightness_auto_outlined),
                        ),
                        ButtonSegment(
                          value: ThemeMode.light,
                          label: Text('Light'),
                          icon: Icon(Icons.light_mode_outlined),
                        ),
                        ButtonSegment(
                          value: ThemeMode.dark,
                          label: Text('Dark'),
                          icon: Icon(Icons.dark_mode_outlined),
                        ),
                      ],
                      selected: {themeMode},
                      onSelectionChanged: (selected) {
                        ref
                            .read(themeModeProvider.notifier)
                            .setThemeMode(selected.first);
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text('Foundation Status', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.layers_outlined),
                    title: const Text('Environment'),
                    subtitle: Text(envConfig.environment.label),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: Icon(
                      bootstrap.isReady
                          ? Icons.cloud_done_outlined
                          : Icons.cloud_off_outlined,
                    ),
                    title: const Text('Backend Connection'),
                    subtitle: Text(
                      bootstrap.isReady
                          ? 'Supabase client initialized (Stage 2 foundation)'
                          : 'Unconfigured (Stage 2 foundation — offline safe)',
                    ),
                  ),
                ],
              ),
            ),
            if (modCapState.shouldExposeEntryPoint) ...[
              const SizedBox(height: AppSpacing.md),
              LexSecondaryButton(
                label: modCapState.requiresMfaStepUp
                    ? 'Moderator Workspace (MFA Required)'
                    : 'Moderator Workspace',
                icon: Icons.admin_panel_settings_outlined,
                onPressed: () => context.push(RouteNames.moderationPath),
              ),
            ],
            if (showDevDiagnostics) ...[
              const SizedBox(height: AppSpacing.md),
              LexSecondaryButton(
                label: 'Backend Diagnostics (Dev)',
                icon: Icons.network_check_rounded,
                onPressed: () => context.push(RouteNames.diagnosticsPath),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            Text('Safety & Privacy', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.block_outlined),
                    title: const Text('Blocked Users'),
                    subtitle: const Text(
                      'Manage users you have blocked across discovery, matches, and chat',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.push(RouteNames.blockedUsersPath),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: Icon(
                      Icons.delete_forever_outlined,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    title: Text(
                      'Delete Account',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: const Text(
                      'Permanently anonymize your profile and erase your sign-in account',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.push(RouteNames.deleteAccountPath),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const NonCustodialBanner(),
            const SizedBox(height: AppSpacing.lg),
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
    );
  }
}
