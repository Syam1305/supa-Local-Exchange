# LocalExchange — Stage 4 PostgreSQL 17.12 Execution & Verification Report

**Execution Date:** 2026-12-20  
**Workspace:** `C:\Projects\LocalExchange`  
**Disposable Environment Used:** `lex_pg17_stage4_verify` on internal Docker network `lex_stage4_isolated_net` (torn down cleanly after testing)  
**Production / Local Protected Targets:** **UNTOUCHED** (`CLOUD_STAGING` `odfnltinkpjwsafvjbon`, `LOCAL_SUPABASE_PG15` `supabase_db_local_exchange`, and `NATIVE_WINDOWS_PG18` `postgresql-x64-18` all verified preserved)

---

## 1. Executive Summary

- **Pre-Execution Isolation & Baseline:** Confirmed isolated internal network (`Internal=true`), `0` published host ports (`{"5432/tcp":null}`), empty database (`public_tables=0`, `auth_users=0`), **PostgreSQL `17.12`** (`server_version_num = 170012`), and GoTrue `v2.199.0` runtime `auth.*` schema alignment inside `lex_stage4_isolated_net`.
- **Sequential Migration Replay (`31 / 31` PASS):** Every migration from `202611270001_extensions_and_helpers.sql` through [20261220150000_day3_conversations_and_chat_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql) applied cleanly on PostgreSQL `17.12` (`exit 0`, zero errors).
- **Security Catalog Verification (`PASS`):** `26/26` `public` tables RLS-enabled, `0` client `MAINTAIN` privileges, `0` `anon`/`PUBLIC` table grants, `0` unpinned `SECURITY DEFINER` functions, `0` non-`health_ping` `anon`/`PUBLIC` routine grants, `2` active `pg_cron` jobs, `_ensure_allocation_conversation` & `private.is_blocked_pair` & `public.is_blocked_pair` all `EXECUTE=false` for `authenticated`, and `supabase_realtime` publishes `conversations,messages`.
- **SQL Regression Execution (`19 / 23` `.sql` PASS, `4 / 23` `.sql` FAIL; `4` `.ps1` HTTP/Concurrency Suites `BLOCKED`):**
  - **[verify_day3_conversations_and_chat.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_day3_conversations_and_chat.sql):** **PASS (`exit 0`, `440ms`)**
  - **[verify_stage2_schema.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage2_schema.sql) & [verify_stage4_3_f_cld_03_blocked_pair.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_3_f_cld_03_blocked_pair.sql) & `m6_a`/`m6_b`/`m6_c`:** **PASS (`exit 0`)**
  - **`4` Legacy SQL Fixture Suites Failed (`exit 3`, identical root cause):** `verify_stage4_13_a_fixtures.sql`, `verify_stage4_39_batch2_disputes.sql`, `verify_stage4_45_m1_moderator_hardening.sql`, and `verify_stage4_45_m2_moderator_rpcs.sql` all failed at their manual `INSERT INTO public.conversations (allocation_id, status) VALUES (..., 'active')` setup step (`SQLSTATE 23505`, `duplicate key value violates unique constraint "conversations_allocation_id_key"`) because Day 3 migration `20261220150000` updated `respond_to_match_request('accept')` to auto-create the conversation record via `_ensure_allocation_conversation`. **Zero test files or migrations were altered during this run.**
- **Cleanup Evidence (`PASS`):** Temporary containers (`lex_pg17_gotrue`, `lex_pg17_stage4_verify`) and network (`lex_stage4_isolated_net`) removed cleanly; `supabase_db_local_exchange` confirmed untouched (`29` migrations, `37` users).

---

## 2. Environment, Extensions, Roles & Security Catalog Proof

- **Database Version:** `PostgreSQL 17.12 on x86_64-pc-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`server_version_num = 170012`)
- **Pre-Migration Empty Proof:** `public_tables = 0`, `auth_users = 0`
- **Isolation Proof:** `docker network inspect lex_stage4_isolated_net` -> `Internal = true`; `docker inspect lex_pg17_stage4_verify` -> `NetworkSettings.Ports = {"5432/tcp":null}` (`0` host ports published)
- **Roles Verified:** `anon`, `authenticated`, `postgres`, `service_role`, `supabase_admin`, `supabase_auth_admin`
- **Extensions Verified (`pg_extension`):**
  - `pg_cron`: `1.6.4`
  - `pgcrypto`: `1.3`
  - `postgis`: `3.3.7`
  - `uuid-ossp`: `1.1`
- **Post-Migration Security Catalog Checks:**
  - `public_tables = 26`, `rls_enabled_tables = 26`
  - `client_maintain_cnt = 0` (`PUBLIC` / `anon` / `authenticated`)
  - `client_all_table_privs_anon_cnt = 0`
  - `unpinned_secdef_cnt = 0` (`public` + `private` schemas)
  - `anon_exec_nonhealth_cnt = 0`
  - `cron_jobs_cnt = 2` (`active = true`)
  - `has_function_privilege('authenticated', 'public._ensure_allocation_conversation(uuid)', 'EXECUTE') = false`
  - `has_function_privilege('authenticated', 'private.is_blocked_pair(uuid,uuid)', 'EXECUTE') = false`
  - `has_function_privilege('authenticated', 'public.is_blocked_pair(uuid,uuid)', 'EXECUTE') = false`
  - `realtime_pub_tables = conversations,messages`

---

## 3. Sequential Migration Replay Results (`31 / 31` PASS)

| # | Migration File | Exit Code | Duration (ms) | Status |
|---:|---|---:|---:|---|
| 1 | `202611270001_extensions_and_helpers.sql` | `0` | `1049` | **PASS** |
| 2 | `202611270002_identity_and_liquidity_tables.sql` | `0` | `365` | **PASS** |
| 3 | `202611270003_matching_and_coordination_tables.sql` | `0` | `399` | **PASS** |
| 4 | `202611270004_communication_trust_and_ops_tables.sql` | `0` | `377` | **PASS** |
| 5 | `202611270005_security_helpers_and_rls.sql` | `0` | `491` | **PASS** |
| 6 | `202611300001_identity_provisioning_and_profile_rpcs.sql` | `0` | `290` | **PASS** |
| 7 | `202611300002_revoke_authenticated_identity_writes.sql` | `0` | `273` | **PASS** |
| 8 | `202611300003_liquidity_intent_rpcs.sql` | `0` | `380` | **PASS** |
| 9 | `202612020001_intent_discovery_rpc.sql` | `0` | `258` | **PASS** |
| 10 | `202612020002_match_requests_and_allocations.sql` | `0` | `275` | **PASS** |
| 11 | `202612020003_lifecycle_expiry_and_cancel_allocation.sql` | `0` | `326` | **PASS** |
| 12 | `202612020004_phase6_security_and_reputation_fixes.sql` | `0` | `284` | **PASS** |
| 13 | `202612020005_discovery_coarse_zone_coords.sql` | `0` | `258` | **PASS** |
| 14 | `20261205072725_fix_overdue_liquidity_intent_validation.sql` | `0` | `262` | **PASS** |
| 15 | `20261206033449_exchange_session_lifecycle_rpcs.sql` | `0` | `403` | **PASS** |
| 16 | `20261206082200_fix_location_proposal_ordering.sql` | `0` | `301` | **PASS** |
| 17 | `20261206102611_harden_notification_events_update_grant.sql` | `0` | `330` | **PASS** |
| 18 | `20261207100825_enable_postgis_extensions_schema.sql` | `0` | `247` | **PASS** |
| 19 | `20261207100919_enable_pg_cron.sql` | `0` | `239` | **PASS** |
| 20 | `20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql` | `0` | `309` | **PASS** |
| 21 | `20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql` | `0` | `308` | **PASS** |
| 22 | `20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql` | `0` | `291` | **PASS** |
| 23 | `20261210150000_stage_4_40_intent_lifecycle_idempotency.sql` | `0` | `313` | **PASS** |
| 24 | `20261210160000_stage_4_42_idempotency_retention_and_sha256.sql` | `0` | `407` | **PASS** |
| 25 | `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` | `0` | `345` | **PASS** |
| 26 | `20261211130000_stage_4_45_m2_moderator_rpcs.sql` | `0` | `348` | **PASS** |
| 27 | `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` | `0` | `400` | **PASS** |
| 28 | `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql` | `0` | `310` | **PASS** |
| 29 | `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql` | `0` | `257` | **PASS** |
| 30 | `20261218000000_stage_4_2_f_cld_03_option_a.sql` | `0` | `323` | **PASS** |
| 31 | `20261220150000_day3_conversations_and_chat_rpcs.sql` | `0` | `297` | **PASS** |

---

## 4. SQL & Test Script Outcomes (`23` `.sql` Executed + `4` `.ps1` Classified `BLOCKED`)

Machine-readable mirror: [stage4_postgres_execution_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_postgres_execution_matrix.json)

| # | Test Script | Exit | Duration (ms) | Status | Key Evidence / Notes |
|---:|---|---:|---:|---|---|
| 1 | `verify_day3_conversations_and_chat.sql` | `0` | `440` | **PASS** | `DAY3_CHAT_SQL_PASS`: verified auto-creation on `respond_to_match_request('accept')`, SHA-256 replay, outsider `42501`, sender derivation, soft-delete, `read_only` lock on dispute, and block enforcement. |
| 2 | `verify_stage2_schema.sql` | `0` | `299` | **PASS** | Verified `25/25` required tables (`total public=26`), `RLS=26/26`, `search_path=OK`, `anon_privs=0`. |
| 3 | `verify_stage4_13_a_fixtures.sql` | `3` | `410` | **FAIL** | Line `590` (PL/pgSQL line `155`, file [L171](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql#L171)): `duplicate key value violates unique constraint "conversations_allocation_id_key"` when manually seeding `conversations` after `respond_to_match_request('accept')` already created it via Day 3 `20261220150000`. Earlier `ID-SETUP`, `SCN-D-DISCOVERY`, `SCN-D-PROPOSAL` notices passed before failure. |
| 4 | `verify_stage4_3_f_cld_03_blocked_pair.sql` | `0` | `425` | **PASS** | `F-CLD-03 Option A` (`private.is_blocked_pair` ACL lock & bilateral block checks) passed under `31`-migration schema. |
| 5 | `verify_stage4_35_hardening.sql` | `0` | `463` | **PASS** | Report hardening, `MAINTAIN` revocation, & lifecycle expiry verified. |
| 6 | `verify_stage4_39_batch1.sql` | `0` | `502` | **PASS** | Batch 1 security/lifecycle fixes verified. |
| 7 | `verify_stage4_39_batch2_disputes.sql` | `3` | `428` | **FAIL** | Line `699` (PL/pgSQL line `139`): `duplicate key value violates unique constraint "conversations_allocation_id_key"` when manually seeding `conversations` after `respond_to_match_request('accept')` post-Day-3. |
| 8 | `verify_stage4_40_intent_idempotency.sql` | `0` | `361` | **PASS** | Intent lifecycle SHA-256 idempotency verified. |
| 9 | `verify_stage4_42_idempotency_retention.sql` | `0` | `487` | **PASS** | 24h expiry, SHA-256 fingerprinting, `pg_cron` retention, and `respond_to_match_request` Day 3 idempotency preserved. |
| 10 | `verify_stage4_45_m1_moderator_hardening.sql` | `3` | `391` | **FAIL** | Line `549` (PL/pgSQL line `118`): `duplicate key value violates unique constraint "conversations_allocation_id_key"` when manually seeding `conversations` after `respond_to_match_request('accept')` post-Day-3. |
| 11 | `verify_stage4_45_m2_moderator_rpcs.sql` | `3` | `398` | **FAIL** | Line `481` (PL/pgSQL line `127`): `duplicate key value violates unique constraint "conversations_allocation_id_key"` when manually seeding `conversations` after `respond_to_match_request('accept')` post-Day-3. |
| 12 | `verify_stage4_45_m6_a_authorization_remediation.sql` | `0` | `544` | **PASS** | M6-A assignment-scoped RLS & dispute resolution guardrails passed. |
| 13 | `verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql` | `0` | `453` | **PASS** | M6-B admin reassignment/recovery & assignment log immutability passed. |
| 14 | `verify_stage4_45_m6_c_detail_truncation_metadata.sql` | `0` | `401` | **PASS** | M6-C 200-message truncation metadata passed. |
| 15 | `verify_stage4_notification_permissions.sql` | `0` | `269` | **PASS** | Notification update grant boundaries passed. |
| 16 | `verify_stage4_overdue_intent_fix.sql` | `0` | `321` | **PASS** | Overdue intent validation passed. |
| 17 | `verify_stage4_phase1_identity.sql` | `0` | `283` | **PASS** | Identity provisioning & profile RPCs passed. |
| 18 | `verify_stage4_phase2_intents.sql` | `0` | `353` | **PASS** | Intent CRUD & validation passed. |
| 19 | `verify_stage4_phase3_discovery.sql` | `0` | `465` | **PASS** | Coarse discovery & block filters passed. |
| 20 | `verify_stage4_phase4_matching.sql` | `0` | `372` | **PASS** | Match requests & allocation reservation passed. |
| 21 | `verify_stage4_phase5_lifecycle.sql` | `0` | `406` | **PASS** | Lifecycle expiration & cancel release passed. |
| 22 | `verify_stage4_phase6_final.sql` | `0` | `410` | **PASS** | Final reputation & security guards passed. |
| 23 | `verify_stage4_phase7_exchange_session.sql` | `0` | `620` | **PASS** | Exchange session, meeting point, & dual completion passed. |
| 24 | `verify_stage4_13_a_http_and_aal2.ps1` | — | — | **BLOCKED** | Requires live PostgREST + Node + GoTrue HTTP runtime containers (`stage413a_postgrest`, `stage413a_node`, `stage413a_gotrue`). |
| 25 | `verify_stage4_45_m6_b_concurrency.ps1` | — | — | **BLOCKED** | Hardcodes protected local dev container `supabase_db_local_exchange` (forbidden by execution boundaries). |
| 26 | `verify_stage4_45_m6_c_gotrue_aal2_integration.ps1` | — | — | **BLOCKED** | Targets protected local dev stack (`supabase_network_local_exchange` / `http://kong:8000`). |
| 27 | `verify_stage4_45_m6_d_gotrue_aal2.ps1` | — | — | **BLOCKED** | Targets protected local dev stack (`supabase_network_local_exchange` / `http://kong:8000`). |

---

## 5. Failure Root Cause & Follow-Up Remediation Needed

All `4` failed SQL tests (`verify_stage4_13_a_fixtures.sql`, `verify_stage4_39_batch2_disputes.sql`, `verify_stage4_45_m1_moderator_hardening.sql`, `verify_stage4_45_m2_moderator_rpcs.sql`) hit the exact same contract shift introduced intentionally by Day 3 [20261220150000_day3_conversations_and_chat_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql):

- **Pre-Day-3 behavior:** `respond_to_match_request(..., 'accept', ...)` left `public.conversations` unpopulated, so those 4 fixture setups executed `INSERT INTO public.conversations (allocation_id, status) VALUES (v_alloc_id, 'active') RETURNING id`.
- **Post-Day-3 behavior:** `respond_to_match_request(..., 'accept', ...)` calls `_ensure_allocation_conversation(v_allocation_id)`, which inserts the `conversations` + `conversation_participants` rows atomically. The un-updated test setup `INSERT` then fails on `UNIQUE (allocation_id)` (`conversations_allocation_id_key`).
- **Action Required (Not Performed Here):** Update those 4 SQL test fixture seed blocks (e.g., use `ON CONFLICT (allocation_id) DO UPDATE SET status = 'active' RETURNING id` or read `((v_res->'allocation'->'conversation')->>'id')::uuid`) in a separate approved local test-alignment pass, then re-run on `lex_pg17_stage4_verify`.

---

## 6. Teardown & Preservation Verification

- `lex_pg17_gotrue`: removed (`true`)
- `lex_pg17_stage4_verify`: removed (`true`)
- `lex_stage4_isolated_net`: removed (`true`)
- **Post-teardown `docker ps -a`:** Zero `lex_*` containers remaining; all `12` pre-existing `*_local_exchange` containers preserved untouched.
- **Post-teardown `docker network ls`:** Only `bridge`, `host`, `none`, `supabase_network_local_exchange` remain.
- **Post-teardown `supabase_db_local_exchange`:** Verified `29` applied migrations and `37` `auth.users` rows intact (`0` changes).
