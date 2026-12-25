import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/moderation/data/moderation_repository.dart';
import 'package:local_exchange/features/moderation/domain/moderation_capability.dart';
import 'package:local_exchange/features/moderation/domain/moderation_state.dart';
import 'package:local_exchange/features/moderation/presentation/moderation_provider.dart';
import 'package:local_exchange/features/moderation/presentation/widgets/moderator_mfa_gate_view.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import 'moderator_dashboard_test.dart';

Session _testSession({
  required String userId,
  required String aal,
  required String suffix,
}) {
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  final hdr = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}'));
  final pay = base64Url.encode(
    utf8.encode(
      '{"sub":"$userId","exp":$exp,"role":"authenticated","aal":"$aal","jti":"$suffix"}',
    ),
  );
  return Session.fromJson(<String, dynamic>{
    'access_token': '$hdr.$pay.sig_$suffix',
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'rt_$suffix',
    'user': <String, dynamic>{
      'id': userId,
      'aud': 'authenticated',
      'role': 'authenticated',
      'phone': '+919999999903',
      'app_metadata': <String, dynamic>{'provider': 'phone'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-12-24T00:00:00.000Z',
    },
  })!;
}

void main() {
  group('Stage 4 Phase 4.1 — Moderator Onboarding & MFA Hardening', () {
    test(
      'ModerationCapabilities.fromJson tolerates Phase 4.1 additive fields and fails closed on empty payloads',
      () {
        final withAdditive = ModerationCapabilities.fromJson(<String, dynamic>{
          'is_authenticated': true,
          'is_provisioned': true,
          'is_active': true,
          'account_status': 'active',
          'role': 'moderator',
          'is_privileged_role': true,
          'is_admin': false,
          'aal_verified': false,
          'has_verified_staff_email': true,
          'has_verified_totp': false,
          'can_access_moderation': false,
          'can_claim_disputes': false,
          'can_resolve_disputes': false,
          'can_view_all_assigned': false,
          'reason': 'mfa_required',
        });

        expect(withAdditive.isPrivilegedRole, isTrue);
        expect(withAdditive.canAccessModeration, isFalse);
        expect(withAdditive.reason, ModerationAccessReason.mfaRequired);

        final malformed = ModerationCapabilities.fromJson(const {});
        expect(malformed.canAccessModeration, isFalse);
        expect(malformed.reason, ModerationAccessReason.unknown);
      },
    );

    testWidgets(
      'ModeratorMfaGateView hides OTP field when no verified TOTP factor is enrolled',
      (tester) async {
        const capState = ModerationCapabilityState.ready(
          ModerationCapabilities(
            isAuthenticated: true,
            isProvisioned: true,
            isActive: true,
            accountStatus: AccountStatus.active,
            role: 'moderator',
            isPrivilegedRole: true,
            isAdmin: false,
            aalVerified: false,
            canAccessModeration: false,
            canClaimDisputes: false,
            canResolveDisputes: false,
            canViewAllAssigned: false,
            reason: ModerationAccessReason.mfaRequired,
          ),
          mfaHasEnrolledTotp: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ModeratorMfaGateView(
                capabilityState: capState,
                onVerifyCode: (_) async => false,
                onRefresh: () {},
                onExitToHome: () {},
              ),
            ),
          ),
        );

        expect(find.text('MFA Verification Required (AAL2)'), findsOneWidget);
        expect(
          find.textContaining('No verified TOTP authenticator is enrolled'),
          findsOneWidget,
        );
        expect(find.text('Verify Authenticator Code'), findsNothing);
      },
    );

    test(
      'ModerationCapabilityNotifier handles invalid TOTP verification, revocation, and expired session safely',
      () async {
        final aal1 = _testSession(
          userId: 'auth-mod-p41',
          aal: 'aal1',
          suffix: 'p41_aal1',
        );
        final authRepo = FakeAuthRepository(initialSession: aal1);
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            platformUserId: 'pu-mod-p41',
            publicId: 'LEX-P42STF',
            profileCompleted: true,
            displayName: 'Staff Moderator',
            preferredCity: 'Bengaluru',
          ),
        );
        final modRepo = FakeModerationRepository(
          hasTotpFactor: true,
          initialCapabilities: const ModerationCapabilities(
            isAuthenticated: true,
            isProvisioned: true,
            isActive: true,
            accountStatus: AccountStatus.active,
            role: 'moderator',
            isPrivilegedRole: true,
            isAdmin: false,
            aalVerified: false,
            canAccessModeration: false,
            canClaimDisputes: false,
            canResolveDisputes: false,
            canViewAllAssigned: false,
            reason: ModerationAccessReason.mfaRequired,
          ),
        );
        modRepo.mfaVerifyError = const AuthFailureException(
          'Invalid authenticator verification code.',
          code: 'mfa_verification_failed',
        );

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            moderationRepositoryProvider.overrideWithValue(modRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        // Keep providers active so async auth + identity + capability microtasks settle
        final sub = container.listen(moderationCapabilityProvider, (_, _) {});
        addTearDown(sub.close);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          container.read(moderationCapabilityProvider).requiresMfaStepUp,
          isTrue,
        );

        // Wrong TOTP fails closed with non-sensitive error message and stays at MFA gate
        final invalidOk = await container
            .read(moderationCapabilityProvider.notifier)
            .verifyTotpCode('000000');
        expect(invalidOk, isFalse);
        expect(
          container.read(moderationCapabilityProvider).errorMessage,
          'Invalid authenticator verification code.',
        );
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isFalse,
        );

        // Revocation (forbidden_moderator_only) immediately clears access synchronously
        container
            .read(moderationCapabilityProvider.notifier)
            .invalidateOnAuthorizationFailure(
              errorCode: 'forbidden_moderator_only',
              errorMessage:
                  'Only active moderators or admins may access queue.',
            );
        expect(
          container.read(moderationCapabilityProvider).status,
          ModerationCapabilityStatus.error,
        );
        expect(
          container.read(moderationCapabilityProvider).errorCode,
          'forbidden_moderator_only',
        );
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isFalse,
        );

        // Refreshing after revocation shows not_moderator
        modRepo.capabilities = const ModerationCapabilities(
          isAuthenticated: true,
          isProvisioned: true,
          isActive: true,
          accountStatus: AccountStatus.active,
          role: 'user',
          isPrivilegedRole: false,
          isAdmin: false,
          aalVerified: true,
          canAccessModeration: false,
          canClaimDisputes: false,
          canResolveDisputes: false,
          canViewAllAssigned: false,
          reason: ModerationAccessReason.notModerator,
        );
        await container.read(moderationCapabilityProvider.notifier).refresh();
        expect(
          container.read(moderationCapabilityProvider).capabilities.reason,
          ModerationAccessReason.notModerator,
        );
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isFalse,
        );

        // Expired session lookup fails closed cleanly with session_expired
        modRepo.capabilityError = const AuthFailureException(
          'Session expired. Sign in again.',
          code: 'session_expired',
        );
        await container.read(moderationCapabilityProvider.notifier).refresh();
        expect(
          container.read(moderationCapabilityProvider).status,
          ModerationCapabilityStatus.error,
        );
        expect(
          container.read(moderationCapabilityProvider).errorCode,
          'session_expired',
        );
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isFalse,
        );
      },
    );
  });
}
