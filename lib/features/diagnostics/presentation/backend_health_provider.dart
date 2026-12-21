import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/config/env_config.dart';
import '../../../services/supabase_bootstrap.dart';
import '../data/supabase_health_repository.dart';
import '../domain/backend_health_state.dart';

/// Manages Stage 2 backend connectivity status via Riverpod [Notifier].
class BackendHealthNotifier extends Notifier<BackendHealthState> {
  @override
  BackendHealthState build() {
    final envConfig = ref.watch(envConfigProvider);
    if (!envConfig.isDiagnosticsEnabled) {
      return const BackendHealthState.unavailable(
        'Diagnostics are disabled in production builds.',
      );
    }
    final bootstrap = ref.watch(supabaseBootstrapProvider);
    if (bootstrap.status == SupabaseBootstrapStatus.unconfigured) {
      return BackendHealthState.unconfigured(bootstrap.message);
    }
    if (!bootstrap.isReady) {
      return BackendHealthState.unavailable(bootstrap.message);
    }
    return const BackendHealthState.unavailable(
      'Configured locally; run a live check to verify server connectivity.',
    );
  }

  Future<void> checkConnectivity() async {
    if (!ref.read(envConfigProvider).isDiagnosticsEnabled) {
      state = const BackendHealthState.unavailable(
        'Diagnostics are disabled in production builds.',
      );
      return;
    }
    state = const BackendHealthState.checking();
    final repo = ref.read(backendHealthRepositoryProvider);
    state = await repo.checkHealth();
  }
}

final backendHealthProvider =
    NotifierProvider<BackendHealthNotifier, BackendHealthState>(
      BackendHealthNotifier.new,
    );
