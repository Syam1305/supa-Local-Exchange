import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/config/env_config.dart';
import 'package:local_exchange/app/theme/app_theme.dart';
import 'package:local_exchange/features/diagnostics/data/supabase_health_repository.dart';
import 'package:local_exchange/features/diagnostics/domain/backend_health_state.dart';
import 'package:local_exchange/features/diagnostics/presentation/backend_diagnostics_screen.dart';
import 'package:local_exchange/features/diagnostics/presentation/backend_health_provider.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';

class _FakeBackendHealthRepository implements BackendHealthRepository {
  _FakeBackendHealthRepository(this.result);

  final BackendHealthState result;

  @override
  Future<BackendHealthState> checkHealth() async => result;
}

void main() {
  group('SupabaseBootstrap', () {
    test(
      'handles unconfigured environment gracefully without crashing',
      () async {
        const config = EnvConfig(
          environment: AppEnvironment.development,
          appName: 'LocalExchange',
          supabaseUrl: '',
          supabaseAnonKey: '',
          livekitWssUrl: '',
        );

        final result = await SupabaseBootstrap.initialize(config);
        expect(result.status, SupabaseBootstrapStatus.unconfigured);
        expect(result.isReady, isFalse);
        expect(result.client, isNull);
      },
    );

    test('blocks service_role JWT during bootstrap', () async {
      final header = base64Url.encode(utf8.encode('{"alg":"HS256"}'));
      final payload = base64Url.encode(utf8.encode('{"role":"service_role"}'));
      final config = EnvConfig(
        environment: AppEnvironment.development,
        appName: 'LocalExchange',
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: '$header.$payload.sig',
        livekitWssUrl: '',
      );

      final result = await SupabaseBootstrap.initialize(config);
      expect(result.status, SupabaseBootstrapStatus.configurationError);
      expect(result.isReady, isFalse);
    });
  });

  group('BackendHealthNotifier & BackendDiagnosticsScreen', () {
    test('defaults to unconfigured when Supabase is not configured', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final state = container.read(backendHealthProvider);
      expect(state.status, BackendHealthStatus.unconfigured);
    });

    test('updates state from repository without faking connectivity', () async {
      final container = ProviderContainer(
        overrides: [
          backendHealthRepositoryProvider.overrideWithValue(
            _FakeBackendHealthRepository(
              BackendHealthState.connected(
                postgisAvailable: true,
                checkedAt: DateTime(2026, 11, 27),
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(backendHealthProvider.notifier).checkConnectivity();
      final state = container.read(backendHealthProvider);
      expect(state.status, BackendHealthStatus.connected);
      expect(state.postgisAvailable, isTrue);
    });

    testWidgets('BackendDiagnosticsScreen renders status and checks health', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            backendHealthRepositoryProvider.overrideWithValue(
              _FakeBackendHealthRepository(
                const BackendHealthState.unavailable(
                  'No local Supabase server running.',
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: const BackendDiagnosticsScreen(),
          ),
        ),
      );

      expect(find.text('Backend Diagnostics (Dev)'), findsOneWidget);
      expect(find.text('Unconfigured'), findsOneWidget);

      await tester.tap(find.text('Check Backend Connection'));
      await tester.pumpAndSettle();

      expect(find.text('Unavailable'), findsOneWidget);
      expect(find.text('No local Supabase server running.'), findsOneWidget);
    });
  });
}
