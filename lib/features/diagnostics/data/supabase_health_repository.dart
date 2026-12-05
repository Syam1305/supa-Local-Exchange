import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';
import '../domain/backend_health_state.dart';

/// Abstraction for verifying live backend connectivity without coupling UI
/// directly to [SupabaseClient].
abstract class BackendHealthRepository {
  Future<BackendHealthState> checkHealth();
}

/// Executes a minimal read-only `health_ping` RPC against the configured
/// Supabase project. Never returns a fake connected state.
class SupabaseHealthRepository implements BackendHealthRepository {
  const SupabaseHealthRepository({
    required this.bootstrapResult,
    this.timeout = const Duration(seconds: 8),
  });

  final SupabaseBootstrapResult bootstrapResult;
  final Duration timeout;

  @override
  Future<BackendHealthState> checkHealth() async {
    if (bootstrapResult.status == SupabaseBootstrapStatus.unconfigured) {
      return BackendHealthState.unconfigured(bootstrapResult.message);
    }
    if (!bootstrapResult.isReady || bootstrapResult.client == null) {
      return BackendHealthState.unavailable(
        bootstrapResult.message,
        checkedAt: DateTime.now(),
      );
    }

    try {
      final response = await bootstrapResult.client!
          .rpc<dynamic>('health_ping')
          .timeout(timeout);

      if (response is Map && response['ok'] == true) {
        final postgis = response['postgis_available'];
        return BackendHealthState.connected(
          postgisAvailable: postgis is bool ? postgis : null,
          checkedAt: DateTime.now(),
        );
      }

      return BackendHealthState.unavailable(
        'Unexpected backend health response.',
        checkedAt: DateTime.now(),
      );
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseHealthRepository',
        'Health check PostgrestException (code: ${err.code})',
      );
      return BackendHealthState.unavailable(
        'Backend reachable but health_ping check failed (code: ${err.code ?? 'unknown'}). Ensure Stage 2 migrations are applied.',
        checkedAt: DateTime.now(),
      );
    } on TimeoutException {
      AppLogger.warning('SupabaseHealthRepository', 'Health check timed out.');
      return BackendHealthState.unavailable(
        'Connection to Supabase timed out.',
        checkedAt: DateTime.now(),
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseHealthRepository',
        'Backend health check failed.',
        err,
      );
      return BackendHealthState.unavailable(
        'Unable to reach Supabase backend. Verify network and local/cloud server status.',
        checkedAt: DateTime.now(),
      );
    }
  }
}

final backendHealthRepositoryProvider = Provider<BackendHealthRepository>((
  ref,
) {
  final bootstrap = ref.watch(supabaseBootstrapProvider);
  return SupabaseHealthRepository(bootstrapResult: bootstrap);
});
