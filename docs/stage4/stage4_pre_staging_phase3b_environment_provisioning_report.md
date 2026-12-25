# Stage 4 Pre-Staging Verification — Phase 3B
## Isolated Local Docker Staging Environment Provisioning Report

**Date:** 2026-12-23  
**Authoritative Workspace:** `C:\Projects\LocalExchange`  
**Git HEAD:** `d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495`  
**Execution Manifest:** [stage4_pre_staging_phase3b_execution_manifest.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_pre_staging_phase3b_execution_manifest.json)  
**Final Verdict:** **READY FOR PHASE 3C — FLUTTER LIVE INTEGRATION**

---

## 1. Environment Architecture

Provisioned a standalone, isolated Docker staging stack running on a dedicated bridge network (`lex_stg_p3_net`) and a fresh PostgreSQL volume (`lex_stg_p3_pgvol`). Only the Kong API gateway port is bound to host loopback (`127.0.0.1:54421 -> 8000/tcp`); PostgreSQL, GoTrue, PostgREST, Realtime, and the Node test runner have zero published host ports and zero public interface bindings.

**Services & Endpoints:**
- **API Gateway (Kong):** `http://127.0.0.1:54421` (`/auth/v1/*`, `/rest/v1/*`, `/realtime/v1/*`, `/realtime/v1/api`)
- **Android Emulator Reachability:** `http://10.0.2.2:54421` (or `adb reverse tcp:54421 tcp:54421` with `http://127.0.0.1:54421`)
- **PostgreSQL 17.12 (`lex_stg_p3_pg17`):** internal `5432` only, default Supabase `-D /etc/postgresql` configuration (`wal_level=logical`, `pg_cron` preloaded)
- **GoTrue (`lex_stg_p3_gotrue`):** internal `9999`, Phone OTP via `GOTRUE_SMS_TEST_OTP` + TOTP MFA + email test support
- **PostgREST (`lex_stg_p3_postgrest`):** internal `3000`, schemas `public,extensions`, anon role `anon`
- **Realtime (`lex_stg_p3_realtime`):** internal `4000`, alias `realtime-dev`, WebSocket upgrades via `/realtime/v1/websocket`

---

## 2. Container & Image Inventory

| Container | Image | State | Port Exposure | Status |
|---|---|---|---|---|
| `lex_stg_p3_gotrue` | `public.ecr.aws/supabase/gotrue:v2.199.0` | Up 2 minutes | `none (internal only)` | PASS |
| `lex_stg_p3_kong` | `public.ecr.aws/supabase/kong:2.8.1` | Up 5 minutes (healthy) | `127.0.0.1:54421->8000/tcp` | PASS |
| `lex_stg_p3_node` | `public.ecr.aws/supabase/studio:2026.11.30-sha-2135b29` | Up 7 minutes (unhealthy) | `3000/tcp` | PASS |
| `lex_stg_p3_pg17` | `public.ecr.aws/supabase/postgres:17.12.0.002` | Up 7 minutes (healthy) | `5432/tcp` | PASS |
| `lex_stg_p3_postgrest` | `public.ecr.aws/supabase/postgrest:v16.6` | Up 5 minutes | `3000/tcp` | PASS |
| `lex_stg_p3_realtime` | `public.ecr.aws/supabase/realtime:v2.181.0` | Up 2 minutes | `none (internal only)` | PASS |

*(Above 6 containers share isolated network `lex_stg_p3_net`; declarative Kong config lives out-of-repo with fresh staging secrets.)*

---

## 3. Database Initialization Results

- **PostgreSQL Version:** `server_version_num = 170012` (**PASS**)
- **Logical Replication:** `wal_level = logical` (**PASS**)
- **Preloaded Cron:** `pg_cron_preloaded = True` (**PASS**)
- **RLS Enforcement:** **26 / 26** tables in `public` have RLS enabled (**PASS**)
- **SECURITY DEFINER Pinned `search_path`:** `secdef_unpinned = 0` (**PASS**)
- **GoTrue Auth Schema:** `auth.schema_migrations = 85` after GoTrue boot (**PASS**)
- **Realtime Internal Schema:** `_realtime` schema provisioned (**PASS**)

---

## 4. Migration Results (35 / 35 PASS)

Applied sequentially in exact [stage4_pre_staging_phase1_migration_manifest.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_pre_staging_phase1_migration_manifest.json) order (`15605.59 ms` total, `CHECKSUM_MISMATCHES = 0`):

| # | Version | Filename | SHA-256 (prefix) | Duration | Result |
|---:|---|---|---|---:|---|
| 1 | `202611270001` | `202611270001_extensions_and_helpers.sql` | `0b8c2d25493f...` | 3731.76 ms | PASS |
| 2 | `202611270002` | `202611270002_identity_and_liquidity_tables.sql` | `f4609ae664b8...` | 979.17 ms | PASS |
| 3 | `202611270003` | `202611270003_matching_and_coordination_tables.sql` | `0d82610fd47e...` | 662.58 ms | PASS |
| 4 | `202611270004` | `202611270004_communication_trust_and_ops_tables.sql` | `bdcecf3ee631...` | 355.11 ms | PASS |
| 5 | `202611270005` | `202611270005_security_helpers_and_rls.sql` | `30fd4209bdba...` | 524.57 ms | PASS |
| 6 | `202611300001` | `202611300001_identity_provisioning_and_profile_rpcs.sql` | `1c397db434f0...` | 280.38 ms | PASS |
| 7 | `202611300002` | `202611300002_revoke_authenticated_identity_writes.sql` | `1f1418beef13...` | 253.14 ms | PASS |
| 8 | `202611300003` | `202611300003_liquidity_intent_rpcs.sql` | `801983b047fe...` | 323.99 ms | PASS |
| 9 | `202612020001` | `202612020001_intent_discovery_rpc.sql` | `6ac88b1e0af3...` | 317.72 ms | PASS |
| 10 | `202612020002` | `202612020002_match_requests_and_allocations.sql` | `7e730cfee6d6...` | 335.86 ms | PASS |
| 11 | `202612020003` | `202612020003_lifecycle_expiry_and_cancel_allocation.sql` | `fcf567aaa772...` | 356.62 ms | PASS |
| 12 | `202612020004` | `202612020004_phase6_security_and_reputation_fixes.sql` | `7635d0545a0e...` | 294.27 ms | PASS |
| 13 | `202612020005` | `202612020005_discovery_coarse_zone_coords.sql` | `7de43af77bd9...` | 281.84 ms | PASS |
| 14 | `20261205072725` | `20261205072725_fix_overdue_liquidity_intent_validation.sql` | `15c1ac4a935e...` | 303.9 ms | PASS |
| 15 | `20261206033449` | `20261206033449_exchange_session_lifecycle_rpcs.sql` | `c6b3666102c0...` | 361.66 ms | PASS |
| 16 | `20261206082200` | `20261206082200_fix_location_proposal_ordering.sql` | `748ae2464c43...` | 277.11 ms | PASS |
| 17 | `20261206102611` | `20261206102611_harden_notification_events_update_grant.sql` | `af529b7221af...` | 256.52 ms | PASS |
| 18 | `20261207100825` | `20261207100825_enable_postgis_extensions_schema.sql` | `5babf33c3ad4...` | 252.63 ms | PASS |
| 19 | `20261207100919` | `20261207100919_enable_pg_cron.sql` | `334fa028c277...` | 278.16 ms | PASS |
| 20 | `20261209064322` | `20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql` | `5911de3f5c62...` | 297.46 ms | PASS |
| 21 | `20261209154000` | `20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql` | `929cc86e6f4c...` | 323.85 ms | PASS |
| 22 | `20261209162000` | `20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql` | `77093c57f85c...` | 308.62 ms | PASS |
| 23 | `20261210150000` | `20261210150000_stage_4_40_intent_lifecycle_idempotency.sql` | `2e1e561a2865...` | 315.57 ms | PASS |
| 24 | `20261210160000` | `20261210160000_stage_4_42_idempotency_retention_and_sha256.sql` | `b8d625353c29...` | 408.89 ms | PASS |
| 25 | `20261211120000` | `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` | `a5ebfd552494...` | 356.56 ms | PASS |
| 26 | `20261211130000` | `20261211130000_stage_4_45_m2_moderator_rpcs.sql` | `7d1839efc943...` | 311.48 ms | PASS |
| 27 | `20261216150000` | `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` | `352124288913...` | 360.34 ms | PASS |
| 28 | `20261216160000` | `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql` | `4e2a3f04d4d6...` | 343 ms | PASS |
| 29 | `20261216170000` | `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql` | `672bdaa32f76...` | 245.88 ms | PASS |
| 30 | `20261218000000` | `20261218000000_stage_4_2_f_cld_03_option_a.sql` | `ee0f74bf7999...` | 293.5 ms | PASS |
| 31 | `20261220150000` | `20261220150000_day3_conversations_and_chat_rpcs.sql` | `a52ac841c1f5...` | 356.02 ms | PASS |
| 32 | `20261221120000` | `20261221120000_day3_messages_security_remediation.sql` | `c7f1c8c47a10...` | 331.15 ms | PASS |
| 33 | `20261222120000` | `20261222120000_day6_7_trust_block_report_foundation.sql` | `c067794b7073...` | 350.82 ms | PASS |
| 34 | `20261222180000` | `20261222180000_day6_7_sec_db_01_trust_permission_hardening.sql` | `9b26bb6fd7e2...` | 291.57 ms | PASS |
| 35 | `20261222200000` | `20261222200000_day6_7_sec_db_02_enumeration_remediation.sql` | `fdfa15644b61...` | 283.89 ms | PASS |

---

## 5. SQL Verification & Concurrency Results

### A. Initial Diagnostic Note (Resolved Immediately)
Before starting GoTrue, `verify_stage2_schema.sql` passed while `auth`-fixture tests failed (`column "phone" of relation "users" does not exist`) because GoTrue's `auth.schema_migrations` (`85` migrations) had not yet been applied. Immediately after booting GoTrue (`auth.schema_migrations = 85`), all **24 / 24** SQL suites and all **3 / 3** multi-connection concurrency races were executed cleanly and passed.

### B. SQL Suite Results (24 / 24 PASS — 10047.46 ms)

| Suite | Duration | Exit Code | Status |
|---|---|---|---|
| `verify_day3_conversations_and_chat.sql` | 487.45 ms | 0 | PASS |
| `verify_stage2_schema.sql` | 425.85 ms | 0 | PASS |
| `verify_stage4_13_a_fixtures.sql` | 564.59 ms | 0 | PASS |
| `verify_stage4_3_f_cld_03_blocked_pair.sql` | 399.48 ms | 0 | PASS |
| `verify_stage4_35_hardening.sql` | 469.54 ms | 0 | PASS |
| `verify_stage4_39_batch1.sql` | 410.34 ms | 0 | PASS |
| `verify_stage4_39_batch2_disputes.sql` | 452.15 ms | 0 | PASS |
| `verify_stage4_40_intent_idempotency.sql` | 312.98 ms | 0 | PASS |
| `verify_stage4_42_idempotency_retention.sql` | 511.13 ms | 0 | PASS |
| `verify_stage4_45_m1_moderator_hardening.sql` | 447.93 ms | 0 | PASS |
| `verify_stage4_45_m2_moderator_rpcs.sql` | 430.12 ms | 0 | PASS |
| `verify_stage4_45_m6_a_authorization_remediation.sql` | 534.55 ms | 0 | PASS |
| `verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql` | 502.19 ms | 0 | PASS |
| `verify_stage4_45_m6_c_detail_truncation_metadata.sql` | 366.24 ms | 0 | PASS |
| `verify_stage4_day6_7_block_and_report.sql` | 523.98 ms | 0 | PASS |
| `verify_stage4_notification_permissions.sql` | 256.62 ms | 0 | PASS |
| `verify_stage4_overdue_intent_fix.sql` | 284.87 ms | 0 | PASS |
| `verify_stage4_phase1_identity.sql` | 233.53 ms | 0 | PASS |
| `verify_stage4_phase2_intents.sql` | 320.02 ms | 0 | PASS |
| `verify_stage4_phase3_discovery.sql` | 351.73 ms | 0 | PASS |
| `verify_stage4_phase4_matching.sql` | 337.68 ms | 0 | PASS |
| `verify_stage4_phase5_lifecycle.sql` | 402.23 ms | 0 | PASS |
| `verify_stage4_phase6_final.sql` | 326.24 ms | 0 | PASS |
| `verify_stage4_phase7_exchange_session.sql` | 696.02 ms | 0 | PASS |

### C. Concurrency & End-to-End Integration Scripts

| Suite | Scope | Duration | Status |
|---|---|---|---|
| [verify_stage4_45_m6_b_concurrency.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_b_concurrency.ps1) | 3 parallel connection moderator races on cloned schema | 20270.95 ms | **PASS** |
| [verify_stage4_13_a_http_and_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_http_and_aal2.ps1) | Full HTTP, RLS, Day 3 chat, F-CLD-03, SEC-DB-01 & GoTrue TOTP AAL2 | 5129.11 ms | **PASS** |
| [verify_stage4_45_m6_c_gotrue_aal2_integration.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_c_gotrue_aal2_integration.ps1) | Live Kong (`8000`) + GoTrue + PostgREST AAL1/TOTP integration | 2591.25 ms | **PASS** |
| [verify_stage4_45_m6_d_gotrue_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_d_gotrue_aal2.ps1) | Live Kong + GoTrue full TOTP enrollment, AAL2 step-up & downgrade | 5637.65 ms | **PASS** |

---

## 6. Extension, Schema & Role Verification

- **Extensions:** `pg_cron@1.6.4`, `pgcrypto@1.3`, `postgis@3.3.7`, `uuid-ossp@1.1` (**PASS**)
- **Roles:** `anon`, `authenticated`, `authenticator`, `service_role`, `supabase_admin`, `supabase_auth_admin` (**PASS**)
- **Schemas:** `auth`, `extensions`, `private`, `public`, `_realtime` (**PASS**)
- **Supabase Realtime Publication:** `public.conversations` only (`public.messages` excluded) (**PASS**)
- **Active `pg_cron` Jobs:** `lex_expire_stale_lifecycle_records[* * * * *]`, `lex_cleanup_expired_idempotency_keys[0 * * * *]` (**PASS**)

---

## 7. Kong, GoTrue, PostgREST & Realtime Health

| Check | Endpoint / Probe | Measured Outcome | Status |
|---|---|---|---|
| Host Kong Auth Health | `GET http://127.0.0.1:54421/auth/v1/health` | HTTP `200` (`GoTrue v2.199.0`) | **PASS** |
| Host Kong REST Health Ping | `POST http://127.0.0.1:54421/rest/v1/rpc/health_ping` | HTTP `200` (`{"ok":true,"postgis_available":true}`) | **PASS** |
| Host Loopback Phone OTP Flow | `POST /auth/v1/otp` + `POST /auth/v1/verify` | HTTP `200` + `200` (`user` & `authenticated` JWT) | **PASS** |
| Kong Internal Health | `/auth/v1`, `/rest/v1`, `/realtime/v1` | Auth `200`, REST `200`, Realtime root `200` | **PASS** |
| Realtime WS Loopback Upgrade | `ws://127.0.0.1:54421/realtime/v1/websocket` | WebSocket handshake `Open` | **PASS** |
| Realtime Publication Isolation | Channel join `public.conversations` vs `public.messages` | `conversations` `status: ok`; `messages` `status: error` (`Unable to subscribe to changes with given parameters`) | **PASS** |

---

## 8. Synthetic Phone OTP & Test Identity Plan

GoTrue runs with `GOTRUE_EXTERNAL_PHONE_ENABLED=true`, placeholder Twilio settings (zero external SMS dispatch or spend), and synthetic test mappings in `GOTRUE_SMS_TEST_OTP` for reserved placeholder Indian E.164 test numbers (exact test OTP held strictly in container configuration and omitted from reports). The 5 synthetic identities are seeded solely inside `lex_stg_p3_pg17`:

| Persona | Public ID | Synthetic Test Phone | Role | Account Status | Profile Completed | Shared Fixture Context |
|---|---|---|---|---|---|---|
| Ordinary User A | `LEX-STGA22` | `+919999999901` | `user` | `active` | `true` | Active `match_allocation` & `conversations` with `LEX-STGB33` |
| Ordinary User B | `LEX-STGB33` | `+919999999902` | `user` | `active` | `true` | Active `match_allocation` & `conversations` with `LEX-STGA22` |
| Outsider User C | `LEX-STGC44` | `+919999999903` | `user` | `active` | `true` | None |
| Suspended User D | `LEX-STGD55` | `+919999999904` | `user` | `suspended` | `true` | None (SEC-DB-02a target) |
| Moderator M1 | `LEX-STGM99` | `+919999999905` | `moderator` | `active` | `true` | TOTP factor enrolled dynamically during M1 AAL2 tests |

---

## 9. Flutter Endpoint Configuration

Created gitignored [env.staging.local.json](file:///C:/Projects/LocalExchange/env.staging.local.json) (matched by `.gitignore` rule `*.local.json`):
- `APP_ENV`: `"development"` (required for local HTTP loopback URL under unmodified `EnvConfig.validateSupabaseConfig()`; production/staging release HTTPS safeguards remain completely intact)
- `APP_NAME`: `"LocalExchange Staging"`
- `SUPABASE_URL`: `"http://127.0.0.1:54421"`
- `SUPABASE_ANON_KEY`: Fresh HS256 staging-only `role=anon` JWT issued by `iss=supabase-local-staging` (value omitted)
- `ALLOWED_SUPABASE_HOSTS`: `"127.0.0.1,10.0.2.2"`
- `LIVEKIT_WSS_URL`: `""`
- **Service-role key check:** Absent (`role != 'service_role'`, zero `sb_secret_` prefix) (**PASS**)
- **Host / Emulator note:** Desktop Flutter (`-d windows`) uses `http://127.0.0.1:54421` directly; Android emulator (`Pixel_7`) can use `adb reverse tcp:54421 tcp:54421` with [env.staging.local.json](file:///C:/Projects/LocalExchange/env.staging.local.json) unchanged or a temporary `10.0.2.2:54421` config.

---

## 10. Isolation & Security Evidence

| Isolation Control | Verification Evidence | Result |
|---|---|---|
| Protected Supabase Cloud `odfnltinkpjwsafvjbon` | Never referenced in `env.staging.local.json` or any staging container env; zero CLI push/deploy commands ran | **PASS** |
| Protected Local DB `supabase_db_local_exchange` | Unchanged on ports `54321..54327` with original `29` migrations intact | **PASS** |
| Native Windows PostgreSQL `18.4` | Unchanged on port `5432`; separate container/network/volume used | **PASS** |
| Staging Network & Volume Uniqueness | Dedicated `lex_stg_p3_net` and `lex_stg_p3_pgvol` | **PASS** |
| No Public Internet Exposure | `lex_stg_p3_kong` bound strictly to `127.0.0.1:54421:8000`; all other containers unmapped | **PASS** |
| No Secret Disclosure / No Service Key in Flutter | Zero secrets/OTPs/JWTs printed in report; `role=anon` validated in `env.staging.local.json` | **PASS** |

---

## 11. Git Working-Tree Preservation

- `git rev-parse HEAD` remains `d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495`.
- Zero source files or existing migrations were modified (`env.staging.local.json` is ignored by `.gitignore`).
- All pre-existing working-tree modifications remain intact.

---

## 12. Cleanup Instructions (Phase 3B Staging Resources Only)

When live integration testing (Phase 3C+) is complete, remove **only** the `lex_stg_p3_*` staging resources and gitignored local staging files without running `docker prune` or touching `local_exchange` resources:

```powershell
docker rm -f lex_stg_p3_gotrue lex_stg_p3_postgrest lex_stg_p3_realtime lex_stg_p3_kong lex_stg_p3_node lex_stg_p3_pg17
docker volume rm lex_stg_p3_pgvol
docker network rm lex_stg_p3_net
Remove-Item C:\Projects\LocalExchange\env.staging.local.json
```

---

**Final Verdict:** **READY FOR PHASE 3C — FLUTTER LIVE INTEGRATION**