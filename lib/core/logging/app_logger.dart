import 'package:flutter/foundation.dart';

/// Structured debug logger that redacts phone numbers and token-like secrets.
class AppLogger {
  const AppLogger._();

  static final RegExp _phonePattern = RegExp(r'(\+?91[\s-]?)?[6-9]\d{9}');
  static final RegExp _jwtPattern = RegExp(
    r'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+',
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

  /// Redacts Indian mobile numbers and JWT tokens from log output.
  static String redact(String raw) {
    return raw
        .replaceAll(_jwtPattern, '[REDACTED_TOKEN]')
        .replaceAll(_phonePattern, '[REDACTED_PHONE]');
  }
}
