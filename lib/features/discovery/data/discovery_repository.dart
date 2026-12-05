import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';
import '../domain/compatible_intent_match.dart';
import '../domain/discovery_state.dart';

/// Abstracts Stage 4 Phase 3 read-only compatible intent discovery for
/// deterministic Riverpod and UI testing.
abstract class DiscoveryRepository {
  Future<DiscoveryPage> discoverCompatibleIntents({
    required DiscoveryFilter filter,
    int limit = 20,
    DiscoveryCursor? cursor,
  });
}

/// Supabase RPC implementation of [DiscoveryRepository] calling
/// `public.discover_compatible_intents(...)`.
class SupabaseDiscoveryRepository implements DiscoveryRepository {
  const SupabaseDiscoveryRepository({
    required this.bootstrapResult,
    this.timeout = const Duration(seconds: 15),
  });

  final SupabaseBootstrapResult bootstrapResult;
  final Duration timeout;

  SupabaseClient _requireClient() {
    if (!bootstrapResult.isReady || bootstrapResult.client == null) {
      throw const ConfigurationException(
        'Backend service is not configured. Check environment setup.',
        code: 'supabase_unconfigured',
      );
    }
    return bootstrapResult.client!;
  }

  @override
  Future<DiscoveryPage> discoverCompatibleIntents({
    required DiscoveryFilter filter,
    int limit = 20,
    DiscoveryCursor? cursor,
  }) async {
    final client = _requireClient();
    try {
      final params = <String, dynamic>{
        'p_my_intent_id': filter.myIntentId,
        'p_caller_have_type': filter.myIntentId == null
            ? filter.callerHaveType.dbValue
            : null,
        'p_approx_lat': filter.myIntentId == null ? filter.hub.approxLat : null,
        'p_approx_lng': filter.myIntentId == null ? filter.hub.approxLng : null,
        'p_radius_meters': filter.radiusMeters,
        'p_min_amount_paise': filter.minAmountPaise,
        'p_max_amount_paise': filter.maxAmountPaise,
        'p_limit': limit,
        'p_cursor_band': cursor?.distanceBandRank,
        'p_cursor_created_at': cursor?.createdAt.toUtc().toIso8601String(),
        'p_cursor_id': cursor?.id,
      };

      final raw = await client
          .rpc('discover_compatible_intents', params: params)
          .timeout(timeout);

      final map = raw is Map<String, dynamic>
          ? raw
          : raw is Map
          ? Map<String, dynamic>.from(raw)
          : throw const UnexpectedAppException(
              'Received an invalid discovery response from the server.',
              code: 'invalid_payload',
            );

      final page = DiscoveryPage.fromJson(map);
      AppLogger.info(
        'SupabaseDiscoveryRepository',
        'Discovery returned ${page.items.length} compatible intent(s).',
      );
      return page;
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseDiscoveryRepository',
        'Discovery query rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Discovery search timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseDiscoveryRepository',
        'Unexpected discovery query failure',
        err,
      );
      throw const UnexpectedAppException(
        'Could not search nearby compatible intents right now.',
        code: 'discovery_unexpected',
      );
    }
  }

  AppException _mapPostgrestError(PostgrestException err) {
    final msg = err.message;
    if (msg.contains('UNAUTHORIZED') || msg.contains('NOT_PROVISIONED')) {
      return const AuthFailureException(
        'Your session is invalid or not provisioned. Please sign in again.',
        code: 'unauthorized',
      );
    }
    if (msg.contains('ACCOUNT_SUSPENDED')) {
      return const AuthFailureException(
        'Your account is currently suspended or inactive.',
        code: 'account_suspended',
      );
    }
    if (msg.contains('PROFILE_INCOMPLETE')) {
      return const ValidationException(
        'Complete your profile before browsing compatible intents.',
        code: 'profile_incomplete',
      );
    }
    if (msg.contains('INTENT_NOT_FOUND')) {
      return const ValidationException(
        'Your selected intent could not be found.',
        code: 'intent_not_found',
      );
    }
    if (msg.contains('INTENT_NOT_DISCOVERABLE')) {
      return const ValidationException(
        'Only active or partially allocated intents can be used to find matches.',
        code: 'intent_not_discoverable',
      );
    }
    if (msg.contains('INVALID_AMOUNT')) {
      return const ValidationException(
        'Check your minimum/maximum INR amount filters (minimum ₹100).',
        code: 'invalid_amount',
      );
    }
    if (msg.contains('INVALID_RADIUS')) {
      return const ValidationException(
        'Search radius must be between 500 m and 25 km.',
        code: 'invalid_radius',
      );
    }
    if (msg.contains('INVALID_LOCALITY')) {
      return const ValidationException(
        'Select a valid approximate city zone.',
        code: 'invalid_locality',
      );
    }
    return UnexpectedAppException(
      'Unable to load compatible intents right now. Please try again.',
      code: err.code ?? 'rpc_error',
    );
  }
}

final discoveryRepositoryProvider = Provider<DiscoveryRepository>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapProvider);
  return SupabaseDiscoveryRepository(bootstrapResult: bootstrap);
});
