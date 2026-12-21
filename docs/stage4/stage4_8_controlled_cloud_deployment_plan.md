# LocalExchange — Stage 4.8: Controlled Cloud Migration Deployment Plan & Approval Preparation

**Stage:** 4.8 (Controlled Cloud Migration Deployment Plan — Planning & Read-Only Assessment Only)  
**Workspace:** `C:\Projects\LocalExchange`  
**Target Supabase Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `APP_ENV=staging`)  
**Target Database Engine:** PostgreSQL `17.12` (`server_version_num = 170012`)  
**Date:** 2026-12-19  
**Final Verdict:** **READY WITH CONDITIONS**

> **Strict Execution Boundary:** Zero `supabase db push` runs, zero Cloud SQL writes, zero migration repairs, zero Auth/Twilio/password changes, and zero Cloud moderator/user account creations were performed during Stage 4.8. All Cloud deployment actions below remain **unexecuted** pending explicit human authorization.

---

## 1. Executive Summary & Source Report Reconciliation

### 1.1 Reconciled Stage 4.3 – 4.7 Evidence
| Source Stage | Report / Artifact | Reconciled Status & Key Evidence |
| :--- | :--- | :--- |
| **Stage 4.2 / 4.3** | [stage4_2_pg17_test_closure_and_f_cld_03_design_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_2_pg17_test_closure_and_f_cld_03_design_report.md) *(Note: [stage4_3_security_migration_finalization_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_3_security_migration_finalization_report.md) exists on disk at `0` bytes; Stage 4.4–4.5 independently recorded the Stage 4.3 migration hashes)* | Isolated **PG 17.12 + GoTrue v2.199.0 + PostgREST v16.6** verification passed `20/20` SQL suites, `3/3` M6-B multi-connection concurrency races, M6-C/M6-D HTTP TOTP AAL2 flows, and `6/6` Option A downstream suites (`F-CLD-03`). |
| **Stage 4.4** | [stage4_4_cloud_deployment_preflight_and_recovery_plan.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_4_cloud_deployment_preflight_and_recovery_plan.md) | **READY WITH CONDITIONS.** Locked target `odfnltinkpjwsafvjbon`, verified `24` Cloud migrations, `6` pending local migrations, `0` Cloud moderators, and `explicit_tx_count = 0` top-level transaction blocks. |
| **Stage 4.5** | [stage4_5_fresh_cloud_backup_verification_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_5_fresh_cloud_backup_verification_report.md) & [stage4_5_final_readiness_review.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_5_final_readiness_review.md) | **BACKUP VERIFIED / READY WITH CONDITIONS.** Captured fresh PG 17.12 custom-format backup `localexchange_cloud_pre_stage4_5_20261218_160752.dump` (`1,406,567` bytes) using the rotated Cloud DB password (`pg_restore --list` exit `0`, `1,714` TOC entries). |
| **Stage 4.6** | [stage4_6_postgresql_17_full_restore_validation_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_6_postgresql_17_full_restore_validation_report.md) | **PASS WITH CONDITIONS.** Real `pg_restore` into isolated PG 17.12 restored `25/25` `public` tables cleanly, exiting `1` solely on `27` `role "supabase_realtime_admin" does not exist` `realtime.*` lines. |
| **Stage 4.7** | [stage4_7_postgresql_restore_error_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_7_postgresql_restore_error_remediation_report.md) | **PASS — CLEAN FULL DATABASE RESTORE VERIFIED.** Adding `CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN;` in isolated PG 17.12 resolved all `27` errors cleanly (`PG_RESTORE_EXIT=0`, `0` errors, `0` warnings without `--no-owner`/`--no-acl`; `13/13` baseline suites passed + `2` expected pre-M1 assertions). |

---

## 2. Six Pending Migrations & Checksum Verification

Verified in exact chronological deployment order on `2026-12-19`:

| Order | ID | Migration Filename | Bytes | Stage 4.3 Expected SHA-256 | Current Verified SHA-256 | Match |
| :---: | :---: | :--- | :---: | :--- | :--- | :---: |
| **1** | **M1** | `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` | `35,737` | `64117266B4B08939477A2E471AA3D172F3B2AFFEE1FD426990BF439AB86FD7DD` | `64117266B4B08939477A2E471AA3D172F3B2AFFEE1FD426990BF439AB86FD7DD` | **EXACT MATCH** |
| **2** | **M2** | `20261211130000_stage_4_45_m2_moderator_rpcs.sql` | `24,770` | `667E1F3F7DE952F09B442E896D51124140D83BB81CB36551E47569ABF6AA2CDB` | `667E1F3F7DE952F09B442E896D51124140D83BB81CB36551E47569ABF6AA2CDB` | **EXACT MATCH** |
| **3** | **M6-A** | `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` | `31,344` | `F09844B4133B3DF1521BFD73CDC3EBAD006F9AA3E4131270B4E291879C63D537` | `F09844B4133B3DF1521BFD73CDC3EBAD006F9AA3E4131270B4E291879C63D537` | **EXACT MATCH** |
| **4** | **M6-B** | `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql` | `33,421` | `C922B69DFF98DBD7C5EEADAA555CD2A182937E942F20EF0CFDB47FF677A6CFB0` | `C922B69DFF98DBD7C5EEADAA555CD2A182937E942F20EF0CFDB47FF677A6CFB0` | **EXACT MATCH** |
| **5** | **M6-C** | `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql` | `13,488` | `AF91A6B2703296BE299C20A7FFA1AC93871F71AFC4D45D1C531BFBC738DF842A` | `AF91A6B2703296BE299C20A7FFA1AC93871F71AFC4D45D1C531BFBC738DF842A` | **EXACT MATCH** |
| **6** | **F-CLD-03** | `20261218000000_stage_4_2_f_cld_03_option_a.sql` | `4,205` | `FE51B036DF2ABE482282A9BA9030D72A5187842777923223F4A20479FABACD14` | `FE51B036DF2ABE482282A9BA9030D72A5187842777923223F4A20479FABACD14` | **EXACT MATCH** |

*(Transaction safety check across source files: zero top-level `BEGIN;` / `COMMIT;` statements; all `BEGIN` tokens sit inside `DO $$ ... $$;` blocks or `AS $function$ ... $function$;` bodies, so Supabase CLI wraps each migration inside one atomic transaction.)*  
*(Cosmetic note: `20261218000000_stage_4_2_f_cld_03_option_a.sql` retains lines 1–2 `-- REVIEW DRAFT ONLY — DO NOT PLACE IN supabase/migrations/ OR DEPLOY YET` from its Stage 4.2 draft origin. Left untouched intentionally so the verified checksum stays intact.)*

---

## 3. Source-Verified Dependency Analysis & Window Policy

### 3.1 Per-Migration Dependency & Security Assessment

1. **M1 — `20261211120000_stage_4_45_m1_moderator_security_hardening.sql`**
   - **AAL2 Requirements:** Adds `public._current_jwt_aal()` (reads server-verified `request.jwt.claim.aal` / `request.jwt.claim` / `request.jwt.claims` only; revoked from `PUBLIC, anon, authenticated`), updates `public.is_moderator_or_admin()` and creates `public.is_admin_user()` requiring `account_status = 'active'`, role check, and `_current_jwt_aal() = 'aal2'`.
   - **Audit Log Protections:** Revokes DML/DDL grants + conditionally runs `REVOKE MAINTAIN ON TABLE public.audit_logs FROM PUBLIC, anon, authenticated` (`server_version_num >= 170000`), adds `prevent_audit_log_mutation()` (`42501 AUDIT_LOG_IMMUTABLE`) + `trg_audit_logs_immutable_row` (`BEFORE UPDATE OR DELETE`) + `trg_audit_logs_immutable_truncate` (`BEFORE TRUNCATE`), and narrows `audit_logs_select_mod_or_admin`.
   - **Claim Protections & Scoped RLS:** Adds `disputes.assigned_moderator_id` + `disputes.claimed_at` + `idx_disputes_status_assigned_created`; adds `claim_exchange_dispute(uuid, uuid)` with Stage 4.42 SHA-256 idempotency, row locking (`disputes` -> `match_allocations`), self-exclusion, and `open` + unassigned enforcement; adds `is_assigned_dispute_moderator_for_conversation` and `is_assigned_dispute_moderator_for_session`; tightens `messages_select_participant`, `location_proposals_select_participants_or_mod`, and `platform_users_select_own`; updates `resolve_exchange_dispute` with AAL2 and `temporary_location_shares` scrub.
   - **Residual Gap Until M6-A:** M1 still permits `resolve_exchange_dispute` on unclaimed `'open'` disputes (`v_dispute.status = 'under_review' AND assigned_moderator_id IS NOT NULL AND <> caller`), leaves `13` residual `OR is_moderator_or_admin()` direct `SELECT` policies on domain/ops tables, and is non-idempotent on raw `psql` re-run (`CREATE POLICY platform_users_select_own` has no preceding `DROP POLICY IF EXISTS platform_users_select_own`).

2. **M2 — `20261211130000_stage_4_45_m2_moderator_rpcs.sql`**
   - **Depends On:** M1 (`_current_jwt_aal()`, `is_moderator_or_admin()`, `is_admin_user()`, `disputes.assigned_moderator_id`, `disputes.claimed_at`).
   - **RPCs & Indexes:** Creates `idx_disputes_queue_order`, `idx_disputes_assigned_created`, `idx_match_events_alloc_created_id`, `idx_messages_conv_created_asc`; creates `get_my_moderation_capabilities()`, `get_moderator_dispute_queue(TEXT, INT, TIMESTAMPTZ, UUID)`, and `get_moderator_dispute_detail(UUID)` (`STABLE SECURITY DEFINER`, pinned `SET search_path = pg_catalog, public, extensions`, revoked from `PUBLIC, anon`, granted to `authenticated`).

3. **M6-A — `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql`**
   - **Depends On:** M1 (`assigned_moderator_id`, `is_moderator_or_admin`, `is_admin_user`, `is_assigned_dispute_moderator_for_conversation`, Stage 4.42 SHA-256 idempotency helpers).
   - **Closures:** Adds `is_assigned_dispute_moderator_for_allocation`, `is_assigned_dispute_moderator_for_match_request`, and `is_assigned_dispute_moderator_for_user_profile`; replaces all `13` residual blanket moderator `SELECT` policies (`disputes`, `audit_logs` [narrows moderator from `'disputes','user_reports','appeals'` to assigned non-self `'disputes'`], `liquidity_intents`, `intent_status_history`, `user_profiles`, `match_requests`, `match_allocations`, `match_events`, `exchange_sessions`, `conversations`, `reputation_events`, `user_reports`, `appeals`); rewrites `resolve_exchange_dispute` to reject unclaimed `'open'` disputes and enforce `assigned_moderator_id = v_caller_user_id` with non-enumerating `42501 DISPUTE_ACCESS_DENIED`.

4. **M6-B — `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql`**
   - **Depends On:** M1 (`assigned_moderator_id`, `claimed_at`, `_current_jwt_aal`, `is_admin_user`, SHA-256 idempotency helpers) and M6-A assignment model.
   - **Closures:** Creates 26th `public` table `public.dispute_assignment_history` (`RLS` enabled, write/DDL + PG17 `REVOKE MAINTAIN`, `SELECT` granted to `authenticated` via `is_admin_non_self_for_dispute`), immutable trigger function `prevent_dispute_assignment_history_mutation()`, triggers `trg_dispute_assignment_history_immutable_row` & `trg_dispute_assignment_history_immutable_truncate`, and AAL2 admin RPCs `admin_list_stale_exchange_disputes`, `admin_reassign_exchange_dispute`, and `admin_recover_stale_exchange_dispute` using deterministic `FOR UPDATE` / `FOR SHARE` row locking, conditional `UPDATE`, and SHA-256 idempotency.

5. **M6-C — `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql`**
   - **Depends On:** M2 (`get_moderator_dispute_detail`, `idx_messages_conv_created_asc`) and M1 (`_current_jwt_aal`, `is_moderator_or_admin`, `assigned_moderator_id`).
   - **Closures & Client Pairing:** Replaces `get_moderator_dispute_detail` with a bounded `LIMIT 201` CTE probe emitting `messages_truncated` (`BOOLEAN`), `messages_limit` (`200`), and `returned_message_count` (`0..200`) strictly after the `42501 DISPUTE_ACCESS_DENIED` gate. Pairs with Flutter M6-C capability cache invalidation (`ModerationCapabilityNotifier.invalidateOnAuthorizationFailure`, `AuthChangeEvent.mfaChallengeVerified`, `ModerationQueueNotifier` / `ModerationDetailNotifier` fail-closed payload clearing on revocation/`dispute_access_denied`).

6. **F-CLD-03 Option A — `20261218000000_stage_4_2_f_cld_03_option_a.sql`**
   - **Depends On:** Baseline schema (`messages`, `conversations`, `conversation_participants`, `match_allocations`, `user_blocks`, `is_active_platform_user`, `current_platform_user_id`). Independent of M1–M6-C objects.
   - **Closures:** Creates `private` schema (revoked from `PUBLIC, anon, authenticated`; `USAGE` to `postgres, service_role`), moves lookup to `private.is_blocked_pair(uuid, uuid)`, revokes direct `EXECUTE` on `public.is_blocked_pair(uuid, uuid)` from `PUBLIC, anon, authenticated` (retaining `service_role` and `postgres`-owned `SECURITY DEFINER` callers), adds `public.is_conversation_pair_unblocked(uuid)` (`authenticated, service_role`), and updates `messages_insert_active_non_blocked`.

### 3.2 Mandatory Single-Window Policy
**All six migrations MUST deploy sequentially (`M1 -> M2 -> M6-A -> M6-B -> M6-C -> F-CLD-03 Option A`) inside ONE uninterrupted controlled deployment window with `moderator_admin_accounts_count = 0`.**  
No intermediate boundary is approved:
- Stopping after **M1** or **M1+M2** leaves `H-01` (13 blanket moderator RLS policies) and `M-01` (unclaimed `open` resolution) exposed (`M1` and `M6-A` are strictly inseparable).
- Stopping before **M6-B** leaves stale-claim lockouts (`M-02`) open.
- Stopping before **M6-C** omits truncation metadata fields expected by the M6-C Flutter client contract.
- Stopping before **F-CLD-03** leaves the third-party `is_blocked_pair` PostgREST enumeration vector open.

---

## 4. Current Cloud State (Read-Only Preflight Snapshot — `2026-12-19`)

Verified via `env.cloud.local.json`, `supabase/.temp/project-ref`, `npx --offline supabase migration list --linked`, and `npx --offline supabase db query --linked --read-only`:

| Check | Live Observed Value | Drift vs Stage 4.5 |
| :--- | :--- | :---: |
| Linked Project Ref | `odfnltinkpjwsafvjbon` (`praasad1305's Project`) | None |
| Staging App Env Config | `APP_ENV=staging`, `SUPABASE_URL=https://odfnltinkpjwsafvjbon.supabase.co` | None |
| Cloud PostgreSQL Engine | `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`170012`) | None |
| Applied Cloud Migrations | `24` (`202611270001` through `20261210160000`) | None |
| Pending Migrations (`"remote": ""`) | `6` (`20261211120000`–`20261218000000`) | None |
| Unexpected Cloud-Only Migrations | `0` | None |
| `public` Tables / RLS Enabled | `25` / `25` | None |
| `platform_users` / `auth.users` / `disputes` | `4` / `6` / `0` | None |
| Cloud Moderator / Admin Count | **`0`** | None |

---

## 5. Step-by-Step Future Deployment Execution Procedure (Documentation Only — DO NOT EXECUTE NOW)

### Step 1 — Human Approval Checkpoint
- Obtain explicit written/operator approval authorizing `supabase db push` of the `6` migrations against `odfnltinkpjwsafvjbon`, while keeping `moderator_admin_accounts_count = 0` throughout the window.

### Step 2 — Final Read-Only Preflight
- Re-run `git status --short`, `(Get-FileHash "supabase\config.toml" -Algorithm SHA256).Hash`, `migration list --linked`, and the read-only Cloud state query (`24` applied, `6` pending, `0` unexpected Cloud-only migrations, `mod_admin_count = 0`, `25` public tables).
- **Stop if:** `project-ref` is not `odfnltinkpjwsafvjbon`, `applied_migrations <> 24`, `mod_admin_count <> 0`, or any migration hash changed.

### Step 3 — Final Backup Confirmation
- Confirm `C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_5_20261218_160752.dump` (`1,406,567` bytes, SHA-256 `3CB1D19C343887A2EB2BC893E08B3A42DC2D7AF19479DFF679E4E9AC9EA2CF57`, Stage 4.7 clean PG 17 restore verified).
- If any staging data writes occurred between Stage 4.5 and deployment start, create and verify a fresh timestamped `pg_dump -Fc` backup before pushing.

### Step 4 — Dry-Run & Atomic Migration Execution (`M1 -> M2 -> M6-A -> M6-B -> M6-C -> F-CLD-03`)
- Run `npx --offline supabase --workdir "C:\Projects\LocalExchange" db push --remote --skip-vault --dry-run`; verify exact `6`-file chronological plan (`20261211120000`, `20261211130000`, `20261216150000`, `20261216160000`, `20261216170000`, `20261218000000`).
- Execute `npx --offline supabase --workdir "C:\Projects\LocalExchange" db push --remote --skip-vault --yes` in one uninterrupted window (`mods = 0`).

### Step 5 & Step 6 — Per-Migration Expected Outputs, Success Criteria & Stop Conditions
| Order | Migration | Expected Output / Success Criteria | Immediate Stop Condition |
| :---: | :--- | :--- | :--- |
| **1** | `20261211120000` (M1) | `_current_jwt_aal`, `aal2` role checks, `audit_logs` `REVOKE MAINTAIN` + triggers, `disputes` claim columns + `claim_exchange_dispute`, scoped `messages`/`location_proposals`/`platform_users`, `resolve_exchange_dispute` applied; recorded in `schema_migrations`. | Any SQL error or partial DDL failure -> CLI aborts `db push`; **halt**, inspect failing error, keep `mods = 0`, follow §6 Decision Tree. |
| **2** | `20261211130000` (M2) | 4 queue/timeline indexes + `get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail` applied; recorded. | Any error (e.g., missing M1 column/function) -> CLI aborts; **halt**, do not provision moderators. |
| **3** | `20261216150000` (M6-A) | 3 assignment helpers, 13 tightened policies, rewritten `resolve_exchange_dispute` applied; recorded. | Failure leaves M1's residual 13 blanket policies exposed -> **immediate security stop**, resolve forward or restore per §6 before any moderator exists. |
| **4** | `20261216160000` (M6-B) | `dispute_assignment_history` (`RLS` + `REVOKE MAINTAIN` + triggers), `is_admin_non_self_for_dispute`, and 3 `admin_*` RPCs applied; recorded. | Any trigger/ACL/FK failure -> CLI aborts; **halt** and inspect. |
| **5** | `20261216170000` (M6-C) | `get_moderator_dispute_detail` updated with `LIMIT 201` probe + `messages_truncated`, `messages_limit`, `returned_message_count`; recorded. | Any signature/body error -> CLI aborts; **halt**. |
| **6** | `20261218000000` (`F-CLD-03`) | `private` schema, `private.is_blocked_pair`, revoked `public.is_blocked_pair`, `is_conversation_pair_unblocked`, updated `messages_insert_active_non_blocked` applied; recorded (`30` total). | Any privilege or policy error -> CLI aborts; **halt** (M1–M6-C remain coherent if `1..5` succeeded, resolve `6` forward-only). |

### Step 7 — Post-Migration Schema Verification (Read-Only SQL)
- Confirm `migration list --remote` shows `30` applied migrations (`202611270001`–`20261218000000`), `0` pending, `0` unexpected.
- Confirm `26` `public` tables (`25` core + `dispute_assignment_history`) and **`26/26` `relrowsecurity = true`**.
- Confirm `trg_audit_logs_immutable_row`, `trg_audit_logs_immutable_truncate`, `trg_dispute_assignment_history_immutable_row`, and `trg_dispute_assignment_history_immutable_truncate` exist.

### Step 8 — RLS & Privilege Verification (Read-Only SQL)
- Confirm `0` `MAINTAIN`, `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE` privileges for `PUBLIC`, `anon`, `authenticated` on `audit_logs` and `dispute_assignment_history`.
- Confirm zero blanket `OR is_moderator_or_admin()` policies remain across `pg_policies` (only `audit_logs_select_mod_or_admin`, which scopes moderators strictly to assigned non-self `disputes`).
- Confirm all `SECURITY DEFINER` helpers/RPCs have pinned `search_path` (`pg_catalog`, no `pg_temp`), `anon=false`, `PUBLIC=false`, and internal helpers (`_current_jwt_aal`, `prevent_*_mutation`) revoke `authenticated`.

### Step 9 — Moderator RPC Verification (Read-Only / Anon + Participant Probes)
- Verify `anon` REST requests (`/rest/v1/dispute_assignment_history`, `/rest/v1/rpc/get_my_moderation_capabilities`, `/rest/v1/rpc/get_moderator_dispute_queue`, `/rest/v1/rpc/get_moderator_dispute_detail`, `/rest/v1/rpc/admin_list_stale_exchange_disputes`) reject unauthenticated access (`401`/`403`/`404`).
- Verify an ordinary authenticated staging user receives `get_my_moderation_capabilities().reason = 'not_moderator'` and `403 FORBIDDEN_MODERATOR_ONLY` on queue/detail/claim/resolve/admin RPCs.

### Step 10 — `F-CLD-03` Authorization Verification
- Verify `private` schema grants (`{postgres,service_role}` only; `authenticated`/`anon`/`PUBLIC` = `false`).
- Verify `has_function_privilege('authenticated'|'anon'|'public', 'public.is_blocked_pair(uuid,uuid)', 'EXECUTE') = false`.
- Verify PostgREST `/rest/v1/rpc/is_blocked_pair` denies `anon` and `authenticated`, and `public.is_conversation_pair_unblocked(foreign_conv_id)` returns `false`.

### Step 11 — Flutter Regression Verification
- Re-verify local static & test baseline (`flutter analyze` = `0` issues; `flutter test --no-pub` = `170/170` passed) and smoke-test the staging Flutter build (`APP_ENV=staging`) against `odfnltinkpjwsafvjbon` for existing participant login/Home/Intents/Matching paths.

### Step 12 — Two-User Cloud Isolation Testing
- Using two real consented non-impersonated staging test accounts, verify cross-account PostgREST `SELECT` isolation on `platform_users`, `user_profiles`, `liquidity_intents`, `match_requests`, `match_allocations`, `disputes`, `user_reports`, `audit_logs`, and `dispute_assignment_history`, plus bilateral block enforcement across discovery, matching, chat `INSERT`, and unblock completion.

### Step 13 — `AAL1`/`AAL2` Moderator Security Testing (Authorized Post-Deploy Gate Only)
- Only if/when explicitly authorized per [moderator_provisioning_and_revocation_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/moderator_provisioning_and_revocation_runbook.md) and Cloud TOTP MFA is confirmed enabled in Supabase Auth Dashboard:
  1. Provision a dedicated non-participant moderator test identity, verify TOTP enrollment (`aal2`), and test `AAL1` denial (`42501 MFA_REQUIRED`) vs `AAL2` access (`get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `claim_exchange_dispute`, `get_moderator_dispute_detail` with truncation metadata, `resolve_exchange_dispute`).
  2. Verify unclaimed `open` `resolve_exchange_dispute` fails with `42501 DISPUTE_ACCESS_DENIED`, another moderator's claimed dispute fails with `42501 DISPUTE_ACCESS_DENIED`, and self-moderation is rejected.
  3. If testing M6-B admin reassignment/recovery, test non-admin rejection and `AAL2` admin `dispute_assignment_history` audit capture, then cleanly revoke temporary test role/sessions per Runbook §7–9.

### Step 14 — Final Cloud State Verification
- Confirm `migration list --remote` shows `30` applied / `0` pending, clean test-account disposition (`mods = 0` unless an authorized operational moderator is intentionally retained), `disputes = 0` clean staging data (if ephemeral test rows cleaned), and intact Git/backup records.

---

## 6. Rollback & Recovery Plan

### 6.1 Why Reversing SQL Migrations Is Unsafe (No Invented Down-Scripts)
- Supabase CLI (`supabase db push`) is strictly forward-only. **Do NOT author or run ad-hoc `DROP` / reverse SQL scripts**:
  - Reversing **M1** or **M6-A** restores pre-`aal2` `is_moderator_or_admin()` and re-opens `14` blanket moderator `SELECT` policies (`H-01` / `F-CLD-01`), creating an immediate privilege escalation hole if any moderator exists.
  - Reversing **M6-B** (`DROP TABLE dispute_assignment_history`) destroys immutable assignment audit evidence.
  - Removing `disputes.assigned_moderator_id` / `claimed_at` or M2/M6-C RPCs breaks deployed M3/M4/M6-C Flutter moderation code.

### 6.2 Forward-Fix Migration vs. Database Restore
- **Prefer Forward-Fix Migration (`YYYYMMDDHHMMSS_fix_*.sql`) When:**
  - Migration *N* fails mid-push and rolls back cleanly inside its single transaction (`1..N-1` committed, `mods = 0`), **OR**
  - All `6` migrations apply and a subtle logic/RLS/grant bug surfaces post-push without table/data corruption.
  - Author the minimal forward corrective SQL, verify it in an isolated PG 17.12 container, get approval, and push forward.
- **Consider Database Restore When:**
  - Severe functional regression across multiple committed migrations cannot be safely patched forward under live maintenance constraints, or unintended data corruption occurred.

### 6.3 PostgreSQL Database Recovery vs. Full Supabase Project Recovery
- **PostgreSQL `.dump` Backup Scope (`C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_5_20261218_160752.dump`):** Restores PostgreSQL schemas/tables/data (`public`, `auth` DB tables, `storage` metadata, `cron.job`, `supabase_migrations`, `realtime` DB tables). Note: Do **not** run destructive raw `pg_restore --clean` blindly over managed Cloud system schemas (`extensions`, `pg_cron`, `realtime` role objects); use selective `public` schema/data restoration or a clean scratch target database.
- **Full Supabase Project Recovery (Platform Scope):** Requires **Supabase Dashboard PITR / Managed Backups** (or Supabase Support), because `.dump` files **exclude** Storage bucket binary objects, Edge Functions & secrets, Auth SMS/Twilio/OAuth provider credentials, Realtime cluster runtime configuration, and Dashboard project settings.

### 6.4 Partial Migration Failure Decision Tree *(Human Decision Mandatory Before Any Restore or Destructive Action)*
```text
[supabase db push fails at Migration N (1 <= N <= 6)]
  |
  +--> Verify mods == 0 on Cloud (keep all moderator provisioning LOCKED)
  |
  +--> Inspect exact PostgreSQL SQLSTATE + failing statement
         |
         +--> Did N fail BEFORE commit? (Yes: each of the 6 files runs in 1 transaction)
                |
                +--> N == 1 (M1 failed & rolled back): Cloud remains cleanly at 24 migrations.
                |      Fix blocker off-Cloud -> verify on PG 17.12 -> Human approval -> retry push.
                |
                +--> N >= 2 (1..N-1 committed; N rolled back):
                       |
                       +--> If N == 3 (M6-A failed after M1 committed):
                       |      URGENT SECURITY HOLD (M1 alone leaves 13 blanket policies open).
                       |      Keep mods = 0 -> Human Decision:
                       |        [Option 1] Author forward fix for M6-A..F-CLD-03, verify PG 17.12, push forward
                       |        [Option 2] Pause traffic -> Human-approved PITR / Managed Backup restore to pre-push snapshot
                       |
                       +--> If N in {2, 4, 5, 6}:
                              Keep mods = 0 -> Human Decision:
                                [Option 1 (Preferred)] Author forward fix / resolve environmental blocker -> push N..6
                                [Option 2] Human-approved PITR / Managed Backup restore if forward fix is infeasible
```

---

## 7. End-to-End Test Matrix & Evidence Classification

### 7.1 Previously Passed Local / Isolated Evidence (Already Executed)
| Verification Suite / Evidence | Scope Covered | Environment | Observed Result |
| :--- | :--- | :--- | :--- |
| **Stage 4.2 / 4.3 SQL Suite (`20/20`)** | Full 29–30 migration schema + `M1`–`M6-C` + `F-CLD-03` (`verify_stage2_schema.sql`, `verify_stage4_35`..`phase7`, `m1`..`m6_c`, `f_cld_03_blocked_pair`) | Isolated PG `17.12` + GoTrue `v2.199.0` | **`20/20` PASS (`PASSED=20 FAILED=0`)** + **`6/6` F-CLD-03 PASS** |
| **M6-B Concurrency (`verify_stage4_45_m6_b_concurrency.ps1`)** | Concurrent admin reassign (same/different target) & stale recovery serialization | Isolated PG `17.12` | **`3/3` Races PASS (`CONC_EXIT=0`)** |
| **M6-C & M6-D GoTrue HTTP + TOTP AAL2 Integration** | `AAL1` denial, TOTP factor enroll/challenge/verify, genuine `aal2` JWT minting, queue/detail/RLS scoping, logout `AAL1` downgrade (`verify_stage4_45_m6_c_gotrue_aal2_integration.ps1`, `verify_stage4_45_m6_d_gotrue_aal2.ps1`) | Isolated PG `17.12` + GoTrue `v2.199.0` + PostgREST `v16.6` (and local PG `15.20` stack) | **`M6C_EXIT=0`, `M6D_EXIT=0`** |
| **Stage 4.7 Cloud Backup Clean Restore Regression** | Clean PG 17 restore of `localexchange_cloud_pre_stage4_5_20261218_160752.dump` (`PG_RESTORE_EXIT=0`, `0` errors) + 15 baseline suites | Isolated PG `17.12` (`stage47_restore_db`) | **`13/15` PASS** (`2` expected pre-M1 snapshot failures: `verify_stage4_39_batch2_disputes.sql`, `verify_stage4_42_idempotency_retention.sql`; `6` M1..F-CLD-03 suites not applicable pre-push) |
| **Flutter Static Analysis & Full Test Suite (Re-Verified in Stage 4.8)** | All unit, provider, router, security, HTTP idempotency, M3 dashboard, M4 claim/resolve, M6-C cache/truncation, and M6-D MFA navigation tests (`test/features/moderation/*.dart`, `test/security/*.dart`, etc.) | Local Flutter `3.44.8` (`NO_PROXY=127.0.0.1,localhost`) | **`flutter analyze`: `0` issues (`ANALYZE_EXIT=0`)**; **`flutter test`: `170/170` passed (`FLUTTER_TEST_EXIT=0`)** |

### 7.2 Post-Deployment Live Cloud Tests Still Required (After Authorized Push)
| Migration(s) | Required Live Cloud Check | Prerequisite | Current Status |
| :--- | :--- | :--- | :---: |
| **M1–F-CLD-03** | Read-only catalog, trigger (`audit_logs`, `dispute_assignment_history`), PG17 `REVOKE MAINTAIN`, policy scan (`0` blanket mod policies), and `anon` PostgREST denial probes | Authorized `supabase db push` completed | **PENDING DEPLOYMENT** |
| **M1, M6-A, F-CLD-03** | Live two-user authenticated Cloud cross-account RLS isolation (`platform_users`, `user_profiles`, `liquidity_intents`, `match_*`, `disputes`, `audit_logs`, `dispute_assignment_history`) + bilateral block discovery/match/chat `INSERT`/unblock workflow | Two consented non-impersonated Cloud participant JWT sessions | **PENDING POST-DEPLOY** |
| **F-CLD-03** | Authenticated `/rest/v1/rpc/is_blocked_pair` third-party & unsolicited `(caller, target)` denial (`42501`), and `is_conversation_pair_unblocked(foreign_id) = false` | Post-deploy authenticated staging session | **PENDING POST-DEPLOY** |
| **M1, M2, M6-A, M6-B, M6-C** | Live Cloud `AAL1` denial (`MFA_REQUIRED`) vs TOTP `AAL2` capabilities, assignment-scoped queue & detail (including `messages_truncated`, `messages_limit`, `returned_message_count` without leaking on `DISPUTE_ACCESS_DENIED`), unclaimed `'open'` `resolve_exchange_dispute` rejection, cross-moderator rejection, self-exclusion, and admin reassignment/recovery | Explicit owner approval + Cloud Auth TOTP MFA check + Runbook provisioning | **PENDING AUTHORIZATION & POST-DEPLOY** |
| **Flutter Staging App** | Staging APK (`APP_ENV=staging`) end-to-end participant smoke test + moderator M6-C/M6-D navigation check against live `odfnltinkpjwsafvjbon` | Post-deploy Cloud migration parity (`30/30`) | **PENDING POST-DEPLOY** |

---

## 8. Final Readiness Verdict

**Verdict: `READY WITH CONDITIONS`**

All local technical verification, SHA-256 integrity, Cloud baseline parity (`24` applied, `6` pending, `0` moderators), backup capture, clean full PG 17 database restore (`Stage 4.7`), and Flutter regression (`170/170`, `0` analyzer issues) gates are satisfied. Deployment approval is conditioned on:
1. Executing all `6` migrations (`M1 -> M2 -> M6-A -> M6-B -> M6-C -> F-CLD-03 Option A`) sequentially inside **one uninterrupted maintenance window** with `moderator_admin_accounts_count = 0` throughout.
2. Confirming no unbacked-up Cloud staging writes occurred since `2026-12-18 16:08 UTC` (or capturing a fresh timestamped `pg_dump -Fc` backup at window start).
3. Completing mandatory post-deployment read-only catalog/RLS checks, live two-user Cloud isolation checks, `F-CLD-03` probe denial checks, and (only when explicitly authorized) Runbook-governed TOTP `AAL2` moderator acceptance checks, while tracking `F-CLD-04` (leaked-password protection) separately in Cloud Auth Dashboard settings.

**Stopped after Stage 4.8 planning. Awaiting explicit human authorization before executing any Cloud migration.**
