/// Validates and normalizes phone numbers (defaulting to India +91) and
/// 6-digit OTP inputs without logging sensitive values.
class PhoneValidator {
  const PhoneValidator._();

  static final RegExp _countryCodeRegex = RegExp(r'^\+\d{1,3}$');
  static final RegExp _indiaNationalRegex = RegExp(r'^[6-9]\d{9}$');
  static final RegExp _genericNationalRegex = RegExp(r'^\d{7,14}$');
  static final RegExp _otpRegex = RegExp(r'^\d{6}$');

  /// Validates [countryCode] and [nationalNumber]. Returns an error message
  /// if invalid, or `null` when valid.
  static String? validate({
    required String countryCode,
    required String nationalNumber,
  }) {
    final normalizedCode = normalizeCountryCode(countryCode);
    if (!_countryCodeRegex.hasMatch(normalizedCode)) {
      return 'Enter a valid country code (for example +91).';
    }

    final digits = nationalNumber.replaceAll(RegExp(r'[\s\-()]'), '').trim();
    if (digits.isEmpty) {
      return 'Enter your mobile number.';
    }

    if (normalizedCode == '+91') {
      if (!_indiaNationalRegex.hasMatch(digits)) {
        return 'Enter a valid 10-digit Indian mobile number.';
      }
      return null;
    }

    if (!_genericNationalRegex.hasMatch(digits)) {
      return 'Enter a valid mobile number (7 to 14 digits).';
    }

    final e164Digits = normalizedCode.substring(1) + digits;
    if (e164Digits.length > 15) {
      return 'Phone number exceeds maximum E.164 length.';
    }
    return null;
  }

  /// Combines [countryCode] and [nationalNumber] into E.164 format, or returns
  /// `null` if invalid.
  static String? toE164({
    required String countryCode,
    required String nationalNumber,
  }) {
    if (validate(countryCode: countryCode, nationalNumber: nationalNumber) !=
        null) {
      return null;
    }
    final normalizedCode = normalizeCountryCode(countryCode);
    final digits = nationalNumber.replaceAll(RegExp(r'[\s\-()]'), '').trim();
    return '$normalizedCode$digits';
  }

  static String normalizeCountryCode(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    return trimmed.startsWith('+') ? trimmed : '+$trimmed';
  }

  /// Validates a 6-digit numeric OTP code.
  static String? validateOtp(String rawOtp) {
    final trimmed = rawOtp.trim();
    if (trimmed.isEmpty) {
      return 'Enter the 6-digit OTP.';
    }
    if (!_otpRegex.hasMatch(trimmed)) {
      return 'OTP must be a 6-digit numeric code.';
    }
    return null;
  }

  /// Formats an E.164 phone number for safe masked display (e.g., `+91 ••••••3210`).
  static String maskPhoneForLogOrHint(String e164Phone) {
    if (e164Phone.length <= 4) {
      return '••••';
    }
    final lastFour = e164Phone.substring(e164Phone.length - 4);
    return '••••••$lastFour';
  }
}
