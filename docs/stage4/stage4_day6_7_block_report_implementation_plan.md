# LocalExchange — Stage 4 Day 6–7: Blocking & Reporting Implementation Plan

- **Date:** 2026-12-22
- **Target Workspace:** `C:\Projects\LocalExchange` (`branch: main`)
- **Audit Input:** [stage4_day6_7_block_report_gap_audit.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day6_7_block_report_gap_audit.md)
- **Prerequisite Baseline:** Accepted Stage 4 Day 3 local checkpoint (32 local migrations, 177/177 Flutter tests, 23/23 SQL suites, 4/4 HTTP/AAL2 suites).

---

## 1. Implementation Philosophy & Architectural Principles

1. **Zero Peer UUID Exposure in Flutter:** Flutter clients already operate solely on `counterparty_public_id` (`LEX-XXXXXX`), `intent_id`, `match_request_id`, `allocation_id`, and `conversation_id`. Never add `counterparty_user_id` or `reported_user_id` UUIDs to Flutter domain models or client-facing RPC responses.
2. **Server-Derived RPC Boundaries (Defense in Depth):** All client-facing block, unblock, list-blocks, and report-submission workflows must pass through `SECURITY DEFINER` PostgreSQL RPCs with `SET search_path = pg_catalog, public, extensions`, server-verified `auth.uid()` + `account_status = 'active'`, advisory locking, audit logging, and strict error mapping.
3. **Strict Anti-Oracle Privacy:** A blocked peer must **never** be able to probe or deduce who blocked them (`USER_BLOCKED` and `CONVERSATION_UNAVAILABLE` remain neutral). Only a *blocker*'s own caller-owned `user_blocks` rows may drive a `"Blocked by you"` UI indicator or Blocked Users list.
4. **Preserve Financial & Dispute Safety Escape Hatches:** Blocking **must** continue to permit `respond_to_match_request('decline')`, `respond_to_match_request('withdraw')`, `cancel_allocation`, `open_exchange_dispute`, and read-only access to existing conversation history while blocking new discovery, new match requests/acceptances, meeting proposals, completion confirmation, and new messages.
5. **Re-use Existing Category Enum for MVP:** Keep the 6 verified `user_reports.category` values (`suspected_fraud`, `harassment`, `unsafe_location`, `no_show`, `off_platform_solicitation`, `other`) rather than altering database enums mid-sprint, pairing clear helper labels in the Flutter report sheet.

---

## 2. Phased Implementation Overview

| Phase | Scope | Artifacts | Gate |
|---|---|---|---|
| **Phase 1** | Forward PostgreSQL migration (indexes, RLS parity, block/unblock/list RPCs, context-derived report wrapper, admin report RPC decision) | 1 new `.sql` migration under `supabase/migrations/` | Clean replay 33/33 migrations in isolated PostgreSQL 17.12 |
| **Phase 2** | Comprehensive PostgreSQL SQL & HTTP/AAL2 test suite for new trust RPCs, privacy/anti-oracle guarantees & location-share revocation | New `verify_stage4_day6_7_block_and_report.sql` + HTTP checks | 100% SQL + HTTP pass with zero regressions across legacy suites |
| **Phase 3** | Flutter `trust` feature (models, `TrustRepository`, Riverpod providers) + `BlockedUsersNotifier` + Report submission state | `lib/features/trust/` | `flutter analyze` zero issues + unit/provider tests passing |
| **Phase 4** | Flutter UI integration (Discovery card action, Match Detail & Exchange Chat menus/banners, Report Bottom Sheet, Blocked Users Settings screen & route) | `lib/features/trust/presentation/`, `settings`, `discovery`, `matching`, `chat`, `app_router.dart` | Widget/routing tests passing + `100%` `flutter test` pass |
| **Phase 5** | (Optional / MVP-scoped Decision) Admin `user_reports` queue & inspection UI in `lib/features/moderation/` | `moderation` RPCs & UI tab | `aal2` Admin report triage & redaction tests passing |
| **Phase 6** | Controlled Cloud staging rollout (requires explicit owner authorization & fresh backup) + live two-device staging smoke test | Staging Cloud deploy + QA report | All local & staging checks passing |

---

## 3. Detailed Work Breakdown

### Phase 1 — Forward Database Migration (`20261222..._day6_7_trust_block_report_rpcs.sql`)

Create a single, idempotent/forward-only migration containing:

1. **Performance & Audit Indexes:**
   - `CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked_blocker ON public.user_blocks (blocked_user_id, blocker_user_id);`
   - `CREATE INDEX IF NOT EXISTS idx_user_reports_reported_created ON public.user_reports (reported_user_id, created_at DESC);`
   - `CREATE INDEX IF NOT EXISTS idx_user_reports_status_created ON public.user_reports (status, created_at ASC);`
   - `CREATE INDEX IF NOT EXISTS idx_user_reports_allocation ON public.user_reports (allocation_id) WHERE allocation_id IS NOT NULL;`
   - `CREATE INDEX IF NOT EXISTS idx_user_reports_conversation ON public.user_reports (conversation_id) WHERE conversation_id IS NOT NULL;`
2. **RLS & Privilege Hardening on `public.user_blocks`:**
   - Update `user_blocks_select_blocker` and `user_blocks_delete_blocker` to require `public.is_active_platform_user()` (matching `user_blocks_insert_blocker`), and evaluate revoking direct table `INSERT`/`DELETE` from `authenticated` once all tests & clients migrate cleanly to RPCs (Note: verify impact on `verify_stage4_13_a_fixtures.sql`, `verify_stage4_35_hardening.sql`, `verify_stage4_39_batch1.sql`, and `verify_stage4_13_a_http_and_aal2.ps1` before revoking direct `INSERT`/`DELETE`, or tighten via RPC while explicitly scoping any table policy update).
3. **New Server-Derived Block & Unblock RPCs (`SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`, `GRANT EXECUTE` to `authenticated` only):**
   - `public.block_counterparty(p_source_type TEXT, p_source_id UUID, p_reason TEXT DEFAULT NULL, p_idempotency_key UUID DEFAULT NULL) RETURNS JSONB` *(or separate focused RPCs `block_counterparty_from_intent`, `block_counterparty_from_match`, `block_counterparty_from_conversation` sharing an internal private helper `private._create_user_block(v_caller_id, v_target_id, v_reason, v_source_context)`)*:
     - Derives `v_target_user_id` strictly from ownership/participation in `liquidity_intents`, `match_requests`, or `conversations`/`match_allocations`. *(Notice: deriving from `intent_id` / `match_request_id` / `conversation_id` eliminates arbitrary `public_id` harvesting and guarantees real interaction/discovery exposure before blocking!)*
     - Acquires caller advisory lock (`hashtextextended('block_user:' || v_caller_id, 0)`).
     - Enforces `v_caller_id <> v_target_user_id` (`SELF_BLOCK_NOT_ALLOWED`), active account check (`account_status = 'active'`), control-char/PII sanitization and `<= 200` char limit on `reason`.
     - Inserts idempotently into `public.user_blocks` (`ON CONFLICT (blocker_user_id, blocked_user_id) DO NOTHING`, distinguishing already-blocked vs newly-created cleanly without leaking target details).
     - Revokes any active `public.temporary_location_shares` between `(v_caller_id, v_target_user_id)` in both directions (`status = 'revoked'`, `revoked_at = now()`, `current_point = NULL`).
     - Appends `'user_block.created'` to `public.audit_logs` (storing sanitized reason/source type, no raw sensitive target info in caller return).
     - Returns sanitized block record: `{ id, blocked_public_id, blocked_display_name, reason, created_at }` (**no `blocked_user_id` UUID**).
   - `public.unblock_counterparty(p_blocked_public_id TEXT, p_idempotency_key UUID DEFAULT NULL) RETURNS JSONB`:
     - Looks up `v_target_user_id` strictly inside an inner join of `public.user_blocks` + `public.platform_users` where `blocker_user_id = v_caller_id AND pu.public_id = upper(trim(p_blocked_public_id))` (prevents probing arbitrary `public_id`s!).
     - Deletes only the caller's own block row and appends `'user_block.removed'` to `public.audit_logs`.
   - `public.get_my_blocked_users() RETURNS JSONB`:
     - Returns ordered JSON array of caller's active blocks with `block_id`, `blocked_public_id`, `blocked_display_name`, `reason`, `created_at` (**no `blocked_user_id` UUID**).
4. **Proactive Non-Oracle Block Indicator for Caller (`_build_my_match_request_payload` & `_build_conversation_summary`):**
   - Add boolean `is_counterparty_blocked_by_me`: `EXISTS (SELECT 1 FROM public.user_blocks ub WHERE ub.blocker_user_id = p_viewer_user_id AND ub.blocked_user_id = v_counterparty_id)`.
   - **Never** expose `is_blocked_by_counterparty` or mutual block state in client payloads, preserving strict blocker privacy.
5. **Context-Derived User Report Submission Wrapper & Report History RPC:**
   - Extend/wrap `public.submit_user_report` via `public.submit_counterparty_report(p_source_type TEXT, p_source_id UUID, p_category TEXT, p_description TEXT, p_evidence_refs JSONB DEFAULT '{}'::jsonb, p_idempotency_key UUID DEFAULT NULL) RETURNS JSONB`:
     - Supports `p_source_type IN ('match_request', 'allocation', 'conversation')`.
     - Derives `v_reported_user_id`, `v_allocation_id`, and `v_conversation_id` exclusively from verified caller participation on the server!
     - Re-uses exact validation, evidence sanitization, `5/1h` + `15/24h` rate limits, advisory lock, duplicate open-report enforcement, and `'user_report.submitted'` `audit_logs` insert (note: for `match_request` before acceptance, evaluate updating `uq_user_reports_open_interaction` or enforcing a match-request interaction column/evidence check if reporting pre-allocation spam is desired; otherwise scope pre-acceptance interaction via `match_request_id` column on `user_reports` nullable FK `ON DELETE SET NULL`!).
   - `public.get_my_submitted_reports() RETURNS JSONB`:
     - Returns caller's submitted reports (`id`, `reported_public_id`, `category`, `status`, `created_at`, `updated_at`, redacted `description`) without exposing internal UUIDs.
6. **Optional/Recommended Admin Report Review RPCs (for Closed-Loop Safety Operations):**
   - Add `get_admin_user_reports_queue(...)`, `get_admin_user_report_detail(p_report_id UUID)` (allowing `is_admin_user()` + `aal2` + non-self exclusion to view redacted reported conversation messages when `conversation_id` is attached), and `resolve_user_report(...)` updating `status`, `reviewed_by_admin_id`, `resolution_notes`, and `audit_logs`.

---

### Phase 2 — Database SQL & HTTP Regression Verification

Add `supabase/tests/verify_stage4_day6_7_block_and_report.sql` (and HTTP checks in an isolated container matching Day 3 standards):
- Test `block_counterparty` from `intent`, `match_request`, and `conversation`: verify participant enforcement, non-participant denial (`42501`), self-block denial, PII rejection in `reason`, `audit_logs` insert, and zero peer UUID leakage in JSONB response.
- Test `temporary_location_shares` active share automatic revocation upon blocking.
- Test `is_counterparty_blocked_by_me` flag accuracy and anti-oracle guarantee (blocked peer does NOT receive any blocked indicator or distinguishing error).
- Test `unblock_counterparty`: restores discovery & messaging, cannot be abused to enumerate non-blocked `public_id`s, writes `'user_block.removed'` audit log.
- Test `submit_counterparty_report` for both `match_request` (pending/active) and `conversation`: verify context derivation, duplicate open-report block (`23505`), `5/1h` rate limit, 4 KB evidence rejection, reporter cannot modify/delete report, reported user receives 0 rows on `user_reports` `SELECT`, moderator (`role='moderator'`) receives 0 rows, and non-self `aal2` admin sees expected detail.
- Re-run all legacy SQL suites (`verify_stage2_schema.sql`, `verify_stage4_35_hardening.sql`, `verify_stage4_39_batch1.sql`, `verify_stage4_3_f_cld_03_blocked_pair.sql`, `verify_stage4_13_a_fixtures.sql`, `verify_stage4_45_m6_a_authorization_remediation.sql`, `verify_day3_conversations_and_chat.sql`) in disposable PostgreSQL 17.12 to ensure zero breakage.

---

### Phase 3 — Flutter Data, Domain & Provider Layer (`lib/features/trust/`)

Create a cohesive `trust` feature following the exact Riverpod + `SupabaseBootstrapResult` + `@visibleForTesting` RPC-override architecture used in `chat`, `matching`, and `moderation`:

- `lib/features/trust/domain/blocked_user.dart`: `BlockedUser` (`blockId`, `publicId`, `displayName`, `reason`, `createdAt`).
- `lib/features/trust/domain/user_report.dart`: `UserReportCategory` enum matching the 6 DB codes (`suspected_fraud`, `harassment`, `unsafe_location`, `no_show`, `off_platform_solicitation`, `other`) with user-friendly labels/hints, `UserReportStatus` enum, `UserReportSummary`, `ReportSourceType` (`matchRequest`, `allocation`, `conversation`).
- `lib/features/trust/domain/trust_state.dart`: `BlockedUsersState`, `ReportSubmissionState`.
- `lib/features/trust/data/trust_repository.dart`:
  - `TrustRepository` abstract class + `SupabaseTrustRepository`:
    - `fetchBlockedUsers()` -> `get_my_blocked_users`
    - `blockCounterparty({sourceType, sourceId, reason, idempotencyKey})` -> `block_counterparty`
    - `unblockUser({required String blockedPublicId, idempotencyKey})` -> `unblock_counterparty`
    - `submitReport({sourceType, sourceId, category, description, idempotencyKey})` -> `submit_counterparty_report`
    - `fetchMySubmittedReports()` -> `get_my_submitted_reports`
  - Specific domain mapping for `SELF_BLOCK_NOT_ALLOWED`, `REPORT_ALREADY_OPEN` (`23505`), `RATE_LIMIT_EXCEEDED` (`429`), `INTERACTION_CONTEXT_REQUIRED`, `INVALID_REPORT_DESCRIPTION`, `INVALID_REASON`, `ACCOUNT_SUSPENDED`, `UNAUTHORIZED`.
  - Masked logging via `AppLogger` (only `LEX-XXXXXX`, UUID ids, and error codes — never phone numbers or free-text reasons/descriptions).
- `lib/features/trust/presentation/trust_provider.dart`:
  - `trustRepositoryProvider`
  - `blockedUsersProvider` (`NotifierProvider<BlockedUsersNotifier, BlockedUsersState>`) — cleared on sign-out, auto-refreshes `discoveryProvider`, `matchesProvider`, and `chatConversationsProvider` / `chatThreadProvider` after block/unblock mutations so stale candidate cards and cached action bars update immediately.
  - `reportSubmissionProvider` (handles submission state and idempotency key lifecycle cleanly on validation vs transient failures).
- Update existing domain models minimally:
  - `MatchRequestRecord` & `ExchangeConversationSummary`: parse `isCounterpartyBlockedByMe` (`json['is_counterparty_blocked_by_me'] == true`).

---

### Phase 4 — Flutter UI & Routing Integration

1. **Routing ([route_names.dart](file:///C:/Projects/LocalExchange/lib/app/router/route_names.dart), [app_router.dart](file:///C:/Projects/LocalExchange/lib/app/router/app_router.dart)):**
   - Add `/settings/blocked-users` (`RouteNames.blockedUsersName = 'blockedUsers'`) under protected authenticated routes (and optionally `/settings/reports` if user report status history is surfaced in MVP).
2. **Blocked Users Management Screen (`lib/features/trust/presentation/blocked_users_screen.dart`):**
   - Linked from a new `"Blocked Users"` tile in [settings_placeholder_screen.dart](file:///C:/Projects/LocalExchange/lib/features/settings/presentation/settings_placeholder_screen.dart).
   - Displays masked peer identity (`displayName` + `LEX-XXXXXX`), optional block reason, timestamp, and **Unblock** action with confirmation dialog (`"Unblocking allows matching and messaging with this user again."`).
3. **Reusable Confirmation & Report Sheets (`lib/features/trust/presentation/widgets/`):**
   - `BlockUserConfirmDialog`: explains non-custodial effects (hides discovery/future matches, stops chat/completion, preserves dispute & cancellation escape hatches), optional sanitized `reason` field (<=200 chars).
   - `SubmitUserReportSheet`: category picker (with clear safety descriptions), validated description box (10–2000 chars live counter, stripping/rejecting obvious PII hints before submit), explicit privacy notice (`"Reports are confidential and reviewed by platform safety admins; the reported user is not notified"`), plus optional `"Also block this user"` toggle for seamless safety protection in one flow!
4. **In-Context Entry Points:**
   - **Discovery ([discover_intents_screen.dart](file:///C:/Projects/LocalExchange/lib/features/discovery/presentation/discover_intents_screen.dart)):** Add subtle overflow (`PopupMenuButton`) on each candidate card for **Block User** (`sourceType: 'intent'`). Do **not** allow reporting from Discovery since no interaction context exists.
   - **Match Request Detail ([match_request_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/matching/presentation/match_request_detail_screen.dart)):** Add AppBar overflow menu with **Block Peer** / **Unblock Peer** and **Report Peer**; show clear banner + keep **Withdraw** / **Decline** / **Cancel** / **Open Dispute** accessible if `isCounterpartyBlockedByMe == true`.
   - **Exchange Chat ([exchange_chat_screen.dart](file:///C:/Projects/LocalExchange/lib/features/chat/presentation/exchange_chat_screen.dart)):** Add AppBar overflow menu with **Block Peer** / **Unblock Peer** and **Report Peer**; show caller-only read-only banner (`"You blocked this peer. Unblock in Settings or from this menu to resume coordination."`) when `conv.isCounterpartyBlockedByMe == true` (never revealing if the *other* user blocked the caller).
5. **Flutter Automated Tests (`test/features/trust/`):**
   - Repository unit tests (error code mapping, idempotency key handling, log redaction, null/malformed guards).
   - Provider state tests (`blockedUsersProvider` block/unblock cross-invalidation of discovery/matches/chat, sign-out reset, report retry preserving idempotency key on transient failure).
   - Widget tests across Discovery, Match Detail, Exchange Chat, Blocked Users screen, and Report validation (10–2000 chars).

---

### Phase 5 — Admin Report Triage Integration (Conditional / Post-Core MVP)

If closed-loop UI triage for `user_reports` is required inside the Jan 10 MVP window (otherwise tracked as an Admin SQL/runbook operation until Cloud M-admin accounts are provisioned):
- Implement `get_admin_user_reports_queue`, `get_admin_user_report_detail` (with Day-3-compatible scoped message reading), and `resolve_user_report` strictly gated by `public.is_admin_user()` + `aal2` + non-self exclusion.
- Add an **Admin Reports** sub-view to `ModerationDashboardScreen` visible **only** when `ModerationCapabilities.isAdmin == true`.

---

### Phase 6 — Staging Synchronization & Live Verification Gates

1. Deploy accepted Day 3 migrations (`20261220150000`, `20261221120000`) + Day 6–7 migration cleanly to Cloud staging (`odfnltinkpjwsafvjbon`) under explicit owner authorization & fresh `pg_dump` backup.
2. Execute `verify_stage4_day6_7_block_and_report` checks and `flutter test` (`100%` passing, `flutter analyze` 0 issues).
3. Perform two-emulator (`emulator-5554` / `emulator-5556`) staging E2E verification covering: Block from Chat -> Discovery disappearance & `CONVERSATION_UNAVAILABLE` neutrality -> Match Detail escape-hatch verification -> Report submission -> Blocked Users Settings list & Unblock recovery.

---

## 4. Recommended Implementation Order & Completion Criteria

1. **Step A (Database & SQL Tests):** Author Phase 1 migration + Phase 2 SQL/HTTP suite -> Verify `33/33` migrations and `100%` SQL/HTTP suites pass in disposable PG 17.12. *(Hard gate before starting Flutter)*
2. **Step B (Flutter Core `trust` Layer):** Build `lib/features/trust/domain`, `data`, `presentation` + repository/provider tests -> `flutter analyze` 0 issues.
3. **Step C (UI Entry Points & Settings Screen):** Wire Discovery, Match Detail, Exchange Chat, Report Sheet, Blocked Users Settings & widget tests -> `flutter test` 100% pass.
4. **Step D (Optional Phase 5 + Cloud Staging):** Admin report RPCs/UI (if in-scope before Jan 10) + Staging deploy & two-device QA signoff.

### Explicit Definition of Done (Day 6–7)
- Zero internal `platform_users.id` UUIDs exposed to or required from the Flutter client.
- Zero blocker-oracle leaks in error strings, Realtime events, or match/chat JSON payloads.
- All 33 migrations replay cleanly from scratch on PostgreSQL 17.12; all SQL, HTTP/AAL2, and Flutter tests pass with zero warnings (`flutter analyze` clean).
- `git diff --check` passes and existing Day 3 security invariants remain intact.
