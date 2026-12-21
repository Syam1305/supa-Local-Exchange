import 'dart:convert';

import 'package:flutter/foundation.dart';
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
  invalidEnvironment,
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
    this.isReleaseBuild = kReleaseMode,
    this.isEnvironmentExplicit = true,
    this.allowedProductionHosts = const <String>[],
  });

  factory EnvConfig.fromDartDefines() {
    const rawEnv = String.fromEnvironment('APP_ENV', defaultValue: '');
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
    const rawAllowedHosts = String.fromEnvironment(
      'ALLOWED_SUPABASE_HOSTS',
      defaultValue: '',
    );

    final trimmedEnv = rawEnv.trim();
    final allowedHosts = rawAllowedHosts
        .split(',')
        .map((h) => h.trim().toLowerCase())
        .where((h) => h.isNotEmpty)
        .toList(growable: false);

    return EnvConfig(
      environment: AppEnvironment.fromString(
        trimmedEnv.isEmpty ? 'development' : trimmedEnv,
      ),
      isEnvironmentExplicit: trimmedEnv.isNotEmpty,
      appName: appName,
      supabaseUrl: supabaseUrl.trim(),
      supabaseAnonKey: supabaseAnonKey.trim(),
      livekitWssUrl: livekitWssUrl.trim(),
      allowedProductionHosts: allowedHosts,
    );
  }

  final AppEnvironment environment;
  final bool isEnvironmentExplicit;
  final String appName;
  final String supabaseUrl;
  final String supabaseAnonKey;
  final String livekitWssUrl;
  final List<String> allowedProductionHosts;
  final bool isReleaseBuild;

  bool get isProduction => environment == AppEnvironment.production;

  bool get isStaging => environment == AppEnvironment.staging;

  /// Internal diagnostics are strictly disabled in production environments and
  /// release builds (`kReleaseMode`), preventing compile-time or runtime bypass.
  bool get isDiagnosticsEnabled => !isReleaseBuild && !isProduction;

  bool get isSupabaseConfigured =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

  /// Validates that Supabase config uses HTTPS in staging/production/release
  /// builds, allows HTTP only for explicit local/private development hosts in
  /// non-release development builds, enforces optional host allowlists, and
  /// rejects `service_role` / `sb_secret_` credentials.
  SupabaseConfigStatus validateSupabaseConfig() {
    if (isReleaseBuild &&
        (!isEnvironmentExplicit || environment == AppEnvironment.development)) {
      return SupabaseConfigStatus.invalidEnvironment;
    }

    if (!isSupabaseConfigured) {
      return SupabaseConfigStatus.unconfigured;
    }

    final trimmedUrl = supabaseUrl.trim();
    if (trimmedUrl != supabaseUrl || RegExp(r'\s').hasMatch(trimmedUrl)) {
      return SupabaseConfigStatus.invalidUrl;
    }

    final uri = Uri.tryParse(trimmedUrl);
    if (uri == null ||
        !uri.hasScheme ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return SupabaseConfigStatus.invalidUrl;
    }

    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final isLocalHost = _isLocalOrPrivateHost(host);

    if (isReleaseBuild || isProduction || isStaging) {
      if (scheme != 'https' || isLocalHost) {
        return SupabaseConfigStatus.invalidUrl;
      }
      if ((isProduction || isReleaseBuild) &&
          allowedProductionHosts.isNotEmpty &&
          !_matchesAllowedHost(host, allowedProductionHosts)) {
        return SupabaseConfigStatus.invalidUrl;
      }
    } else {
      // Non-release development: permit HTTPS or local/private HTTP only.
      if (scheme == 'http') {
        if (!isLocalHost) {
          return SupabaseConfigStatus.invalidUrl;
        }
      } else if (scheme != 'https') {
        return SupabaseConfigStatus.invalidUrl;
      }
    }

    if (isForbiddenSecretKey(supabaseAnonKey)) {
      return SupabaseConfigStatus.forbiddenSecretKey;
    }

    return SupabaseConfigStatus.valid;
  }

  static bool _matchesAllowedHost(String host, List<String> allowedHosts) {
    for (final raw in allowedHosts) {
      final candidate = raw.trim().toLowerCase();
      if (candidate.isEmpty) continue;
      if (host == candidate) return true;
    }
    return false;
  }

  static bool _isLocalOrPrivateHost(String host) {
    if (host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host == '0.0.0.0' ||
        host == '10.0.2.2' ||
        host == '10.0.3.2' ||
        host.endsWith('.local') ||
        host.endsWith('.localhost')) {
      return true;
    }
    final parts = host.split('.');
    if (parts.length == 4) {
      final octets = parts.map(int.tryParse).toList();
      if (octets.every((o) => o != null && o >= 0 && o <= 255)) {
        final a = octets[0]!;
        final b = octets[1]!;
        if (a == 10 || a == 127) return true;
        if (a == 192 && b == 168) return true;
        if (a == 172 && b >= 16 && b <= 31) return true;
      }
    }
    return false;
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
