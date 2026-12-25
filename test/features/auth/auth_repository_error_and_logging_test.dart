import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const SupabaseBootstrapResult _readyBootstrapStub = SupabaseBootstrapResult(
  status: SupabaseBootstrapStatus.initialized,
  message: 'Supabase initialized.',
);

SupabaseAuthRepository _repoWithStubs({
  SupabaseBootstrapResult bootstrapResult = _readyBootstrapStub,
  Duration timeout = const Duration(seconds: 2),
  AuthOtpRequester? requestOtpCaller,
  AuthOtpVerifier? verifyOtpCaller,
}) {
  return SupabaseAuthRepository(
    bootstrapResult: bootstrapResult,
    timeout: timeout,
    requestOtpCaller: requestOtpCaller,
    verifyOtpCaller: verifyOtpCaller,
  );
}

List<String> _captureDebugLogs() {
  final logs = <String>[];
  final previous = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) {
      logs.add(message);
    }
  };
  addTearDown(() {
    debugPrint = previous;
  });
  return logs;
}

void main() {
  group('ONB-01 & ONB-02 — SupabaseAuthRepository Error Mapping & Safe Logging', () {
    test(
      '1. Maps invalid phone errors cleanly without misclassifying as SMS settings disabled',
      () async {
        final logs = _captureDebugLogs();
        final invalidCases = <AuthException>[
          const AuthException(
            'Unable to validate phone number: invalid format',
            statusCode: '400',
            code: 'invalid_phone',
          ),
          const AuthException(
            'Phone number must follow E.164 format',
            statusCode: '422',
            code: 'validation_failed',
          ),
        ];

        for (final err in invalidCases) {
          final repo = _repoWithStubs(requestOtpCaller: (_) async => throw err);

          await expectLater(
            () => repo.requestPhoneOtp(phoneE164: '+910000000000'),
            throwsA(
              isA<AuthFailureException>()
                  .having((e) => e.code, 'code', 'invalid_phone')
                  .having(
                    (e) => e.message,
                    'message',
                    'Enter a valid mobile number with country code and try again.',
                  )
                  .having(
                    (e) => e.message.contains('Check Supabase SMS settings'),
                    'does not misclassify as disabled config',
                    isFalse,
                  ),
            ),
          );
        }

        expect(
          logs.where((line) => line.contains('category: invalid_phone')).length,
          2,
        );
      },
    );

    test(
      '2. Maps invalid OTP responses to invalid_otp without treating them as expired',
      () async {
        final logs = _captureDebugLogs();
        final invalidOtpCases = <AuthException>[
          const AuthException(
            'Token has expired or is invalid',
            statusCode: '403',
            code: 'otp_invalid',
          ),
          const AuthException('Invalid OTP token provided', statusCode: '401'),
        ];

        for (final err in invalidOtpCases) {
          final repo = _repoWithStubs(
            verifyOtpCaller: (_, _) async => throw err,
          );

          await expectLater(
            () =>
                repo.verifyPhoneOtp(phoneE164: '+919849320413', otp: '000000'),
            throwsA(
              isA<AuthFailureException>()
                  .having(
                    (e) => e.code,
                    'code',
                    anyOf('otp_invalid', 'invalid_otp'),
                  )
                  .having(
                    (e) => e.message,
                    'message',
                    'Invalid OTP code. Please check the digits and try again.',
                  ),
            ),
          );
        }

        expect(
          logs.where((line) => line.contains('category: invalid_otp')).length,
          2,
        );
      },
    );

    test('3. Maps expired OTP responses to otp_expired', () async {
      final logs = _captureDebugLogs();
      final repo = _repoWithStubs(
        verifyOtpCaller: (_, _) async => throw const AuthException(
          'OTP token has expired',
          statusCode: '403',
          code: 'otp_expired',
        ),
      );

      await expectLater(
        () => repo.verifyPhoneOtp(phoneE164: '+919849320413', otp: '123456'),
        throwsA(
          isA<AuthFailureException>()
              .having((e) => e.code, 'code', 'otp_expired')
              .having(
                (e) => e.message,
                'message',
                'This OTP has expired. Please request a new code.',
              ),
        ),
      );

      expect(
        logs.any(
          (line) =>
              line.contains('category: otp_expired') &&
              line.contains('status: 403') &&
              line.contains('code: otp_expired'),
        ),
        isTrue,
      );
    });

    test(
      '4. Distinguishes SMS provider authentication failures from config disabled and delivery errors',
      () async {
        final logs = _captureDebugLogs();
        final repo = _repoWithStubs(
          requestOtpCaller: (_) async => throw const AuthException(
            'Error sending confirmation OTP: Twilio returned 401 Authenticate (20003) invalid credentials for Account SID AC1234567890',
            statusCode: '422',
            code: 'sms_send_failed',
          ),
        );

        await expectLater(
          () => repo.requestPhoneOtp(phoneE164: '+919849320413'),
          throwsA(
            isA<AuthFailureException>()
                .having((e) => e.code, 'code', 'sms_provider_auth_failed')
                .having(
                  (e) => e.message,
                  'message',
                  contains('provider authentication issue'),
                ),
          ),
        );

        expect(
          logs.any(
            (line) =>
                line.contains('category: sms_provider_auth_failure') &&
                line.contains('status: 422') &&
                line.contains('code: sms_send_failed'),
          ),
          isTrue,
        );
      },
    );

    test(
      '5. Distinguishes SMS provider delivery failures (sms_send_failed / carrier / trial blocks)',
      () async {
        final logs = _captureDebugLogs();
        final deliveryErrors = <AuthException>[
          const AuthException(
            'Error sending confirmation otp: Unable to create record: The number +919849320413 is unverified (21608)',
            statusCode: '422',
            code: 'sms_send_failed',
          ),
          const AuthException(
            'Messaging Service contains no phone numbers in sender pool',
            statusCode: '422',
            code: 'sms_send_failed',
          ),
        ];

        for (final err in deliveryErrors) {
          final repo = _repoWithStubs(requestOtpCaller: (_) async => throw err);

          await expectLater(
            () => repo.requestPhoneOtp(phoneE164: '+919849320413'),
            throwsA(
              isA<AuthFailureException>()
                  .having((e) => e.code, 'code', 'sms_send_failed')
                  .having(
                    (e) => e.message,
                    'message',
                    'Could not deliver the verification SMS right now. Check your number and try again later.',
                  ),
            ),
          );
        }

        expect(
          logs
              .where((line) => line.contains('category: sms_delivery_failure'))
              .length,
          2,
        );
      },
    );

    test(
      '6. Maps network timeouts, SocketException, and AuthRetryableFetchException to network/timeout cleanly',
      () async {
        final logs = _captureDebugLogs();

        final timeoutRepo = _repoWithStubs(
          timeout: const Duration(milliseconds: 20),
          requestOtpCaller: (_) async =>
              Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await expectLater(
          () => timeoutRepo.requestPhoneOtp(phoneE164: '+919849320413'),
          throwsA(
            isA<AuthFailureException>()
                .having((e) => e.code, 'code', 'timeout')
                .having((e) => e.message, 'message', contains('timed out')),
          ),
        );

        final socketRepo = _repoWithStubs(
          requestOtpCaller: (_) async =>
              throw const SocketException('Failed host lookup: auth.local'),
        );
        await expectLater(
          () => socketRepo.requestPhoneOtp(phoneE164: '+919849320413'),
          throwsA(
            isA<AuthFailureException>()
                .having((e) => e.code, 'code', 'network_error')
                .having(
                  (e) => e.message,
                  'message',
                  'Unable to reach authentication server. Check your internet connection.',
                ),
          ),
        );

        final retryableRepo = _repoWithStubs(
          verifyOtpCaller: (_, _) async => throw AuthRetryableFetchException(
            message: 'ClientException with SocketException: Connection refused',
          ),
        );
        await expectLater(
          () => retryableRepo.verifyPhoneOtp(
            phoneE164: '+919849320413',
            otp: '123456',
          ),
          throwsA(
            isA<AuthFailureException>()
                .having((e) => e.code, 'code', 'network_error')
                .having(
                  (e) => e.message,
                  'message',
                  'Unable to reach authentication server. Check your internet connection.',
                ),
          ),
        );

        expect(logs.any((l) => l.contains('category: timeout')), isTrue);
        expect(
          logs.where((l) => l.contains('category: network_error')).length,
          2,
        );
      },
    );

    test('7. Maps rate-limit responses cleanly', () async {
      final logs = _captureDebugLogs();
      final repo = _repoWithStubs(
        requestOtpCaller: (_) async => throw const AuthException(
          'For security purposes, you can only request this after 60 seconds.',
          statusCode: '429',
          code: 'over_sms_send_rate_limit',
        ),
      );

      await expectLater(
        () => repo.requestPhoneOtp(phoneE164: '+919849320413'),
        throwsA(
          isA<AuthFailureException>()
              .having((e) => e.code, 'code', 'over_sms_send_rate_limit')
              .having(
                (e) => e.message,
                'message',
                'Too many OTP attempts. Please wait a moment before trying again.',
              ),
        ),
      );

      expect(
        logs.any(
          (l) =>
              l.contains('category: rate_limited') &&
              l.contains('status: 429') &&
              l.contains('code: over_sms_send_rate_limit'),
        ),
        isTrue,
      );
    });

    test(
      '8. Handles unknown auth errors, unexpected runtime errors, provider-disabled config, and distinct bootstrap failures',
      () async {
        final logs = _captureDebugLogs();

        // Provider truly disabled still uses the SMS settings message
        final disabledRepo = _repoWithStubs(
          requestOtpCaller: (_) async => throw const AuthException(
            'Phone logins are disabled',
            statusCode: '400',
            code: 'phone_provider_disabled',
          ),
        );
        await expectLater(
          () => disabledRepo.requestPhoneOtp(phoneE164: '+919849320413'),
          throwsA(
            isA<AuthFailureException>()
                .having((e) => e.code, 'code', 'phone_provider_disabled')
                .having(
                  (e) => e.message,
                  'message',
                  'Phone sign-in is not available for this configuration. Check Supabase SMS settings.',
                ),
          ),
        );

        // Unknown AuthException preserves safe fallback instead of assuming SMS settings
        final unknownAuthRepo = _repoWithStubs(
          requestOtpCaller: (_) async => throw const AuthException(
            'Unexpected gateway state while processing request',
            statusCode: '500',
            code: 'internal_gateway_error',
          ),
        );
        await expectLater(
          () => unknownAuthRepo.requestPhoneOtp(phoneE164: '+919849320413'),
          throwsA(
            isA<AuthFailureException>()
                .having((e) => e.code, 'code', 'internal_gateway_error')
                .having(
                  (e) => e.message,
                  'message',
                  'Unable to send OTP. Please try again.',
                ),
          ),
        );

        // Unexpected non-AuthException runtime error
        final unexpectedRepo = _repoWithStubs(
          requestOtpCaller: (_) async =>
              throw StateError('Unexpected internal exception'),
        );
        await expectLater(
          () => unexpectedRepo.requestPhoneOtp(phoneE164: '+919849320413'),
          throwsA(
            isA<AuthFailureException>()
                .having((e) => e.code, 'code', 'unexpected')
                .having(
                  (e) => e.message,
                  'message',
                  'Could not send OTP right now. Please try again.',
                ),
          ),
        );

        // Distinct bootstrap failure codes when client is unavailable
        final unconfiguredRepo = _repoWithStubs(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.unconfigured,
            message: 'Missing SUPABASE_URL',
          ),
        );
        await expectLater(
          () => unconfiguredRepo.requestPhoneOtp(phoneE164: '+919849320413'),
          throwsA(
            isA<AuthFailureException>().having(
              (e) => e.code,
              'code',
              'supabase_unconfigured',
            ),
          ),
        );

        final configErrorRepo = _repoWithStubs(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.configurationError,
            message: 'Staging builds require HTTPS Supabase URL.',
          ),
        );
        await expectLater(
          () => configErrorRepo.requestPhoneOtp(phoneE164: '+919849320413'),
          throwsA(
            isA<AuthFailureException>()
                .having((e) => e.code, 'code', 'supabase_configuration_error')
                .having(
                  (e) => e.message,
                  'message',
                  'Staging builds require HTTPS Supabase URL.',
                ),
          ),
        );

        final initFailedRepo = _repoWithStubs(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.initializationFailed,
            message: 'Init threw exception',
          ),
        );
        await expectLater(
          () => initFailedRepo.requestPhoneOtp(phoneE164: '+919849320413'),
          throwsA(
            isA<AuthFailureException>().having(
              (e) => e.code,
              'code',
              'supabase_initialization_failed',
            ),
          ),
        );

        expect(
          logs.any((l) => l.contains('category: auth_config_error')),
          isTrue,
        );
        expect(
          logs.any((l) => l.contains('category: auth_unexpected')),
          isTrue,
        );
        expect(
          logs.any((l) => l.contains('category: unexpected, type: StateError')),
          isTrue,
        );
        expect(
          logs.any((l) => l.contains('bootstrap_status: initializationFailed')),
          isTrue,
        );
      },
    );

    test(
      '9. Never exposes phone numbers, OTPs, bearer tokens, account SIDs, or secrets in UI errors or logs',
      () async {
        final logs = _captureDebugLogs();
        const sensitivePhone = '+919849320413';
        const sensitiveLocalDigits = '9849320413';
        const sensitiveOtp = '654321';
        const sensitiveJwt =
            'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c';
        const testAccountSid = 'ACxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx';
        const sensitiveSecret = 'sb_secret_abcdef1234567890secret';

        final authLeakRepo = _repoWithStubs(
          requestOtpCaller: (_) async => throw const AuthException(
            'SMS delivery failed for $sensitivePhone otp=$sensitiveOtp '
            'Account SID=$testAccountSid Bearer $sensitiveJwt key=$sensitiveSecret',
            statusCode: '422',
            code: 'sms_send_failed_+919849320413',
          ),
        );

        late AuthFailureException caughtAuth;
        try {
          await authLeakRepo.requestPhoneOtp(phoneE164: sensitivePhone);
          fail('Expected AuthFailureException');
        } on AuthFailureException catch (err) {
          caughtAuth = err;
        }

        final runtimeLeakRepo = _repoWithStubs(
          verifyOtpCaller: (_, _) async => throw Exception(
            'Raw failure for phone $sensitivePhone otp $sensitiveOtp '
            'Authorization: Bearer $sensitiveJwt $sensitiveSecret',
          ),
        );

        late AuthFailureException caughtRuntime;
        try {
          await runtimeLeakRepo.verifyPhoneOtp(
            phoneE164: sensitivePhone,
            otp: sensitiveOtp,
          );
          fail('Expected AuthFailureException');
        } on AuthFailureException catch (err) {
          caughtRuntime = err;
        }

        final allOutputs = <String>[
          caughtAuth.message,
          caughtAuth.code ?? '',
          caughtRuntime.message,
          caughtRuntime.code ?? '',
          ...logs,
        ];

        for (final secret in const <String>[
          sensitivePhone,
          sensitiveLocalDigits,
          sensitiveOtp,
          sensitiveJwt,
          testAccountSid,
          sensitiveSecret,
        ]) {
          for (final output in allOutputs) {
            expect(
              output.contains(secret),
              isFalse,
              reason: 'Sensitive value leaked in output: $output',
            );
          }
        }
      },
    );

    test(
      '10. Retains safe diagnostic metadata (category, status, sanitized code) in AppLogger output',
      () async {
        final logs = _captureDebugLogs();
        final repo = _repoWithStubs(
          verifyOtpCaller: (_, _) async => throw const AuthException(
            'Token has expired',
            statusCode: '403',
            code: 'otp_expired',
          ),
        );

        await expectLater(
          () => repo.verifyPhoneOtp(phoneE164: '+919849320413', otp: '111222'),
          throwsA(isA<AuthFailureException>()),
        );

        expect(logs, hasLength(1));
        final logLine = logs.single;
        expect(logLine, contains('[WARN][SupabaseAuthRepository]'));
        expect(logLine, contains('OTP verification rejected'));
        expect(logLine, contains('category: otp_expired'));
        expect(logLine, contains('status: 403'));
        expect(logLine, contains('code: otp_expired'));

        // Unsanitized special-character code falls back to 'none'
        logs.clear();

        final weirdCodeRepo = _repoWithStubs(
          requestOtpCaller: (_) async => throw const AuthException(
            'Unable to send sms',
            statusCode: '422',
            code: 'bad code with spaces/tokens!',
          ),
        );
        await expectLater(
          () => weirdCodeRepo.requestPhoneOtp(phoneE164: '+919849320413'),
          throwsA(isA<AuthFailureException>()),
        );
        expect(logs.single, contains('code: none'));
      },
    );
  });
}
