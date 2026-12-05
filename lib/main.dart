import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/config/env_config.dart';
import 'services/supabase_bootstrap.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final envConfig = EnvConfig.fromDartDefines();
  final bootstrapResult = await SupabaseBootstrap.initialize(envConfig);

  runApp(
    ProviderScope(
      overrides: [
        envConfigProvider.overrideWithValue(envConfig),
        supabaseBootstrapProvider.overrideWithValue(bootstrapResult),
      ],
      child: const LocalExchangeApp(),
    ),
  );
}
