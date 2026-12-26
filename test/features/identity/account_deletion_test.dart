import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';
import 'package:local_exchange/app/router/route_names.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/discovery/data/discovery_repository.dart';
import 'package:local_exchange/features/identity/data/account_deletion_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/presentation/delete_account_screen.dart';
import 'package:local_exchange/features/identity/domain/account_deletion_state.dart';
import 'package:local_exchange/features/identity/domain/platform_identity.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/features/moderation/data/moderation_repository.dart';
import 'package:local_exchange/features/moderation/domain/moderation_capability.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../discovery/discovery_provider_and_flow_test.dart';
import '../intents/intents_provider_and_flow_test.dart';
import '../matching/matching_provider_and_flow_test.dart';
import '../moderation/moderator_dashboard_test.dart';
import 'identity_provider_and_flow_test.dart';

class FakeAccountDeletionRepository implements AccountDeletionRepository {
  FakeAccountDeletionRepository({AccountDeletionSnapshot? initialSnapshot})
    : snapshot =
          initialSnapshot ??
          const AccountDeletionSnapshot(
            accountStatus: AccountStatus.active,
            reauthFresh: true,
            reauthWindowSeconds: 900,
            blockerSummary: DeletionBlockerSummary(),
            hasActiveRequest: false,
          );

  AccountDeletionSnapshot snapshot;
  Future<AccountDeletionOutcome> Function({
    required String confirmationPhrase,
    String? reason,
    required String idempotencyKey,
  })?
  requestHandler;
  Future<AccountDeletionOutcome> Function()? cancelHandler;
  int statusCalls = 0;
  int startChallengeCalls = 0;
  int requestCalls = 0;
  int cancelCalls = 0;
  final List<String> submittedIdempotencyKeys = [];

  @override
  Future<AccountDeletionSnapshot> getMyDeletionStatus() async {
    statusCalls++;
    return snapshot;
  }

  @override
  Future<void> startReauthChallenge() async {
    startChallengeCalls++;
  }

  @override
  Future<AccountDeletionOutcome> requestAccountDeletion({
    required String confirmationPhrase,
    String? reason,
    required String idempotencyKey,
  }) async {
    requestCalls++;
    submittedIdempotencyKeys.add(idempotencyKey);
    if (requestHandler != null) {
      return requestHandler!(
        confirmationPhrase: confirmationPhrase,
        reason: reason,
        idempotencyKey: idempotencyKey,
      );
    }
    return const AccountDeletionOutcome(
      status: AccountDeletionRequestStatus.completed,
      accountStatus: AccountStatus.deleted,
      requestId: 'req-del-1',
    );
  }

  @override
  Future<AccountDeletionOutcome> cancelPendingDeletion() async {
    cancelCalls++;
    if (cancelHandler != null) {
      return cancelHandler!();
    }
    return const AccountDeletionOutcome(
      status: AccountDeletionRequestStatus.cancelled,
      accountStatus: AccountStatus.active,
      requestId: 'req-del-1',
    );
  }
}

Session _activeSession({String userId = 'auth-del-1'}) =>
    createTestSession(userId: userId, phone: '+919999997701');

(
  ProviderContainer,
  FakeAuthRepository,
  FakeIdentityRepository,
  FakeAccountDeletionRepository,
)
_buildDeletionTestApp({
  AccountDeletionSnapshot? initialSnapshot,
  FakeIdentityRepository? identityRepoOverride,
}) {
  final authRepo = FakeAuthRepository(initialSession: _activeSession());
  final identityRepo =
      identityRepoOverride ??
      FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          platformUserId: 'pu-del-1',
          publicId: 'LEX-DELTST',
          profileCompleted: true,
          displayName: 'Deletion Tester',
          preferredCity: 'Bengaluru',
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
      aalVerified: true,
      canAccessModeration: false,
      canClaimDisputes: false,
      canResolveDisputes: false,
      canViewAllAssigned: false,
      reason: ModerationAccessReason.notModerator,
    ),
  );
  final delRepo = FakeAccountDeletionRepository(
    initialSnapshot: initialSnapshot,
  );
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(authRepo),
      identityRepositoryProvider.overrideWithValue(identityRepo),
      intentRepositoryProvider.overrideWithValue(FakeIntentRepository()),
      discoveryRepositoryProvider.overrideWithValue(FakeDiscoveryRepository()),
      matchingRepositoryProvider.overrideWithValue(FakeMatchingRepository()),
      moderationRepositoryProvider.overrideWithValue(modRepo),
      accountDeletionRepositoryProvider.overrideWithValue(delRepo),
      splashDelayProvider.overrideWithValue(const Duration(milliseconds: 20)),
    ],
  );
  return (container, authRepo, identityRepo, delRepo);
}

void main() {
  group('Stage 4 Phase 4.2 — Self-Service Account Deletion & Anonymization', () {
    test('models parse blocker counts and outcomes safely', () {
      final snap = AccountDeletionSnapshot.fromJson(<String, dynamic>{
        'account_status': 'pending_deletion',
        'reauth_fresh': false,
        'reauth_window_seconds': 900,
        'has_active_request': true,
        'latest_request': <String, dynamic>{
          'request_id': 'req-123',
          'status': 'pending_retention',
          'blocker_summary': <String, dynamic>{
            'unresolved_exchange_count': 1,
            'open_dispute_count': 2,
            'open_investigation_count': 1,
            'open_appeal_count': 0,
          },
        },
      });
      expect(snap.isPendingRetention, isTrue);
      expect(snap.reauthFresh, isFalse);
      expect(snap.blockerSummary.hasBlockers, isTrue);
      expect(snap.blockerSummary.openDisputeCount, 2);
    });

    testWidgets(
      'Settings Delete Account entry opens disclosure, requires DELETE confirmation, submits once, and signs out',
      (tester) async {
        final (container, authRepo, _, delRepo) = _buildDeletionTestApp();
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
        router.go(RouteNames.settingsPath);
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Sign Out'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Sign Out'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Delete Account'),
          -150,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(
          tester.element(find.text('Delete Account')),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        expect(find.text('Delete Account'), findsOneWidget);

        await tester.tap(find.text('Delete Account'));
        await tester.pumpAndSettle();

        expect(find.byType(DeleteAccountScreen), findsOneWidget);
        expect(find.text('Deleted immediately:'), findsOneWidget);
        expect(find.text('Anonymized:'), findsOneWidget);
        expect(find.text('If you cancel Pending Retention:'), findsOneWidget);

        // Button stays disabled before checkbox + DELETE
        final submitFinder = find.widgetWithText(
          FilledButton,
          'Permanently Delete Account',
        );
        await tester.scrollUntilVisible(
          submitFinder,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(tester.widget<FilledButton>(submitFinder).onPressed, isNull);

        await tester.tap(find.byType(CheckboxListTile));
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Type DELETE to confirm'),
          'DELETE',
        );
        await tester.pump();
        expect(tester.widget<FilledButton>(submitFinder).onPressed, isNotNull);

        await tester.tap(submitFinder);
        await tester.pumpAndSettle();

        expect(delRepo.requestCalls, 1);
        expect(authRepo.signOutCallCount, 1);
      },
    );

    testWidgets(
      'stale session requires OTP reauth, pending_retention displays accurate hold message & cancels safely',
      (tester) async {
        final (container, authRepo, _, delRepo) = _buildDeletionTestApp(
          initialSnapshot: const AccountDeletionSnapshot(
            accountStatus: AccountStatus.active,
            reauthFresh: false,
            reauthWindowSeconds: 900,
            blockerSummary: DeletionBlockerSummary(),
            hasActiveRequest: false,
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
        router.go(RouteNames.deleteAccountPath);
        await tester.pumpAndSettle();

        // Missing reauth shows OTP prompt
        await tester.scrollUntilVisible(
          find.text('Recent Verification Required'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Recent Verification Required'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Send Reauthentication OTP'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Mobile Number'),
          '9999997701',
        );
        await tester.ensureVisible(find.text('Send Reauthentication OTP'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Send Reauthentication OTP'));
        await tester.pumpAndSettle();
        expect(delRepo.startChallengeCalls, 1);
        expect(authRepo.requestOtpCount, 1);

        // Complete OTP reauthentication and update server snapshot to fresh + pending_retention after submit
        delRepo.snapshot = const AccountDeletionSnapshot(
          accountStatus: AccountStatus.active,
          reauthFresh: true,
          reauthWindowSeconds: 900,
          blockerSummary: DeletionBlockerSummary(),
          hasActiveRequest: false,
        );
        delRepo.requestHandler =
            ({
              required confirmationPhrase,
              reason,
              required idempotencyKey,
            }) async {
              delRepo.snapshot = const AccountDeletionSnapshot(
                accountStatus: AccountStatus.pendingDeletion,
                reauthFresh: true,
                reauthWindowSeconds: 900,
                blockerSummary: DeletionBlockerSummary(
                  openDisputeCount: 1,
                  openInvestigationCount: 1,
                ),
                hasActiveRequest: true,
                latestRequestId: 'req-hold-1',
                latestRequestStatus:
                    AccountDeletionRequestStatus.pendingRetention,
              );
              return const AccountDeletionOutcome(
                status: AccountDeletionRequestStatus.pendingRetention,
                accountStatus: AccountStatus.pendingDeletion,
                requestId: 'req-hold-1',
                blockerSummary: DeletionBlockerSummary(
                  openDisputeCount: 1,
                  openInvestigationCount: 1,
                ),
              );
            };

        await tester.enterText(
          find.widgetWithText(TextFormField, '6-digit OTP'),
          '123456',
        );
        await tester.ensureVisible(find.text('Verify Identity'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Verify Identity'));
        await tester.pumpAndSettle();

        // Submit deletion and verify pending_retention feedback (not claimed deleted, no signOut)
        await tester.scrollUntilVisible(
          find.widgetWithText(FilledButton, 'Permanently Delete Account'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byType(CheckboxListTile));
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Type DELETE to confirm'),
          'DELETE',
        );
        await tester.pump();
        await tester.tap(
          find.widgetWithText(FilledButton, 'Permanently Delete Account'),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Deletion Requested — Pending Retention'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.text('Deletion Requested — Pending Retention'),
          findsOneWidget,
        );
        expect(find.textContaining('Disputes: 1'), findsOneWidget);
        expect(find.textContaining('Safety Reviews: 1'), findsOneWidget);
        expect(authRepo.signOutCallCount, 0);

        // Cancel pending deletion restores active state cleanly
        delRepo.snapshot = const AccountDeletionSnapshot(
          accountStatus: AccountStatus.active,
          reauthFresh: true,
          reauthWindowSeconds: 900,
          blockerSummary: DeletionBlockerSummary(),
          hasActiveRequest: false,
        );
        await tester.ensureVisible(find.text('Cancel Deletion Request'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel Deletion Request'));
        await tester.pumpAndSettle();
        expect(find.text('Cancel Deletion Request?'), findsOneWidget);
        expect(
          find.textContaining('will remain cleared and will not be restored'),
          findsOneWidget,
        );
        await tester.tap(find.text('Confirm Cancellation'));
        await tester.pumpAndSettle();
        expect(delRepo.cancelCalls, 1);
      },
    );

    testWidgets(
      'auth deletion retry failure preserves idempotency key and recovers on retry',
      (tester) async {
        final (container, authRepo, _, delRepo) = _buildDeletionTestApp();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        var call = 0;
        delRepo.requestHandler =
            ({
              required confirmationPhrase,
              reason,
              required idempotencyKey,
            }) async {
              call++;
              if (call == 1) {
                delRepo.snapshot = const AccountDeletionSnapshot(
                  accountStatus: AccountStatus.deleted,
                  reauthFresh: true,
                  reauthWindowSeconds: 900,
                  blockerSummary: DeletionBlockerSummary(),
                  hasActiveRequest: true,
                  latestRequestId: 'req-retry-1',
                  latestRequestStatus:
                      AccountDeletionRequestStatus.anonymizedPendingAuth,
                );
                throw const NetworkException(
                  'Profile anonymized; retry Auth cleanup.',
                  code: 'auth_deletion_retry_pending',
                );
              }
              return const AccountDeletionOutcome(
                status: AccountDeletionRequestStatus.completed,
                accountStatus: AccountStatus.deleted,
                requestId: 'req-retry-1',
              );
            };

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const LocalExchangeApp(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        final router = container.read(appRouterProvider);
        router.go(RouteNames.deleteAccountPath);
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.widgetWithText(FilledButton, 'Permanently Delete Account'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byType(CheckboxListTile));
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Type DELETE to confirm'),
          'DELETE',
        );
        await tester.pump();
        await tester.tap(
          find.widgetWithText(FilledButton, 'Permanently Delete Account'),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Profile Anonymized — Completing Cleanup'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.text('Profile Anonymized — Completing Cleanup'),
          findsOneWidget,
        );
        expect(authRepo.signOutCallCount, 0);

        await tester.scrollUntilVisible(
          find.text('Retry Final Cleanup'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('Retry Final Cleanup'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Retry Final Cleanup'));
        await tester.pumpAndSettle();

        expect(delRepo.requestCalls, 2);
        // Same idempotency key preserved across auth_deletion_retry_pending recovery
        expect(
          delRepo.submittedIdempotencyKeys[0],
          delRepo.submittedIdempotencyKeys[1],
        );
        expect(authRepo.signOutCallCount, 1);
      },
    );

    testWidgets(
      'IdentitySetupScreen displays Account Deleted without retry when stale token hits deleted account',
      (tester) async {
        final identityRepo = FakeIdentityRepository(
          failProvision: true,
          provisionError: const AuthFailureException(
            'This LocalExchange account has been deleted and anonymized.',
            code: 'account_deleted',
          ),
        );
        final (container, authRepo, _, _) = _buildDeletionTestApp(
          identityRepoOverride: identityRepo,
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
        expect(
          GoRouter.of(
            tester.element(find.text('Account Deleted')),
          ).routeInformationProvider.value.uri.path,
          RouteNames.identitySetupPath,
        );
        expect(find.text('Account Deleted'), findsOneWidget);
        expect(find.text('Retry Setup'), findsNothing);
        expect(find.text('Sign Out'), findsOneWidget);
        expect(
          router.routeInformationProvider.value.uri.path,
          RouteNames.identitySetupPath,
        );
      },
    );

    testWidgets(
      'DEF-02 auth_cleanup_finalization_pending signs out safely without calling refreshStatus on deleted Auth identity',
      (tester) async {
        final (container, authRepo, _, delRepo) = _buildDeletionTestApp();
        addTearDown(() async {
          container.dispose();
          await authRepo.dispose();
        });

        delRepo.requestHandler =
            ({
              required confirmationPhrase,
              reason,
              required idempotencyKey,
            }) async {
              throw const NetworkException(
                'Profile anonymized and sign-in identity removed; server reconciliation queued.',
                code: 'auth_cleanup_finalization_pending',
              );
            };

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const LocalExchangeApp(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        final router = container.read(appRouterProvider);
        router.go(RouteNames.deleteAccountPath);
        await tester.pumpAndSettle();

        final statusCallsBeforeSubmit = delRepo.statusCalls;

        await tester.scrollUntilVisible(
          find.widgetWithText(FilledButton, 'Permanently Delete Account'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byType(CheckboxListTile));
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Type DELETE to confirm'),
          'DELETE',
        );
        await tester.pump();
        await tester.tap(
          find.widgetWithText(FilledButton, 'Permanently Delete Account'),
        );
        await tester.pumpAndSettle();

        expect(delRepo.requestCalls, 1);
        expect(authRepo.signOutCallCount, 1);
        expect(delRepo.statusCalls, statusCallsBeforeSubmit);
      },
    );

    testWidgets(
      'DEF-04 logout + login with account_pending_deletion cancels and refreshes identityProvider to ready cleanly',
      (tester) async {
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            platformUserId: 'pu-del-rec',
            publicId: 'LEX-DELREC',
            profileCompleted: true,
            displayName: 'Recovery User',
            preferredCity: 'Bengaluru',
          ),
          failProvision: true,
          provisionError: const AuthFailureException(
            'Account deletion is pending retention review.',
            code: 'account_pending_deletion',
          ),
        );
        final (container, authRepo, _, delRepo) = _buildDeletionTestApp(
          identityRepoOverride: identityRepo,
          initialSnapshot: const AccountDeletionSnapshot(
            accountStatus: AccountStatus.pendingDeletion,
            reauthFresh: true,
            reauthWindowSeconds: 900,
            blockerSummary: DeletionBlockerSummary(openDisputeCount: 1),
            hasActiveRequest: true,
            latestRequestId: 'req-pend-rec',
            latestRequestStatus: AccountDeletionRequestStatus.pendingRetention,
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

        // Starts locked at IdentitySetupScreen because account is pending_deletion
        expect(find.text('Account Deletion Pending'), findsOneWidget);
        expect(find.text('View Deletion Status'), findsOneWidget);
        final provisionsBeforeCancel = identityRepo.provisionCallCount;

        // Open DeleteAccountScreen from the pending-deletion gate
        await tester.tap(find.text('View Deletion Status'));
        await tester.pumpAndSettle();
        expect(find.byType(DeleteAccountScreen), findsOneWidget);
        expect(
          find.text('Deletion Requested — Pending Retention'),
          findsOneWidget,
        );

        // Backend cancels deletion and allows normal provisioning again
        delRepo.cancelHandler = () async {
          identityRepo.failProvision = false;
          delRepo.snapshot = const AccountDeletionSnapshot(
            accountStatus: AccountStatus.active,
            reauthFresh: true,
            reauthWindowSeconds: 900,
            blockerSummary: DeletionBlockerSummary(),
            hasActiveRequest: false,
            latestRequestId: 'req-pend-rec',
            latestRequestStatus: AccountDeletionRequestStatus.cancelled,
          );
          return const AccountDeletionOutcome(
            status: AccountDeletionRequestStatus.cancelled,
            accountStatus: AccountStatus.active,
            requestId: 'req-pend-rec',
          );
        };

        await tester.scrollUntilVisible(
          find.text('Cancel Deletion Request'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Cancel Deletion Request'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm Cancellation'));
        await tester.pumpAndSettle();

        expect(delRepo.cancelCalls, 1);
        expect(
          identityRepo.provisionCallCount,
          greaterThan(provisionsBeforeCancel),
        );
        expect(find.text('Account Deletion Pending'), findsNothing);
        expect(find.byType(DeleteAccountScreen), findsNothing);
      },
    );

    testWidgets(
      'DEF-04 cancelling pending deletion for previously suspended user refreshes to account_suspended lock cleanly',
      (tester) async {
        final identityRepo = FakeIdentityRepository(
          failProvision: true,
          provisionError: const AuthFailureException(
            'Account deletion is pending retention review.',
            code: 'account_pending_deletion',
          ),
        );
        final (container, authRepo, _, delRepo) = _buildDeletionTestApp(
          identityRepoOverride: identityRepo,
          initialSnapshot: const AccountDeletionSnapshot(
            accountStatus: AccountStatus.pendingDeletion,
            reauthFresh: true,
            reauthWindowSeconds: 900,
            blockerSummary: DeletionBlockerSummary(openInvestigationCount: 1),
            hasActiveRequest: true,
            latestRequestId: 'req-susp-rec',
            latestRequestStatus: AccountDeletionRequestStatus.pendingRetention,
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

        await tester.tap(find.text('View Deletion Status'));
        await tester.pumpAndSettle();

        delRepo.cancelHandler = () async {
          identityRepo.provisionError = const AuthFailureException(
            'This account is suspended.',
            code: 'account_suspended',
          );
          delRepo.snapshot = const AccountDeletionSnapshot(
            accountStatus: AccountStatus.suspended,
            reauthFresh: true,
            reauthWindowSeconds: 900,
            blockerSummary: DeletionBlockerSummary(),
            hasActiveRequest: false,
            latestRequestId: 'req-susp-rec',
            latestRequestStatus: AccountDeletionRequestStatus.cancelled,
          );
          return const AccountDeletionOutcome(
            status: AccountDeletionRequestStatus.cancelled,
            accountStatus: AccountStatus.suspended,
            requestId: 'req-susp-rec',
          );
        };

        await tester.scrollUntilVisible(
          find.text('Cancel Deletion Request'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Cancel Deletion Request'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm Cancellation'));
        await tester.pumpAndSettle();

        expect(delRepo.cancelCalls, 1);
        expect(find.text('Account Not Active'), findsOneWidget);
      },
    );
  });
}
