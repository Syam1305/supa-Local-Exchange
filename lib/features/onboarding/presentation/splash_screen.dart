import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/config/env_config.dart';
import '../../../app/router/app_router.dart';
import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../auth/domain/auth_state.dart';
import '../../auth/presentation/auth_provider.dart';

/// App initialization screen that validates local configuration before
/// entering the Welcome screen.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  Timer? _navigationTimer;
  bool _delayElapsed = false;
  bool _hasNavigated = false;

  @override
  void initState() {
    super.initState();
    final delay = ref.read(splashDelayProvider);
    final env = ref.read(envConfigProvider);
    AppLogger.info(
      'SplashScreen',
      'Bootstrapping LocalExchange (${env.environment.label})',
    );
    _navigationTimer = Timer(delay, () {
      if (!mounted) return;
      _delayElapsed = true;
      _tryNavigateWhenAuthReady(ref.read(authProvider).status);
    });
  }

  void _tryNavigateWhenAuthReady(AppAuthStatus authStatus) {
    if (!mounted || !_delayElapsed || _hasNavigated) return;
    if (authStatus == AppAuthStatus.loading) return;
    _hasNavigated = true;
    if (authStatus == AppAuthStatus.authenticated) {
      context.go(RouteNames.homePath);
    } else {
      context.go(RouteNames.welcomePath);
    }
  }

  @override
  void dispose() {
    _navigationTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AppAuthStatus>(authProvider.select((s) => s.status), (_, next) {
      _tryNavigateWhenAuthReady(next);
    });

    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: AppSpacing.screenPadding,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(AppRadius.xl),
                ),
                child: Icon(
                  Icons.swap_horiz_rounded,
                  size: 40,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text('LocalExchange', style: textTheme.headlineMedium),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Non-Custodial Peer Liquidity Coordination',
                style: textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.xl),
              const LexLoadingIndicator(
                message: 'Preparing application foundation...',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
