# LocalExchange — Stage 4.45 Batch 1: Read-Only Dispute & Runtime Reliability Audit

**Date:** 2026-12-11  
**Workspace:** `C:\Projects\LocalExchange`  
**Cloud Project Ref:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `production` Cloud)  
**Deployed Migrations Audited:** `24` (`202611270001` through `20261210160000`)  
**Scope:** Strictly read-only security, lifecycle, idempotency, Flutter UI, and Cloud configuration audit (zero code, migration, DB, role, config, or Git changes).

---

## 1. Executive Summary

The backend security architecture for exchange disputes and 24-hour SHA-256 idempotency is **sound and well-hardened** across both local SQL definitions and the live `odfnltinkpjwsafvjbon` Cloud deployment. All 25 public tables have RLS enforced, server-controlled moderator checks prevent client privilege escalation or self-resolution, `open_exchange_dispute` atomically freezes allocations/sessions/chat and revokes live location shares without releasing liquidity or applying automatic penalties, and all 12 idempotent RPCs enforce built-in SHA-256 fingerprinting and strict 24-hour TTL boundaries under advisory locks.

No **P0** vulnerabilities were identified. One **P1** operational blocker prevents live Cloud end-to-end verification and production dispute handling (`0` moderator/admin accounts exist on Cloud and zero moderator resolution UI exists in Flutter). Four **P2** client/reliability improvements (expired JWT `PGRST301` error mapping, modal/provider shared error leakage on `OpenDisputeSheet`, contradictory UI copy in `_DualConfirmationSection` on `resolved_completed`, and in-memory-only retry key survival across process restarts) and three **P3** minor/coverage items were identified for planned follow-up batches.

---

## 2. Dispute Participant Workflow Findings

| Check | Status | Observed Evidence |
|---|---|---|
| Participant Opening UI & Repo | **PASS** | `OpenDisputeSheet` (`lib/features/matching/presentation/widgets/open_dispute_sheet.dart:14-193`) renders reason selector (`DisputeReasonCode`), factual guidance banner, `DisputeValidator.validateDescription` (`10..2000` normalized chars), and calls `MatchesNotifier.openExchangeDispute` -> `SupabaseMatchingRepository.openExchangeDispute` (`lib/features/matching/data/matching_repository.dart:515-578`). |
| Participant Ownership & Account Status | **PASS** | `open_exchange_dispute` (`20261210160000:3132-3213`) requires `auth.uid() IS NOT NULL`, active `platform_users` row (`account_status = 'active'`), and locks `match_allocations` filtered by `v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)`. Non-participants receive `ALLOCATION_NOT_FOUND` (`P0002`). |
| Eligible Exchange States | **PASS** | Enforces `v_alloc.status IN ('meeting_confirmed', 'in_progress')` and `v_session.status IN ('meeting_agreed', 'ready_to_meet', 'awaiting_dual_confirmation')`, rejecting `meeting_confirmed` past `COALESCE(scheduled_meet_at, reservation_expires_at) + interval '4 hours'` (`20261210160000:3244-3259`). Matches `MatchAllocationSummary.canOpenDisputeAt` (`lib/features/matching/domain/match_request.dart:312-323`). |
| Duplicate & Concurrent Protection | **PASS** | Client notifier guard (`if (state.isSubmitting) return null`, `matches_provider.dart:520`), per-key `pg_advisory_xact_lock`, `match_allocations` + `exchange_sessions` `FOR UPDATE` row locks, pre-insert existence check, and table constraint `disputes_allocation_id_key UNIQUE (allocation_id)` catching `unique_violation` (`20261210160000:3236-3286`). |
| Completion / Cancellation / Expiry Blocking During Dispute | **PASS** | `open_exchange_dispute` sets `match_allocations.status = 'disputed'` and `exchange_sessions.status = 'disputed'`. `confirm_exchange_completion` requires `('meeting_confirmed', 'in_progress')` (`20261210160000:2505`), `cancel_allocation` requires `('reserved', 'meeting_proposed', 'meeting_confirmed')` (`20261210160000:2906`), `_run_lifecycle_expiry` Part B excludes `'disputed'` allocations, and Part C requires `reserved_amount_paise = 0` (`liquidity_intents` protected). |
| Chat Read-Only Enforcement & Location Revocation | **PASS** | `open_exchange_dispute` updates `conversations.status = 'read_only'` (enforced server-side by RLS policy `messages_insert_active_non_blocked` checking `c.status = 'active'`) and revokes `temporary_location_shares` (`status = 'revoked'`, `revoked_at = COALESCE(revoked_at, v_now)`, `current_point = NULL`; RLS `temp_location_shares_select_scoped` hides revoked/expired shares from recipients). Client hides chat input via `isConversationReadOnly`. Agreed public venue snapshot on `location_proposals` remains visible as dispute evidence (`_build_my_match_request_payload`, `20261209162000:129-164`). |
| Notifications, Audit Logs & Reputation | **PASS** | Writes `match_events` (`exchange.disputed`), deduplicated `notification_events` (`exchange_disputed`) to counterparty, and `audit_logs` (`dispute.opened`). Preserves `reserved_amount_paise` untouched and inserts zero reputation penalties (`reputation_events` unchanged). |

---

## 3. Moderator Authorization and Resolution Findings

| Check | Status | Observed Evidence |
|---|---|---|
| Moderator / Admin Authorization | **PASS** | `resolve_exchange_dispute` (`20261210160000:3434-3438`) requires `v_caller_role IN ('moderator', 'admin') AND public.is_moderator_or_admin()`. Cloud `is_moderator_or_admin()` is `STABLE SECURITY DEFINER` with `SET search_path TO 'pg_catalog', 'public', 'extensions'` checking `auth.uid()` -> active `platform_users.role IN ('moderator', 'admin')`. Client roles have `SELECT` only on `platform_users` (no client write path to `role`). |
| Self-Resolution / Conflict Guard | **PASS** | Blocks `v_caller_user_id = v_dispute.opened_by_user_id` and `v_caller_user_id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id)` with `SELF_RESOLUTION_FORBIDDEN` (`42501`) (`20261210160000:3504-3508`). |
| Allowed Resolution Outcomes & Atomicity | **PASS** | Accepts only `'resolved_completed'` or `'resolved_cancelled'` with summary `10..2000` chars. Locks deterministically in order `disputes -> match_allocations -> exchange_sessions -> liquidity_intents (ORDER BY id ASC) -> user_profiles (ORDER BY user_id ASC)`. Single transaction updates both intents' `reserved_amount_paise` / `completed_amount_paise` / `status` via `_compute_intent_status_after_release`, `intent_status_history`, `match_allocations`, `exchange_sessions`, `conversations`, `disputes`, `match_events`, deduplicated `notification_events`, and `audit_logs`. Completion reputation (`exchange_completed`, `delta_completed = 1`) is guarded by `NOT EXISTS (...)` against duplicate application. |
| Client / Moderator Tooling Readiness | **BLOCKED (P1)** | Zero moderator/admin accounts exist on Cloud (`platform_users`: `role = 'user'`, `cnt = 2`). Grep across `lib/` confirmed zero Flutter UI or repository callers for `resolve_exchange_dispute`. |

---

## 4. Cloud Security and RLS Findings

Verified directly against Cloud project `odfnltinkpjwsafvjbon` (`--remote --read-only`):

1. **Migration History (`PASS`):** `24` migrations present (`202611270001` through `20261210160000`), matching local repository files cleanly.
2. **Domain Table Constraints & Indexes (`PASS`):**
   - `disputes`: `disputes_allocation_id_key` (`UNIQUE (allocation_id)`), `disputes_reason_code_check`, `disputes_description_check` (`10..2000`), `disputes_status_check` (`open`, `under_review`, `resolved_completed`, `resolved_cancelled`, `appealed`, `closed`).
   - `conversations`: `UNIQUE (allocation_id)`, status check (`active`, `read_only`, `closed`, `blocked`).
   - `exchange_sessions`: `UNIQUE (allocation_id)`, status check (`coordinating`, `meeting_agreed`, `ready_to_meet`, `awaiting_dual_confirmation`, `completed`, `cancelled`, `disputed`).
   - `idempotency_keys`: PK `(user_id, operation_name, idempotency_key)`, status check (`in_progress`, `completed`, `failed`).
3. **RLS Policies (`PASS`):**
   - `disputes`: `disputes_select_participants_or_mod` (`is_allocation_participant(allocation_id) OR is_moderator_or_admin()`). No direct client INSERT/UPDATE/DELETE policies.
   - `conversations`: `conversations_select_participant_or_reported_mod` grants moderator read access only when linked to active dispute/report.
   - `messages`: `messages_insert_active_non_blocked` enforces `c.status = 'active'` + `NOT is_blocked_pair(...)`, blocking chat writes when disputed.
   - `temporary_location_shares`: `temp_location_shares_select_scoped` restricts recipient visibility strictly to `status = 'active' AND expires_at > now() AND revoked_at IS NULL`.
   - `idempotency_keys`: `idempotency_keys_deny_all` (`USING (false) WITH CHECK (false)`) prevents all direct client table access.
   - `audit_logs`: `audit_logs_select_mod_or_admin` (`is_moderator_or_admin()`).
4. **Function Grants & `search_path` (`PASS`):**
   - Internal helpers (`_build_my_match_request_payload`, `_idempotency_request_hash`, `_idempotency_prepare`, `_idempotency_store`, `expire_stale_lifecycle_records`, `cleanup_expired_idempotency_keys`) have `prosecdef = true`, explicit `search_path`, and `acls = postgres:EXECUTE, service_role:EXECUTE` only (`PUBLIC`, `anon`, `authenticated` revoked).
   - Client lifecycle RPCs (`open_exchange_dispute`, `resolve_exchange_dispute`, `confirm_exchange_completion`, `cancel_allocation`) grant `EXECUTE` only to `{authenticated, postgres, service_role}` and have explicit `search_path = 'pg_catalog', 'public', 'extensions'`.
5. **Cloud Cron & Runtime State (`PASS`):**
   - `jobid = 1` (`lex_expire_stale_lifecycle_records`, `* * * * *`, `active = true`): `5795/5795` succeeded, `0` non-succeeded.
   - `jobid = 2` (`lex_cleanup_expired_idempotency_keys`, `0 * * * *`, `active = true`): `4/4` succeeded, `0` non-succeeded.
   - Live dispute counts: `disp_cnt = 0`, `disp_audit_cnt = 0`, `disp_match_evt_cnt = 0`; `platform_users`: `2` active `'user'` accounts (`0` moderators/admins).

---

## 5. Idempotency Findings

1. **SHA-256 Request Hashing (`PASS`):** `_idempotency_request_hash` (`20261210160000:25-38`) computes lowercase hex SHA-256 over UTF-8 canonical `pg_catalog.jsonb_build_array(...)` text (preserving field boundaries, SQL `NULL`, empty string, booleans, and numbers). All 12 idempotent RPCs including `open_exchange_dispute`, `resolve_exchange_dispute`, `confirm_exchange_completion`, and `cancel_allocation` use it. Legacy unexpired 32-char MD5 records remain comparable only against `p_legacy_md5_hash` (`_idempotency_prepare`, lines 96–105).
2. **Replay & Conflict Handling (`PASS`):** `_idempotency_prepare` (`20261210160000:62-116`) acquires a transaction-scoped advisory lock `hashtextextended(user_id || ':' || operation_name || ':' || key, 0)`, locks any matching `idempotency_keys` row `FOR UPDATE`, raises `23505` (`IDEMPOTENCY_CONFLICT`) on hash mismatch, and returns stored `response_payload` for valid unexpired `completed` records. `open_exchange_dispute` re-projects `_build_my_match_request_payload((v_replayed_payload ->> 'id')::uuid, v_caller_user_id)` so replayed responses reflect viewer-scoped state safely.
3. **24-Hour Expiry & Bounded Cleanup (`PASS`):** Unexpired check (`v_existing.expires_at <= v_now`) refuses stale replay and removes expired terminal rows (`completed`, `failed`) safely under lock without deleting `in_progress` rows. `cleanup_expired_idempotency_keys(5000)` deletes bounded batches using `FOR UPDATE OF ik SKIP LOCKED` hourly via `pg_cron`.
4. **Flutter Retry & Key Persistence (`PASS` with P2 note):** `IdempotencyKeyManager` (`lib/core/network/idempotency_key_manager.dart:10-121`) uses a 23-hour client TTL (`<= 24h` server TTL), stores non-reversible 64-bit two-lane digest signatures (never raw descriptions/phones), preserves keys on `NetworkException` / `TimeoutException` / `UnexpectedAppException`, clears keys on `completeSuccess` or definitive `ValidationException` / `AuthFailureException` / `ConfigurationException`, and resets on `MatchesNotifier` rebuild (sign-out / account switch / disposal). Keys are in-memory only and do not survive full OS process death.
5. **Can Live Cloud Response-Replay Testing Be Performed Safely? (`Assessment`):**
   - **Dispute replay (`open_exchange_dispute`):** **Not safely self-cleaning in Cloud** today without modifying data or leaving an unresolvable `disputed` hold, because creating a test dispute requires a matched/confirmed allocation and cannot be resolved or cleared cleanly while `mod_cnt = 0` (`BLOCKED`). Adding test-only HTTP bypass/replay hooks into shipped app builds would be unsafe.
   - **Non-dispute intent replay:** **Safely testable** without prod-user impact or unsafe hooks by using a controlled Stage harness / HTTP replay test with the two staging test accounts on temporary, cleanly cancellable intents (`create -> replay -> conflict check -> cancel -> replay`) within `APP_ENV=staging`, combined with client-side network/interceptor tests in Flutter (`flutter test`) that simulate dropped HTTP-200 responses with zero Cloud side effects.

---

## 6. Reliability and Test Coverage Findings

1. **Error Mapping & Session Expiry (`P2` Gap):** `SupabaseMatchingRepository._mapPostgrestError` (`lib/features/matching/data/matching_repository.dart:597-795`) checks `UNAUTHORIZED`, `NOT_PROVISIONED`, and `ACCOUNT_SUSPENDED`, but does **not** detect PostgREST JWT expiry (`err.code == 'PGRST301'` or `'JWT expired'`). If an access token expires and fails refresh mid-operation, it surfaces generic `UnexpectedAppException` (`rpc_error`) instead of `AuthFailureException`, bypassing re-auth prompts and `IdempotencyKeyManager.handleFailure` key cleanup.
2. **Modal Error Leakage (`P2` Gap):** `OpenDisputeSheet` (`lib/features/matching/presentation/widgets/open_dispute_sheet.dart:71,171`) watches `matchesProvider.errorMessage`, and `_openDisputeSheet` (`match_request_detail_screen.dart:126-138`) does not clear errors on dismiss, causing failed dispute errors to persist on `MatchRequestDetailScreen` and prior screen errors to show inside a newly opened sheet.
3. **Resolved-Completed UI Copy (`P2` Gap):** `_DualConfirmationSection` (`lib/features/matching/presentation/match_request_detail_screen.dart:466-469,986-1008`) renders `"Both participants independently confirmed completion..."` alongside `"Pending your confirmation"` / `"Waiting for peer"` when `status == 'resolved_completed'` because `MatchAllocationSummary.isCompleted` includes `'resolved_completed'` (`match_request.dart:242-243`).
4. **Logging & Redaction (`PASS`):** `AppLogger` (`lib/core/logging/app_logger.dart:1-92`) runs debug-only (`kDebugMode`) and redacts international E.164/local phones, JWTs, bearer headers, prefixed keys, keyed tokens, and OTPs before output. `MatchesNotifier` & `SupabaseMatchingRepository` log only allocation UUIDs / error codes without dispute descriptions.
5. **Existing Test Coverage (`26` Dart test files, `15` SQL test suites):**
   - `test/features/matching/exchange_dispute_test.dart`: verifies model parsing, description validation, allocation state guards, PostgREST error mapping, double-submit blocking, and `MatchRequestDetailScreen` / `OpenDisputeSheet` widget flow using fakes (`110/110` Flutter tests previously passed).
   - `test/security/stage4_42_idempotency_compatibility_test.dart`: verifies 23h client key rotation, normalization, and account-switch key isolation.
   - `supabase/tests/verify_stage4_39_batch2_disputes.sql` & `verify_stage4_42_idempotency_retention.sql`: verify backend RPCs and SHA-256/24h expiry locally.
   - **Missing Coverage:** Dropped-HTTP-200 repository/notifier replay test (`OpenDisputeSheet`/repository returning timeout after server commit), `PGRST301` JWT-expired session test mid-dispute, sheet-dismiss error cleanup test, `resolved_completed` detail UI widget test, and live Cloud runtime test of `open_exchange_dispute` + `resolve_exchange_dispute`.

---

## 7. Prioritized Issue Register

| ID | Severity | Area | Summary & Exact Location |
|---|---|---|---|
| **MOD-01** | **P1 (Blocker)** | Moderator Provisioning & UI | Zero moderator/admin accounts exist on Cloud (`platform_users`: `mod_cnt = 0`) and zero moderator resolution UI exists in `lib/`, blocking Cloud runtime execution/verification of `resolve_exchange_dispute` (`20261210160000:3379`). |
| **REL-01** | **P2** | Auth Expiry Handling | `SupabaseMatchingRepository._mapPostgrestError` (`matching_repository.dart:597-795`) maps `PGRST301` / `'JWT expired'` to `UnexpectedAppException` instead of `AuthFailureException`. |
| **UI-01** | **P2** | Dispute Sheet State | `OpenDisputeSheet` shares global `matchesProvider.errorMessage` without scoped error state or clear-on-dismiss (`open_dispute_sheet.dart:71,171`; `match_request_detail_screen.dart:126-138,498`). |
| **UI-02** | **P2** | Resolved Exchange Copy | `_DualConfirmationSection` renders contradictory `"Both participants independently confirmed..."` + `"Pending your confirmation"` text for moderator `resolved_completed` allocations (`match_request.dart:242-243`; `match_request_detail_screen.dart:466-469,986-1008`). |
| **IDM-01** | **P2** | Cross-Restart Retry Keys | `IdempotencyKeyManager` (`idempotency_key_manager.dart:10-27`) is purely in-memory; process kill drops pending keys (safe for `open_exchange_dispute` due to `UNIQUE (allocation_id)`, minor duplicate-risk on multi-row ops like `create_my_liquidity_intent`). |
| **LIFE-01** | **P3** | Late No-Show Window | `meeting_confirmed` allocations past `scheduled_meet_at + 4h` cannot open disputes (`20261210160000:3255-3259`, `match_request.dart:218-235`); aligns with expiry architecture (`ARCHITECTURE_DIAGRAMS.md §7`). |
| **MOD-02** | **P3** | Dispute Rebuttal UX | Single-opener `disputes` model (`disputes_allocation_id_key`) with immediate `conversations = read_only` leaves no structured counterparty rebuttal field after dispute creation. |
| **QA-01** | **P3** | Runtime & Unit Gaps | Missing Flutter tests for dropped-response replay, `PGRST301` session expiry, sheet error cleanup, and `resolved_completed` rendering; Cloud runtime `open_exchange_dispute` / `resolve_exchange_dispute` unexecuted. |

---

## 8. Exact Files, Functions & Database Objects Inspected

- **SQL Migrations & Cloud Objects:**
  - `supabase/migrations/20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql` (`_build_my_match_request_payload`)
  - `supabase/migrations/20261210160000_stage_4_42_idempotency_retention_and_sha256.sql` (`_idempotency_request_hash`, `_idempotency_prepare`, `_idempotency_store`, `confirm_exchange_completion`, `cancel_allocation`, `open_exchange_dispute`, `resolve_exchange_dispute`, `cleanup_expired_idempotency_keys`)
  - Live Cloud tables/constraints/policies: `public.disputes`, `public.match_allocations`, `public.exchange_sessions`, `public.conversations`, `public.messages`, `public.temporary_location_shares`, `public.location_proposals`, `public.reputation_events`, `public.audit_logs`, `public.notification_events`, `public.platform_users`, `public.idempotency_keys`
  - Live Cloud functions & cron: `public.is_moderator_or_admin()`, `public.expire_stale_lifecycle_records()`, `public._run_lifecycle_expiry(uuid)`, `cron.job` (`jobid 1, 2`), `cron.job_run_details`
- **Flutter Source & Tests:**
  - `lib/features/matching/domain/exchange_dispute.dart`
  - `lib/features/matching/domain/match_request.dart`
  - `lib/features/matching/presentation/widgets/open_dispute_sheet.dart`
  - `lib/features/matching/presentation/match_request_detail_screen.dart`
  - `lib/features/matching/presentation/matches_provider.dart`
  - `lib/features/matching/data/matching_repository.dart`
  - `lib/core/network/idempotency_key_manager.dart`
  - `lib/core/logging/app_logger.dart`
  - `test/features/matching/exchange_dispute_test.dart`
  - `test/security/stage4_42_idempotency_compatibility_test.dart`

---

## 9. Evidence Supporting Each PASS or FAIL

- **PASS — Participant Ownership, State Validation & Locks (`open_exchange_dispute`):** `20261210160000:3132-3286`, Cloud `disputes_allocation_id_key` (`UNIQUE (allocation_id)`), `disputes_status_check`, `disputes_reason_code_check`, `disputes_description_check` (`10..2000`).
- **PASS — Completion/Cancellation/Expiry Freeze During Dispute:** `open_exchange_dispute` sets `match_allocations.status = 'disputed'` & `exchange_sessions.status = 'disputed'`; `confirm_exchange_completion` (`20261210160000:2505`), `cancel_allocation` (`20261210160000:2906`), and live Cloud `_run_lifecycle_expiry` Part B/C exclude `'disputed'` and non-zero reserved intents.
- **PASS — Chat Lock, Location Revocation & Zero Auto-Penalty:** `open_exchange_dispute` sets `conversations.status = 'read_only'` (enforced by live Cloud RLS `messages_insert_active_non_blocked`) and revokes `temporary_location_shares` (`current_point = NULL`, enforced by RLS `temp_location_shares_select_scoped`); no writes to `reputation_events` or liquidity release on open.
- **PASS — Backend Moderator Auth, Conflict Guard & Atomic Resolution:** Live Cloud `is_moderator_or_admin()` (`SECURITY DEFINER`, safe `search_path`, `platform_users` RLS `SELECT` only), `resolve_exchange_dispute` (`20261210160000:3434-3438,3504-3508`), deterministic lock order, and `NOT EXISTS` reputation dedup guard.
- **FAIL / BLOCKED — Moderator Provisioning & UI (`MOD-01`, P1):** Live Cloud `platform_users` has `role = 'user'` (`cnt = 2`, `0` moderators/admins), and `lib/` search returned `0` callers/screens for `resolve_exchange_dispute`.
- **PASS — SHA-256 Fingerprinting, 24h TTL, Cron & ACLs:** Live Cloud `_idempotency_request_hash`, `_idempotency_prepare`, `_idempotency_store`, `cleanup_expired_idempotency_keys` (`postgres, service_role` only; `authenticated`/`anon`/`PUBLIC` revoked), `pg_cron` jobs `1` (`5795/5795` ok) and `2` (`4/4` ok).
- **PASS — Client Key Scoping & Secret Redaction:** `IdempotencyKeyManager` (`idempotency_key_manager.dart:10-121`), `AppLogger.redact` (`app_logger.dart:69-91`), `exchange_dispute_test.dart`, and `stage4_42_idempotency_compatibility_test.dart`.
- **FAIL (Static) — Client Reliability/UX Defects (`REL-01`, `UI-01`, `UI-02`, `IDM-01`, P2):** Directly observed at `matching_repository.dart:597-795`, `open_dispute_sheet.dart:71,171`, `match_request_detail_screen.dart:126-138,466-469,498,986-1008`, `match_request.dart:242-243`, and `idempotency_key_manager.dart:10-27`.

---

## 10. Recommended Implementation Batches (For Approval)

1. **Batch 2 — Flutter Dispute & Repository Reliability Hardening (Safe, Local Client + Tests):**
   - Fix **REL-01** (`PGRST301` / `'JWT expired'` -> `AuthFailureException` in repository error mapping + intent repo check).
   - Fix **UI-01** (scope `OpenDisputeSheet` submission error locally / clear stale errors on dismiss).
   - Fix **UI-02** (render dedicated `"Resolved by moderator"` copy instead of `"Both participants independently confirmed..."` when `status == 'resolved_completed'`).
   - Add Flutter tests for dropped-response replay simulation, `PGRST301` expiry handling, sheet error isolation, and `resolved_completed` widget rendering (**QA-01**).
2. **Batch 3 — Staging Idempotency Replay & Participant Dispute Cloud Verification (Controlled Staging E2E):**
   - Safely test Cloud SHA-256 idempotency replay & conflict using clean cancellable staging intents (no unsafe production hooks).
   - Only if approved by product/ops: execute controlled staging test of `open_exchange_dispute` (`P1`/ops decision needed on test cleanup or moderator provisioning).
3. **Batch 4 — Moderator Governance & Resolution Enablement (Requires Separate Design & Security Approval):**
   - Define controlled server-side moderator provisioning process (e.g., CLI/admin SQL runbook) and operator resolution workflow/UI (**MOD-01**), then run full Cloud E2E for `resolve_exchange_dispute` (`resolved_completed` & `resolved_cancelled`).

---

## 11. Explicit NOT VERIFIED & BLOCKED Items

- **BLOCKED:** Live Cloud runtime execution/verification of `resolve_exchange_dispute` — `0` Cloud `moderator`/`admin` accounts exist (`MOD-01`) and moderator promotion is restricted.
- **NOT VERIFIED (Live Cloud Runtime):** Participant `open_exchange_dispute` E2E on Cloud (not executed during read-only audit; verified in local SQL Batch 2/Batch 5 suites and Flutter widget/provider tests).
- **NOT VERIFIED (Live Cloud Runtime):** Dropped HTTP-200 response replay & hash-mismatch conflict on Cloud (`idempotency_keys` verified for live SHA-256 writes; replay verified locally in Stage 4.40/4.42 SQL & concurrency suites).
- **NOT VERIFIED (Live Runtime):** Expired JWT mid-dispute RPC session recovery in UI (`PGRST301` gap **REL-01** identified statically).

---

## 12. Workspace Preservation Verification

- **Git `HEAD`:** `4874f3c4e004257d938a66eba182c94e96ad567a` (matches expected)
- **`supabase/config.toml` SHA-256:** `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A` (matches expected)
- **Migrations count:** `24` local `.sql` files matching `24` Cloud `schema_migrations` rows; zero migrations, code files, tests, Cloud roles, or database rows were modified.
