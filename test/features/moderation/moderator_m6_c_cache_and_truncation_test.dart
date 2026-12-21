import 'dart:async';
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
import 'package:local_exchange/features/moderation/domain/moderator_dispute_action.dart';
import 'package:local_exchange/features/moderation/domain/moderator_dispute_detail.dart';
import 'package:local_exchange/features/moderation/domain/moderator_dispute_queue.dart';
import 'package:local_exchange/features/moderation/presentation/moderation_provider.dart';
import 'package:local_exchange/features/moderation/presentation/moderation_queue_screen.dart';
import 'package:local_exchange/features/moderation/presentation/moderator_dispute_detail_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';

Session _createJwtSession({
  required String userId,
  required String aal,
  String tokenSuffix = 'v1',
}) {
  final expiresAt =
      (DateTime.now().millisecondsSinceEpoch ~/ 1000) +
      3600 +
      tokenSuffix.hashCode.abs() % 500;
  final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}'));
  final payload = base64Url.encode(
    utf8.encode(
      '{"sub":"$userId","exp":$expiresAt,"role":"authenticated","aal":"$aal","jti":"$tokenSuffix"}',
    ),
  );
  return Session.fromJson({
    'access_token': '$header.$payload.sig_$tokenSuffix',
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'rt_$tokenSuffix',
    'user': {
      'id': userId,
      'aud': 'authenticated',
      'role': 'authenticated',
      'phone': '+919876543210',
      'app_metadata': <String, dynamic>{'provider': 'phone'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-11-30T00:00:00.000Z',
    },
  })!;
}

ModerationCapabilities _caps({
  bool canAccess = true,
  bool aalVerified = true,
  String role = 'moderator',
  ModerationAccessReason reason = ModerationAccessReason.authorized,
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

class _M6CFakeModerationRepo implements ModerationRepository {
  Future<ModerationCapabilities> Function()? capHandler;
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

  ModerationCapabilities currentCaps = _caps();
  int capCallCount = 0;

  @override
  Future<ModerationCapabilities> fetchMyCapabilities() async {
    capCallCount++;
    if (capHandler != null) return capHandler!();
    return currentCaps;
  }

  @override
  Future<ModeratorDisputeQueuePage> fetchDisputeQueue({
    ModeratorQueueFilter filter = ModeratorQueueFilter.active,
    int limit = 25,
    DateTime? cursorCreatedAt,
    String? cursorId,
  }) async {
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
    if (detailHandler != null) return detailHandler!(disputeId);
    throw const AuthFailureException('Denied', code: 'dispute_access_denied');
  }

  @override
  Future<ModeratorClaimResult> claimDispute({
    required String disputeId,
    String? idempotencyKey,
  }) async {
    if (claimHandler != null) {
      return claimHandler!(
        disputeId: disputeId,
        idempotencyKey: idempotencyKey,
      );
    }
    throw const AuthFailureException('Denied', code: 'dispute_access_denied');
  }

  @override
  Future<ModeratorResolveResult> resolveDispute({
    required String disputeId,
    required ModeratorResolutionOutcome outcome,
    required String resolutionSummary,
    String? idempotencyKey,
  }) async {
    if (resolveHandler != null) {
      return resolveHandler!(
        disputeId: disputeId,
        outcome: outcome,
        resolutionSummary: resolutionSummary,
        idempotencyKey: idempotencyKey,
      );
    }
    throw const AuthFailureException('Denied', code: 'dispute_access_denied');
  }

  @override
  Future<bool> hasVerifiedTotpFactor() async => true;

  @override
  Future<void> verifyTotpMfaCode(String code) async {}
}

ModeratorDisputeDetail _buildDetail({
  required String disputeId,
  int messageCount = 1,
  bool messagesTruncated = false,
  String assignedModeratorId = 'pu-auth-mod-1',
  String secretMessage = 'Sensitive private exchange chat text.',
}) {
  final ts = DateTime.utc(2026, 12, 16, 10, 0);
  final messages = List<Map<String, dynamic>>.generate(
    messageCount,
    (index) => <String, dynamic>{
      'id': 'msg-$index',
      'sender_public_id': 'LEX-CSH111',
      'sender_role': 'cash_provider',
      'body_text': index == 0 ? secretMessage : 'Message #$index',
      'is_deleted': false,
      'created_at': ts.add(Duration(seconds: index)).toIso8601String(),
    },
  );
  return ModeratorDisputeDetail.fromJson(<String, dynamic>{
    'dispute': <String, dynamic>{
      'id': disputeId,
      'allocation_id': 'alloc-$disputeId',
      'status': 'under_review',
      'reason_code': 'counterparty_no_show',
      'description': 'Private dispute description details.',
      'opened_by_public_id': 'LEX-CSH111',
      'opened_by_role': 'cash_provider',
      'assigned_moderator_id': assignedModeratorId,
      'claimed_at': ts.toIso8601String(),
      'created_at': ts.toIso8601String(),
      'updated_at': ts.toIso8601String(),
    },
    'allocation': <String, dynamic>{
      'id': 'alloc-$disputeId',
      'match_request_id': 'req-$disputeId',
      'allocated_amount_paise': 200000,
      'status': 'disputed',
      'reserved_at': ts.toIso8601String(),
      'reservation_expires_at': ts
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
    'messages': messages,
    'messages_truncated': messagesTruncated,
    'messages_limit': 200,
    'returned_message_count': messageCount,
  });
}

Future<void> _pumpMicrotasks() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  await Future<void>.delayed(const Duration(milliseconds: 30));
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

(ProviderContainer, FakeAuthRepository, _M6CFakeModerationRepo) _setupTest({
  String initialUserId = 'auth-mod-1',
  String initialPublicId = 'LEX-MOD111',
}) {
  final session = _createJwtSession(
    userId: initialUserId,
    aal: 'aal2',
    tokenSuffix: 'init',
  );
  final authRepo = FakeAuthRepository(initialSession: session);
  final identityRepo = FakeIdentityRepository(
    initialIdentity: FakeIdentityRepository.createDefaultIdentity(
      platformUserId: 'pu-$initialUserId',
      publicId: initialPublicId,
      profileCompleted: true,
      displayName: 'Moderator',
      preferredCity: 'Bengaluru',
    ),
  );
  final modRepo = _M6CFakeModerationRepo();
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(authRepo),
      identityRepositoryProvider.overrideWithValue(identityRepo),
      moderationRepositoryProvider.overrideWithValue(modRepo),
    ],
  );
  return (container, authRepo, modRepo);
}

void main() {
  group('Stage 4.45 M6-C — M-04 Capability Cache Invalidation', () {
    test(
      '1. Sign-out invalidates capability cache, queue, and sensitive dispute detail',
      () async {
        final (container, authRepo, modRepo) = _setupTest();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        modRepo.detailHandler = (id) async => _buildDetail(disputeId: id);
        final capSub = container.listen(
          moderationCapabilityProvider,
          (_, _) {},
          fireImmediately: true,
        );
        final detSub = container.listen(
          moderationDetailProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(capSub.close);
        addTearDown(detSub.close);

        await _pumpMicrotasks();
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isTrue,
        );

        await container
            .read(moderationDetailProvider.notifier)
            .loadDispute('disp-signout');
        expect(container.read(moderationDetailProvider).detail, isNotNull);

        await authRepo.signOut();
        await _pumpMicrotasks();

        final capAfter = container.read(moderationCapabilityProvider);
        expect(capAfter.canAccessModeration, isFalse);
        expect(capAfter.capabilities.canAccessModeration, isFalse);
        expect(container.read(moderationDetailProvider).detail, isNull);
        expect(container.read(moderationQueueProvider).items, isEmpty);
      },
    );

    test(
      '2. User identity change clears previous capabilities and reloads from server',
      () async {
        final (container, authRepo, modRepo) = _setupTest();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final capSub = container.listen(
          moderationCapabilityProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(capSub.close);
        await _pumpMicrotasks();
        final callsBefore = modRepo.capCallCount;
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isTrue,
        );

        // Switch authenticated identity to an ordinary non-moderator user.
        modRepo.currentCaps = _caps(
          canAccess: false,
          aalVerified: false,
          role: 'user',
          reason: ModerationAccessReason.notModerator,
        );
        final user2Session = _createJwtSession(
          userId: 'auth-user-2',
          aal: 'aal1',
          tokenSuffix: 'u2',
        );
        authRepo.initialSession = user2Session;
        authRepo.controller.add(
          AuthState(AuthChangeEvent.signedIn, user2Session),
        );
        await _pumpMicrotasks();

        expect(modRepo.capCallCount, greaterThan(callsBefore));
        final capAfter = container.read(moderationCapabilityProvider);
        expect(capAfter.canAccessModeration, isFalse);
        expect(capAfter.shouldExposeEntryPoint, isFalse);
      },
    );

    test(
      '3. Session refresh / mfaChallengeVerified / AAL2 downgrade re-evaluates capabilities from server',
      () async {
        final (container, authRepo, modRepo) = _setupTest();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final capSub = container.listen(
          moderationCapabilityProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(capSub.close);
        await _pumpMicrotasks();
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isTrue,
        );

        // Token refresh carrying downgraded AAL1 session forces server recheck -> MFA required.
        modRepo.currentCaps = _caps(
          canAccess: false,
          aalVerified: false,
          reason: ModerationAccessReason.mfaRequired,
        );
        final aal1Session = _createJwtSession(
          userId: 'auth-mod-1',
          aal: 'aal1',
          tokenSuffix: 'downgraded_aal1',
        );
        authRepo.initialSession = aal1Session;
        authRepo.controller.add(
          AuthState(AuthChangeEvent.tokenRefreshed, aal1Session),
        );
        await _pumpMicrotasks();

        var cap = container.read(moderationCapabilityProvider);
        expect(cap.canAccessModeration, isFalse);
        expect(cap.requiresMfaStepUp, isTrue);

        // Subsequent mfaChallengeVerified event upgrades session to AAL2 and restores access cleanly.
        modRepo.currentCaps = _caps(canAccess: true, aalVerified: true);
        final aal2Session = _createJwtSession(
          userId: 'auth-mod-1',
          aal: 'aal2',
          tokenSuffix: 'upgraded_aal2',
        );
        authRepo.initialSession = aal2Session;
        authRepo.controller.add(
          AuthState(AuthChangeEvent.mfaChallengeVerified, aal2Session),
        );
        await _pumpMicrotasks();

        cap = container.read(moderationCapabilityProvider);
        expect(cap.canAccessModeration, isTrue);
        expect(cap.requiresMfaStepUp, isFalse);
      },
    );

    test(
      '4 & 5. MFA-required or authorization-denial RPC response clears capabilities, queue items, and loaded detail',
      () async {
        final (container, authRepo, modRepo) = _setupTest();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        modRepo.detailHandler = (id) async => _buildDetail(disputeId: id);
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
        final detSub = container.listen(
          moderationDetailProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(capSub.close);
        addTearDown(queueSub.close);
        addTearDown(detSub.close);
        await _pumpMicrotasks();

        await container
            .read(moderationDetailProvider.notifier)
            .loadDispute('disp-1');
        expect(container.read(moderationDetailProvider).detail, isNotNull);

        // Mid-session resolve hits `mfa_required` -> capability cache & detail clear synchronously.
        modRepo.resolveHandler =
            ({
              required disputeId,
              required outcome,
              required resolutionSummary,
              idempotencyKey,
            }) async {
              throw const AuthFailureException(
                'MFA AAL2 expired.',
                code: 'mfa_required',
              );
            };
        final ok = await container
            .read(moderationDetailProvider.notifier)
            .resolveDispute(
              disputeId: 'disp-1',
              outcome: ModeratorResolutionOutcome.resolvedCompleted,
              resolutionSummary: 'Valid summary at least 10 chars long.',
            );

        expect(ok, isFalse);
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isFalse,
        );
        expect(container.read(moderationDetailProvider).detail, isNull);
        expect(container.read(moderationDetailProvider).isAccessDenied, isTrue);

        // Refresh restores capabilities, then queue hit with `forbidden_moderator_only` revokes cleanly.
        modRepo.queueHandler =
            ({
              required filter,
              required limit,
              cursorCreatedAt,
              cursorId,
            }) async {
              return ModeratorDisputeQueuePage(
                items: <ModeratorDisputeQueueItem>[
                  ModeratorDisputeQueueItem.fromJson(<String, dynamic>{
                    'dispute_id': 'disp-stale-queue-item',
                    'allocation_id': 'alloc-stale',
                    'status': 'open',
                    'reason_code': 'counterparty_no_show',
                    'allocated_amount_paise': 150000,
                    'allocation_status': 'disputed',
                    'cash_provider_public_id': 'LEX-CSH111',
                    'upi_provider_public_id': 'LEX-UPI222',
                    'opened_by_role': 'cash_provider',
                    'is_assigned_to_me': false,
                    'created_at': DateTime.utc(
                      2026,
                      12,
                      16,
                      9,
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
        await container.read(moderationCapabilityProvider.notifier).refresh();
        await _pumpMicrotasks();
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isTrue,
        );
        expect(container.read(moderationQueueProvider).items, hasLength(1));

        modRepo.queueHandler =
            ({
              required filter,
              required limit,
              cursorCreatedAt,
              cursorId,
            }) async {
              throw const AuthFailureException(
                'Role revoked.',
                code: 'forbidden_moderator_only',
              );
            };
        await container.read(moderationQueueProvider.notifier).refresh();
        await _pumpMicrotasks();

        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isFalse,
        );
        expect(container.read(moderationQueueProvider).items, isEmpty);
        expect(container.read(moderationQueueProvider).isAccessDenied, isTrue);
      },
    );

    test(
      '8. Concurrent capability refresh superseded by revocation/disposal never restores stale access',
      () async {
        final (container, authRepo, modRepo) = _setupTest();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final gate = Completer<ModerationCapabilities>();
        modRepo.capHandler = () => gate.future;
        final capSub = container.listen(
          moderationCapabilityProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(capSub.close);
        await _pumpMicrotasks();

        // While initial capability fetch is in-flight, an RPC fails with account_suspended.
        container
            .read(moderationCapabilityProvider.notifier)
            .invalidateOnAuthorizationFailure(
              errorCode: 'account_suspended',
              errorMessage: 'Suspended.',
            );
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isFalse,
        );

        // Slow earlier capability response completes AFTER revocation -> MUST be ignored!
        gate.complete(_caps(canAccess: true));
        await _pumpMicrotasks();
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isFalse,
        );

        // Disposal during in-flight refresh throws zero StateErrors.
        final slowGate = Completer<ModerationCapabilities>();
        modRepo.capHandler = () => slowGate.future;
        unawaited(
          container.read(moderationCapabilityProvider.notifier).refresh(),
        );
        container.dispose();
        slowGate.complete(_caps(canAccess: true));
        await _pumpMicrotasks();
      },
    );
  });

  group('Stage 4.45 M6-C — Access Denial Hides Sensitive Detail & Truncation UI', () {
    testWidgets(
      '6 & 7. dispute_access_denied during resolve clears sensitive messages and renders Case Access Denied',
      (tester) async {
        final (container, authRepo, modRepo) = _setupTest();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        modRepo.detailHandler = (id) async => _buildDetail(
          disputeId: id,
          secretMessage: 'CONFIDENTIAL_MSG_SHOULD_VANISH',
        );
        modRepo.resolveHandler =
            ({
              required disputeId,
              required outcome,
              required resolutionSummary,
              idempotencyKey,
            }) async {
              throw const AuthFailureException(
                'Dispute reassigned to another moderator.',
                code: 'dispute_access_denied',
              );
            };

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: ModeratorDisputeDetailScreen(disputeId: 'disp-reassigned'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Dispute Summary'), findsOneWidget);

        // Trigger action-level dispute_access_denied (simulating mid-review reassignment)
        final ok = await container
            .read(moderationDetailProvider.notifier)
            .resolveDispute(
              disputeId: 'disp-reassigned',
              outcome: ModeratorResolutionOutcome.resolvedCompleted,
              resolutionSummary: 'Attempting resolve after reassignment.',
            );
        expect(ok, isFalse);
        await tester.pumpAndSettle();

        expect(find.text('Case Access Denied'), findsOneWidget);
        expect(find.text('CONFIDENTIAL_MSG_SHOULD_VANISH'), findsNothing);
        expect(find.text('Private dispute description details.'), findsNothing);
        expect(container.read(moderationDetailProvider).detail, isNull);
        expect(container.read(moderationDetailProvider).isAccessDenied, isTrue);
        // Global moderator capability remains active for single-case transfer.
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isTrue,
        );
      },
    );

    testWidgets(
      '7b. ModerationQueueBody hides stale dispute items after authorization revocation',
      (tester) async {
        final (container, authRepo, modRepo) = _setupTest();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        modRepo.queueHandler =
            ({
              required filter,
              required limit,
              cursorCreatedAt,
              cursorId,
            }) async {
              return ModeratorDisputeQueuePage(
                items: <ModeratorDisputeQueueItem>[
                  ModeratorDisputeQueueItem.fromJson(<String, dynamic>{
                    'dispute_id': 'disp-secret-queue-row',
                    'allocation_id': 'alloc-secret',
                    'status': 'open',
                    'reason_code': 'counterparty_no_show',
                    'allocated_amount_paise': 150000,
                    'allocation_status': 'disputed',
                    'cash_provider_public_id': 'LEX-CSH999',
                    'upi_provider_public_id': 'LEX-UPI888',
                    'opened_by_role': 'cash_provider',
                    'is_assigned_to_me': false,
                    'created_at': DateTime.utc(
                      2026,
                      12,
                      16,
                      9,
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

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(body: ModerationQueueBody()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('disp-sec'), findsOneWidget);

        modRepo.queueHandler =
            ({
              required filter,
              required limit,
              cursorCreatedAt,
              cursorId,
            }) async {
              throw const AuthFailureException(
                'Moderator role revoked.',
                code: 'forbidden_moderator_only',
              );
            };
        await container.read(moderationQueueProvider.notifier).refresh();
        await tester.pumpAndSettle();

        expect(find.text('Queue Access Denied'), findsOneWidget);
        expect(find.textContaining('disp-sec'), findsNothing);
        expect(find.textContaining('LEX-CSH999'), findsNothing);
        expect(
          container.read(moderationCapabilityProvider).canAccessModeration,
          isFalse,
        );
      },
    );

    testWidgets(
      'M-03. _MessagesCard distinguishes exactly 200 messages (not truncated) from messages_truncated = true',
      (tester) async {
        final (container, authRepo, modRepo) = _setupTest();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        var isTruncated = false;
        modRepo.detailHandler = (id) async => _buildDetail(
          disputeId: id,
          messageCount: 200,
          messagesTruncated: isTruncated,
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: ModeratorDisputeDetailScreen(disputeId: 'disp-200'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Scroll to messages card with 200 messages & messages_truncated = false
        await tester.scrollUntilVisible(
          find.text('Scoped Exchange Messages'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Scoped Exchange Messages'), findsOneWidget);
        expect(
          find.textContaining('Showing the first 200 messages'),
          findsNothing,
        );

        // Reload with messages_truncated = true -> banner appears
        isTruncated = true;
        await container
            .read(moderationDetailProvider.notifier)
            .loadDispute('disp-200', isRefresh: true);
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Showing the first 200 messages returned by the server for this disputed session.',
          ),
          findsOneWidget,
        );
      },
    );
  });
}
