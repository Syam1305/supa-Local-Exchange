import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Deployment environment for client-side configuration.
enum AppEnvironment {
  development,
  staging,
  production;

  static AppEnvironment fromString(String value) {
    switch (value.trim().toLowerCase()) {
      case 'staging':
        return AppEnvironment.staging;
      case 'production':
      case 'prod':
        return AppEnvironment.production;
      case 'development':
      case 'dev':
      default:
        return AppEnvironment.development;
    }
  }

  String get label {
    switch (this) {
      case AppEnvironment.development:
        return 'Development';
      case AppEnvironment.staging:
        return 'Staging';
      case AppEnvironment.production:
        return 'Production';
    }
  }
}

/// Validation result for client-side Supabase configuration.
enum SupabaseConfigStatus {
  unconfigured,
  valid,
  invalidUrl,
  forbiddenSecretKey,
}

/// Public client configuration injected via `--dart-define` or
/// `--dart-define-from-file`.
///
/// Never stores `SUPABASE_SERVICE_ROLE_KEY`, database passwords, or any
/// third-party server secret.
class EnvConfig {
  const EnvConfig({
    required this.environment,
    required this.appName,
    required this.supabaseUrl,
    required this.supabaseAnonKey,
    required this.livekitWssUrl,
  });

  factory EnvConfig.fromDartDefines() {
    const rawEnv = String.fromEnvironment(
      'APP_ENV',
      defaultValue: 'development',
    );
    const appName = String.fromEnvironment(
      'APP_NAME',
      defaultValue: 'LocalExchange',
    );
    const supabaseUrl = String.fromEnvironment(
      'SUPABASE_URL',
      defaultValue: '',
    );
    const supabaseAnonKey = String.fromEnvironment(
      'SUPABASE_ANON_KEY',
      defaultValue: '',
    );
    const livekitWssUrl = String.fromEnvironment(
      'LIVEKIT_WSS_URL',
      defaultValue: '',
    );

    return EnvConfig(
      environment: AppEnvironment.fromString(rawEnv),
      appName: appName,
      supabaseUrl: supabaseUrl.trim(),
      supabaseAnonKey: supabaseAnonKey.trim(),
      livekitWssUrl: livekitWssUrl.trim(),
    );
  }

  final AppEnvironment environment;
  final String appName;
  final String supabaseUrl;
  final String supabaseAnonKey;
  final String livekitWssUrl;

  bool get isSupabaseConfigured =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

  /// Validates that Supabase config uses a valid HTTP/HTTPS URL and never
  /// embeds a Supabase `service_role` or `sb_secret_` credential.
  SupabaseConfigStatus validateSupabaseConfig() {
    if (!isSupabaseConfigured) {
      return SupabaseConfigStatus.unconfigured;
    }

    final uri = Uri.tryParse(supabaseUrl);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      return SupabaseConfigStatus.invalidUrl;
    }

    if (isForbiddenSecretKey(supabaseAnonKey)) {
      return SupabaseConfigStatus.forbiddenSecretKey;
    }

    return SupabaseConfigStatus.valid;
  }

  bool get isSupabaseValid =>
      validateSupabaseConfig() == SupabaseConfigStatus.valid;

  /// Detects Supabase secret/service-role credentials so they are rejected
  /// before initialization.
  static bool isForbiddenSecretKey(String key) {
    if (key.startsWith('sb_secret_')) {
      return true;
    }
    final parts = key.split('.');
    if (parts.length == 3) {
      try {
        final normalized = base64Url.normalize(parts[1]);
        final decoded = utf8.decode(base64Url.decode(normalized));
        final payload = jsonDecode(decoded);
        if (payload is Map<String, dynamic> &&
            payload['role'] == 'service_role') {
          return true;
        }
      } catch (_) {
        // Non-JWT or malformed key; handled elsewhere without throwing.
      }
    }
    return false;
  }
}

final envConfigProvider = Provider<EnvConfig>((ref) {
  return EnvConfig.fromDartDefines();
});
