# LocalExchange — Stage 4 Phase 4.3: Migration #40 Security Remediation Report

**Date:** 2026-12-26  
**Workspace:** `C:\Projects\LocalExchange`  
**Branch / HEAD:** `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`  
**Target Migration Remediated:** Migration `#40` (`supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql`)  
**Forward-Only Remediation Migration Created:** Migration `#41` (`supabase/migrations/20261226140000_phase4_3_migration40_security_remediation.sql`)  
**Execution Boundary:** Static verification only (no SQL execution against any database, no Docker provisioning, no Cloud operations, no Flutter edits, no Git staging/commits).  

## Verdict

**`READY FOR INDEPENDENT RE-REVIEW`** *(Static verification complete; isolated PostgreSQL 17.12 replay and live GoTrue HTTP verification remain required runtime gates before Cloud deployment.)*

---

## 1. Remediated Security Findings Summary

| Finding | Severity (Review) | Status (Static) | Mechanism in Migration `#41` / SQL Suite |
| :--- | :--- | :--- | :--- |
| **F-01** — `audit_logs` RLS exposure | HIGH | Remediated (Static Verified) | Added `public.is_admin_non_self_for_user_report(UUID)` and replaced `audit_logs_select_mod_or_admin` so `target_table = 'user_reports'` rows are visible only to active, non-self AAL2 admins, while moderators retain assigned non-self `disputes` access. |
| **F-02** — Overbroad `WHEN OTHERS` in `resolve_user_report` | MEDIUM | Remediated (Static Verified) | Re-raises `query_canceled` (`57014`), `serialization_failure` (`40001`), `deadlock_detected` (`40P01`), and resource exhaustion (`53*`); records non-PII `notification_error_sqlstate` in `RAISE WARNING` and `audit_logs.metadata_jsonb` on isolated enqueue failures. |
| **F-03** — Unvalidated cursor priority rank & polymorphic sort | MEDIUM | Remediated (Static Verified) | Validates `p_cursor_priority_rank` in `{1, 2, 3}` (`INVALID_CURSOR`, `22023`); replaces polymorphic `CASE` sort with bound dynamic sort/filter branches aligned to `idx_user_reports_priority_queue` and `idx_user_reports_queue_created_desc`. |
| **F-05** — Unwindowed `conversation_summary` & `prior_reports_count` | MEDIUM | Remediated (Static Verified) | Verifies both parties in `conversation_participants` before building `conversation_summary`, scopes counts to `[created_at - 30 days, COALESCE(resolved_at, now())]`, and excludes `appealed` + self-involved reports from `prior_reports_count`. |
| **F-06** — Missing negative SQL tests & GUC scope clarity | LOW | Remediated (Static Verified) | Extended `verify_stage4_cls02_part2_admin_user_reports.sql` (`1,066` lines) with runtime write/delete denials, unprovisioned caller (`P0002`), report without conversation, invalid cursor rank, `57014`/`40001` fault propagation, full `audit_logs` RLS matrix, and explicit GUC vs GoTrue scope note. |

---

## 2. Detailed Remediation & Query-Plan Rationale

### 2.1 F-01 — `public.audit_logs` RLS Policy Hardening

- **Pre-Remediation Baseline:** `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` (`L140-170`) already restricted `public.is_moderator_or_admin()` inside `audit_logs_select_mod_or_admin` strictly to `target_table = 'disputes'` where assigned and non-self-involved. However, the top `OR` branch remained unconditional `public.is_admin_user()`, allowing a **self-involved** active AAL2 admin (reporter, reported user, allocation counterparty, or conversation participant) to `SELECT` audit rows for `target_table = 'user_reports'`.
- **Forward-Only Fix (`20261226140000_phase4_3_migration40_security_remediation.sql`, `L47-138`):**
  - Created `public.is_admin_non_self_for_user_report(UUID)` (`STABLE SECURITY DEFINER`, fixed `search_path = pg_catalog, private, public, extensions`, `REVOKE ALL FROM PUBLIC, anon`, `GRANT EXECUTE TO authenticated`) matching the established `M6-B` pattern (`public.is_admin_non_self_for_dispute(UUID)`). It returns `false` if unauthenticated, non-admin, non-AAL2, missing/appealed report, or self-involved per `private._is_user_report_self_involved(...)`.
  - Replaced `audit_logs_select_mod_or_admin` so `public.is_admin_user()` only accesses `target_table = 'user_reports'` when `target_id IS NOT NULL AND public.is_admin_non_self_for_user_report(target_id)`, while preserving all other non-`user_reports` admin audit visibility and preserving the exact `target_table = 'disputes'` moderator branch (`qual ~ 'target_table.*disputes'`, keeping `M6-A` static checks passing).
  - Audit-log `REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER` and immutability triggers remain untouched.

### 2.2 F-02 — Narrowed Exception Handling in `public.resolve_user_report`

- **Fix (`L751-969`):** Replaced `EXCEPTION WHEN OTHERS` catch-all swallowing with:
  1. Explicit `WHEN query_canceled OR serialization_failure OR deadlock_detected THEN RAISE;` so statement/lock cancellations (`57014`), serialization retries (`40001`), and deadlocks (`40P01`) always abort the transaction cleanly.
  2. Resource exhaustion guard (`IF pg_catalog.left(COALESCE(v_notification_error_sqlstate, ''), 2) = '53' THEN RAISE; END IF;`).
  3. Isolated enqueue failure path capturing only `SQLSTATE` into `v_notification_error_sqlstate`, emitting non-PII `RAISE WARNING 'USER_REPORT_NOTIFICATION_ENQUEUE_FAILED (report_id: %, sqlstate: %)'`, setting `notification_enqueued = false`, and recording `'notification_error_sqlstate'` in `audit_logs.metadata_jsonb` (zero message bodies, resolution notes, or user PII logged).
  4. Preserved `ON CONFLICT (dedup_key) DO NOTHING` notification deduplication and `_idempotency_prepare`/`_idempotency_store`.

### 2.3 F-03 — Queue Cursor Validation & Before/After Query-Plan Rationale

- **Validation Fix (`L211-215`):** Rejects any non-null `p_cursor_priority_rank` outside `{1, 2, 3}` with `SQLSTATE 22023` (`INVALID_CURSOR: Priority rank cursor must be between 1 and 3`), regardless of sort order.
- **Query-Plan Rationale (Analytical — Not Runtime `EXPLAIN`ed):**
  - *Before (Migration `#40`, `L400-489`):* A single static query used polymorphic `CASE WHEN v_sort_order = ...` expressions in both the `ORDER BY` clause and the `WHERE` cursor predicate. PostgreSQL cannot match runtime `CASE` sort keys or `OR` filter disjunctions to index key ordering, preventing index-order scans on `idx_user_reports_priority_queue (public._user_report_priority_rank(category), created_at ASC, id ASC) WHERE status IN ('submitted', 'under_review')` and `idx_user_reports_queue_created_desc (status, created_at DESC, id DESC)`. This forced PostgreSQL to scan all non-self rows matching the status filter, materialize/evaluate runtime `CASE` values per row, and execute a full `Sort` node before applying `LIMIT (v_limit + 1)`.
  - *After (Migration `#41`, `L233-412`):* Uses `EXECUTE pg_catalog.format(...) USING $1..$7` built exclusively from fixed internal literal fragments (`v_status_pred`, `v_category_pred`, `v_cursor_pred`, `v_order_clause`, `v_fc_order_clause`) mapped from validated enums, keeping every caller parameter bound (`$1..$7` — zero string interpolation of user input):
    * For `status = 'active'` and `sort = 'priority_desc'`, the executed query emits literal `ur.status IN ('submitted', 'under_review')` matching the partial index predicate of `idx_user_reports_priority_queue`, plus non-polymorphic `ORDER BY public._user_report_priority_rank(ur.category) ASC, ur.created_at ASC, ur.id ASC`. PostgreSQL can walk `idx_user_reports_priority_queue` in index order via Nested Loop joins against PK/unique join keys on `platform_users`, `match_allocations`, `conversations`, and `disputes`, terminating early after `v_limit + 1` non-self rows.
    * For single-status filters (`submitted`, `under_review`, `resolved_action_taken`, `resolved_dismissed`) with `sort = 'newest'`, the literal predicate `ur.status = $2` and `ORDER BY ur.created_at DESC, ur.id DESC` match `idx_user_reports_queue_created_desc (status, created_at DESC, id DESC)`.
    * Inner `row_number() OVER (ORDER BY %s)` uses explicit `v_fc_order_clause` so page sequence numbers cannot drift across planner changes.

### 2.4 F-05 — Detail Aggregation & Conversation Window Scoping

- **Fix (`L422-743`):**
  1. Verifies both `v_report.reporter_user_id` and `v_report.reported_user_id` exist in `public.conversation_participants` for `v_conv.id` (plus allocation agreement if `v_report.allocation_id` is non-null) before setting `v_has_verified_conv := true`. Unverified or missing conversations return `conversation_summary = NULL` and log `'has_conversation': false`.
  2. Scopes `total_messages_count` and `deleted_messages_count` strictly to `m.created_at >= (v_report.created_at - interval '30 days') AND m.created_at <= COALESCE(v_report.resolved_at, v_now)` (matching `get_admin_user_report_messages` D3/D6 bounds so out-of-window activity is never disclosed).
  3. Filters `v_prior_reports_count` to exclude `'appealed'` rows and any prior report matching `private._is_user_report_self_involved(v_caller_user_id, ur2)` (covering allocation and conversation self-involvement, not solely reporter ID).

### 2.5 F-06 — SQL Regression Additions & GUC Boundary Disclosure

Extended `supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql` (`806` -> `1,066` lines):
- Added explicit header scope note explaining that GUC overrides (`request.jwt.claims`, `request.jwt.claim.sub`) test in-database authorization semantics and **do not substitute for live GoTrue HTTP OTP/TOTP & PostgREST verification**.
- Runtime denials under `SET LOCAL ROLE authenticated`: direct `INSERT public.messages`, `UPDATE public.messages (deleted_at)`, `INSERT public.user_reports`, and `DELETE public.audit_logs` (for both admin AAL2 and ordinary user).
- Unprovisioned JWT `sub` caller (`P0002 NOT_PROVISIONED`) across all 5 RPCs.
- Queue `p_cursor_priority_rank` invalid bounds (`0` and `4`, across both `priority_desc` and `newest`).
- `report_high` detail assertions updated to verify exact window-scoped `total_messages_count = 4` (excluding 4 out-of-window messages) and `prior_reports_count = 3` (excluding self-involved and `appealed`), plus standalone no-conversation/no-allocation report handling (`conversation_summary IS NULL`, `has_conversation = false`, `messages = []`).
- Fault triggers for `query_canceled` (`57014`) and `serialization_failure` (`40001`) proving rollback (keeping `report_low` `'submitted'`), alongside `P0001` non-PII `notification_error_sqlstate` audit diagnostic check on `report_med` and healthy post-fault resolution on `report_low`.
- Complete `F-01` `audit_logs` RLS matrix under `SET LOCAL ROLE authenticated`: Admin A non-self vs Admin A self-involved (`0` rows for `report_self_admin`), Admin B non-self on `report_self_admin` (`1` row), Moderator A (`0` `user_reports` rows while retaining `1` assigned non-self `disputes` audit row), Ordinary User (`0`), Revoked Admin (`0`), and Suspended Admin (`0`).

---

## 3. Files Modified / Created & Checksums

| File | Action | Lines | SHA-256 |
| :--- | :--- | ---: | :--- |
| `supabase/migrations/20261226140000_phase4_3_migration40_security_remediation.sql` | Created (Migration `#41`) | 1,035 | `FB9163A0104D44F9FA0959629BAAC77CE62291D2BFE55D09ACEEE5D30DDF6245` |
| `supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql` | Extended | 1,066 | `70B6441C2C1EE918DA37892C0E856548C7540979494F69B74D5541C92CD06E97` |
| `docs/stage4/stage4_phase4_3_migration40_remediation_report.md` | Created (This report) | — | *(Created in final documentation step)* |

**Preserved Untouched:**
- Migration `#40` (`supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql`) and Migrations `#01`–`#39`.
- All 18 pre-existing Phase 4.2 / CLS-01 working-tree changes, `docs/stage4/stage4_cls02_part2_admin_user_reports_implementation_plan.md`, and `docs/stage4/stage4_phase4_3_migration40_independent_security_review.md`.

---

## 4. Migration Ordering & Static Verification Results

1. **Migration Inventory (`41` total):**
   - `39`: `20261225120000_phase4_2_def03_def04_remediation.sql`
   - `40`: `20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql`
   - `41`: `20261226140000_phase4_3_migration40_security_remediation.sql` *(forward-only)*
2. **Dollar-Quote Tag & Whitespace Audit:**
   - `20261226140000_phase4_3_migration40_security_remediation.sql`: `1,035` lines, `0` trailing whitespace lines, all dollar-quote tags balanced (`$$=0, $function$=0, $sql$=0, $q$=0` modulo 2).
   - `verify_stage4_cls02_part2_admin_user_reports.sql`: `1,066` lines, `0` trailing whitespace lines, all dollar-quote tags balanced (`$$=0, $tf$=0` modulo 2).
   - `git diff --check`: exited `0` (no whitespace errors).
3. **Security Marker Audit (`Select-String` on Migration `#41`):**
   - All 4 replaced/created functions (`is_admin_non_self_for_user_report`, `get_admin_user_reports_queue`, `get_admin_user_report_detail`, `resolve_user_report`) declare `SECURITY DEFINER`, `SET search_path = pg_catalog, private, public, extensions`, `REVOKE ALL ... FROM PUBLIC, anon`, and `GRANT EXECUTE ... TO authenticated`.
4. **Git State Verification:**
   - `git rev-parse --abbrev-ref HEAD`: `main`
   - `git rev-parse HEAD`: `4af0fd1fd4b3a0241996b355450af9be72f5443a`
   - Staged changes: `0`. All 7 tracked Phase 4.2 modifications and all 11 pre-existing untracked Phase 4.2 / CLS-01 files remain intact.

---

## 5. Remaining Runtime & Integration Gates (NOT EXECUTED Here)

Because this phase is strictly static-only, the following runtime verifications remain **pending** in an isolated disposable PostgreSQL 17.12 + GoTrue + PostgREST stack before Cloud deployment or Flutter Phase 2 work:

1. Replay all `41/41` migrations cleanly from scratch on disposable PostgreSQL `17.12`.
2. Execute `supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql` and regression suites (including `verify_stage4_45_m6_a_authorization_remediation.sql` and `verify_stage4_45_m1_moderator_hardening.sql`) to confirm all SQL assertions and Migration `#41` post-condition checks pass at runtime.
3. Capture real `EXPLAIN (ANALYZE, BUFFERS)` query plans for `get_admin_user_reports_queue` across `priority_desc`, `newest`, and `oldest` sort branches to verify runtime index utilization.
4. Execute live GoTrue + PostgREST integration tests with genuine OTP/TOTP AAL1 -> AAL2 sessions, real role revocation, and concurrency tests (`resolve_user_report` parallel contention).
