import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../app/config/env_config.dart';
import '../core/logging/app_logger.dart';

enum SupabaseBootstrapStatus {
  unconfigured,
  initialized,
  configurationError,
  initializationFailed,
}

/// Immutable result of the single startup Supabase initialization attempt.
class SupabaseBootstrapResult {
  const SupabaseBootstrapResult({
    required this.status,
    required this.message,
    this.client,
  });

  final SupabaseBootstrapStatus status;
  final String message;
  final SupabaseClient? client;

  bool get isReady =>
      status == SupabaseBootstrapStatus.initialized && client != null;
}

/// Handles single-instance Supabase initialization outside UI widgets.
class SupabaseBootstrap {
  const SupabaseBootstrap._();

  static Future<SupabaseBootstrapResult> initialize(EnvConfig config) async {
    final validation = config.validateSupabaseConfig();
    switch (validation) {
      case SupabaseConfigStatus.unconfigured:
        AppLogger.info(
          'SupabaseBootstrap',
          'Supabase is unconfigured (${config.environment.label}); running in offline foundation mode.',
        );
        return const SupabaseBootstrapResult(
          status: SupabaseBootstrapStatus.unconfigured,
          message:
              'Supabase URL and anon/publishable key are not configured. Pass --dart-define-from-file=env.dev.local.json when ready.',
        );
      case SupabaseConfigStatus.invalidUrl:
        AppLogger.warning(
          'SupabaseBootstrap',
          'Supabase configuration rejected: invalid SUPABASE_URL scheme or host.',
        );
        return const SupabaseBootstrapResult(
          status: SupabaseBootstrapStatus.configurationError,
          message:
              'Invalid SUPABASE_URL configuration. Expected an http(s) project URL.',
        );
      case SupabaseConfigStatus.forbiddenSecretKey:
        AppLogger.error(
          'SupabaseBootstrap',
          'Security violation blocked: service_role/secret key must never be used in Flutter.',
        );
        return const SupabaseBootstrapResult(
          status: SupabaseBootstrapStatus.configurationError,
          message:
              'Blocked forbidden server secret key. Use only the public anon/publishable key.',
        );
      case SupabaseConfigStatus.valid:
        break;
    }

    try {
      final existing = _tryGetExistingClient();
      if (existing != null) {
        return SupabaseBootstrapResult(
          status: SupabaseBootstrapStatus.initialized,
          message: 'Supabase client initialized.',
          client: existing,
        );
      }

      final instance = await Supabase.initialize(
        url: config.supabaseUrl,
        publishableKey: config.supabaseAnonKey,
      );
      AppLogger.info(
        'SupabaseBootstrap',
        'Supabase client initialized for ${config.environment.label}.',
      );
      return SupabaseBootstrapResult(
        status: SupabaseBootstrapStatus.initialized,
        message: 'Supabase client initialized.',
        client: instance.client,
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseBootstrap',
        'Supabase initialization failed safely without crashing app.',
        err,
      );
      return const SupabaseBootstrapResult(
        status: SupabaseBootstrapStatus.initializationFailed,
        message:
            'Supabase initialization failed. Verify local or project configuration.',
      );
    }
  }

  static SupabaseClient? _tryGetExistingClient() {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }
}

final supabaseBootstrapProvider = Provider<SupabaseBootstrapResult>((ref) {
  return const SupabaseBootstrapResult(
    status: SupabaseBootstrapStatus.unconfigured,
    message: 'Supabase bootstrap was not initialized.',
  );
});
