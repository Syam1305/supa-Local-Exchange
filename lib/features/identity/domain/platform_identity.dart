import 'package:flutter/foundation.dart';

/// Server-enforced status of the user's platform account.
enum AccountStatus {
  active,
  suspended,
  banned,
  pendingDeletion,
  deleted,
  unknown;

  static AccountStatus fromString(String? value) {
    switch (value?.trim().toLowerCase()) {
      case 'active':
        return AccountStatus.active;
      case 'suspended':
        return AccountStatus.suspended;
      case 'banned':
        return AccountStatus.banned;
      case 'pending_deletion':
        return AccountStatus.pendingDeletion;
      case 'deleted':
        return AccountStatus.deleted;
      default:
        return AccountStatus.unknown;
    }
  }
}

/// Basic non-KYC phone verification tier from `user_profiles`.
enum BasicVerificationStatus {
  unverified,
  phoneVerified,
  unknown;

  static BasicVerificationStatus fromString(String? value) {
    switch (value?.trim().toLowerCase()) {
      case 'phone_verified':
        return BasicVerificationStatus.phoneVerified;
      case 'unverified':
        return BasicVerificationStatus.unverified;
      default:
        return BasicVerificationStatus.unknown;
    }
  }

  String get label {
    switch (this) {
      case BasicVerificationStatus.phoneVerified:
        return 'Phone OTP verified (not KYC or government ID verification)';
      case BasicVerificationStatus.unverified:
        return 'Phone verification pending';
      case BasicVerificationStatus.unknown:
        return 'Verification status unavailable';
    }
  }
}

/// Server-controlled reliability classification.
enum ReliabilityTier {
  newMember,
  established,
  trusted,
  restricted;

  static ReliabilityTier fromString(String? value) {
    switch (value?.trim().toLowerCase()) {
      case 'established':
        return ReliabilityTier.established;
      case 'trusted':
        return ReliabilityTier.trusted;
      case 'restricted':
        return ReliabilityTier.restricted;
      case 'new':
      default:
        return ReliabilityTier.newMember;
    }
  }

  String get label {
    switch (this) {
      case ReliabilityTier.newMember:
        return 'New Member';
      case ReliabilityTier.established:
        return 'Established';
      case ReliabilityTier.trusted:
        return 'Trusted';
      case ReliabilityTier.restricted:
        return 'Restricted';
    }
  }
}

/// Immutable platform identity and safe profile projection returned by
/// `provision_user()` and `update_my_profile()`.
///
/// Never contains phone numbers, auth tokens, or private moderation internals.
@immutable
class PlatformIdentity {
  const PlatformIdentity({
    required this.platformUserId,
    required this.publicId,
    required this.accountStatus,
    required this.displayName,
    required this.preferredCity,
    required this.preferredLanguage,
    required this.profileCompleted,
    required this.basicVerificationStatus,
    required this.completedExchangesCount,
    required this.reliabilityTier,
    this.bio,
    this.termsAcceptedAt,
    this.privacyAcceptedAt,
  });

  factory PlatformIdentity.fromJson(Map<String, dynamic> json) {
    final platformUserId = json['platform_user_id']?.toString().trim() ?? '';
    final publicId = json['public_id']?.toString().trim() ?? '';

    if (platformUserId.isEmpty || publicId.isEmpty) {
      throw const FormatException(
        'Identity payload is missing platform_user_id or public_id.',
      );
    }

    return PlatformIdentity(
      platformUserId: platformUserId,
      publicId: publicId,
      accountStatus: AccountStatus.fromString(
        json['account_status']?.toString(),
      ),
      displayName: json['display_name']?.toString() ?? '',
      preferredCity: json['preferred_city']?.toString() ?? '',
      preferredLanguage:
          (json['preferred_language']?.toString().trim().isNotEmpty ?? false)
          ? json['preferred_language'].toString().trim()
          : 'en',
      bio: json['bio']?.toString(),
      profileCompleted: json['profile_completed'] == true,
      basicVerificationStatus: BasicVerificationStatus.fromString(
        json['basic_verification_status']?.toString(),
      ),
      completedExchangesCount:
          (json['completed_exchanges_count'] as num?)?.toInt() ?? 0,
      reliabilityTier: ReliabilityTier.fromString(
        json['reliability_tier']?.toString(),
      ),
      termsAcceptedAt: _parseOptionalTimestamp(json['terms_accepted_at']),
      privacyAcceptedAt: _parseOptionalTimestamp(json['privacy_accepted_at']),
    );
  }

  static DateTime? _parseOptionalTimestamp(Object? value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    return DateTime.tryParse(value.toString());
  }

  final String platformUserId;
  final String publicId;
  final AccountStatus accountStatus;
  final String displayName;
  final String preferredCity;
  final String preferredLanguage;
  final String? bio;
  final bool profileCompleted;
  final BasicVerificationStatus basicVerificationStatus;
  final int completedExchangesCount;
  final ReliabilityTier reliabilityTier;
  final DateTime? termsAcceptedAt;
  final DateTime? privacyAcceptedAt;

  bool get hasAcceptedPolicies =>
      termsAcceptedAt != null && privacyAcceptedAt != null;

  PlatformIdentity copyWith({
    String? displayName,
    String? preferredCity,
    String? preferredLanguage,
    String? bio,
    bool clearBio = false,
    bool? profileCompleted,
    DateTime? termsAcceptedAt,
    DateTime? privacyAcceptedAt,
  }) {
    return PlatformIdentity(
      platformUserId: platformUserId,
      publicId: publicId,
      accountStatus: accountStatus,
      displayName: displayName ?? this.displayName,
      preferredCity: preferredCity ?? this.preferredCity,
      preferredLanguage: preferredLanguage ?? this.preferredLanguage,
      bio: clearBio ? null : (bio ?? this.bio),
      profileCompleted: profileCompleted ?? this.profileCompleted,
      basicVerificationStatus: basicVerificationStatus,
      completedExchangesCount: completedExchangesCount,
      reliabilityTier: reliabilityTier,
      termsAcceptedAt: termsAcceptedAt ?? this.termsAcceptedAt,
      privacyAcceptedAt: privacyAcceptedAt ?? this.privacyAcceptedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlatformIdentity &&
          runtimeType == other.runtimeType &&
          platformUserId == other.platformUserId &&
          publicId == other.publicId &&
          accountStatus == other.accountStatus &&
          displayName == other.displayName &&
          preferredCity == other.preferredCity &&
          preferredLanguage == other.preferredLanguage &&
          bio == other.bio &&
          profileCompleted == other.profileCompleted &&
          basicVerificationStatus == other.basicVerificationStatus &&
          completedExchangesCount == other.completedExchangesCount &&
          reliabilityTier == other.reliabilityTier &&
          termsAcceptedAt == other.termsAcceptedAt &&
          privacyAcceptedAt == other.privacyAcceptedAt;

  @override
  int get hashCode => Object.hash(
    platformUserId,
    publicId,
    accountStatus,
    displayName,
    preferredCity,
    preferredLanguage,
    bio,
    profileCompleted,
    basicVerificationStatus,
    completedExchangesCount,
    reliabilityTier,
    termsAcceptedAt,
    privacyAcceptedAt,
  );
}
