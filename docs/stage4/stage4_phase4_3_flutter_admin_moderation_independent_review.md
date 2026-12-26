# LocalExchange — Independent Flutter Admin Moderation Security & Quality Review

**Date (UTC):** 2026-12-25  
**Reviewer Mode:** Strictly Read-Only Independent Audit  
**Workspace:** `C:\Projects\LocalExchange`  
**Git Branch / HEAD:** `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`  
**Contract Baseline:** Working-tree Migrations `#40`–`#43` ([stage4_phase4_3_cls02_runtime_verification_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_phase4_3_cls02_runtime_verification_report.md))

---

## 1. Executive Verdict

**Verdict:** **`ACCEPT WITH CONDITIONS`**

The CLS-02 Part 2 Flutter Admin User Reports implementation satisfies core security and privacy requirements (`0` `CRITICAL` or `HIGH` security findings): server-authoritative `D1` role/AAL2 boundaries, strict isolation from direct `public.messages` queries, forced `bodyText = null` deletion redaction (`D2`), fixed 30-day/resolution-windowed chat inspection without lookback overrides (`D3`/`D6`), omission of appeals (`D4`), server-only priority ranking (`D5`), synchronous revocation/downgrade cache clearing, and complete non-regression of moderator dispute flows.

Acceptance for production/Stage 4 closure is **conditioned** on remediating three **`MEDIUM`** defects identified by this independent review before Stage 4 closure:
1. **`ADV-F01` (`MEDIUM`):** `AdminUserReportDetailScreen` formats timestamps through `formatModeratorTimestamp()` (`.toLocal()`) while appending literal `' UTC'`, displaying local device time mislabeled as UTC on non-UTC devices.
2. **`ADV-F02` (`MEDIUM`):** `AdminUserReportDetailScreen` (and queue screen) conflates `report_access_denied` with `!capabilities.isAdmin`, displaying `'Administrator Access Only'` to valid AAL2 admins denied a self-involved/`appealed` report and mislabeling a `/moderation` navigation button `'Back to Reports Queue'`.
3. **`ADV-F03` (`MEDIUM`):** New test suites have unverified claims (`startReview` never called in provider/UI tests; parameter-change idempotency key rotation claimed in test title at `admin_user_reports_provider_test.dart:608` but never executed; `loadOlderMessages`, `reloadMessages`, no-conversation detail, and `REPORT_ACCESS_DENIED` UI paths untested; `_settleMicrotasks` relies on a fixed `40ms` wall-clock delay).

*(Two `LOW` defects—`ADV-F04` spinner lock race on `refresh()` during `startReview`, and `ADV-F05` 1-frame stale detail flash across report navigation—plus `ADV-F06` `INFORMATIONAL` UI/polish notes are also documented below.)*

---

## 2. Git Preservation Audit

Verified via read-only `git rev-parse`, `git status --short`, `git diff --cached --stat`, and `git diff --stat`:
- **Branch / HEAD:** `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`.
- **Staged Entries Preserved:** All `28` pre-existing staged entries (`9103` insertions, `103` deletions across `.github/workflows`, `docs/stage4`, `lib/features/identity`, `supabase/functions/reconcile-account-deletions`, migrations `#39`–`#42`, SQL tests, and `account_deletion_test.dart`) remain untouched in `.git/index`.
- **SQL & Dependencies Untouched:** Migrations `#01`–`#43`, `supabase/tests/*`, `supabase/functions/*`, and `pubspec.yaml` were not modified during Flutter implementation.
- **Unstaged App Changes Strictly Scoped:** Only 4 tracked files modified ([route_names.dart](file:///C:/Projects/LocalExchange/lib/app/router/route_names.dart), [app_router.dart](file:///C:/Projects/LocalExchange/lib/app/router/app_router.dart), [moderation_provider.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderation_provider.dart), [moderation_dashboard_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderation_dashboard_screen.dart)), 12 new `lib/features/moderation/` files added, 3 new `test/features/moderation/` suites added, and Milestone 2 reports written.

---

## 3. Authorization & Routing Review

| User State | Router (`app_router.dart`) | UI Layer (`Dashboard`, `QueueScreen`, `DetailScreen`) | Provider Layer (`AdminUserReports*`) | Server Contract (`#40`–`#43`) | Status |
|---|---|---|---|---|---|
| Active Admin + AAL2 | Permitted on `/moderation`, `/moderation/reports`, `/moderation/reports/:reportId` (`L124-149`) | Shows Admin Reports card (`Dashboard L316-346`) and triage screens | `caps.isAdmin == true` permits queue/detail/messages/mutations | `_require_cls02_admin_caller()` permits | **PASS** |
| Admin + AAL1 | Redirected from `/moderation/reports*` to `/moderation` (`L134-138`) | Renders `ModeratorMfaGateView` (`QueueScreen L76`, `DetailScreen L162`) | `caps.isAdmin == false`; `0` report RPCs called | `42501 MFA_REQUIRED` | **PASS** |
| Moderator + AAL2 | Redirected from `/moderation/reports*` to `/moderation` (`L142-147`); disputes preserved | Hides Admin Reports card; screens block with `'Administrator Access Only'` | `caps.isAdmin == false`; `0` report RPCs called | `42501 FORBIDDEN_ADMIN_ONLY` | **PASS** |
| Ordinary User | Redirected from all `/moderation*` routes to `/home` (`L139-141`) | Entry hidden in Settings; screens fail closed if mounted directly | `caps.isAdmin == false`; `0` report RPCs called | `42501 FORBIDDEN_ADMIN_ONLY` | **PASS** |
| Suspended Admin | Redirected to `/home` (`canAccessModeration == false`) | Fail-closed blocked view | `caps.isAdmin == false`; `0` report RPCs called | `42501 ACCOUNT_SUSPENDED` | **PASS** |
| Revoked Admin | `ModerationRouterListenable` watches `(status, canAccessModeration, requiresMfaStepUp, isAdmin, reason)` (`moderation_provider.dart:246-254`) -> redirects off `/moderation*` | Renders blocked view; no cached report cards remain | `invalidateOnAuthorizationFailure` clears capability (`L280`, `L609`, `L853`, `L1015`) & empties queue/detail/messages | `42501 FORBIDDEN_ADMIN_ONLY` | **PASS** (UX copy/route nuance in `ADV-F02`) |
| Expired Session | Redirected to `/welcome` when unauthenticated | `Session Expired` screen with Sign Out CTA (`QueueScreen L62`, `DetailScreen L148`) | `session_expired` triggers capability invalidation & clears state | `PGRST301` / `42501 UNAUTHORIZED` | **PASS** |
| Token Refresh Downgrades to AAL1 | Capability re-query triggers `ModerationRouterListenable` -> redirects `/moderation/reports*` to `/moderation` | Shows MFA gate; zero report details retained | `build()` rebuilds when `isAdmin` flips `true -> false`, clearing `items`, `detail`, `messagesPage`, `messages` | `42501 MFA_REQUIRED` | **PASS** |

- **No Route Redirect Loops:** Checked all paths (`isLoading`, `requiresMfaStepUp`, `!canAccessModeration`, `isAdminReportsRoute && !isAdmin`). All transitions terminate cleanly on `/moderation` or `/home`.
- **PostgreSQL Remains Authoritative:** Client checks gate UX/avoid wasted network calls only; all 5 RPCs independently re-verify role, status, AAL2, and non-self-involvement on the server.

---

## 4. Five-RPC Contract Audit (vs. Migrations `#40`–`#43`)

| RPC (Authoritative Migration) | Dart Caller & Parameters | Response Fields & Nullability | Enum & Cursor Semantics | Error Codes Mapped | Verdict |
|---|---|---|---|---|---|
| `public.get_admin_user_reports_queue` (`#41`, `#43`) | Exact 7 params (`p_status_filter`, `p_category_filter`, `p_sort_order`, `p_limit`, `p_cursor_priority_rank`, `p_cursor_created_at`, `p_cursor_id`) (`admin_user_reports_repository.dart:176-187`) | All 19 item keys + 7 envelope keys parsed 1:1 (`admin_user_report_queue.dart:209-344`). `updated_at`, `allocation_id`, `conversation_id`, `reviewed_by_admin_public_id`, `review_started_at`, `resolved_at`, `next_cursor` nullable handled safely | Excludes `'appealed'` across filters & statuses; validates `priority` vs `priority_rank` (`1..3`); requires valid `next_cursor` whenever `has_more == true` | `FORBIDDEN_ADMIN_ONLY`, `MFA_REQUIRED`, `ACCOUNT_SUSPENDED`, `UNAUTHORIZED`, `INVALID_REPORT_FILTER`, `INVALID_LIMIT`, `INVALID_CURSOR` | **PASS** |
| `public.get_admin_user_report_detail` (`#41`, `#43`) | Exact param `p_report_id` (`L220-221`) | All keys (`report`, `reporter`, `reported_user` + `prior_reports_count`, nullable `allocation`, `session`, `timeline`, `timeline_truncated`, nullable `conversation_summary`) match 1:1 (`admin_user_report_detail.dart`) | Enforces valid report status & priority; handles `null` `allocation`, `session`, `conversation_summary` cleanly | Adds `REPORT_ACCESS_DENIED`, `INVALID_REPORT` | **PASS** (UI omits optional `allocation` timestamps/reason — `ADV-F06`; timestamp label bug — `ADV-F01`) |
| `public.get_admin_user_report_messages` (`#42`, `#43`) | Exact 4 params (`p_report_id`, `p_limit=50`, `p_before_created_at`, `p_before_id`) (`L270-276`) | All 17 envelope fields & 6 message fields match 1:1 (`admin_user_report_messages.dart`) | Requires `lookback_days == 30`, `window_end_source in {'resolved_at','now'}`, valid UTC bounds, paired cursor when `has_more == true` | Paired cursor checked client- & server-side (`invalid_cursor`) | **PASS** |
| `public.start_user_report_review` (`#40`, `#43`) | Exact params (`p_report_id`, optional `p_idempotency_key`) (`L309-313`) | `report_id`, `status ('under_review')`, `reviewed_by_admin_public_id`, `review_started_at` match 1:1 | Rejects anything except `under_review` | `REPORT_ALREADY_IN_REVIEW`, `REPORT_ALREADY_RESOLVED`, `CONCURRENT_REPORT_MODIFICATION`, `IDEMPOTENCY_CONFLICT` | **PASS** |
| `public.resolve_user_report` (`#41`, `#43`) | Exact 4 params (`p_report_id`, `p_outcome`, `p_resolution_notes`, optional `p_idempotency_key`) (`L357-363`) | `report_id`, `status`, `review_started_at`, `resolved_at`, `reviewed_by_admin_public_id`, `resolution_notes`, `notification_enqueued` match 1:1 | Allows `resolved_action_taken` / `resolved_dismissed` only; control-char normalization mirrors `[[:cntrl:]]+` | `INVALID_RESOLUTION_OUTCOME`, `INVALID_RESOLUTION_NOTES`, `REPORT_ALREADY_RESOLVED`, `CONCURRENT_REPORT_MODIFICATION`, `IDEMPOTENCY_CONFLICT` | **PASS** |

---

## 5. Data Privacy & Message Inspection Audit

- **Zero Direct `messages` Access:** Full scan confirmed zero `.from('messages')` or other PostgREST `.from(...)` queries in `lib/` or `test/`. Only `get_admin_user_report_messages` is invoked by admin report code.
- **Forced Redaction on Deleted Messages (`D2`):** `AdminUserReportMessage.fromJson` (`admin_user_report_messages.dart:25-26`) sets `bodyText = isDeleted ? null : json['body_text']?.toString()`. Additionally, `AdminUserReportMessagesCard` (`L200-203`) checks `msg.isDeleted ? '[Message deleted by sender — content redacted]' : (msg.bodyText ?? '')`. Even if malformed JSON injects `body_text` with `is_deleted: true`, content cannot reach UI or memory (`bodyText == null`).
- **Lookback & Upper Ceiling Enforcement (`D3`, `D6`):** Zero date-range pickers, lookback expanders, or deleted-message recovery actions exist in `AdminUserReportMessagesCard` or `AdminUserReportDetailScreen`. Reports without `conversation_summary` render `'No verified conversation is associated with this report.'` and never call `get_admin_user_report_messages`.
- **Log Safety:** `SupabaseAdminUserReportsRepository._invokeRpc` (`L110-136`) logs only label, HTTP/Postgrest error code, or `err.runtimeType` — never raw `err.message`, descriptions, notes, or message bodies.
- **Timestamp Display Defect (`ADV-F01`):** While models store `.toUtc()`, `AdminUserReportDetailScreen` uses `formatModeratorTimestamp(...)` (`.toLocal()`) with `' UTC'` appended!

---

## 6. Async State, Concurrency & Cache Security Review

- **Logout / User Switch / AAL Downgrade Cache Clearing:** Verified `AdminUserReportsQueueNotifier.build()` and `AdminUserReportDetailNotifier.build()` watch both `moderationCapabilityProvider.select((s) => s.capabilities.isAdmin)` and `authProvider.select((s) => s.session?.user.id)`. Any user swap, sign-out, AAL downgrade, or revocation increments `_generation` / `_messagesGeneration` and clears `items`, `detail`, `messagesPage`, and `messages`. In-flight RPC responses check `_disposed || _generation != expectedGen` before committing state.
- **Concurrent Mutation & Pagination Guards:** `loadNextPage`, `loadOlderMessages`, `startReview`, and `resolveReport` guard against duplicate simultaneous invocations.
- **Identified Async Edge Defects:**
  - `ADV-F04` (`LOW`): Queue `refresh()` during an in-flight `startReview` bumps `_generation` without cancelling or resetting `startingReviewReportIds`, causing `startReview`'s generation check (`admin_user_reports_provider.dart:230, 258`) to skip cleanup and leave that report card spinner stuck.
  - `ADV-F05` (`LOW`): Switching from Report A to Report B flashes Report A's `detail` for 1 frame before `initState`'s microtask runs (`admin_user_report_detail_screen.dart:204` lacks `detailState.activeReportId == widget.reportId`).

---

## 7. Report Resolution Workflow Review

- **D4 Outcomes Only:** `AdminUserReportOutcome` accepts solely `resolved_action_taken` and `resolved_dismissed`. No `'appealed'` filter chip, enum option, route, or button exists anywhere in admin triage.
- **Two-Step Confirmation & Double-Tap Protection:** `AdminUserReportResolveSheet` disables inputs and submits once (`_isSubmitting`), normalizes/validates `10..2000` note length, requires `AlertDialog` confirmation (`Confirm Resolution`), reuses idempotency keys on `NetworkException`/`TimeoutException`, rotates on changed outcome/notes, and refreshes both queue & detail after commit.
- **Outbox vs Push Distinction:** Success messages accurately state whether the generic update was queued in `notification_events` (`"queued in notification outbox"`) vs deferred (`"Notification outbox enqueue failed cleanly and can be retried; resolution remains committed."`). Zero internal notes/evidence appear in notification text.

---

## 8. UI & Accessibility Review

- **Visual Consistency:** Uses `AppTheme`, `AppTokens` (`AppColors`, `AppSpacing`, `AppRadius`), `LexPrimaryButton` / `LexSecondaryButton`, `LexLoadingIndicator`, `LexEmptyState`, `LexErrorState`, and `ModerationAccessBlockedView`.
- **Priority Clarity:** `High Priority` (`errorContainer`), `Medium Priority` (`warningContainerLight/Dark`), and `Standard Priority` (`surfaceContainerHighest`) render cleanly in light/dark themes without client overrides.
- **UX Defects Found:** `ADV-F01` misleading `' UTC'` labels on local-converted timestamps (`DetailScreen`), `ADV-F02` misleading `'Administrator Access Only'` / `'Back to Reports Queue'` (`/moderation`) on `report_access_denied`.

---

## 9. Test Quality Review

Inspected all 3 suites under `test/features/moderation/`:
- **`admin_user_reports_models_and_repo_test.dart` (6 tests):** Strong coverage of JSON serialization, D2 tampered deleted body redaction, D4/D5 enum guards, exact 5 RPC signatures/params, and exhaustive error-code mapping + `debugPrint` leak check. *(Caveat: test #5 uses `rpcCaller` override, which proves RPC param correctness rather than scanning for direct table queries.)*
- **`admin_user_reports_provider_test.dart` (4 tests):**
  - Verifies Admin AAL1, Moderator AAL2, User, Suspended Admin denial (`0` RPCs), concurrent `loadNextPage` dedup, `FORBIDDEN_ADMIN_ONLY` cache clearing, `tokenRefreshed` AAL1 downgrade clearing, idempotent key reuse on timeout retry, and `notification_enqueued: false` messaging.
  - **Gap (`ADV-F03`):** Test at `L608` states `'rotates on parameter change'` in its description, but only invokes `resolveReport` twice with identical outcome/notes (rotation is never executed); `startReview`, `loadOlderMessages`, and `reloadMessages` are completely unexercised; `_settleMicrotasks` uses a fixed `40ms` delay (`L371`).
- **`admin_user_reports_ui_and_routing_test.dart` (4 tests):**
  - Verifies moderator isolation + `/moderation/reports*` redirect, Admin AAL1 MFA gate + AAL2 `mfaChallengeVerified` unlock to `/moderation/reports`, queue empty/error/filter states without `Appealed`, detail `D2` redaction placeholder + `D3/D6` disclosure + `AlertDialog` resolve confirmation.
  - **Gap (`ADV-F03`):** No widget test verifies queue `Start Review` button, `loadOlderMessages` button pagination, category/sort dropdown selection, `hasVerifiedConversation == false` detail state, or `REPORT_ACCESS_DENIED` UI behavior.

### Independent Tool Execution in This Session
- `flutter analyze --no-pub`: **PASSED** (`No issues found!`, `EXIT=0`, 6.5s).
- `flutter test --no-pub -j 1 test/features/moderation/`: Initially hit a transient Windows post-restart WebSocket `403` loopback issue (`task-1608`); when re-run with `$env:NO_PROXY = "127.0.0.1,localhost"`, **44 / 44 tests PASSED** (`EXIT=0`, `task-1612`, 27s: 14 new CLS-02 tests + 30 existing moderation tests).

---

## 10. Findings & Remediation Priorities

| ID | Severity | Location | Verified Evidence | Impact | Verification / Reproduction | Recommended Correction | Blocks Final Release? |
|---|---|---|---|---|---|---|---|
| **`ADV-F01`** | **MEDIUM** | [admin_user_report_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_report_detail_screen.dart#L342-L625) | Lines `344, 351, 372, 550, 621` format timestamps using `formatModeratorTimestamp(dt)` (which converts `dt.toLocal()` in [moderator_mfa_gate_view.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/widgets/moderator_mfa_gate_view.dart#L138-L145)) and append `' UTC'`. | Displays local wall-clock time mislabeled as `UTC` on any non-UTC client timezone (e.g., IST `+05:30`), contradicting Migration `#43` UTC auditability. | Inspect timestamps on any non-UTC host (`dt.toUtc()` differs from `dt.toLocal()`). | Extract shared `formatModeratorUtcTimestamp(DateTime? dt)` using `dt.toUtc()` and use it wherever `' UTC'` is displayed (matching `AdminUserReportMessagesCard._formatUtcTimestamp`). | Yes (condition before Stage 4 release) |
| **`ADV-F02`** | **MEDIUM** | [admin_user_report_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_report_detail_screen.dart#L174-L187), [admin_user_reports_queue_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_reports_queue_screen.dart#L88-L102) | When `detailState.isAccessDenied` triggers due to `report_access_denied` (self-involved or `appealed` report) while `capState.capabilities.isAdmin` is `true`, screen renders title `'Administrator Access Only'` and primary button `'Back to Reports Queue'` calling `context.go(RouteNames.moderationPath)`. | Confuses valid admins with a false role error and navigates them to `/moderation` instead of `/moderation/reports` (or `context.pop()`). | Open a self-involved report as an AAL2 admin -> RPC returns `42501 REPORT_ACCESS_DENIED`. | Split `!capState.capabilities.isAdmin` (`'Administrator Access Only'` -> `RouteNames.moderationPath`) from `report_access_denied` (`'Report Access Denied'` -> `RouteNames.adminUserReportsPath` / `context.pop()`). | Yes (condition before Stage 4 release) |
| **`ADV-F03`** | **MEDIUM** | [admin_user_reports_provider_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/admin_user_reports_provider_test.dart#L370-L721), [admin_user_reports_ui_and_routing_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/admin_user_reports_ui_and_routing_test.dart) | Test title at `L608` claims parameter-change idempotency key rotation without testing a changed call; `startReview`, `loadOlderMessages`, `reloadMessages`, no-conversation UI, sort/category dropdown changes, and `REPORT_ACCESS_DENIED` are untested; `_settleMicrotasks` uses `Future.delayed(40ms)`. | Leaves key mutation, pagination, and denial branches unverified in automated tests and introduces parallel-run timing sensitivity. | Read `admin_user_reports_provider_test.dart:607-721` and compare tested methods against `admin_user_reports_provider.dart`. | Add tests for parameter-change idempotency rotation, `startReview` (success, conflict, queue refresh), `loadOlderMessages`, no-conversation state, dropdown filters/sorts, `report_access_denied`, and replace `40ms` sleep with deterministic async waiting. | Yes (condition before Stage 4 release) |
| **`ADV-F04`** | **LOW** | [admin_user_reports_state.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/admin_user_reports_state.dart#L45), [admin_user_reports_provider.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_reports_provider.dart#L89-L260) | `QueueState.isBusy` excludes `startingReviewReportIds.isNotEmpty`; `refresh()` preserves `startingReviewReportIds` while incrementing `_generation`, so `startReview`'s `_generation != gen` early exit (`L230`, `L258`) never removes the ID. | Pull-to-refresh during in-flight `startReview` leaves that card's `"Start Review"` spinner stuck until filter reset. | Tap `"Start Review"`, immediately trigger `RefreshIndicator` before RPC resolves. | Either remove `normalizedId` from `startingReviewReportIds` cleanly even if superseded, or clear `startingReviewReportIds` in `refresh()`. | No (fix recommended with `ADV-F01`–`ADV-F03`) |
| **`ADV-F05`** | **LOW** | [admin_user_report_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_report_detail_screen.dart#L190-L208) | `_buildBody` reads `detailState.detail` without requiring `detailState.activeReportId == widget.reportId` while `initState` loads asynchronously via `Future.microtask`. | Navigating from Report A to Report B flashes Report A's cached detail/messages for 1 frame (or if microtask hasn't replaced state). | Open Report A, return to queue, push Report B. | Treat `detailState.activeReportId != widget.reportId` as loading (`LexLoadingIndicator`) and never render another report's cached detail/messages. | No (fix recommended with `ADV-F01`–`ADV-F03`) |
| **`ADV-F06`** | **INFO** | [admin_user_report_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_report_detail_screen.dart#L484-L542), [admin_user_reports_queue_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/admin_user_reports_queue_screen.dart#L116-L164) | `_ReportParticipantCard` prints `participant.accountStatus.name` (`pendingDeletion`); `_ReportAllocationSessionCard` omits allocation `reservedAt`/`completedAt`/`cancelledAt`/`cancellationReason`; queue dropdowns use `initialValue` without `ValueKey`. | Minor cosmetic polish & future reset resilience. | Inspect lines `484-542` & `116-164`. | Format human-readable `AccountStatus` label, optionally display allocation timestamps/reason, and add `ValueKey` on dropdowns if external reset is added. | No |

---

## 11. Overall Acceptance Matrix

| Domain | Classification | Evidence |
|---|---|---|
| Git baseline & 28 staged entries preserved | **PASS** | `git status --short`, `git diff --cached --stat`, migrations `#01`–`#43` untouched |
| Authorization (`D1`: Admin + AAL2 vs AAL1 / Mod / User / Suspended / Revoked / Expired / Downgrade) | **PASS** | Router guards + fail-closed capability checks + synchronous revocation clearing + `42501` RPCs |
| All 5 RPC contracts (`#40`–`#43`) | **PASS** | 1:1 parameter & JSONB schema alignment, PostgreSQL error mappings verified |
| Data privacy (`D2`–`D6`: zero `public.messages` table queries, forced deleted redaction, bounded window, no appeals, no content logs) | **PASS** (UI UTC timestamp display defect `ADV-F01` logged as **MEDIUM**) | Repo scan (`0` `.from()` queries), `AdminUserReportMessage.fromJson`, `AdminUserReportMessagesCard`, `AdminUserReportResolveSheet` |
| Async & cache security | **PASS WITH MINOR ISSUE** | Generation tokens & AAL downgrade clears work (`ADV-F04`, `ADV-F05` logged as `LOW`) |
| Resolution workflow (`D4` confirmation, idempotency, outbox wording) | **PASS** | `AdminUserReportResolveSheet` & `AdminUserReportDetailNotifier` |
| UI & accessibility | **PASS WITH CONDITIONS** | Material 3 theme/tokens reused (`ADV-F01`, `ADV-F02` require cleanup) |
| Test quality & automated suites | **CONDITIONAL** | 44/44 moderation tests pass with `NO_PROXY=127.0.0.1,localhost`; gaps captured in `ADV-F03` |

---

## 12. Remaining Blockers

1. **Before Final Stage 4 Sign-Off (Software Remediation Conditions):** Address `ADV-F01` (UTC formatter), `ADV-F02` (`report_access_denied` title/navigation), and `ADV-F03` (missing provider/UI test assertions & deterministic wait helper), along with `LOW` polish `ADV-F04`–`ADV-F05`.
2. **Infrastructure / Promotion (External to Phase 2):** Live Flutter end-to-end verification against staging (`odfnltinkpjwsafvjbon`) stays `BLOCKED` / `NOT VERIFIED` until owner approval for Cloud deployment.

---

**Independent Review Verdict: `ACCEPT WITH CONDITIONS` (No code modified; ready for owner decision on targeted remediation before Stage 4 release closure).**
