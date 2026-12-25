import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';
import '../domain/platform_identity.dart';

/// Abstracts Stage 4 Phase 1 identity provisioning and profile updates for
/// deterministic testing without a live Supabase backend.
abstract class IdentityRepository {
  Future<PlatformIdentity> provisionUser();

  Future<PlatformIdentity> updateMyProfile({
    required String displayName,
    required String preferredCity,
    required String preferredLanguage,
    String? bio,
    required bool acceptTerms,
    required bool acceptPrivacy,
  });
}

/// Supabase RPC implementation of [IdentityRepository].
///
/// Calls `public.provision_user()` and `public.update_my_profile(...)`.
/// Never passes a client-selected user ID for authorization.
class SupabaseIdentityRepository implements IdentityRepository {
  static const Duration defaultTimeout = Duration(seconds: 20);

  const SupabaseIdentityRepository({
    required this.bootstrapResult,
    this.timeout = defaultTimeout,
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
  Future<PlatformIdentity> provisionUser() async {
    final client = _requireClient();
    try {
      final raw = await client.rpc('provision_user').timeout(timeout);
      final map = _coerceJsonMap(raw);
      final identity = PlatformIdentity.fromJson(map);
      AppLogger.info(
        'SupabaseIdentityRepository',
        'Platform identity provisioned (${identity.publicId}).',
      );
      return identity;
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseIdentityRepository',
        'Identity provisioning failed (code: ${err.code}).',
      );
      throw _mapPostgrestError(err, isProvisioning: true);
    } on TimeoutException {
      throw const NetworkException(
        'Account setup timed out. Check your connection and retry.',
        code: 'timeout',
      );
    } on IOException {
      throw const NetworkException(
        'Unable to reach LocalExchange backend. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseIdentityRepository',
        'Unexpected identity provisioning failure',
        err,
      );
      throw const UnexpectedAppException(
        'Could not complete account setup right now. Please try again.',
        code: 'provisioning_unexpected',
      );
    }
  }

  @override
  Future<PlatformIdentity> updateMyProfile({
    required String displayName,
    required String preferredCity,
    required String preferredLanguage,
    String? bio,
    required bool acceptTerms,
    required bool acceptPrivacy,
  }) async {
    final client = _requireClient();
    try {
      final raw = await client
          .rpc(
            'update_my_profile',
            params: <String, dynamic>{
              'p_display_name': displayName,
              'p_preferred_city': preferredCity,
              'p_preferred_language': preferredLanguage,
              'p_bio': bio,
              'p_accept_terms': acceptTerms,
              'p_accept_privacy': acceptPrivacy,
            },
          )
          .timeout(timeout);
      final map = _coerceJsonMap(raw);
      final identity = PlatformIdentity.fromJson(map);
      AppLogger.info(
        'SupabaseIdentityRepository',
        'Profile updated for ${identity.publicId}.',
      );
      return identity;
    } on AppException {
      rethrow;
    } on PostgrestException catch (err) {
      AppLogger.warning(
        'SupabaseIdentityRepository',
        'Profile update rejected (code: ${err.code}).',
      );
      throw _mapPostgrestError(err, isProvisioning: false);
    } on TimeoutException {
      throw const NetworkException(
        'Profile save timed out. Please try again.',
        code: 'timeout',
      );
    } on IOException {
      throw const NetworkException(
        'Unable to reach server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseIdentityRepository',
        'Unexpected profile update failure',
        err,
      );
      throw const UnexpectedAppException(
        'Could not save your profile right now. Please try again.',
        code: 'profile_update_unexpected',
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
      'Received an invalid identity response from the server.',
      code: 'invalid_payload',
    );
  }

  AppException _mapPostgrestError(
    PostgrestException err, {
    required bool isProvisioning,
  }) {
    final msg = err.message;
    if (msg.contains('ACCOUNT_DELETED')) {
      return const AuthFailureException(
        'This LocalExchange account has been deleted and anonymized.',
        code: 'account_deleted',
      );
    }
    if (msg.contains('ACCOUNT_PENDING_DELETION')) {
      return const AuthFailureException(
        'Your account deletion request is pending resolution of active items.',
        code: 'account_pending_deletion',
      );
    }
    if (msg.contains('ACCOUNT_SUSPENDED')) {
      return const AuthFailureException(
        'Your LocalExchange account is currently suspended or inactive.',
        code: 'account_suspended',
      );
    }
    if (msg.contains('UNAUTHORIZED') || msg.contains('NOT_PROVISIONED')) {
      return const AuthFailureException(
        'Your authentication session is no longer valid. Please sign in again.',
        code: 'unauthorized',
      );
    }
    if (msg.contains('INVALID_DISPLAY_NAME')) {
      return const ValidationException(
        'Display name must be 2 to 40 characters without phone numbers, links, or handles.',
        code: 'invalid_display_name',
      );
    }
    if (msg.contains('INVALID_PREFERRED_CITY')) {
      return const ValidationException(
        'City name must be 2 to 80 characters without phone numbers, links, or handles.',
        code: 'invalid_preferred_city',
      );
    }
    if (msg.contains('INVALID_PREFERRED_LANGUAGE')) {
      return const ValidationException(
        'Selected language is not supported.',
        code: 'invalid_preferred_language',
      );
    }
    if (msg.contains('INVALID_BIO')) {
      return const ValidationException(
        'Bio must be 200 characters or fewer without phone numbers, links, or handles.',
        code: 'invalid_bio',
      );
    }
    if (msg.contains('TERMS_ACCEPTANCE_REQUIRED')) {
      return const ValidationException(
        'Please accept the Terms of Use and Privacy Policy to continue.',
        code: 'terms_required',
      );
    }
    if (err.code == '408' ||
        err.code == '502' ||
        err.code == '503' ||
        err.code == '504') {
      return const NetworkException(
        'Unable to reach LocalExchange backend right now. Please try again.',
        code: 'network_transient',
      );
    }
    return UnexpectedAppException(
      isProvisioning
          ? 'Could not set up your LocalExchange identity. Please try again.'
          : 'Could not update your profile. Please verify your inputs and try again.',
      code: err.code ?? 'rpc_error',
    );
  }
}

final identityRepositoryProvider = Provider<IdentityRepository>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapProvider);
  return SupabaseIdentityRepository(bootstrapResult: bootstrap);
});
