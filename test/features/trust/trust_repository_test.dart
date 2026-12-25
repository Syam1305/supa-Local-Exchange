import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/trust/data/trust_repository.dart';
import 'package:local_exchange/features/trust/domain/user_report.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const unconfiguredBootstrap = SupabaseBootstrapResult(
    status: SupabaseBootstrapStatus.unconfigured,
    message: 'test',
  );

  group('SupabaseTrustRepository', () {
    test(
      'successful block parses response and forwards sanitized params',
      () async {
        String? calledRpc;
        Map<String, dynamic>? calledParams;
        final repo = SupabaseTrustRepository(
          bootstrapResult: unconfiguredBootstrap,
          hasAuthenticatedUserOverride: true,
          rpcCaller: (rpcName, params) async {
            calledRpc = rpcName;
            calledParams = params;
            return <String, dynamic>{
              'block_id': '11111111-1111-4111-8111-111111111111',
              'blocked_public_id': 'LEX-234567',
              'blocked_display_name': 'Kiran R',
              'reason': 'Spam messages',
              'created_at': '2026-12-22T10:00:00Z',
            };
          },
        );

        final result = await repo.blockCounterparty(
          counterpartyPublicId: ' lex-234567 ',
          reason: '  Spam\nmessages  ',
          idempotencyKey: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        );

        expect(calledRpc, 'block_counterparty');
        expect(calledParams?['p_counterparty_public_id'], 'LEX-234567');
        expect(calledParams?['p_reason'], 'Spam messages');
        expect(
          calledParams?['p_idempotency_key'],
          'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        );
        expect(result.blockedPublicId, 'LEX-234567');
        expect(result.blockedDisplayName, 'Kiran R');
        expect(result.reason, 'Spam messages');
      },
    );

    test('successful unblock parses active and idempotent responses', () async {
      var callCount = 0;
      final repo = SupabaseTrustRepository(
        bootstrapResult: unconfiguredBootstrap,
        hasAuthenticatedUserOverride: true,
        rpcCaller: (rpcName, params) async {
          expect(rpcName, 'unblock_counterparty');
          expect(params?['p_counterparty_public_id'], 'LEX-234567');
          callCount++;
          if (callCount == 1) {
            return <String, dynamic>{
              'unblocked': true,
              'already_unblocked': false,
              'block_id': '11111111-1111-4111-8111-111111111111',
              'counterparty_public_id': 'LEX-234567',
            };
          }
          return <String, dynamic>{
            'unblocked': false,
            'already_unblocked': true,
            'block_id': null,
            'counterparty_public_id': 'LEX-234567',
          };
        },
      );

      final first = await repo.unblockCounterparty(
        counterpartyPublicId: 'lex-234567',
      );
      final second = await repo.unblockCounterparty(
        counterpartyPublicId: 'LEX-234567',
      );

      expect(first.unblocked, isTrue);
      expect(first.alreadyUnblocked, isFalse);
      expect(second.unblocked, isFalse);
      expect(second.alreadyUnblocked, isTrue);
      expect(second.blockId, isNull);
    });

    test('empty and populated blocked-users responses parse safely', () async {
      var returnEmpty = true;
      final repo = SupabaseTrustRepository(
        bootstrapResult: unconfiguredBootstrap,
        hasAuthenticatedUserOverride: true,
        rpcCaller: (rpcName, params) async {
          expect(rpcName, 'get_my_blocked_users');
          expect(params, isNull);
          if (returnEmpty) return const <dynamic>[];
          return <dynamic>[
            <String, dynamic>{
              'block_id': '22222222-2222-4222-8222-222222222222',
              'blocked_public_id': 'LEX-345678',
              'blocked_display_name': '',
              'reason': null,
              'created_at': '2026-12-22T11:00:00Z',
            },
          ];
        },
      );

      final emptyList = await repo.fetchBlockedUsers();
      expect(emptyList, isEmpty);

      returnEmpty = false;
      final populated = await repo.fetchBlockedUsers();
      expect(populated, hasLength(1));
      expect(populated.first.blockedPublicId, 'LEX-345678');
      expect(populated.first.blockedDisplayName, 'LocalExchange Peer');
      expect(populated.first.reason, isNull);
    });

    test(
      'successful report supports all 6 categories, forces empty evidence, and parses submitted reports',
      () async {
        final capturedLogs = <String>[];
        final prevDebugPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) capturedLogs.add(message);
        };
        addTearDown(() => debugPrint = prevDebugPrint);

        final calledCategories = <String>[];
        final repo = SupabaseTrustRepository(
          bootstrapResult: unconfiguredBootstrap,
          hasAuthenticatedUserOverride: true,
          rpcCaller: (rpcName, params) async {
            if (rpcName == 'submit_counterparty_report') {
              expect(params?['p_reported_public_id'], 'LEX-456789');
              expect(
                params?['p_allocation_id'],
                '33333333-3333-4333-8333-333333333333',
              );
              expect(
                params?['p_conversation_id'],
                '44444444-4444-4444-8444-444444444444',
              );
              expect(params?['p_evidence_refs'], isEmpty);
              final cat = params?['p_category'] as String;
              calledCategories.add(cat);
              return <String, dynamic>{
                'id': '55555555-5555-4555-8555-555555555555',
                'reported_public_id': 'LEX-456789',
                'allocation_id': '33333333-3333-4333-8333-333333333333',
                'conversation_id': '44444444-4444-4444-8444-444444444444',
                'category': cat,
                'status': 'submitted',
                'created_at': '2026-12-22T12:00:00Z',
              };
            }
            if (rpcName == 'get_my_submitted_reports') {
              return <dynamic>[
                <String, dynamic>{
                  'id': '55555555-5555-4555-8555-555555555555',
                  'reported_public_id': 'LEX-456789',
                  'allocation_id': '33333333-3333-4333-8333-333333333333',
                  'conversation_id': '44444444-4444-4444-8444-444444444444',
                  'category': 'no_show',
                  'status': 'submitted',
                  'description_preview': 'Peer did not arrive at gate',
                  'created_at': '2026-12-22T12:00:00Z',
                  'updated_at': '2026-12-22T12:00:00Z',
                },
              ];
            }
            throw StateError('Unexpected RPC $rpcName');
          },
        );

        const secretDesc =
            'Peer did not arrive at Indiranagar gate after 20 minutes.';
        for (final category in ReportCategory.values) {
          final summary = await repo.submitCounterpartyReport(
            reportedPublicId: 'LEX-456789',
            category: category,
            description: secretDesc,
            allocationId: '33333333-3333-4333-8333-333333333333',
            conversationId: '44444444-4444-4444-8444-444444444444',
          );
          expect(summary.category, category);
          expect(summary.status, UserReportStatus.submitted);
        }

        expect(calledCategories, [
          'no_show',
          'harassment',
          'suspected_fraud',
          'unsafe_location',
          'off_platform_solicitation',
          'other',
        ]);

        final reports = await repo.fetchMySubmittedReports();
        expect(reports, hasLength(1));
        expect(reports.first.category, ReportCategory.noShow);
        expect(reports.first.descriptionPreview, 'Peer did not arrive at gate');

        for (final line in capturedLogs) {
          expect(line, isNot(contains('Indiranagar gate after 20 minutes')));
        }
      },
    );

    test(
      'invalid report response throws UnexpectedAppException(invalid_payload)',
      () async {
        final repo = SupabaseTrustRepository(
          bootstrapResult: unconfiguredBootstrap,
          hasAuthenticatedUserOverride: true,
          rpcCaller: (rpcName, _) async {
            if (rpcName == 'submit_counterparty_report') {
              return <String, dynamic>{
                'id': '',
                'reported_public_id': 'INVALID',
                'category': 'unknown_cat',
                'status': 'submitted',
                'created_at': 'not-a-date',
              };
            }
            return <String, dynamic>{'unexpected': true};
          },
        );

        await expectLater(
          () => repo.submitCounterpartyReport(
            reportedPublicId: 'LEX-456789',
            category: ReportCategory.harassment,
            description: 'Valid ten plus character description.',
            conversationId: '44444444-4444-4444-8444-444444444444',
          ),
          throwsA(
            isA<UnexpectedAppException>().having(
              (e) => e.code,
              'code',
              'invalid_payload',
            ),
          ),
        );

        await expectLater(
          () => repo.fetchMySubmittedReports(),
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

    test('client and backend validation errors map accurately', () async {
      final repo = SupabaseTrustRepository(
        bootstrapResult: unconfiguredBootstrap,
        hasAuthenticatedUserOverride: true,
        rpcCaller: (_, _) async => throw StateError('Should not execute'),
      );

      await expectLater(
        () => repo.blockCounterparty(counterpartyPublicId: 'bad-id'),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.code,
            'code',
            'invalid_public_id',
          ),
        ),
      );
      await expectLater(
        () => repo.blockCounterparty(
          counterpartyPublicId: 'LEX-234567',
          reason: 'x' * 201,
        ),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.code,
            'code',
            'invalid_reason',
          ),
        ),
      );
      await expectLater(
        () => repo.submitCounterpartyReport(
          reportedPublicId: 'LEX-234567',
          category: ReportCategory.other,
          description: 'short',
          conversationId: '44444444-4444-4444-8444-444444444444',
        ),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.code,
            'code',
            'invalid_report_description',
          ),
        ),
      );
      await expectLater(
        () => repo.submitCounterpartyReport(
          reportedPublicId: 'LEX-234567',
          category: ReportCategory.other,
          description: 'Valid report description text here.',
        ),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.code,
            'code',
            'interaction_context_required',
          ),
        ),
      );

      expect(
        repo
            .mapPostgrestError(
              const PostgrestException(
                message: 'SELF_BLOCK_NOT_ALLOWED: Cannot block self',
                code: '22023',
              ),
            )
            .code,
        'self_block_not_allowed',
      );
      expect(
        repo
            .mapPostgrestError(
              const PostgrestException(
                message: 'USER_ALREADY_BLOCKED: User is already blocked',
                code: '23505',
              ),
            )
            .code,
        'user_already_blocked',
      );
      expect(
        repo
            .mapPostgrestError(
              const PostgrestException(
                message: 'BLOCK_RATE_LIMITED: Too many requests',
                code: '54000',
              ),
            )
            .code,
        'block_rate_limited',
      );
      expect(
        repo
            .mapPostgrestError(
              const PostgrestException(
                message: 'DUPLICATE_OPEN_REPORT: Active report exists',
                code: '23505',
              ),
            )
            .code,
        'duplicate_open_report',
      );
      expect(
        repo
            .mapPostgrestError(
              const PostgrestException(
                message: 'REPORT_RATE_LIMITED: Too many reports',
                code: '54000',
              ),
            )
            .code,
        'report_rate_limited',
      );
      expect(
        repo
            .mapPostgrestError(
              const PostgrestException(
                message: 'USER_BLOCKED: Unavailable',
                code: '42501',
              ),
            )
            .code,
        'counterparty_unavailable',
      );
    });

    test('network and timeout failures map to NetworkException', () async {
      final socketRepo = SupabaseTrustRepository(
        bootstrapResult: unconfiguredBootstrap,
        hasAuthenticatedUserOverride: true,
        rpcCaller: (_, _) async => throw const SocketException('No route'),
      );
      await expectLater(
        () => socketRepo.fetchBlockedUsers(),
        throwsA(
          isA<NetworkException>().having(
            (e) => e.code,
            'code',
            'network_error',
          ),
        ),
      );

      final timeoutRepo = SupabaseTrustRepository(
        bootstrapResult: unconfiguredBootstrap,
        hasAuthenticatedUserOverride: true,
        rpcCaller: (_, _) async => throw TimeoutException('Timed out'),
      );
      await expectLater(
        () =>
            timeoutRepo.unblockCounterparty(counterpartyPublicId: 'LEX-234567'),
        throwsA(
          isA<NetworkException>().having((e) => e.code, 'code', 'timeout'),
        ),
      );
    });

    test(
      'expired auth session and JWT expiry map to AuthFailureException',
      () async {
        final signedOutRepo = SupabaseTrustRepository(
          bootstrapResult: unconfiguredBootstrap,
          hasAuthenticatedUserOverride: false,
          rpcCaller: (_, _) async => const <dynamic>[],
        );
        await expectLater(
          () => signedOutRepo.fetchBlockedUsers(),
          throwsA(
            isA<AuthFailureException>().having(
              (e) => e.code,
              'code',
              'session_expired',
            ),
          ),
        );

        final jwtExpiredRepo = SupabaseTrustRepository(
          bootstrapResult: unconfiguredBootstrap,
          hasAuthenticatedUserOverride: true,
          rpcCaller: (_, _) async => throw const PostgrestException(
            message: 'JWT expired',
            code: 'PGRST301',
          ),
        );
        await expectLater(
          () => jwtExpiredRepo.fetchMySubmittedReports(),
          throwsA(
            isA<AuthFailureException>().having(
              (e) => e.code,
              'code',
              'session_expired',
            ),
          ),
        );
      },
    );

    test('duplicate concurrent action prevention blocks double taps', () async {
      final completer = Completer<dynamic>();
      var rpcCalls = 0;
      final repo = SupabaseTrustRepository(
        bootstrapResult: unconfiguredBootstrap,
        hasAuthenticatedUserOverride: true,
        rpcCaller: (rpcName, _) {
          rpcCalls++;
          return completer.future;
        },
      );

      final firstFuture = repo.blockCounterparty(
        counterpartyPublicId: 'LEX-234567',
      );
      await expectLater(
        () => repo.blockCounterparty(counterpartyPublicId: 'LEX-234567'),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.code,
            'code',
            'duplicate_action',
          ),
        ),
      );
      expect(rpcCalls, 1);

      completer.complete(<String, dynamic>{
        'block_id': '11111111-1111-4111-8111-111111111111',
        'blocked_public_id': 'LEX-234567',
        'blocked_display_name': 'Kiran R',
        'reason': null,
        'created_at': '2026-12-22T10:00:00Z',
      });
      final res = await firstFuture;
      expect(res.blockedPublicId, 'LEX-234567');
    });
  });
}
