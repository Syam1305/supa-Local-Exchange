import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/app/router/route_names.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/auth/presentation/auth_provider.dart';
import 'package:local_exchange/features/discovery/data/discovery_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/moderation/data/moderation_repository.dart';
import 'package:local_exchange/features/moderation/domain/moderation_capability.dart';
import 'package:local_exchange/features/moderation/domain/moderator_dispute_detail.dart';
import 'package:local_exchange/features/moderation/domain/moderator_dispute_queue.dart';
import 'package:local_exchange/features/moderation/presentation/moderation_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../discovery/discovery_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import '../matching/matching_provider_and_flow_test.dart';
import 'moderator_dashboard_test.dart';

Session _jwtSession({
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
      'phone': '+919876543210',
      'app_metadata': <String, dynamic>{'provider': 'phone'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-12-01T00:00:00.000Z',
    },
  })!;
}

ModerationCapabilities _caps({
  required String role,
  required bool aalVerified,
  required bool canAccess,
  required ModerationAccessReason reason,
}) {
  return ModerationCapabilities(
    isAuthenticated: true,
    isProvisioned: true,
    isActive: true,
    accountStatus: AccountStatus.active,
    role: role,
    isPrivilegedRole: role == 'moderator' || role == 'admin',
    isAdmin: role == 'admin' && canAccess,
    aalVerified: aalVerified,
    canAccessModeration: canAccess,
    canClaimDisputes: canAccess,
    canResolveDisputes: canAccess,
    canViewAllAssigned: role == 'admin' && canAccess,
    reason: reason,
  );
}

ModeratorDisputeDetail _assignedDetail(String disputeId) {
  final t0 = DateTime.utc(2026, 12, 16, 9, 0);
  return ModeratorDisputeDetail.fromJson(<String, dynamic>{
    'dispute': <String, dynamic>{
      'id': disputeId,
      'allocation_id': 'alloc-$disputeId',
      'status': 'under_review',
      'reason_code': 'counterparty_no_show',
      'description': 'Assigned M6-D detail verification payload.',
      'opened_by_public_id': 'LEX-CSH111',
      'opened_by_role': 'cash_provider',
      'assigned_moderator_id': 'pu-auth-mod-m6d',
      'claimed_at': t0.toIso8601String(),
      'created_at': t0.toIso8601String(),
      'updated_at': t0.toIso8601String(),
    },
    'allocation': <String, dynamic>{
      'id': 'alloc-$disputeId',
      'match_request_id': 'req-$disputeId',
      'allocated_amount_paise': 200000,
      'status': 'disputed',
      'reserved_at': t0.toIso8601String(),
      'reservation_expires_at': t0
          .add(const Duration(hours: 2))
          .toIso8601String(),
    },
    'participants': <String, dynamic>{
      'cash_provider': <String, dynamic>{'public_id': 'LEX-CSH111'},
      'upi_provider': <String, dynamic>{'public_id': 'LEX-UPI222'},
    },
    'timeline': const <Map<String, dynamic>>[],
    'conversation': <String, dynamic>{
      'id': 'conv-$disputeId',
      'status': 'read_only',
    },
    'messages': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'msg-1',
        'sender_public_id': 'LEX-CSH111',
        'sender_role': 'cash_provider',
        'body_text': 'M6D_CONFIDENTIAL_CHAT_LINE',
        'is_deleted': false,
        'created_at': t0.toIso8601String(),
      },
    ],
    'messages_truncated': false,
    'messages_limit': 200,
    'returned_message_count': 1,
  });
}

(ProviderContainer, FakeAuthRepository, FakeModerationRepository) _buildApp({
  required Session initialSession,
  required ModerationCapabilities initialCapabilities,
}) {
  final authRepo = FakeAuthRepository(initialSession: initialSession);
  final identityRepo = FakeIdentityRepository(
    initialIdentity: FakeIdentityRepository.createDefaultIdentity(
      platformUserId: 'pu-${initialSession.user.id}',
      publicId: 'LEX-MODM6D',
      profileCompleted: true,
      displayName: 'M6D Tester',
      preferredCity: 'Bengaluru',
    ),
  );
  final modRepo = FakeModerationRepository(
    initialCapabilities: initialCapabilities,
    hasTotpFactor: true,
  );
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(authRepo),
      identityRepositoryProvider.overrideWithValue(identityRepo),
      intentRepositoryProvider.overrideWithValue(FakeIntentRepository()),
      discoveryRepositoryProvider.overrideWithValue(FakeDiscoveryRepository()),
      matchingRepositoryProvider.overrideWithValue(FakeMatchingRepository()),
      moderationRepositoryProvider.overrideWithValue(modRepo),
      splashDelayProvider.overrideWithValue(const Duration(milliseconds: 20)),
    ],
  );
  return (container, authRepo, modRepo);
}

void main() {
  group('Stage 4.45 M6-D — Flutter MFA Transition & Router Integration', () {
    testWidgets(
      'Ordinary AAL1 participant cannot access moderator routes and redirects to /home',
      (tester) async {
        final session = _jwtSession(
          userId: 'auth-part-m6d',
          aal: 'aal1',
          suffix: 'part_aal1',
        );
        final (container, authRepo, modRepo) = _buildApp(
          initialSession: session,
          initialCapabilities: _caps(
            role: 'user',
            aalVerified: false,
            canAccess: false,
            reason: ModerationAccessReason.notModerator,
          ),
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const LocalExchangeApp(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        final router = container.read(appRouterProvider);
        for (final target in [
          RouteNames.moderationPath,
          RouteNames.moderationQueuePath,
          RouteNames.moderationDisputeDetailPathFor('disp-denied-1'),
        ]) {
          router.go(target);
          await tester.pumpAndSettle();
          expect(
            router.routeInformationProvider.value.uri.path,
            RouteNames.homePath,
          );
        }
        expect(modRepo.queueCallCount, 0);
        expect(modRepo.detailCallCount, 0);
      },
    );

    testWidgets(
      'mfaChallengeVerified upgrades session to AAL2, refreshes capabilities, unlocks detail, and AAL1 downgrade clears state & redirects',
      (tester) async {
        final aal1Session = _jwtSession(
          userId: 'auth-mod-m6d',
          aal: 'aal1',
          suffix: 'mod_aal1',
        );
        final (container, authRepo, modRepo) = _buildApp(
          initialSession: aal1Session,
          initialCapabilities: _caps(
            role: 'moderator',
            aalVerified: false,
            canAccess: false,
            reason: ModerationAccessReason.mfaRequired,
          ),
        );
        modRepo.queueHandler =
            ({required filter, required limit, cursorCreatedAt, cursorId}) {
              return ModeratorDisputeQueuePage(
                items: [
                  ModeratorDisputeQueueItem.fromJson(<String, dynamic>{
                    'dispute_id': 'disp-m6d-assigned',
                    'allocation_id': 'alloc-m6d',
                    'status': 'under_review',
                    'reason_code': 'counterparty_no_show',
                    'allocated_amount_paise': 200000,
                    'allocation_status': 'disputed',
                    'cash_provider_public_id': 'LEX-CSH111',
                    'upi_provider_public_id': 'LEX-UPI222',
                    'opened_by_role': 'cash_provider',
                    'is_assigned_to_me': true,
                    'claimed_at': DateTime.utc(
                      2026,
                      12,
                      16,
                      9,
                    ).toIso8601String(),
                    'created_at': DateTime.utc(
                      2026,
                      12,
                      16,
                      8,
                    ).toIso8601String(),
                    'updated_at': DateTime.utc(
                      2026,
                      12,
                      16,
                      9,
                    ).toIso8601String(),
                  }),
                ],
                statusFilter: filter,
                limit: limit,
                hasMore: false,
              );
            };
        modRepo.detailHandler = _assignedDetail;
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const LocalExchangeApp(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        final router = container.read(appRouterProvider);

        // AAL1 moderator trying to deep-link to dispute detail is blocked onto /moderation MFA gate
        router.go(
          RouteNames.moderationDisputeDetailPathFor('disp-m6d-assigned'),
        );
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          RouteNames.moderationPath,
        );
        expect(find.text('MFA Verification Required (AAL2)'), findsOneWidget);
        expect(modRepo.detailCallCount, 0);

        // Simulate GoTrue mfaChallengeVerified with upgraded AAL2 session
        modRepo.capabilities = _caps(
          role: 'moderator',
          aalVerified: true,
          canAccess: true,
          reason: ModerationAccessReason.authorized,
        );
        final aal2Session = _jwtSession(
          userId: 'auth-mod-m6d',
          aal: 'aal2',
          suffix: 'mod_aal2',
        );
        authRepo.initialSession = aal2Session;
        authRepo.controller.add(
          AuthState(AuthChangeEvent.mfaChallengeVerified, aal2Session),
        );
        await tester.pumpAndSettle();

        // Auth state carries upgraded session, capability refresh unlocked moderation
        expect(
          container.read(authProvider).session?.accessToken,
          aal2Session.accessToken,
        );
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isTrue,
        );
        expect(find.text('Moderator Identity & Status'), findsOneWidget);

        // Navigating to assigned dispute detail succeeds and shows permitted payload
        router.go(
          RouteNames.moderationDisputeDetailPathFor('disp-m6d-assigned'),
        );
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          RouteNames.moderationDisputeDetailPathFor('disp-m6d-assigned'),
        );
        expect(find.text('Dispute Summary'), findsOneWidget);
        expect(
          container.read(moderationDetailProvider).detail?.dispute.id,
          'disp-m6d-assigned',
        );

        // Session assurance downgrade to AAL1 (tokenRefreshed) clears queue/detail & redirects to /moderation gate
        modRepo.capabilities = _caps(
          role: 'moderator',
          aalVerified: false,
          canAccess: false,
          reason: ModerationAccessReason.mfaRequired,
        );
        final downgradedAal1 = _jwtSession(
          userId: 'auth-mod-m6d',
          aal: 'aal1',
          suffix: 'mod_downgraded',
        );
        authRepo.initialSession = downgradedAal1;
        authRepo.controller.add(
          AuthState(AuthChangeEvent.tokenRefreshed, downgradedAal1),
        );
        await tester.pumpAndSettle();

        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isFalse,
        );
        expect(container.read(moderationDetailProvider).detail, isNull);
        expect(container.read(moderationQueueProvider).items, isEmpty);
        expect(
          router.routeInformationProvider.value.uri.path,
          RouteNames.moderationPath,
        );
        expect(find.text('MFA Verification Required (AAL2)'), findsOneWidget);
      },
    );
  });
}
