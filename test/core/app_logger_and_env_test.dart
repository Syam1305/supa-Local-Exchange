import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/config/env_config.dart';
import 'package:local_exchange/core/logging/app_logger.dart';

String _fakeJwtWithRole(String role) {
  final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}'));
  final payload = base64Url.encode(
    utf8.encode('{"role":"$role","iss":"supabase"}'),
  );
  return '$header.$payload.fakesig';
}

void main() {
  group('AppLogger.redact', () {
    test('redacts Indian mobile numbers and JWT tokens', () {
      const sample =
          'User +919876543210 sent token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.sig123';
      final redacted = AppLogger.redact(sample);
      expect(redacted, isNot(contains('9876543210')));
      expect(redacted, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
      expect(redacted, contains('[REDACTED_PHONE]'));
      expect(redacted, contains('[REDACTED_TOKEN]'));
    });
  });

  group('EnvConfig', () {
    test('parses environment names and defaults safely', () {
      expect(
        AppEnvironment.fromString('production'),
        AppEnvironment.production,
      );
      expect(AppEnvironment.fromString('staging'), AppEnvironment.staging);
      expect(AppEnvironment.fromString('unknown'), AppEnvironment.development);

      final config = EnvConfig.fromDartDefines();
      expect(config.appName, 'LocalExchange');
      expect(config.isSupabaseConfigured, isFalse);
      expect(
        config.validateSupabaseConfig(),
        SupabaseConfigStatus.unconfigured,
      );
    });

    test('validates Supabase URL and blocks service_role secret keys', () {
      final validConfig = EnvConfig(
        environment: AppEnvironment.development,
        appName: 'LocalExchange',
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: _fakeJwtWithRole('anon'),
        livekitWssUrl: '',
      );
      expect(validConfig.validateSupabaseConfig(), SupabaseConfigStatus.valid);
      expect(validConfig.isSupabaseValid, isTrue);

      final badUrlConfig = EnvConfig(
        environment: AppEnvironment.development,
        appName: 'LocalExchange',
        supabaseUrl: 'not-a-valid-url',
        supabaseAnonKey: _fakeJwtWithRole('anon'),
        livekitWssUrl: '',
      );
      expect(
        badUrlConfig.validateSupabaseConfig(),
        SupabaseConfigStatus.invalidUrl,
      );

      final serviceRoleConfig = EnvConfig(
        environment: AppEnvironment.development,
        appName: 'LocalExchange',
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: _fakeJwtWithRole('service_role'),
        livekitWssUrl: '',
      );
      expect(
        serviceRoleConfig.validateSupabaseConfig(),
        SupabaseConfigStatus.forbiddenSecretKey,
      );

      final sbSecretConfig = EnvConfig(
        environment: AppEnvironment.development,
        appName: 'LocalExchange',
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'sb_secret_example_not_allowed',
        livekitWssUrl: '',
      );
      expect(
        sbSecretConfig.validateSupabaseConfig(),
        SupabaseConfigStatus.forbiddenSecretKey,
      );
    });
  });
}
