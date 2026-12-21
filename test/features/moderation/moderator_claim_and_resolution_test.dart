import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/matching/domain/exchange_dispute.dart';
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
import '../identity/identity_provider_and_flow_test.dart';

class _StatefulFakeModerationRepo implements ModerationRepository {
  _StatefulFakeModerationRepo({ModerationCapabilities? initialCapabilities})
    : capabilities = initialCapabilities ?? _modCaps();

  static ModerationCapabilities _modCaps({bool isAdmin = false}) {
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
  bool hasTotpFactor = true;

  final List<String> capturedClaimKeys = <String>[];
  final List<
    ({
      String disputeId,
      ModeratorResolutionOutcome outcome,
      String summary,
      String? key,
    })
  >
  capturedResolveCalls = [];

  int queueCallCount = 0;
  int detailCallCount = 0;
  int claimCallCount = 0;
  int resolveCallCount = 0;

  Future<ModeratorDisputeQueuePage> Function({
    required ModeratorQueueFilter filter,
    required int limit,
    DateTime? cursorCreatedAt,
    String? cursorId,
  })?
  queueHandler;

  Future<ModeratorDisputeDetail> Function(String disputeId)? detailHandler;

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
  Future<ModerationCapabilities> fetchMyCapabilities() async => capabilities;

  @override
  Future<ModeratorDisputeQueuePage> fetchDisputeQueue({
    ModeratorQueueFilter filter = ModeratorQueueFilter.active,
    int limit = 25,
    DateTime? cursorCreatedAt,
    String? cursorId,
  }) async {
    queueCallCount++;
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
    if (detailHandler != null) return detailHandler!(disputeId);
    throw const AuthFailureException(
      'This dispute is unavailable or not assigned to your account.',
      code: 'dispute_access_denied',
    );
  }

  @override
  Future<ModeratorClaimResult> claimDispute({
    required String disputeId,
    String? idempotencyKey,
  }) async {
    claimCallCount++;
    if (idempotencyKey != null) capturedClaimKeys.add(idempotencyKey);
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
      'assigned_moderator_id': 'pu-mod-1',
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
    capturedResolveCalls.add((
      disputeId: disputeId,
      outcome: outcome,
      summary: resolutionSummary,
      key: idempotencyKey,
    ));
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
      'resolved_at': DateTime.utc(2026, 12, 16, 11, 0).toIso8601String(),
      'allocated_amount_paise': 250000,
    });
  }

  @override
  Future<bool> hasVerifiedTotpFactor() async => hasTotpFactor;

  @override
  Future<void> verifyTotpMfaCode(String code) async {
    capabilities = _modCaps();
  }
}

ModeratorDisputeQueueItem _queueItem({
  required String disputeId,
  required String status,
  required bool isAssignedToMe,
  DateTime? claimedAt,
}) {
  final ts = DateTime.utc(2026, 12, 16, 9, 0);
  return ModeratorDisputeQueueItem.fromJson(<String, dynamic>{
    'dispute_id': disputeId,
    'allocation_id': 'alloc-$disputeId',
    'status': status,
    'reason_code': 'counterparty_no_show',
    'allocated_amount_paise': 250000,
    'allocation_status': status.startsWith('resolved') ? status : 'disputed',
    'session_status': 'disputed',
    'cash_provider_public_id': 'LEX-CSH111',
    'upi_provider_public_id': 'LEX-UPI222',
    'opened_by_role': 'cash_provider',
    'is_assigned_to_me': isAssignedToMe,
    'claimed_at': claimedAt?.toIso8601String(),
    'created_at': ts.toIso8601String(),
    'updated_at': ts.toIso8601String(),
  });
}

ModeratorDisputeDetail _detailPayload({
  required String disputeId,
  String status = 'under_review',
  String? assignedModeratorId = 'pu-mod-1',
  String cashPublicId = 'LEX-CSH111',
  String upiPublicId = 'LEX-UPI222',
  String openedByPublicId = 'LEX-CSH111',
  String? resolutionSummary,
  DateTime? resolvedAt,
}) {
  final ts = DateTime.utc(2026, 12, 16, 9, 0);
  return ModeratorDisputeDetail.fromJson(<String, dynamic>{
    'dispute': <String, dynamic>{
      'id': disputeId,
      'allocation_id': 'alloc-$disputeId',
      'status': status,
      'reason_code': 'counterparty_no_show',
      'description': 'Peer did not arrive within the scheduled window.',
      'opened_by_public_id': openedByPublicId,
      'opened_by_role': 'cash_provider',
      'assigned_moderator_id': assignedModeratorId,
      'claimed_at': assignedModeratorId == null
          ? null
          : ts.add(const Duration(minutes: 10)).toIso8601String(),
      'resolution_summary': resolutionSummary,
      'resolved_at': resolvedAt?.toIso8601String(),
      'created_at': ts.toIso8601String(),
      'updated_at': ts.toIso8601String(),
    },
    'allocation': <String, dynamic>{
      'id': 'alloc-$disputeId',
      'match_request_id': 'req-$disputeId',
      'allocated_amount_paise': 250000,
      'status': status.startsWith('resolved') ? status : 'disputed',
      'reserved_at': ts.toIso8601String(),
      'reservation_expires_at': ts
          .add(const Duration(hours: 2))
          .toIso8601String(),
    },
    'session': <String, dynamic>{
      'id': 'sess-$disputeId',
      'status': 'disputed',
      'scheduled_meet_at': ts.add(const Duration(hours: 1)).toIso8601String(),
      'agreed_location_proposal_id': 'prop-$disputeId',
    },
    'participants': <String, dynamic>{
      'cash_provider': <String, dynamic>{
        'public_id': cashPublicId,
        'display_name': 'Cash Peer',
        'preferred_city': 'Bengaluru',
        'reliability_tier': 'established',
        'completed_exchanges_count': 4,
        'cancelled_allocations_count': 0,
        'disputed_allocations_count': 1,
        'area_label': 'Indiranagar',
      },
      'upi_provider': <String, dynamic>{
        'public_id': upiPublicId,
        'display_name': 'UPI Peer',
        'preferred_city': 'Bengaluru',
        'reliability_tier': 'new',
        'completed_exchanges_count': 1,
        'cancelled_allocations_count': 0,
        'disputed_allocations_count': 1,
        'area_label': 'Indiranagar',
      },
    },
    'location_proposals': const <Map<String, dynamic>>[],
    'timeline': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'evt-1',
        'event_type': 'allocation.reserved',
        'actor_role': 'cash_provider',
        'payload': <String, dynamic>{},
        'created_at': ts.toIso8601String(),
      },
    ],
    'conversation': <String, dynamic>{
      'id': 'conv-$disputeId',
      'status': 'read_only',
    },
    'messages': const <Map<String, dynamic>>[],
  });
}

(ProviderContainer, FakeAuthRepository, _StatefulFakeModerationRepo)
_makeContainer({
  ModerationCapabilities? initialCapabilities,
  String platformUserId = 'pu-mod-1',
  String publicId = 'LEX-MOD999',
}) {
  final authRepo = FakeAuthRepository(
    initialSession: createTestSession(userId: 'auth-mod-m4'),
  );
  final identityRepo = FakeIdentityRepository(
    initialIdentity: FakeIdentityRepository.createDefaultIdentity(
      platformUserId: platformUserId,
      publicId: publicId,
      profileCompleted: true,
      displayName: 'Moderator Ops',
      preferredCity: 'Bengaluru',
    ),
  );
  final modRepo = _StatefulFakeModerationRepo(
    initialCapabilities: initialCapabilities,
  );
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(authRepo),
      identityRepositoryProvider.overrideWithValue(identityRepo),
      moderationRepositoryProvider.overrideWithValue(modRepo),
    ],
  );
  return (container, authRepo, modRepo);
}

Future<void> _pumpModGraph(ProviderContainer container) async {
  final s1 = container.listen(
    moderationCapabilityProvider,
    (_, _) {},
    fireImmediately: true,
  );
  final s2 = container.listen(
    moderationQueueProvider,
    (_, _) {},
    fireImmediately: true,
  );
  final s3 = container.listen(
    moderationDetailProvider,
    (_, _) {},
    fireImmediately: true,
  );
  addTearDown(() {
    s1.close();
    s2.close();
    s3.close();
  });
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('Stage 4.45 M4 — Domain, RPC Contracts & Error Mapping', () {
    test(
      'Resolution outcomes and validator mirror M1 backend rules strictly',
      () {
        expect(
          ModeratorResolutionOutcome.tryFromString('resolved_completed'),
          ModeratorResolutionOutcome.resolvedCompleted,
        );
        expect(
          ModeratorResolutionOutcome.tryFromString('resolved_cancelled'),
          ModeratorResolutionOutcome.resolvedCancelled,
        );
        expect(
          ModeratorResolutionOutcome.tryFromString('partial_split'),
          isNull,
        );
        expect(ModeratorResolutionOutcome.tryFromString('refund'), isNull);

        expect(ModeratorResolutionValidator.validateOutcome(null), isNotNull);
        expect(
          ModeratorResolutionValidator.validateSummary('too short'),
          isNotNull,
        );
        expect(
          ModeratorResolutionValidator.normalizeSummary('  Line 1\n\tLine 2  '),
          'Line 1 Line 2',
        );
        expect(
          ModeratorResolutionValidator.validateSummary(
            'Verified timeline and venue records clearly.',
          ),
          isNull,
        );
      },
    );

    test(
      'SupabaseModerationRepository calls claim/resolve RPCs and maps all M1/M4 errors safely',
      () async {
        final calls = <(String, Map<String, dynamic>?)>[];
        final repo = SupabaseModerationRepository(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.unconfigured,
            message: 'test',
          ),
          rpcCaller: (rpcName, params) async {
            calls.add((rpcName, params));
            if (rpcName == 'claim_exchange_dispute') {
              return <String, dynamic>{
                'dispute_id': 'd-100',
                'allocation_id': 'a-100',
                'status': 'under_review',
                'assigned_moderator_id': 'pu-mod-1',
                'claimed_at': '2026-12-16T10:00:00Z',
                'reason_code': 'amount_mismatch',
                'cash_provider_public_id': 'LEX-C11111',
                'upi_provider_public_id': 'LEX-U22222',
              };
            }
            if (rpcName == 'resolve_exchange_dispute') {
              return <String, dynamic>{
                'dispute_id': 'd-100',
                'allocation_id': 'a-100',
                'status': 'resolved_cancelled',
                'allocation_status': 'resolved_cancelled',
                'resolved_at': '2026-12-16T10:30:00Z',
                'allocated_amount_paise': 150000,
              };
            }
            return <String, dynamic>{};
          },
        );

        final claimed = await repo.claimDispute(
          disputeId: 'd-100',
          idempotencyKey: '11111111-1111-4111-8111-111111111111',
        );
        expect(claimed.status, DisputeStatus.underReview);
        expect(calls.first.$1, 'claim_exchange_dispute');
        expect(calls.first.$2, {
          'p_dispute_id': 'd-100',
          'p_idempotency_key': '11111111-1111-4111-8111-111111111111',
        });

        final resolved = await repo.resolveDispute(
          disputeId: 'd-100',
          outcome: ModeratorResolutionOutcome.resolvedCancelled,
          resolutionSummary: '  Confirmed\tno-show via timeline logs. ',
          idempotencyKey: '22222222-2222-4222-8222-222222222222',
        );
        expect(resolved.status, DisputeStatus.resolvedCancelled);
        expect(calls.last.$1, 'resolve_exchange_dispute');
        expect(calls.last.$2, {
          'p_dispute_id': 'd-100',
          'p_outcome': 'resolved_cancelled',
          'p_resolution_summary': 'Confirmed no-show via timeline logs.',
          'p_idempotency_key': '22222222-2222-4222-8222-222222222222',
        });

        // Short summary blocked before RPC call.
        await expectLater(
          repo.resolveDispute(
            disputeId: 'd-100',
            outcome: ModeratorResolutionOutcome.resolvedCompleted,
            resolutionSummary: 'short',
          ),
          throwsA(isA<ValidationException>()),
        );
        expect(calls, hasLength(2));

        // Exhaustive PostgREST error mapping checks (no raw SQL leaks).
        final mappings = <String, String>{
          'MFA_REQUIRED: aal2 needed': 'mfa_required',
          'FORBIDDEN_MODERATOR_ONLY: nope': 'forbidden_moderator_only',
          'ACCOUNT_SUSPENDED: inactive': 'account_suspended',
          'SELF_MODERATION_FORBIDDEN: self': 'self_moderation_forbidden',
          'SELF_RESOLUTION_FORBIDDEN: self': 'self_moderation_forbidden',
          'DISPUTE_ALREADY_CLAIMED: taken': 'dispute_already_claimed',
          'DISPUTE_CLAIMED_BY_OTHER_MODERATOR: other':
              'dispute_claimed_by_other',
          'DISPUTE_NOT_CLAIMABLE: resolved': 'dispute_not_claimable',
          'DISPUTE_ALREADY_RESOLVED: done': 'dispute_already_resolved',
          'INVALID_RESOLUTION_OUTCOME: bad': 'invalid_resolution_outcome',
          'INVALID_RESOLUTION_SUMMARY: len': 'invalid_resolution_summary',
          'INVALID_ALLOCATION_STATUS: active': 'invalid_allocation_status',
          'DISPUTE_NOT_FOUND: missing': 'dispute_not_found',
          'IDEMPOTENCY_CONFLICT: mismatch': 'idempotency_conflict',
        };
        for (final entry in mappings.entries) {
          final mapped = repo.mapPostgrestError(
            PostgrestException(message: entry.key, code: '42501'),
          );
          expect(mapped.code, entry.value);
          expect(mapped.message, isNot(contains(entry.key)));
        }

        final netRepo = SupabaseModerationRepository(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.unconfigured,
            message: 'test',
          ),
          rpcCaller: (_, _) async => throw const SocketException('offline'),
        );
        await expectLater(
          netRepo.claimDispute(disputeId: 'd-100'),
          throwsA(isA<NetworkException>()),
        );
      },
    );
  });

  group('Stage 4.45 M4 — Dispute Claiming (Provider + UI + Conflicts)', () {
    testWidgets(
      'Queue distinguishes unclaimed/assigned/other-claimed disputes, claims cleanly, prevents duplicate submits, and refreshes',
      (tester) async {
        final (container, authRepo, modRepo) = _makeContainer(
          initialCapabilities: _StatefulFakeModerationRepo._modCaps(
            isAdmin: true,
          ),
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        var isClaimed = false;
        final claimGate = Completer<void>();

        modRepo.queueHandler =
            ({
              required filter,
              required limit,
              cursorCreatedAt,
              cursorId,
            }) async {
              return ModeratorDisputeQueuePage(
                items: [
                  _queueItem(
                    disputeId: 'disp-open-1',
                    status: isClaimed ? 'under_review' : 'open',
                    isAssignedToMe: isClaimed,
                    claimedAt: isClaimed
                        ? DateTime.utc(2026, 12, 16, 10)
                        : null,
                  ),
                  _queueItem(
                    disputeId: 'disp-other-2',
                    status: 'under_review',
                    isAssignedToMe: false,
                    claimedAt: DateTime.utc(2026, 12, 16, 9, 30),
                  ),
                ],
                statusFilter: filter,
                limit: limit,
                hasMore: false,
              );
            };

        modRepo.claimHandler = ({required disputeId, idempotencyKey}) async {
          await claimGate.future;
          isClaimed = true;
          return ModeratorClaimResult.fromJson(<String, dynamic>{
            'dispute_id': disputeId,
            'allocation_id': 'alloc-$disputeId',
            'status': 'under_review',
            'assigned_moderator_id': 'pu-mod-1',
            'claimed_at': '2026-12-16T10:00:00Z',
            'reason_code': 'counterparty_no_show',
            'cash_provider_public_id': 'LEX-CSH111',
            'upi_provider_public_id': 'LEX-UPI222',
          });
        };

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: ModerationQueueScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Unclaimed • Eligible to claim'), findsOneWidget);
        expect(find.text('Claimed by another moderator'), findsOneWidget);
        expect(find.text('Claim Dispute'), findsOneWidget);

        // First tap enters in-flight Claiming... state; second attempt ignored.
        await tester.tap(find.text('Claim Dispute'));
        await tester.pump();
        expect(find.text('Claiming...'), findsOneWidget);

        // Concurrent programmatic duplicate submit blocked while in flight.
        await container
            .read(moderationQueueProvider.notifier)
            .claimDispute('disp-open-1');
        expect(modRepo.claimCallCount, 1);

        claimGate.complete();
        await tester.pumpAndSettle();

        expect(
          find.text('Dispute claimed and assigned to your review queue.'),
          findsOneWidget,
        );
        expect(find.text('Assigned to you'), findsOneWidget);
        expect(find.text('Claim Dispute'), findsNothing);
      },
    );

    test(
      'Claiming reuses idempotency key on network retry and handles conflicts, self-moderation, and AAL2 rejection',
      () async {
        final (container, authRepo, modRepo) = _makeContainer();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });
        await _pumpModGraph(container);

        // 1. Network error -> retry reuses exact same idempotency key.
        var attempts = 0;
        modRepo.claimHandler = ({required disputeId, idempotencyKey}) async {
          attempts++;
          if (attempts == 1) {
            throw const NetworkException('Timeout', code: 'timeout');
          }
          return ModeratorClaimResult.fromJson(<String, dynamic>{
            'dispute_id': disputeId,
            'allocation_id': 'alloc-$disputeId',
            'status': 'under_review',
            'assigned_moderator_id': 'pu-mod-1',
            'claimed_at': '2026-12-16T10:00:00Z',
            'reason_code': 'counterparty_no_show',
            'cash_provider_public_id': 'LEX-CSH111',
            'upi_provider_public_id': 'LEX-UPI222',
          });
        };

        final first = await container
            .read(moderationQueueProvider.notifier)
            .claimDispute('disp-retry');
        expect(first, isNull);
        expect(
          container.read(moderationQueueProvider).actionErrorCode,
          'timeout',
        );

        final second = await container
            .read(moderationQueueProvider.notifier)
            .claimDispute('disp-retry');
        expect(second, isNotNull);
        expect(modRepo.capturedClaimKeys, hasLength(2));
        expect(modRepo.capturedClaimKeys[0], modRepo.capturedClaimKeys[1]);

        // 2. Concurrent claim conflict clears key and refreshes queue.
        final queueBeforeConflict = modRepo.queueCallCount;
        modRepo.claimHandler = ({required disputeId, idempotencyKey}) async {
          throw const ValidationException(
            'This dispute has already been claimed. Refresh to see the latest assignment.',
            code: 'dispute_already_claimed',
          );
        };
        await container
            .read(moderationQueueProvider.notifier)
            .claimDispute('disp-conflict');
        expect(
          container.read(moderationQueueProvider).actionErrorCode,
          'dispute_already_claimed',
        );
        expect(modRepo.queueCallCount, greaterThan(queueBeforeConflict));

        // 3. Self-moderation rejected cleanly.
        modRepo.claimHandler = ({required disputeId, idempotencyKey}) async {
          throw const AuthFailureException(
            'You cannot claim or resolve a dispute you opened or participated in.',
            code: 'self_moderation_forbidden',
          );
        };
        await container
            .read(moderationQueueProvider.notifier)
            .claimDispute('disp-self');
        expect(
          container.read(moderationQueueProvider).actionErrorCode,
          'self_moderation_forbidden',
        );

        // 4. AAL2 MFA failure transitions queue into access denied state.
        modRepo.claimHandler = ({required disputeId, idempotencyKey}) async {
          throw const AuthFailureException(
            'Multi-factor authentication (AAL2) is required.',
            code: 'mfa_required',
          );
        };
        await container
            .read(moderationQueueProvider.notifier)
            .claimDispute('disp-mfa');
        expect(container.read(moderationQueueProvider).isAccessDenied, isTrue);
      },
    );

    testWidgets(
      'Detail screen supports claiming an eligible unclaimed dispute from queue and then reveals full case + Resolve Dispute',
      (tester) async {
        final (container, authRepo, modRepo) = _makeContainer();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        var isClaimed = false;
        modRepo.queueHandler =
            ({
              required filter,
              required limit,
              cursorCreatedAt,
              cursorId,
            }) async {
              return ModeratorDisputeQueuePage(
                items: [
                  _queueItem(
                    disputeId: 'disp-open-detail',
                    status: isClaimed ? 'under_review' : 'open',
                    isAssignedToMe: isClaimed,
                    claimedAt: isClaimed
                        ? DateTime.utc(2026, 12, 16, 10)
                        : null,
                  ),
                ],
                statusFilter: filter,
                limit: limit,
                hasMore: false,
              );
            };
        modRepo.detailHandler = (id) async {
          if (!isClaimed) {
            throw const AuthFailureException(
              'This dispute is unavailable or not assigned to your account.',
              code: 'dispute_access_denied',
            );
          }
          return _detailPayload(disputeId: id);
        };
        modRepo.claimHandler = ({required disputeId, idempotencyKey}) async {
          isClaimed = true;
          return ModeratorClaimResult.fromJson(<String, dynamic>{
            'dispute_id': disputeId,
            'allocation_id': 'alloc-$disputeId',
            'status': 'under_review',
            'assigned_moderator_id': 'pu-mod-1',
            'claimed_at': '2026-12-16T10:00:00Z',
            'reason_code': 'counterparty_no_show',
            'cash_provider_public_id': 'LEX-CSH111',
            'upi_provider_public_id': 'LEX-UPI222',
          });
        };

        // Prime queue so it knows disp-open-detail is unclaimed open.
        final qSub = container.listen(
          moderationQueueProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(qSub.close);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: ModeratorDisputeDetailScreen(disputeId: 'disp-open-detail'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Unclaimed Dispute #disp-ope'), findsOneWidget);
        expect(find.text('Claim Dispute to Review'), findsOneWidget);

        await tester.tap(find.text('Claim Dispute to Review'));
        await tester.pumpAndSettle();

        expect(find.text('Dispute Summary'), findsOneWidget);
        expect(find.text('Resolve Dispute'), findsOneWidget);
      },
    );
  });

  group('Stage 4.45 M4 — Dispute Resolution (UI, Guards & Idempotency)', () {
    testWidgets(
      'Assigned moderator can resolve via confirmation dialog, validates short summary, refreshes queue/detail, and hides resolve afterwards',
      (tester) async {
        final (container, authRepo, modRepo) = _makeContainer();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        var resolvedStatus = 'under_review';
        String? savedSummary;
        DateTime? savedResolvedAt;
        final resolveGate = Completer<void>();

        modRepo.queueHandler =
            ({
              required filter,
              required limit,
              cursorCreatedAt,
              cursorId,
            }) async {
              return ModeratorDisputeQueuePage(
                items: [
                  _queueItem(
                    disputeId: 'disp-res-1',
                    status: resolvedStatus,
                    isAssignedToMe: true,
                    claimedAt: DateTime.utc(2026, 12, 16, 9, 10),
                  ),
                ],
                statusFilter: filter,
                limit: limit,
                hasMore: false,
              );
            };
        modRepo.detailHandler = (id) async {
          return _detailPayload(
            disputeId: id,
            status: resolvedStatus,
            resolutionSummary: savedSummary,
            resolvedAt: savedResolvedAt,
          );
        };
        modRepo.resolveHandler =
            ({
              required disputeId,
              required outcome,
              required resolutionSummary,
              idempotencyKey,
            }) async {
              await resolveGate.future;
              resolvedStatus = outcome.dbValue;
              savedSummary = resolutionSummary;
              savedResolvedAt = DateTime.utc(2026, 12, 16, 11, 0);
              return ModeratorResolveResult.fromJson(<String, dynamic>{
                'dispute_id': disputeId,
                'allocation_id': 'alloc-$disputeId',
                'status': outcome.dbValue,
                'allocation_status': outcome.dbValue,
                'resolved_at': savedResolvedAt!.toIso8601String(),
                'allocated_amount_paise': 250000,
              });
            };

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: ModeratorDisputeDetailScreen(disputeId: 'disp-res-1'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Resolve Dispute'), findsOneWidget);
        await tester.tap(find.text('Resolve Dispute'));
        await tester.pumpAndSettle();

        // Only backend-supported outcomes rendered.
        expect(find.text('Resolve as Completed'), findsOneWidget);
        expect(find.text('Resolve as Cancelled'), findsOneWidget);

        // Missing outcome and short summary validation fail client-side.
        await tester.enterText(find.byType(TextFormField), 'short');
        await tester.tap(find.text('Submit Resolution'));
        await tester.pumpAndSettle();
        expect(
          find.text('Select a permitted resolution outcome.'),
          findsOneWidget,
        );
        expect(
          find.text(
            'Provide a resolution explanation of at least 10 characters.',
          ),
          findsOneWidget,
        );
        expect(modRepo.resolveCallCount, 0);

        // Select outcome + valid rationale -> opens confirmation dialog.
        await tester.tap(find.text('Resolve as Completed'));
        await tester.enterText(
          find.byType(TextFormField),
          'Verified cash and UPI evidence timeline confirms completion.',
        );
        await tester.tap(find.text('Submit Resolution'));
        await tester.pumpAndSettle();

        expect(find.text('Confirm Resolve as Completed?'), findsOneWidget);
        await tester.tap(find.text('Confirm Resolution'));
        await tester.pump();

        // Duplicate call blocked while in-flight.
        await container
            .read(moderationDetailProvider.notifier)
            .resolveDispute(
              disputeId: 'disp-res-1',
              outcome: ModeratorResolutionOutcome.resolvedCompleted,
              resolutionSummary:
                  'Verified cash and UPI evidence timeline confirms completion.',
            );
        expect(modRepo.resolveCallCount, 1);

        resolveGate.complete();
        await tester.pumpAndSettle();

        expect(find.text('Dispute resolved as Completed.'), findsOneWidget);
        expect(
          find.text('Final Status: Resolved — Exchange completed'),
          findsOneWidget,
        );
        expect(find.text('Resolve Dispute'), findsNothing);
        expect(
          modRepo.capturedResolveCalls.single.outcome,
          ModeratorResolutionOutcome.resolvedCompleted,
        );
      },
    );

    test(
      'Resolution guards reject unassigned, other-assigned, self-involved, and already-resolved disputes and reuse idempotency keys on network retries',
      () async {
        // 1. Unassigned dispute blocked from client resolution without RPC call.
        final (container, authRepo, modRepo) = _makeContainer();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });
        modRepo.detailHandler = (id) async => _detailPayload(
          disputeId: id,
          assignedModeratorId: null,
          status: 'open',
        );
        await _pumpModGraph(container);
        await container
            .read(moderationDetailProvider.notifier)
            .loadDispute('disp-unassigned');
        final unassignedOk = await container
            .read(moderationDetailProvider.notifier)
            .resolveDispute(
              disputeId: 'disp-unassigned',
              outcome: ModeratorResolutionOutcome.resolvedCancelled,
              resolutionSummary: 'Attempting resolution on unassigned dispute.',
            );
        expect(unassignedOk, isFalse);
        expect(modRepo.resolveCallCount, 0);

        // 2. Assigned to another moderator blocked.
        modRepo.detailHandler = (id) async => _detailPayload(
          disputeId: id,
          assignedModeratorId: 'pu-other-mod',
          status: 'under_review',
        );
        await container
            .read(moderationDetailProvider.notifier)
            .loadDispute('disp-other');
        final otherOk = await container
            .read(moderationDetailProvider.notifier)
            .resolveDispute(
              disputeId: 'disp-other',
              outcome: ModeratorResolutionOutcome.resolvedCancelled,
              resolutionSummary: 'Attempting takeover of another assignment.',
            );
        expect(otherOk, isFalse);
        expect(modRepo.resolveCallCount, 0);

        // 3. Already resolved dispute blocked.
        modRepo.detailHandler = (id) async => _detailPayload(
          disputeId: id,
          assignedModeratorId: 'pu-mod-1',
          status: 'resolved_completed',
        );
        await container
            .read(moderationDetailProvider.notifier)
            .loadDispute('disp-done');
        final doneOk = await container
            .read(moderationDetailProvider.notifier)
            .resolveDispute(
              disputeId: 'disp-done',
              outcome: ModeratorResolutionOutcome.resolvedCancelled,
              resolutionSummary: 'Attempting double resolution.',
            );
        expect(doneOk, isFalse);
        expect(modRepo.resolveCallCount, 0);

        // 4. Self-involved participant moderator blocked.
        modRepo.detailHandler = (id) async => _detailPayload(
          disputeId: id,
          assignedModeratorId: 'pu-mod-1',
          cashPublicId: 'LEX-MOD999',
          openedByPublicId: 'LEX-MOD999',
        );
        await container
            .read(moderationDetailProvider.notifier)
            .loadDispute('disp-self-part');
        final selfOk = await container
            .read(moderationDetailProvider.notifier)
            .resolveDispute(
              disputeId: 'disp-self-part',
              outcome: ModeratorResolutionOutcome.resolvedCompleted,
              resolutionSummary: 'Attempting self-moderation.',
            );
        expect(selfOk, isFalse);
        expect(
          container.read(moderationDetailProvider).actionErrorCode,
          'self_moderation_forbidden',
        );
        expect(modRepo.resolveCallCount, 0);

        // 5. Network retry reuses same key; changing outcome/summary allocates fresh key.
        var attempt = 0;
        modRepo.detailHandler = (id) async =>
            _detailPayload(disputeId: id, assignedModeratorId: 'pu-mod-1');
        await container
            .read(moderationDetailProvider.notifier)
            .loadDispute('disp-idem');
        modRepo.resolveHandler =
            ({
              required disputeId,
              required outcome,
              required resolutionSummary,
              idempotencyKey,
            }) async {
              attempt++;
              if (attempt == 1) {
                throw const NetworkException('Drop', code: 'network_error');
              }
              return ModeratorResolveResult.fromJson(<String, dynamic>{
                'dispute_id': disputeId,
                'allocation_id': 'alloc-$disputeId',
                'status': outcome.dbValue,
                'allocation_status': outcome.dbValue,
                'resolved_at': '2026-12-16T11:00:00Z',
                'allocated_amount_paise': 250000,
              });
            };

        final failRetry = await container
            .read(moderationDetailProvider.notifier)
            .resolveDispute(
              disputeId: 'disp-idem',
              outcome: ModeratorResolutionOutcome.resolvedCancelled,
              resolutionSummary: 'Confirmed counter-party no-show on timeline.',
            );
        expect(failRetry, isFalse);
        final succeedRetry = await container
            .read(moderationDetailProvider.notifier)
            .resolveDispute(
              disputeId: 'disp-idem',
              outcome: ModeratorResolutionOutcome.resolvedCancelled,
              resolutionSummary: 'Confirmed counter-party no-show on timeline.',
            );
        expect(succeedRetry, isTrue);
        expect(modRepo.capturedResolveCalls, hasLength(2));
        expect(
          modRepo.capturedResolveCalls[0].key,
          modRepo.capturedResolveCalls[1].key,
        );

        // Changing outcome creates a distinct idempotency key.
        modRepo.detailHandler = (id) async =>
            _detailPayload(disputeId: id, assignedModeratorId: 'pu-mod-1');
        await container
            .read(moderationDetailProvider.notifier)
            .loadDispute('disp-idem');
        await container
            .read(moderationDetailProvider.notifier)
            .resolveDispute(
              disputeId: 'disp-idem',
              outcome: ModeratorResolutionOutcome.resolvedCompleted,
              resolutionSummary: 'Different decision rationale now.',
            );
        expect(modRepo.capturedResolveCalls, hasLength(3));
        expect(
          modRepo.capturedResolveCalls[2].key,
          isNot(modRepo.capturedResolveCalls[1].key),
        );
      },
    );
  });
}
