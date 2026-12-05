import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/identity/domain/profile_validator.dart';

void main() {
  group('ProfileValidator', () {
    test(
      'accepts valid display names, cities, languages, and optional bio',
      () {
        expect(ProfileValidator.validateDisplayName('Aarav S.'), isNull);
        expect(
          ProfileValidator.validateDisplayName('  Meera   Nair  '),
          isNull,
        );
        expect(ProfileValidator.validatePreferredCity('Bengaluru'), isNull);
        expect(ProfileValidator.validateLanguage('en'), isNull);
        expect(ProfileValidator.validateLanguage('hi'), isNull);
        expect(ProfileValidator.validateBio(''), isNull);
        expect(
          ProfileValidator.validateBio('Available evenings near Indiranagar'),
          isNull,
        );
      },
    );

    test('rejects invalid display names and phone/link/handle leakage', () {
      expect(ProfileValidator.validateDisplayName(''), isNotNull);
      expect(ProfileValidator.validateDisplayName('A'), isNotNull);
      expect(ProfileValidator.validateDisplayName('a' * 41), isNotNull);
      expect(
        ProfileValidator.validateDisplayName('Call +91 9876543210'),
        isNotNull,
      );
      expect(
        ProfileValidator.validateDisplayName('Visit https://example.com'),
        isNotNull,
      );
      expect(ProfileValidator.validateDisplayName('Pay aarav@upi'), isNotNull);
    });

    test(
      'rejects invalid cities, unsupported languages, and oversized bio',
      () {
        expect(ProfileValidator.validatePreferredCity('A'), isNotNull);
        expect(
          ProfileValidator.validatePreferredCity('9876543210 city'),
          isNotNull,
        );
        expect(ProfileValidator.validateLanguage('fr'), isNotNull);
        expect(ProfileValidator.validateBio('a' * 201), isNotNull);
        expect(ProfileValidator.validateBio('Ping me @telegram'), isNotNull);
      },
    );
  });

  group('PlatformIdentity.fromJson', () {
    test('parses valid server payload accurately', () {
      final identity = PlatformIdentity.fromJson(<String, dynamic>{
        'platform_user_id': 'user-uuid-1',
        'public_id': 'LEX-7K9M2P',
        'account_status': 'active',
        'display_name': 'Aarav',
        'preferred_city': 'Bengaluru',
        'preferred_language': 'en',
        'bio': 'Weekday evenings',
        'profile_completed': true,
        'basic_verification_status': 'phone_verified',
        'completed_exchanges_count': 3,
        'reliability_tier': 'established',
        'terms_accepted_at': '2026-11-30T10:00:00.000Z',
        'privacy_accepted_at': '2026-11-30T10:00:00.000Z',
      });

      expect(identity.publicId, 'LEX-7K9M2P');
      expect(identity.accountStatus, AccountStatus.active);
      expect(identity.profileCompleted, isTrue);
      expect(
        identity.basicVerificationStatus,
        BasicVerificationStatus.phoneVerified,
      );
      expect(identity.completedExchangesCount, 3);
      expect(identity.reliabilityTier, ReliabilityTier.established);
      expect(identity.hasAcceptedPolicies, isTrue);
    });

    test(
      'throws FormatException when platform_user_id or public_id missing',
      () {
        expect(
          () =>
              PlatformIdentity.fromJson(<String, dynamic>{'display_name': 'X'}),
          throwsFormatException,
        );
      },
    );
  });
}
