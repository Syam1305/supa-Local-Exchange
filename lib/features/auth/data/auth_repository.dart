import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';

/// Outcome of a sign-out request, distinguishing full server revocation from
/// offline local credential cleanup.
enum SignOutResult { serverAndLocal, localOnlyOffline }

/// Abstracts Supabase Phone OTP operations for clean Riverpod testing.
abstract class AuthRepository {
  Session? get currentSession;

  Stream<AuthState> get onAuthStateChange;

  Future<Session?> restoreSession();

  Future<void> requestPhoneOtp({required String phoneE164});

  Future<AuthResponse> verifyPhoneOtp({
    required String phoneE164,
    required String otp,
  });

  Future<SignOutResult> signOut();

  Future<void> signOutLocalOnly();
}

typedef AuthOtpRequester = Future<void> Function(String phoneE164);
typedef AuthOtpVerifier =
    Future<AuthResponse> Function(String phoneE164, String otp);

/// Supabase Auth implementation using the bootstrapped [SupabaseClient].
class SupabaseAuthRepository implements AuthRepository {
  const SupabaseAuthRepository({
    required this.bootstrapResult,
    this.timeout = const Duration(seconds: 15),
    @visibleForTesting this.requestOtpCaller,
    @visibleForTesting this.verifyOtpCaller,
  });

  final SupabaseBootstrapResult bootstrapResult;
  final Duration timeout;
  @visibleForTesting
  final AuthOtpRequester? requestOtpCaller;
  @visibleForTesting
  final AuthOtpVerifier? verifyOtpCaller;

  static final RegExp _safeErrorCodePattern = RegExp(r'^[a-z0-9_.-]{1,48}$');

  SupabaseClient _requireClient() {
    if (!bootstrapResult.isReady || bootstrapResult.client == null) {
      throw _mapBootstrapFailure();
    }
    return bootstrapResult.client!;
  }

  AuthFailureException _mapBootstrapFailure() {
    AppLogger.warning(
      'SupabaseAuthRepository',
      'Auth client unavailable (category: bootstrap_unavailable, bootstrap_status: ${bootstrapResult.status.name}).',
    );
    switch (bootstrapResult.status) {
      case SupabaseBootstrapStatus.unconfigured:
        return const AuthFailureException(
          'Authentication service is not configured. Check environment setup.',
          code: 'supabase_unconfigured',
        );
      case SupabaseBootstrapStatus.configurationError:
        return AuthFailureException(
          bootstrapResult.message,
          code: 'supabase_configuration_error',
        );
      case SupabaseBootstrapStatus.initializationFailed:
        return const AuthFailureException(
          'Authentication service could not be initialized right now. Please try again.',
          code: 'supabase_initialization_failed',
        );
      case SupabaseBootstrapStatus.initialized:
        return const AuthFailureException(
          'Authentication service is not ready. Please try again.',
          code: 'supabase_unconfigured',
        );
    }
  }

  @override
  Session? get currentSession => bootstrapResult.client?.auth.currentSession;

  @override
  Stream<AuthState> get onAuthStateChange {
    final client = bootstrapResult.client;
    if (client == null) {
      return const Stream<AuthState>.empty();
    }
    return client.auth.onAuthStateChange;
  }

  @override
  Future<void> requestPhoneOtp({required String phoneE164}) async {
    final override = requestOtpCaller;
    final client = override == null ? _requireClient() : null;
    try {
      if (override != null) {
        await override(phoneE164).timeout(timeout);
      } else {
        await client!.auth
            .signInWithOtp(phone: phoneE164, shouldCreateUser: true)
            .timeout(timeout);
      }
      AppLogger.info('SupabaseAuthRepository', 'Phone OTP requested.');
    } on AuthRetryableFetchException catch (err) {
      throw _handleAuthException(
        err,
        isVerification: false,
        operation: 'OTP request',
        allowRetryableNetworkMapping: true,
      );
    } on AuthException catch (err) {
      throw _handleAuthException(
        err,
        isVerification: false,
        operation: 'OTP request',
      );
    } on TimeoutException {
      AppLogger.warning(
        'SupabaseAuthRepository',
        'OTP request failed (category: timeout, status: none, code: timeout).',
      );
      throw const AuthFailureException(
        'Request timed out. Check your network connection and try again.',
        code: 'timeout',
      );
    } on SocketException {
      AppLogger.warning(
        'SupabaseAuthRepository',
        'OTP request failed (category: network_error, status: none, code: network_error).',
      );
      throw const AuthFailureException(
        'Unable to reach authentication server. Check your internet connection.',
        code: 'network_error',
      );
    } on IOException catch (err) {
      AppLogger.warning(
        'SupabaseAuthRepository',
        'OTP request failed (category: network_error, type: ${err.runtimeType}).',
      );
      throw const AuthFailureException(
        'Unable to reach authentication server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseAuthRepository',
        'Unexpected OTP request error (category: unexpected, type: ${err.runtimeType}).',
      );
      throw const AuthFailureException(
        'Could not send OTP right now. Please try again.',
        code: 'unexpected',
      );
    }
  }

  @override
  Future<AuthResponse> verifyPhoneOtp({
    required String phoneE164,
    required String otp,
  }) async {
    final override = verifyOtpCaller;
    final client = override == null ? _requireClient() : null;
    try {
      final response = override != null
          ? await override(phoneE164, otp).timeout(timeout)
          : await client!.auth
                .verifyOTP(phone: phoneE164, token: otp, type: OtpType.sms)
                .timeout(timeout);

      if (response.session == null) {
        AppLogger.warning(
          'SupabaseAuthRepository',
          'OTP verification completed without session (category: no_session, status: 200, code: no_session).',
        );
        throw const AuthFailureException(
          'Verification could not establish a session. Please request a new OTP.',
          code: 'no_session',
        );
      }

      AppLogger.info('SupabaseAuthRepository', 'Phone OTP verified.');
      return response;
    } on AuthFailureException {
      rethrow;
    } on AuthRetryableFetchException catch (err) {
      throw _handleAuthException(
        err,
        isVerification: true,
        operation: 'OTP verification',
        allowRetryableNetworkMapping: true,
      );
    } on AuthException catch (err) {
      throw _handleAuthException(
        err,
        isVerification: true,
        operation: 'OTP verification',
      );
    } on TimeoutException {
      AppLogger.warning(
        'SupabaseAuthRepository',
        'OTP verification failed (category: timeout, status: none, code: timeout).',
      );
      throw const AuthFailureException(
        'Verification timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      AppLogger.warning(
        'SupabaseAuthRepository',
        'OTP verification failed (category: network_error, status: none, code: network_error).',
      );
      throw const AuthFailureException(
        'Unable to reach authentication server. Check your internet connection.',
        code: 'network_error',
      );
    } on IOException catch (err) {
      AppLogger.warning(
        'SupabaseAuthRepository',
        'OTP verification failed (category: network_error, type: ${err.runtimeType}).',
      );
      throw const AuthFailureException(
        'Unable to reach authentication server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseAuthRepository',
        'Unexpected OTP verify error (category: unexpected, type: ${err.runtimeType}).',
      );
      throw const AuthFailureException(
        'Could not verify OTP right now. Please try again.',
        code: 'unexpected',
      );
    }
  }

  @override
  Future<Session?> restoreSession() async {
    final client = bootstrapResult.client;
    if (client == null) {
      return null;
    }
    final session = client.auth.currentSession;
    if (session == null) {
      return null;
    }
    if (!session.isExpired) {
      return session;
    }

    try {
      final response = await client.auth.refreshSession().timeout(
        const Duration(seconds: 6),
      );
      final refreshed = response.session;
      if (refreshed != null && !refreshed.isExpired) {
        AppLogger.info(
          'SupabaseAuthRepository',
          'Recovered expired session on startup.',
        );
        return refreshed;
      }
      await signOutLocalOnly();
      return null;
    } on AuthException catch (err) {
      AppLogger.warning(
        'SupabaseAuthRepository',
        'Expired session recovery rejected (category: session_expired, status: ${err.statusCode ?? 'none'}, code: ${_sanitizeErrorCode(err.code)}).',
      );
      await signOutLocalOnly();
      throw AuthFailureException(
        'Your previous session expired. Please sign in again.',
        code: _safeExceptionCode(err),
      );
    } on TimeoutException {
      AppLogger.warning(
        'SupabaseAuthRepository',
        'Session recovery timed out; clearing expired local session.',
      );
      await signOutLocalOnly();
      return null;
    } catch (err) {
      AppLogger.warning(
        'SupabaseAuthRepository',
        'Session recovery failed (type: ${err.runtimeType}); clearing expired local session.',
      );
      await signOutLocalOnly();
      return null;
    }
  }

  @override
  Future<SignOutResult> signOut() async {
    final client = bootstrapResult.client;
    if (client == null) {
      return SignOutResult.localOnlyOffline;
    }
    try {
      await client.auth.signOut(scope: SignOutScope.global).timeout(timeout);
      AppLogger.info(
        'SupabaseAuthRepository',
        'User signed out (server session revoked and local credentials cleared).',
      );
      return SignOutResult.serverAndLocal;
    } on TimeoutException {
      await signOutLocalOnly();
      AppLogger.warning(
        'SupabaseAuthRepository',
        'Sign-out timed out while offline; cleared local session without server revocation.',
      );
      return SignOutResult.localOnlyOffline;
    } on SocketException {
      await signOutLocalOnly();
      AppLogger.warning(
        'SupabaseAuthRepository',
        'Network unavailable during sign-out; cleared local session without server revocation.',
      );
      return SignOutResult.localOnlyOffline;
    } on AuthRetryableFetchException {
      await signOutLocalOnly();
      AppLogger.warning(
        'SupabaseAuthRepository',
        'Auth endpoint unreachable during sign-out; cleared local session without server revocation.',
      );
      return SignOutResult.localOnlyOffline;
    } on AuthException catch (err) {
      await signOutLocalOnly();
      if (_looksLikeNetworkError(err.message)) {
        AppLogger.warning(
          'SupabaseAuthRepository',
          'Offline auth transport error during sign-out; cleared local session without server revocation.',
        );
        return SignOutResult.localOnlyOffline;
      }
      AppLogger.warning(
        'SupabaseAuthRepository',
        'Auth error during remote sign-out (category: sign_out_auth_error, status: ${err.statusCode ?? 'none'}, code: ${_sanitizeErrorCode(err.code)}); local credentials cleared.',
      );
      throw AuthFailureException(
        'Signed out on this device, though the server session could not be verified.',
        code: _safeExceptionCode(err, fallback: 'sign_out_auth_error'),
      );
    } catch (err) {
      await signOutLocalOnly();
      if (err is IOException || _looksLikeNetworkError(err.toString())) {
        AppLogger.warning(
          'SupabaseAuthRepository',
          'Connection failure during sign-out (type: ${err.runtimeType}); cleared local session without server revocation.',
        );
        return SignOutResult.localOnlyOffline;
      }
      AppLogger.error(
        'SupabaseAuthRepository',
        'Remote sign-out failed (category: unexpected, type: ${err.runtimeType}).',
      );
      throw const AuthFailureException(
        'Signed out on this device, though remote sign-out could not be completed.',
        code: 'sign_out_failed',
      );
    }
  }

  @override
  Future<void> signOutLocalOnly() async {
    final client = bootstrapResult.client;
    if (client == null) {
      return;
    }
    try {
      await client.auth
          .signOut(scope: SignOutScope.local)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // GoTrue removes local session state and storage synchronously prior to
      // its HTTP logout call, so offline fallback leaves local state cleared.
    }
  }

  bool _looksLikeNetworkError(String message) {
    final lower = message.toLowerCase();
    return lower.contains('socketexception') ||
        lower.contains('clientexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('network is unreachable') ||
        lower.contains('timed out');
  }

  @visibleForTesting
  AuthFailureException mapAuthException(
    AuthException err, {
    required bool isVerification,
  }) {
    return _classifyAuthException(
      err,
      isVerification: isVerification,
    ).exception;
  }

  AuthFailureException _handleAuthException(
    AuthException err, {
    required bool isVerification,
    required String operation,
    bool allowRetryableNetworkMapping = false,
  }) {
    final classified = _classifyAuthException(
      err,
      isVerification: isVerification,
      allowRetryableNetworkMapping: allowRetryableNetworkMapping,
    );
    AppLogger.warning(
      'SupabaseAuthRepository',
      '$operation rejected (category: ${classified.category}, status: ${err.statusCode ?? 'none'}, code: ${_sanitizeErrorCode(err.code)}).',
    );
    return classified.exception;
  }

  _ClassifiedAuthError _classifyAuthException(
    AuthException err, {
    required bool isVerification,
    bool allowRetryableNetworkMapping = false,
  }) {
    final lower = err.message.toLowerCase();
    final rawCode = _sanitizeErrorCode(err.code);
    final status = (err.statusCode ?? '').trim();

    if (allowRetryableNetworkMapping &&
        (_looksLikeNetworkError(err.message) || status.isEmpty)) {
      return const _ClassifiedAuthError(
        category: 'network_error',
        exception: AuthFailureException(
          'Unable to reach authentication server. Check your internet connection.',
          code: 'network_error',
        ),
      );
    }

    if (lower.contains('rate limit') ||
        lower.contains('too many requests') ||
        lower.contains('only request this after') ||
        status == '429' ||
        rawCode.contains('rate_limit')) {
      return _ClassifiedAuthError(
        category: 'rate_limited',
        exception: AuthFailureException(
          'Too many OTP attempts. Please wait a moment before trying again.',
          code: rawCode == 'none' ? 'rate_limit_exceeded' : rawCode,
        ),
      );
    }

    if (rawCode == 'phone_provider_disabled' ||
        rawCode == 'otp_disabled' ||
        lower.contains('phone provider is disabled') ||
        lower.contains('unsupported phone provider') ||
        lower.contains('phone logins are disabled') ||
        lower.contains('sms provider is not configured') ||
        lower.contains('missing sms provider')) {
      return _ClassifiedAuthError(
        category: 'auth_config_error',
        exception: AuthFailureException(
          'Phone sign-in is not available for this configuration. Check Supabase SMS settings.',
          code: rawCode == 'none' ? 'phone_provider_disabled' : rawCode,
        ),
      );
    }

    if (isVerification) {
      if (rawCode == 'otp_invalid' || rawCode == 'invalid_otp') {
        return _ClassifiedAuthError(
          category: 'invalid_otp',
          exception: AuthFailureException(
            'Invalid OTP code. Please check the digits and try again.',
            code: rawCode,
          ),
        );
      }
      if (rawCode == 'otp_expired' || lower.contains('expired')) {
        return const _ClassifiedAuthError(
          category: 'otp_expired',
          exception: AuthFailureException(
            'This OTP has expired. Please request a new code.',
            code: 'otp_expired',
          ),
        );
      }
      if (lower.contains('invalid') ||
          lower.contains('token') ||
          status == '401' ||
          status == '403') {
        return _ClassifiedAuthError(
          category: 'invalid_otp',
          exception: AuthFailureException(
            'Invalid OTP code. Please check the digits and try again.',
            code: rawCode == 'none' ? 'invalid_otp' : rawCode,
          ),
        );
      }
      return _ClassifiedAuthError(
        category: 'auth_unexpected',
        exception: AuthFailureException(
          'Unable to verify OTP. Please try again.',
          code: _safeExceptionCode(err, fallback: 'unexpected'),
        ),
      );
    }

    if (_isSmsProviderAuthFailure(rawCode: rawCode, lower: lower)) {
      return const _ClassifiedAuthError(
        category: 'sms_provider_auth_failure',
        exception: AuthFailureException(
          'Verification SMS service is unavailable right now due to a provider authentication issue. Please try again later.',
          code: 'sms_provider_auth_failed',
        ),
      );
    }

    if (_isSmsDeliveryFailure(rawCode: rawCode, lower: lower)) {
      return const _ClassifiedAuthError(
        category: 'sms_delivery_failure',
        exception: AuthFailureException(
          'Could not deliver the verification SMS right now. Check your number and try again later.',
          code: 'sms_send_failed',
        ),
      );
    }

    if (_isInvalidPhoneError(rawCode: rawCode, lower: lower)) {
      return const _ClassifiedAuthError(
        category: 'invalid_phone',
        exception: AuthFailureException(
          'Enter a valid mobile number with country code and try again.',
          code: 'invalid_phone',
        ),
      );
    }

    return _ClassifiedAuthError(
      category: 'auth_unexpected',
      exception: AuthFailureException(
        'Unable to send OTP. Please try again.',
        code: _safeExceptionCode(err, fallback: 'unexpected'),
      ),
    );
  }

  bool _isSmsProviderAuthFailure({
    required String rawCode,
    required String lower,
  }) {
    final mentionsSmsGateway =
        rawCode == 'sms_send_failed' ||
        lower.contains('sms') ||
        lower.contains('twilio') ||
        lower.contains('messagebird') ||
        lower.contains('vonage') ||
        lower.contains('textlocal');
    if (!mentionsSmsGateway) return false;
    return lower.contains('authenticate') ||
        lower.contains('authentication error') ||
        lower.contains('invalid credentials') ||
        lower.contains('account sid') ||
        lower.contains('auth token') ||
        lower.contains('api key') ||
        lower.contains('20003') ||
        lower.contains('401') ||
        lower.contains('unauthorized');
  }

  bool _isSmsDeliveryFailure({required String rawCode, required String lower}) {
    if (rawCode == 'sms_send_failed') return true;
    if (lower.contains('error sending confirmation otp') ||
        lower.contains('unable to send sms') ||
        lower.contains('failed to send sms') ||
        lower.contains('messaging service') ||
        lower.contains('geo permission') ||
        lower.contains('unverified') ||
        lower.contains('21211') ||
        lower.contains('21608') ||
        lower.contains('21614')) {
      return true;
    }
    if (lower.contains('sms') &&
        (lower.contains('deliver') ||
            lower.contains('failed') ||
            lower.contains('rejected') ||
            lower.contains('carrier') ||
            lower.contains('dlt'))) {
      return true;
    }
    return false;
  }

  bool _isInvalidPhoneError({required String rawCode, required String lower}) {
    if (rawCode == 'invalid_phone') return true;
    if (rawCode == 'validation_failed' &&
        (lower.contains('phone') || lower.contains('number'))) {
      return true;
    }
    return lower.contains('invalid phone') ||
        lower.contains('not a valid phone number') ||
        lower.contains('unable to validate phone') ||
        lower.contains('phone number format') ||
        lower.contains('e.164');
  }

  String _sanitizeErrorCode(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    if (normalized.isEmpty || !_safeErrorCodePattern.hasMatch(normalized)) {
      return 'none';
    }
    return normalized;
  }

  String _safeExceptionCode(
    AuthException err, {
    String fallback = 'session_expired',
  }) {
    final sanitized = _sanitizeErrorCode(err.code);
    if (sanitized != 'none') return sanitized;
    final status = (err.statusCode ?? '').trim();
    if (status.isNotEmpty && _safeErrorCodePattern.hasMatch(status)) {
      return status;
    }
    return fallback;
  }
}

class _ClassifiedAuthError {
  const _ClassifiedAuthError({required this.category, required this.exception});

  final String category;
  final AuthFailureException exception;
}

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapProvider);
  return SupabaseAuthRepository(bootstrapResult: bootstrap);
});
