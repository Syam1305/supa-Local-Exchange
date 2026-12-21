import 'package:flutter/foundation.dart';

/// Structured debug logger that redacts international E.164 phone numbers,
/// JWTs, authorization headers, API keys, and OTP values from log output.
class AppLogger {
  const AppLogger._();

  static final RegExp _jwtPattern = RegExp(
    r'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+',
  );

  static final RegExp _authHeaderPattern = RegExp(
    r'\b(Authorization\s*:\s*(?:Bearer\s+)?|Bearer\s+)[A-Za-z0-9\-._~+/]{10,}=*',
    caseSensitive: false,
  );

  static final RegExp _prefixedApiKeyPattern = RegExp(
    r'\b(?:sb_secret_|sb_publishable_|AIza)[A-Za-z0-9_\-]{10,}',
  );

  static final RegExp _keyedTokenPattern = RegExp(
    r'''\b(access_token|refresh_token|service_role_key|api_key|apikey|client_secret|password|secret)\s*([:=])\s*["']?([^\s"',;&}]{6,})["']?''',
    caseSensitive: false,
  );

  static final RegExp _keyedOtpPattern = RegExp(
    r'''\b(otp|otp_code|verification_code|sms_code|otp_token|pin_code)\s*([:=])\s*["']?(\d{4,8})["']?''',
    caseSensitive: false,
  );

  static final RegExp _keyedPhonePattern = RegExp(
    r'''\b(phone|phone_e164|phoneNumber|mobile|msisdn|tel)\s*([:=])\s*["']?(\+?\d[\d\s\-().]{6,18}\d)["']?''',
    caseSensitive: false,
  );

  // International E.164 or '+'-prefixed formatted numbers (7 to 15 total digits).
  static final RegExp _internationalPhonePattern = RegExp(
    r'(?<![\w.])\+\d{1,3}(?:[ \t\-.()]{0,3}\d){6,14}(?![\w.])',
  );

  // Unprefixed 10-digit Indian mobile numbers delimited cleanly from timestamps,
  // UUIDs, decimal coordinates, and longer numeric IDs/paise amounts.
  static final RegExp _indianLocalPhonePattern = RegExp(
    r'(?<![\w\-.])[6-9]\d{9}(?![\w\-.])',
  );

  static void info(String tag, String message) {
    if (kDebugMode) {
      debugPrint('[INFO][$tag] ${redact(message)}');
    }
  }

  static void warning(String tag, String message) {
    if (kDebugMode) {
      debugPrint('[WARN][$tag] ${redact(message)}');
    }
  }

  static void error(String tag, String message, [Object? err]) {
    if (kDebugMode) {
      final errText = err == null ? '' : ' | ${redact(err.toString())}';
      debugPrint('[ERROR][$tag] ${redact(message)}$errText');
    }
  }

  /// Redacts international E.164 phone numbers, local mobile numbers, JWTs,
  /// bearer/authorization headers, API keys, refresh tokens, and OTP fields
  /// while preserving ordinary amounts, timestamps, UUIDs, and public IDs.
  static String redact(String raw) {
    return raw
        .replaceAll(_jwtPattern, '[REDACTED_TOKEN]')
        .replaceAllMapped(
          _authHeaderPattern,
          (m) => '${m.group(1)}[REDACTED_TOKEN]',
        )
        .replaceAll(_prefixedApiKeyPattern, '[REDACTED_KEY]')
        .replaceAllMapped(
          _keyedTokenPattern,
          (m) => '${m.group(1)}${m.group(2)}[REDACTED_TOKEN]',
        )
        .replaceAllMapped(
          _keyedOtpPattern,
          (m) => '${m.group(1)}${m.group(2)}[REDACTED_OTP]',
        )
        .replaceAllMapped(
          _keyedPhonePattern,
          (m) => '${m.group(1)}${m.group(2)}[REDACTED_PHONE]',
        )
        .replaceAll(_internationalPhonePattern, '[REDACTED_PHONE]')
        .replaceAll(_indianLocalPhonePattern, '[REDACTED_PHONE]');
  }
}
