# Stage 4 Pre-Staging Verification — Phase 2: Fresh Disposable PostgreSQL 17.12 Migration Verification

**Date:** 2026-12-23 (UTC)  
**Authoritative Workspace:** `C:\Projects\LocalExchange`  
**Git HEAD:** `d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495`  
**Input Manifest:** [stage4_pre_staging_phase1_migration_manifest.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_pre_staging_phase1_migration_manifest.json) (35 migrations)  
**Execution Matrix:** [stage4_pre_staging_phase2_execution_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_pre_staging_phase2_execution_matrix.json)  
**Final Verdict:** **PASS — READY FOR LIVE STAGING INTEGRATION**

---

## 1. Environment Identity

- **Docker Engine / Desktop:** `29.9.3` (linux/amd64 containers)
- **PostgreSQL 17.12 Image:** `public.ecr.aws/supabase/postgres:17.12.0.002@sha256:0b64586fb84124b9070525a6528616594a1aa84a75d84cd4c3d43acc8de3ba92`
- **PostgreSQL Runtime Check:** `server_version_num = 170012`, `wal_level = logical`, `pg_cron_preloaded = True`
- **GoTrue Image:** `public.ecr.aws/supabase/gotrue:v2.199.0@sha256:85c8323c05854ba911a8b2968c513e7e1b4cf7ebf75a30124ae923e7127cf01f` (in-network `stage413a_gotrue:9999`, TOTP MFA enabled, autoconfirmed synthetic email test accounts, `auth.schema_migrations = 85`)
- **PostgREST Image:** `public.ecr.aws/supabase/postgrest:v16.6@sha256:5ce030c153500fe90ba157da4da8ba99ab51d3bc7b95e071bd0b544b67a632f7` (in-network `stage413a_postgrest:3000`, schemas `public,extensions`, anon role `anon`)
- **Node HTTP Runner Image:** `public.ecr.aws/supabase/studio:2026.11.30-sha-2135b29` (`node v26.13.1`)
- **Disposable Resources Created (no host ports bound):**
  - Network: `lex_prestg_p2_net` (internal bridge)
  - Volume: `lex_prestg_p2_pgvol`
  - Containers: `lex_prestg_p2_pg17`, `lex_prestg_p2_gotrue`, `lex_prestg_p2_postgrest`, `lex_prestg_p2_node`

> **Important Environment Configuration Observation:**  
> An initial bare container startup overrode `CMD` with `postgres -c wal_level=logical` without `-D /etc/postgresql`, omitting `pg_cron` from `shared_preload_libraries` and causing Migration #11 (`202612020003_lifecycle_expiry_and_cancel_allocation.sql`) to fail at `CREATE EXTENSION IF NOT EXISTS pg_cron` with `SQLSTATE 42704: unrecognized configuration parameter "cron.database_name"`. The disposable container and volume were destroyed and recreated cleanly using Supabase Postgres's default `postgres -D /etc/postgresql` configuration (matching Supabase Cloud `17.12`), after which all 35 migrations applied without error.

---

## 2. Migration-by-Migration Execution Results (35 / 35 PASS)

Executed sequentially in exact Phase 1 manifest order via `psql -U supabase_admin -d postgres -v ON_ERROR_STOP=1`. Total execution time: **10399.79 ms**. Full SHA-256 pre/post checksums and UTC timestamps are recorded in [stage4_pre_staging_phase2_execution_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_pre_staging_phase2_execution_matrix.json).

| # | Version | Filename | SHA-256 (prefix) | Duration | Result |
|---:|---|---|---|---:|---|
| 1 | `202611270001` | `202611270001_extensions_and_helpers.sql` | `0b8c2d25493f...` | 1171.45 ms | PASS |
| 2 | `202611270002` | `202611270002_identity_and_liquidity_tables.sql` | `f4609ae664b8...` | 307.35 ms | PASS |
| 3 | `202611270003` | `202611270003_matching_and_coordination_tables.sql` | `0d82610fd47e...` | 226.06 ms | PASS |
| 4 | `202611270004` | `202611270004_communication_trust_and_ops_tables.sql` | `bdcecf3ee631...` | 340.32 ms | PASS |
| 5 | `202611270005` | `202611270005_security_helpers_and_rls.sql` | `30fd4209bdba...` | 328.18 ms | PASS |
| 6 | `202611300001` | `202611300001_identity_provisioning_and_profile_rpcs.sql` | `1c397db434f0...` | 206.86 ms | PASS |
| 7 | `202611300002` | `202611300002_revoke_authenticated_identity_writes.sql` | `1f1418beef13...` | 188.48 ms | PASS |
| 8 | `202611300003` | `202611300003_liquidity_intent_rpcs.sql` | `801983b047fe...` | 246.8 ms | PASS |
| 9 | `202612020001` | `202612020001_intent_discovery_rpc.sql` | `6ac88b1e0af3...` | 185.91 ms | PASS |
| 10 | `202612020002` | `202612020002_match_requests_and_allocations.sql` | `7e730cfee6d6...` | 237.85 ms | PASS |
| 11 | `202612020003` | `202612020003_lifecycle_expiry_and_cancel_allocation.sql` | `fcf567aaa772...` | 248.77 ms | PASS |
| 12 | `202612020004` | `202612020004_phase6_security_and_reputation_fixes.sql` | `7635d0545a0e...` | 259.19 ms | PASS |
| 13 | `202612020005` | `202612020005_discovery_coarse_zone_coords.sql` | `7de43af77bd9...` | 210.4 ms | PASS |
| 14 | `20261205072725` | `20261205072725_fix_overdue_liquidity_intent_validation.sql` | `15c1ac4a935e...` | 191.48 ms | PASS |
| 15 | `20261206033449` | `20261206033449_exchange_session_lifecycle_rpcs.sql` | `c6b3666102c0...` | 268.97 ms | PASS |
| 16 | `20261206082200` | `20261206082200_fix_location_proposal_ordering.sql` | `748ae2464c43...` | 199.45 ms | PASS |
| 17 | `20261206102611` | `20261206102611_harden_notification_events_update_grant.sql` | `af529b7221af...` | 239.4 ms | PASS |
| 18 | `20261207100825` | `20261207100825_enable_postgis_extensions_schema.sql` | `5babf33c3ad4...` | 190.85 ms | PASS |
| 19 | `20261207100919` | `20261207100919_enable_pg_cron.sql` | `334fa028c277...` | 194.15 ms | PASS |
| 20 | `20261209064322` | `20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql` | `5911de3f5c62...` | 202.29 ms | PASS |
| 21 | `20261209154000` | `20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql` | `929cc86e6f4c...` | 248.14 ms | PASS |
| 22 | `20261209162000` | `20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql` | `77093c57f85c...` | 215.9 ms | PASS |
| 23 | `20261210150000` | `20261210150000_stage_4_40_intent_lifecycle_idempotency.sql` | `2e1e561a2865...` | 504.25 ms | PASS |
| 24 | `20261210160000` | `20261210160000_stage_4_42_idempotency_retention_and_sha256.sql` | `b8d625353c29...` | 279.98 ms | PASS |
| 25 | `20261211120000` | `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` | `a5ebfd552494...` | 283.46 ms | PASS |
| 26 | `20261211130000` | `20261211130000_stage_4_45_m2_moderator_rpcs.sql` | `7d1839efc943...` | 242.35 ms | PASS |
| 27 | `20261216150000` | `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` | `352124288913...` | 463.89 ms | PASS |
| 28 | `20261216160000` | `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql` | `4e2a3f04d4d6...` | 356.57 ms | PASS |
| 29 | `20261216170000` | `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql` | `672bdaa32f76...` | 212.05 ms | PASS |
| 30 | `20261218000000` | `20261218000000_stage_4_2_f_cld_03_option_a.sql` | `ee0f74bf7999...` | 256.16 ms | PASS |
| 31 | `20261220150000` | `20261220150000_day3_conversations_and_chat_rpcs.sql` | `a52ac841c1f5...` | 347.47 ms | PASS |
| 32 | `20261221120000` | `20261221120000_day3_messages_security_remediation.sql` | `c7f1c8c47a10...` | 583.07 ms | PASS |
| 33 | `20261222120000` | `20261222120000_day6_7_trust_block_report_foundation.sql` | `c067794b7073...` | 269.56 ms | PASS |
| 34 | `20261222180000` | `20261222180000_day6_7_sec_db_01_trust_permission_hardening.sql` | `9b26bb6fd7e2...` | 206.89 ms | PASS |
| 35 | `20261222200000` | `20261222200000_day6_7_sec_db_02_enumeration_remediation.sql` | `fdfa15644b61...` | 285.84 ms | PASS |

- **Stage 4 #31–#32 (Day 3 Chat & Security Remediation):** Both applied cleanly in dependency order (#31 `347.47 ms`, #32 `583.07 ms`).
- **Stage 4 #33–#35 (Day 6–7 Trust Foundation, SEC-DB-01, SEC-DB-02):** All three applied cleanly in dependency order (#33 `269.56 ms`, #34 `206.89 ms`, #35 `285.84 ms`).

---

## 3. Database Structural Verification

Catalog queries executed immediately after migration #35:

- **Tables & RLS:** **26 / 26** tables in `public` have RLS enabled (`0` unprotected tables).
- **SECURITY DEFINER Pinned `search_path`:** **70 / 70** functions in `public`/`private` have `search_path` pinned (**0** unpinned).
- **`public.messages` Hardening (Migration #32):** `policy_count = 0`; direct `SELECT`/`INSERT`/`UPDATE`/`DELETE` revoked from `PUBLIC`, `anon`, and `authenticated`; trigger `trg_messages_before_update_guard` enabled.
- **Supabase Realtime Publication:** `supabase_realtime` contains only `public.conversations` (`public.messages` is excluded).
- **Extensions Installed:**
  - `pg_cron@1.6.4` (`pg_catalog`)
  - `pgcrypto@1.3` (`extensions`)
  - `postgis@3.3.7` (`extensions`)
  - `uuid-ossp@1.1` (`extensions`)
- **Active `cron.job` Schedules:**
  - `lex_expire_stale_lifecycle_records` (`* * * * *`)
  - `lex_cleanup_expired_idempotency_keys` (`0 * * * *`)
- **Critical Triggers Verified Active:** `trg_messages_before_update_guard`, `trg_user_blocks_revoke_location_shares`, `trg_audit_logs_immutable_row`, `trg_audit_logs_immutable_truncate`, `trg_dispute_assignment_history_immutable_row`, `trg_dispute_assignment_history_immutable_truncate`.

### Key Table Privilege Matrix

| Table | Role | SELECT | INSERT | UPDATE | DELETE |
|---|---|---:|---:|---:|---:|
| `public.audit_logs` | `anon` | False | False | False | False |
| `public.audit_logs` | `authenticated` | True | False | False | False |
| `public.audit_logs` | `public` | False | False | False | False |
| `public.audit_logs` | `service_role` | True | True | True | True |
| `public.conversations` | `anon` | False | False | False | False |
| `public.conversations` | `authenticated` | True | False | False | False |
| `public.conversations` | `public` | False | False | False | False |
| `public.conversations` | `service_role` | True | True | True | True |
| `public.messages` | `anon` | False | False | False | False |
| `public.messages` | `authenticated` | False | False | False | False |
| `public.messages` | `public` | False | False | False | False |
| `public.messages` | `service_role` | True | True | True | True |
| `public.user_blocks` | `anon` | False | False | False | False |
| `public.user_blocks` | `authenticated` | False | False | False | False |
| `public.user_blocks` | `public` | False | False | False | False |
| `public.user_blocks` | `service_role` | True | True | True | True |
| `public.user_reports` | `anon` | False | False | False | False |
| `public.user_reports` | `authenticated` | True | False | False | False |
| `public.user_reports` | `public` | False | False | False | False |
| `public.user_reports` | `service_role` | True | True | True | True |

### Key Function Execute Privilege Matrix

| Function Signature | Owner | SECURITY DEFINER | PUBLIC | anon | authenticated | service_role |
|---|---|---:|---:|---:|---:|---:|
| `public.block_counterparty(p_counterparty_public_id text, p_reason text, p_idempotency_key uuid)` | `supabase_admin` | True | False | False | True | True |
| `public.cleanup_expired_idempotency_keys(p_batch_size integer)` | `supabase_admin` | True | False | False | False | True |
| `public.get_conversation_messages(p_conversation_id uuid, p_before_created_at timestamp with time zone, p_limit integer)` | `supabase_admin` | True | False | False | True | True |
| `public.get_moderator_dispute_detail(p_dispute_id uuid)` | `supabase_admin` | True | False | False | True | True |
| `public.get_my_blocked_users()` | `supabase_admin` | True | False | False | True | True |
| `public.get_my_conversations()` | `supabase_admin` | True | False | False | True | True |
| `public.get_my_submitted_reports()` | `supabase_admin` | True | False | False | True | True |
| `public.health_ping()` | `supabase_admin` | False | False | True | True | True |
| `public.submit_counterparty_report(p_reported_public_id text, p_category text, p_description text, p_allocation_id uuid, p_conversation_id uuid, p_evidence_refs jsonb)` | `supabase_admin` | True | False | False | True | True |
| `public.submit_user_report(p_reported_user_id uuid, p_category text, p_description text, p_allocation_id uuid, p_conversation_id uuid, p_evidence_refs jsonb)` | `supabase_admin` | True | False | False | False | True |
| `public.unblock_counterparty(p_counterparty_public_id text)` | `supabase_admin` | True | False | False | True | True |

---

## 4. SQL Regression Suite Results (24 / 24 PASS)

Executed all 24 `.sql` verification suites in `supabase/tests/` against the migrated PostgreSQL 17.12 database via `psql -v ON_ERROR_STOP=1`. Total execution duration: **18144.78 ms**.

| Suite | Duration | Exit Code | Status |
|---|---:|---:|---|
| `verify_day3_conversations_and_chat.sql` | 1004.75 ms | 0 | PASS |
| `verify_stage2_schema.sql` | 784.91 ms | 0 | PASS |
| `verify_stage4_13_a_fixtures.sql` | 898.01 ms | 0 | PASS |
| `verify_stage4_3_f_cld_03_blocked_pair.sql` | 786.1 ms | 0 | PASS |
| `verify_stage4_35_hardening.sql` | 639.77 ms | 0 | PASS |
| `verify_stage4_39_batch1.sql` | 1055.81 ms | 0 | PASS |
| `verify_stage4_39_batch2_disputes.sql` | 1725.62 ms | 0 | PASS |
| `verify_stage4_40_intent_idempotency.sql` | 523.46 ms | 0 | PASS |
| `verify_stage4_42_idempotency_retention.sql` | 1035.42 ms | 0 | PASS |
| `verify_stage4_45_m1_moderator_hardening.sql` | 845.06 ms | 0 | PASS |
| `verify_stage4_45_m2_moderator_rpcs.sql` | 702.33 ms | 0 | PASS |
| `verify_stage4_45_m6_a_authorization_remediation.sql` | 1138.7 ms | 0 | PASS |
| `verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql` | 998.06 ms | 0 | PASS |
| `verify_stage4_45_m6_c_detail_truncation_metadata.sql` | 907.69 ms | 0 | PASS |
| `verify_stage4_day6_7_block_and_report.sql` | 652.9 ms | 0 | PASS |
| `verify_stage4_notification_permissions.sql` | 323.97 ms | 0 | PASS |
| `verify_stage4_overdue_intent_fix.sql` | 415.59 ms | 0 | PASS |
| `verify_stage4_phase1_identity.sql` | 368.13 ms | 0 | PASS |
| `verify_stage4_phase2_intents.sql` | 450.1 ms | 0 | PASS |
| `verify_stage4_phase3_discovery.sql` | 480.54 ms | 0 | PASS |
| `verify_stage4_phase4_matching.sql` | 457.16 ms | 0 | PASS |
| `verify_stage4_phase5_lifecycle.sql` | 609.39 ms | 0 | PASS |
| `verify_stage4_phase6_final.sql` | 417.76 ms | 0 | PASS |
| `verify_stage4_phase7_exchange_session.sql` | 923.55 ms | 0 | PASS |

---

## 5. HTTP / PostgREST / GoTrue AAL2 Verification

### A. `verify_stage4_13_a_http_and_aal2.ps1` — PASS (6126.74 ms)
Executed against `lex_prestg_p2_pg17` and `lex_prestg_p2_node` (http://stage413a_gotrue:9999 + http://stage413a_postgrest:3000):
- `ANON-DENY`: `401/401` on `platform_users` and `is_blocked_pair`.
- `GOTRUE-TOTP`: 5 synthetic identities provisioned with real GoTrue TOTP `aal1` + `aal2` sessions.
- `HTTP-DISCOVERY`: Pre-match HTTP discovery returned snapped coarse zone (`200`).
- `HTTP-SCN-D-SHARES`: Participant share scoping (`200`, `B=1 A=3 C=0`).
- `HTTP-SCN-E-NEG`: Direct table accesses rejected (`403/403/403`), outsider RPC rejected (`403/42501`), validation checks rejected (`400/22023`).
- `HTTP-SCN-C-FCLD03` & `HTTP-SCN-C-UNBLOCK`: Direct `user_blocks` read/write/delete rejected (`403/403`), legacy `submit_user_report` rejected (`403`), client unblock RPC restored pair (`200`).
- `HTTP-SCN-B-E-POS`: Chat RPC send/replay (`200`), duplicate key conflict (`409/23505`), soft delete (`200`), notification privacy preserved.
- `HTTP-SCN-A-DISPUTE` & `HTTP-SCN-F-AAL2`: Dispute lock enforced (`403`), real GoTrue TOTP `aal1` moderator claim blocked (`403/42501`), `aal2` moderator claim/detail/resolve succeeded (`200`), cross-moderator isolation enforced (`403`).

### B. Dedicated PostgREST Trust RPC, SEC-DB-01, SEC-DB-02 & SEC-DB-03 HTTP Probes — PASS
Executed live HTTP requests against `stage413a_postgrest:3000` using GoTrue-issued synthetic `authenticated` JWTs:
- **SEC-DB-01 HTTP Denials:** `GET /user_blocks` (`403/42501`), `POST /user_blocks` (`403/42501`), `GET /messages` (`403/42501`), `POST /rpc/submit_user_report` (`403/42501`).
- **Trust RPC Round-Trips (5 / 5):**
  - `POST /rpc/block_counterparty` -> `200` (returns `block_id`, `blocked_public_id`, `blocked_display_name`, no internal user UUIDs).
  - `POST /rpc/get_my_blocked_users` -> `200` (caller sees blocked entry; blocked peer receives `[]`).
  - `POST /rpc/get_my_conversations` -> `200` (caller sees `is_counterparty_blocked_by_me: true`; peer sees `false`).
  - `POST /rpc/submit_counterparty_report` -> `200` (`no_show`, status `submitted`).
  - `POST /rpc/get_my_submitted_reports` -> `200` (reporter sees submitted report; reported peer receives `[]`).
  - `POST /rpc/unblock_counterparty` -> `200` (`unblocked: true`).
- **SEC-DB-02 Valid-Format Parity:**
  - `block_counterparty` with syntactically valid nonexistent ID (`LEX-ZZZZ99`) vs suspended account (`LEX-PRED55`): both returned HTTP `500`, code `55000`, message `COUNTERPARTY_UNAVAILABLE: Counterparty is not available`. (Invalid-format IDs like `LEX-000000` reject upfront with `400/22023 INVALID_PUBLIC_ID` before lookup.)
  - `submit_counterparty_report` with non-participant active ID vs syntactically valid nonexistent ID (`LEX-ZZZZ99`): both returned HTTP `403`, code `42501`, message `INVALID_ALLOCATION_REF: Reporter and reported user are not participants in allocation`.
- **SEC-DB-03 Idempotency over HTTP:** Retry of `block_counterparty` with identical `p_idempotency_key` returned HTTP `200` with identical `block_id`; reuse of the same key with a different target returned HTTP `409` (`23505`, `IDEMPOTENCY_CONFLICT`).

### C. Kong-Routed Verification Scripts — NOT VERIFIED
- `supabase/tests/verify_stage4_45_m6_c_gotrue_aal2_integration.ps1` — **NOT VERIFIED** (requires Kong gateway at `http://kong:8000` and anon API key; Kong was not provisioned in Phase 2's direct PG/GoTrue/PostgREST stack).
- `supabase/tests/verify_stage4_45_m6_d_gotrue_aal2.ps1` — **NOT VERIFIED** (requires Kong gateway at `http://kong:8000` and anon API key).

---

## 6. Concurrency Verification

- **Script:** `supabase/tests/verify_stage4_45_m6_b_concurrency.ps1 -Container lex_prestg_p2_pg17`
- **Result:** **PASS** (exit code `0`, duration `18127.41 ms`)
- **Evidence:** Cloned clean schema into ephemeral scratch DB `lex_m6b_conc_verify`, executed 3 multi-connection concurrent races (simultaneous moderator reassignment collisions and stale recovery race), confirmed clean serialization and advisory/row locking, and dropped scratch DB.

---

## 7. Checksum & Schema Integrity Verification

- Re-hashed all 35 files in `supabase/migrations/` after all migrations and tests completed: **35 / 35 match Phase 1 manifest SHA-256 checksums** (CHECKSUM_MISMATCHES=0).
- Post-test disposable DB check confirmed `26` public tables, `0` unpinned `SECURITY DEFINER` functions, and `supabase_realtime` containing solely `conversations`.

---

## 8. Cleanup Evidence

Removed only the Phase 2 disposable resources:
- Removed containers: `lex_prestg_p2_gotrue`, `lex_prestg_p2_postgrest`, `lex_prestg_p2_node`, `lex_prestg_p2_pg17`.
- Removed volume: `lex_prestg_p2_pgvol`.
- Removed network: `lex_prestg_p2_net`.
- Verified remaining disposable counts: containers = `0`, volumes = `0`, networks = `0`.

---

## 9. Remaining Limitations & Scope Boundaries

1. **Kong & Realtime WebSockets:** Kong gateway (`8000`), Supabase Realtime service (`v2.181.0`), Storage, and Edge Functions were not launched in Phase 2. Kong-routed scripts `m6_c` and `m6_d` remain `NOT VERIFIED` pending full staging stack testing.
2. **Operational Precondition on `pg_cron`:** Any target PostgreSQL cluster running Migration #11 (`202612020003`) from a fresh state must preload `pg_cron` in `shared_preload_libraries` (standard in Supabase Cloud PostgreSQL 17.12 and default Supabase Docker `/etc/postgresql` configuration).
3. **Not Covered in Phase 2:** Live Flutter-to-Supabase staging client integration, Phone/OTP verification, FCM notification delivery, and Supabase Cloud (`odfnltinkpjwsafvjbon`) deployment were not executed and must not be inferred solely from Phase 2 database verification.

---

## 10. Protected Environment & Git Safety Confirmation

- **Protected local database `supabase_db_local_exchange` (PG 15.20):** Untouched; verified running independently during container listing.
- **Supabase Cloud project `odfnltinkpjwsafvjbon`:** Untouched; zero `supabase db push`, `supabase migration up`, or Cloud CLI commands executed.
- **Native Windows PostgreSQL 18.4:** Untouched.
- **Git & Source Files:** `git rev-parse HEAD` remains `d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495`. Zero commits, pushes, resets, stashes, source code edits, migration edits, or SQL test edits occurred.

---

## Final Verdict

**PASS — READY FOR LIVE STAGING INTEGRATION**
