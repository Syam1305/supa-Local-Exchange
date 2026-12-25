# LocalExchange — Day 6–7 Phase 4.1: SEC-DB-01 Legacy Permission Remediation Investigation

- **Date:** 2026-12-22
- **Workspace:** `C:\Projects\LocalExchange` (`branch: main`)
- **Finding Under Investigation:** `SEC-DB-01` from [stage4_day6_7_phase3_security_review.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day6_7_phase3_security_review.md)
  - Direct `authenticated` table privileges (`SELECT, INSERT, DELETE`) remain on `public.user_blocks`.
  - Direct `authenticated` `EXECUTE` privilege remains on legacy `public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)`.
- **Investigation Scope:** Read-only code, migration, Edge Function, Flutter, and SQL test audit. Zero migrations, application files, SQL tests, protected databases, Cloud resources, or Git history/stashes were modified. Out-of-scope findings (`SEC-DB-02`, `SEC-DB-03`, `SEC-APP-01`) are excluded.

---

## 1. Executive Recommendation

**Recommendation: `SAFE TO REMEDIATE`** (via a minimal forward-only migration paired with authorized updates to **7 legacy SQL/HTTP verification scripts**).

### Key Conclusions
1. **Zero Application / Runtime Breakage:** No Flutter screen, repository, Edge Function (`expire-stale-allocations`), admin workflow, or moderation workflow uses direct `user_blocks` DML or direct `submit_user_report(UUID, ...)`. All application code uses exclusively the five Day 6–7 `SECURITY DEFINER` RPCs (`block_counterparty`, `unblock_counterparty`, `get_my_blocked_users`, `submit_counterparty_report`, `get_my_submitted_reports`).
2. **Minimum Privileges Required by New RPCs:** All five Day 6–7 RPCs, `private._on_user_block_inserted_revoke_location()`, and `public.submit_user_report(...)` (when invoked internally by `submit_counterparty_report`) execute as `SECURITY DEFINER` owned by `postgres`. They require **zero** `authenticated` privileges on `public.user_blocks` (`SELECT`, `INSERT`, `UPDATE`, `DELETE`) and **zero** `authenticated` `EXECUTE` privilege on `public.submit_user_report(...)`.
3. **Why Legacy Grants Were Retained in Phase 1:** Migration `20261222120000` intentionally kept `user_blocks` table privileges for backwards compatibility with **7 existing SQL/HTTP test suites** that insert/delete `public.user_blocks` or execute `public.submit_user_report(...)` directly under `SET LOCAL ROLE authenticated` (including an explicit privilege assertion in `verify_stage4_35_hardening.sql` line 71).
4. **Targeted Smallest Remediation:**
   - **Minimal SEC-DB-01 Write-Path Remediation (Smallest SQL Change):** Revoke `INSERT, UPDATE, DELETE` on `public.user_blocks` from `authenticated, anon, PUBLIC` and revoke `EXECUTE` on `public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)` from `PUBLIC, anon, authenticated` (preserving `service_role` / `postgres`).
   - **Optional Companion Defense-in-Depth (`SELECT` on `user_blocks`):** `SELECT` on `public.user_blocks` is also unused by Flutter (`get_my_blocked_users()` replaces it) and directly exposes `blocked_user_id` (`platform_users.id` UUID) to the blocker if queried via PostgREST. Revoking `SELECT` alongside writes eliminates UUID leakage on `user_blocks` completely, adding minor updates to 2 additional test assertions (`verify_stage4_day6_7_block_and_report.sql` line 294 and `verify_stage4_13_a_fixtures.sql` lines 309–318 / `verify_stage4_13_a_http_and_aal2.ps1` lines 303–305).

---

## 2. Inspected Object Definitions

| Object | Definition Source | Security Model & Internal Dependencies |
|---|---|---|
| `public.user_blocks` | [202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql#L119-L127) | Columns: `id` PK, `blocker_user_id`, `blocked_user_id`, `reason VARCHAR(200)`, `created_at`; constraints `chk_user_blocks_distinct`, `uq_user_blocks_pair`. Trigger `trg_user_blocks_revoke_location_shares` runs `private._on_user_block_inserted_revoke_location()` (`AFTER INSERT`, `SECURITY DEFINER`). |
| `public.user_reports` | [202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql#L132-L164) | Columns include `reporter_user_id`, `reported_user_id`, `allocation_id`, `conversation_id`, `category`, `description` (`10..2000`), `evidence_refs_jsonb`, `status`, `reviewed_by_admin_id`, `resolution_notes`; partial unique index `uq_user_reports_open_interaction` (`20261209154000` lines 37–44). |
| `public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)` | [20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql#L49-L346) | `SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`. Uses `auth.uid()` (via GUC) to resolve active `v_reporter_id`, checks allocation/conversation participation, validates category/description/evidence, enforces `5/1h` & `15/24h` rate limits and duplicate open-report guard, inserts into `user_reports` + `audit_logs`, returns JSONB **including `reported_user_id`**. |
| `public.block_counterparty(TEXT, TEXT, UUID)` | [20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L108-L303) | `SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`. Validates `auth.uid()` active caller, `^LEX-[A-Z2-9]{6}$`, `<= 200` char `reason`, SHA-256 idempotency, active target, self-block prohibition, duplicate check, `20/1h` rate limit, inserts `user_blocks` (firing location-share revocation trigger) & `audit_logs`, returns public fields + `block_id`. |
| `public.unblock_counterparty(TEXT)` | [20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L305-L398) | `SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`. Validates caller, deletes `user_blocks` matching `blocker_user_id = v_caller_id` & target `public_id`, logs `user_block.removed`, idempotently returns status without UUID leakage. |
| `public.get_my_blocked_users()` | [20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L400-L461) | `SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`. Returns caller's outbound blocks only (`block_id`, `blocked_public_id`, `blocked_display_name`, `reason`, `created_at`). |
| `public.submit_counterparty_report(TEXT, TEXT, TEXT, UUID, UUID, JSONB)` | [20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L466-L597) | `SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`. Resolves caller from `auth.uid()`, checks allocation/conversation participation before resolving `p_reported_public_id`, calls `public.submit_user_report(...)` as function owner (`postgres`), strips `reported_user_id`, returns `reported_public_id`. |
| `public.get_my_submitted_reports()` | [20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L599-L662) | `SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`. Returns caller's submitted reports only with `reported_public_id`, excluding `reported_user_id`, `reporter_user_id`, and admin review columns. |

---

## 3. Historical Grant & Revoke Trace + Current Privilege Matrix

### 3.1 Historical Migration Sources
1. **[202611270005_security_helpers_and_rls.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270005_security_helpers_and_rls.sql#L7-L9):** `REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon;` and `REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC, anon;`.
2. **[202611270005_security_helpers_and_rls.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270005_security_helpers_and_rls.sql#L233-L234):** Granted `SELECT, INSERT, DELETE ON public.user_blocks TO authenticated;` and `SELECT, INSERT ON public.user_reports TO authenticated;`; created RLS policies `user_blocks_select_blocker`, `user_blocks_insert_blocker`, `user_blocks_delete_blocker` (lines 413–426) and `user_reports_select_reporter_or_mod`, `user_reports_insert_reporter` (lines 429–439).
3. **[202612020004_phase6_security_and_reputation_fixes.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202612020004_phase6_security_and_reputation_fixes.sql#L20-L44):** Revoked inherited Supabase default grants on 10 tables including `public.user_reports`, re-applying `GRANT SELECT, INSERT ON public.user_reports TO authenticated`. (`public.user_blocks` was not in that 10-table list because `TRUNCATE/MAINTAIN` wasn't stripped there yet.)
4. **[20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql#L22-L270):**
   - Tightened `user_reports_insert_reporter` and **revoked direct `INSERT` on `public.user_reports`** from `authenticated, anon, PUBLIC` (line 38).
   - Introduced `public.submit_user_report(...)` with `REVOKE ALL ... FROM PUBLIC, anon` and `GRANT EXECUTE ... TO authenticated` (lines 237–240).
   - Revoked PostgreSQL 17 `MAINTAIN` on 14 tables including `public.user_blocks` from `authenticated, anon, PUBLIC` (lines 252–267), preserving `user_blocks` `SELECT, INSERT, DELETE` for `authenticated`.
5. **[20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql#L25-L346):**
   - Tightened `user_blocks_insert_blocker` to require `public.is_active_platform_user()` (lines 28–34).
   - Hardened `public.submit_user_report(...)` and kept `GRANT EXECUTE ... TO authenticated` (lines 343–345).
6. **[20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql#L294-L303):** Narrowed `user_reports_select_reporter_or_mod` to `reporter_user_id = current_platform_user_id() OR (is_admin_user() AND reported_user_id <> current_platform_user_id())`.
7. **[20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L57-L977):**
   - Tightened `user_blocks_select_blocker` and `user_blocks_delete_blocker` to require `public.is_active_platform_user()` (lines 58–71), intentionally retaining table `SELECT, INSERT, DELETE` grants on `public.user_blocks`.
   - Added `trg_user_blocks_revoke_location_shares` (`private._on_user_block_inserted_revoke_location()`).
   - Added the 5 new RPCs with `REVOKE ALL ... FROM PUBLIC, anon` and `GRANT EXECUTE ... TO authenticated`.

### 3.2 Current Privilege Matrix
| Database Object | `PUBLIC` | `anon` | `authenticated` | `service_role` / `postgres` |
|---|---|---|---|---|
| `public.user_blocks` (table) | None | None | **`SELECT, INSERT, DELETE`** (RLS active) | Full DML (`postgres` owner) |
| `public.user_reports` (table) | None | None | `SELECT` only (RLS: reporter or AAL2 non-self admin; `INSERT` revoked) | Full DML (`postgres` owner) |
| `public.submit_user_report(...)` | Revoked | Revoked | **`EXECUTE`** (legacy RPC) | `EXECUTE` (`postgres` owner) |
| `public.block_counterparty(...)` | Revoked | Revoked | `EXECUTE` | `EXECUTE` (`postgres` owner) |
| `public.unblock_counterparty(...)` | Revoked | Revoked | `EXECUTE` | `EXECUTE` (`postgres` owner) |
| `public.get_my_blocked_users()` | Revoked | Revoked | `EXECUTE` | `EXECUTE` (`postgres` owner) |
| `public.submit_counterparty_report(...)` | Revoked | Revoked | `EXECUTE` | `EXECUTE` (`postgres` owner) |
| `public.get_my_submitted_reports()` | Revoked | Revoked | `EXECUTE` | `EXECUTE` (`postgres` owner) |
| `private._on_user_block_inserted_revoke_location()` | Revoked | Revoked | Revoked | Internal trigger / `postgres` |

---

## 4. Application, Edge Function & Admin Workflow Dependency Matrix

Search across all Dart files (`lib/`, `test/`), Edge Functions (`supabase/functions/`), and SQL migrations (`supabase/migrations/`):

| Layer / Component | Direct `user_blocks` DML/SELECT | Direct `user_reports` DML/SELECT | Legacy `submit_user_report` Call | New Day 6–7 RPCs Used | Dependency Impact if Legacy Access Revoked |
|---|---|---|---|---|---|
| **Flutter Production (`lib/**`)** | **None (0)** | **None (0)** | **None (0)** | All 5 (`trust_repository.dart`) | **No impact** |
| **Flutter Tests (`test/**`)** | **None (0)** | **None (0)** | **None (0)** (docstring comment only) | Mocked via `TrustRpcCaller` (`trust_repository_test.dart`) | **No impact** |
| **Supabase Edge Functions (`supabase/functions/expire-stale-allocations/index.ts`)** | **None (0)** | **None (0)** | **None (0)** | None (calls `expire_stale_lifecycle_records` via `service_role`) | **No impact** |
| **Matching / Chat / Discovery / Lifecycle RPCs** | Accessed inside `SECURITY DEFINER` (`is_blocked_pair`, `_build_*`, `discover_compatible_intents`) | Accessed inside `SECURITY DEFINER` (`_run_lifecycle_expiry`, moderation RLS) | Invoked inside `SECURITY DEFINER` `submit_counterparty_report` | Standalone `SECURITY DEFINER` (`postgres` owner) | **No impact** (run as `postgres` owner) |
| **Moderation / Admin Oversight (`resolve_exchange_dispute`, `get_moderator_*`, `user_reports_select_reporter_or_mod`)** | **None (0)** | Admin AAL2 oversight uses `SELECT` on `public.user_reports` (verified in `verify_stage4_45_m6_a`) | **None (0)** | `get_my_submitted_reports` for end users | **No impact** (`user_reports` `SELECT` is unaffected by `SEC-DB-01`) |

---

## 5. SQL & HTTP Verification Suite Dependency Matrix

All 10 test files matching `user_blocks`, `user_reports`, or `submit_user_report` across `supabase/tests/` were audited:

| Test File | Line Reference | Exact Dependency / Assertion | Impact if `INSERT/DELETE` on `user_blocks` & `EXECUTE` on `submit_user_report` Revoked | Impact if `SELECT` on `user_blocks` Also Revoked |
|---|---|---|---|---|
| [verify_stage4_35_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_35_hardening.sql) | Lines 70–73, 314, 324, 371–432, 471–473 | Explicitly asserts `has_table_privilege('authenticated', 'public.user_blocks', 'SELECT, INSERT, DELETE')`; calls `submit_user_report` as `authenticated` (lines 324–432) and direct `INSERT`/`DELETE` on `user_blocks` (lines 471–473) | **BREAKS (FAIL)** — requires coordinated test migration to `block_counterparty`/`unblock_counterparty` & `submit_counterparty_report`, plus flipping privilege check to deny | Same |
| [verify_stage4_39_batch1.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_39_batch1.sql) | Lines 54–61, 335–456, 464–468 | Calls `submit_user_report(...)` 12+ times as `authenticated`; tests suspended-user `INSERT INTO public.user_blocks` (expects `42501`); checks `user_blocks_insert_blocker` policy exists | **BREAKS (FAIL)** on lines 335–456 (`permission denied for function submit_user_report`); lines 464–468 would fail from ACL rather than RLS | Same |
| [verify_day3_conversations_and_chat.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_day3_conversations_and_chat.sql) | Lines 260, 271 | Runs `INSERT INTO public.user_blocks` & `DELETE FROM public.user_blocks` as `authenticated` (`v_uid_a`) | **BREAKS (FAIL)** — must switch lines 260/271 to `block_counterparty`/`unblock_counterparty` | Same |
| [verify_stage4_13_a_fixtures.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql) | Lines 305–318, 375–376 | Direct `INSERT`, `SELECT`, `DELETE` on `public.user_blocks` under `SET LOCAL ROLE authenticated` | **BREAKS (FAIL)** — lines 305 & 375 must migrate to `block_counterparty`/`unblock_counterparty` | Lines 309–318 (`SELECT count(*)`) also break unless switched to `get_my_blocked_users()` or expected denial |
| [verify_stage4_13_a_http_and_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_http_and_aal2.ps1) | Lines 300–321 | PostgREST HTTP `POST /user_blocks`, `GET /user_blocks`, `DELETE /user_blocks` with User A JWT | **BREAKS (FAIL)** — `POST` & `DELETE` return `403/401`; must switch to `/rpc/block_counterparty` & `/rpc/unblock_counterparty` | `GET /user_blocks` (lines 303–305) also breaks unless switched to `/rpc/get_my_blocked_users` or negative denial assertion |
| [verify_stage4_3_f_cld_03_blocked_pair.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_3_f_cld_03_blocked_pair.sql) | Lines 222, 289, 327, 369, 394 | Direct `INSERT`/`DELETE` on `public.user_blocks` as `authenticated` | **BREAKS (FAIL)** — must switch to `block_counterparty` / `unblock_counterparty` (or `RESET ROLE` fixture setup) | Same |
| [verify_stage4_phase3_discovery.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_phase3_discovery.sql) | Line 294 | Direct `INSERT INTO public.user_blocks` under `SET LOCAL ROLE authenticated` (set at line 227) | **BREAKS (FAIL)** — must switch line 294 to `block_counterparty` | Same |
| [verify_stage4_day6_7_block_and_report.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_day6_7_block_and_report.sql) | Line 294 | `IF EXISTS (SELECT 1 FROM public.user_blocks)` under suspended caller | **NO IMPACT** if `SELECT` remains; tests RPCs for everything else | **BREAKS (FAIL)** at line 294 if `SELECT` is revoked (raises `42501`), unless updated to assert `insufficient_privilege` |
| [verify_stage4_45_m6_a_authorization_remediation.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_a_authorization_remediation.sql) | Line 358, Line 564 | Line 358 calls `submit_user_report` BEFORE `SET LOCAL ROLE authenticated` (runs as `postgres`); line 564 `SELECT`s `user_reports` as AAL2 admin | **NO IMPACT** (runs as `postgres` owner) | **NO IMPACT** |
| [verify_stage2_schema.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage2_schema.sql) | Lines 26–27 | Checks table existence and `ENABLE ROW LEVEL SECURITY` | **NO IMPACT** | **NO IMPACT** |

---

## 6. Security Impact & Minimum Privilege Analysis

### 6.1 Why Current Legacy Privileges Are Weak Defense-in-Depth
1. **Bypassing `block_counterparty` Rate Limit & Active-Target Guard:** An authenticated client calling PostgREST `POST /rest/v1/user_blocks` directly passes `user_blocks_insert_blocker` RLS (`blocker_user_id = current_platform_user_id() AND blocker_user_id <> blocked_user_id AND is_active_platform_user()`) and fires `trg_user_blocks_revoke_location_shares`, **but bypasses**:
   - The `20 blocks / 1 hour` rate limit enforced in `block_counterparty`.
   - The `v_target_status <> 'active'` guard (`COUNTERPARTY_UNAVAILABLE`).
   - Audit logging (`'user_block.created'` in `public.audit_logs`).
2. **Bypassing Unblock Audit Trail:** Calling `DELETE /rest/v1/user_blocks` directly passes `user_blocks_delete_blocker` **but bypasses** `'user_block.removed'` audit logging in `unblock_counterparty`.
3. **Bypassing `submit_counterparty_report` Participation-First Probe Ordering & UUID Redaction:** Direct `POST /rest/v1/rpc/submit_user_report` accepts raw `platform_users.id` UUIDs directly (instead of requiring `LEX-XXXXXX` + resolving participation first) and returns `'reported_user_id'` in the JSON payload.
4. **Exposure of Counterparty Internal UUID via `SELECT` on `user_blocks`:** Leaving `SELECT` granted on `public.user_blocks` permits an active user to query `GET /rest/v1/user_blocks` and retrieve the counterparty's internal `blocked_user_id` (`platform_users.id` UUID), contradicting the zero-UUID design goal of `get_my_blocked_users()`.

### 6.2 Minimum Privileges Required by Day 6–7 RPCs
Because `block_counterparty`, `unblock_counterparty`, `get_my_blocked_users`, `submit_counterparty_report`, `get_my_submitted_reports`, and `submit_user_report` are all `SECURITY DEFINER` owned by `postgres` with `SET search_path = pg_catalog, public, extensions`:
- **Caller execution flow in `submit_counterparty_report`:**
  1. `authenticated` executes `submit_counterparty_report` (`GRANT EXECUTE ... TO authenticated`).
  2. Effective SQL execution role switches to `postgres` (`SECURITY DEFINER`), while `auth.uid()` reads the preserved session JWT GUC (`request.jwt.claim.sub` / `request.jwt.claims`).
  3. `submit_counterparty_report` calls `public.submit_user_report(...)` **as `postgres`**, so `authenticated` does **not** need `EXECUTE` on `public.submit_user_report(...)` (revoking `PUBLIC, anon, authenticated` does not block internal delegation; `service_role` and `postgres` continue working).
- **Minimum required `public.user_blocks` privileges for `authenticated`:** **NONE** (`get_my_blocked_users()`, `block_counterparty()`, and `unblock_counterparty()` handle all reads/inserts/deletes under `SECURITY DEFINER`). Note: `service_role` and `postgres` retain full table privileges.

---

## 7. Backward-Compatibility Risks

| Domain | Risk Level | Details |
|---|---|---|
| Flutter App (Stage 1–4 UI) | **None** | `SupabaseTrustRepository` uses only the 5 new RPCs. |
| Matching / Chat / Discovery / Stage 2 | **None** | All matching/chat/discovery enforcement (`is_blocked_pair`, `is_conversation_pair_unblocked`, `_build_*`) runs via `SECURITY DEFINER` functions owned by `postgres`. |
| Reporting & Moderation / Admin Workflows | **None** | `user_reports` direct `INSERT` was already revoked in Stage 4.35 (`20261209064322`); `user_reports` `SELECT` (used by reporter & AAL2 admin oversight) is preserved untouched. |
| Legacy SQL & PowerShell Verification Suites | **High (if tests are not updated)** | **7 existing verification scripts** directly invoke `user_blocks` table DML or `submit_user_report(...)` as `authenticated` and **will fail** unless updated in the same remediation change set. |

---

## 8. Exact Proposed SQL Remediation (Forward-Only Migration)

### Scope Choice
- **Recommended Minimal + Complete `SEC-DB-01` Lock (Revoke all client table privileges on `public.user_blocks` + lock `submit_user_report`):**
  Matches Stage 4.35's write-lock pattern while also preventing direct `SELECT` exposure of `blocked_user_id` UUIDs on `public.user_blocks`.
  *(If `SELECT` on `public.user_blocks` is intentionally kept to avoid touching the 2 read assertions in `verify_stage4_13_a` / `verify_stage4_day6_7`, replace `REVOKE ALL ON TABLE public.user_blocks` below with `REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON TABLE public.user_blocks`.)*

```sql
-- Forward-only remediation for SEC-DB-01:
-- Enforce RPC-only blocking/unblocking and counterparty-scoped reporting.

-- 1. Strip direct client privileges on public.user_blocks
--    (Preserve RLS policies as defense-in-depth and retain service_role/postgres access.)
REVOKE ALL ON TABLE public.user_blocks
    FROM PUBLIC, anon, authenticated;

GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.user_blocks
    TO service_role;

-- 2. Restrict legacy public.submit_user_report(...) to internal/service_role callers only
--    (`public.submit_counterparty_report(...)` invokes it internally under SECURITY DEFINER ownership.)
REVOKE ALL ON FUNCTION public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)
    FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)
    TO service_role;
```

*Notes:*
1. Keep existing RLS policies (`user_blocks_select_blocker`, `user_blocks_insert_blocker`, `user_blocks_delete_blocker`) intact so `verify_stage4_39_batch1.sql` policy-inspection checks continue to validate defense-in-depth (mirroring how `user_reports_insert_reporter` was retained after Stage 4.35 revoked `INSERT` on `user_reports`).
2. Keep `CREATE OR REPLACE FUNCTION public.submit_user_report(...)` signature unchanged unless/until migrating its body into `private`, because `20261222120000` preconditions check `to_regprocedure('public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)')`.

---

## 9. Rollback Considerations

Because LocalExchange uses strict forward-only migrations in Cloud/local environments, any emergency rollback after applying the SEC-DB-01 remediation migration must be executed as a new forward-only migration restoring only the legacy grants (without reverting `schema_migrations` or removing triggers/indexes):

```sql
-- Forward-only emergency rollback (only if legacy direct DML compatibility is urgently needed)
GRANT SELECT, INSERT, DELETE ON TABLE public.user_blocks TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB) TO authenticated;
```

No data backfill or destructive schema changes are involved, so forward-only rollback is instantaneous and lossless.

---

## 10. Required Regression Tests & Coordinated Test Updates

Before deploying a SEC-DB-01 remediation migration, authorize updating the **7 dependent SQL/PS1 verification scripts** to migrate positive workflow setup/calls from direct `user_blocks` DML and `submit_user_report(...)` to `block_counterparty(...)`, `unblock_counterparty(...)`, `get_my_blocked_users()`, and `submit_counterparty_report(...)`, and convert legacy privilege assertions into negative security tests:

1. **Coordinated Suite Updates (7 files):**
   - `verify_day3_conversations_and_chat.sql` (lines 260, 271)
   - `verify_stage4_13_a_fixtures.sql` (lines 305–318, 375–376)
   - `verify_stage4_13_a_http_and_aal2.ps1` (lines 300–321)
   - `verify_stage4_35_hardening.sql` (lines 70–73, 314–432, 471–473)
   - `verify_stage4_39_batch1.sql` (lines 335–468)
   - `verify_stage4_3_f_cld_03_blocked_pair.sql` (lines 222, 289, 327, 369, 394)
   - `verify_stage4_phase3_discovery.sql` (line 294)
   *(Plus `verify_stage4_day6_7_block_and_report.sql` line 294 if `SELECT` on `user_blocks` is also revoked.)*
2. **New Positive & Negative Assertions in `verify_stage4_day6_7_block_and_report.sql`:**
   - Assert `has_table_privilege('authenticated', 'public.user_blocks', 'SELECT/INSERT/UPDATE/DELETE/TRUNCATE')` is `false` (or `INSERT/UPDATE/DELETE` if `SELECT` retained) and `anon`/`PUBLIC` have zero privileges.
   - Assert `has_function_privilege('authenticated', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE')` is `false`.
   - Assert direct `INSERT`/`DELETE` on `public.user_blocks` and direct `PERFORM public.submit_user_report(...)` under `SET LOCAL ROLE authenticated` raise `42501` (`insufficient_privilege`).
   - Assert `public.submit_counterparty_report(...)` still succeeds as `authenticated`, enforces all rate limits / participation / validation rules, strips `reported_user_id`, and writes `audit_logs`.
   - Assert PostgREST HTTP `POST /rest/v1/user_blocks`, `DELETE /rest/v1/user_blocks`, and `POST /rest/v1/rpc/submit_user_report` return `401/403` for `authenticated` JWTs.
3. **Full Verification Gate (Disposable PostgreSQL 17.12):**
   - Clean bootstrap from 0 -> all migrations (`34/34` PASS).
   - **24/24** SQL regression suites PASS + **4/4** PowerShell HTTP/GoTrue/Concurrency suites PASS.

---

## 11. Final Investigation Decision

- **Verdict:** **`SAFE TO REMEDIATE`**
- **Condition:** Remediate via a single small forward-only migration revoking legacy `authenticated`/`anon`/`PUBLIC` table privileges on `public.user_blocks` and `EXECUTE` on legacy `public.submit_user_report(UUID, ...)`, executed together with owner-approved updates to the 7 legacy SQL/HTTP test files.

Stopping here and awaiting owner approval before implementing any changes.
