# LocalExchange — Stage 4.43: Staging Deployment Preparation Report

**Date:** 2026-12-11  
**Stage:** Stage 4.43 (Audit & Preparation Only — No Deployment)  
**Workspace:** `C:\Projects\LocalExchange`  
**Git Branch / HEAD:** `main` @ `4874f3c4e004257d938a66eba182c94e96ad567a`  
**Overall Pre-Deployment Gate:** **NO-GO** *(Local migration chain passes technical verification, but Cloud pre-deployment backup, live Cloud migration-history verification, and Supabase CLI tooling readiness are currently `FAIL` / `NOT VERIFIED` and must be completed before Stage 4.44 execution.)*

---

## 1. Executive Summary

Stage 4.43 audited the complete 24-file migration chain, local backup artifacts under `C:\LocalExchangeBackups\`, PostgreSQL 17.12 compatibility, post-deployment verification queries, two-user Cloud end-to-end test readiness, and rollback/recovery procedures in preparation for controlled Cloud staging deployment of the four pending local migrations:

1. `20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql` (Stage 4.39 Batch 1 — F-01, F-06, F-07, F-09)
2. `20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql` (Stage 4.39 Batch 2 — F-08)
3. `20261210150000_stage_4_40_intent_lifecycle_idempotency.sql` (Stage 4.40 — intent lifecycle idempotency)
4. `20261210160000_stage_4_42_idempotency_retention_and_sha256.sql` (Stage 4.42 — 24h idempotency retention, SHA-256 fingerprinting, bounded cleanup, hourly `pg_cron` schedule)

Key audit findings:
- **Migration Chain Integrity (`PASS` locally):** All 24 migration files have strictly monotonic, unique version prefixes (`202611270001` through `20261210160000`). Function overload transitions in `20261210150000` explicitly `REVOKE` and `DROP FUNCTION IF EXISTS` old signatures before creating new `p_idempotency_key` signatures, and `20261210160000` leaves every RPC at 1 overload (`overloads = 1`) with pinned `search_path` and `{authenticated, service_role}` grants only.
- **Cloud Backup Readiness (`FAIL` for immediate deploy):** No current post-Stage-4.35 Cloud database dump exists locally. The newest valid dump (`C:\LocalExchangeBackups\localexchange_pre_stage4_35_20261209_115802.dump`, `1,038,408` bytes, created `2026-12-09 06:28:17 UTC`) predates Stage 4.35 (`20261209064322`) and all four pending migrations, and one earlier file (`localexchange_cloud_pre_stage4_20261207_153331.dump`) is `0` bytes. A fresh PG 17 backup verified with PG 17 `pg_restore --list` is mandatory before Stage 4.44.
- **Tooling & Cloud State Gaps (`FAIL` / `NOT VERIFIED`):** `supabase` CLI is not currently present in Windows `PATH` or WSL, and Cloud's live `supabase_migrations.schema_migrations` state was not queried during this offline/non-mutating audit. Local container `pg_restore` (v15.20) cannot read Cloud custom dumps (`1.16` format from PG `17.12`); however, the cached `postgres:17-alpine` Docker image is available locally and succeeded on `pg_restore --list` (`1,706` TOC entries, exit `0`).
- **PostgreSQL 17 Privilege Check (`NOT VERIFIED` until Cloud check):** Stage 4.35 revoked PG 17 `MAINTAIN` privileges across 14 of the 25 `public` tables; the remaining 11 tables (such as `disputes`, `user_reports`, `idempotency_keys`, `messages`, `location_proposals`) should be audited on Cloud PG 17 post-deploy using the query in Section 5.

---

## 2. Migration Chain Audit

### 2.1 Complete Local Migration Inventory (24 Migrations)

| # | Version | Migration File | Status vs. Cloud | Key Scope / Dependencies |
|---|---|---|---|---|
| 1 | `202611270001` | `202611270001_extensions_and_helpers.sql` | Expected applied | Extensions & helper setup (PostGIS references) |
| 2 | `202611270002` | `202611270002_identity_and_liquidity_tables.sql` | Expected applied | Core identity & liquidity tables |
| 3 | `202611270003` | `202611270003_matching_and_coordination_tables.sql` | Expected applied | Matching & coordination tables (`ALTER TABLE`) |
| 4 | `202611270004` | `202611270004_communication_trust_and_ops_tables.sql` | Expected applied | Chat, reports, disputes, notifications, `idempotency_keys`, audit |
| 5 | `202611270005` | `202611270005_security_helpers_and_rls.sql` | Expected applied | RLS enablement across 25 tables & `is_moderator_or_admin()` |
| 6 | `202611300001` | `202611300001_identity_provisioning_and_profile_rpcs.sql` | Expected applied | `provision_user()`, profile RPCs |
| 7 | `202611300002` | `202611300002_revoke_authenticated_identity_writes.sql` | Expected applied | Revokes direct authenticated identity table writes |
| 8 | `202611300003` | `202611300003_liquidity_intent_rpcs.sql` | Expected applied | Initial intent CRUD RPCs |
| 9 | `202612020001` | `202612020001_intent_discovery_rpc.sql` | Expected applied | PostGIS nearby discovery RPC |
| 10 | `202612020002` | `202612020002_match_requests_and_allocations.sql` | Expected applied | Match request & atomic allocation RPCs |
| 11 | `202612020003` | `202612020003_lifecycle_expiry_and_cancel_allocation.sql` | Expected applied | Lifecycle expiry, `cancel_allocation`, initial `pg_cron` setup |
| 12 | `202612020004` | `202612020004_phase6_security_and_reputation_fixes.sql` | Expected applied | Reputation & Phase 6 security fixes |
| 13 | `202612020005` | `202612020005_discovery_coarse_zone_coords.sql` | Expected applied | Coarse zone coordinate snapping in discovery |
| 14 | `20261205072725` | `20261205072725_fix_overdue_liquidity_intent_validation.sql` | Expected applied | Overdue intent validation fix |
| 15 | `20261206033449` | `20261206033449_exchange_session_lifecycle_rpcs.sql` | Expected applied | Exchange coordination, venue proposals, completion confirmation |
| 16 | `20261206082200` | `20261206082200_fix_location_proposal_ordering.sql` | Expected applied | Location proposal ordering fix |
| 17 | `20261206102611` | `20261206102611_harden_notification_events_update_grant.sql` | Expected applied | Restrict notification `UPDATE` to `read_at` |
| 18 | `20261207100825` | `20261207100825_enable_postgis_extensions_schema.sql` | Expected applied | `CREATE EXTENSION IF NOT EXISTS postgis WITH SCHEMA extensions;` |
| 19 | `20261207100919` | `20261207100919_enable_pg_cron.sql` | Expected applied | `CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA pg_catalog;` + grants |
| 20 | `20261209064322` | `20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql` | Expected applied on Cloud (`NOT VERIFIED` live) | `submit_user_report`, `REVOKE MAINTAIN` (14 tables on PG17+), partial-allocation expiry |
| **21** | **`20261209154000`** | **`20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql`** | **PENDING** | Report evidence/rate-limit hardening, `user_blocks` active-user RLS, `uq_user_reports_open_interaction`, F-07 intent status fix, F-09 `match_allocations(match_request_id, idempotency_key)` unique index, F-06 idempotent `lex_expire_stale_lifecycle_records` schedule |
| **22** | **`20261209162000`** | **`20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql`** | **PENDING** | `_build_my_match_request_payload` dispute projection, `open_exchange_dispute`, `resolve_exchange_dispute` |
| **23** | **`20261210150000`** | **`20261210150000_stage_4_40_intent_lifecycle_idempotency.sql`** | **PENDING** | Safely revokes/drops old 10/2/2-arg intent lifecycle RPCs and recreates 11/3/3-arg signatures with `p_idempotency_key` |
| **24** | **`20261210160000`** | **`20261210160000_stage_4_42_idempotency_retention_and_sha256.sql`** | **PENDING** | Adds `_idempotency_request_hash`/`_idempotency_prepare`/`_idempotency_store`, updates all 12 RPCs to SHA-256 + 24h expiry check + legacy MD5 transition support, adds `cleanup_expired_idempotency_keys`, schedules hourly `lex_cleanup_expired_idempotency_keys` |

### 2.2 Detailed Verification of the 4 Pending Migrations

1. **Ordering & Version Uniqueness (`PASS`):**
   - `24` files, `24` unique timestamps, strictly increasing (`20261209154000 < 20261209162000 < 20261210150000 < 20261210160000`).
2. **Recorded History Comparison (`NOT VERIFIED` live against Cloud; `PASS` against `20261209` pre-4.35 dump):**
   - `pg_restore` extraction of `supabase_migrations.schema_migrations` from `localexchange_pre_stage4_35_20261209_115802.dump` confirmed **19** recorded versions (`202611270001` through `20261207100919`) prior to Stage 4.35 (`20261209064322`).
   - Cloud is expected to currently hold **20** applied migrations (`+ 20261209064322`), leaving migrations **21–24** pending. Live `schema_migrations` on Cloud must be checked at the start of Stage 4.44 before pushing.
3. **Dependencies (`PASS` with pre-check condition):**
   - `20261209154000` depends on `public.is_active_platform_user()` (`202611270005`), `public.user_reports`, `public.user_blocks`, `public.match_allocations`, `public.liquidity_intents`, and optional `pg_cron` (`20261207100919`).
   - `20261209162000` depends on `public.is_moderator_or_admin()` (`202611270005`), `public.disputes`, `public.match_allocations`, `public.exchange_sessions`, `public.conversations`, `public.location_share_tokens`, `public.reputation_events`, and `public.idempotency_keys`.
   - `20261210150000` depends on `20261209154000` (must preserve Batch 1 F-07 `completed` status fix while adding `p_idempotency_key` parameters) and drops the exact prior signatures cleanly.
   - `20261210160000` depends on `20261209162000` (includes `open_exchange_dispute` & `resolve_exchange_dispute`) and `20261210150000` (11/3/3-arg intent RPC signatures). No overload duplication exists.
4. **Destructive Operations & Locking Assessment:**
   - **No `DROP TABLE`, `DROP COLUMN`, `TRUNCATE`, or bulk data-wiping statements** exist in any of the 4 pending migrations.
   - `20261209154000` runs `CREATE UNIQUE INDEX IF NOT EXISTS uq_user_reports_open_interaction` on `public.user_reports` and `DROP CONSTRAINT` + `CREATE UNIQUE INDEX IF NOT EXISTS uq_match_allocations_request_idempotency` on `public.match_allocations`:
     - **`match_allocations` duplicate risk:** Low/None (`(match_request_id, idempotency_key)` is strictly less restrictive than the dropped global single-column `UNIQUE(idempotency_key)` constraint).
     - **`user_reports` duplicate risk (Actionable):** If Cloud test data already contains duplicate open reports (`status IN ('submitted', 'under_review')`) sharing `(reporter_user_id, reported_user_id, COALESCE(allocation_id, 0000...), COALESCE(conversation_id, 0000...))`, creating `uq_user_reports_open_interaction` will raise `23505` and roll back `20261209154000` cleanly. Pre-flight check query #2 in Section 5 detects this before deploy.
   - `20261209154000` contains a backfill `DO` block fixing any existing overdue/exhausted `liquidity_intents` with `reserved_amount_paise = 0 AND completed_amount_paise >= requested_amount_paise` to `status = 'completed'`.
   - `20261210150000` runs `REVOKE` + `DROP FUNCTION IF EXISTS` + `CREATE OR REPLACE FUNCTION` inside the migration transaction — brief transactional catalog lock on those 3 functions during the push window; no orphaned overload survives.
   - `20261210160000` contains `DELETE FROM public.idempotency_keys` ONLY inside runtime functions (`_idempotency_prepare` and `cleanup_expired_idempotency_keys`), not executed directly at migration DDL time.
   - **Temporary grant nuance:** `20261209162000` grants `resolve_exchange_dispute` `TO authenticated` (revoked from `PUBLIC, anon`), and `20261210160000` expands all 12 RPCs consistently to `TO authenticated, service_role` while revoking `CLEANUP`/`_idempotency_*` internal helpers from `PUBLIC, anon, authenticated`. All 4 pending migrations must therefore be applied sequentially as a cohesive staging batch.

---

## 3. Cloud Backup Readiness

| Backup Artifact (`C:\LocalExchangeBackups\`) | File Size (Bytes) | File Modified (Local) | Dump Created (UTC) | PG / Dump Format | `postgres:17` `pg_restore --list` Result | Readiness Assessment |
|---|---:|---|---|---|---|---|
| `localexchange_cloud_pre_stage4_20261207_153331.dump` | `0` | `2026-12-07 15:33:32` | N/A | Empty / failed | N/A (0 bytes) | **FAIL** — Invalid/empty file |
| `localexchange_cloud_pre_stage4_20261207_153441.dump` | `387,174` | `2026-12-07 15:35:13` | `2026-12-07 10:04:42 UTC` | PG `17.12` / Custom `1.16-0` | **PASS** (`597` TOC entries, exit `0`) | **FAIL** for Stage 4.44 — Stale (pre-Stage 4) |
| `localexchange_pre_stage4_35_20261209_115802.dump` | `1,038,408` | `2026-12-09 12:01:00` | `2026-12-09 06:28:17 UTC` | PG `17.12` / Custom `1.16-0` | **PASS** via PG17 (`1,706` TOC entries, exit `0`); **FAIL** via PG15 (`unsupported version (1.16)`) | **FAIL** for Stage 4.44 — Predates Stage 4.35 (`20261209064322`) and all 4 pending migrations |

> **Workspace snapshot note:** `C:\Projects\LocalExchange_backup_20261205` is an older filesystem code snapshot from 2026-12-03/05 (migrations up to `202612020005`), **not** a database backup.

**Findings & Requirement:**
- **Does an existing valid pre-Stage-4.44 backup exist?** **NO.** The latest verified dump (`20261209_115802`) predates `20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql` and all subsequent Dec 9–11 Cloud activity.
- **PostgreSQL 17 Tooling Finding:** Local container `supabase_db_local_exchange` runs PostgreSQL **15.20** whose `pg_restore` fails on Cloud `1.16` dumps. Using `docker run --rm postgres:17-alpine` (already cached locally at `424 MB`) provides matching PostgreSQL **17.x** `pg_dump` and `pg_restore` support cleanly.
- **Mandatory Pre-Deploy Action:** Before running any migration in Stage 4.44, capture a fresh Cloud logical custom dump using PG 17 `pg_dump` (plus verify Supabase Cloud automatic/PITR backup status), confirm non-zero size, and validate it with `postgres:17-alpine` `pg_restore --list`.

---

## 4. PostgreSQL 17 Compatibility Assessment

Cloud runtime target metadata recorded in `supabase/.temp/`:
- `postgres-version`: **`17.12.0.002`**
- `gotrue-version`: **`v2.199.0`**
- `rest-version`: **`v17.1`**

| Feature / Pattern | Migration Usage | Local PG 15.20 Behavior | Cloud PG 17.12 Compatibility | Status |
|---|---|---|---|---|
| `pg_catalog.sha256(pg_catalog.convert_to(...))` | `20261210160000` (`_idempotency_request_hash`) | Built-in since PG 11; verified locally (`64` hex chars) | Built-in PG 17 native `bytea -> bytea`; zero extension dependencies | **PASS** |
| `LEAST(GREATEST(COALESCE(...)))` | `20261210160000` (`cleanup_expired_idempotency_keys`) | Fixed from `pg_catalog.least/greatest` to SQL keywords; verified | Valid SQL grammar keywords in PG 17 | **PASS** |
| `jsonb_build_array(...)::text` canonical serialization | `20261210160000` across all 12 RPCs | Verified scalar boundaries & UTC ISO formatting | Deterministic across PG 15 and PG 17 | **PASS** |
| `FOR UPDATE OF ik SKIP LOCKED` CTE | `20261210160000` (`cleanup_expired_idempotency_keys`) | Verified under 2-connection concurrency tests | Supported & unchanged semantics in PG 17 | **PASS** |
| `pg_cron` (`cron.schedule`, `cron.job`) | `20261209154000` (F-06), `20261210160000` (cleanup) | Verified both jobs active (`jobid 1` & `2`) | `EXTENSION pg_cron` confirmed present in Cloud dump TOC (`lex_expire_stale_lifecycle_records` already scheduled in `cron.job`); guards handle privileges cleanly | **PASS** (Cloud `lex_cleanup_expired_idempotency_keys` creation **NOT VERIFIED** until post-deploy) |
| PostGIS (`extensions.ST_GeoHash`, `ST_SetSRID`, `ST_MakePoint`) | `20261209154000`, `20261210150000`, `20261210160000` | Verified with `SET search_path = pg_catalog, public, extensions` | `EXTENSION postgis` confirmed in schema `extensions` in Cloud dump TOC | **PASS** |
| PG 17 `MAINTAIN` privilege across all 25 tables | `20261209064322` guarded with `server_version_num >= 170000` | **NOT VERIFIED** locally (PG 15 lacks `MAINTAIN`) | `20261209064322` stripped `MAINTAIN` from `authenticated, anon, PUBLIC` on **14 tables**; the remaining **11 tables** (e.g., `disputes`, `user_reports`, `idempotency_keys`, `messages`, `location_proposals`, `location_share_tokens`, `call_sessions`, etc.) were not listed in that block and **MUST be audited on Cloud PG 17** | **NOT VERIFIED** (Actionable post-deploy SQL check) |
| `pg_dump` / `pg_restore` version parity | Operational backup/restore | PG 15.20 failed `pg_restore` on Cloud `1.16` dump | Must use `postgres:17-alpine` (`pg_dump`/`pg_restore` 17) | **PASS** (via cached Docker image) |

---

## 5. SQL Pre-Flight & Post-Deployment Verification Plan

### 5.1 Safe Read-Only Pre-Flight Queries (Run BEFORE Stage 4.44 Push)

1. **Pre-Flight Check A — Current Cloud Migration History & PG Version:**
   ```sql
   SELECT version() AS postgres_version;
   SELECT version, name FROM supabase_migrations.schema_migrations ORDER BY version;
   ```
2. **Pre-Flight Check B — Detect Any Existing Duplicate Open Reports (Would Block `uq_user_reports_open_interaction` in `20261209154000`):**
   ```sql
   SELECT
       reporter_user_id,
       reported_user_id,
       COALESCE(allocation_id, '00000000-0000-0000-0000-000000000000'::uuid) AS alloc_scope,
       COALESCE(conversation_id, '00000000-0000-0000-0000-000000000000'::uuid) AS conv_scope,
       count(*) AS open_count
   FROM public.user_reports
   WHERE status IN ('submitted', 'under_review')
   GROUP BY 1, 2, 3, 4
   HAVING count(*) > 1;
   ```
3. **Pre-Flight Check C — Existing `cron.job` Baseline & Pre-Existing Unexpired Legacy MD5 Keys:**
   ```sql
   SELECT jobid, jobname, schedule, command, active FROM cron.job ORDER BY jobid;
   SELECT count(*) AS legacy_md5_active_keys
   FROM public.idempotency_keys
   WHERE expires_at > now() AND length(request_hash) = 32;
   ```

---

### 5.2 Read-Only Post-Deployment SQL Verification Suite (`SELECT`-Only)

Execute every block below after applying migrations 21–24 (`20261209154000` .. `20261210160000`):

#### A. Database, Extensions & Migration History
```sql
SELECT version() AS cloud_pg_version, current_setting('server_version_num')::int AS server_version_num;

SELECT extname, n.nspname AS schema_name, extversion
FROM pg_extension e
JOIN pg_namespace n ON n.oid = e.extnamespace
WHERE extname IN ('postgis', 'pg_cron', 'pgcrypto', 'uuid-ossp')
ORDER BY extname;

SELECT version, name
FROM supabase_migrations.schema_migrations
WHERE version >= '20261209064322'
ORDER BY version;
-- Expected: 20261209064322, 20261209154000, 20261209162000, 20261210150000, 20261210160000 (total 24 rows)
```

#### B. Security, RLS, Privileges & PG 17 `MAINTAIN`
```sql
-- 1. All 25 domain tables must have RLS enabled
SELECT count(*) AS total_public_tables,
       count(*) FILTER (WHERE rowsecurity) AS rls_enabled_tables
FROM pg_tables
WHERE schemaname = 'public';

-- 2. Verify NO table in public grants MAINTAIN, INSERT/UPDATE/DELETE surprises, or unsafe privileges to anon/PUBLIC
SELECT table_name, grantee, privilege_type
FROM information_schema.table_privileges
WHERE table_schema = 'public'
  AND grantee IN ('PUBLIC', 'anon', 'authenticated')
  AND (
      privilege_type = 'MAINTAIN'
      OR (table_name = 'user_reports' AND privilege_type = 'INSERT')
      OR (table_name = 'platform_users' AND privilege_type IN ('INSERT', 'UPDATE', 'DELETE'))
      OR (table_name = 'idempotency_keys' AND privilege_type IN ('INSERT', 'UPDATE', 'DELETE'))
  )
ORDER BY table_name, grantee, privilege_type;
-- Expected: 0 rows for MAINTAIN, 0 for user_reports INSERT, 0 for platform_users/idempotency_keys client writes.
-- NOTE: If PG17 MAINTAIN appears on any of the 11 tables outside Stage 4.35's 14-table list, log P1 finding for follow-up hardening.

-- 3. Verify user_blocks active-user RLS & user_reports strict RLS/unique index
SELECT tablename, policyname, cmd, roles
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('user_reports', 'user_blocks', 'disputes', 'messages', 'notification_events')
ORDER BY tablename, policyname;

SELECT indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'public'
  AND indexname IN ('uq_user_reports_open_interaction', 'uq_match_allocations_request_idempotency');

-- 4. Verify all SECURITY DEFINER functions in public have pinned search_path (no pg_temp)
SELECT p.proname, pg_get_function_identity_arguments(p.oid) AS args, p.proconfig
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.prosecdef
  AND (
      p.proconfig IS NULL
      OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
      OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
  );
-- Expected: 0 rows
```

#### C. Disputes & Moderator Authorization (Static Verification)
```sql
-- 1. Check RPC existence, single overload, and exact grants for dispute & report RPCs
SELECT p.proname,
       pg_get_function_identity_arguments(p.oid) AS args,
       p.prosecdef
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN ('submit_user_report', 'open_exchange_dispute', 'resolve_exchange_dispute', 'is_moderator_or_admin')
ORDER BY p.proname;

SELECT routine_name, grantee, privilege_type
FROM information_schema.routine_privileges
WHERE routine_schema = 'public'
  AND routine_name IN ('submit_user_report', 'open_exchange_dispute', 'resolve_exchange_dispute', 'is_moderator_or_admin')
ORDER BY routine_name, grantee;

-- 2. Inspect role distribution without exposing user PII/phones/IDs
SELECT role, account_status, count(*) AS user_count
FROM public.platform_users
GROUP BY role, account_status
ORDER BY role, account_status;

-- 3. Consistency check across disputes, allocations, and intents
SELECT d.status AS dispute_status, ma.status AS allocation_status, count(*) AS cnt
FROM public.disputes d
JOIN public.match_allocations ma ON ma.id = d.allocation_id
GROUP BY d.status, ma.status
ORDER BY d.status, ma.status;
```

#### D. Idempotency Signatures, SHA-256 Hashing, Cleanup & Helper Lockdown
```sql
-- 1. Verify all 12 idempotent RPCs have exactly 1 overload each
SELECT p.proname,
       count(*) AS overloads,
       bool_and(p.prosecdef) AS all_secdef,
       min(pg_get_function_identity_arguments(p.oid)) AS signature
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
      'create_my_liquidity_intent', 'update_my_liquidity_intent',
      'pause_my_liquidity_intent', 'cancel_my_liquidity_intent',
      'create_match_request', 'respond_to_match_request',
      'propose_meeting_point', 'respond_to_meeting_proposal',
      'confirm_exchange_completion', 'cancel_allocation',
      'open_exchange_dispute', 'resolve_exchange_dispute'
  )
GROUP BY p.proname
ORDER BY p.proname;
-- Expected: 12 rows, overloads = 1, all_secdef = true

-- 2. Verify NO client role has EXECUTE on internal idempotency helpers or cleanup function
SELECT routine_name, grantee, privilege_type
FROM information_schema.routine_privileges
WHERE routine_schema = 'public'
  AND routine_name IN (
      '_idempotency_request_hash', '_idempotency_prepare',
      '_idempotency_store', 'cleanup_expired_idempotency_keys'
  )
ORDER BY routine_name, grantee;
-- Expected: ONLY postgres and service_role (zero PUBLIC, anon, authenticated)

-- 3. Read-only pure-SQL hash verification (immutable, no writes)
SELECT length(public._idempotency_request_hash(jsonb_build_array('a|b', 'c'))) AS sha_len,
       public._idempotency_request_hash(jsonb_build_array('a|b', 'c'))
         <> public._idempotency_request_hash(jsonb_build_array('a', 'b|c')) AS preserves_delimiters,
       public._idempotency_request_hash(jsonb_build_array(NULL::text))
         <> public._idempotency_request_hash(jsonb_build_array(''::text)) AS distinguishes_null_empty;
-- Expected: sha_len = 64, preserves_delimiters = true, distinguishes_null_empty = true
```

#### E. Scheduled `pg_cron` Jobs & Execution History
```sql
SELECT jobid, jobname, schedule, command, nodename, active
FROM cron.job
ORDER BY jobname;
-- Expected: exactly 1 'lex_expire_stale_lifecycle_records' (* * * * *) and
--           exactly 1 'lex_cleanup_expired_idempotency_keys' (0 * * * *)

SELECT j.jobname, d.status, d.return_message, d.start_time, d.end_time
FROM cron.job_run_details d
JOIN cron.job j ON j.jobid = d.jobid
ORDER BY d.start_time DESC
LIMIT 20;
```

### 5.3 Controlled Transactional Tests (`BEGIN ... ROLLBACK;` — Not Read-Only)

> **Warning:** The following behaviors **cannot** be verified purely with `SELECT` queries because they test runtime error handling, locking, and state mutation. On Cloud staging, only run `supabase/tests/verify_stage4_39_batch1.sql`, `verify_stage4_39_batch2_disputes.sql`, `verify_stage4_40_intent_idempotency.sql`, and `verify_stage4_42_idempotency_retention.sql` **if** wrapped strictly inside `BEGIN; ... ROLLBACK;` on a controlled maintenance window with synthetic auth fixtures (and verify `ON_ERROR_STOP=1` rolls back completely), or verify runtime behavior via the controlled two-user staging tests in Section 6:
- Runtime participant / non-participant authorization rejection in `open_exchange_dispute`.
- Runtime unauthorized vs moderator/admin `resolve_exchange_dispute` behavior & reservation/reputation invariance.
- Legacy 32-char MD5 retry replay compatibility during transition (`idempotency_keys`).
- Expired idempotency key non-replay & bounded `cleanup_expired_idempotency_keys` execution (`in_progress` preservation).
- Role denial (`authenticated` calling `cleanup_expired_idempotency_keys`).

---

## 6. Cloud Two-User Staging E2E Test Plan

> **Privacy & Safety Rule:** Use two dedicated non-production staging test accounts (**User A** and **User B**, plus a dedicated non-participant **Moderator M** only if provisioned server-side by an administrator). Do **not** record phone numbers, OTP codes, JWT access/refresh tokens, API keys, or real-money UPI transfers anywhere in test logs or reports. All exchanges must remain nominal test coordination only (zero real-money handoff or payment execution).
>
> **Auth Prerequisite (`NOT VERIFIED`):** Pre-existing Cloud test phone identities must be confirmed valid and active in Supabase Cloud Auth before Stage 4.44 testing begins. Also note that `localexchange_pre_stage4_35_20261209_115802.dump` showed **0** `moderator`/`admin` users in Cloud at that time; Case 9 requires a dedicated moderator account provisioned in SQL (`UPDATE public.platform_users SET role = 'moderator'`) outside client RPCs.

| # | Test Scenario | Prior Verification Status | Cloud Staging Verification Plan (Post-Stage 4.44) | Expected Outcome & Privacy Check |
|---|---|---|---|---|
| 1 | Phone OTP authentication & session restoration | **Verified on Cloud (Stage 3/4.35)** + local Flutter tests | Sign in User A & User B via Cloud Phone OTP; cold-restart app to confirm expired/valid session handling (F-04) and offline local sign-out (F-03). | `AppAuthStatus.authenticated` without home-screen flash on expired token; zero phone/JWT in logs (F-05). |
| 2 | Profile retrieval & public standing | **Verified on Cloud (Stage 4)** | Load User A & User B profiles; verify `LEX-XXXXXX` permanent ID and reliability standing. | Own private profile loads; counterparty queries never return private phone/UPI/`auth.uid()`. |
| 3 | Intent creation, update, pause, resume & cancel | **Verified locally (Stage 4.40/4.42)**; **Pending Cloud (new RPC signatures)** | User A creates active Cash->UPI intent (e.g. `200000` paise), updates amount (`250000`), pauses/resumes, creates & cancels a second intent. | `20261210150000`/`160000` updated signatures work via PostgREST; exhausted+unreserved intent transitions cleanly to `completed` (F-07). |
| 4 | Nearby coarse discovery & match request | **Verified locally**; **Pending Cloud (with updated schema)** | User B creates opposite UPI->Cash intent within radius, discovers User A's coarse snapped zone, sends match request (`100000` paise). | Discovery returns snapped coarse coords/geohash only — **zero exact meeting coords**. |
| 5 | Match request acceptance & reservation accounting | **Verified locally**; **Pending Cloud** | User A accepts User B's request; verify allocation hold created (`reserved_amount_paise = 100000` on both intents) and conversation opened. | Atomic reservation succeeds; request-scoped `(match_request_id, idempotency_key)` constraint allows independent requests (F-09). |
| 6 | Meeting proposal, approval & exact-location reveal | **Verified locally**; **Pending Cloud** | User A proposes attested public venue + future time; verify User A cannot self-approve; User B approves proposal. | Exact venue coordinates disclosed to participants **only after mutual acceptance**; chat remains active. |
| 7 | Dual exchange completion confirmation | **Verified locally**; **Pending Cloud** | User A confirms completion (`partial`), then User B confirms completion. | Session -> `completed`, `completed_amount_paise += 100000`, `reserved_amount_paise -= 100000`, intent becomes `completed` if remaining is `0`, single reputation increment. |
| 8 | Participant dispute opening (`open_exchange_dispute`) | **Verified locally (Batch 2)**; **Pending Cloud** | On a new mutually scheduled allocation (`100000` paise reserved), User A opens dispute via Flutter dispute sheet (`amount_mismatch`). | Allocation & session move to `disputed`; conversation locks to `read_only` (RLS enforced); reserved liquidity stays frozen (`100000`); no auto-penalty; counterparty notified. |
| 9 | Authorized moderator/admin dispute resolution (`resolve_exchange_dispute`) | **Verified locally (Batch 2)**; **Pending Cloud (`BLOCKED` unless non-participant Moderator M exists)** | Dedicated non-participant Moderator M calls `resolve_exchange_dispute` (`resolved_cancelled` or `resolved_completed`), plus verifies moderator cannot resolve a dispute they participate in. | Reservation released cleanly (`resolved_cancelled`) or settled once (`resolved_completed`); repeat call does not double-count. |
| 10 | Unauthorized dispute resolution rejection | **Verified locally (Batch 2)**; **Pending Cloud** | Attempt `resolve_exchange_dispute` from User A or User B authenticated sessions. | Rejected with `42501 FORBIDDEN_MODERATOR_ONLY`; dispute & liquidity unchanged. |
| 11 | Expiry & cancellation lifecycle | **Verified on Cloud (Stage 4.35 `pg_cron`)**; **Pending Cloud (with Batch 1/2/4.42)** | Let a short-lived hold/pending request pass `expires_at` and observe `lex_expire_stale_lifecycle_records` run; cancel another open hold via User B. | Expired/cancelled holds release `reserved_amount_paise` back cleanly; disputed allocations remain untouched by expiry; completed portions preserved. |
| 12 | Duplicate request replay (client + server) | **Verified locally (110/110 Flutter, 15/15 SQL, 6/6 concurrency)**; **Pending Cloud** | Simulate transient retry or replay identical `p_idempotency_key` + payload on intent/match/dispute RPCs. | Returns original stored/rebuilt result cleanly; `version`, audit log count, and match/intent history do not increment on replay. |
| 13 | Conflicting payload rejection | **Verified locally**; **Pending Cloud** | Reuse same `p_idempotency_key` on the same RPC with altered amount, notes, or attestation flag. | Server rejects with `23505 IDEMPOTENCY_CONFLICT`. |
| 14 | Legacy MD5 idempotency retry compatibility | **Verified locally (Stage 4.42 SQL)**; **Pending Cloud (applicable only if unexpired 32-char MD5 rows exist at upgrade)** | Check Pre-Flight Check C; if any unexpired 32-char MD5 keys exist post-cutover, retry matching payload once and conflicting payload once (else verify via controlled `BEGIN ... ROLLBACK` check). | Matching legacy retry replays safely; conflicting retry fails with `23505`; new writes record 64-char SHA-256. |
| 15 | SHA-256 idempotency retention expiry & hourly cleanup | **Verified locally (Stage 4.42 SQL + 2-conn tests)**; **Pending Cloud** | Verify new Cloud RPC rows store 64-char SHA-256 with `expires_at = created_at + 24h`; verify `lex_cleanup_expired_idempotency_keys` execution in `cron.job_run_details` and `service_role`-only execution grant. | `0 * * * *` cron job runs without error; expired `completed`/`failed` rows pruned in bounded batches; `in_progress` rows untouched; expired keys do not replay. |

---

## 7. Rollback and Recovery Plan

### 7.1 Mandatory Pre-Deployment Safeguards

1. **Fresh PG 17 Backup First:** Dump the current live Cloud database with PostgreSQL 17 (`postgres:17-alpine` `pg_dump -Fc`) and verify TOC readability with `pg_restore --list` before running migration `20261209154000`. Verify Cloud Dashboard daily/PITR recovery point timestamp.
2. **Controlled Single-Step Sequence (Stop-on-First-Failure):**
   Apply and smoke-check migrations strictly in ascending timestamp order (`20261209154000` -> `20261209162000` -> `20261210150000` -> `20261210160000`). Do **not** skip any migration.

### 7.2 Stop Conditions

Halt deployment immediately if any of the following occur:
- Pre-flight Check A shows Cloud `schema_migrations` differs from the expected 20 migrations (`202611270001` .. `20261209064322`).
- Pre-flight Check B returns > `0` duplicate open `user_reports`.
- Any migration exits non-zero during `supabase db push` / transaction apply.
- Post-deployment verification finds `overloads > 1` on any RPC, missing `SECURITY DEFINER` / `search_path`, unsafe `PUBLIC`/`anon` grants, missing or duplicate `pg_cron` jobs, or broken core RPC smoke calls.

### 7.3 Investigating a Partially Applied Migration & Recovery Decision Matrix

- **Transaction Atomicity:** None of the 4 pending migrations use non-transactional DDL (`CREATE INDEX CONCURRENTLY`, `VACUUM`, `ALTER SYSTEM`). Therefore, PostgreSQL rolls back a failed individual migration automatically unless manually split into autocommitted statements.
- **How to investigate on failure:**
  1. Inspect `supabase_migrations.schema_migrations` to determine which of migrations 21–24 committed cleanly before failure.
  2. Check `pg_proc` for temporary missing/overloaded signatures if an external client ran partial statements outside a single transaction.
  3. Inspect `cron.job` and `pg_indexes` (`uq_user_reports_open_interaction`, `uq_match_allocations_request_idempotency`).

| Failure Scenario | Preferred Recovery Strategy | Rationale & Caveats |
|---|---|---|
| Failure **inside** a single migration (rolled back cleanly; e.g., `20261209154000` fails due to duplicate `user_reports`) | **Do NOT restore.** Fix root data condition (or fix forward) and re-run that migration. | Zero partial DDL committed; zero data loss or downtime. |
| Failure **between** migrations (e.g., `20261209154000` and `20261209162000` applied, `20261210150000` fails — temporarily leaving `resolve_exchange_dispute` without `service_role` grant or leaving old client incompatible) | **Forward-fix** rather than restoring backup. | `20261209154000` drops old single-column `match_allocations.idempotency_key` constraint and backfills exhausted `liquidity_intents`; `20261210150000` drops 10/2/2-arg intent overloads. Restoring/reverting DDL manually risks breaking active reservations or client calls; fixing forward preserves existing Cloud data safely. |
| Critical data corruption / unexpected state divergence observed after all 4 migrations commit that cannot be forward-fixed | **Full PG 17 restore** (`pg_restore` from fresh pre-Stage-4.44 dump or Supabase PITR). | Only option guaranteed to reverse backfill `UPDATE`s (`20261209154000` F-07), dropped constraints/overloads (`20261210150000`), and schema state together; incurs maintenance downtime and loses writes created between backup timestamp and restore. |

> **Explicit Non-Reversibility Warning:** Do **not** blindly run naive "down SQL" deleting rows from `schema_migrations` or recreating dropped overloads ad-hoc: `20261209154000` updates intent statuses via backfill, and `20261210150000` permanently removes the pre-4.40 10/2/2-arg overload signatures (`DROP FUNCTION IF EXISTS`). Reversing safely requires either a forward migration or a verified PITR / `pg_restore` restore.

---

## 8. Deployment Go / No-Go Checklist

| # | Gate Item | Status | Evidence / Notes |
|---|---|---|---|
| 1 | Local 24-migration chain unique, monotonic & overload-clean | **PASS** | Inspected all 24 files; `20261209154000..20261210160000` ordered; `0` overloads locally. |
| 2 | Full local SQL regression & 2-connection concurrency verified | **PASS** | Verified in Stage 4.42 (`15/15` SQL suites, `6/6` concurrency scenarios, `110/110` Flutter tests, `flutter analyze` clean). |
| 3 | No destructive `DROP TABLE` / `TRUNCATE` / custodial changes | **PASS** | Verified via migration audit matrix across pending migrations 21–24. |
| 4 | PostgreSQL 17 syntax compatibility (`sha256`, `LEAST/GREATEST`, `pg_cron`, PostGIS) | **PASS** | Static audit confirmed PG 17 compatibility; PG `17.12` target confirmed in `.temp/postgres-version` and dump headers. |
| 5 | **Fresh pre-deployment Cloud backup exists & verified** | **FAIL** | Latest valid dump (`20261209_115802`) predates Stage 4.35 (`20261209064322`) and all 4 pending migrations; one Dec 7 file is `0` bytes. |
| 6 | **Live Cloud `schema_migrations` matches local 1–20 baseline** | **NOT VERIFIED** | Pre-Stage-4.35 dump showed migrations 1–19; post-Stage-4.35 live Cloud table was not queried during read-only local audit. |
| 7 | **Pre-flight duplicate open-report check on Cloud (`user_reports`)** | **NOT VERIFIED** | Must confirm 0 duplicate open reports on Cloud before `20261209154000` creates `uq_user_reports_open_interaction`. |
| 8 | **Deployment CLI (`supabase`) & Cloud admin permissions verified** | **FAIL / NOT VERIFIED** | `supabase` CLI not available on host `PATH` or WSL (`pg_restore` 17 available via `postgres:17-alpine` Docker image); Cloud credentials/roles not tested. |
| 9 | **PG 17 `MAINTAIN` privilege check across all 25 Cloud tables** | **NOT VERIFIED** | Stage 4.35 revoked `MAINTAIN` on 14 tables; remaining 11 tables require Cloud PG 17 verification in Stage 4.44. |
| 10 | **Cloud Auth two-user + moderator test identities verified** | **NOT VERIFIED** | Cloud test phone OTP identities not queried; pre-Stage-4.35 dump had `0` moderator/admin accounts. |

**Stage 4.43 Verdict:** **NO-GO** — Do not execute `db push` until Gates **#5, #6, #7, #8** pass cleanly at the start of Stage 4.44.

---

## 9. Unresolved Risks and Blockers

1. **Critical Blocker — Missing Current Cloud Backup:** Deploying without a fresh PG 17 backup leaves no safe point-in-time recovery artifact post-Stage-4.35.
2. **Tooling Blocker — `supabase` CLI Missing from `PATH` / WSL:** Stage 4.44 must install or invoke a valid Supabase CLI binary (or use authenticated Postgres 17 `psql` migration workflow cleanly) and must pair it with PG 17 `pg_dump`/`pg_restore` (`postgres:17-alpine`), never PG 15 client binaries.
3. **Migration Risk — Existing Duplicate Open Reports on Cloud:** `uq_user_reports_open_interaction` in `20261209154000` will reject if duplicate open `user_reports` rows exist on Cloud; Pre-Flight Check B prevents mid-deploy surprise.
4. **Security Audit Gap — PG 17 `MAINTAIN` Privileges on 11 Non-Listed Tables:** `disputes`, `user_reports`, `idempotency_keys`, `messages`, `location_proposals`, `location_share_tokens`, `call_sessions`, etc. were outside the explicit 14-table `REVOKE MAINTAIN` list in `20261209064322` and must be checked on Cloud PG 17 right after deployment.
5. **E2E Blocker — Moderator Role Provisioning:** No moderator/admin accounts existed in the Dec 9 Cloud dump; moderator-resolution Cloud E2E tests (Case 9) cannot run unless a dedicated non-participant moderator account is provisioned securely via server-side SQL (`role = 'moderator'`).
6. **Client/Mobile Limitations (Deferred / Unchanged from Earlier Stages):**
   - Older mobile builds omitting `p_idempotency_key` still work (`DEFAULT NULL`), but have no client-retry replay safety.
   - Android release keystore signing (`F-15`), R8 runtime verification, and iOS native build verification (`F-14`) remain blocked/unverified locally outside backend staging deployment.

---

## 10. Exact Next Steps for Stage 4.44 (Controlled Staging Deployment)

1. **Tooling & Environment Pre-Check (Local):**
   - Verify or install Supabase CLI (without touching `supabase/config.toml`) and verify Cloud project linking + Docker `postgres:17-alpine` availability.
2. **Capture & Verify Fresh Pre-Deployment Cloud Backup:**
   - Run PG 17 `pg_dump -Fc` against Cloud staging into `C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_44_<timestamp>.dump` (via `postgres:17-alpine`), verify non-zero file size, and run `pg_restore --list` inside `postgres:17-alpine` confirming exit `0`.
   - Confirm Supabase Cloud dashboard PITR / backup snapshot is healthy.
3. **Run Read-Only Pre-Flight SQL (Section 5.1):**
   - Confirm Cloud `schema_migrations` has exact 20 expected versions (`202611270001` .. `20261209064322`).
   - Confirm Pre-Flight Check B (`user_reports` duplicate open check) returns `0` rows.
   - Record baseline `cron.job` rows (`lex_expire_stale_lifecycle_records` = 1) and active legacy MD5 row count.
4. **Apply Pending Migrations 21–24 in Order (Stop on Any Error):**
   - Apply `20261209154000`, `20261209162000`, `20261210150000`, and `20261210160000` cleanly (`supabase db push` or ordered transactional apply with `schema_migrations` tracking).
5. **Execute Section 5.2 Read-Only Post-Deployment Verification Queries:**
   - Verify `24` recorded migrations, `25/25` RLS enabled, `0` unsafe `SECURITY DEFINER`, `12` single-overload idempotent RPCs, `0` client grants on `_idempotency_*` and `cleanup_expired_idempotency_keys`, both `pg_cron` jobs active without duplicates, and check **PG 17 `MAINTAIN`** across all 25 tables (logging a P1 forward-fix if any of the 11 tables retained `MAINTAIN` for `authenticated`/`anon`/`PUBLIC`).
6. **Execute Controlled Cloud Two-User E2E Verification (Section 6):**
   - Verify Cases 1–15 with staging test accounts (plus dedicated server-assigned moderator if testing Case 9), keeping zero PII/OTPs/tokens in output and zero real-money movement.
7. **Sync Git & Archive Verification Evidence (With User Approval):**
   - After Cloud staging passes cleanly, stage and commit approved Stage 4.39–4.44 deliverables on `main` (never exposing secrets or overwriting `supabase/config.toml`).
