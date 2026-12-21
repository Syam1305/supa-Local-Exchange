import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';
import '../domain/liquidity_intent.dart';

/// Abstracts Stage 4 Phase 2 liquidity intent lifecycle operations for clean
/// Riverpod testing.
abstract class IntentRepository {
  Future<List<LiquidityIntent>> fetchMyIntents({bool includeHistory = true});

  Future<LiquidityIntent> createIntent({
    required LiquidityType haveType,
    required LiquidityType needType,
    required int requestedAmountPaise,
    required String areaLabel,
    required double approxLat,
    required double approxLng,
    required int discoveryRadiusMeters,
    required DateTime availableUntil,
    String? notes,
    String? idempotencyKey,
  });

  Future<LiquidityIntent> updateIntent({
    required String intentId,
    int? requestedAmountPaise,
    String? areaLabel,
    double? approxLat,
    double? approxLng,
    int? discoveryRadiusMeters,
    DateTime? availableUntil,
    String? notes,
    bool clearNotes = false,
    String? idempotencyKey,
  });

  Future<LiquidityIntent> setIntentPaused({
    required String intentId,
    required bool pause,
    String? idempotencyKey,
  });

  Future<LiquidityIntent> cancelIntent({
    required String intentId,
    String? reason,
    String? idempotencyKey,
  });
}

/// Supabase RPC implementation of [IntentRepository].
///
/// Calls `create_my_liquidity_intent`, `update_my_liquidity_intent`,
/// `pause_my_liquidity_intent`, `cancel_my_liquidity_intent`, and
/// `get_my_liquidity_intents`.
class SupabaseIntentRepository implements IntentRepository {
  SupabaseIntentRepository({
    required this.bootstrapResult,
    this.timeout = const Duration(seconds: 15),
  });

  final SupabaseBootstrapResult bootstrapResult;
  final Duration timeout;
  final Random _random = Random.secure();

  SupabaseClient _requireClient() {
    if (!bootstrapResult.isReady || bootstrapResult.client == null) {
      throw const ConfigurationException(
        'Backend service is not configured. Check environment setup.',
        code: 'supabase_unconfigured',
      );
    }
    return bootstrapResult.client!;
  }

  String _newUuidV4() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    return '${hex(bytes[0])}${hex(bytes[1])}${hex(bytes[2])}${hex(bytes[3])}-'
        '${hex(bytes[4])}${hex(bytes[5])}-'
        '${hex(bytes[6])}${hex(bytes[7])}-'
        '${hex(bytes[8])}${hex(bytes[9])}-'
        '${bytes[10].toRadixString(16).padLeft(2, '0')}'
        '${hex(bytes[11])}${hex(bytes[12])}${hex(bytes[13])}'
        '${hex(bytes[14])}${hex(bytes[15])}';
  }

  @override
  Future<List<LiquidityIntent>> fetchMyIntents({
    bool includeHistory = true,
  }) async {
    final client = _requireClient();
    try {
      final raw = await client
          .rpc(
            'get_my_liquidity_intents',
            params: <String, dynamic>{'p_include_history': includeHistory},
          )
          .timeout(timeout);

      if (raw is! List) {
        throw const UnexpectedAppException(
          'Received an unexpected response while loading your intents.',
          code: 'invalid_payload',
        );
      }
      return raw
          .whereType<Map>()
          .map(
            (item) => LiquidityIntent.fromJson(Map<String, dynamic>.from(item)),
          )
          .toList(growable: false);
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseIntentRepository',
        'Fetch intents rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Loading your intents timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseIntentRepository',
        'Unexpected error loading intents',
        err,
      );
      throw const UnexpectedAppException(
        'Could not load your liquidity intents right now.',
        code: 'fetch_intents_unexpected',
      );
    }
  }

  @override
  Future<LiquidityIntent> createIntent({
    required LiquidityType haveType,
    required LiquidityType needType,
    required int requestedAmountPaise,
    required String areaLabel,
    required double approxLat,
    required double approxLng,
    required int discoveryRadiusMeters,
    required DateTime availableUntil,
    String? notes,
    String? idempotencyKey,
  }) async {
    final client = _requireClient();
    try {
      final raw = await client
          .rpc(
            'create_my_liquidity_intent',
            params: <String, dynamic>{
              'p_have_type': haveType.dbValue,
              'p_need_type': needType.dbValue,
              'p_requested_amount_paise': requestedAmountPaise,
              'p_area_label': areaLabel,
              'p_approx_lat': approxLat,
              'p_approx_lng': approxLng,
              'p_discovery_radius_meters': discoveryRadiusMeters,
              'p_available_until': availableUntil.toUtc().toIso8601String(),
              'p_notes': notes,
              'p_status': 'active',
              'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
            },
          )
          .timeout(timeout);
      final intent = LiquidityIntent.fromJson(_coerceJsonMap(raw));
      AppLogger.info(
        'SupabaseIntentRepository',
        'Created liquidity intent (${intent.id}).',
      );
      return intent;
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseIntentRepository',
        'Create intent rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Creating your intent timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseIntentRepository',
        'Unexpected error creating intent',
        err,
      );
      throw const UnexpectedAppException(
        'Could not create liquidity intent right now. Please try again.',
        code: 'create_intent_unexpected',
      );
    }
  }

  @override
  Future<LiquidityIntent> updateIntent({
    required String intentId,
    int? requestedAmountPaise,
    String? areaLabel,
    double? approxLat,
    double? approxLng,
    int? discoveryRadiusMeters,
    DateTime? availableUntil,
    String? notes,
    bool clearNotes = false,
    String? idempotencyKey,
  }) async {
    final client = _requireClient();
    try {
      final raw = await client
          .rpc(
            'update_my_liquidity_intent',
            params: <String, dynamic>{
              'p_intent_id': intentId,
              'p_requested_amount_paise': requestedAmountPaise,
              'p_area_label': areaLabel,
              'p_approx_lat': approxLat,
              'p_approx_lng': approxLng,
              'p_discovery_radius_meters': discoveryRadiusMeters,
              'p_available_until': availableUntil?.toUtc().toIso8601String(),
              'p_notes': notes,
              'p_clear_notes': clearNotes,
              'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
            },
          )
          .timeout(timeout);
      final intent = LiquidityIntent.fromJson(_coerceJsonMap(raw));
      AppLogger.info(
        'SupabaseIntentRepository',
        'Updated liquidity intent (${intent.id}).',
      );
      return intent;
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseIntentRepository',
        'Update intent rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Saving intent changes timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseIntentRepository',
        'Unexpected error updating intent',
        err,
      );
      throw const UnexpectedAppException(
        'Could not update liquidity intent right now.',
        code: 'update_intent_unexpected',
      );
    }
  }

  @override
  Future<LiquidityIntent> setIntentPaused({
    required String intentId,
    required bool pause,
    String? idempotencyKey,
  }) async {
    final client = _requireClient();
    try {
      final raw = await client
          .rpc(
            'pause_my_liquidity_intent',
            params: <String, dynamic>{
              'p_intent_id': intentId,
              'p_pause': pause,
              'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
            },
          )
          .timeout(timeout);
      final intent = LiquidityIntent.fromJson(_coerceJsonMap(raw));
      AppLogger.info(
        'SupabaseIntentRepository',
        '${pause ? "Paused" : "Resumed"} liquidity intent (${intent.id}).',
      );
      return intent;
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseIntentRepository',
        'Pause/resume intent rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Request timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseIntentRepository',
        'Unexpected pause/resume failure',
        err,
      );
      throw const UnexpectedAppException(
        'Could not update intent status right now.',
        code: 'pause_intent_unexpected',
      );
    }
  }

  @override
  Future<LiquidityIntent> cancelIntent({
    required String intentId,
    String? reason,
    String? idempotencyKey,
  }) async {
    final client = _requireClient();
    try {
      final raw = await client
          .rpc(
            'cancel_my_liquidity_intent',
            params: <String, dynamic>{
              'p_intent_id': intentId,
              'p_reason': reason,
              'p_idempotency_key': idempotencyKey ?? _newUuidV4(),
            },
          )
          .timeout(timeout);
      final intent = LiquidityIntent.fromJson(_coerceJsonMap(raw));
      AppLogger.info(
        'SupabaseIntentRepository',
        'Cancelled liquidity intent (${intent.id}).',
      );
      return intent;
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseIntentRepository',
        'Cancel intent rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err);
    } on TimeoutException {
      throw const NetworkException(
        'Cancel request timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseIntentRepository',
        'Unexpected cancel failure',
        err,
      );
      throw const UnexpectedAppException(
        'Could not cancel intent right now.',
        code: 'cancel_intent_unexpected',
      );
    }
  }

  Map<String, dynamic> _coerceJsonMap(Object? raw) {
    if (raw is Map<String, dynamic>) {
      return raw;
    }
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    throw const UnexpectedAppException(
      'Received an invalid response from the server.',
      code: 'invalid_payload',
    );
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
        'Complete your profile before creating liquidity intents.',
        code: 'profile_incomplete',
      );
    }
    if (msg.contains('INVALID_LIQUIDITY_TYPES')) {
      return const ValidationException(
        'Choose opposite liquidity types: Cash for UPI or UPI for Cash.',
        code: 'invalid_liquidity_types',
      );
    }
    if (msg.contains('INVALID_AMOUNT')) {
      return const ValidationException(
        'Enter an amount of at least ₹100.',
        code: 'invalid_amount',
      );
    }
    if (msg.contains('AMOUNT_BELOW_ALLOCATED')) {
      return const ValidationException(
        'Amount cannot be reduced below reserved or completed allocations.',
        code: 'amount_below_allocated',
      );
    }
    if (msg.contains('INVALID_LOCALITY')) {
      return const ValidationException(
        'Enter a valid approximate locality without phone numbers or links.',
        code: 'invalid_locality',
      );
    }
    if (msg.contains('LOCALITY_LOCKED')) {
      return const ValidationException(
        'Locality cannot be changed after liquidity is allocated.',
        code: 'locality_locked',
      );
    }
    if (msg.contains('INVALID_RADIUS')) {
      return const ValidationException(
        'Discovery radius must be between 500 m and 25 km.',
        code: 'invalid_radius',
      );
    }
    if (msg.contains('INVALID_AVAILABILITY_WINDOW')) {
      return const ValidationException(
        'Choose a valid future availability window within 30 days.',
        code: 'invalid_window',
      );
    }
    if (msg.contains('INVALID_NOTES')) {
      return const ValidationException(
        'Notes must be 280 characters or fewer without phone numbers or links.',
        code: 'invalid_notes',
      );
    }
    if (msg.contains('TOO_MANY_ACTIVE_INTENTS')) {
      return const ValidationException(
        'You already have the maximum of 10 active or paused intents.',
        code: 'too_many_intents',
      );
    }
    if (msg.contains('ACTIVE_RESERVATIONS_EXIST')) {
      return const ValidationException(
        'This intent has reserved allocations and cannot be cancelled right now.',
        code: 'active_reservations',
      );
    }
    if (msg.contains('INTENT_IMMUTABLE') ||
        msg.contains('INVALID_STATUS_TRANSITION')) {
      return const ValidationException(
        'This intent cannot transition from its current status.',
        code: 'invalid_transition',
      );
    }
    if (msg.contains('INTENT_EXPIRED')) {
      return const ValidationException(
        'This intent has expired and can no longer be resumed.',
        code: 'intent_expired',
      );
    }
    if (msg.contains('INTENT_NOT_FOUND')) {
      return const ValidationException(
        'The requested liquidity intent could not be found.',
        code: 'intent_not_found',
      );
    }
    if (msg.contains('IDEMPOTENCY_CONFLICT')) {
      return const ValidationException(
        'This request key was already used with different details. Please try again.',
        code: 'idempotency_conflict',
      );
    }
    return UnexpectedAppException(
      'Unable to complete intent action right now. Please try again.',
      code: err.code ?? 'rpc_error',
    );
  }
}

final intentRepositoryProvider = Provider<IntentRepository>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapProvider);
  return SupabaseIntentRepository(bootstrapResult: bootstrap);
});
