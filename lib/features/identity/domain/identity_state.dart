import 'package:flutter/foundation.dart';

import 'platform_identity.dart';

/// Provisioning lifecycle for the signed-in user's platform record.
enum IdentityProvisioningStatus { unauthenticated, loading, ready, error }

/// Immutable Riverpod state tracking `platform_users` provisioning and
/// `user_profiles` updates.
@immutable
class IdentityState {
  const IdentityState._({
    required this.status,
    this.identity,
    this.isSavingProfile = false,
    this.isRefreshingProfile = false,
    this.errorMessage,
    this.errorCode,
  });

  const IdentityState.unauthenticated()
    : this._(status: IdentityProvisioningStatus.unauthenticated);

  const IdentityState.loading()
    : this._(status: IdentityProvisioningStatus.loading);

  const IdentityState.ready(
    PlatformIdentity identity, {
    bool isSavingProfile = false,
    bool isRefreshingProfile = false,
    String? errorMessage,
    String? errorCode,
  }) : this._(
         status: IdentityProvisioningStatus.ready,
         identity: identity,
         isSavingProfile: isSavingProfile,
         isRefreshingProfile: isRefreshingProfile,
         errorMessage: errorMessage,
         errorCode: errorCode,
       );

  const IdentityState.error(String message, {String? code})
    : this._(
        status: IdentityProvisioningStatus.error,
        errorMessage: message,
        errorCode: code,
      );

  final IdentityProvisioningStatus status;
  final PlatformIdentity? identity;
  final bool isSavingProfile;
  final bool isRefreshingProfile;
  final String? errorMessage;
  final String? errorCode;

  bool get isReady => status == IdentityProvisioningStatus.ready;

  IdentityState copyWith({
    IdentityProvisioningStatus? status,
    PlatformIdentity? identity,
    bool? isSavingProfile,
    bool? isRefreshingProfile,
    String? errorMessage,
    String? errorCode,
    bool clearError = false,
  }) {
    return IdentityState._(
      status: status ?? this.status,
      identity: identity ?? this.identity,
      isSavingProfile: isSavingProfile ?? this.isSavingProfile,
      isRefreshingProfile: isRefreshingProfile ?? this.isRefreshingProfile,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
    );
  }
}
