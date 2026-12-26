import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/app/router/route_names.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/discovery/data/discovery_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/moderation/data/admin_user_reports_repository.dart';
import 'package:local_exchange/features/moderation/data/moderation_repository.dart';
import 'package:local_exchange/features/moderation/domain/admin_user_report_detail.dart';
import 'package:local_exchange/features/moderation/domain/admin_user_report_messages.dart';
import 'package:local_exchange/features/moderation/domain/admin_user_report_queue.dart';
import 'package:local_exchange/features/moderation/domain/moderation_capability.dart';
import 'package:local_exchange/features/moderation/presentation/admin_user_report_detail_screen.dart';
import 'package:local_exchange/features/moderation/presentation/admin_user_reports_queue_screen.dart';
import 'package:local_exchange/features/moderation/presentation/widgets/admin_user_report_resolve_sheet.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../discovery/discovery_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import '../matching/matching_provider_and_flow_test.dart';
import 'admin_user_reports_provider_test.dart';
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
      'phone': '+919888880001',
      'app_metadata': <String, dynamic>{'provider': 'phone'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-12-20T00:00:00.000Z',
    },
  })!;
}

ModerationCapabilities _caps({
  required String role,
  required bool aalVerified,
  required ModerationAccessReason reason,
}) {
  final canMod =
      aalVerified &&
      (role == 'moderator' || role == 'admin') &&
      reason == ModerationAccessReason.authorized;
  final isAdmin = canMod && role == 'admin';
  return ModerationCapabilities(
    isAuthenticated: true,
    isProvisioned: true,
    isActive: true,
    accountStatus: AccountStatus.active,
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

(
  ProviderContainer,
  FakeAuthRepository,
  FakeModerationRepository,
  FakeAdminUserReportsRepository,
)
_buildApp({required Session session, required ModerationCapabilities caps}) {
  final authRepo = FakeAuthRepository(initialSession: session);
  final identityRepo = FakeIdentityRepository(
    initialIdentity: FakeIdentityRepository.createDefaultIdentity(
      platformUserId: 'pu-${session.user.id}',
      publicId: 'LEX-ADMUI1',
      profileCompleted: true,
      displayName: 'Admin UI Tester',
      preferredCity: 'Bengaluru',
    ),
  );
  final modRepo = FakeModerationRepository(
    initialCapabilities: caps,
    hasTotpFactor: true,
  );
  final reportsRepo = FakeAdminUserReportsRepository();
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(authRepo),
      identityRepositoryProvider.overrideWithValue(identityRepo),
      intentRepositoryProvider.overrideWithValue(FakeIntentRepository()),
      discoveryRepositoryProvider.overrideWithValue(FakeDiscoveryRepository()),
      matchingRepositoryProvider.overrideWithValue(FakeMatchingRepository()),
      moderationRepositoryProvider.overrideWithValue(modRepo),
      adminUserReportsRepositoryProvider.overrideWithValue(reportsRepo),
      splashDelayProvider.overrideWithValue(const Duration(milliseconds: 20)),
    ],
  );
  return (container, authRepo, modRepo, reportsRepo);
}

void main() {
  group('CLS-02 Part 2 UI, Privacy & Routing Integration', () {
    testWidgets(
      'Regular moderator AAL2 sees dispute dashboard without admin reports card and is redirected away from /moderation/reports*',
      (tester) async {
        final (container, authRepo, _, reportsRepo) = _buildApp(
          session: _jwtSession(userId: 'mod-1', aal: 'aal2', suffix: 'm1'),
          caps: _caps(
            role: 'moderator',
            aalVerified: true,
            reason: ModerationAccessReason.authorized,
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
        router.go(RouteNames.moderationPath);
        await tester.pumpAndSettle();
        expect(find.text('Moderator Identity & Status'), findsOneWidget);
        expect(find.text('Open User Reports Queue'), findsNothing);

        for (final target in [
          RouteNames.adminUserReportsPath,
          RouteNames.adminUserReportDetailPathFor('rep-denied'),
        ]) {
          router.go(target);
          await tester.pumpAndSettle();
          expect(
            router.routeInformationProvider.value.uri.path,
            RouteNames.moderationPath,
          );
        }
        expect(reportsRepo.queueCalls, 0);
        expect(reportsRepo.detailCalls, 0);
      },
    );

    testWidgets(
      'Admin AAL1 hits MFA gate when deep-linking to /moderation/reports and AAL2 step-up unlocks admin reports flow',
      (tester) async {
        final (container, authRepo, modRepo, reportsRepo) = _buildApp(
          session: _jwtSession(userId: 'adm-1', aal: 'aal1', suffix: 'a1'),
          caps: _caps(
            role: 'admin',
            aalVerified: false,
            reason: ModerationAccessReason.mfaRequired,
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
        router.go(RouteNames.adminUserReportsPath);
        await tester.pumpAndSettle();

        expect(
          router.routeInformationProvider.value.uri.path,
          RouteNames.moderationPath,
        );
        expect(find.text('MFA Verification Required (AAL2)'), findsOneWidget);
        expect(reportsRepo.queueCalls, 0);

        // Upgrade to AAL2 admin session
        modRepo.capabilities = _caps(
          role: 'admin',
          aalVerified: true,
          reason: ModerationAccessReason.authorized,
        );
        final aal2 = _jwtSession(userId: 'adm-1', aal: 'aal2', suffix: 'a2');
        authRepo.initialSession = aal2;
        authRepo.controller.add(
          AuthState(AuthChangeEvent.mfaChallengeVerified, aal2),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Open User Reports Queue'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Open User Reports Queue'), findsOneWidget);
        await tester.tap(find.text('Open User Reports Queue'));
        await tester.pumpAndSettle();

        expect(
          router
              .routerDelegate
              .currentConfiguration
              .matches
              .last
              .matchedLocation,
          RouteNames.adminUserReportsPath,
        );
        expect(find.text('Admin User Reports'), findsOneWidget);
        expect(find.text('Appealed'), findsNothing);
      },
    );

    testWidgets(
      'Queue renders empty/error states, filters, sort dropdown, and excludes Appealed',
      (tester) async {
        final (container, authRepo, _, reportsRepo) = _buildApp(
          session: _jwtSession(userId: 'adm-q', aal: 'aal2', suffix: 'aq'),
          caps: _caps(
            role: 'admin',
            aalVerified: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        reportsRepo.queueHandler =
            ({
              required statusFilter,
              required categoryFilter,
              required sortOrder,
              required limit,
              cursor,
            }) async {
              if (statusFilter == AdminUserReportStatusFilter.resolved) {
                throw const NetworkException('Offline', code: 'network_error');
              }
              if (statusFilter == AdminUserReportStatusFilter.submitted) {
                return AdminUserReportQueuePage(
                  items: const [],
                  statusFilter: statusFilter,
                  categoryFilter: categoryFilter,
                  sortOrder: sortOrder,
                  limit: limit,
                  hasMore: false,
                );
              }
              return AdminUserReportQueuePage(
                items: [
                  AdminUserReportQueueItem.fromJson(<String, dynamic>{
                    'id': 'rep-ui-1',
                    'category': 'unsafe_location',
                    'priority': 'high',
                    'priority_rank': 1,
                    'status': 'submitted',
                    'description_preview': 'Unsafe spot report.',
                    'reporter_public_id': 'LEX-REP100',
                    'reported_public_id': 'LEX-BAD200',
                    'has_allocation_context': false,
                    'has_conversation_context': true,
                    'has_linked_dispute': false,
                    'reviewed_by_me': false,
                    'created_at': '2026-12-20T10:00:00Z',
                    'updated_at': '2026-12-20T10:00:00Z',
                  }),
                ],
                statusFilter: statusFilter,
                categoryFilter: categoryFilter,
                sortOrder: sortOrder,
                limit: limit,
                hasMore: false,
              );
            };
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: AdminUserReportsQueueScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('High Priority'), findsOneWidget);
        expect(find.text('LEX-REP100'), findsNothing);
        expect(find.textContaining('Reporter: LEX-REP100'), findsOneWidget);
        expect(find.text('Appealed'), findsNothing);

        // Empty state on Submitted chip
        await tester.tap(find.widgetWithText(FilterChip, 'Submitted'));
        await tester.pumpAndSettle();
        expect(find.text('No Reports in Submitted'), findsOneWidget);

        // Error + retry state on Resolved chip
        await tester.tap(find.widgetWithText(FilterChip, 'Resolved'));
        await tester.pumpAndSettle();
        expect(find.text('Could Not Load Reports Queue'), findsOneWidget);
        expect(find.text('Try Again'), findsOneWidget);
      },
    );

    testWidgets(
      'Detail renders D2 deleted placeholder, D3/D6 window disclosure, no lookback/appeal UI, and resolve confirmation dialog',
      (tester) async {
        final (container, authRepo, _, reportsRepo) = _buildApp(
          session: _jwtSession(userId: 'adm-d', aal: 'aal2', suffix: 'ad'),
          caps: _caps(
            role: 'admin',
            aalVerified: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        reportsRepo.detailHandler = (id) async =>
            AdminUserReportDetail.fromJson(<String, dynamic>{
              'report': <String, dynamic>{
                'id': id,
                'category': 'harassment',
                'priority': 'medium',
                'priority_rank': 2,
                'status': 'under_review',
                'description': 'Verbal threats in chat.',
                'evidence_refs': const <String>[],
                'resolution_notes': null,
                'reviewed_by_admin_public_id': 'LEX-ADMUI1',
                'review_started_at': '2026-12-20T10:30:00Z',
                'resolved_at': null,
                'created_at': '2026-12-20T10:00:00Z',
                'updated_at': '2026-12-20T10:30:00Z',
              },
              'reporter': <String, dynamic>{
                'public_id': 'LEX-REP111',
                'display_name': 'Rep',
                'preferred_city': 'Bengaluru',
                'account_status': 'active',
                'reliability_tier': 'trusted',
                'completed_exchanges_count': 3,
                'cancelled_allocations_count': 0,
                'disputed_allocations_count': 0,
              },
              'reported_user': <String, dynamic>{
                'public_id': 'LEX-BAD222',
                'display_name': 'Bad',
                'preferred_city': 'Bengaluru',
                'account_status': 'active',
                'reliability_tier': 'new',
                'completed_exchanges_count': 0,
                'cancelled_allocations_count': 1,
                'disputed_allocations_count': 1,
                'prior_reports_count': 4,
              },
              'timeline': const <Map<String, dynamic>>[],
              'timeline_truncated': false,
              'conversation_summary': <String, dynamic>{
                'id': 'conv-det-1',
                'status': 'read_only',
                'total_messages_count': 2,
                'deleted_messages_count': 1,
                'has_messages': true,
              },
            });
        reportsRepo.messagesHandler =
            ({
              required reportId,
              required limit,
              beforeCreatedAt,
              beforeId,
            }) async {
              return AdminUserReportMessagesPage.fromJson(<String, dynamic>{
                'report_id': reportId,
                'conversation_id': 'conv-det-1',
                'conversation_status': 'read_only',
                'has_conversation': true,
                'lookback_days': 30,
                'window_start': '2026-11-20T10:00:00Z',
                'window_end': '2026-12-20T12:00:00Z',
                'window_end_source': 'now',
                'report_age_exceeds_30_days': true,
                'has_messages_outside_lookback': true,
                'has_messages_after_window_end': false,
                'window_disclosure':
                    'Pre-window messages older than 30 days before submission are excluded and not expanded.',
                'limit': 50,
                'has_more': false,
                'messages': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'm-del',
                    'sender_public_id': 'LEX-BAD222',
                    'sender_role': 'reported_user',
                    'body_text': 'TOP_SECRET_DELETED_TEXT',
                    'is_deleted': true,
                    'created_at': '2026-12-20T09:40:00Z',
                  },
                  <String, dynamic>{
                    'id': 'm-ok',
                    'sender_public_id': 'LEX-REP111',
                    'sender_role': 'reporter',
                    'body_text': 'Please do not threaten me.',
                    'is_deleted': false,
                    'created_at': '2026-12-20T09:30:00Z',
                  },
                ],
              });
            };
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: AdminUserReportDetailScreen(reportId: 'rep-detail-1'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Report Summary'), findsOneWidget);
        expect(find.text('Appeal'), findsNothing);

        final scrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.text('4 other report(s)'),
          200,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('4 other report(s)'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('[Message deleted by sender — content redacted]'),
          250,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Pre-window messages older than 30 days'),
          findsOneWidget,
        );
        expect(
          find.text('[Message deleted by sender — content redacted]'),
          findsOneWidget,
        );
        expect(find.text('Please do not threaten me.'), findsOneWidget);
        expect(find.text('TOP_SECRET_DELETED_TEXT'), findsNothing);

        // Scroll back up to open resolve bottom sheet and verify confirmation + no appeal option
        await tester.scrollUntilVisible(
          find.text('Resolve Report'),
          -250,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Resolve Report'));
        await tester.pumpAndSettle();

        expect(find.byType(AdminUserReportResolveSheet), findsOneWidget);
        expect(find.text('Action Taken'), findsOneWidget);
        expect(find.text('No Action Taken (Dismiss)'), findsOneWidget);
        expect(find.textContaining('Appeal'), findsNothing);

        await tester.tap(find.text('Action Taken'));
        await tester.enterText(
          find.byType(TextFormField),
          'Confirmed abusive chat behavior in scoped 30-day messages.',
        );
        await tester.ensureVisible(find.text('Submit Resolution'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Submit Resolution'));
        await tester.pumpAndSettle();

        expect(find.text('Confirm Action Taken?'), findsOneWidget);
        expect(reportsRepo.resolveCalls, 0);

        await tester.tap(find.text('Confirm Resolution'));
        await tester.pumpAndSettle();
        expect(reportsRepo.resolveCalls, 1);
      },
    );

    testWidgets(
      'Queue category/sort dropdowns and Start Review button invoke expected RPC parameters',
      (tester) async {
        final (container, authRepo, _, reportsRepo) = _buildApp(
          session: _jwtSession(userId: 'adm-q2', aal: 'aal2', suffix: 'aq2'),
          caps: _caps(
            role: 'admin',
            aalVerified: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        final recordedQueueFilters =
            <
              ({
                AdminUserReportStatusFilter status,
                AdminUserReportCategoryFilter category,
                AdminUserReportSortOrder sort,
              })
            >[];
        reportsRepo.queueHandler =
            ({
              required statusFilter,
              required categoryFilter,
              required sortOrder,
              required limit,
              cursor,
            }) async {
              recordedQueueFilters.add((
                status: statusFilter,
                category: categoryFilter,
                sort: sortOrder,
              ));
              return AdminUserReportQueuePage(
                items: [
                  AdminUserReportQueueItem.fromJson(<String, dynamic>{
                    'id': 'rep-ui-2',
                    'category': 'harassment',
                    'priority': 'medium',
                    'priority_rank': 2,
                    'status': 'submitted',
                    'description_preview': 'Harassment complaint.',
                    'reporter_public_id': 'LEX-REP100',
                    'reported_public_id': 'LEX-BAD200',
                    'has_allocation_context': false,
                    'has_conversation_context': true,
                    'has_linked_dispute': false,
                    'reviewed_by_me': false,
                    'created_at': '2026-12-20T15:30:00+05:30',
                    'updated_at': '2026-12-20T15:30:00+05:30',
                  }),
                ],
                statusFilter: statusFilter,
                categoryFilter: categoryFilter,
                sortOrder: sortOrder,
                limit: limit,
                hasMore: false,
              );
            };
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: AdminUserReportsQueueScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Card timestamp displays canonical UTC instead of +05:30 local offset
        expect(find.textContaining('2026-12-20 10:00 UTC'), findsOneWidget);

        // Select category filter dropdown
        await tester.tap(
          find.byType(DropdownButtonFormField<AdminUserReportCategoryFilter>),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Harassment or Abuse').last);
        await tester.pumpAndSettle();

        // Select sort dropdown
        await tester.tap(
          find.byType(DropdownButtonFormField<AdminUserReportSortOrder>),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Oldest').last);
        await tester.pumpAndSettle();

        expect(
          recordedQueueFilters.last.category,
          AdminUserReportCategoryFilter.harassment,
        );
        expect(recordedQueueFilters.last.sort, AdminUserReportSortOrder.oldest);

        // Tap Start Review button inside the report card
        await tester.tap(find.text('Start Review'));
        await tester.pumpAndSettle();
        expect(reportsRepo.startReviewCalls, 1);
      },
    );

    testWidgets(
      'Detail renders canonical UTC for offset timestamps, allocation timestamps, human AccountStatus, and no-conversation card',
      (tester) async {
        final (container, authRepo, _, reportsRepo) = _buildApp(
          session: _jwtSession(userId: 'adm-d2', aal: 'aal2', suffix: 'ad2'),
          caps: _caps(
            role: 'admin',
            aalVerified: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        reportsRepo.detailHandler = (id) async =>
            AdminUserReportDetail.fromJson(<String, dynamic>{
              'report': <String, dynamic>{
                'id': id,
                'category': 'other',
                'priority': 'standard',
                'priority_rank': 3,
                'status': 'submitted',
                'description': 'Profile-only report without exchange chat.',
                'evidence_refs': const <String>[],
                'resolution_notes': null,
                'reviewed_by_admin_public_id': null,
                'review_started_at': null,
                'resolved_at': null,
                'created_at': '2026-12-20T15:30:00+05:30',
                'updated_at': '2026-12-20T15:30:00+05:30',
              },
              'reporter': <String, dynamic>{
                'public_id': 'LEX-REP301',
                'display_name': 'Rep Three',
                'preferred_city': 'Bengaluru',
                'account_status': 'active',
                'reliability_tier': 'trusted',
                'completed_exchanges_count': 2,
                'cancelled_allocations_count': 0,
                'disputed_allocations_count': 0,
              },
              'reported_user': <String, dynamic>{
                'public_id': 'LEX-BAD302',
                'display_name': 'Bad Three',
                'preferred_city': 'Bengaluru',
                'account_status': 'pending_deletion',
                'reliability_tier': 'new',
                'completed_exchanges_count': 0,
                'cancelled_allocations_count': 1,
                'disputed_allocations_count': 0,
                'prior_reports_count': 1,
              },
              'allocation': <String, dynamic>{
                'id': 'alloc-2',
                'match_request_id': 'req-2',
                'allocated_amount_paise': 250000,
                'status': 'cancelled',
                'reserved_at': '2026-12-20T05:00:00-04:00',
                'cancelled_at': '2026-12-20T15:15:00+05:30',
                'cancellation_reason': 'Counterparty unavailable',
              },
              'timeline': const <Map<String, dynamic>>[],
              'timeline_truncated': false,
              'conversation_summary': null,
            });
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: AdminUserReportDetailScreen(reportId: 'rep-noconv-1'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('2026-12-20 10:00 UTC'), findsOneWidget);

        final scrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.text('Pending Deletion'),
          200,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('Pending Deletion'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Exchange Context'),
          200,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('2026-12-20 09:00 UTC'), findsOneWidget);
        expect(find.text('2026-12-20 09:45 UTC'), findsOneWidget);
        expect(find.text('Counterparty unavailable'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Scoped Report Messages'),
          200,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            'No verified conversation is associated with this report.',
          ),
          findsOneWidget,
        );
        expect(reportsRepo.messagesCalls, 0);
      },
    );

    testWidgets(
      'REPORT_ACCESS_DENIED shows Report Access Denied (not Administrator Access Only) and routes Back to Reports Queue to /moderation/reports',
      (tester) async {
        final (container, authRepo, _, reportsRepo) = _buildApp(
          session: _jwtSession(userId: 'adm-den', aal: 'aal2', suffix: 'adn'),
          caps: _caps(
            role: 'admin',
            aalVerified: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        reportsRepo.detailHandler = (id) async {
          if (id == 'rep-self') {
            throw const AuthFailureException(
              'You cannot inspect a report involving your own account.',
              code: 'report_access_denied',
            );
          }
          return AdminUserReportDetail.fromJson(<String, dynamic>{
            'report': <String, dynamic>{
              'id': id,
              'category': 'harassment',
              'priority': 'medium',
              'priority_rank': 2,
              'status': 'submitted',
              'description': 'Report B text.',
              'evidence_refs': const <String>[],
              'created_at': '2026-12-20T10:00:00Z',
              'updated_at': '2026-12-20T10:00:00Z',
            },
            'reporter': <String, dynamic>{
              'public_id': 'LEX-REP1',
              'display_name': 'Rep',
              'preferred_city': 'Bengaluru',
              'account_status': 'active',
              'reliability_tier': 'trusted',
              'completed_exchanges_count': 1,
              'cancelled_allocations_count': 0,
              'disputed_allocations_count': 0,
            },
            'reported_user': <String, dynamic>{
              'public_id': 'LEX-BAD2',
              'display_name': 'Bad',
              'preferred_city': 'Bengaluru',
              'account_status': 'active',
              'reliability_tier': 'new',
              'completed_exchanges_count': 0,
              'cancelled_allocations_count': 0,
              'disputed_allocations_count': 0,
              'prior_reports_count': 0,
            },
            'timeline': const <Map<String, dynamic>>[],
            'timeline_truncated': false,
          });
        };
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
        router.go(RouteNames.adminUserReportDetailPathFor('rep-self'));
        await tester.pumpAndSettle();

        expect(find.text('Report Access Denied'), findsOneWidget);
        expect(find.text('Administrator Access Only'), findsNothing);
        expect(find.text('Back to Reports Queue'), findsOneWidget);

        await tester.tap(find.text('Back to Reports Queue'));
        await tester.pumpAndSettle();
        expect(
          router
              .routerDelegate
              .currentConfiguration
              .matches
              .last
              .matchedLocation,
          RouteNames.adminUserReportsPath,
        );
      },
    );

    testWidgets(
      'Detail screen does not flash Report A data when switching to slow-loading Report B',
      (tester) async {
        final (container, authRepo, _, reportsRepo) = _buildApp(
          session: _jwtSession(userId: 'adm-sw', aal: 'aal2', suffix: 'asw'),
          caps: _caps(
            role: 'admin',
            aalVerified: true,
            reason: ModerationAccessReason.authorized,
          ),
        );
        final reportBCompleter = Completer<AdminUserReportDetail>();
        reportsRepo.detailHandler = (id) async {
          if (id == 'rep-b') return reportBCompleter.future;
          return AdminUserReportDetail.fromJson(<String, dynamic>{
            'report': <String, dynamic>{
              'id': id,
              'category': 'harassment',
              'priority': 'medium',
              'priority_rank': 2,
              'status': 'submitted',
              'description': 'OLD_REPORT_A_DESCRIPTION',
              'evidence_refs': const <String>[],
              'created_at': '2026-12-20T10:00:00Z',
              'updated_at': '2026-12-20T10:00:00Z',
            },
            'reporter': <String, dynamic>{
              'public_id': 'LEX-REP-A',
              'display_name': 'Rep A',
              'preferred_city': 'Bengaluru',
              'account_status': 'active',
              'reliability_tier': 'trusted',
              'completed_exchanges_count': 1,
              'cancelled_allocations_count': 0,
              'disputed_allocations_count': 0,
            },
            'reported_user': <String, dynamic>{
              'public_id': 'LEX-BAD-A',
              'display_name': 'Bad A',
              'preferred_city': 'Bengaluru',
              'account_status': 'active',
              'reliability_tier': 'new',
              'completed_exchanges_count': 0,
              'cancelled_allocations_count': 0,
              'disputed_allocations_count': 0,
              'prior_reports_count': 0,
            },
            'timeline': const <Map<String, dynamic>>[],
            'timeline_truncated': false,
          });
        };
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: AdminUserReportDetailScreen(reportId: 'rep-a'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('OLD_REPORT_A_DESCRIPTION'), findsOneWidget);

        // Switch widget to rep-b while rep-b is still loading
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: AdminUserReportDetailScreen(reportId: 'rep-b'),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('OLD_REPORT_A_DESCRIPTION'), findsNothing);
        expect(find.text('Loading report details...'), findsOneWidget);

        reportBCompleter.complete(
          AdminUserReportDetail.fromJson(<String, dynamic>{
            'report': <String, dynamic>{
              'id': 'rep-b',
              'category': 'no_show',
              'priority': 'standard',
              'priority_rank': 3,
              'status': 'submitted',
              'description': 'NEW_REPORT_B_DESCRIPTION',
              'evidence_refs': const <String>[],
              'created_at': '2026-12-20T11:00:00Z',
              'updated_at': '2026-12-20T11:00:00Z',
            },
            'reporter': <String, dynamic>{
              'public_id': 'LEX-REP-B',
              'display_name': 'Rep B',
              'preferred_city': 'Bengaluru',
              'account_status': 'active',
              'reliability_tier': 'trusted',
              'completed_exchanges_count': 1,
              'cancelled_allocations_count': 0,
              'disputed_allocations_count': 0,
            },
            'reported_user': <String, dynamic>{
              'public_id': 'LEX-BAD-B',
              'display_name': 'Bad B',
              'preferred_city': 'Bengaluru',
              'account_status': 'active',
              'reliability_tier': 'new',
              'completed_exchanges_count': 0,
              'cancelled_allocations_count': 0,
              'disputed_allocations_count': 0,
              'prior_reports_count': 0,
            },
            'timeline': const <Map<String, dynamic>>[],
            'timeline_truncated': false,
          }),
        );
        await tester.pumpAndSettle();
        expect(find.text('NEW_REPORT_B_DESCRIPTION'), findsOneWidget);
        expect(find.text('OLD_REPORT_A_DESCRIPTION'), findsNothing);
      },
    );
  });
}
