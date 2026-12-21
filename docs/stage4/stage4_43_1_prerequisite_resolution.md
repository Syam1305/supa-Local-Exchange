# LocalExchange — Stage 4.43.1 / 4.43.2: Staging Deployment Prerequisite Resolution Report

**Date:** 2026-12-11  
**Stage:** Stage 4.43.1 & 4.43.2 (Prerequisite & Backup Validation Closure — No Migration Deployment)  
**Workspace:** `C:\Projects\LocalExchange`  
**Git Branch / HEAD:** `main` @ `4874f3c4e004257d938a66eba182c94e96ad567a`  
**Stage 4.43.1 Closure:** **COMPLETE**  
**Stage 4.44 Deployment Readiness:** **READY** *(Fresh pre-Stage-4.44 PostgreSQL 17.12 backup `localexchange_cloud_pre_stage4_44_20261211_072755.dump` created and validated with exit code `0`; all migration-chain, Cloud history, duplicate-report, PG 17 ACL, and workspace preservation gates **PASS**. Moderator test readiness remains **BLOCKED** for Case 9 authorized moderator resolution E2E until an administrator provisions a dedicated moderator account.)*

---

## 1. Summary Matrix of Stage 4.43 Blockers & Resolution Status

| # | Original Stage 4.43 Blocker | Action Performed (Stage 4.43.1 / 4.43.2) | Evidence Summary | Status |
|---|---|---|---|---|
| B1 | Supabase CLI missing from `PATH` / WSL | Inspected global `PATH`, WinGet, Chocolatey, WSL, and npm `_npx` cache; tested offline invocation cleanly | Found cached `supabase@3.6.0` in `_npx`; `npx --offline supabase --workdir "C:\Projects\LocalExchange" migration list --remote` succeeded (exit `0`) against linked project | **PASS** *(optional global install command documented; not installed without approval)* |
| B2 | Missing current PG 17 Cloud backup | Created fresh PG 17.12 custom backup `C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_44_20261211_072755.dump` and independently verified file size, archive header, `pg_restore --list`, and recorded migrations | File exists (`764,577` bytes); created `2026-12-11 07:29:00 UTC`; `postgres:17-alpine` `pg_restore --list` exited `0` (`726` TOC entries, Format `CUSTOM 1.16-0`, PG `17.12`); contains exact 20 pre-Stage-4.39 migrations (`202611270001`–`20261209064322`) | **PASS** |
| B3 | Live Cloud `schema_migrations` state `NOT VERIFIED` | Executed `--remote --read-only` SQL queries & `migration list --remote` | Confirmed PG `17.12` (`170012`), `20` applied migrations (`202611270001`–`20261209064322`), `0` missing/unexpected versions, all `4` pending migrations still absent (`"remote": ""`) | **PASS** |
| B4 | Duplicate open `user_reports` preflight `NOT VERIFIED` | Checked exact index predicate/columns in `20261209154000`; ran `--remote --read-only` duplicate query on Cloud | `total_reports = 0`, `open_reports = 0`, `duplicate_group_count = 0`, `excess_duplicate_rows = 0` | **PASS** |
| B5 | Cloud PG 17 `MAINTAIN` & permission audit across all 25 tables | Executed `--remote --read-only` queries against `pg_class.relacl`, `pg_attribute.attacl`, `pg_proc.proacl`, and `pg_policies` | Verified `25/25` RLS enabled, `0/25` tables with client `MAINTAIN`, `notification_events` UPDATE restricted strictly to `read_at`, `user_reports` direct INSERT revoked (`submit_user_report` active), full `service_role` privileges, and idempotency helpers pending Stage 4.42 | **PASS** *(pre-deploy baseline verified)* |
| B6 | Moderator provisioning readiness & zero Cloud moderators | Audited schema, RLS, RPCs, Edge Functions, and live Cloud role distribution | Moderator authorization mechanism verified (`is_moderator_or_admin()`); authorized moderator test account not yet provisioned (`2` `'user'` accounts, `0` moderators on Cloud); moderator dispute-resolution Cloud E2E pending | **BLOCKED** *(moderator test readiness; security model PASS)* |

---

## 2. Detailed Task Resolution & Evidence

### Task 1 — Supabase CLI Readiness (`PASS` via `npx --offline supabase`; optional global install documented)

- **Action Performed:** Checked `Get-Command supabase`, `PATH`, WinGet, Scoop, WSL, and `C:\Users\nsyam\AppData\Local\npm-cache\_npx`. Ran read-only CLI checks using `npx --offline supabase` (without downloading or installing packages).
- **Evidence & Command Results:**
  - Global `supabase` is not installed on Windows `PATH` (`Get-Command supabase` fails) or WSL (`which supabase` fails), and WinGet has no installed package matching `Supabase`.
  - Cached npm `_npx` directory `C:\Users\nsyam\AppData\Local\npm-cache\_npx\aa8e5c70f9d8d161` holds `supabase` version **`3.6.0`** (`dist/supabase.js`).
  - `npx --offline supabase --workdir "C:\Projects\LocalExchange" migration list --remote` succeeded with exit code `0`, confirming active authenticated project link and working `db query --remote --read-only` access.
- **Recommended Safe Global Installation Option (Only If Operator Wants `supabase` on Global `PATH`, Not Installed Without Approval):**
  ```powershell
  # Option A (Windows Scoop — recommended by Supabase docs):
  scoop bucket add supabase https://github.com/supabase/supabase-bucket.git
  scoop install supabase

  # Option B (No global install needed — reuse already-cached offline CLI):
  npx --offline supabase --version
  ```

---

### Task 2 — PostgreSQL 17 Backup Verification (`PASS`)

- **Backup Artifact:** `C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_44_20261211_072755.dump`
- **File Size:** **`764,577` bytes** (exact match; nonzero)
- **Timestamps:**
  - Archive created timestamp (PG dump header): **`2026-12-11 07:29:00 UTC`**
  - Windows filesystem timestamps: `CreationTimeUtc = 2026-12-11 07:29:00 UTC`, `LastWriteTime = 2026-12-11 13:01:43` (`2026-12-11 07:31:43 UTC`)
- **PostgreSQL 17 Archive Validation (`postgres:17-alpine` `pg_restore --list`):**
  - **Exit Code:** **`0`**
  - **Format & Versions:** `Format: CUSTOM`, `Dump Version: 1.16-0`, `Compression: gzip`, `Dumped from database version: 17.12`, `Dumped by pg_dump version: 17.12`, `TOC Entries: 726` (`735` TOC lines), readable cleanly with zero warnings or errors.
- **Backup Timing Relative to Pending Migrations (`PASS`):**
  - Inspecting `supabase_migrations.schema_migrations` directly inside the `.dump` archive via `pg_restore --data-only` confirms **`20`** recorded versions (`202611270001` through `20261209064322`).
  - Independent `npx --offline supabase --workdir "C:\Projects\LocalExchange" migration list --remote` after backup creation confirms all four pending migrations (`20261209154000`, `20261209162000`, `20261210150000`, `20261210160000`) remain **undeployed** (`"remote": ""`).
  - Therefore, this backup strictly precedes all four pending migrations.
- **Prior Backup Inventory (Preserved Untouched):** `localexchange_pre_stage4_35_20261209_115802.dump` (`1,038,408` bytes), `localexchange_cloud_pre_stage4_20261207_153441.dump` (`387,174` bytes), `localexchange_cloud_pre_stage4_20261207_153331.dump` (`0` bytes). None were overwritten, renamed, deleted, or restored.

---

### Task 3 — Live Cloud Migration History (`PASS`)

- **Action Performed:** Executed `npx --offline supabase --workdir "C:\Projects\LocalExchange" migration list --remote` and `db query --remote --read-only` against Cloud.
- **Actual Observed Cloud Results:**
  - **PostgreSQL Version:** `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`server_version_num = 170012`)
  - **Extensions Installed:** `pg_cron@1.6.4`, `pgcrypto@1.3`, `postgis@3.3.7`, `uuid-ossp@1.1`
  - **Recorded Cloud Migration Versions (`20` rows):**
    `202611270001`, `202611270002`, `202611270003`, `202611270004`, `202611270005`, `202611300001`, `202611300002`, `202611300003`, `202612020001`, `202612020002`, `202612020003`, `202612020004`, `202612020005`, `20261205072725`, `20261206033449`, `20261206082200`, `20261206102611`, `20261207100825`, `20261207100919`, `20261209064322`
  - **Missing / Unexpected Cloud Versions:** `0` missing prior migrations, `0` unexpected remote-only versions.
  - **Confirmed Absent Pending Migrations (`"remote": ""`):**
    1. `20261209154000` (`stage_4_39_batch1_security_and_lifecycle_fixes`)
    2. `20261209162000` (`stage_4_39_batch2_exchange_dispute_lifecycle`)
    3. `20261210150000` (`stage_4_40_intent_lifecycle_idempotency`)
    4. `20261210160000` (`stage_4_42_idempotency_retention_and_sha256`)
  - **Existing `pg_cron` Baseline on Cloud:** Single job `lex_expire_stale_lifecycle_records` with `5,548` total runs, `5,548` succeeded, `0` non-succeeded runs (latest run `2026-12-11 07:19:00.024789+00`).
  - **Agreement With Stage 4.43 Report:** Matches the Stage 4.43 baseline hypothesis (`20` deployed + `4` pending local) 100%.

---

### Task 4 — Duplicate Open-Report Preflight (`PASS`)

- **Verified Index Definition (`20261209154000` lines 37–44):**
  ```sql
  CREATE UNIQUE INDEX IF NOT EXISTS uq_user_reports_open_interaction
      ON public.user_reports (
          reporter_user_id,
          reported_user_id,
          COALESCE(allocation_id, '00000000-0000-0000-0000-000000000000'::uuid),
          COALESCE(conversation_id, '00000000-0000-0000-0000-000000000000'::uuid)
      )
      WHERE status IN ('submitted', 'under_review');
  ```
- **Read-Only Cloud Query Results (Zero PII Returned):**
  - `total_reports = 0`
  - `open_reports = 0`
  - `duplicate_group_count = 0`
  - `excess_duplicate_rows = 0`
- **Conclusion:** `uq_user_reports_open_interaction` will create cleanly with zero key collisions.

---

### Task 5 — PostgreSQL 17 Permissions Across All 25 Domain Tables (`PASS` on pre-deploy Cloud baseline; internal helpers pending Stage 4.42)

Using direct catalog queries (`pg_class.relacl`, `pg_class.relrowsecurity`, `pg_attribute.attacl`, `pg_proc.proacl`) because `information_schema` hides ACLs not owned by `supabase_read_only_user`:

1. **RLS Status:** `25 / 25` tables in `public` have `rowsecurity = true`.
2. **`MAINTAIN` Privilege Check Across All 25 Tables:** **`client_has_maintain = false` on all `25 / 25` tables** for `PUBLIC`, `anon`, and `authenticated` (including the 11 tables outside Stage 4.35's 14-table list: `appeals`, `call_participants`, `call_sessions`, `conversation_participants`, `device_tokens`, `disputes`, `idempotency_keys`, `location_proposals`, `messages`, `temporary_location_shares`, `user_reports`).
3. **Table-Level Client (`authenticated` / `anon` / `PUBLIC`) & `service_role` Privileges Across All 25 Tables:**
   - **`PUBLIC` and `anon`:** `0` privileges on all `25 / 25` tables.
   - **`service_role`:** Full `DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE` on all `25 / 25` tables.
   - **`authenticated` privileges observed on Cloud:**
     - `idempotency_keys`: `<none>` (zero client privileges).
     - `user_reports`: `authenticated:SELECT` only (`INSERT` revoked; strict policy `user_reports_select_reporter_or_mod` and `user_reports_insert_reporter` confirmed).
     - `user_blocks`: `authenticated:DELETE, INSERT, SELECT` (policies `user_blocks_select_blocker`, `user_blocks_insert_blocker`, `user_blocks_delete_blocker`; Stage 4.39 Batch 1 will tighten `INSERT` with `is_active_platform_user()`).
     - `device_tokens`: `authenticated:DELETE, SELECT`.
     - `messages`: `authenticated:INSERT, SELECT` (`deleted_at` column `UPDATE` via column ACL).
     - `notification_events`: table-level `authenticated:SELECT` only + column-level `attacl` confirming **`read_at: authenticated:UPDATE` ONLY** (and policy `notification_events_update_read_own`).
     - Remaining 19 tables (`appeals`, `audit_logs`, `call_participants`, `call_sessions`, `conversation_participants`, `conversations`, `disputes`, `exchange_sessions`, `intent_status_history`, `liquidity_intents`, `location_proposals`, `match_allocations`, `match_events`, `match_requests`, `platform_users`, `reputation_events`, `temporary_location_shares`, `user_profiles`, `verification_records`): `authenticated:SELECT` only (with column-level `conversation_participants` updates for `last_read_at, is_muted`).
4. **Function Execute Privileges Observed on Cloud:**
   - `submit_user_report`: `SECURITY DEFINER`, `search_path=pg_catalog, public, extensions`, `EXECUTE` for `authenticated, postgres, service_role` only.
   - `is_moderator_or_admin`, `is_admin_user`: `SECURITY DEFINER`, `search_path=pg_catalog, public, extensions`, `EXECUTE` for `authenticated, postgres, service_role` only.
   - `expire_stale_lifecycle_records`, `_run_lifecycle_expiry`: `SECURITY DEFINER`, `search_path=pg_catalog, public, extensions`, `EXECUTE` for `postgres, service_role` only (client roles excluded).
   - `_idempotency_request_hash`, `_idempotency_prepare`, `_idempotency_store`, `cleanup_expired_idempotency_keys`, `open_exchange_dispute`, `resolve_exchange_dispute`: **0 rows on Cloud currently** (expected — introduced by pending Stage 4.39 Batch 2 and Stage 4.42 migrations; strict helper lockdown already verified locally in Stage 4.42).

---

### Task 6 — Moderator Provisioning Readiness (`PASS` security model; `BLOCKED` for live moderator E2E Case 9)

- **Recognized Roles (`202611270002` lines 11):** `public.platform_users.role TEXT NOT NULL DEFAULT 'user' CHECK (role IN ('user', 'moderator', 'admin'))`.
- **Authorization Verification:**
  - `public.is_moderator_or_admin()` (`202611270005` lines 43–57): `SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`, checks `pu.auth_user_id = auth.uid() AND pu.account_status = 'active' AND pu.role IN ('moderator', 'admin')`.
  - Pending `public.resolve_exchange_dispute(...)` (`20261209162000` / `20261210160000`) additionally checks caller row `role IN ('moderator', 'admin')`, `is_moderator_or_admin()`, active account status, and conflict-of-interest exclusion (moderator cannot be `opened_by_user_id`, `cash_provider_user_id`, or `upi_provider_user_id`).
- **Protection Against Privilege Escalation:** `public.platform_users` grants `SELECT` only to `authenticated` (all writes revoked in `202611270005` and `202611300002`), `provision_user()` always inserts `role = 'user'`, and `update_my_profile()` only modifies `public.user_profiles`.
- **Provisioning Mechanism & Current Cloud State:**
  - Inspecting all 24 migrations and Edge Functions (`supabase/functions/expire-stale-allocations/index.ts`) confirms **no client-facing, Edge-Function, or self-service moderator assignment RPC exists**. Role elevation is exclusively an out-of-band privileged DBA/Supabase SQL Editor operation (`postgres` / `service_role`).
  - Live Cloud query on `public.platform_users`: currently **`user_count = 2` (`role = 'user', account_status = 'active'`)** and **`0` `moderator` or `admin` rows**.
- **Audit Logging of Moderator Actions:** `resolve_exchange_dispute(...)` records `audit_logs` (`actor_user_id`, `actor_role`, `action = 'dispute.resolved_completed' | 'dispute.resolved_cancelled'`, `target_table = 'disputes'`, metadata), `disputes.resolved_by_admin_id`, `match_events`, `intent_status_history` (when capacity changes), and `notification_events`.
- **Staging Requirement & Recommendation (`BLOCKED` for Case 9 Only):** Participant dispute opening (`open_exchange_dispute`) and unauthorized resolution rejection (Case 10) require only the existing two test users. Authorized moderator dispute resolution E2E (Case 9) is **BLOCKED** until an administrator provisions a dedicated 3rd non-participant test phone account and promotes it via audited SQL Editor (`UPDATE public.platform_users SET role = 'moderator' ...` + `INSERT INTO public.audit_logs ...`), strictly outside client RPCs and never promoting User A or User B.

---

## 3. Remaining E2E Prerequisite Note (Moderator Testing)

- **Moderator authorization mechanism:** **Verified** (`public.platform_users.role` server-controlled check constraint + `public.is_moderator_or_admin()` + conflict-of-interest exclusion in `resolve_exchange_dispute`).
- **Authorized moderator test account:** **Not yet provisioned** (live Cloud currently holds `2` active `'user'` accounts and `0` `'moderator'` / `'admin'` accounts).
- **Moderator dispute-resolution Cloud E2E:** **Pending / `BLOCKED`** for Case 9 until an administrator assigns `role = 'moderator'` out-of-band via audited SQL Editor to a dedicated 3rd non-participant test account. Deployment of the 4 pending migrations and participant-side Cloud E2E tests (Cases 1–8, 10–15) are not blocked.

---

## 4. Preservation Verification

| Check | Expected Value | Final Observed Result | Status |
|---|---|---|---|
| Git HEAD | `4874f3c4e004257d938a66eba182c94e96ad567a` | `4874f3c4e004257d938a66eba182c94e96ad567a` | **PASS** |
| `supabase/config.toml` SHA-256 | `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A` | `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A` | **PASS** |
| Migration File Count | `24` | `24` | **PASS** |
| `git diff --check` | `exit=0` | `exit=0` | **PASS** |
| Cloud Migration State | `20` applied, `4` pending absent | Verified via `migration list --remote` | **PASS** |

---

## 5. Final Stage 4.43 Closure Verdict

- **Backup verification:** **PASS**
- **Migration history:** **PASS**
- **Workspace preservation:** **PASS**
- **Moderator test readiness:** **BLOCKED** *(Moderator authorization mechanism: verified; Authorized moderator test account: not yet provisioned; Moderator dispute-resolution Cloud E2E: pending)*
- **Stage 4.43.1 closure:** **COMPLETE**
- **Stage 4.44 deployment readiness:** **READY** *(Ready for controlled Cloud migration deployment `20261209154000`–`20261210160000`, post-deployment SQL verification, and two-user participant E2E tests; Case 9 moderator resolution E2E awaits admin provisioning of a dedicated moderator account.)*
