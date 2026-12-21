import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/config/env_config.dart';
import 'package:local_exchange/core/logging/app_logger.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';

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

    test(
      '1. accepts valid production HTTPS URL and enforces optional host allowlist',
      () {
        final prodValid = EnvConfig(
          environment: AppEnvironment.production,
          appName: 'LocalExchange',
          supabaseUrl: 'https://odfnltinkpjwsafvjbon.supabase.co',
          supabaseAnonKey: _fakeJwtWithRole('anon'),
          livekitWssUrl: '',
          isReleaseBuild: true,
          allowedProductionHosts: const ['odfnltinkpjwsafvjbon.supabase.co'],
        );
        expect(prodValid.validateSupabaseConfig(), SupabaseConfigStatus.valid);
        expect(prodValid.isSupabaseValid, isTrue);

        final prodUnexpectedHost = EnvConfig(
          environment: AppEnvironment.production,
          appName: 'LocalExchange',
          supabaseUrl: 'https://unexpected.supabase.co',
          supabaseAnonKey: _fakeJwtWithRole('anon'),
          livekitWssUrl: '',
          isReleaseBuild: true,
          allowedProductionHosts: const ['odfnltinkpjwsafvjbon.supabase.co'],
        );
        expect(
          prodUnexpectedHost.validateSupabaseConfig(),
          SupabaseConfigStatus.invalidUrl,
        );
      },
    );

    test('2. rejects HTTP URL in production builds', () async {
      final prodHttp = EnvConfig(
        environment: AppEnvironment.production,
        appName: 'LocalExchange',
        supabaseUrl: 'http://odfnltinkpjwsafvjbon.supabase.co',
        supabaseAnonKey: _fakeJwtWithRole('anon'),
        livekitWssUrl: '',
        isReleaseBuild: false,
      );
      expect(
        prodHttp.validateSupabaseConfig(),
        SupabaseConfigStatus.invalidUrl,
      );

      final bootstrap = await SupabaseBootstrap.initialize(prodHttp);
      expect(bootstrap.status, SupabaseBootstrapStatus.configurationError);
      expect(bootstrap.isReady, isFalse);
    });

    test('3. rejects missing production URL', () {
      final missingUrl = EnvConfig(
        environment: AppEnvironment.production,
        appName: 'LocalExchange',
        supabaseUrl: '',
        supabaseAnonKey: _fakeJwtWithRole('anon'),
        livekitWssUrl: '',
        isReleaseBuild: true,
      );
      expect(
        missingUrl.validateSupabaseConfig(),
        SupabaseConfigStatus.unconfigured,
      );
      expect(missingUrl.isSupabaseValid, isFalse);
    });

    test('4. rejects malformed, userinfo, query, and non-HTTP(S) URLs', () {
      for (final badUrl in [
        'not-a-url',
        'https://',
        'ftp://odfnltinkpjwsafvjbon.supabase.co',
        'https://user:pass@odfnltinkpjwsafvjbon.supabase.co',
        'https://odfnltinkpjwsafvjbon.supabase.co?foo=bar',
        'https://odfnltinkpjwsafvjbon.supabase.co#frag',
      ]) {
        final cfg = EnvConfig(
          environment: AppEnvironment.production,
          appName: 'LocalExchange',
          supabaseUrl: badUrl,
          supabaseAnonKey: _fakeJwtWithRole('anon'),
          livekitWssUrl: '',
        );
        expect(
          cfg.validateSupabaseConfig(),
          SupabaseConfigStatus.invalidUrl,
          reason: 'Expected invalidUrl for $badUrl',
        );
      }
    });

    test(
      '5. permits explicit local HTTP endpoints in non-release development only',
      () {
        for (final localUrl in [
          'http://127.0.0.1:54321',
          'http://localhost:54321',
          'http://10.0.2.2:54321',
          'http://192.168.1.42:54321',
        ]) {
          final devLocal = EnvConfig(
            environment: AppEnvironment.development,
            appName: 'LocalExchange',
            supabaseUrl: localUrl,
            supabaseAnonKey: _fakeJwtWithRole('anon'),
            livekitWssUrl: '',
            isReleaseBuild: false,
          );
          expect(
            devLocal.validateSupabaseConfig(),
            SupabaseConfigStatus.valid,
            reason: 'Expected valid local dev URL for $localUrl',
          );
        }

        final devPublicHttp = EnvConfig(
          environment: AppEnvironment.development,
          appName: 'LocalExchange',
          supabaseUrl: 'http://public-api.example.com',
          supabaseAnonKey: _fakeJwtWithRole('anon'),
          livekitWssUrl: '',
          isReleaseBuild: false,
        );
        expect(
          devPublicHttp.validateSupabaseConfig(),
          SupabaseConfigStatus.invalidUrl,
        );
      },
    );

    test('6. staging enforces HTTPS and rejects HTTP or loopback URLs', () {
      final stagingHttps = EnvConfig(
        environment: AppEnvironment.staging,
        appName: 'LocalExchange',
        supabaseUrl: 'https://staging.supabase.co',
        supabaseAnonKey: _fakeJwtWithRole('anon'),
        livekitWssUrl: '',
        isReleaseBuild: false,
      );
      expect(stagingHttps.validateSupabaseConfig(), SupabaseConfigStatus.valid);

      final stagingHttp = EnvConfig(
        environment: AppEnvironment.staging,
        appName: 'LocalExchange',
        supabaseUrl: 'http://staging.supabase.co',
        supabaseAnonKey: _fakeJwtWithRole('anon'),
        livekitWssUrl: '',
      );
      expect(
        stagingHttp.validateSupabaseConfig(),
        SupabaseConfigStatus.invalidUrl,
      );

      final stagingLocalHttps = EnvConfig(
        environment: AppEnvironment.staging,
        appName: 'LocalExchange',
        supabaseUrl: 'https://127.0.0.1:54321',
        supabaseAnonKey: _fakeJwtWithRole('anon'),
        livekitWssUrl: '',
      );
      expect(
        stagingLocalHttps.validateSupabaseConfig(),
        SupabaseConfigStatus.invalidUrl,
      );
    });

    test(
      '7. release build rejects development environment and development URLs',
      () async {
        final releaseDevEnv = EnvConfig(
          environment: AppEnvironment.development,
          appName: 'LocalExchange',
          supabaseUrl: 'https://odfnltinkpjwsafvjbon.supabase.co',
          supabaseAnonKey: _fakeJwtWithRole('anon'),
          livekitWssUrl: '',
          isReleaseBuild: true,
        );
        expect(
          releaseDevEnv.validateSupabaseConfig(),
          SupabaseConfigStatus.invalidEnvironment,
        );

        final releaseLocalUrl = EnvConfig(
          environment: AppEnvironment.production,
          appName: 'LocalExchange',
          supabaseUrl: 'http://10.0.2.2:54321',
          supabaseAnonKey: _fakeJwtWithRole('anon'),
          livekitWssUrl: '',
          isReleaseBuild: true,
        );
        expect(
          releaseLocalUrl.validateSupabaseConfig(),
          SupabaseConfigStatus.invalidUrl,
        );

        final bootstrap = await SupabaseBootstrap.initialize(releaseDevEnv);
        expect(bootstrap.status, SupabaseBootstrapStatus.configurationError);
        expect(bootstrap.isReady, isFalse);
      },
    );

    test(
      '8. release build rejects missing environment configuration without dev fallback',
      () async {
        final releaseImplicitEnv = EnvConfig(
          environment: AppEnvironment.production,
          isEnvironmentExplicit: false,
          appName: 'LocalExchange',
          supabaseUrl: 'https://odfnltinkpjwsafvjbon.supabase.co',
          supabaseAnonKey: _fakeJwtWithRole('anon'),
          livekitWssUrl: '',
          isReleaseBuild: true,
        );
        expect(
          releaseImplicitEnv.validateSupabaseConfig(),
          SupabaseConfigStatus.invalidEnvironment,
        );

        final releaseEmptyConfig = EnvConfig(
          environment: AppEnvironment.production,
          isEnvironmentExplicit: true,
          appName: 'LocalExchange',
          supabaseUrl: '',
          supabaseAnonKey: '',
          livekitWssUrl: '',
          isReleaseBuild: true,
        );
        expect(
          releaseEmptyConfig.validateSupabaseConfig(),
          SupabaseConfigStatus.unconfigured,
        );
        expect(releaseEmptyConfig.isSupabaseValid, isFalse);

        final bootstrap = await SupabaseBootstrap.initialize(
          releaseImplicitEnv,
        );
        expect(bootstrap.status, SupabaseBootstrapStatus.configurationError);
        expect(bootstrap.isReady, isFalse);
      },
    );
  });
}
