# LocalExchange — Stage 4.44: Controlled Cloud Migration Deployment & Post-Deployment Verification Report

**Date:** 2026-12-11  
**Target Supabase Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `production`)  
**Workspace:** `C:\Projects\LocalExchange`  
**Git Branch / HEAD:** `main` @ `4874f3c4e004257d938a66eba182c94e96ad567a`  
**Deployment Window (UTC):** `2026-12-11T07:44:32Z` – `2026-12-11T07:44:49Z` (`18s`, `PUSH_EXIT=0`)

---

## 1. Executive Summary

All **four** explicitly authorized migrations (`20261209154000`, `20261209162000`, `20261210150000`, `20261210160000`) were deployed sequentially to Cloud project `odfnltinkpjwsafvjbon` via `npx --offline supabase --workdir "C:\Projects\LocalExchange" db push --remote --skip-vault --yes` after pre-deployment checks and dry-run verification passed.

- **Schema, Migrations & Security Verification:** **PASS** (`24/24` applied migrations, PostgreSQL `17.12`, `25/25` RLS enabled, `0` client `MAINTAIN` privileges, `0` unsafe `SECURITY DEFINER`, `12/12` single-overload SHA-256 idempotent RPCs, `0` client access to internal idempotency helpers or cleanup, `anon` REST probes returning `401`/`404`).
- **Scheduled Cron Jobs:** **`lex_expire_stale_lifecycle_records` PASS** (`5,574` succeeded / `0` failed); **`lex_cleanup_expired_idempotency_keys` Scheduling PASS / First Execution `NOT VERIFIED`** (`0` runs yet; scheduled hourly at `0 * * * *`, first trigger at `2026-12-11T08:00:00Z`).
- **Two-User Cloud Participant E2E Testing:** **`NOT VERIFIED` on live Cloud** — requires interactive Phone OTP sign-in with the two existing test phone accounts (`platform_users_cnt = 2`; zero stored OTPs, passwords, or `service_role` keys exist locally in `env.cloud.local.json`, and modifying auth providers/credentials is prohibited).
- **Moderator Resolution Cloud E2E Testing:** **`BLOCKED`** — authorization mechanism is verified on Cloud (`is_moderator_or_admin()`), and Cloud currently holds `0` moderator/admin accounts.

---

## 2. Pre-Deployment & Backup Verification

| Check | Status | Evidence |
|---|---|---|
| Linked Project Identity | **PASS** | `odfnltinkpjwsafvjbon` (`production`) |
| Cloud PostgreSQL Version | **PASS** | `PostgreSQL 17.12 on aarch64-unknown-linux-gnu` (`170012`) |
| Pre-Deploy Applied Migrations | **PASS** | `20` recorded (`202611270001`–`20261209064322`) |
| Pending Migrations Listed | **PASS** | Exactly `4` (`20261209154000`, `20261209162000`, `20261210150000`, `20261210160000`) |
| Pre-Deploy Cloud Backup | **PASS** | `C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_44_20261211_072755.dump` (`764,577` bytes, `2026-12-11 07:29:00 UTC`, PG `17.12` custom format, `pg_restore --list` exit `0`) |
| Free Disk Space | **PASS** | `22.67 GB` free on `C:` |
| CLI Dry Run (`--dry-run`) | **PASS** | `DRY_RUN_EXIT=0`, listed exact 4 migrations only, `seeds: []`, `roles: []` |

---

## 3. Migration Deployment Summary

- **Command Executed:** `npx --offline supabase --workdir "C:\Projects\LocalExchange" db push --remote --skip-vault --yes`
- **Start / End (UTC):** `2026-12-11T07:44:32Z` -> `2026-12-11T07:44:49Z` (`PUSH_EXIT=0`)
- **Before Count -> After Count:** `20` -> **`24`** (`migration list --remote` confirms all 24 local and remote entries match 1:1)

| Order | Version | Migration File | Cloud Result |
|---|---|---|---|
| 21 | `20261209154000` | `20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql` | **PASS** (Applied) |
| 22 | `20261209162000` | `20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql` | **PASS** (Applied) |
| 23 | `20261210150000` | `20261210150000_stage_4_40_intent_lifecycle_idempotency.sql` | **PASS** (Applied) |
| 24 | `20261210160000` | `20261210160000_stage_4_42_idempotency_retention_and_sha256.sql` | **PASS** (Applied) |

---

## 4. Post-Deployment Verification Results

### A. Database Integrity (`PASS`)

- **PostgreSQL Version:** `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit`
- **Extensions Installed:** `pg_cron@1.6.4`, `pgcrypto@1.3`, `postgis@3.3.7`, `uuid-ossp@1.1`
- **Domain Tables & RLS:** `table_cnt = 25`, `rls_cnt = 25` (`25/25` tables RLS-enabled)
- **Migration History:** `mig_cnt = 24`; `deployed_4 = 20261209154000,20261209162000,20261210150000,20261210160000`
- **Data Integrity Check:** `platform_users_cnt = 2`, `user_profiles_cnt = 2`, `intents_cnt = 0`, `mr_cnt = 0`, `alloc_cnt = 0`, `disp_cnt = 0`, `reports_cnt = 0`, `idem_cnt = 0`, `rep_cnt = 0`, `mod_cnt = 0` — existing data preserved intact.

### B. Security & Permission Verification (`PASS`)

| Security Control | Status | Cloud Evidence (`--remote --read-only` & `anon` REST) |
|---|---|---|
| PG 17 `MAINTAIN` privilege across all 25 tables | **PASS** | `client_maintain_cnt = 0` for `PUBLIC`, `anon`, and `authenticated` across all `25/25` tables |
| `submit_user_report` & direct `user_reports` `INSERT` | **PASS** | `user_reports_client_insert_cnt = 0`; `submit_user_report` `SECURITY DEFINER`, `search_path=pg_catalog, public, extensions`, grants `{authenticated, postgres, service_role}` |
| `user_blocks` `INSERT` authorization | **PASS** | Policy `user_blocks_insert_blocker` updated to `((blocker_user_id = current_platform_user_id()) AND (blocker_user_id <> blocked_user_id) AND is_active_platform_user())` |
| Unique indexes added by Batch 1 | **PASS** | `new_unique_idx_cnt = 2` (`uq_user_reports_open_interaction`, `uq_match_allocations_request_idempotency`) |
| `notification_events` column `UPDATE` grant | **PASS** | `notif_auth_col_privs = "read_at:UPDATE"` only |
| `SECURITY DEFINER` `search_path` hardening | **PASS** | `unsafe_secdef_cnt = 0` across schema `public` |
| Moderator/admin helper & dispute conflict-of-interest | **PASS** *(static)* | `is_moderator_or_admin()` `SECURITY DEFINER`, `search_path=pg_catalog, public, extensions`; `resolve_exchange_dispute` deployed with single overload & `{authenticated, postgres, service_role}` grants (conflict-of-interest & active moderator checks verified in migration DDL & local tests) |
| Internal idempotency & cleanup function lockdown | **PASS** | `_idempotency_request_hash`, `_idempotency_prepare`, `_idempotency_store`, and `cleanup_expired_idempotency_keys` hold grants `{postgres, service_role}` ONLY; live query as `supabase_read_only_user` raised `ERROR: 42501: permission denied for function _idempotency_request_hash` |
| Live PostgREST `anon` boundary probes (`env.cloud.local.json`) | **PASS** | `GET /rest/v1/platform_users`, `GET /rest/v1/user_reports`, `GET /rest/v1/idempotency_keys`, `POST /rest/v1/rpc/cleanup_expired_idempotency_keys` returned **`HTTP 401`**; `POST /rest/v1/rpc/_idempotency_store`, `open_exchange_dispute`, `resolve_exchange_dispute`, `submit_user_report` returned **`HTTP 404`** |

### C & D. Dispute Lifecycle & Idempotency Verification (`PASS` static/Cloud DDL; runtime E2E `NOT VERIFIED` on live Cloud)

- Verified on live Cloud (`pg_proc`): All **12** idempotent operations (`create_my_liquidity_intent`, `update_my_liquidity_intent`, `pause_my_liquidity_intent`, `cancel_my_liquidity_intent`, `create_match_request`, `respond_to_match_request`, `propose_meeting_point`, `respond_to_meeting_proposal`, `confirm_exchange_completion`, `cancel_allocation`, `open_exchange_dispute`, `resolve_exchange_dispute`) have:
  - `overloads = 1` (zero overload ambiguity; old 10/2/2-arg intent signatures removed cleanly)
  - `all_secdef = true` with safe pinned `search_path`
  - `uses_sha256_helpers = true` (`_idempotency_request_hash`, `_idempotency_prepare`, `_idempotency_store`)
  - `grants = authenticated:EXECUTE, postgres:EXECUTE, service_role:EXECUTE`
- Note: Runtime SHA-256 hashing, 24h expiry replacement/non-replay, legacy 32-char MD5 transition compatibility, participant dispute isolation, reservation/reputation invariance, and concurrent serialization were previously verified against local Postgres (`15/15` SQL suites, `6/6` two-connection concurrency tests), while runtime execution via authenticated Cloud sessions remains pending interactive OTP login (Section 5).

### E. Scheduled `pg_cron` Jobs Status

| Job ID | Job Name | Schedule | Command | Active | Runs | Succeeded | Failed | Status Summary |
|---|---|---|---|---|---|---|---|---|
| `1` | `lex_expire_stale_lifecycle_records` | `* * * * *` | `SELECT public.expire_stale_lifecycle_records();` | `true` | `5574` | `5574` | `0` | **Scheduling: PASS / Execution: PASS** *(latest run `2026-12-11 07:45:00.07182+00`)* |
| `2` | `lex_cleanup_expired_idempotency_keys` | `0 * * * *` | `SELECT public.cleanup_expired_idempotency_keys(5000);` | `true` | `0` | `0` | `0` | **Scheduling: PASS / First Execution: NOT VERIFIED** *(newly scheduled at `07:44:49 UTC`; first hourly run occurs at `08:00:00 UTC`)* |

---

## 5. Cloud Participant & Moderator Testing Status

### Participant E2E (`NOT VERIFIED` on live Cloud)

- `env.cloud.local.json` contains only non-secret client config (`APP_ENV`, `APP_NAME`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `LIVEKIT_WSS_URL`). No test user phone numbers, OTPs, passwords, or `service_role` tokens are available in the workspace, and Stage 4.44 rules forbid altering authentication providers/credentials or modifying existing user data directly.
- Consequently, the following authenticated participant flows remain **`NOT VERIFIED` on live Cloud** until executed interactively via the Flutter app (`flutter run --dart-define-from-file=env.cloud.local.json`) using the two existing authorized staging phone accounts (without any real-money exchange):
  - Phone OTP authentication & session restoration
  - Profile retrieval
  - Intent creation, update, pause, cancel
  - Coarse nearby discovery
  - Match request & acceptance
  - Meeting proposal & approval
  - Dual completion & cancellation
  - Duplicate request replay & conflicting payload (`23505`) rejection
  - Dispute opening & participant restrictions

### Moderator E2E (`BLOCKED`)

- **Moderator authorization mechanism:** Verified on Cloud (`is_moderator_or_admin()` + `resolve_exchange_dispute` single overload & grants).
- **Authorized moderator test account:** Not yet provisioned (`mod_cnt = 0` on live Cloud).
- **Moderator resolution Cloud E2E:** **`BLOCKED`** until an administrator separately provisions and promotes a dedicated non-participant moderator test account.

---

## 6. Remaining Risks & Next Operational Actions

1. **Interactive Cloud Two-User OTP E2E Pending:** Run nominal (zero real-money) interactive verification on Flutter against `env.cloud.local.json` using the two existing test phone accounts to turn Section 5 participant checks from `NOT VERIFIED` to `PASS`.
2. **Verify First Hourly `lex_cleanup_expired_idempotency_keys` Run:** After `08:00 UTC` (`13:30 IST`), re-query `cron.job_run_details` (`WHERE jobid = 2`) to confirm `status = 'succeeded'` and `0` failures.
3. **Moderator Resolution Cloud E2E:** Remains `BLOCKED` until a 3rd dedicated non-participant moderator identity is authorized and provisioned.
4. **Mobile Release Artifacts (Unchanged):** Android release keystore (`F-15`), R8 runtime build verification, and iOS native build remain out-of-scope/pending from Stage 4.39.

---

## 7. Git & Configuration Preservation Verification

| Check | Expected | Observed Post-Report | Status |
|---|---|---|---|
| Git HEAD | `4874f3c4e004257d938a66eba182c94e96ad567a` | Verified matching post-edit | **PASS** |
| `supabase/config.toml` SHA-256 | `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A` | Verified matching post-edit | **PASS** |
| `git diff --check` | `exit=0` | Verified post-edit | **PASS** |
| Migration File Count | `24` | `24` | **PASS** |
| Pre-Deploy Backup Intact | `764,577` bytes | Preserved untouched | **PASS** |
