# LocalExchange — CLS-04 Phase 3: Isolated Restoration Verification & Recovery Runbook

**Date:** 2026-12-26  
**Isolated Verification Target:** Disposable Docker container `lex_cls04_restore_pg17` (`PostgreSQL 17.12.0.002` + `gotrue:v2.199.0` init, isolated bridge network `lex_cls04_restore_net`, zero published host ports)  
**Backup Verified:** `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350`  
**Cloud Database Untouched:** `odfnltinkpjwsafvjbon` (zero writes during or after restore testing)

---

## 1. Isolated Restoration Runs & Findings

### Run A — Unmodified Strict Full-File Replay (`roles.sql` + `schema.sql` + raw `data.sql`)
- `roles.sql` (`psql -v ON_ERROR_STOP=1`): **`EXIT 0`**
- `schema.sql` (`psql -v ON_ERROR_STOP=1`): **`EXIT 0`** (`11,902` lines creating `private` schema, `26` `public` tables, `57` functions, `17` triggers, `34` policies, `39` indexes)
- `data.sql` (`psql -v ON_ERROR_STOP=1`): **`EXIT 3`** (`3,351.7 ms` cumulative) at line `533`:
  - `ERROR: relation "storage.buckets" does not exist`
  - **Root Cause:** `supabase db dump` intentionally strips platform-managed `storage` DDL from `schema.sql` while `supabase db dump --data-only` still emits `COPY "storage".*` blocks (`9` empty Storage tables). Because `lex_cls04_restore_pg17` + `gotrue` did not run `storage-api` container migrations, `storage.buckets` did not exist. Prior to line `533`, all `auth.*` (`6` users) and `public.*` (`26` tables) loaded cleanly.

### Run B — Clean Recoverable Scope (`roles.sql` + `schema.sql` + `auth.*` & `public.*` data excluding `storage.*`)
Executed against a fresh `lex_cls04_restore_pg17` database pre-initialized by `gotrue:v2.199.0`:
- `roles.sql`: **`EXIT 0`**
- `schema.sql`: **`EXIT 0`**
- `data_auth_public.sql` (`auth.*` + `public.*`, omitting `9` empty `storage.*` tables): **`EXIT 0`**
- **Total Clean Restore Duration:** **`2,920 ms`** (`0` errors)

---

## 2. Structural, Security & Aggregate Row-Count Parity (No PII)

| Verification Metric | Restored Isolated PG 17.12 | Live Cloud (`odfnltinkpjwsafvjbon`) | Parity |
|---|---|---|---|
| Schemas Present | `auth, cron, extensions, private, public, realtime, storage, vault` | Managed parity | **PASS** |
| Extensions | `pg_cron=1.6.4`, `pg_stat_statements=1.11`, `pgcrypto=1.3`, `plpgsql=1.0`, `postgis=3.3.7`, `supabase_vault=0.3.2`, `uuid-ossp=1.1` | Exact `7/7` match | **PASS** |
| `public` Base Tables / RLS Enabled | `26` / `26` | `26` / `26` | **PASS** |
| `public` + `private` Functions / Unpinned `SECURITY DEFINER` | `57` / `0` | `57` / `0` | **PASS** |
| `public` Triggers / Policies / Indexes | `17` / `34` / `78` | Exact schema match | **PASS** |
| `auth.users` | `6` | `6` | **PASS** |
| `public.platform_users` | `4` | `4` | **PASS** |
| `public.user_profiles` | `4` | `4` | **PASS** |
| `public.verification_records` | `4` | `4` | **PASS** |
| `public.audit_logs` | `21` | `21` | **PASS** |
| `public.intent_status_history` | `11` | `11` | **PASS** |
| `public.liquidity_intents` | `2` | `2` | **PASS** |
| `public.match_requests` | `1` | `1` | **PASS** |
| `public.match_allocations` | `1` | `1` | **PASS** |
| `public.exchange_sessions` | `1` | `1` | **PASS** |
| `public.location_proposals` | `1` | `1` | **PASS** |
| `public.match_events` | `6` | `6` | **PASS** |
| `public.notification_events` | `7` | `7` | **PASS** |
| `public.reputation_events` | `2` | `2` | **PASS** |
| Remaining `13` Domain Tables (`appeals`, `call_*`, `conversation*`, `device_tokens`, `dispute*`, `idempotency_keys`, `messages`, `temporary_location_shares`, `user_blocks`, `user_reports`) | `0` each | `0` each | **PASS** |

- **Cleanup Verified:** `CLEAN_TEARDOWN_REM=0` (all `lex_cls04_restore_*` containers, networks, and volumes removed; zero temporary files or secrets retained).

---

## 3. Practical Disaster Recovery Runbook (Step 7)

Distinguishes **Database Recovery** from **Application/Service Recovery**:

1. **Incident Detection:** Identify partial migration abort, unintended DML/DDL, or service outage via CLI exit code, Supabase logs, or smoke-test failure.
2. **Stop Affected Application Operations:** Pause scheduled workflows (disable [reconcile_account_deletions.yml](file:///C:/Projects/LocalExchange/.github/workflows/reconcile_account_deletions.yml)), halt admin/moderator triage actions, and restrict client traffic / feature flags if write corruption is active.
3. **Assess Backup & PITR Availability:** Check `supabase backups list` (note `pitr_enabled: false` currently on `odfnltinkpjwsafvjbon`) and inspect verified logical backups in `C:\LocalExchangeBackups\` (both today's `localexchange_cloud_pre_cls04_20261226_091350` bundle and any operator `pg_dump -Fc` archive).
4. **Select Recovery Point:** Confirm SHA-256 integrity of the chosen pre-incident backup artifact before executing any restore.
5. **Restore Into a New Isolated Target First:** Provision a fresh Supabase project or isolated PG 17.12 target (`supabase/postgres:17.12.0.002` with GoTrue + Storage initialized, or Storage blocks excluded if empty, and `CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN` if restoring raw `pg_dump -Fc`), restore `roles.sql` -> `schema.sql` -> `data.sql`, and re-apply `supabase_migrations.schema_migrations` / `cron.job` from `platform_excluded_metadata.json` (`30` migrations + `2` cron jobs).
6. **Verify Schema & Data:** Confirm `26/26` tables + RLS, `0` unpinned `SECURITY DEFINER`, exact row counts, and migration history alignment.
7. **Reconfigure External & Managed Services (Application/Service Recovery):**
   - Restore Supabase Auth settings (SMS Hook / TRAI DLT, TOTP MFA enroll/verify, site URL)
   - Re-deploy Edge Functions (`expire-stale-allocations`, `request-account-deletion`, `reconcile-account-deletions`) and set `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`
   - Restore Storage buckets/objects if non-empty, Vault secrets (`local_exchange_*`), and GitHub Actions secrets
   - Rebuild Flutter binaries with correct `APP_ENV`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `MAPS_API_KEY`, and release keystore.
8. **Run Authentication & Application Smoke Tests:** Verify Phone OTP sign-in, participant read/write isolation, RPC AAL2 gates, and Edge Function health.
9. **Owner Cutover Authorization:** Obtain explicit owner sign-off before updating DNS/client project endpoints or resuming production traffic. *(Never execute production cutover without owner approval.)*
