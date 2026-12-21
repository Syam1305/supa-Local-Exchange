# LocalExchange — Stage 4.6: PostgreSQL 17 Full Backup Restore & Recovery Validation Report

**Stage:** 4.6 (PostgreSQL 17 Full Backup Restore & Recovery Validation)  
**Workspace:** `C:\Projects\LocalExchange`  
**Source Cloud Project Ref:** `odfnltinkpjwsafvjbon` (Untouched; restore target strictly local isolated PG 17.12)  
**Date:** 2026-12-18  
**Final Verdict:** **PASS WITH CONDITIONS**

---

## 1. Executive Summary

The latest verified Supabase Cloud backup (`C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_5_20261218_160752.dump`) was actually restored via `pg_restore` into an isolated, disposable **PostgreSQL 17.12** container (`stage46_pg17_restore`) inside dedicated database `stage46_restore_db` with zero Cloud network contact and without using `--no-owner` or `--no-acl`.

All **25/25** LocalExchange `public` tables, RLS policies (`33`), `SECURITY DEFINER` functions (`37/37`, `0` unsafe `search_path`), constraints (`55` CHECK, `55` FK, `25` PK, `13` UNIQUE), `PostGIS 3.3.7` spatial types/GIST index, `BIGINT` `_paise` monetary columns, `24` `supabase_migrations.schema_migrations` records, `cron.job` (`2` jobs), `auth.users` / `auth.identities` metadata (`6`/`6`), and domain row counts restored intact (`7s` restore duration). The verdict is **PASS WITH CONDITIONS** because raw `pg_restore` exited with code `1` due to `27` platform-managed `role "supabase_realtime_admin" does not exist` errors inside `realtime.*` schema (zero `public`/`auth`/`storage`/`cron`/`supabase_migrations` errors), two baseline SQL tests assert pending M1 moderator/claim behavior not yet present in the 24-migration snapshot, and `pg_dump -Fc` covers PostgreSQL database state only (not Storage binaries, Edge Functions, or Supabase Dashboard secrets).

---

## 2. Backup Identity & Checksum Verification

| Property | Observed Value |
| :--- | :--- |
| **Backup File** | `C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_5_20261218_160752.dump` |
| **Exists / Preserved Untouched** | `True` (mounted `:ro`; hash re-verified post-cleanup) |
| **Byte Size** | `1,406,567` bytes |
| **SHA-256 Checksum** | `3CB1D19C343887A2EB2BC893E08B3A42DC2D7AF19479DFF679E4E9AC9EA2CF57` |
| **`pg_restore --list`** | Exit code `0` (`1,714` TOC entries; header summary `1,721`; PG `17.12` `CUSTOM 1.16-0`, `gzip`) |
| **Archive Schemas in TOC** | `auth`, `extensions`, `graphql`, `graphql_public`, `pgbouncer`, `realtime`, `storage`, `supabase_migrations`, `vault`, plus `public` & `cron` |
| **Archive Extensions in TOC** | `pg_cron`, `pg_stat_statements`, `pgcrypto`, `postgis`, `supabase_vault`, `uuid-ossp` |

---

## 3. Isolated Environment Configuration

- **Container Image:** `public.ecr.aws/supabase/postgres:17.12.0.002`
- **PostgreSQL Server Version:** `PostgreSQL 17.12 on x86_64-pc-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`server_version_num = 170012`)
- **Container Name / ID:** `stage46_pg17_restore` (`372b570d9b21`)
- **Dedicated Volume / Network:** `stage46_pg17_data` / `stage46_net`
- **Target Database:** `stage46_restore_db` (fresh `CREATE DATABASE stage46_restore_db;` with `-c cron.database_name=stage46_restore_db`, zero port bindings `-p` exposed, random ephemeral password cleared immediately after boot check)
- **Existing Services Impact:** None — `supabase_db_local_exchange` (PG 15.20) and Supabase Cloud (`odfnltinkpjwsafvjbon`) remained completely isolated and untouched.

---

## 4. Full Restore Command & Result

- **Command Executed:**
  ```text
  docker exec stage46_pg17_restore pg_restore -U supabase_admin -d stage46_restore_db -v /backups/localexchange_cloud_pre_stage4_5_20261218_160752.dump
  ```
  *(No `--no-owner`, no `--no-acl`, no `--exit-on-error`)*
- **Start Timestamp (UTC):** `2026-12-18 16:16:30 UTC`
- **End Timestamp (UTC):** `2026-12-18 16:16:37 UTC`
- **Exit Status:** `PG_RESTORE_EXIT=1` (`2,056` verbose log lines; `pg_restore: warning: errors ignored on restore: 27`)
- **Exact Classification of All `27` Errors:** **27/27** were `ERROR: role "supabase_realtime_admin" does not exist` on `realtime.*` types (`5`), functions (`19`), tables (`2`: `realtime.messages`, `realtime.subscription`), and `GRANT USAGE ON SCHEMA realtime TO postgres WITH GRANT OPTION` (`1`). Zero errors occurred across `public`, `auth`, `storage`, `cron`, `extensions`, `vault`, `graphql`, or `supabase_migrations`.

---

## 5. Object Inventory & Validation Results (`stage46_restore_db`)

- **Non-System Schemas (`10`):** `auth`, `cron`, `extensions`, `graphql`, `graphql_public`, `public`, `realtime`, `storage`, `supabase_migrations`, `vault` (`pgbouncer` role exists, schema omitted as expected).
- **Installed Extensions (`7`):** `pg_cron 1.6.4`, `pg_stat_statements 1.11`, `pgcrypto 1.3`, `plpgsql 1.0`, `postgis 3.3.7`, `supabase_vault 0.3.2`, `uuid-ossp 1.1`.
- **`public` Schema Counts:**
  - Tables: `25` (`25/25` owned by `postgres`)
  - Views / Materialized Views / Sequences: `0` / `0` / `0` (UUID PKs used)
  - Indexes: `70`
  - Non-internal Triggers: `13`
  - Functions / Procedures: `39`
  - Constraints: `55` CHECK (`c`), `55` FOREIGN KEY (`f`), `25` PRIMARY KEY (`p`), `13` UNIQUE (`u`)
  - RLS Policies: `33`
- **Scheduled Jobs (`cron.job`):** `2` active jobs restored (`1`: `lex_expire_stale_lifecycle_records` `* * * * *`; `2`: `lex_cleanup_expired_idempotency_keys` `0 * * * *`).

---

## 6. LocalExchange Domain Integrity Results (Zero Private PII Disclosed)

All 25 Cloud baseline tables exist intact in `public`:
`appeals`, `audit_logs`, `call_participants`, `call_sessions`, `conversation_participants`, `conversations`, `device_tokens`, `disputes`, `exchange_sessions` *(session entity)*, `idempotency_keys`, `intent_status_history`, `liquidity_intents`, `location_proposals`, `match_allocations`, `match_events` *(event log entity)*, `match_requests`, `messages`, `notification_events`, `platform_users`, `reputation_events`, `temporary_location_shares`, `user_blocks`, `user_profiles`, `user_reports` *(report entity)*, `verification_records`.

*(Note: `dispute_assignment_history` is `NOT PRESENT` (`false`) because pending migration M6-B has not yet been deployed to Cloud — matching the backup snapshot.)*

- **Anonymized Aggregate Row Counts Verified:**
  - `platform_users = 4` (`mods = 0`)
  - `user_profiles = 4`
  - `liquidity_intents = 2`
  - `match_requests = 1`, `match_allocations = 1`, `exchange_sessions = 1`
  - `disputes = 0`, `user_reports = 0`, `audit_logs = 21`, `reputation_events = 2`
  - `auth.users = 6`, `auth.identities = 6`, `auth.mfa_factors = 0`, `storage.buckets = 0`, `storage.objects = 0`

---

## 7. Security & RLS Verification Results

- **RLS Coverage:** `25/25` `public` tables have `relrowsecurity = true` (`33` policies present).
- **`SECURITY DEFINER` Hardening:** `37` `SECURITY DEFINER` functions in `public`, **`0`** with missing or unsafe `search_path` (all pin `pg_catalog`, zero `pg_temp`).
- **Grants & PG 17 `MAINTAIN` Privileges:** **`0`** `anon` or `PUBLIC` table privileges on `public`; **`0`** `public` tables grant `MAINTAIN` to `authenticated`, `anon`, or `public`.
- **Snapshot Security Baseline Alignment (Confirming Pre-M1..F-CLD-03 Cloud State):**
  - `audit_logs` triggers = `0` (immutability triggers arrive with pending M1).
  - `disputes.assigned_moderator_id` column = `false` (arrives with pending M1).
  - `public.resolve_exchange_dispute` references `assigned_moderator_id` = `false` (arrives with pending M1 + M6-A).
  - `is_moderator_or_admin()` definition matches pre-M1 `aal`-unrestricted Cloud definition (`md5: 85fe3830dc7837cde500dc4ee93da37d`).

---

## 8. PostGIS & Financial Data Checks

- **PostGIS:** `POSTGIS="3.3.7 a0c7967" [EXTENSION] PGSQL="170" GEOS="3.14.1-CAPI-1.20.5" PROJ="9.7.1"` active in schema `extensions`.
- **SRID 4326 Geography Columns (`3`):** `liquidity_intents.approx_location`, `location_proposals.exact_point`, `temporary_location_shares.current_point` (all `geography(Point,4326)`).
- **Spatial GIST Index:** `idx_liquidity_intents_approx_location_gist` (`USING gist (approx_location)`).
- **Financial Monetary Columns (`9` `*_paise` Columns):** All `9/9` retain `bigint` integer-paise representation (`intent_status_history.snapshot_{completed,requested,reserved}_paise`, `liquidity_intents.{completed,remaining,requested,reserved}_amount_paise`, `match_allocations.allocated_amount_paise`, `match_requests.proposed_amount_paise`). Zero numeric conversion or truncation observed.

---

## 9. Migration History Comparison (`supabase_migrations.schema_migrations`)

- **Restored Migration Count:** **`24`** (`min = 202611270001`, `max = 20261210160000`).
- **Exact Restored Sequence:** `202611270001`, `202611270002`, `202611270003`, `202611270004`, `202611270005`, `202611300001`, `202611300002`, `202611300003`, `202612020001`, `202612020002`, `202612020003`, `202612020004`, `202612020005`, `20261205072725`, `20261206033449`, `20261206082200`, `20261206102611`, `20261207100825`, `20261207100919`, `20261209064322`, `20261209154000`, `20261209162000`, `20261210150000`, `20261210160000`.
- **Comparison with Stage 4.5 Cloud Inventory:** **100% Exact Match (`24` applied; all `6` pending migrations `20261211120000`–`20261218000000` absent)**.

---

## 10. Regression Test Results on Restored Database (`stage46_restore_db`)

Executed the `15` pre-M1 SQL regression suites directly against `stage46_restore_db` without modifying any test assertions (`PASSED=13`, `FAILED=2`):

| Test Suite | Result | Observed Output / Honest Explanation |
| :--- | :---: | :--- |
| `verify_stage2_schema.sql` | **PASS (`0`)** | `25/25 required tables present (total public=25), RLS=25/25, PK+CHECK=OK, PostGIS/SRID4326=OK, BIGINT=OK, search_path=OK, anon_privs=0` |
| `verify_stage4_35_hardening.sql` | **PASS (`0`)** | `MAINTAIN`, `user_reports`, `notification_events`, and lifecycle expiry invariants passed on PG 17 |
| `verify_stage4_39_batch1.sql` | **PASS (`0`)** | Report abuse/rate limits, allocation idempotency, `pg_cron` assertions passed |
| `verify_stage4_39_batch2_disputes.sql` | **FAIL (`3`)** | Line 699: `ERROR: F-08 failed: aal1 moderator resolved dispute` — **expected on the 24-migration Cloud snapshot** because local M1 updated this test to enforce AAL2, whereas Cloud baseline still has pre-M1 `is_moderator_or_admin()` (`F-CLD-01`) |
| `verify_stage4_40_intent_idempotency.sql` | **PASS (`0`)** | Intent update/pause/cancel idempotency passed |
| `verify_stage4_42_idempotency_retention.sql` | **FAIL (`3`)** | Line 608: `ERROR: function public.claim_exchange_dispute(uuid, uuid) does not exist` — **expected on the 24-migration Cloud snapshot** because M1 introduces `claim_exchange_dispute` |
| `verify_stage4_notification_permissions.sql` | **PASS (`0`)** | Notification permissions passed |
| `verify_stage4_overdue_intent_fix.sql` | **PASS (`0`)** | Overdue intent validation passed |
| `verify_stage4_phase1_identity.sql` | **PASS (`0`)** | Identity provisioning & profiles passed |
| `verify_stage4_phase2_intents.sql` | **PASS (`0`)** | Liquidity intents CRUD passed |
| `verify_stage4_phase3_discovery.sql` | **PASS (`0`)** | Discovery, PostGIS radius, blocking passed |
| `verify_stage4_phase4_matching.sql` | **PASS (`0`)** | Match requests & allocations passed |
| `verify_stage4_phase5_lifecycle.sql` | **PASS (`0`)** | Lifecycle expiry & cancellation passed |
| `verify_stage4_phase6_final.sql` | **PASS (`0`)** | Reputation & security protections passed |
| `verify_stage4_phase7_exchange_session.sql` | **PASS (`0`)** | Venue proposals, exchange sessions, completion passed |

- **Pending-Migration Test Suites (`6` files — Not Executed Against 24-Migration Snapshot):** `verify_stage4_45_m1_moderator_hardening.sql`, `verify_stage4_45_m2_moderator_rpcs.sql`, `verify_stage4_45_m6_a_authorization_remediation.sql`, `verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql`, `verify_stage4_45_m6_c_detail_truncation_metadata.sql`, and `verify_stage4_3_f_cld_03_blocked_pair.sql` test M1–`F-CLD-03 Option A` objects not present in this 24-migration snapshot (already passed `21/21` on the full 30-migration PG 17.12 build in Stage 4.3).

---

## 11. Restore Warnings & Recovery Scope Limitations

1. **Managed Role Ownership Difference (`supabase_realtime_admin`):** Standalone `public.ecr.aws/supabase/postgres:17.12.0.002` omits Cloud's `supabase_realtime_admin` role, producing `27` ownership/grant errors strictly on `realtime.*` internal objects (`PG_RESTORE_EXIT=1`) without impacting `public`, `auth`, `storage`, `cron`, `extensions`, `vault`, or `supabase_migrations`.
2. **PostgreSQL Database Scope Only (Does Not Equal Full Project Recovery):**
   - **Included in `.dump`:** All PostgreSQL tables/schemas/data (`public`, `auth.users`, `auth.identities`, `auth.mfa_factors`, `storage` metadata tables, `cron.job`, `supabase_migrations`).
   - **NOT Included in PostgreSQL `.dump`:** Storage bucket binary files (S3/object store), Edge Functions code/secrets, GoTrue external SMS/Twilio/OAuth provider credentials, Realtime cluster runtime configuration, and Supabase Dashboard project settings. Complete Supabase platform recovery therefore requires Supabase Dashboard PITR / Managed Backups alongside Edge Function/Dashboard configuration backups.

---

## 12. Cleanup & Git Integrity Verification

- **Stage 4.6 Cleanup:** Removed `stage46_pg17_restore` (`RM_CONTAINER_EXIT=0`), `stage46_pg17_data` (`RM_VOLUME_EXIT=0`), and `stage46_net` (`RM_NET_EXIT=0`); verified zero `stage46*` resources remain, existing local `supabase_db_local_exchange` PG 15 stack intact, zero temporary credentials remaining, and backup `localexchange_cloud_pre_stage4_5_20261218_160752.dump` untouched (`1,406,567` bytes, `SHA-256: 3CB1D19C343887A2EB2BC893E08B3A42DC2D7AF19479DFF679E4E9AC9EA2CF57`).
- **Cloud Preservation Confirmation:** Zero `supabase db push` runs, zero SQL writes or migrations applied to Cloud (`odfnltinkpjwsafvjbon`), zero Auth/RLS/role/user/Twilio modifications; all `6` pending migrations remain undeployed.
- **Git Integrity:** Verified before and after Stage 4.6 (`git --no-pager diff --check` exit `0`, zero commits/resets/pushes; added only Stage 4.6 report deliverables under `docs/stage4/`).

---

## 13. Final Verdict

**PASS WITH CONDITIONS**

PostgreSQL database restore integrity of `localexchange_cloud_pre_stage4_5_20261218_160752.dump` into isolated PostgreSQL `17.12` is **verified** for LocalExchange's full `public`, `auth`, `cron`, `extensions` (`PostGIS 3.3.7`), and `supabase_migrations` schema and data, subject to the documented `supabase_realtime_admin` role-ownership warning, database-only recovery scope, and pre-M1 24-migration test expectations. **Stopped after Stage 4.6; awaiting explicit human approval before any Cloud operation.**
