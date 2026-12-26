# LocalExchange — CLS-04 Phase 3B: Verified Complete Recovery Runbook

**Authoritative Backup Package:** `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350`  
**Target Environment:** Fresh Supabase Project or Isolated Supabase Stack (`PostgreSQL 17.12` + `GoTrue v2.199.0` + `Storage-API v1.103.0`)

*(Phase 3 reports remain unmodified; this Phase 3B runbook incorporates verified Storage-API initialization, migration ledger reconstruction, and `pg_cron` restoration.)*

---

## 1. Pre-Recovery Checklist & Artifact Order

Before touching any recovery target, verify SHA-256 digests of all four package files:
1. `roles.sql` (`25873CEC...`)
2. `schema.sql` (`09BC94A0...`)
3. `data.sql` (`261DD1F6...`)
4. `platform_excluded_metadata.json` (`9AF2E272...`)

---

## 2. Step-by-Step Database & Platform-Managed Schema Restoration

### Step 1 — Bootstrap Target PostgreSQL 17.12 & Platform-Managed Schemas
Ensure the recovery target runs **both** GoTrue (`v2.199.0+`) **and** Supabase Storage-API (`v1.103.0+`) against the target Postgres database (or target a freshly provisioned Supabase Cloud project where `auth` and `storage` schemas are pre-initialized).
- Confirm `auth.mfa_factors` and `storage.buckets` / `storage.buckets_analytics` / `storage.buckets_vectors` exist before running SQL restores. Never invent custom `storage` DDL manually.

### Step 2 — Apply Database Dump Artifacts in Exact Order (`psql -v ON_ERROR_STOP=1`)
1. `psql -v ON_ERROR_STOP=1 -f roles.sql` — Restores `anon`, `authenticated`, `authenticator` statement timeouts.
2. `psql -v ON_ERROR_STOP=1 -f schema.sql` — Restores extensions (`pg_cron`, `pg_stat_statements`, `pgcrypto`, `postgis`, `supabase_vault`, `uuid-ossp`), `private` schema, `26` `public` tables, `57` functions, `17` triggers, `34` RLS policies, and `39` schema indexes.
3. `psql -v ON_ERROR_STOP=1 -f data.sql` — Restores `auth.*` (`6` users), `public.*` (`26` tables), and `storage.*` (`0` buckets/objects) with `EXIT 0`.

### Step 3 — Reconstruct Migration History Ledger (`supabase_migrations`)
Using `migrations` from `platform_excluded_metadata.json` (which `supabase db dump` excludes):
1. Ensure schema & table exist:
   ```sql
   CREATE SCHEMA IF NOT EXISTS supabase_migrations;
   CREATE TABLE IF NOT EXISTS supabase_migrations.schema_migrations (
       version text NOT NULL PRIMARY KEY,
       statements text[],
       name text
   );
   ```
2. Replay all `30` `version` + `name` rows (`202611270001` through `20261218000000`) with `ON CONFLICT (version) DO NOTHING`.
3. Verify `SELECT count(*), min(version), max(version) FROM supabase_migrations.schema_migrations;` returns `30`, `202611270001`, `20261218000000`.

### Step 4 — Reconstruct `pg_cron` Scheduled Jobs
Using `cron_jobs` from `platform_excluded_metadata.json`:
1. Confirm `pg_cron` (`1.6.4`) is installed on the target database.
2. Schedule both jobs:
   ```sql
   SELECT cron.schedule('lex_cleanup_expired_idempotency_keys', '0 * * * *', $$SELECT public.cleanup_expired_idempotency_keys(5000);$$);
   SELECT cron.schedule('lex_expire_stale_lifecycle_records', '* * * * *', $$SELECT public.expire_stale_lifecycle_records();$$);
   ```
3. Confirm `SELECT jobname, schedule, active FROM cron.job ORDER BY jobname;` returns both jobs with `active = true`.

*(Note: Once Phase 4 migrations `#31`–`#43` are applied to Cloud, also re-create any post-`#30` Vault/`pg_cron` bridge or GitHub Actions schedule if active at the time of incident.)*

---

## 3. External Secrets & Platform Configuration Re-Entry (Non-PostgreSQL Scope)

1. **Supabase Auth Dashboard:** Re-enable Phone OTP provider / Send SMS Hook / TRAI DLT templates, TOTP MFA enrollment & verification, JWT expiry, and Site URL.
2. **Supabase Realtime Publication:** When recovering a post-`#32` state, confirm `supabase_realtime` publishes `public.conversations` only (pre-`#31` Cloud baseline has `0` tables).
3. **Edge Functions & Secrets:** Redeploy `expire-stale-allocations`, `request-account-deletion`, and `reconcile-account-deletions` and set `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY`.
4. **GitHub Actions & Vault:** Update `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` repository secrets in GitHub Actions (and Vault secrets `local_exchange_supabase_url` / `local_exchange_service_role_key` if DB-native cron bridge is used).
5. **Storage Objects & Mobile Build Config:** Restore external Storage objects if later populated; configure `MAPS_API_KEY`, `env.*.local.json`, and offline release keystore (`key.properties` / `*.jks`).

---

## 4. Mandatory Post-Restore Verification Gate Before Cutover

1. `26/26` `public` tables with `26/26` `relrowsecurity = true`.
2. `0` unpinned `SECURITY DEFINER` functions in `public, private`.
3. `30` `supabase_migrations.schema_migrations` rows (`202611270001`–`20261218000000`) matching pre-incident state.
4. `2` `cron.job` entries active (`lex_cleanup_expired_idempotency_keys`, `lex_expire_stale_lifecycle_records`).
5. Domain counts verified (`auth.users=6`, `platform_users=4`, `audit_logs=21`, `storage.buckets=0`, `storage.objects=0` for the Phase 3 baseline).
6. Smoke-test Phone OTP login, RLS cross-user denial, and obtain explicit owner cutover approval before re-pointing live client traffic.
