import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/moderation/data/admin_user_reports_repository.dart';
import 'package:local_exchange/features/moderation/domain/admin_user_report_action.dart';
import 'package:local_exchange/features/moderation/domain/admin_user_report_detail.dart';
import 'package:local_exchange/features/moderation/domain/admin_user_report_messages.dart';
import 'package:local_exchange/features/moderation/domain/admin_user_report_queue.dart';
import 'package:local_exchange/features/moderation/presentation/widgets/admin_user_report_messages_card.dart';
import 'package:local_exchange/features/trust/domain/user_report.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> _validQueueItemJson({
  String id = 'rep-1',
  String category = 'suspected_fraud',
  String priority = 'high',
  int priorityRank = 1,
  String status = 'submitted',
}) {
  return <String, dynamic>{
    'id': id,
    'category': category,
    'priority': priority,
    'priority_rank': priorityRank,
    'status': status,
    'description_preview': 'Counterparty attempted fake payment screenshot.',
    'reporter_public_id': 'LEX-REP111',
    'reported_public_id': 'LEX-BAD222',
    'allocation_id': 'alloc-1',
    'conversation_id': 'conv-1',
    'has_allocation_context': true,
    'has_conversation_context': true,
    'has_linked_dispute': false,
    'reviewed_by_me': false,
    'reviewed_by_admin_public_id': null,
    'review_started_at': null,
    'resolved_at': null,
    'created_at': '2026-12-20T10:00:00+05:30',
    'updated_at': '2026-12-20T10:05:00Z',
  };
}

Map<String, dynamic> _validDetailJson({
  String id = 'rep-1',
  bool withConversation = true,
}) {
  return <String, dynamic>{
    'report': <String, dynamic>{
      'id': id,
      'category': 'unsafe_location',
      'priority': 'high',
      'priority_rank': 1,
      'status': 'under_review',
      'description': 'Asked to move meetup away from public metro concourse.',
      'evidence_refs': <String>['session_log_1'],
      'resolution_notes': null,
      'reviewed_by_admin_public_id': 'LEX-ADM001',
      'review_started_at': '2026-12-20T11:00:00Z',
      'resolved_at': null,
      'created_at': '2026-12-20T10:00:00Z',
      'updated_at': '2026-12-20T11:00:00Z',
    },
    'reporter': <String, dynamic>{
      'public_id': 'LEX-REP111',
      'display_name': 'Reporter A',
      'preferred_city': 'Bengaluru',
      'account_status': 'active',
      'reliability_tier': 'trusted',
      'completed_exchanges_count': 7,
      'cancelled_allocations_count': 0,
      'disputed_allocations_count': 0,
    },
    'reported_user': <String, dynamic>{
      'public_id': 'LEX-BAD222',
      'display_name': 'Reported B',
      'preferred_city': 'Bengaluru',
      'account_status': 'active',
      'reliability_tier': 'new',
      'completed_exchanges_count': 1,
      'cancelled_allocations_count': 2,
      'disputed_allocations_count': 1,
      'prior_reports_count': 3,
    },
    'allocation': withConversation
        ? <String, dynamic>{
            'id': 'alloc-1',
            'match_request_id': 'req-1',
            'allocated_amount_paise': 300000,
            'status': 'disputed',
            'reserved_at': '2026-12-20T09:00:00Z',
            'completed_at': null,
            'cancelled_at': null,
            'cancellation_reason': null,
            'linked_dispute_id': 'disp-1',
            'linked_dispute_status': 'open',
          }
        : null,
    'session': withConversation
        ? <String, dynamic>{
            'id': 'sess-1',
            'status': 'agreed',
            'scheduled_meet_at': '2026-12-20T12:00:00Z',
            'agreed_location_proposal_id': 'prop-1',
            'proposals': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'prop-1',
                'status': 'approved',
                'place_name': 'Indiranagar Metro Concourse',
                'proposed_by_role': 'reporter',
                'proposed_meet_at': '2026-12-20T12:00:00Z',
                'is_public_place_attested': true,
                'responded_at': '2026-12-20T09:15:00Z',
                'created_at': '2026-12-20T09:10:00Z',
              },
            ],
          }
        : null,
    'timeline': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'ev-1',
        'event_type': 'allocation.reserved',
        'actor_role': 'system',
        'payload': <String, dynamic>{},
        'created_at': '2026-12-20T09:00:00Z',
      },
    ],
    'timeline_truncated': false,
    'conversation_summary': withConversation
        ? <String, dynamic>{
            'id': 'conv-1',
            'status': 'read_only',
            'total_messages_count': 2,
            'deleted_messages_count': 1,
            'has_messages': true,
          }
        : null,
  };
}

Map<String, dynamic> _validMessagesPageJson({
  String reportId = 'rep-1',
  bool hasMore = false,
  bool includeTamperedDeletedBody = false,
}) {
  return <String, dynamic>{
    'report_id': reportId,
    'conversation_id': 'conv-1',
    'conversation_status': 'read_only',
    'has_conversation': true,
    'lookback_days': 30,
    'window_start': '2026-11-20T10:00:00Z',
    'window_end': '2026-12-20T12:00:00Z',
    'window_end_source': 'now',
    'report_age_exceeds_30_days': false,
    'has_messages_outside_lookback': true,
    'has_messages_after_window_end': false,
    'window_disclosure':
        'Pre-window messages older than 30 days before submission are excluded and not expanded.',
    'limit': 50,
    'has_more': hasMore,
    'next_before_created_at': hasMore ? '2026-12-20T09:30:00Z' : null,
    'next_before_id': hasMore ? 'msg-1' : null,
    'messages': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'msg-2',
        'sender_public_id': 'LEX-BAD222',
        'sender_role': 'reported_user',
        'body_text': includeTamperedDeletedBody
            ? 'SECRET_SHOULD_BE_REDACTED'
            : null,
        'is_deleted': true,
        'created_at': '2026-12-20T09:40:00Z',
      },
      <String, dynamic>{
        'id': 'msg-1',
        'sender_public_id': 'LEX-REP111',
        'sender_role': 'reporter',
        'body_text': 'Meeting at metro ticket counter.',
        'is_deleted': false,
        'created_at': '2026-12-20T09:30:00Z',
      },
    ],
  };
}

void main() {
  group('CLS-02 Part 2 Domain Models & Validation', () {
    test(
      'Queue model parses server priority, UTC timestamps, and rejects appealed/malformed payloads',
      () {
        final page = AdminUserReportQueuePage.fromJson(<String, dynamic>{
          'items': <Map<String, dynamic>>[_validQueueItemJson()],
          'status_filter': 'active',
          'category_filter': 'all',
          'sort_order': 'priority_desc',
          'limit': 25,
          'has_more': true,
          'next_cursor': <String, dynamic>{
            'priority_rank': 1,
            'created_at': '2026-12-20T10:00:00+05:30',
            'id': 'rep-1',
          },
        });

        expect(page.items, hasLength(1));
        final item = page.items.first;
        expect(item.category, ReportCategory.suspectedFraud);
        expect(item.priority, AdminUserReportPriority.high);
        expect(item.priorityRank, 1);
        expect(item.createdAt.isUtc, isTrue);
        expect(item.createdAt, DateTime.utc(2026, 12, 20, 4, 30));
        expect(page.hasMore, isTrue);
        expect(page.nextCursor?.priorityRank, 1);

        // D4: appealed status/filter is unsupported and fails closed.
        expect(
          () => AdminUserReportStatusFilter.fromString('appealed'),
          throwsFormatException,
        );
        expect(
          () => AdminUserReportQueueItem.fromJson(
            _validQueueItemJson(status: 'appealed'),
          ),
          throwsFormatException,
        );

        // D5: mismatched priority vs rank fails closed.
        expect(
          () => AdminUserReportQueueItem.fromJson(
            _validQueueItemJson(priority: 'high', priorityRank: 3),
          ),
          throwsFormatException,
        );

        // Malformed pagination metadata (`has_more: true` without cursor) fails closed.
        expect(
          () => AdminUserReportQueuePage.fromJson(<String, dynamic>{
            'items': const [],
            'status_filter': 'active',
            'category_filter': 'all',
            'sort_order': 'priority_desc',
            'limit': 25,
            'has_more': true,
            'next_cursor': null,
          }),
          throwsFormatException,
        );
      },
    );

    test(
      'Detail model parses valid & no-conversation payloads and rejects missing participant blocks',
      () {
        final full = AdminUserReportDetail.fromJson(_validDetailJson());
        expect(full.hasVerifiedConversation, isTrue);
        expect(full.reportedUser.priorReportsCount, 3);
        expect(
          full.session?.proposals.single.placeName,
          'Indiranagar Metro Concourse',
        );

        final noConv = AdminUserReportDetail.fromJson(
          _validDetailJson(withConversation: false),
        );
        expect(noConv.hasVerifiedConversation, isFalse);
        expect(noConv.allocation, isNull);
        expect(noConv.conversationSummary, isNull);

        expect(
          () => AdminUserReportDetail.fromJson(const <String, dynamic>{}),
          throwsFormatException,
        );
      },
    );

    test(
      'Message model strictly redacts deleted bodyText even when malformed payload contains text',
      () {
        final page = AdminUserReportMessagesPage.fromJson(
          _validMessagesPageJson(
            hasMore: true,
            includeTamperedDeletedBody: true,
          ),
        );

        expect(page.lookbackDays, 30);
        expect(page.windowStart.isUtc, isTrue);
        expect(page.windowEnd.isUtc, isTrue);
        expect(page.hasMore, isTrue);
        expect(page.nextBeforeId, 'msg-1');

        final deletedMsg = page.messages.first;
        expect(deletedMsg.isDeleted, isTrue);
        expect(deletedMsg.bodyText, isNull);

        final activeMsg = page.messages.last;
        expect(activeMsg.isDeleted, isFalse);
        expect(activeMsg.bodyText, 'Meeting at metro ticket counter.');

        // Reject invalid lookback days != 30
        final badLookback = _validMessagesPageJson()..['lookback_days'] = 90;
        expect(
          () => AdminUserReportMessagesPage.fromJson(badLookback),
          throwsFormatException,
        );
      },
    );

    test(
      'Resolution outcomes omit appealed and note validator mirrors server rules',
      () {
        expect(AdminUserReportOutcome.values.map((o) => o.dbValue), [
          'resolved_action_taken',
          'resolved_dismissed',
        ]);
        expect(AdminUserReportOutcome.tryFromString('appealed'), isNull);
        expect(
          AdminUserReportResolveValidator.validateNotes('too short'),
          isNotNull,
        );
        expect(
          AdminUserReportResolveValidator.normalizeNotes('  ab\n\tcd\x07ef  '),
          'ab cd ef',
        );
      },
    );
  });

  group('CLS-02 Part 2 Repository Integration & Security', () {
    test(
      'Calls all five RPCs with exact parameter names and never accesses messages table directly',
      () async {
        final recordedCalls = <({String rpc, Map<String, dynamic>? params})>[];
        final repo = SupabaseAdminUserReportsRepository(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.unconfigured,
            message: 'test override',
          ),
          rpcCaller: (rpcName, params) async {
            recordedCalls.add((rpc: rpcName, params: params));
            switch (rpcName) {
              case 'get_admin_user_reports_queue':
                return <String, dynamic>{
                  'items': <Map<String, dynamic>>[_validQueueItemJson()],
                  'status_filter': 'active',
                  'category_filter': 'all',
                  'sort_order': 'priority_desc',
                  'limit': 25,
                  'has_more': false,
                  'next_cursor': null,
                };
              case 'get_admin_user_report_detail':
                return _validDetailJson();
              case 'get_admin_user_report_messages':
                return _validMessagesPageJson();
              case 'start_user_report_review':
                return <String, dynamic>{
                  'report_id': 'rep-1',
                  'status': 'under_review',
                  'reviewed_by_admin_public_id': 'LEX-ADM001',
                  'review_started_at': '2026-12-20T11:00:00Z',
                };
              case 'resolve_user_report':
                return <String, dynamic>{
                  'report_id': 'rep-1',
                  'status': 'resolved_action_taken',
                  'review_started_at': '2026-12-20T11:00:00Z',
                  'resolved_at': '2026-12-20T12:00:00Z',
                  'reviewed_by_admin_public_id': 'LEX-ADM001',
                  'resolution_notes': 'Confirmed threat in scoped chat.',
                  'notification_enqueued': true,
                };
              default:
                throw StateError('Unexpected RPC: $rpcName');
            }
          },
        );

        final cursor = AdminUserReportQueueCursor(
          priorityRank: 1,
          createdAt: DateTime.utc(2026, 12, 20, 10),
          id: 'rep-0',
        );
        await repo.fetchReportsQueue(
          statusFilter: AdminUserReportStatusFilter.active,
          categoryFilter: AdminUserReportCategoryFilter.unsafeLocation,
          sortOrder: AdminUserReportSortOrder.priorityDesc,
          limit: 25,
          cursor: cursor,
        );
        await repo.fetchReportDetail('rep-1');
        await repo.fetchReportMessages(
          reportId: 'rep-1',
          limit: 50,
          beforeCreatedAt: DateTime.utc(2026, 12, 20, 9, 30),
          beforeId: 'msg-1',
        );
        await repo.startReportReview(reportId: 'rep-1', idempotencyKey: 'k1');
        await repo.resolveReport(
          reportId: 'rep-1',
          outcome: AdminUserReportOutcome.resolvedActionTaken,
          resolutionNotes: 'Confirmed threat in scoped chat.',
          idempotencyKey: 'k2',
        );

        expect(recordedCalls.map((c) => c.rpc), [
          'get_admin_user_reports_queue',
          'get_admin_user_report_detail',
          'get_admin_user_report_messages',
          'start_user_report_review',
          'resolve_user_report',
        ]);
        expect(recordedCalls[0].params, <String, dynamic>{
          'p_status_filter': 'active',
          'p_category_filter': 'unsafe_location',
          'p_sort_order': 'priority_desc',
          'p_limit': 25,
          'p_cursor_priority_rank': 1,
          'p_cursor_created_at': '2026-12-20T10:00:00.000Z',
          'p_cursor_id': 'rep-0',
        });
        expect(recordedCalls[1].params, <String, dynamic>{
          'p_report_id': 'rep-1',
        });
        expect(recordedCalls[2].params, <String, dynamic>{
          'p_report_id': 'rep-1',
          'p_limit': 50,
          'p_before_created_at': '2026-12-20T09:30:00.000Z',
          'p_before_id': 'msg-1',
        });
        expect(recordedCalls[3].params, <String, dynamic>{
          'p_report_id': 'rep-1',
          'p_idempotency_key': 'k1',
        });
        expect(recordedCalls[4].params, <String, dynamic>{
          'p_report_id': 'rep-1',
          'p_outcome': 'resolved_action_taken',
          'p_resolution_notes': 'Confirmed threat in scoped chat.',
          'p_idempotency_key': 'k2',
        });
      },
    );

    test(
      'Maps all PostgreSQL CLS-02 error codes safely without leaking raw DB messages or secrets to logs',
      () async {
        final logs = <String>[];
        final origDebugPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) logs.add(message);
        };
        addTearDown(() => debugPrint = origDebugPrint);

        final repo = SupabaseAdminUserReportsRepository(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.unconfigured,
            message: 'test',
          ),
        );

        final cases = <(String msg, String? pgCode, Type type, String appCode)>[
          (
            'FORBIDDEN_ADMIN_ONLY: Only active admins SECRET_BODY_LEAK',
            '42501',
            AuthFailureException,
            'forbidden_admin_only',
          ),
          (
            'REPORT_ACCESS_DENIED: Not accessible',
            '42501',
            AuthFailureException,
            'report_access_denied',
          ),
          (
            'MFA_REQUIRED: aal2 needed',
            '42501',
            AuthFailureException,
            'mfa_required',
          ),
          (
            'ACCOUNT_SUSPENDED: inactive',
            '42501',
            AuthFailureException,
            'account_suspended',
          ),
          (
            'UNAUTHORIZED: login',
            '42501',
            AuthFailureException,
            'unauthorized',
          ),
          ('JWT expired', 'PGRST301', AuthFailureException, 'session_expired'),
          (
            'REPORT_ALREADY_IN_REVIEW: other admin',
            '55000',
            ValidationException,
            'report_already_in_review',
          ),
          (
            'REPORT_ALREADY_RESOLVED: closed',
            '55000',
            ValidationException,
            'report_already_resolved',
          ),
          (
            'CONCURRENT_REPORT_MODIFICATION: race',
            '55000',
            ValidationException,
            'concurrent_report_modification',
          ),
          (
            'INVALID_CURSOR: bad rank',
            '22023',
            ValidationException,
            'invalid_cursor',
          ),
          (
            'INVALID_REPORT_FILTER: appealed unsupported',
            '22023',
            ValidationException,
            'invalid_report_filter',
          ),
          (
            'INVALID_RESOLUTION_OUTCOME: bad outcome',
            '22023',
            ValidationException,
            'invalid_resolution_outcome',
          ),
          (
            'INVALID_RESOLUTION_NOTES: short',
            '22023',
            ValidationException,
            'invalid_resolution_notes',
          ),
          (
            'IDEMPOTENCY_CONFLICT: mismatch',
            '23505',
            ValidationException,
            'idempotency_conflict',
          ),
        ];

        for (final entry in cases) {
          final mapped = repo.mapPostgrestError(
            PostgrestException(message: entry.$1, code: entry.$2),
          );
          expect(mapped.runtimeType, entry.$3);
          expect(mapped.code, entry.$4);
          expect(mapped.message, isNot(contains('SECRET_BODY_LEAK')));
        }

        // Verify runtime exception logging redacts any message body / secrets in thrown errors
        final failingRepo = SupabaseAdminUserReportsRepository(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.unconfigured,
            message: 'test',
          ),
          rpcCaller: (_, _) async {
            throw const PostgrestException(
              message: 'FORBIDDEN_ADMIN_ONLY: SECRET_MESSAGE_TEXT_DO_NOT_LOG',
              code: '42501',
            );
          },
        );
        await expectLater(
          () => failingRepo.fetchReportMessages(reportId: 'rep-1'),
          throwsA(
            isA<AuthFailureException>().having(
              (e) => e.code,
              'code',
              'forbidden_admin_only',
            ),
          ),
        );
        expect(
          logs.any((l) => l.contains('SECRET_MESSAGE_TEXT_DO_NOT_LOG')),
          isFalse,
        );

        // Network, timeout, and malformed payloads
        final timeoutRepo = SupabaseAdminUserReportsRepository(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.unconfigured,
            message: 'test',
          ),
          rpcCaller: (_, _) async => throw TimeoutException('timeout'),
        );
        await expectLater(
          () => timeoutRepo.fetchReportsQueue(),
          throwsA(
            isA<NetworkException>().having((e) => e.code, 'code', 'timeout'),
          ),
        );

        final socketRepo = SupabaseAdminUserReportsRepository(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.unconfigured,
            message: 'test',
          ),
          rpcCaller: (_, _) async => throw const SocketException('offline'),
        );
        await expectLater(
          () => socketRepo.fetchReportDetail('rep-1'),
          throwsA(
            isA<NetworkException>().having(
              (e) => e.code,
              'code',
              'network_error',
            ),
          ),
        );

        final malformedRepo = SupabaseAdminUserReportsRepository(
          bootstrapResult: const SupabaseBootstrapResult(
            status: SupabaseBootstrapStatus.unconfigured,
            message: 'test',
          ),
          rpcCaller: (_, _) async => 'not_a_json_object',
        );
        await expectLater(
          () => malformedRepo.fetchReportsQueue(),
          throwsA(
            isA<UnexpectedAppException>().having(
              (e) => e.code,
              'code',
              'invalid_payload',
            ),
          ),
        );
      },
    );

    test(
      'formatAdminReportUtcTimestamp formats the same instant in UTC regardless of source offset',
      () {
        final utcInstant = DateTime.utc(2026, 12, 20, 10, 0, 15);
        final istParsed = DateTime.parse('2026-12-20T15:30:15+05:30');
        final estParsed = DateTime.parse('2026-12-20T06:00:15-04:00');
        final localWithOffset = DateTime(2026, 12, 20, 15, 30, 15);

        expect(
          formatAdminReportUtcTimestamp(utcInstant),
          '2026-12-20 10:00 UTC',
        );
        expect(
          formatAdminReportUtcTimestamp(istParsed),
          '2026-12-20 10:00 UTC',
        );
        expect(
          formatAdminReportUtcTimestamp(estParsed),
          '2026-12-20 10:00 UTC',
        );
        expect(
          formatAdminReportUtcTimestamp(istParsed, includeSeconds: true),
          '2026-12-20 10:00:15 UTC',
        );
        expect(
          formatAdminReportUtcTimestamp(estParsed, includeUtcSuffix: false),
          '2026-12-20 10:00',
        );
        expect(
          formatAdminReportUtcTimestamp(localWithOffset),
          formatAdminReportUtcTimestamp(localWithOffset.toUtc()),
        );
        expect(formatAdminReportUtcTimestamp(null), '—');
      },
    );
  });
}
