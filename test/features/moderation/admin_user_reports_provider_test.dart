import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/moderation/data/admin_user_reports_repository.dart';
import 'package:local_exchange/features/moderation/data/moderation_repository.dart';
import 'package:local_exchange/features/moderation/domain/admin_user_report_action.dart';
import 'package:local_exchange/features/moderation/domain/admin_user_report_detail.dart';
import 'package:local_exchange/features/moderation/domain/admin_user_report_messages.dart';
import 'package:local_exchange/features/moderation/domain/admin_user_report_queue.dart';
import 'package:local_exchange/features/moderation/domain/moderation_capability.dart';
import 'package:local_exchange/features/moderation/presentation/admin_user_reports_provider.dart';
import 'package:local_exchange/features/moderation/presentation/moderation_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import 'moderator_dashboard_test.dart';

Session _jwtSession({
  required String userId,
  required String aal,
  String suffix = 'v1',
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
      'phone': '+919999990001',
      'app_metadata': <String, dynamic>{'provider': 'phone'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-12-20T00:00:00.000Z',
    },
  })!;
}

ModerationCapabilities _cap({
  required String role,
  required bool aalVerified,
  required bool isActive,
  required ModerationAccessReason reason,
}) {
  final canMod =
      isActive &&
      aalVerified &&
      (role == 'moderator' || role == 'admin') &&
      reason == ModerationAccessReason.authorized;
  final isAdmin = canMod && role == 'admin';
  return ModerationCapabilities(
    isAuthenticated: true,
    isProvisioned: true,
    isActive: isActive,
    accountStatus: isActive ? AccountStatus.active : AccountStatus.suspended,
    role: role,
    isPrivilegedRole: role == 'moderator' || role == 'admin',
    isAdmin: isAdmin,
    aalVerified: aalVerified,
    canAccessModeration: canMod,
    canClaimDisputes: canMod,
    canResolveDisputes: canMod,
    canViewAllAssigned: isAdmin,
    reason: reason,
  );
}

AdminUserReportQueuePage _queuePage({
  required List<String> ids,
  required AdminUserReportStatusFilter statusFilter,
  required AdminUserReportCategoryFilter categoryFilter,
  required AdminUserReportSortOrder sortOrder,
  bool hasMore = false,
}) {
  final items = [
    for (var i = 0; i < ids.length; i++)
      AdminUserReportQueueItem.fromJson(<String, dynamic>{
        'id': ids[i],
        'category': i == 0 ? 'suspected_fraud' : 'no_show',
        'priority': i == 0 ? 'high' : 'standard',
        'priority_rank': i == 0 ? 1 : 3,
        'status': 'submitted',
        'description_preview': 'Report preview ${ids[i]}',
        'reporter_public_id': 'LEX-REP001',
        'reported_public_id': 'LEX-BAD002',
        'has_allocation_context': true,
        'has_conversation_context': true,
        'has_linked_dispute': false,
        'reviewed_by_me': false,
        'created_at': DateTime.utc(2026, 12, 20, 10 - i).toIso8601String(),
        'updated_at': DateTime.utc(2026, 12, 20, 10 - i).toIso8601String(),
      }),
  ];
  return AdminUserReportQueuePage(
    items: items,
    statusFilter: statusFilter,
    categoryFilter: categoryFilter,
    sortOrder: sortOrder,
    limit: 25,
    hasMore: hasMore,
    nextCursor: hasMore && items.isNotEmpty
        ? AdminUserReportQueueCursor(
            priorityRank: sortOrder == AdminUserReportSortOrder.priorityDesc
                ? items.last.priorityRank
                : null,
            createdAt: items.last.createdAt,
            id: items.last.id,
          )
        : null,
  );
}

AdminUserReportDetail _detailFor(
  String reportId, {
  String status = 'under_review',
}) {
  return AdminUserReportDetail.fromJson(<String, dynamic>{
    'report': <String, dynamic>{
      'id': reportId,
      'category': 'suspected_fraud',
      'priority': 'high',
      'priority_rank': 1,
      'status': status,
      'description': 'Reported fraud details for $reportId.',
      'evidence_refs': const <String>[],
      'resolution_notes': status == 'resolved_action_taken'
          ? 'Substantiated fraud finding.'
          : null,
      'reviewed_by_admin_public_id': 'LEX-ADM999',
      'review_started_at': '2026-12-20T10:30:00Z',
      'resolved_at': status == 'resolved_action_taken'
          ? '2026-12-20T11:30:00Z'
          : null,
      'created_at': '2026-12-20T10:00:00Z',
      'updated_at': '2026-12-20T10:30:00Z',
    },
    'reporter': <String, dynamic>{
      'public_id': 'LEX-REP001',
      'display_name': 'Reporter',
      'preferred_city': 'Bengaluru',
      'account_status': 'active',
      'reliability_tier': 'trusted',
      'completed_exchanges_count': 4,
      'cancelled_allocations_count': 0,
      'disputed_allocations_count': 0,
    },
    'reported_user': <String, dynamic>{
      'public_id': 'LEX-BAD002',
      'display_name': 'Reported',
      'preferred_city': 'Bengaluru',
      'account_status': 'active',
      'reliability_tier': 'new',
      'completed_exchanges_count': 0,
      'cancelled_allocations_count': 1,
      'disputed_allocations_count': 1,
      'prior_reports_count': 2,
    },
    'timeline': const <Map<String, dynamic>>[],
    'timeline_truncated': false,
    'conversation_summary': <String, dynamic>{
      'id': 'conv-$reportId',
      'status': 'read_only',
      'total_messages_count': 2,
      'deleted_messages_count': 1,
      'has_messages': true,
    },
  });
}

AdminUserReportMessagesPage _messagesFor(
  String reportId, {
  List<String> msgIds = const ['msg-2'],
  bool hasMore = false,
}) {
  return AdminUserReportMessagesPage.fromJson(<String, dynamic>{
    'report_id': reportId,
    'conversation_id': 'conv-$reportId',
    'conversation_status': 'read_only',
    'has_conversation': true,
    'lookback_days': 30,
    'window_start': '2026-11-20T10:00:00Z',
    'window_end': '2026-12-20T12:00:00Z',
    'window_end_source': 'now',
    'report_age_exceeds_30_days': false,
    'has_messages_outside_lookback': false,
    'has_messages_after_window_end': false,
    'window_disclosure': null,
    'limit': 50,
    'has_more': hasMore,
    'next_before_created_at': hasMore ? '2026-12-20T09:10:00Z' : null,
    'next_before_id': hasMore ? msgIds.last : null,
    'messages': <Map<String, dynamic>>[
      for (final id in msgIds)
        <String, dynamic>{
          'id': id,
          'sender_public_id': 'LEX-BAD002',
          'sender_role': 'reported_user',
          'body_text': id == 'msg-2' ? null : 'Earlier active message',
          'is_deleted': id == 'msg-2',
          'created_at': '2026-12-20T09:10:00Z',
        },
    ],
  });
}

class FakeAdminUserReportsRepository implements AdminUserReportsRepository {
  int queueCalls = 0;
  int detailCalls = 0;
  int messagesCalls = 0;
  int startReviewCalls = 0;
  int resolveCalls = 0;

  final List<String> capturedStartReviewKeys = <String>[];
  final List<({String outcome, String notes, String? key})>
  capturedResolveCalls = [];

  Future<AdminUserReportQueuePage> Function({
    required AdminUserReportStatusFilter statusFilter,
    required AdminUserReportCategoryFilter categoryFilter,
    required AdminUserReportSortOrder sortOrder,
    required int limit,
    AdminUserReportQueueCursor? cursor,
  })?
  queueHandler;

  Future<AdminUserReportDetail> Function(String reportId)? detailHandler;
  Future<AdminUserReportMessagesPage> Function({
    required String reportId,
    required int limit,
    DateTime? beforeCreatedAt,
    String? beforeId,
  })?
  messagesHandler;
  Future<AdminStartReportReviewResult> Function({
    required String reportId,
    String? idempotencyKey,
  })?
  startReviewHandler;
  Future<AdminResolveReportResult> Function({
    required String reportId,
    required AdminUserReportOutcome outcome,
    required String resolutionNotes,
    String? idempotencyKey,
  })?
  resolveHandler;

  @override
  Future<AdminUserReportQueuePage> fetchReportsQueue({
    AdminUserReportStatusFilter statusFilter =
        AdminUserReportStatusFilter.active,
    AdminUserReportCategoryFilter categoryFilter =
        AdminUserReportCategoryFilter.all,
    AdminUserReportSortOrder sortOrder = AdminUserReportSortOrder.priorityDesc,
    int limit = 25,
    AdminUserReportQueueCursor? cursor,
  }) async {
    queueCalls++;
    if (queueHandler != null) {
      return queueHandler!(
        statusFilter: statusFilter,
        categoryFilter: categoryFilter,
        sortOrder: sortOrder,
        limit: limit,
        cursor: cursor,
      );
    }
    return _queuePage(
      ids: const ['rep-default'],
      statusFilter: statusFilter,
      categoryFilter: categoryFilter,
      sortOrder: sortOrder,
    );
  }

  @override
  Future<AdminUserReportDetail> fetchReportDetail(String reportId) async {
    detailCalls++;
    if (detailHandler != null) return detailHandler!(reportId);
    return _detailFor(reportId);
  }

  @override
  Future<AdminUserReportMessagesPage> fetchReportMessages({
    required String reportId,
    int limit = 50,
    DateTime? beforeCreatedAt,
    String? beforeId,
  }) async {
    messagesCalls++;
    if (messagesHandler != null) {
      return messagesHandler!(
        reportId: reportId,
        limit: limit,
        beforeCreatedAt: beforeCreatedAt,
        beforeId: beforeId,
      );
    }
    return _messagesFor(reportId);
  }

  @override
  Future<AdminStartReportReviewResult> startReportReview({
    required String reportId,
    String? idempotencyKey,
  }) async {
    startReviewCalls++;
    if (idempotencyKey != null) capturedStartReviewKeys.add(idempotencyKey);
    if (startReviewHandler != null) {
      return startReviewHandler!(
        reportId: reportId,
        idempotencyKey: idempotencyKey,
      );
    }
    return AdminStartReportReviewResult.fromJson(<String, dynamic>{
      'report_id': reportId,
      'status': 'under_review',
      'reviewed_by_admin_public_id': 'LEX-ADM999',
      'review_started_at': '2026-12-20T11:00:00Z',
    });
  }

  @override
  Future<AdminResolveReportResult> resolveReport({
    required String reportId,
    required AdminUserReportOutcome outcome,
    required String resolutionNotes,
    String? idempotencyKey,
  }) async {
    resolveCalls++;
    capturedResolveCalls.add((
      outcome: outcome.dbValue,
      notes: resolutionNotes,
      key: idempotencyKey,
    ));
    if (resolveHandler != null) {
      return resolveHandler!(
        reportId: reportId,
        outcome: outcome,
        resolutionNotes: resolutionNotes,
        idempotencyKey: idempotencyKey,
      );
    }
    return AdminResolveReportResult.fromJson(<String, dynamic>{
      'report_id': reportId,
      'status': outcome.dbValue,
      'review_started_at': '2026-12-20T10:30:00Z',
      'resolved_at': '2026-12-20T12:00:00Z',
      'reviewed_by_admin_public_id': 'LEX-ADM999',
      'resolution_notes': resolutionNotes,
      'notification_enqueued': true,
    });
  }
}

Future<void> _pumpAsync([int times = 30]) async {
  await pumpEventQueue(times: times);
}

void main() {
  group('CLS-02 Part 2 Providers, Authorization & Concurrency', () {
    test(
      'Denies Admin AAL1, Moderator AAL2, Ordinary User, and Suspended Admin with zero RPC calls',
      () async {
        final matrix =
            <
              ({
                String role,
                bool aal,
                bool active,
                ModerationAccessReason reason,
              })
            >[
              (
                role: 'admin',
                aal: false,
                active: true,
                reason: ModerationAccessReason.mfaRequired,
              ),
              (
                role: 'moderator',
                aal: true,
                active: true,
                reason: ModerationAccessReason.authorized,
              ),
              (
                role: 'user',
                aal: true,
                active: true,
                reason: ModerationAccessReason.notModerator,
              ),
              (
                role: 'admin',
                aal: true,
                active: false,
                reason: ModerationAccessReason.accountInactive,
              ),
            ];

        for (final entry in matrix) {
          final authRepo = FakeAuthRepository(
            initialSession: _jwtSession(
              userId: 'u-${entry.role}',
              aal: entry.aal ? 'aal2' : 'aal1',
            ),
          );
          final identityRepo = FakeIdentityRepository(
            initialIdentity: FakeIdentityRepository.createDefaultIdentity(
              platformUserId: 'pu-${entry.role}',
              publicId: 'LEX-TST001',
              profileCompleted: true,
              displayName: 'Test',
              preferredCity: 'Bengaluru',
            ),
          );
          final modRepo = FakeModerationRepository(
            initialCapabilities: _cap(
              role: entry.role,
              aalVerified: entry.aal,
              isActive: entry.active,
              reason: entry.reason,
            ),
          );
          final reportsRepo = FakeAdminUserReportsRepository();

          final container = ProviderContainer(
            overrides: [
              authRepositoryProvider.overrideWithValue(authRepo),
              identityRepositoryProvider.overrideWithValue(identityRepo),
              moderationRepositoryProvider.overrideWithValue(modRepo),
              adminUserReportsRepositoryProvider.overrideWithValue(reportsRepo),
            ],
          );
          final capSub = container.listen(
            moderationCapabilityProvider,
            (_, _) {},
          );
          final qSub = container.listen(
            adminUserReportsQueueProvider,
            (_, _) {},
          );
          final dSub = container.listen(
            adminUserReportDetailProvider,
            (_, _) {},
          );
          await _pumpAsync();

          await container
              .read(adminUserReportDetailProvider.notifier)
              .loadReport('rep-1');
          expect(reportsRepo.queueCalls, 0);
          expect(reportsRepo.detailCalls, 0);
          expect(reportsRepo.messagesCalls, 0);
          expect(
            container.read(adminUserReportDetailProvider).errorCode,
            'forbidden_admin_only',
          );

          capSub.close();
          qSub.close();
          dSub.close();
          container.dispose();
          await authRepo.dispose();
        }
      },
    );

    test(
      'Admin AAL2 loads queue, paginates once without duplicate concurrent requests, and clears cache on revocation',
      () async {
        final aal2 = _jwtSession(userId: 'admin-1', aal: 'aal2', suffix: 's1');
        final authRepo = FakeAuthRepository(initialSession: aal2);
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            platformUserId: 'pu-admin-1',
            publicId: 'LEX-ADM001',
            profileCompleted: true,
            displayName: 'Admin One',
            preferredCity: 'Bengaluru',
          ),
        );
        final modRepo = FakeModerationRepository(
          initialCapabilities: _cap(
            role: 'admin',
            aalVerified: true,
            isActive: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        final reportsRepo = FakeAdminUserReportsRepository();
        final slowPage2Completer = Completer<AdminUserReportQueuePage>();
        reportsRepo.queueHandler =
            ({
              required statusFilter,
              required categoryFilter,
              required sortOrder,
              required limit,
              cursor,
            }) async {
              if (cursor == null) {
                return _queuePage(
                  ids: const ['rep-1'],
                  statusFilter: statusFilter,
                  categoryFilter: categoryFilter,
                  sortOrder: sortOrder,
                  hasMore: true,
                );
              }
              return slowPage2Completer.future;
            };

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            moderationRepositoryProvider.overrideWithValue(modRepo),
            adminUserReportsRepositoryProvider.overrideWithValue(reportsRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final qSub = container.listen(adminUserReportsQueueProvider, (_, _) {});
        final dSub = container.listen(adminUserReportDetailProvider, (_, _) {});
        addTearDown(qSub.close);
        addTearDown(dSub.close);
        await _pumpAsync();

        expect(
          container.read(adminUserReportsQueueProvider).items.map((i) => i.id),
          ['rep-1'],
        );
        expect(reportsRepo.queueCalls, 1);

        // Concurrent loadNextPage calls deduplicate while page 2 is in flight
        final f1 = container
            .read(adminUserReportsQueueProvider.notifier)
            .loadNextPage();
        final f2 = container
            .read(adminUserReportsQueueProvider.notifier)
            .loadNextPage();
        expect(reportsRepo.queueCalls, 2);
        slowPage2Completer.complete(
          _queuePage(
            ids: const ['rep-2'],
            statusFilter: AdminUserReportStatusFilter.active,
            categoryFilter: AdminUserReportCategoryFilter.all,
            sortOrder: AdminUserReportSortOrder.priorityDesc,
            hasMore: false,
          ),
        );
        await Future.wait([f1, f2]);
        expect(
          container.read(adminUserReportsQueueProvider).items.map((i) => i.id),
          ['rep-1', 'rep-2'],
        );

        // Load detail + messages
        await container
            .read(adminUserReportDetailProvider.notifier)
            .loadReport('rep-1');
        expect(
          container.read(adminUserReportDetailProvider).detail?.report.id,
          'rep-1',
        );
        expect(
          container.read(adminUserReportDetailProvider).messages,
          hasLength(1),
        );

        // Server revokes admin (`FORBIDDEN_ADMIN_ONLY`) on next action -> clears cached items, detail, & messages
        reportsRepo.detailHandler = (_) async {
          throw const AuthFailureException(
            'Active administrator authorization (AAL2) is required to triage user reports.',
            code: 'forbidden_admin_only',
          );
        };
        await container
            .read(adminUserReportDetailProvider.notifier)
            .loadReport('rep-1', isRefresh: true);
        expect(
          container.read(moderationCapabilityProvider).capabilities.isAdmin,
          isFalse,
        );
        expect(container.read(adminUserReportDetailProvider).detail, isNull);
        expect(container.read(adminUserReportDetailProvider).messages, isEmpty);
        expect(container.read(adminUserReportsQueueProvider).items, isEmpty);
      },
    );

    test(
      'Resolution idempotency reuses key on network retry, rotates on parameter change, and handles notification_enqueued=false',
      () async {
        final aal2 = _jwtSession(userId: 'admin-2', aal: 'aal2', suffix: 's2');
        final authRepo = FakeAuthRepository(initialSession: aal2);
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            platformUserId: 'pu-admin-2',
            publicId: 'LEX-ADM002',
            profileCompleted: true,
            displayName: 'Admin Two',
            preferredCity: 'Bengaluru',
          ),
        );
        final modRepo = FakeModerationRepository(
          initialCapabilities: _cap(
            role: 'admin',
            aalVerified: true,
            isActive: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        final reportsRepo = FakeAdminUserReportsRepository();

        var attempt = 0;
        var resolvedInDb = false;
        reportsRepo.detailHandler = (id) async => _detailFor(
          id,
          status: resolvedInDb ? 'resolved_action_taken' : 'under_review',
        );
        reportsRepo.resolveHandler =
            ({
              required reportId,
              required outcome,
              required resolutionNotes,
              idempotencyKey,
            }) async {
              attempt++;
              if (attempt == 1) {
                throw const NetworkException('Timeout', code: 'timeout');
              }
              resolvedInDb = true;
              return AdminResolveReportResult.fromJson(<String, dynamic>{
                'report_id': reportId,
                'status': outcome.dbValue,
                'review_started_at': '2026-12-20T10:30:00Z',
                'resolved_at': '2026-12-20T12:00:00Z',
                'reviewed_by_admin_public_id': 'LEX-ADM002',
                'resolution_notes': resolutionNotes,
                'notification_enqueued': false,
              });
            };

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            moderationRepositoryProvider.overrideWithValue(modRepo),
            adminUserReportsRepositoryProvider.overrideWithValue(reportsRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final qSub = container.listen(adminUserReportsQueueProvider, (_, _) {});
        final dSub = container.listen(adminUserReportDetailProvider, (_, _) {});
        addTearDown(qSub.close);
        addTearDown(dSub.close);
        await _pumpAsync();

        await container
            .read(adminUserReportDetailProvider.notifier)
            .loadReport('rep-idem');
        final queueBefore = reportsRepo.queueCalls;

        final ok1 = await container
            .read(adminUserReportDetailProvider.notifier)
            .resolveReport(
              reportId: 'rep-idem',
              outcome: AdminUserReportOutcome.resolvedActionTaken,
              resolutionNotes:
                  'Verified fraudulent attempt in scoped messages.',
            );
        expect(ok1, isFalse);

        final ok2 = await container
            .read(adminUserReportDetailProvider.notifier)
            .resolveReport(
              reportId: 'rep-idem',
              outcome: AdminUserReportOutcome.resolvedActionTaken,
              resolutionNotes:
                  'Verified fraudulent attempt in scoped messages.',
            );
        expect(ok2, isTrue);
        expect(reportsRepo.capturedResolveCalls, hasLength(2));
        expect(
          reportsRepo.capturedResolveCalls[0].key,
          reportsRepo.capturedResolveCalls[1].key,
        );

        // Changing parameters while an ambiguous-failure key is still cached
        // rotates the idempotency key rather than reusing the previous key.
        resolvedInDb = false;
        await container
            .read(adminUserReportDetailProvider.notifier)
            .loadReport('rep-idem', isRefresh: true);
        attempt =
            0; // force next attempt to fail transiently with a fresh cached key
        final okFail3 = await container
            .read(adminUserReportDetailProvider.notifier)
            .resolveReport(
              reportId: 'rep-idem',
              outcome: AdminUserReportOutcome.resolvedActionTaken,
              resolutionNotes:
                  'First wording before parameter change rotation.',
            );
        expect(okFail3, isFalse);

        final ok4 = await container
            .read(adminUserReportDetailProvider.notifier)
            .resolveReport(
              reportId: 'rep-idem',
              outcome: AdminUserReportOutcome.resolvedDismissed,
              resolutionNotes:
                  'Re-evaluated scoped context; insufficient evidence for sanction.',
            );
        expect(ok4, isTrue);
        expect(reportsRepo.capturedResolveCalls, hasLength(4));
        expect(
          reportsRepo.capturedResolveCalls[3].key,
          isNot(reportsRepo.capturedResolveCalls[2].key),
        );
        // Queue & detail refreshed cleanly after resolution
        expect(reportsRepo.queueCalls, greaterThan(queueBefore));
        expect(
          container
              .read(adminUserReportDetailProvider)
              .lastNotificationEnqueued,
          isFalse,
        );
        expect(
          container.read(adminUserReportDetailProvider).actionSuccessMessage,
          contains('Notification outbox enqueue failed cleanly'),
        );
      },
    );

    test(
      'Token refresh session downgrade to AAL1 clears cached report detail & messages immediately',
      () async {
        final aal2 = _jwtSession(userId: 'admin-3', aal: 'aal2', suffix: 'v2');
        final authRepo = FakeAuthRepository(initialSession: aal2);
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            platformUserId: 'pu-admin-3',
            publicId: 'LEX-ADM003',
            profileCompleted: true,
            displayName: 'Admin Three',
            preferredCity: 'Bengaluru',
          ),
        );
        final modRepo = FakeModerationRepository(
          initialCapabilities: _cap(
            role: 'admin',
            aalVerified: true,
            isActive: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        final reportsRepo = FakeAdminUserReportsRepository();

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            moderationRepositoryProvider.overrideWithValue(modRepo),
            adminUserReportsRepositoryProvider.overrideWithValue(reportsRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final qSub = container.listen(adminUserReportsQueueProvider, (_, _) {});
        final dSub = container.listen(adminUserReportDetailProvider, (_, _) {});
        addTearDown(qSub.close);
        addTearDown(dSub.close);
        await _pumpAsync();

        await container
            .read(adminUserReportDetailProvider.notifier)
            .loadReport('rep-secret');
        expect(
          container.read(adminUserReportDetailProvider).messages,
          isNotEmpty,
        );

        // Simulate token refresh returning AAL1
        modRepo.capabilities = _cap(
          role: 'admin',
          aalVerified: false,
          isActive: true,
          reason: ModerationAccessReason.mfaRequired,
        );
        final aal1 = _jwtSession(userId: 'admin-3', aal: 'aal1', suffix: 'v3');
        authRepo.initialSession = aal1;
        authRepo.controller.add(
          AuthState(AuthChangeEvent.tokenRefreshed, aal1),
        );
        await _pumpAsync();

        expect(
          container.read(moderationCapabilityProvider).capabilities.isAdmin,
          isFalse,
        );
        expect(container.read(adminUserReportsQueueProvider).items, isEmpty);
        expect(container.read(adminUserReportDetailProvider).detail, isNull);
        expect(container.read(adminUserReportDetailProvider).messages, isEmpty);
      },
    );

    test(
      'Queue startReview sets isBusy, blocks duplicate calls, and clears startingReviewReportIds even across concurrent refresh',
      () async {
        final aal2 = _jwtSession(userId: 'admin-sr', aal: 'aal2', suffix: 'sr');
        final authRepo = FakeAuthRepository(initialSession: aal2);
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            platformUserId: 'pu-admin-sr',
            publicId: 'LEX-ADMSR',
            profileCompleted: true,
            displayName: 'Admin SR',
            preferredCity: 'Bengaluru',
          ),
        );
        final modRepo = FakeModerationRepository(
          initialCapabilities: _cap(
            role: 'admin',
            aalVerified: true,
            isActive: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        final reportsRepo = FakeAdminUserReportsRepository();
        final startCompleter = Completer<AdminStartReportReviewResult>();
        reportsRepo.startReviewHandler =
            ({required reportId, idempotencyKey}) => startCompleter.future;

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            moderationRepositoryProvider.overrideWithValue(modRepo),
            adminUserReportsRepositoryProvider.overrideWithValue(reportsRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final qSub = container.listen(adminUserReportsQueueProvider, (_, _) {});
        final dSub = container.listen(adminUserReportDetailProvider, (_, _) {});
        addTearDown(qSub.close);
        addTearDown(dSub.close);
        await _pumpAsync();

        final f1 = container
            .read(adminUserReportsQueueProvider.notifier)
            .startReview('rep-default');
        expect(
          container
              .read(adminUserReportsQueueProvider)
              .isStartingReview('rep-default'),
          isTrue,
        );
        expect(container.read(adminUserReportsQueueProvider).isBusy, isTrue);

        // Duplicate tap while in flight is ignored
        final fDup = await container
            .read(adminUserReportsQueueProvider.notifier)
            .startReview('rep-default');
        expect(fDup, isNull);
        expect(reportsRepo.startReviewCalls, 1);

        // Concurrent refresh bumps generation while startReview is still in flight
        await container.read(adminUserReportsQueueProvider.notifier).refresh();
        expect(
          container.read(adminUserReportsQueueProvider).startingReviewReportIds,
          contains('rep-default'),
        );

        final queueCallsBeforeComplete = reportsRepo.queueCalls;
        startCompleter.complete(
          AdminStartReportReviewResult.fromJson(<String, dynamic>{
            'report_id': 'rep-default',
            'status': 'under_review',
            'reviewed_by_admin_public_id': 'LEX-ADMSR',
            'review_started_at': '2026-12-20T11:00:00Z',
          }),
        );
        final res = await f1;
        expect(res, isNotNull);
        expect(
          container.read(adminUserReportsQueueProvider).startingReviewReportIds,
          isEmpty,
        );
        expect(container.read(adminUserReportsQueueProvider).isBusy, isFalse);
        expect(reportsRepo.queueCalls, greaterThan(queueCallsBeforeComplete));
      },
    );

    test(
      'Detail startReview, conflict refresh, duplicate resolveReport guard, and loadOlderMessages / reloadMessages work safely',
      () async {
        final aal2 = _jwtSession(userId: 'admin-dt', aal: 'aal2', suffix: 'dt');
        final authRepo = FakeAuthRepository(initialSession: aal2);
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            platformUserId: 'pu-admin-dt',
            publicId: 'LEX-ADMDT',
            profileCompleted: true,
            displayName: 'Admin DT',
            preferredCity: 'Bengaluru',
          ),
        );
        final modRepo = FakeModerationRepository(
          initialCapabilities: _cap(
            role: 'admin',
            aalVerified: true,
            isActive: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        final reportsRepo = FakeAdminUserReportsRepository();
        var msgCall = 0;
        reportsRepo.messagesHandler =
            ({
              required reportId,
              required limit,
              beforeCreatedAt,
              beforeId,
            }) async {
              msgCall++;
              if (beforeId == null) {
                return _messagesFor(
                  reportId,
                  msgIds: const ['msg-2'],
                  hasMore: true,
                );
              }
              return _messagesFor(
                reportId,
                msgIds: const ['msg-2', 'msg-1'],
                hasMore: false,
              );
            };

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            moderationRepositoryProvider.overrideWithValue(modRepo),
            adminUserReportsRepositoryProvider.overrideWithValue(reportsRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final qSub = container.listen(adminUserReportsQueueProvider, (_, _) {});
        final dSub = container.listen(adminUserReportDetailProvider, (_, _) {});
        addTearDown(qSub.close);
        addTearDown(dSub.close);
        await _pumpAsync();

        await container
            .read(adminUserReportDetailProvider.notifier)
            .loadReport('rep-dt');
        expect(
          container
              .read(adminUserReportDetailProvider)
              .messages
              .map((m) => m.id),
          ['msg-2'],
        );

        await container
            .read(adminUserReportDetailProvider.notifier)
            .loadOlderMessages();
        expect(
          container
              .read(adminUserReportDetailProvider)
              .messages
              .map((m) => m.id),
          ['msg-2', 'msg-1'],
        );

        await container
            .read(adminUserReportDetailProvider.notifier)
            .reloadMessages();
        expect(msgCall, 3);
        expect(
          container
              .read(adminUserReportDetailProvider)
              .messages
              .map((m) => m.id),
          ['msg-2'],
        );

        // Detail startReview happy path
        final started = await container
            .read(adminUserReportDetailProvider.notifier)
            .startReview('rep-dt');
        expect(started, isTrue);
        expect(
          container.read(adminUserReportDetailProvider).actionSuccessMessage,
          contains('under review'),
        );

        // Stale conflict refreshes queue & detail while keeping conflict error
        reportsRepo.startReviewHandler =
            ({required reportId, idempotencyKey}) async {
              throw const ValidationException(
                'Report is already resolved.',
                code: 'report_already_resolved',
              );
            };
        final detailBeforeConflict = reportsRepo.detailCalls;
        final conflictStarted = await container
            .read(adminUserReportDetailProvider.notifier)
            .startReview('rep-dt');
        expect(conflictStarted, isFalse);
        expect(reportsRepo.detailCalls, greaterThan(detailBeforeConflict));
        expect(
          container.read(adminUserReportDetailProvider).actionErrorCode,
          'report_already_resolved',
        );

        // Duplicate concurrent resolveReport submission is blocked
        final resolveCompleter = Completer<AdminResolveReportResult>();
        reportsRepo.resolveHandler =
            ({
              required reportId,
              required outcome,
              required resolutionNotes,
              idempotencyKey,
            }) => resolveCompleter.future;

        final r1 = container
            .read(adminUserReportDetailProvider.notifier)
            .resolveReport(
              reportId: 'rep-dt',
              outcome: AdminUserReportOutcome.resolvedActionTaken,
              resolutionNotes: 'Substantiated evidence in chat.',
            );
        final r2 = await container
            .read(adminUserReportDetailProvider.notifier)
            .resolveReport(
              reportId: 'rep-dt',
              outcome: AdminUserReportOutcome.resolvedActionTaken,
              resolutionNotes: 'Substantiated evidence in chat.',
            );
        expect(r2, isFalse);
        expect(reportsRepo.resolveCalls, 1);

        resolveCompleter.complete(
          AdminResolveReportResult.fromJson(<String, dynamic>{
            'report_id': 'rep-dt',
            'status': 'resolved_action_taken',
            'review_started_at': '2026-12-20T10:30:00Z',
            'resolved_at': '2026-12-20T12:00:00Z',
            'reviewed_by_admin_public_id': 'LEX-ADMDT',
            'resolution_notes': 'Substantiated evidence in chat.',
            'notification_enqueued': true,
          }),
        );
        expect(await r1, isTrue);
      },
    );

    test(
      'Late in-flight detail/queue responses after auth loss or switching reports are discarded',
      () async {
        final aal2 = _jwtSession(
          userId: 'admin-race',
          aal: 'aal2',
          suffix: 'rc',
        );
        final authRepo = FakeAuthRepository(initialSession: aal2);
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            platformUserId: 'pu-admin-race',
            publicId: 'LEX-ADMRAC',
            profileCompleted: true,
            displayName: 'Admin Race',
            preferredCity: 'Bengaluru',
          ),
        );
        final modRepo = FakeModerationRepository(
          initialCapabilities: _cap(
            role: 'admin',
            aalVerified: true,
            isActive: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        final reportsRepo = FakeAdminUserReportsRepository();
        final slowReportACompleter = Completer<AdminUserReportDetail>();
        reportsRepo.detailHandler = (id) async {
          if (id == 'rep-a') return slowReportACompleter.future;
          return _detailFor(id);
        };

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            moderationRepositoryProvider.overrideWithValue(modRepo),
            adminUserReportsRepositoryProvider.overrideWithValue(reportsRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final qSub = container.listen(adminUserReportsQueueProvider, (_, _) {});
        final dSub = container.listen(adminUserReportDetailProvider, (_, _) {});
        addTearDown(qSub.close);
        addTearDown(dSub.close);
        await _pumpAsync();

        // Switch quickly from rep-a to rep-b before rep-a finishes
        final loadAFuture = container
            .read(adminUserReportDetailProvider.notifier)
            .loadReport('rep-a');
        await container
            .read(adminUserReportDetailProvider.notifier)
            .loadReport('rep-b');
        expect(
          container.read(adminUserReportDetailProvider).detail?.report.id,
          'rep-b',
        );

        slowReportACompleter.complete(_detailFor('rep-a'));
        await loadAFuture;
        expect(
          container.read(adminUserReportDetailProvider).activeReportId,
          'rep-b',
        );
        expect(
          container.read(adminUserReportDetailProvider).detail?.report.id,
          'rep-b',
        );

        // Start loading rep-slow, then revoke capability to AAL1 before response resolves
        final slowAuthCompleter = Completer<AdminUserReportDetail>();
        reportsRepo.detailHandler = (_) => slowAuthCompleter.future;
        final loadSlowFuture = container
            .read(adminUserReportDetailProvider.notifier)
            .loadReport('rep-slow');

        modRepo.capabilities = _cap(
          role: 'admin',
          aalVerified: false,
          isActive: true,
          reason: ModerationAccessReason.mfaRequired,
        );
        final aal1 = _jwtSession(
          userId: 'admin-race',
          aal: 'aal1',
          suffix: 'rc2',
        );
        authRepo.initialSession = aal1;
        authRepo.controller.add(
          AuthState(AuthChangeEvent.tokenRefreshed, aal1),
        );
        await _pumpAsync();

        slowAuthCompleter.complete(_detailFor('rep-slow'));
        await loadSlowFuture;
        expect(container.read(adminUserReportDetailProvider).detail, isNull);
        expect(container.read(adminUserReportDetailProvider).messages, isEmpty);
      },
    );

    test(
      'report_access_denied sets isReportAccessDenied without setting isCapabilityAccessDenied',
      () async {
        final aal2 = _jwtSession(
          userId: 'admin-den',
          aal: 'aal2',
          suffix: 'dn',
        );
        final authRepo = FakeAuthRepository(initialSession: aal2);
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            platformUserId: 'pu-admin-den',
            publicId: 'LEX-ADMDEN',
            profileCompleted: true,
            displayName: 'Admin Den',
            preferredCity: 'Bengaluru',
          ),
        );
        final modRepo = FakeModerationRepository(
          initialCapabilities: _cap(
            role: 'admin',
            aalVerified: true,
            isActive: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        final reportsRepo = FakeAdminUserReportsRepository();
        reportsRepo.detailHandler = (_) async {
          throw const AuthFailureException(
            'Administrators cannot access reports involving themselves.',
            code: 'report_access_denied',
          );
        };

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            identityRepositoryProvider.overrideWithValue(identityRepo),
            moderationRepositoryProvider.overrideWithValue(modRepo),
            adminUserReportsRepositoryProvider.overrideWithValue(reportsRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        final qSub = container.listen(adminUserReportsQueueProvider, (_, _) {});
        final dSub = container.listen(adminUserReportDetailProvider, (_, _) {});
        addTearDown(qSub.close);
        addTearDown(dSub.close);
        await _pumpAsync();

        await container
            .read(adminUserReportDetailProvider.notifier)
            .loadReport('rep-self');
        final state = container.read(adminUserReportDetailProvider);
        expect(state.isReportAccessDenied, isTrue);
        expect(state.isCapabilityAccessDenied, isFalse);
        expect(state.isAccessDenied, isTrue);
        expect(
          container.read(moderationCapabilityProvider).capabilities.isAdmin,
          isTrue,
        );
      },
    );
  });
}
