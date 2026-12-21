import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/app/router/route_names.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/auth/presentation/auth_provider.dart';
import 'package:local_exchange/features/discovery/data/discovery_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/identity/presentation/identity_provider.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/moderation/data/moderation_repository.dart';
import 'package:local_exchange/features/moderation/domain/moderation_capability.dart';
import 'package:local_exchange/features/moderation/domain/moderator_dispute_action.dart';
import 'package:local_exchange/features/moderation/domain/moderator_dispute_detail.dart';
import 'package:local_exchange/features/moderation/domain/moderator_dispute_queue.dart';
import 'package:local_exchange/features/moderation/presentation/moderation_provider.dart';
import 'package:local_exchange/features/moderation/presentation/moderation_queue_screen.dart';
import 'package:local_exchange/features/moderation/presentation/moderator_dispute_detail_screen.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../discovery/discovery_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import '../matching/matching_provider_and_flow_test.dart';

class FakeModerationRepository implements ModerationRepository {
  FakeModerationRepository({
    ModerationCapabilities? initialCapabilities,
    this.hasTotpFactor = true,
  }) : capabilities = initialCapabilities ?? _authorizedModeratorCaps();

  static ModerationCapabilities _authorizedModeratorCaps({
    bool isAdmin = false,
  }) {
    return ModerationCapabilities(
      isAuthenticated: true,
      isProvisioned: true,
      isActive: true,
      accountStatus: AccountStatus.active,
      role: isAdmin ? 'admin' : 'moderator',
      isPrivilegedRole: true,
      isAdmin: isAdmin,
      aalVerified: true,
      canAccessModeration: true,
      canClaimDisputes: true,
      canResolveDisputes: true,
      canViewAllAssigned: isAdmin,
      reason: ModerationAccessReason.authorized,
    );
  }

  ModerationCapabilities capabilities;
  bool hasTotpFactor;
  Object? capabilityError;
  Object? queueError;
  Object? detailError;
  Object? claimError;
  Object? resolveError;
  Object? mfaVerifyError;
  int capabilityCallCount = 0;
  int queueCallCount = 0;
  int detailCallCount = 0;
  int claimCallCount = 0;
  int resolveCallCount = 0;
  final List<
    ({
      ModeratorQueueFilter filter,
      int limit,
      DateTime? cursorCreatedAt,
      String? cursorId,
    })
  >
  queueCalls = [];
  final List<String> detailCalls = [];

  ModeratorDisputeQueuePage Function({
    required ModeratorQueueFilter filter,
    required int limit,
    DateTime? cursorCreatedAt,
    String? cursorId,
  })?
  queueHandler;

  ModeratorDisputeDetail Function(String disputeId)? detailHandler;

  Future<ModeratorClaimResult> Function({
    required String disputeId,
    String? idempotencyKey,
  })?
  claimHandler;

  Future<ModeratorResolveResult> Function({
    required String disputeId,
    required ModeratorResolutionOutcome outcome,
    required String resolutionSummary,
    String? idempotencyKey,
  })?
  resolveHandler;

  @override
  Future<ModerationCapabilities> fetchMyCapabilities() async {
    capabilityCallCount++;
    if (capabilityError != null) throw capabilityError!;
    return capabilities;
  }

  @override
  Future<ModeratorDisputeQueuePage> fetchDisputeQueue({
    ModeratorQueueFilter filter = ModeratorQueueFilter.active,
    int limit = 25,
    DateTime? cursorCreatedAt,
    String? cursorId,
  }) async {
    queueCallCount++;
    queueCalls.add((
      filter: filter,
      limit: limit,
      cursorCreatedAt: cursorCreatedAt,
      cursorId: cursorId,
    ));
    if (queueError != null) throw queueError!;
    if (queueHandler != null) {
      return queueHandler!(
        filter: filter,
        limit: limit,
        cursorCreatedAt: cursorCreatedAt,
        cursorId: cursorId,
      );
    }
    return ModeratorDisputeQueuePage(
      items: const [],
      statusFilter: filter,
      limit: limit,
      hasMore: false,
    );
  }

  @override
  Future<ModeratorDisputeDetail> fetchDisputeDetail(String disputeId) async {
    detailCallCount++;
    detailCalls.add(disputeId);
    if (detailError != null) throw detailError!;
    if (detailHandler != null) return detailHandler!(disputeId);
    return _sampleDetail(disputeId: disputeId);
  }

  @override
  Future<ModeratorClaimResult> claimDispute({
    required String disputeId,
    String? idempotencyKey,
  }) async {
    claimCallCount++;
    if (claimError != null) throw claimError!;
    if (claimHandler != null) {
      return claimHandler!(
        disputeId: disputeId,
        idempotencyKey: idempotencyKey,
      );
    }
    return ModeratorClaimResult.fromJson(<String, dynamic>{
      'dispute_id': disputeId,
      'allocation_id': 'alloc-$disputeId',
      'status': 'under_review',
      'assigned_moderator_id': 'pu-1',
      'claimed_at': DateTime.utc(2026, 12, 16, 10, 0).toIso8601String(),
      'reason_code': 'counterparty_no_show',
      'cash_provider_public_id': 'LEX-CSH111',
      'upi_provider_public_id': 'LEX-UPI222',
    });
  }

  @override
  Future<ModeratorResolveResult> resolveDispute({
    required String disputeId,
    required ModeratorResolutionOutcome outcome,
    required String resolutionSummary,
    String? idempotencyKey,
  }) async {
    resolveCallCount++;
    if (resolveError != null) throw resolveError!;
    if (resolveHandler != null) {
      return resolveHandler!(
        disputeId: disputeId,
        outcome: outcome,
        resolutionSummary: resolutionSummary,
        idempotencyKey: idempotencyKey,
      );
    }
    return ModeratorResolveResult.fromJson(<String, dynamic>{
      'dispute_id': disputeId,
      'allocation_id': 'alloc-$disputeId',
      'status': outcome.dbValue,
      'allocation_status': outcome.dbValue,
      'resolved_at': DateTime.utc(2026, 12, 16, 10, 30).toIso8601String(),
      'allocated_amount_paise': 250000,
    });
  }

  @override
  Future<bool> hasVerifiedTotpFactor() async => hasTotpFactor;

  @override
  Future<void> verifyTotpMfaCode(String code) async {
    if (mfaVerifyError != null) throw mfaVerifyError!;
    if (!RegExp(r'^\d{6}$').hasMatch(code.trim())) {
      throw const ValidationException(
        'Enter the 6-digit authenticator verification code.',
        code: 'invalid_mfa_code',
      );
    }
    capabilities = _authorizedModeratorCaps();
  }
}

ModeratorDisputeQueueItem _sampleQueueItem({
  required String disputeId,
  String status = 'under_review',
  bool isAssignedToMe = true,
  DateTime? createdAt,
}) {
  final ts = createdAt ?? DateTime.utc(2026, 12, 11, 10, 0);
  return ModeratorDisputeQueueItem.fromJson(<String, dynamic>{
    'dispute_id': disputeId,
    'allocation_id': 'alloc-$disputeId',
    'status': status,
    'reason_code': 'counterparty_no_show',
    'allocated_amount_paise': 250000,
    'allocation_status': 'disputed',
    'session_status': 'disputed',
    'cash_provider_public_id': 'LEX-CSH111',
    'upi_provider_public_id': 'LEX-UPI222',
    'opened_by_role': 'cash_provider',
    'is_assigned_to_me': isAssignedToMe,
    'claimed_at': isAssignedToMe
        ? ts.add(const Duration(minutes: 5)).toIso8601String()
        : null,
    'resolved_at': null,
    'created_at': ts.toIso8601String(),
    'updated_at': ts.toIso8601String(),
  });
}

ModeratorDisputeDetail _sampleDetail({
  String disputeId = 'disp-m3-1',
  bool includeMessages = true,
  bool includeOptionalSession = true,
}) {
  final t0 = DateTime.utc(2026, 12, 11, 9, 0);
  return ModeratorDisputeDetail.fromJson(<String, dynamic>{
    'dispute': <String, dynamic>{
      'id': disputeId,
      'allocation_id': 'alloc-m3-1',
      'status': 'under_review',
      'reason_code': 'counterparty_no_show',
      'description': 'Waited 25 minutes at metro gate without response.',
      'opened_by_public_id': 'LEX-CSH111',
      'opened_by_role': 'cash_provider',
      'assigned_moderator_id': 'mod-m3-1',
      'claimed_at': t0.add(const Duration(minutes: 20)).toIso8601String(),
      'resolution_summary': null,
      'resolved_at': null,
      'created_at': t0.add(const Duration(minutes: 15)).toIso8601String(),
      'updated_at': t0.add(const Duration(minutes: 20)).toIso8601String(),
    },
    'allocation': <String, dynamic>{
      'id': 'alloc-m3-1',
      'match_request_id': 'mr-m3-1',
      'allocated_amount_paise': 250000,
      'status': 'disputed',
      'reserved_at': t0.toIso8601String(),
      'reservation_expires_at': t0
          .add(const Duration(hours: 6))
          .toIso8601String(),
      'cash_provider_confirmed_at': t0
          .add(const Duration(minutes: 10))
          .toIso8601String(),
      'upi_provider_confirmed_at': null,
      'completed_at': null,
      'cancelled_at': null,
      'cancellation_reason': null,
    },
    'session': includeOptionalSession
        ? <String, dynamic>{
            'id': 'sess-m3-1',
            'status': 'disputed',
            'scheduled_meet_at': t0
                .add(const Duration(hours: 1))
                .toIso8601String(),
            'agreed_location_proposal_id': 'prop-m3-1',
          }
        : null,
    'participants': <String, dynamic>{
      'cash_provider': <String, dynamic>{
        'public_id': 'LEX-CSH111',
        'display_name': 'Cash Peer',
        'preferred_city': 'Bengaluru',
        'reliability_tier': 'established',
        'completed_exchanges_count': 4,
        'cancelled_allocations_count': 0,
        'disputed_allocations_count': 1,
        'area_label': 'Indiranagar, Bengaluru',
      },
      'upi_provider': <String, dynamic>{
        'public_id': 'LEX-UPI222',
        'display_name': 'UPI Peer',
        'preferred_city': 'Bengaluru',
        'reliability_tier': 'new',
        'completed_exchanges_count': 1,
        'cancelled_allocations_count': 0,
        'disputed_allocations_count': 1,
        'area_label': 'Indiranagar, Bengaluru',
      },
    },
    'location_proposals': includeOptionalSession
        ? <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'prop-m3-1',
              'status': 'approved',
              'place_name': 'Indiranagar Metro Gate B',
              'proposed_by_role': 'cash_provider',
              'proposed_meet_at': t0
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
              'is_public_place_attested': true,
              'responded_at': t0
                  .add(const Duration(minutes: 5))
                  .toIso8601String(),
              'created_at': t0
                  .add(const Duration(minutes: 3))
                  .toIso8601String(),
            },
          ]
        : const <Map<String, dynamic>>[],
    'timeline': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'evt-1',
        'event_type': 'allocation.reserved',
        'actor_role': 'cash_provider',
        'payload': <String, dynamic>{},
        'created_at': t0.toIso8601String(),
      },
      <String, dynamic>{
        'id': 'evt-2',
        'event_type': 'exchange.disputed',
        'actor_role': 'cash_provider',
        'payload': <String, dynamic>{},
        'created_at': t0.add(const Duration(minutes: 15)).toIso8601String(),
      },
      <String, dynamic>{
        'id': 'evt-3',
        'event_type': 'dispute.claimed',
        'actor_role': 'moderator',
        'payload': <String, dynamic>{},
        'created_at': t0.add(const Duration(minutes: 20)).toIso8601String(),
      },
    ],
    'conversation': includeOptionalSession
        ? <String, dynamic>{'id': 'conv-m3-1', 'status': 'read_only'}
        : null,
    'messages': includeMessages
        ? <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'msg-1',
              'sender_public_id': 'LEX-CSH111',
              'sender_role': 'cash_provider',
              'body_text': 'First message near gate B.',
              'is_deleted': false,
              'created_at': t0
                  .add(const Duration(minutes: 2))
                  .toIso8601String(),
            },
            <String, dynamic>{
              'id': 'msg-2',
              'sender_public_id': 'LEX-UPI222',
              'sender_role': 'upi_provider',
              'body_text': 'Should not show after delete',
              'is_deleted': true,
              'created_at': t0
                  .add(const Duration(minutes: 4))
                  .toIso8601String(),
            },
          ]
        : const <Map<String, dynamic>>[],
  });
}

(ProviderContainer, FakeAuthRepository, FakeModerationRepository)
_createModerationContainer({
  ModerationCapabilities? initialCapabilities,
  bool hasTotpFactor = true,
  String publicId = 'LEX-MOD999',
}) {
  final authRepo = FakeAuthRepository(
    initialSession: createTestSession(userId: 'auth-mod-m3'),
  );
  final identityRepo = FakeIdentityRepository(
    initialIdentity: FakeIdentityRepository.createDefaultIdentity(
      profileCompleted: true,
      displayName: 'Operator',
      preferredCity: 'Bengaluru',
      publicId: publicId,
    ),
  );
  final modRepo = FakeModerationRepository(
    initialCapabilities: initialCapabilities,
    hasTotpFactor: hasTotpFactor,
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

Future<void> _disposeContainer(
  ProviderContainer container,
  FakeAuthRepository authRepo,
) async {
  container.dispose();
  await authRepo.dispose();
}

void main() {
  group('Stage 4.45 M3 — Capability Model & Repository Contracts', () {
    test(
      'ModerationCapabilities fails closed unless active privileged aal2 authorized',
      () {
        final ordinary = ModerationCapabilities.fromJson(const {
          'is_authenticated': true,
          'is_provisioned': true,
          'is_active': true,
          'account_status': 'active',
          'role': 'user',
          'is_privileged_role': true, // spoofed flag must be rejected by model
          'is_admin': true,
          'aal_verified': true,
          'can_access_moderation': true,
          'reason': 'authorized',
        });
        expect(ordinary.canAccessModeration, isFalse);
        expect(ordinary.isAdmin, isFalse);
        expect(ordinary.shouldExposeEntryPoint, isFalse);

        final mfaNeeded = ModerationCapabilities.fromJson(const {
          'is_authenticated': true,
          'is_provisioned': true,
          'is_active': true,
          'account_status': 'active',
          'role': 'moderator',
          'is_privileged_role': true,
          'is_admin': false,
          'aal_verified': false,
          'can_access_moderation':
              true, // fails closed because aal_verified=false
          'reason': 'mfa_required',
        });
        expect(mfaNeeded.canAccessModeration, isFalse);
        expect(mfaNeeded.requiresMfaStepUp, isTrue);

        final adminAuthorized = ModerationCapabilities.fromJson(const {
          'is_authenticated': true,
          'is_provisioned': true,
          'is_active': true,
          'account_status': 'active',
          'role': 'admin',
          'is_privileged_role': true,
          'is_admin': true,
          'aal_verified': true,
          'can_access_moderation': true,
          'can_claim_disputes': true,
          'can_resolve_disputes': true,
          'can_view_all_assigned': true,
          'reason': 'authorized',
        });
        expect(adminAuthorized.canAccessModeration, isTrue);
        expect(adminAuthorized.isAdmin, isTrue);
        expect(adminAuthorized.canViewAllAssigned, isTrue);
      },
    );

    test(
      'SupabaseModerationRepository sends M2 RPC params and maps errors cleanly',
      () async {
        final capturedCalls = <(String, Map<String, dynamic>?)>[];
        final repo = SupabaseModerationRepository(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.unconfigured,
            message: 'test',
          ),
          rpcCaller: (rpcName, params) async {
            capturedCalls.add((rpcName, params));
            if (rpcName == 'get_moderator_dispute_queue') {
              return {
                'items': [
                  {
                    'dispute_id': 'd-1',
                    'allocation_id': 'a-1',
                    'status': 'open',
                    'reason_code': 'other',
                    'allocated_amount_paise': 100000,
                    'allocation_status': 'disputed',
                    'cash_provider_public_id': 'LEX-C11111',
                    'upi_provider_public_id': 'LEX-U22222',
                    'opened_by_role': 'upi_provider',
                    'is_assigned_to_me': false,
                    'created_at': '2026-12-11T10:00:00Z',
                  },
                ],
                'status_filter': 'open',
                'limit': 10,
                'has_more': false,
              };
            }
            return <String, dynamic>{};
          },
        );

        final cursorTs = DateTime.utc(2026, 12, 11, 9, 0);
        final page = await repo.fetchDisputeQueue(
          filter: ModeratorQueueFilter.open,
          limit: 10,
          cursorCreatedAt: cursorTs,
          cursorId: 'd-0',
        );
        expect(page.items, hasLength(1));
        expect(capturedCalls.single.$1, 'get_moderator_dispute_queue');
        expect(capturedCalls.single.$2, {
          'p_status_filter': 'open',
          'p_limit': 10,
          'p_cursor_created_at': cursorTs.toUtc().toIso8601String(),
          'p_cursor_id': 'd-0',
        });

        expect(
          repo.mapPostgrestError(
            const PostgrestException(
              message: 'MFA_REQUIRED: aal2',
              code: '42501',
            ),
          ),
          isA<AuthFailureException>().having(
            (e) => e.code,
            'code',
            'mfa_required',
          ),
        );
        expect(
          repo.mapPostgrestError(
            const PostgrestException(
              message: 'DISPUTE_ACCESS_DENIED: nope',
              code: '42501',
            ),
          ),
          isA<AuthFailureException>().having(
            (e) => e.code,
            'code',
            'dispute_access_denied',
          ),
        );
        expect(
          repo.mapPostgrestError(
            const PostgrestException(message: 'JWT expired', code: 'PGRST301'),
          ),
          isA<AuthFailureException>().having(
            (e) => e.code,
            'code',
            'session_expired',
          ),
        );

        final netRepo = SupabaseModerationRepository(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.unconfigured,
            message: 'test',
          ),
          rpcCaller: (_, _) async => throw const SocketException('offline'),
        );
        await expectLater(
          netRepo.fetchMyCapabilities(),
          throwsA(isA<NetworkException>()),
        );
      },
    );
  });

  group('Stage 4.45 M3 — Access Control, Router & Navigation', () {
    testWidgets(
      'Ordinary user does not see moderator entry in Settings and /moderation redirects to /home',
      (tester) async {
        final (container, authRepo, _) = _createModerationContainer(
          initialCapabilities: const ModerationCapabilities(
            isAuthenticated: true,
            isProvisioned: true,
            isActive: true,
            accountStatus: AccountStatus.active,
            role: 'user',
            isPrivilegedRole: false,
            isAdmin: false,
            aalVerified: false,
            canAccessModeration: false,
            canClaimDisputes: false,
            canResolveDisputes: false,
            canViewAllAssigned: false,
            reason: ModerationAccessReason.notModerator,
          ),
        );
        addTearDown(() => _disposeContainer(container, authRepo));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const LocalExchangeApp(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        final router = container.read(appRouterProvider);
        router.go(RouteNames.settingsPath);
        await tester.pumpAndSettle();
        expect(find.textContaining('Moderator Workspace'), findsNothing);

        router.go(RouteNames.moderationPath);
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          RouteNames.homePath,
        );

        router.go(RouteNames.moderationQueuePath);
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          RouteNames.homePath,
        );
      },
    );

    test(
      'ModerationRouterListenable forwards profile completion, auth, and capability changes, and detaches on dispose',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(userId: 'auth-router-1'),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: false,
            publicId: 'LEX-RTR111',
          ),
        );
        final modRepo = FakeModerationRepository(
          initialCapabilities: const ModerationCapabilities(
            isAuthenticated: true,
            isProvisioned: true,
            isActive: true,
            accountStatus: AccountStatus.active,
            role: 'user',
            isPrivilegedRole: false,
            isAdmin: false,
            aalVerified: false,
            canAccessModeration: false,
            canClaimDisputes: false,
            canResolveDisputes: false,
            canViewAllAssigned: false,
            reason: ModerationAccessReason.notModerator,
          ),
        );

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            moderationRepositoryProvider.overrideWithValue(modRepo),
          ],
        );
        addTearDown(() => _disposeContainer(container, authRepo));

        final firstListenable = container.read(
          moderationRouterListenableProvider,
        );
        var firstNotifications = 0;
        firstListenable.addListener(() => firstNotifications++);

        for (var i = 0; i < 12; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        firstNotifications = 0;

        // 1. Completing profile (ready/false -> ready/true) without capability
        // change must notify GoRouter via IdentityRouterListenable.
        final saved = await container
            .read(identityProvider.notifier)
            .updateProfile(
              displayName: 'Aarav S',
              preferredCity: 'Bengaluru',
              preferredLanguage: 'en',
              acceptTerms: true,
              acceptPrivacy: true,
            );
        expect(saved, isTrue);
        expect(firstNotifications, 1);

        // 2. Moderation capability changes notify GoRouter cleanly.
        firstNotifications = 0;
        modRepo.capabilities =
            FakeModerationRepository._authorizedModeratorCaps();
        await container.read(moderationCapabilityProvider.notifier).refresh();
        expect(firstNotifications, greaterThanOrEqualTo(1));

        // 3. Invalidating moderationRouterListenableProvider disposes the old
        // instance, detaches it from IdentityRouterListenable, and prevents
        // post-dispose notifications on subsequent auth changes.
        final beforeInvalidate = firstNotifications;
        container.invalidate(moderationRouterListenableProvider);
        final secondListenable = container.read(
          moderationRouterListenableProvider,
        );
        var secondNotifications = 0;
        secondListenable.addListener(() => secondNotifications++);

        await container.read(authProvider.notifier).signOut();
        for (var i = 0; i < 6; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        expect(firstNotifications, beforeInvalidate);
        expect(secondNotifications, greaterThanOrEqualTo(1));
      },
    );

    testWidgets(
      'Incomplete profile remains on Profile Setup, completing profile redirects to Home, and sign-out returns to Welcome',
      (tester) async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(userId: 'auth-onboard-1'),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: false,
            publicId: 'LEX-ONB111',
          ),
        );
        final modRepo = FakeModerationRepository(
          initialCapabilities: const ModerationCapabilities(
            isAuthenticated: true,
            isProvisioned: true,
            isActive: true,
            accountStatus: AccountStatus.active,
            role: 'user',
            isPrivilegedRole: false,
            isAdmin: false,
            aalVerified: false,
            canAccessModeration: false,
            canClaimDisputes: false,
            canResolveDisputes: false,
            canViewAllAssigned: false,
            reason: ModerationAccessReason.notModerator,
          ),
        );
        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            intentRepositoryProvider.overrideWithValue(FakeIntentRepository()),
            discoveryRepositoryProvider.overrideWithValue(
              FakeDiscoveryRepository(),
            ),
            matchingRepositoryProvider.overrideWithValue(
              FakeMatchingRepository(),
            ),
            moderationRepositoryProvider.overrideWithValue(modRepo),
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
          ],
        );
        addTearDown(() => _disposeContainer(container, authRepo));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const LocalExchangeApp(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        final router = container.read(appRouterProvider);
        expect(
          router.routeInformationProvider.value.uri.path,
          RouteNames.profileSetupPath,
        );
        expect(find.text('Complete Your Profile'), findsOneWidget);
        expect(find.text('Home — Authenticated Shell'), findsNothing);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Display Name'),
          'Aarav S',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Preferred City / Town'),
          'Bengaluru',
        );
        final termsCheckbox = find.byType(CheckboxListTile);
        await tester.ensureVisible(termsCheckbox);
        await tester.tap(termsCheckbox);
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Save & Continue'));
        await tester.tap(find.text('Save & Continue'));
        await tester.pumpAndSettle();

        expect(
          router.routeInformationProvider.value.uri.path,
          RouteNames.homePath,
        );
        expect(find.text('Home — Authenticated Shell'), findsOneWidget);

        await container.read(authProvider.notifier).signOut();
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          RouteNames.welcomePath,
        );
      },
    );

    testWidgets(
      'Authorized AAL2 moderator sees entry point and can access Dashboard overview, queue, and access tabs',
      (tester) async {
        final (container, authRepo, modRepo) = _createModerationContainer();
        modRepo.queueHandler =
            ({required filter, required limit, cursorCreatedAt, cursorId}) {
              return ModeratorDisputeQueuePage(
                items: [_sampleQueueItem(disputeId: 'disp-mod-1')],
                statusFilter: filter,
                limit: limit,
                hasMore: false,
              );
            };
        addTearDown(() => _disposeContainer(container, authRepo));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const LocalExchangeApp(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        final router = container.read(appRouterProvider);
        router.go(RouteNames.settingsPath);
        await tester.pumpAndSettle();
        final modTile = find.text('Moderator Workspace');
        expect(modTile, findsOneWidget);
        await tester.ensureVisible(modTile);
        await tester.tap(modTile);
        await tester.pumpAndSettle();

        expect(find.text('Moderator Identity & Status'), findsOneWidget);
        expect(find.textContaining('LEX-MOD999'), findsOneWidget);
        expect(find.textContaining('Loaded disputes: 1'), findsOneWidget);

        await tester.tap(find.text('Queue'));
        await tester.pumpAndSettle();
        expect(find.text('Dispute #disp-mod'), findsOneWidget);
        expect(find.textContaining('LEX-CSH111'), findsWidgets);

        await tester.tap(find.text('Access'));
        await tester.pumpAndSettle();
        expect(find.text('Server-Verified Moderation Scope'), findsOneWidget);
      },
    );

    testWidgets(
      'Moderator requiring AAL2 MFA is blocked from queue/detail and sees MFA verification gate on /moderation',
      (tester) async {
        final (container, authRepo, modRepo) = _createModerationContainer(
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
        addTearDown(() => _disposeContainer(container, authRepo));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const LocalExchangeApp(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        final router = container.read(appRouterProvider);
        router.go(RouteNames.moderationQueuePath);
        await tester.pumpAndSettle();

        // Redirected to /moderation MFA gate; zero queue RPC called.
        expect(
          router.routeInformationProvider.value.uri.path,
          RouteNames.moderationPath,
        );
        expect(find.text('MFA Verification Required (AAL2)'), findsOneWidget);
        expect(modRepo.queueCallCount, 0);

        // Entering valid TOTP code upgrades via repository MFA API and unlocks dashboard.
        await tester.enterText(find.byType(TextField), '654321');
        await tester.tap(find.text('Verify Authenticator Code'));
        await tester.pumpAndSettle();

        expect(find.text('Moderator Identity & Status'), findsOneWidget);
      },
    );

    test(
      'Suspended or revoked moderator loses dashboard access cleanly; failed capability lookup fails closed without retry',
      () async {
        final (container, authRepo, modRepo) = _createModerationContainer();
        final capSub = container.listen(
          moderationCapabilityProvider,
          (_, _) {},
          fireImmediately: true,
        );
        final queueSub = container.listen(
          moderationQueueProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(() {
          capSub.close();
          queueSub.close();
          return _disposeContainer(container, authRepo);
        });
        for (var i = 0; i < 12; i++) {
          await Future<void>.delayed(Duration.zero);
        }

        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isTrue,
        );

        // Suspended moderator immediately loses capability & clears queue/detail.
        modRepo.capabilities = const ModerationCapabilities(
          isAuthenticated: true,
          isProvisioned: true,
          isActive: false,
          accountStatus: AccountStatus.suspended,
          role: 'moderator',
          isPrivilegedRole: true,
          isAdmin: false,
          aalVerified: true,
          canAccessModeration: false,
          canClaimDisputes: false,
          canResolveDisputes: false,
          canViewAllAssigned: false,
          reason: ModerationAccessReason.accountInactive,
        );
        await container.read(moderationCapabilityProvider.notifier).refresh();
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isFalse,
        );
        expect(container.read(moderationQueueProvider).items, isEmpty);

        // Network/server failure fails closed without automatic retry.
        final priorCalls = modRepo.capabilityCallCount;
        modRepo.capabilityError = const AuthFailureException(
          'Session expired',
          code: 'session_expired',
        );
        await container.read(moderationCapabilityProvider.notifier).refresh();
        expect(modRepo.capabilityCallCount, priorCalls + 1);
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isFalse,
        );
        expect(
          container.read(moderationCapabilityProvider).isSessionExpired,
          isTrue,
        );
      },
    );
  });

  group('Stage 4.45 M3 — Queue Keyset Pagination, Filters & Assignment Shift', () {
    testWidgets(
      'Queue supports keyset pagination, deduplication, assignment shifts, filters, refresh, empty and network error states',
      (tester) async {
        final (container, authRepo, modRepo) = _createModerationContainer();
        addTearDown(() => _disposeContainer(container, authRepo));

        final t1 = DateTime.utc(2026, 12, 11, 10, 0);
        final t2 = DateTime.utc(2026, 12, 11, 10, 10);
        final t3 = DateTime.utc(2026, 12, 11, 10, 20);

        modRepo.queueHandler =
            ({required filter, required limit, cursorCreatedAt, cursorId}) {
              if (filter == ModeratorQueueFilter.resolvedCompleted) {
                return ModeratorDisputeQueuePage(
                  items: const [],
                  statusFilter: filter,
                  limit: limit,
                  hasMore: false,
                );
              }
              if (cursorId == null) {
                return ModeratorDisputeQueuePage(
                  items: [_sampleQueueItem(disputeId: 'd-1', createdAt: t1)],
                  statusFilter: filter,
                  limit: limit,
                  hasMore: true,
                  nextCursorCreatedAt: t1,
                  nextCursorId: 'd-1',
                );
              }
              // Page 2 intentionally repeats d-1 (simulating concurrent shift)
              // while omitting an unassigned item claimed by another moderator,
              // leaving d-3 cleanly.
              return ModeratorDisputeQueuePage(
                items: [
                  _sampleQueueItem(disputeId: 'd-1', createdAt: t1),
                  _sampleQueueItem(disputeId: 'd-3', createdAt: t3),
                ],
                statusFilter: filter,
                limit: limit,
                hasMore: false,
              );
            };

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: ModerationQueueScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Dispute #d-1'), findsOneWidget);
        expect(find.text('Load Next Page'), findsOneWidget);

        await tester.tap(find.text('Load Next Page'));
        await tester.pumpAndSettle();

        // Exact cursor forwarded & duplicate d-1 suppressed cleanly.
        expect(modRepo.queueCalls.last.cursorId, 'd-1');
        expect(modRepo.queueCalls.last.cursorCreatedAt, t1);
        expect(
          container.read(moderationQueueProvider).items.map((e) => e.disputeId),
          ['d-1', 'd-3'],
        );
        expect(find.text('Dispute #d-3'), findsOneWidget);
        expect(find.text('Load Next Page'), findsNothing);

        // Switching filter triggers empty state cleanly.
        await tester.tap(find.text('Resolved Completed'));
        await tester.pumpAndSettle();
        expect(find.text('No Disputes in Resolved Completed'), findsOneWidget);

        // Network error renders error state cleanly.
        modRepo.queueError = const NetworkException(
          'Offline',
          code: 'network_error',
        );
        await tester.tap(find.text('Refresh Queue'));
        await tester.pumpAndSettle();
        expect(find.text('Could Not Load Dispute Queue'), findsOneWidget);

        // Access denied revokes queue safely.
        modRepo.queueError = const AuthFailureException(
          'Access revoked',
          code: 'forbidden_moderator_only',
        );
        await tester.tap(find.text('Try Again'));
        await tester.pumpAndSettle();
        expect(find.text('Queue Access Denied'), findsOneWidget);

        // Unused timestamp suppress warning guard
        expect(t2.isAfter(t1), isTrue);
      },
    );
  });

  group('Stage 4.45 M3 — Dispute Detail Screen & Privacy States', () {
    testWidgets(
      'Detail renders timeline, chronological messages, empty messages, missing optional fields, and error states cleanly',
      (tester) async {
        final (container, authRepo, modRepo) = _createModerationContainer();
        addTearDown(() => _disposeContainer(container, authRepo));

        // 1. Authorized detail with messages + missing optional session/conversation handling
        modRepo.detailHandler = (id) {
          if (id == 'disp-empty') {
            return _sampleDetail(
              disputeId: id,
              includeMessages: false,
              includeOptionalSession: false,
            );
          }
          return _sampleDetail(disputeId: id);
        };

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: ModeratorDisputeDetailScreen(disputeId: 'disp-1'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Dispute Summary'), findsOneWidget);
        expect(
          find.text('LEX-CSH111'),
          findsNothing,
        ); // rendered inside labeled rows
        expect(find.textContaining('LEX-CSH111'), findsWidgets);
        expect(find.textContaining('LEX-UPI222'), findsWidgets);

        final detailScrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.textContaining('Indiranagar Metro Gate B'),
          250,
          scrollable: detailScrollable,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Indiranagar Metro Gate B'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Objective Event Timeline'),
          250,
          scrollable: detailScrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('Objective Event Timeline'), findsOneWidget);
        expect(find.textContaining('allocation.reserved'), findsOneWidget);
        expect(find.textContaining('exchange.disputed'), findsOneWidget);
        expect(find.textContaining('dispute.claimed'), findsOneWidget);
        // Verify chronological order of timeline events.
        expect(
          tester.getTopLeft(find.textContaining('allocation.reserved')).dy <
              tester.getTopLeft(find.textContaining('dispute.claimed')).dy,
          isTrue,
        );

        await tester.scrollUntilVisible(
          find.text('First message near gate B.'),
          250,
          scrollable: detailScrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('First message near gate B.'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('[Message deleted by sender]'),
          250,
          scrollable: detailScrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('[Message deleted by sender]'), findsOneWidget);
        expect(find.text('Should not show after delete'), findsNothing);
        // Verify chronological order of messages.
        expect(
          tester.getTopLeft(find.text('First message near gate B.')).dy <
              tester.getTopLeft(find.text('[Message deleted by sender]')).dy,
          isTrue,
        );

        // 2. Empty conversation + null optional session/conversation
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: ModeratorDisputeDetailScreen(disputeId: 'disp-empty'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text(
            'No chat messages recorded for this disputed conversation.',
          ),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            'No chat messages recorded for this disputed conversation.',
          ),
          findsOneWidget,
        );

        // 3. Access denied / assignment changed
        modRepo.detailError = const AuthFailureException(
          'This dispute is unavailable or not assigned to your account.',
          code: 'dispute_access_denied',
        );
        await container
            .read(moderationDetailProvider.notifier)
            .loadDispute('disp-1');
        await tester.pumpAndSettle();
        expect(find.text('Case Access Denied'), findsOneWidget);
        expect(container.read(moderationDetailProvider).detail, isNull);

        // 4. Session expired
        modRepo.detailError = const AuthFailureException(
          'Your session has expired. Please sign in again.',
          code: 'session_expired',
        );
        await container
            .read(moderationDetailProvider.notifier)
            .loadDispute('disp-1');
        await tester.pumpAndSettle();
        expect(find.text('Session Expired'), findsOneWidget);

        // 5. Malformed detail JSON throws FormatException handled cleanly
        expect(
          () => ModeratorDisputeDetail.fromJson(const <String, dynamic>{}),
          throwsFormatException,
        );
      },
    );
  });
}
