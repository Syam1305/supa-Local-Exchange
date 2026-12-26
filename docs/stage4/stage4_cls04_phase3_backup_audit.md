# LocalExchange — CLS-04 Phase 3: Production Database Backup Audit

**Date:** 2026-12-26  
**Role:** Senior PostgreSQL Disaster Recovery Engineer & Supabase DBA  
**Workspace:** `C:\Projects\LocalExchange` (`main` @ `e4427f2e623907dcfd273b2d90879f8139680d5c`)  
**Linked Cloud Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `ap-south-1` · `production`)

---

## Final Verdict

**`B. BACKUP VERIFIED — RESTORE PARTIALLY VERIFIED WITH DOCUMENTED LIMITATIONS`**

A fresh, read-only backup of the live production database (`odfnltinkpjwsafvjbon`, PostgreSQL `17.12`, `27,784,883` bytes / `26 MB`, `30` applied migrations) was created outside the Git repository at `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350`, verified by size and SHA-256 checksums, and exercised in a disposable isolated **PostgreSQL 17.12** + **GoTrue v2.199.0** environment. Full `roles` + `schema` + `auth.*` + `public.*` recovery passed with exit code `0` (`2,920 ms`) and `100%` row-count and RLS parity across all `26/26` domain tables (`4` `platform_users`, `21` `audit_logs`, `6` `auth.users`). Limitations arise solely from Supabase CLI `db dump` exclusions (`storage` DDL vs `storage` COPY data, `supabase_migrations`, `cron.job`, `realtime` publication, and non-`-Fc` format without interactive pooler password entry) and absence of Cloud PITR (`pitr_enabled: false`).

---

## 1. Step 1 — Baseline & Cloud Identity Verification

Verified strictly read-only via `supabase` CLI (`v3.6.0`), `supabase backups list`, `supabase migration list --linked`, and `supabase db query --remote --read-only`:

| Check | Verified Value | Status |
|---|---|---|
| Git Branch / HEAD | `main` @ `e4427f2e623907dcfd273b2d90879f8139680d5c` | **PASS** |
| Linked Project Reference | `odfnltinkpjwsafvjbon` (`supabase/.temp/project-ref` + Cloud response) | **PASS** |
| Cloud PostgreSQL Engine | `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` | **PASS** |
| Database Name / Size | `postgres` / `27,784,883` bytes (`26 MB`) | **PASS** |
| Remote Migration Count | `30` applied (`202611270001`–`20261218000000`), `0` drift, `13` pending locally (`#31`–`#43`) | **PASS** |
| Managed Backups / PITR | `pitr_enabled: false`, `backups: null`, `walg_enabled: true`, `region: ap-south-1` | **CONFIRMED** |
| Installed Extensions (`7`) | `pg_cron` `1.6.4`, `pg_stat_statements` `1.11`, `pgcrypto` `1.3`, `plpgsql` `1.0`, `postgis` `3.3.7`, `supabase_vault` `0.3.2`, `uuid-ossp` `1.1` | **PASS** |
| Live Table / Auth Baseline | `public` tables: `26`, `platform_users`: `4`, `auth.users`: `6`, `storage.buckets`: `0`, `storage.objects`: `0`, `vault.secrets`: `0`, `cron.job`: `2` | **PASS** |
| Host Free Disk Space (`C:`) | `6.47 GB` free (`>240x` DB size) | **PASS** |

---

## 2. Step 2 — Backup Method Selection & Trade-Off Analysis

Evaluated per `supabase --help` (`db dump --help`, `backups --help`, `db query --help`) and `--dry-run` inspection:

1. **Supabase Managed Backups / PITR:** Not active (`pitr_enabled: false`, `backups: null`). Cannot be relied upon for self-service point-in-time rollback.
2. **Direct PostgreSQL `pg_dump -Fc`:** Produces compressed `CUSTOM` binary archives including `supabase_migrations.schema_migrations`, `cron.job`, and managed `auth`/`storage`/`realtime` schemas together (previously validated in Stage 4.13B Gate 1 at `C:\LocalExchangeBackups\localexchange_stage413b_gate1_20261220_073301.dump`), **but requires the project's static Cloud Postgres password** (`aws-1-ap-south-1.pooler.supabase.com`), which is intentionally withheld from agent automation.
3. **Supabase CLI Non-Interactive Dump Bundle (`supabase db dump --remote`) + Read-Only Platform Ledger Snapshot (Selected for Autonomous Phase 3 Execution):**
   - Executes cleanly non-interactively via authenticated CLI session role without persisting or prompting for DB passwords.
   - Generates three SQL artifacts: `--role-only` (`roles.sql`), default schema (`schema.sql`), and `--data-only --use-copy` (`data.sql`).
   - **Documented CLI Exclusions (Verified via `--dry-run`):**
     - `schema.sql` (`--schema-only`) excludes `auth`, `storage`, `realtime`, `supabase_migrations`, `cron`, `vault`, `extensions`, `pgsodium`, `supabase_functions`, and `supabase_realtime` publication DDL.
     - `data.sql` (`--data-only`) excludes `supabase_migrations`, `cron`, `vault`, `extensions`, `realtime`, `auth.schema_migrations`, and `storage.migrations`, while **still exporting `auth.*` (`26` tables) and `storage.*` (`9` tables) row COPY blocks**.
     - To close ledger visibility gaps without touching Production, `platform_excluded_metadata.json` was captured via `supabase db query --remote --read-only` recording all `30` `supabase_migrations.schema_migrations` entries and both `cron.job` definitions (`lex_cleanup_expired_idempotency_keys`, `lex_expire_stale_lifecycle_records`).

*(Note: A schema-only dump is never a complete backup. All prior historical backups in `C:\LocalExchangeBackups\` remain preserved untouched.)*

---

## 3. Step 3 & Step 4 — Fresh Cloud Backup Artifacts & Integrity Check

Created cleanly outside the repository at `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350`:

| Artifact File | Size (Bytes) | UTC Timestamp | Exit Code | SHA-256 Checksum | Verified Scope |
|---|---:|---|---:|---|---|
| `roles.sql` | `297` | `2026-12-26T09:14:03Z` | `0` | `25873CEC56A2CC6514E204F420231777F85C03DA818CAA7090CDCDFA89776ECD` | Role statement timeouts (`anon`, `authenticated`, `authenticator`) |
| `schema.sql` | `379,007` | `2026-12-26T09:15:31Z` | `0` | `09BC94A060F16324AEDF4A3DA4C4B1A299A43B242F1C2DC3D2D73C83CB1EB6E3` | `11,902` lines: `private` schema, `26` `public` tables, `57` functions, `17` triggers, `34` RLS policies, `39` indexes |
| `data.sql` | `43,727` | `2026-12-26T09:15:51Z` | `0` | `261DD1F648E1DD4EDC6295E80D375AFC8907060353EB4904527F2D14C7C1A4A7` | `COPY` data for `26` `public.*`, `26` `auth.*`, and `9` `storage.*` tables |
| `platform_excluded_metadata.json` | `8,940` | `2026-12-26T09:16:24Z` | `0` | `9AF2E2724048E85CF159C1D108A5DFE436C6F9094B37BB187775D807446E47D0` | `30` `supabase_migrations.schema_migrations` records & `2` `cron.job` specs |

**Security & Hygiene Confirmation:**
- Zero database passwords, connection strings, API keys, or user PII appear in audit files or shell outputs.
- All SHA-256 digests remained identical before and after isolated restore verification.
- Optional pre-push operator enhancement: If desired immediately before Phase 4 `db push`, the owner may additionally run `C:\LocalExchangeBackups\create_stage413b_gate1_backup.ps1` interactively to obtain a single-file binary `-Fc` archive capturing full Cloud cluster state (including `auth`/`storage`/`supabase_migrations` DDL).
