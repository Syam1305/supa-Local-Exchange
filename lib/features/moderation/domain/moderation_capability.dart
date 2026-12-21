import 'package:flutter/foundation.dart';

import '../../identity/domain/platform_identity.dart';

/// Server-derived explanation for the caller's moderation access state.
enum ModerationAccessReason {
  authorized,
  mfaRequired,
  notModerator,
  accountInactive,
  notProvisioned,
  denied,
  unknown;

  static ModerationAccessReason fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'authorized':
        return ModerationAccessReason.authorized;
      case 'mfa_required':
        return ModerationAccessReason.mfaRequired;
      case 'not_moderator':
        return ModerationAccessReason.notModerator;
      case 'account_inactive':
        return ModerationAccessReason.accountInactive;
      case 'not_provisioned':
        return ModerationAccessReason.notProvisioned;
      case 'denied':
        return ModerationAccessReason.denied;
      default:
        return ModerationAccessReason.unknown;
    }
  }
}

/// Server-computed moderation capability summary returned by
/// `public.get_my_moderation_capabilities()`.
///
/// This model is advisory UI state only; every privileged backend RPC
/// re-evaluates role, status, and JWT `aal2` on the server.
@immutable
class ModerationCapabilities {
  const ModerationCapabilities({
    required this.isAuthenticated,
    required this.isProvisioned,
    required this.isActive,
    required this.accountStatus,
    required this.role,
    required this.isPrivilegedRole,
    required this.isAdmin,
    required this.aalVerified,
    required this.canAccessModeration,
    required this.canClaimDisputes,
    required this.canResolveDisputes,
    required this.canViewAllAssigned,
    required this.reason,
  });

  const ModerationCapabilities.none({
    this.isAuthenticated = false,
    this.reason = ModerationAccessReason.denied,
  }) : isProvisioned = false,
       isActive = false,
       accountStatus = AccountStatus.unknown,
       role = 'user',
       isPrivilegedRole = false,
       isAdmin = false,
       aalVerified = false,
       canAccessModeration = false,
       canClaimDisputes = false,
       canResolveDisputes = false,
       canViewAllAssigned = false;

  factory ModerationCapabilities.fromJson(Map<String, dynamic> json) {
    final isAuthenticated = json['is_authenticated'] == true;
    final isProvisioned = json['is_provisioned'] == true;
    final isActive = json['is_active'] == true;
    final accountStatus = AccountStatus.fromString(
      json['account_status']?.toString(),
    );
    final rawRole = json['role']?.toString().trim().toLowerCase() ?? 'user';
    final role = (rawRole == 'moderator' || rawRole == 'admin')
        ? rawRole
        : 'user';
    final isPrivilegedRole =
        json['is_privileged_role'] == true &&
        (role == 'moderator' || role == 'admin');
    final aalVerified = json['aal_verified'] == true;
    final reason = ModerationAccessReason.fromString(
      json['reason']?.toString(),
    );

    // Fail closed client-side unless every required backend invariant holds.
    final baseAuthorized =
        isAuthenticated &&
        isProvisioned &&
        isActive &&
        accountStatus == AccountStatus.active &&
        isPrivilegedRole &&
        aalVerified &&
        reason == ModerationAccessReason.authorized;

    final canAccessModeration =
        baseAuthorized && json['can_access_moderation'] == true;
    final canClaimDisputes =
        canAccessModeration && json['can_claim_disputes'] == true;
    final canResolveDisputes =
        canAccessModeration && json['can_resolve_disputes'] == true;
    final isAdmin =
        canAccessModeration && role == 'admin' && json['is_admin'] == true;
    final canViewAllAssigned = isAdmin && json['can_view_all_assigned'] == true;

    return ModerationCapabilities(
      isAuthenticated: isAuthenticated,
      isProvisioned: isProvisioned,
      isActive: isActive,
      accountStatus: accountStatus,
      role: role,
      isPrivilegedRole: isPrivilegedRole,
      isAdmin: isAdmin,
      aalVerified: aalVerified,
      canAccessModeration: canAccessModeration,
      canClaimDisputes: canClaimDisputes,
      canResolveDisputes: canResolveDisputes,
      canViewAllAssigned: canViewAllAssigned,
      reason: reason,
    );
  }

  final bool isAuthenticated;
  final bool isProvisioned;
  final bool isActive;
  final AccountStatus accountStatus;
  final String role;
  final bool isPrivilegedRole;
  final bool isAdmin;
  final bool aalVerified;
  final bool canAccessModeration;
  final bool canClaimDisputes;
  final bool canResolveDisputes;
  final bool canViewAllAssigned;
  final ModerationAccessReason reason;

  bool get requiresMfaStepUp =>
      isAuthenticated &&
      isProvisioned &&
      isActive &&
      isPrivilegedRole &&
      !aalVerified &&
      reason == ModerationAccessReason.mfaRequired;

  bool get isAccountBlocked =>
      isAuthenticated &&
      isPrivilegedRole &&
      (!isActive ||
          accountStatus != AccountStatus.active ||
          reason == ModerationAccessReason.accountInactive);

  /// Only accounts holding a server-verified privileged role may view an entry
  /// point in Settings or view the MFA gate on `/moderation`. Ordinary users
  /// always receive `false`.
  bool get shouldExposeEntryPoint =>
      isAuthenticated &&
      isProvisioned &&
      isActive &&
      isPrivilegedRole &&
      (canAccessModeration || requiresMfaStepUp);

  String get roleLabel {
    switch (role) {
      case 'admin':
        return 'Administrator';
      case 'moderator':
        return 'Moderator';
      default:
        return 'Standard User';
    }
  }
}
