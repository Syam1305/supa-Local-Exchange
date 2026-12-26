# LocalExchange — Milestone 2, Phase 4: Flutter Admin Moderation Remediation Report

**Date (UTC):** 2026-12-25  
**Workspace:** `C:\Projects\LocalExchange`  
**Git Branch / HEAD:** `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`  
**Source Review:** [stage4_phase4_3_flutter_admin_moderation_independent_review.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_phase4_3_flutter_admin_moderation_independent_review.md)  
**Database / Dispute Preservation:** Migrations `#01`–`#43`, Supabase config, existing 28 staged Git entries, `abstract class ModerationRepository`, and moderator dispute workflows remain unmodified.

---

## 1. Executive Summary

All independent review findings (**`ADV-F01`** through **`ADV-F05`** plus **`ADV-F06`**) are remediated, formatted, analyzed, and verified against deterministic tests:
- `flutter analyze --no-pub`: **0 issues** (`EXIT=0`, 10.6s)
- `flutter test --no-pub test/features/moderation/admin_user_reports_models_and_repo_test.dart`: **7 / 7 passed** (`EXIT=0`)
- `flutter test --no-pub test/features/moderation/admin_user_reports_provider_test.dart`: **8 / 8 passed** (`EXIT=0`)
- `flutter test --no-pub test/features/moderation/admin_user_reports_ui_and_routing_test.dart`: **8 / 8 passed** (`EXIT=0`)
- `flutter test --no-pub -j 1 test/features/moderation/`: **53 / 53 passed** (`EXIT=0`; 23 CLS-02/ADV tests + 30 existing moderation tests)
- `flutter test --no-pub -j 1`: **237 / 237 passed** across the full repository (`EXIT=0`, `$env:NO_PROXY = "127.0.0.1,localhost"`)

---

## 2. Finding-by-Finding Remediation Record

### `ADV-F01` — UTC Timestamp Display (`MEDIUM`)
- **Root Cause:** `AdminUserReportDetailScreen` and `AdminUserReportCard` formatted timestamps using `formatModeratorTimestamp(...)` (which converts `.toLocal()`) while appending a literal `' UTC'` suffix on detail views; additionally `AdminUserReportMessagesCard` had a unclosed class brace preceding the extracted helper and a duplicate private formatter.
- **Files Changed:**
  - [admin_user_report_messages_card.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/widgets/admin_user_report_messages_card.dart)
  - [admin_user_report_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_report_detail_screen.dart)
  - [admin_user_report_card.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/widgets/admin_user_report_card.dart)
- **Exact Correction:**
  - Exposed shared top-level `formatAdminReportUtcTimestamp(DateTime? dt, {bool includeSeconds = false, bool includeUtcSuffix = true})` converting non-null instants via `dt.toUtc()` (`YYYY-MM-DD HH:mm[:ss] UTC`) while preserving `formatModeratorTimestamp()` in `moderator_mfa_gate_view.dart` untouched.
  - Replaced all detail/card/messages timestamp calls with `formatAdminReportUtcTimestamp(...)` and closed `AdminUserReportMessagesCard` cleanly before the top-level helper.
- **Tests Added:**
  - `formatAdminReportUtcTimestamp formats the same instant in UTC regardless of source offset` in [admin_user_reports_models_and_repo_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/admin_user_reports_models_and_repo_test.dart).
  - Queue card and detail widget tests supplying `+05:30` and `-04:00` offset timestamps and verifying canonical `2026-12-20 10:00 UTC` / `09:00 UTC` / `09:45 UTC` output in [admin_user_reports_ui_and_routing_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/admin_user_reports_ui_and_routing_test.dart).
- **Verdict:** **PASS**

### `ADV-F02` — Access-Denied Classification & Navigation (`MEDIUM`)
- **Root Cause:** `AdminUserReportDetailState.isAccessDenied` and `AdminUserReportsQueueState.isAccessDenied` merged `report_access_denied` with capability failures (`!isAdmin`, `forbidden_admin_only`, `mfa_required`, `account_suspended`), causing valid AAL2 admins denied a self-involved/excluded report to see `'Administrator Access Only'` and a `'Back to Reports Queue'` button routing to `RouteNames.moderationPath` instead of `/moderation/reports`.
- **Files Changed:**
  - [admin_user_reports_state.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/admin_user_reports_state.dart)
  - [admin_user_report_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_report_detail_screen.dart)
  - [admin_user_reports_queue_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_reports_queue_screen.dart)
- **Exact Correction:**
  - Split `isCapabilityAccessDenied` from `isReportAccessDenied` (`errorCode / messagesErrorCode / actionErrorCode == 'report_access_denied'`).
  - Both detail and queue screens gate `'Administrator Access Only'` strictly on `!capState.capabilities.isAdmin || isCapabilityAccessDenied`.
  - Added a dedicated `'Report Access Denied'` view in `AdminUserReportDetailScreen` whose `'Back to Reports Queue'` button pops if possible or navigates to `RouteNames.adminUserReportsPath` (`/moderation/reports`), plus a dedicated `'Refresh Reports Queue'` recovery path in `AdminUserReportsQueueScreen`.
- **Tests Added:**
  - `report_access_denied sets isReportAccessDenied without setting isCapabilityAccessDenied` in [admin_user_reports_provider_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/admin_user_reports_provider_test.dart).
  - `REPORT_ACCESS_DENIED shows Report Access Denied (not Administrator Access Only) and routes Back to Reports Queue to /moderation/reports` in [admin_user_reports_ui_and_routing_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/admin_user_reports_ui_and_routing_test.dart).
- **Verdict:** **PASS**

### `ADV-F03` — Test Reliability & Missing Coverage (`MEDIUM`)
- **Root Cause:** `_settleMicrotasks` used a fixed `40ms` wall-clock delay; idempotency test title claimed parameter-change key rotation without exercising changed parameters on an active report; `startReview`, `loadOlderMessages`, `reloadMessages`, queue category/sort dropdowns, no-conversation detail, and late response discard after auth loss were untested.
- **Files Changed:**
  - [admin_user_reports_provider_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/admin_user_reports_provider_test.dart)
  - [admin_user_reports_ui_and_routing_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/admin_user_reports_ui_and_routing_test.dart)
- **Exact Correction & Added Coverage:**
  - Replaced `Future.delayed(40ms)` with deterministic `pumpEventQueue(times: 30)`.
  - Fixed parameter-change idempotency rotation test so after a transient failure leaves a key cached on an active report (`rep-idem`), changing outcome (`resolvedDismissed`) and notes genuinely executes and verifies key rotation (`capturedResolveCalls[3].key != capturedResolveCalls[2].key`).
  - Added provider tests for `loadOlderMessages`, `reloadMessages`, detail `startReview`, `report_already_resolved` stale-conflict refresh, duplicate concurrent `resolveReport` guard, and late `Completer` response discard across report switching and AAL1 capability downgrade.
  - Added widget tests for category (`Harassment or Abuse`) and sort (`Oldest`) dropdown RPC propagation, card `Start Review` button, and no-conversation detail rendering (`messagesCalls == 0`).
- **Verdict:** **PASS**

### `ADV-F04` — Start Review Spinner Race & Busy State (`LOW`)
- **Root Cause:** `AdminUserReportsQueueState.isBusy` omitted `startingReviewReportIds.isNotEmpty`, and `startReview()` exited early before removing `reportId` from `startingReviewReportIds` when a concurrent `refresh()` incremented `_generation`.
- **Files Changed:**
  - [admin_user_reports_state.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/admin_user_reports_state.dart)
  - [admin_user_reports_provider.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_reports_provider.dart)
- **Exact Correction:**
  - Included `startingReviewReportIds.isNotEmpty` in `AdminUserReportsQueueState.isBusy`.
  - Extracted `_withoutStartingReviewId(reportId)` helper and guaranteed `startingReviewReportIds` cleanup across success, generation-superseded completion, `AppException`, and unexpected error paths while still discarding stale error/data mutations if revoked or superseded.
- **Tests Added:**
  - `Queue startReview sets isBusy, blocks duplicate calls, and clears startingReviewReportIds even across concurrent refresh` in [admin_user_reports_provider_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/admin_user_reports_provider_test.dart).
- **Verdict:** **PASS**

### `ADV-F05` — Stale Report Detail Rendering Guard (`LOW`)
- **Root Cause:** Switching `AdminUserReportDetailScreen(reportId: ...)` from Report A to slow-loading Report B rendered `detailState.detail` for Report A until Report B's async fetch replaced state.
- **Files Changed:**
  - [admin_user_report_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_report_detail_screen.dart)
  - [admin_user_reports_provider.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_reports_provider.dart)
- **Exact Correction:**
  - Guarded `_buildBody` with both `if (detailState.activeReportId != widget.reportId)` and `if (detail == null || detail.report.id != widget.reportId)` to render `LexLoadingIndicator` instead of stale detail/messages from another report.
  - Hardened `_generation` + active `isAdmin` checks in `AdminUserReportDetailNotifier` so late async completions from Report A cannot overwrite Report B or restore data after capability revocation.
- **Tests Added:**
  - `Detail screen does not flash Report A data when switching to slow-loading Report B` in [admin_user_reports_ui_and_routing_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/admin_user_reports_ui_and_routing_test.dart).
  - `Late in-flight detail/queue responses after auth loss or switching reports are discarded` in [admin_user_reports_provider_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/admin_user_reports_provider_test.dart).
- **Verdict:** **PASS**

### `ADV-F06` — Optional UI Clarity & Dropdown Keys (`INFO`)
- **Corrections Implemented:**
  - Added `_formatAccountStatus(AccountStatus)` in [admin_user_report_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_report_detail_screen.dart) (`Pending Deletion`, `Active`, `Suspended`, etc.).
  - Displayed allocation `reservedAt`, `completedAt`, `cancelledAt` (UTC formatted), and `cancellationReason` when present.
  - Added `ValueKey(queueState.categoryFilter)` and `ValueKey(queueState.sortOrder)` to queue `DropdownButtonFormField` widgets in [admin_user_reports_queue_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_reports_queue_screen.dart).
- **Verdict:** **PASS**

---

## 3. Quality Gate Execution Matrix

Environment variable applied for Windows loopback test server compatibility: `$env:NO_PROXY = "127.0.0.1,localhost"`.

| Gate Command | Exit Code | Result & Observed Count |
|---|---|---|
| `dart format` (changed files) | `0` | Formatted cleanly (`0` syntax issues). |
| `flutter analyze --no-pub` | `0` | `No issues found! (ran in 10.6s)` |
| `flutter test --no-pub test/features/moderation/admin_user_reports_models_and_repo_test.dart` | `0` | `7 / 7` passed (`00:00 +7: All tests passed!`). |
| `flutter test --no-pub test/features/moderation/admin_user_reports_provider_test.dart` | `0` | `8 / 8` passed (`00:00 +8: All tests passed!`). |
| `flutter test --no-pub test/features/moderation/admin_user_reports_ui_and_routing_test.dart` | `0` | `8 / 8` passed (`00:06 +8: All tests passed!`). |
| `flutter test --no-pub -j 1 test/features/moderation/` | `0` | `53 / 53` passed (`00:41 +53: All tests passed!`). |
| `flutter test --no-pub -j 1` | `0` | `237 / 237` passed (`02:55 +237: All tests passed!`). |

---

## 4. Remaining Limitations

- Live end-to-end Flutter smoke execution against remote staging Supabase (`odfnltinkpjwsafvjbon`) remains `NOT VERIFIED` and out of scope until Cloud deployment approval (database/GoTrue runtime acceptance was independently verified in Milestone 1).

---

**Remediation Complete.** Ready for final independent re-audit of `ADV-F01`–`ADV-F06`.
