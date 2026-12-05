import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../services/supabase_bootstrap.dart';

/// Abstracts Supabase Phone OTP operations for clean Riverpod testing.
abstract class AuthRepository {
  Session? get currentSession;

  Stream<AuthState> get onAuthStateChange;

  Future<void> requestPhoneOtp({required String phoneE164});

  Future<AuthResponse> verifyPhoneOtp({
    required String phoneE164,
    required String otp,
  });

  Future<void> signOut();
}

/// Supabase Auth implementation using the bootstrapped [SupabaseClient].
class SupabaseAuthRepository implements AuthRepository {
  const SupabaseAuthRepository({
    required this.bootstrapResult,
    this.timeout = const Duration(seconds: 15),
  });

  final SupabaseBootstrapResult bootstrapResult;
  final Duration timeout;

  SupabaseClient _requireClient() {
    if (!bootstrapResult.isReady || bootstrapResult.client == null) {
      throw const AuthFailureException(
        'Authentication service is not configured. Check environment setup.',
        code: 'supabase_unconfigured',
      );
    }
    return bootstrapResult.client!;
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
    final client = _requireClient();
    try {
      await client.auth
          .signInWithOtp(phone: phoneE164, shouldCreateUser: true)
          .timeout(timeout);
      AppLogger.info('SupabaseAuthRepository', 'Phone OTP requested.');
    } on AuthException catch (err) {
      AppLogger.warning(
        'SupabaseAuthRepository',
        'OTP request rejected (status: ${err.statusCode}).',
      );
      throw AuthFailureException(
        _mapAuthErrorMessage(err, isVerification: false),
        code: err.code ?? err.statusCode,
      );
    } on TimeoutException {
      throw const AuthFailureException(
        'Request timed out. Check your network connection and try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const AuthFailureException(
        'Unable to reach authentication server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseAuthRepository',
        'Unexpected OTP request error',
        err,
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
    final client = _requireClient();
    try {
      final response = await client.auth
          .verifyOTP(phone: phoneE164, token: otp, type: OtpType.sms)
          .timeout(timeout);

      if (response.session == null) {
        throw const AuthFailureException(
          'Verification could not establish a session. Please request a new OTP.',
          code: 'no_session',
        );
      }

      AppLogger.info('SupabaseAuthRepository', 'Phone OTP verified.');
      return response;
    } on AuthFailureException {
      rethrow;
    } on AuthException catch (err) {
      AppLogger.warning(
        'SupabaseAuthRepository',
        'OTP verification rejected (status: ${err.statusCode}).',
      );
      throw AuthFailureException(
        _mapAuthErrorMessage(err, isVerification: true),
        code: err.code ?? err.statusCode,
      );
    } on TimeoutException {
      throw const AuthFailureException(
        'Verification timed out. Please try again.',
        code: 'timeout',
      );
    } on SocketException {
      throw const AuthFailureException(
        'Unable to reach authentication server. Check your internet connection.',
        code: 'network_error',
      );
    } catch (err) {
      AppLogger.error(
        'SupabaseAuthRepository',
        'Unexpected OTP verify error',
        err,
      );
      throw const AuthFailureException(
        'Could not verify OTP right now. Please try again.',
        code: 'unexpected',
      );
    }
  }

  @override
  Future<void> signOut() async {
    final client = bootstrapResult.client;
    if (client == null) {
      return;
    }
    try {
      await client.auth.signOut().timeout(timeout);
      AppLogger.info('SupabaseAuthRepository', 'User signed out.');
    } on TimeoutException {
      throw const AuthFailureException(
        'Sign-out timed out. Please try again.',
        code: 'timeout',
      );
    } catch (err) {
      AppLogger.error('SupabaseAuthRepository', 'Sign-out failed', err);
      throw const AuthFailureException(
        'Could not complete sign-out. Please try again.',
        code: 'sign_out_failed',
      );
    }
  }

  String _mapAuthErrorMessage(
    AuthException err, {
    required bool isVerification,
  }) {
    final lower = err.message.toLowerCase();
    final code = (err.code ?? '').toLowerCase();

    if (lower.contains('rate limit') ||
        err.statusCode == '429' ||
        code.contains('rate_limit')) {
      return 'Too many OTP attempts. Please wait a moment before trying again.';
    }
    if (isVerification &&
        (lower.contains('expired') || code.contains('otp_expired'))) {
      return 'This OTP has expired. Please request a new code.';
    }
    if (isVerification &&
        (lower.contains('invalid') ||
            lower.contains('token') ||
            err.statusCode == '401' ||
            err.statusCode == '403')) {
      return 'Invalid OTP code. Please check the digits and try again.';
    }
    if (!isVerification &&
        (lower.contains('sms') ||
            lower.contains('provider') ||
            lower.contains('phone'))) {
      return 'Phone sign-in is not available for this configuration. Check Supabase SMS settings.';
    }
    return isVerification
        ? 'Unable to verify OTP. Please try again.'
        : 'Unable to send OTP. Please try again.';
  }
}

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapProvider);
  return SupabaseAuthRepository(bootstrapResult: bootstrap);
});
