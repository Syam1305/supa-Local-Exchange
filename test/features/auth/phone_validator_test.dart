import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/features/auth/domain/phone_validator.dart';

void main() {
  group('PhoneValidator', () {
    test('accepts valid Indian mobile numbers and normalizes to E.164', () {
      expect(
        PhoneValidator.validate(
          countryCode: '+91',
          nationalNumber: '9876543210',
        ),
        isNull,
      );
      expect(
        PhoneValidator.toE164(countryCode: '91', nationalNumber: '98765 43210'),
        '+919876543210',
      );
    });

    test('rejects invalid country codes and invalid Indian numbers', () {
      expect(
        PhoneValidator.validate(countryCode: '', nationalNumber: '9876543210'),
        isNotNull,
      );
      expect(
        PhoneValidator.validate(
          countryCode: '+91',
          nationalNumber: '1234567890',
        ),
        isNotNull,
      );
      expect(
        PhoneValidator.validate(countryCode: '+91', nationalNumber: '98765'),
        isNotNull,
      );
    });

    test('supports valid international E.164 numbers within 15 digits', () {
      expect(
        PhoneValidator.toE164(countryCode: '+1', nationalNumber: '4155552671'),
        '+14155552671',
      );
      expect(
        PhoneValidator.validate(
          countryCode: '+123',
          nationalNumber: '1234567890123',
        ),
        isNotNull,
      );
    });

    test('validates 6-digit numeric OTP and masks phone hints', () {
      expect(PhoneValidator.validateOtp('123456'), isNull);
      expect(PhoneValidator.validateOtp(''), isNotNull);
      expect(PhoneValidator.validateOtp('12345'), isNotNull);
      expect(PhoneValidator.validateOtp('12ab56'), isNotNull);
      expect(
        PhoneValidator.maskPhoneForLogOrHint('+919876543210'),
        '••••••3210',
      );
    });
  });
}
