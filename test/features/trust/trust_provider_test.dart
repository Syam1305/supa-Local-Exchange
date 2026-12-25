import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/presentation/identity_provider.dart';
import 'package:local_exchange/features/trust/data/trust_repository.dart';
import 'package:local_exchange/features/trust/domain/blocked_user.dart';
import 'package:local_exchange/features/trust/domain/trust_state.dart';
import 'package:local_exchange/features/trust/domain/user_report.dart';
import 'package:local_exchange/features/trust/presentation/trust_provider.dart';

import '../auth/auth_provider_and_flow_test.dart';
import '../identity/identity_provider_and_flow_test.dart';

class FakeTrustRepository implements TrustRepository {
  FakeTrustRepository({
    List<BlockedUser>? initialBlockedUsers,
    List<SubmittedReportSummary>? initialReports,
  }) : _blocked = List<BlockedUser>.from(initialBlockedUsers ?? const []),
       _reports = List<SubmittedReportSummary>.from(initialReports ?? const []);

  final List<BlockedUser> _blocked;
  final List<SubmittedReportSummary> _reports;

  Object? fetchBlockedError;
  Object? blockError;
  Object? unblockError;
  Object? submitReportError;
  Object? fetchReportsError;
  Completer<void>? blockGate;
  Completer<void>? reportGate;

  int fetchBlockedCalls = 0;
  int blockCalls = 0;
  int unblockCalls = 0;
  int submitReportCalls = 0;
  int fetchReportsCalls = 0;
  String? lastBlockedPublicId;
  String? lastBlockReason;
  String? lastUnblockedPublicId;
  ReportCategory? lastReportCategory;
  String? lastReportDescription;

  @override
  Future<List<BlockedUser>> fetchBlockedUsers() async {
    fetchBlockedCalls++;
    if (fetchBlockedError != null) throw fetchBlockedError!;
    return List<BlockedUser>.unmodifiable(_blocked);
  }

  @override
  Future<BlockCounterpartyResult> blockCounterparty({
    required String counterpartyPublicId,
    String? reason,
    String? idempotencyKey,
  }) async {
    blockCalls++;
    lastBlockedPublicId = counterpartyPublicId;
    lastBlockReason = reason;
    if (blockGate != null) {
      await blockGate!.future;
    }
    if (blockError != null) throw blockError!;
    final normalized = TrustValidator.normalizePublicId(counterpartyPublicId);
    final now = DateTime.utc(2026, 12, 22, 14, 0);
    final entry = BlockedUser(
      blockId: 'blk-${_blocked.length + 1}',
      blockedPublicId: normalized,
      blockedDisplayName: 'Peer $normalized',
      reason: TrustValidator.normalizeReason(reason),
      createdAt: now,
    );
    _blocked.removeWhere((u) => u.blockedPublicId == normalized);
    _blocked.insert(0, entry);
    return BlockCounterpartyResult(
      blockId: entry.blockId,
      blockedPublicId: entry.blockedPublicId,
      blockedDisplayName: entry.blockedDisplayName,
      reason: entry.reason,
      createdAt: entry.createdAt,
    );
  }

  @override
  Future<UnblockCounterpartyResult> unblockCounterparty({
    required String counterpartyPublicId,
  }) async {
    unblockCalls++;
    lastUnblockedPublicId = counterpartyPublicId;
    if (unblockError != null) throw unblockError!;
    final normalized = TrustValidator.normalizePublicId(counterpartyPublicId);
    final beforeLen = _blocked.length;
    _blocked.removeWhere((u) => u.blockedPublicId == normalized);
    final removed = _blocked.length < beforeLen;
    return UnblockCounterpartyResult(
      unblocked: removed,
      alreadyUnblocked: !removed,
      blockId: removed ? 'blk-removed' : null,
      counterpartyPublicId: normalized,
    );
  }

  @override
  Future<SubmittedReportSummary> submitCounterpartyReport({
    required String reportedPublicId,
    required ReportCategory category,
    required String description,
    String? allocationId,
    String? conversationId,
  }) async {
    submitReportCalls++;
    lastReportCategory = category;
    lastReportDescription = description;
    if (reportGate != null) {
      await reportGate!.future;
    }
    if (submitReportError != null) throw submitReportError!;
    final normalized = TrustValidator.normalizePublicId(reportedPublicId);
    final report = SubmittedReportSummary(
      id: 'rep-${_reports.length + 1}',
      reportedPublicId: normalized,
      allocationId: allocationId,
      conversationId: conversationId,
      category: category,
      status: UserReportStatus.submitted,
      descriptionPreview: ReportValidator.normalizeDescription(description),
      createdAt: DateTime.utc(2026, 12, 22, 14, 5),
      updatedAt: DateTime.utc(2026, 12, 22, 14, 5),
    );
    _reports.insert(0, report);
    return report;
  }

  @override
  Future<List<SubmittedReportSummary>> fetchMySubmittedReports() async {
    fetchReportsCalls++;
    if (fetchReportsError != null) throw fetchReportsError!;
    return List<SubmittedReportSummary>.unmodifiable(_reports);
  }
}

ProviderContainer _makeTrustContainer({
  required FakeAuthRepository authRepo,
  required FakeIdentityRepository identityRepo,
  required FakeTrustRepository trustRepo,
}) {
  return ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(authRepo),
      identityRepositoryProvider.overrideWithValue(identityRepo),
      trustRepositoryProvider.overrideWithValue(trustRepo),
    ],
  );
}

void main() {
  group('BlockedUsersNotifier', () {
    test(
      'transitions loading -> empty -> populated -> error cleanly',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
          ),
        );
        final trustRepo = FakeTrustRepository();
        final container = _makeTrustContainer(
          authRepo: authRepo,
          identityRepo: identityRepo,
          trustRepo: trustRepo,
        );
        addTearDown(() {
          container.dispose();
          authRepo.dispose();
        });

        final observedStates = <BlockedUsersState>[];
        final subIdentity = container.listen(
          identityProvider,
          (_, _) {},
          fireImmediately: true,
        );
        final subBlocked = container.listen(
          blockedUsersProvider,
          (_, next) => observedStates.add(next),
          fireImmediately: true,
        );
        addTearDown(() {
          subIdentity.close();
          subBlocked.close();
        });

        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        expect(observedStates.any((s) => s.isLoading), isTrue);
        final emptyState = container.read(blockedUsersProvider);
        expect(emptyState.hasLoaded, isTrue);
        expect(emptyState.isLoading, isFalse);
        expect(emptyState.blockedUsers, isEmpty);
        expect(emptyState.errorMessage, isNull);
        expect(trustRepo.fetchBlockedCalls, 1);

        // Refresh with error -> error state
        trustRepo.fetchBlockedError = const NetworkException(
          'Offline',
          code: 'network_error',
        );
        await container.read(blockedUsersProvider.notifier).refresh();
        final errorState = container.read(blockedUsersProvider);
        expect(errorState.errorMessage, 'Offline');

        // Block counterparty -> refreshes and populates
        trustRepo.fetchBlockedError = null;
        final blocked = await container
            .read(blockedUsersProvider.notifier)
            .blockCounterparty(
              counterpartyPublicId: 'LEX-234567',
              reason: 'Harassment',
            );
        expect(blocked, isNotNull);
        final loaded = container.read(blockedUsersProvider);
        expect(loaded.blockedUsers, hasLength(1));
        expect(loaded.isPublicIdBlocked('LEX-234567'), isTrue);
        expect(loaded.errorMessage, isNull);

        // Unblock -> refreshes and clears
        final unblocked = await container
            .read(blockedUsersProvider.notifier)
            .unblockCounterparty(counterpartyPublicId: 'LEX-234567');
        expect(unblocked?.unblocked, isTrue);
        final afterUnblock = container.read(blockedUsersProvider);
        expect(afterUnblock.blockedUsers, isEmpty);
      },
    );

    test(
      'concurrent block calls are protected while one is in flight',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
          ),
        );
        final trustRepo = FakeTrustRepository()..blockGate = Completer<void>();
        final container = _makeTrustContainer(
          authRepo: authRepo,
          identityRepo: identityRepo,
          trustRepo: trustRepo,
        );
        addTearDown(() {
          container.dispose();
          authRepo.dispose();
        });

        final subIdentity = container.listen(
          identityProvider,
          (_, _) {},
          fireImmediately: true,
        );
        final subBlocked = container.listen(
          blockedUsersProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(() {
          subIdentity.close();
          subBlocked.close();
        });
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        final notifier = container.read(blockedUsersProvider.notifier);
        final first = notifier.blockCounterparty(
          counterpartyPublicId: 'LEX-345678',
        );
        expect(container.read(blockedUsersProvider).isSubmitting, isTrue);

        final secondResult = await notifier.blockCounterparty(
          counterpartyPublicId: 'LEX-345678',
        );
        expect(secondResult, isNull);
        expect(trustRepo.blockCalls, 1);

        trustRepo.blockGate!.complete();
        final firstResult = await first;
        expect(firstResult?.blockedPublicId, 'LEX-345678');
        expect(container.read(blockedUsersProvider).isSubmitting, isFalse);
      },
    );
  });

  group('ReportSubmissionNotifier & SubmittedReportsNotifier', () {
    test(
      'submits report, refreshes submittedReportsProvider when loaded, and guards concurrency',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
          ),
        );
        final trustRepo = FakeTrustRepository()..reportGate = Completer<void>();
        final container = _makeTrustContainer(
          authRepo: authRepo,
          identityRepo: identityRepo,
          trustRepo: trustRepo,
        );
        addTearDown(() {
          container.dispose();
          authRepo.dispose();
        });

        final subIdentity = container.listen(
          identityProvider,
          (_, _) {},
          fireImmediately: true,
        );
        final subReports = container.listen(
          submittedReportsProvider,
          (_, _) {},
          fireImmediately: true,
        );
        final subSubmit = container.listen(
          reportSubmissionProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(() {
          subIdentity.close();
          subReports.close();
          subSubmit.close();
        });
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(submittedReportsProvider).reports, isEmpty);
        expect(trustRepo.fetchReportsCalls, 1);

        final notifier = container.read(reportSubmissionProvider.notifier);
        final first = notifier.submitReport(
          reportedPublicId: 'LEX-456789',
          category: ReportCategory.suspectedFraud,
          description: 'Counterfeit note concern at public metro gate.',
          allocationId: 'alloc-1',
          conversationId: 'conv-1',
        );
        expect(container.read(reportSubmissionProvider).isSubmitting, isTrue);

        // Concurrent second tap rejected without calling repository
        final concurrent = await notifier.submitReport(
          reportedPublicId: 'LEX-456789',
          category: ReportCategory.suspectedFraud,
          description: 'Counterfeit note concern at public metro gate.',
          allocationId: 'alloc-1',
          conversationId: 'conv-1',
        );
        expect(concurrent, isNull);
        expect(trustRepo.submitReportCalls, 1);

        trustRepo.reportGate!.complete();
        final submitted = await first;
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(submitted, isNotNull);
        expect(
          container.read(reportSubmissionProvider).lastSubmitted?.id,
          submitted!.id,
        );
        expect(container.read(submittedReportsProvider).reports, hasLength(1));
        expect(trustRepo.fetchReportsCalls, 2);
      },
    );

    test('surfaces repository error and clears on sign-out', () async {
      final authRepo = FakeAuthRepository(initialSession: createTestSession());
      final identityRepo = FakeIdentityRepository(
        initialIdentity: FakeIdentityRepository.createDefaultIdentity(
          profileCompleted: true,
        ),
      );
      final trustRepo = FakeTrustRepository()
        ..submitReportError = const ValidationException(
          'An active report for this interaction is already under review.',
          code: 'duplicate_open_report',
        );
      final container = _makeTrustContainer(
        authRepo: authRepo,
        identityRepo: identityRepo,
        trustRepo: trustRepo,
      );
      addTearDown(() {
        container.dispose();
        authRepo.dispose();
      });

      final subIdentity = container.listen(
        identityProvider,
        (_, _) {},
        fireImmediately: true,
      );
      final subBlocked = container.listen(
        blockedUsersProvider,
        (_, _) {},
        fireImmediately: true,
      );
      final subSubmit = container.listen(
        reportSubmissionProvider,
        (_, _) {},
        fireImmediately: true,
      );
      addTearDown(() {
        subIdentity.close();
        subBlocked.close();
        subSubmit.close();
      });
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final res = await container
          .read(reportSubmissionProvider.notifier)
          .submitReport(
            reportedPublicId: 'LEX-456789',
            category: ReportCategory.harassment,
            description: 'Hostile messages sent in exchange coordination chat.',
            conversationId: 'conv-1',
          );
      expect(res, isNull);
      expect(
        container.read(reportSubmissionProvider).errorMessage,
        contains('already under review'),
      );

      await authRepo.signOut();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(reportSubmissionProvider).errorMessage, isNull);
      expect(container.read(blockedUsersProvider).blockedUsers, isEmpty);
    });

    test(
      'clear() preserves active submission until completion, allows retry after failure, and clears once idle',
      () async {
        final authRepo = FakeAuthRepository(
          initialSession: createTestSession(),
        );
        final identityRepo = FakeIdentityRepository(
          initialIdentity: FakeIdentityRepository.createDefaultIdentity(
            profileCompleted: true,
          ),
        );
        final trustRepo = FakeTrustRepository()
          ..reportGate = Completer<void>()
          ..submitReportError = const NetworkException(
            'Temporary timeout.',
            code: 'network_error',
          );
        final container = _makeTrustContainer(
          authRepo: authRepo,
          identityRepo: identityRepo,
          trustRepo: trustRepo,
        );
        addTearDown(() {
          container.dispose();
          authRepo.dispose();
        });

        final subIdentity = container.listen(
          identityProvider,
          (_, _) {},
          fireImmediately: true,
        );
        final subSubmit = container.listen(
          reportSubmissionProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(() {
          subIdentity.close();
          subSubmit.close();
        });
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        final notifier = container.read(reportSubmissionProvider.notifier);
        final inFlight = notifier.submitReport(
          reportedPublicId: 'LEX-456789',
          category: ReportCategory.noShow,
          description: 'Peer did not arrive at scheduled exchange venue.',
          conversationId: 'conv-1',
        );
        expect(container.read(reportSubmissionProvider).isSubmitting, isTrue);

        // Calling clear() mid-flight must not reset isSubmitting or unlock duplicates.
        notifier.clear();
        expect(container.read(reportSubmissionProvider).isSubmitting, isTrue);

        final duplicate = await notifier.submitReport(
          reportedPublicId: 'LEX-456789',
          category: ReportCategory.noShow,
          description: 'Duplicate attempt while still active.',
          conversationId: 'conv-1',
        );
        expect(duplicate, isNull);
        expect(trustRepo.submitReportCalls, 1);

        // Settle initial attempt with failure.
        trustRepo.reportGate!.complete();
        expect(await inFlight, isNull);
        expect(container.read(reportSubmissionProvider).isSubmitting, isFalse);
        expect(
          container.read(reportSubmissionProvider).errorMessage,
          'Temporary timeout.',
        );

        // Retry after failure succeeds cleanly.
        trustRepo
          ..reportGate = null
          ..submitReportError = null;
        final retried = await notifier.submitReport(
          reportedPublicId: 'LEX-456789',
          category: ReportCategory.noShow,
          description: 'Peer did not arrive at scheduled exchange venue.',
          conversationId: 'conv-1',
        );
        expect(retried, isNotNull);
        expect(trustRepo.submitReportCalls, 2);
        expect(
          container.read(reportSubmissionProvider).lastSubmitted,
          isNotNull,
        );

        // Once idle, clear() resets state cleanly.
        notifier.clear();
        expect(container.read(reportSubmissionProvider).isSubmitting, isFalse);
        expect(container.read(reportSubmissionProvider).lastSubmitted, isNull);
        expect(container.read(reportSubmissionProvider).errorMessage, isNull);
      },
    );
  });
}
