import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/config/env_config.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/widgets/lex_button.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../../services/supabase_bootstrap.dart';
import '../domain/backend_health_state.dart';
import 'backend_health_provider.dart';

/// Development-only diagnostic screen for verifying Supabase configuration and
/// live connectivity without exposing secret credentials.
class BackendDiagnosticsScreen extends ConsumerWidget {
  const BackendDiagnosticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final envConfig = ref.watch(envConfigProvider);
    if (!envConfig.isDiagnosticsEnabled) {
      return Scaffold(
        appBar: AppBar(title: const Text('Unavailable')),
        body: const LexEmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'Diagnostics Disabled',
          description:
              'Internal backend diagnostics are unavailable in production builds.',
        ),
      );
    }
    final bootstrap = ref.watch(supabaseBootstrapProvider);
    final health = ref.watch(backendHealthProvider);
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Backend Diagnostics (Dev)')),
      body: SafeArea(
        child: ListView(
          padding: AppSpacing.screenPadding,
          children: [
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
                    leading: const Icon(
                      Icons.settings_input_component_outlined,
                    ),
                    title: const Text('Supabase Bootstrap Status'),
                    subtitle: Text(_bootstrapLabel(bootstrap.status)),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: Icon(_healthIcon(health.status)),
                    title: const Text('Live Health Status'),
                    subtitle: Text(_healthLabel(health.status)),
                  ),
                  if (health.postgisAvailable != null) ...[
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.public_outlined),
                      title: const Text('PostGIS Extension'),
                      subtitle: Text(
                        health.postgisAvailable!
                            ? 'Available (verified via health_ping)'
                            : 'Not detected',
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (health.status == BackendHealthStatus.checking)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
                child: LexLoadingIndicator(
                  message: 'Verifying live Supabase health_ping...',
                ),
              )
            else
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Diagnostic Details', style: textTheme.titleMedium),
                      const SizedBox(height: AppSpacing.xs),
                      Text(health.message, style: textTheme.bodyMedium),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.lg),
            LexPrimaryButton(
              label: 'Check Backend Connection',
              icon: Icons.network_check_rounded,
              isLoading: health.status == BackendHealthStatus.checking,
              onPressed: () {
                ref.read(backendHealthProvider.notifier).checkConnectivity();
              },
            ),
          ],
        ),
      ),
    );
  }

  String _bootstrapLabel(SupabaseBootstrapStatus status) {
    switch (status) {
      case SupabaseBootstrapStatus.unconfigured:
        return 'Unconfigured (offline foundation mode)';
      case SupabaseBootstrapStatus.initialized:
        return 'Initialized (client ready)';
      case SupabaseBootstrapStatus.configurationError:
        return 'Configuration Error';
      case SupabaseBootstrapStatus.initializationFailed:
        return 'Initialization Failed';
    }
  }

  String _healthLabel(BackendHealthStatus status) {
    switch (status) {
      case BackendHealthStatus.unconfigured:
        return 'Unconfigured';
      case BackendHealthStatus.checking:
        return 'Checking...';
      case BackendHealthStatus.connected:
        return 'Connected';
      case BackendHealthStatus.unavailable:
        return 'Unavailable';
    }
  }

  IconData _healthIcon(BackendHealthStatus status) {
    switch (status) {
      case BackendHealthStatus.unconfigured:
        return Icons.cloud_off_outlined;
      case BackendHealthStatus.checking:
        return Icons.sync_rounded;
      case BackendHealthStatus.connected:
        return Icons.cloud_done_outlined;
      case BackendHealthStatus.unavailable:
        return Icons.cloud_off_rounded;
    }
  }
}
