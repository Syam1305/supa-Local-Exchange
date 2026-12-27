# LocalExchange — CLS-05B: Backup & Disaster Recovery Assessment

**Audit Date:** 2026-12-27  
**Workspace:** `C:\Projects\LocalExchange` (`main` @ `acb0310109c4c63c6af8692367476bc6fa196119`)  
**Supabase Cloud Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `ap-south-1` · PostgreSQL `17.12.0.002`)  
**Assessment Mode:** Strictly **READ-ONLY** (zero PITR activations, zero billing changes, zero dumps created/modified/deleted, zero restores into Cloud, zero Git mutations, zero secrets exposed)

---

## Executive Summary

While **44/44** CLS-04 SQL migrations are live on `odfnltinkpjwsafvjbon` (`28,759,731` bytes / `~27.4 MB`, `29` `public` tables with RLS, `97` pinned `SECURITY DEFINER` functions), **production disaster recovery readiness is currently CRITICAL (`CLS05A-CRIT-01`)**:
- Supabase Cloud PITR and managed automated backups are **disabled** (`walg_enabled: true`, `pitr_enabled: false`, `backups: []`).
- The newest verified Cloud snapshot (`C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350`) captures only the **`#30` pre-CLS-04 baseline** (`2026-12-26T09:13Z`), before migrations `#31`–`#44` were applied.
- All local backups sit unencrypted on a single local drive (`C:\LocalExchangeBackups\`) without off-site redundancy.
- The existing recovery runbook ([stage4_cls04_phase3b_recovery_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase3b_recovery_runbook.md)) targets the pre-CLS-04 `#30` schema and lacks post-`#44` counts, `pg_default_acl` reset, `supabase_realtime_admin` `-Fc` pre-creation, `public.conversations` Realtime restoration, PITR restore steps, and deletion reconciliation.

---

## 1. Current Backup Status & Verified Artifact Inventory

### 1.1 Live Supabase Cloud (`odfnltinkpjwsafvjbon`, Verified `2026-12-27T06:06Z`)
- **Database State:** `postgres`, `28,759,731` bytes (`27.4 MB`), `44` migrations (`202611270001` – `20261226180000`), `29` `public` tables, `27` `auth` tables, `10` `storage` tables, `realtime` publication `["public.conversations"]`, `2` active `pg_cron` jobs, `0` Vault secrets, `7` installed extensions (`pg_cron`, `pg_stat_statements`, `pgcrypto`, `plpgsql`, `postgis`, `supabase_vault`, `uuid-ossp`).
- **Managed Cloud Backups (`supabase backups list`):**
  - `region`: `ap-south-1`
  - `walg_enabled`: `true`
  - `pitr_enabled`: **`false`**
  - `backups`: **`[]`** (zero managed daily or physical snapshots available for self-service rollback)

### 1.2 Local Backup Repository (`C:\LocalExchangeBackups\`, Read-Only Check)
Verified untouched without altering any file:

| Artifact / Folder | Bytes / Files | UTC Modified | Status & Scope |
|---|---:|---|---|
| `localexchange_cloud_pre_cls04_20261226_091350\` | `4` files (`431,971` B) | `2026-12-26T09:16:19Z` | **Latest DB Snapshot (Pre-CLS-04 `#30` ONLY)** |
| `localexchange_stage4_safety_20261221_210913\` | `209` files | `2026-12-21T15:42:57Z` | Stage 4 Git working-tree safety backup |
| `localexchange_stage413b_gate1_20261220_073301.dump` | `1,564,378` B | `2026-12-20T07:36:02Z` | Pre-4.13B custom-format (`-Fc`) full archive (`#30`) |
| `create_stage413b_gate1_backup.ps1` | `6,296` B | `2026-12-20T07:28:01Z` | Interactive Docker `pg_dump -Fc` helper (`PGSSLMODE=require`) |
| `create_stage4_5_backup.ps1` | `7,477` B | `2026-12-18T15:49:47Z` | Prior Stage 4.5 backup script |
| `localexchange_cloud_pre_stage4_5_20261218_*.dump` (`x4`) | `~1.40 MB` each | `2026-12-18` | Historical pre-4.5 snapshots |
| `localexchange_cloud_pre_stage4_44_20261211_072755.dump` | `764,577` B | `2026-12-11` | Historical pre-4.44 snapshot |
| `localexchange_pre_stage4_35_20261209_115802.dump` | `1,038,408` B | `2026-12-09` | Historical pre-4.35 snapshot |
| `localexchange_cloud_pre_stage4_20261207_153441.dump` | `387,174` B | `2026-12-07` | Early pre-Stage-4 snapshot (`..._153331.dump` is a `0`-byte failed artifact) |
| `config.toml.pre_stage4_45_m6_d_20261216_180947.bak` | `952` B | `2026-12-04` | Pre-M6-D `config.toml` backup |

### 1.3 Verified SHA-256 Checksums (`localexchange_cloud_pre_cls04_20261226_091350`)
Recomputed live on `2026-12-27` — 100% match with CLS-04 Phase 3/3B/4B/5 manifests:

| File | Bytes | Verified SHA-256 |
|---|---:|---|
| `roles.sql` | `297` | `25873CEC56A2CC6514E204F420231777F85C03DA818CAA7090CDCDFA89776ECD` |
| `schema.sql` | `379,007` | `09BC94A060F16324AEDF4A3DA4C4B1A299A43B242F1C2DC3D2D73C83CB1EB6E3` |
| `data.sql` | `43,727` | `261DD1F648E1DD4EDC6295E80D375AFC8907060353EB4904527F2D14C7C1A4A7` |
| `platform_excluded_metadata.json` | `8,940` | `9AF2E2724048E85CF159C1D108A5DFE436C6F9094B37BB187775D807446E47D0` |

---

## 2. Identified Backup & Disaster Recovery Gaps

| Gap ID | Severity | Description | Impact |
|---|---|---|---|
| **GAP-DR-01** | **CRITICAL** | **No Post-Migration-#44 Cloud Snapshot.** Existing snapshot captures `#30`; migrations `#31`–`#44` (chat lockdown, trust/blocking/reporting, moderator hardening, account deletion, admin reports triage, phone verification hardening) are unbacked-up. | Rolling back from a post-CLS-04 incident would drop `#31`–`#44` schema/state. |
| **GAP-DR-02** | **CRITICAL** | **Cloud PITR & Managed Daily Backups Disabled (`pitr_enabled: false`, `backups: []`).** `odfnltinkpjwsafvjbon` has zero managed physical backups or WAL recovery points. | Zero automated point-in-time rollback capability; high RPO (`unbounded` since `2026-12-26T09:13Z`). |
| **GAP-DR-03** | **HIGH** | **Unencrypted Single-Host Local Backup Storage.** All `.dump`/`.sql` files reside unencrypted on one local `C:` drive (`~6 GB` free headroom noted in Phase 3) with zero off-site geo-redundant storage. | Drive failure, ransomware, or laptop theft destroys backups or exposes plaintext `auth.users`/PII dumps once live users register. |
| **GAP-DR-04** | **HIGH** | **Non-Atomic Multi-File CLI Dumps.** `supabase db dump` runs `--role-only`, `--schema-only`, and `--data-only` separately, risking snapshot skew across `auth.users` <-> `public.platform_users` <-> `account_deletion_requests` under live traffic. | Inconsistent cross-schema state if restored from a busy production CLI dump without single-transaction `pg_dump -Fc` or PITR. |
| **GAP-DR-05** | **HIGH** | **External / Non-DB Assets Excluded From SQL Dumps.** Auth SMS/TOTP Dashboard settings, Edge Functions + secrets, GitHub Actions secrets, Vault secrets (`0`), `env.*.local.json`, restricted Google Maps keys, and `C:\LocalExchangeSigning\localexchange-upload.jks` are absent from Postgres dumps. | Incomplete service recovery even if Postgres restores 100%. |
| **GAP-DR-06** | **MEDIUM** | **No Recurring Automated Restore Verification Cadence & Stale Pre-`#44` Runbook.** Restore drills ran manually for Stage 4.13B and CLS-04 Phase 3B, and `stage4_cls04_phase3b_recovery_runbook.md` has not been updated to `#44`. | Silent backup drift or operator errors during an actual outage. |

---

## 3. Supabase Cloud Backup / PITR Capabilities, Retention & Cost Dependencies

| Supabase Tier / Option | Backup Mechanism | Retention Window | Effective RPO | Monthly Cost (USD) | Notes & Trade-offs |
|---|---|---|---:|---:|---|
| **Free Tier** | Manual CLI / `pg_dump` only (`backups: []`) | `0` managed | Manual only | `$0` | Unacceptable for production: 0 managed backups + 7-day inactivity pause risk. |
| **Pro Plan Base** | Daily automated physical backups | **7 days** | `<= 24 hours` | **`$25/mo`** (+ compute) | Good baseline for staging or low-volume closed pilot, **insufficient** alone for real financial-coordination disputes/deletions. |
| **Pro Plan + 7-Day PITR** | Continuous WAL archiving (`walg` + second-level `backups restore`) | **7 days** | **`<= 1 minute` (seconds)** | **`$25/mo` + `~$100/mo`** (`$0.137/hr`) | **Recommended Production MVP Minimum.** Replaces daily backups with continuous PITR; PITR is per-project and excluded from Spend Cap. |
| **Pro Plan + 14-Day PITR** | Continuous WAL archiving | **14 days** | **`<= 1 minute` (seconds)** | **`$25/mo` + `~$200/mo`** (`$0.274/hr`) | Recommended post-launch when dispute/chargeback or deletion investigations span 1–2 weeks. |
| **Pro Plan + 28-Day PITR** | Continuous WAL archiving | **28 days** | **`<= 1 minute` (seconds)** | **`$25/mo` + `~$400/mo`** (`$0.55/hr`) | High-compliance retention window. |
| **Team / Enterprise** | Team (`14-day` daily) / Enterprise (`30-day` daily) + PITR add-on | `14–30 days` | Daily or PITR | Team `$599/mo` base | Overkill at current MVP scale unless SSO/SOC2/SLA org features are required. |

*(Reference: Supabase official backup/PITR billing model and [COST_ESTIMATES.md](file:///C:/Projects/LocalExchange/docs/research/COST_ESTIMATES.md).)*

---

## 4. Recommended RPO & RTO Targets

| Environment / Lifecycle Phase | Recommended RPO | Recommended RTO | Primary Recovery Mechanism |
|---|---|---|---|
| **Pre-Launch / Staging (`odfnltinkpjwsafvjbon`, 0 GA users)** | `<= 24 hours` (plus mandatory pre/post-migration snapshot) | `<= 4 hours` | Encrypted `pg_dump -Fc` + Phase 3B/CLS-05B rebuild into fresh container/project. |
| **Closed Pilot (`<= 1,000` MAU, Pro Plan)** | `<= 24 hours` (Pro Daily) or **`<= 1 minute` (7-day PITR preferred)** | `<= 2 hours` | Supabase PITR / Pro daily restore + secondary `-Fc` backup verification. |
| **Public Production MVP (`> 1,000` MAU)** | **`<= 1 minute` (seconds-level via 7-day -> 14-day PITR)** | **`<= 60 minutes`** (in-place Cloud PITR) / **`<= 4 hours`** (new project DR cutover) | Supabase Cloud WAL-G PITR + encrypted off-site weekly/pre-migration `pg_dump -Fc`. |

**Rationale:** Because LocalExchange coordinates offline Cash <-> UPI exchanges, enforces immutable `audit_logs`, locks `match_allocations`, and orchestrates two-phase `account_deletion_requests` (`anonymized_pending_auth` synced with GoTrue `auth.users`), losing up to 24 hours of transactions creates orphaned deletions, missing dispute evidence, and broken counterparty expectations.

---

## 5. Recovery Architecture & Post-Migration-#44 Backup Procedure

### 5.1 Defense-in-Depth Backup Architecture
1. **Tier 1 — Managed Supabase Cloud PITR (Primary Recovery):**
   - Enable Pro + 7-day PITR on the production Supabase project (`pitr_enabled: true`).
   - Supports `supabase backups restore --timestamp <UTC>` or Dashboard timestamp recovery across `auth`, `public`, `private`, `storage`, `cron`, `vault`, and `supabase_migrations` transactionally.
2. **Tier 2 — Sovereign Encrypted Logical Archive (Portability & Ransomware/Org-Lockout Protection):**
   - Weekly scheduled + mandatory **pre/post-migration** single-transaction `pg_dump -Fc` (`--lock-wait-timeout=15000`, `PGSSLMODE=require`, `postgres:17.12.0.002`) — extends [create_stage413b_gate1_backup.ps1](file:///C:/LocalExchangeBackups/create_stage413b_gate1_backup.ps1) with:
     1. Zero-byte & minimum-size guard (`> 10 KB`) + immediate `pg_restore --list` verification.
     2. Companion read-only metadata JSON capturing `supabase_migrations.schema_migrations` (`44` rows), `cron.job`, `pg_publication_tables`, and aggregate row counts (zero PII).
     3. Generating a `.sha256` checksum manifest sidecar.
     4. Encrypting `.dump` + metadata using an offline/KMS-managed key (e.g., `age` / GPG / AES-256) before writing/syncing an off-site copy (separate cloud bucket/vault outside the developer workstation and Git).
3. **Tier 3 — Non-Database Asset Escrow (Git + Offline Vault):**
   - **In Git (`main`):** All `44` SQL migrations, `3` Edge Functions, `.github/workflows/reconcile_account_deletions.yml`, Flutter app (`EnvConfig` schema, `AndroidManifest.xml`), and recovery runbooks.
   - **Encrypted Offline Vault / Password Manager:** `C:\LocalExchangeSigning\localexchange-upload.jks` + alias/passwords, `MAPS_API_KEY_RELEASE`, Twilio/TRAI DLT entity/header/template IDs, `SUPABASE_SERVICE_ROLE_KEY`, GitHub Actions secret inventory, and production `--dart-define` env config.

---

## 6. Isolated Post-Migration-#44 Restore-Testing Procedure

Execute inside an isolated Docker stack (`postgres:17.12.0.002` + `gotrue:v2.199.0` + `storage-api:v1.103.0`, bridge network only, zero host port bindings or loopback only):

1. **Preflight Integrity:** Recompute SHA-256 on encrypted/raw archive, decrypt into ephemeral `/tmp` container volume, verify `pg_restore --list` (`> 1,700` TOC entries for `-Fc`).
2. **Database Bootstrap:**
   - Start `postgres:17.12.0.002` with `-c cron.database_name=<target_db>`.
   - Initialize `gotrue:v2.199.0` and `storage-api:v1.103.0` schemas against `<target_db>`.
   - **If restoring `-Fc` archive:** Execute `CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN;` before `pg_restore`.
   - **If restoring CLI `roles.sql`/`schema.sql`/`data.sql` bundle:** Clear default `public` ACLs (`ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated;`) before applying `schema.sql`, then apply `roles.sql` -> `schema.sql` -> `data.sql`, reconstruct `supabase_migrations.schema_migrations` (`44` rows) & `2` `cron.job`s, and run `ALTER PUBLICATION supabase_realtime ADD TABLE public.conversations;`.
3. **Post-Restore Verification Suite:**
   - Execute [stage4_cls04_phase4b_post_deployment_validation.sql](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql) read-only and assert:
     - `44/44` `schema_migrations` (`202611270001`..`20261226180000` incl. `20261226132352`).
     - `29/29` `public` tables with `relrowsecurity = true`.
     - `97` `SECURITY DEFINER` functions with `0` unpinned `search_path`.
     - `public.messages` revoked from `anon`/`authenticated`; `supabase_realtime` publishes `["public.conversations"]` only.
     - `14/14` Edge/Lifecycle RPC contracts matched; `2/2` active `pg_cron` jobs.
   - Run `supabase/tests/*.sql` (`28` rollback-isolated SQL regression suites) and verify aggregate row-count parity without printing PII.
4. **Teardown & Evidence Log:** Destroy all temporary containers/networks/volumes (`0` remaining) and record restore drill duration (verifying actual RTO within target) + SHA-256 + pass/fail matrix.

---

## 7. Review of Existing Recovery Runbook & Missing Recovery Steps

Reviewed [stage4_cls04_phase3b_recovery_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase3b_recovery_runbook.md) (written at `#30` pre-CLS-04) alongside [stage4_cls04_phase4b_deployment_rehearsal.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_deployment_rehearsal.md) and [stage4_13_b_gate1_restore_verification_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_13_b_gate1_restore_verification_report.md).

### Missing / Outdated Steps Identified (`8` Gaps)
1. **Outdated `#30` Baseline Counts (`Steps 3 & 4`):** Still asserts `30` migrations (`max=20261218000000`), `26` `public` tables, and `57` functions instead of post-CLS-04 **`44` migrations (`202611270001`–`20261226180000` incl. `20261226132352`), `29` `public` tables, and `97` `SECURITY DEFINER` functions**.
2. **Missing `pg_default_acl` Reset Prior to CLI `schema.sql`:** Phase 4B discovered that without clearing initdb `pg_default_acl` in `public` before restoring `schema.sql`, newly created tables (`user_reports`) falsely inherit `authenticated` write privileges. Runbook omits this critical step.
3. **Missing `supabase_realtime_admin` Role Step for `pg_dump -Fc` Restores:** Gate 1 established `CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN;` is required for `0`-error `-Fc` restores into `postgres:17.12.0.002`.
4. **Missing `supabase_realtime` Publication Step for `public.conversations`:** CLI `db dump` strips Realtime publications; post-`#32` recovery must explicitly restore `public.conversations` (while keeping `public.messages` excluded).
5. **No Cloud PITR Recovery Workflow:** Zero instructions for executing/validating `supabase backups restore`, freezing client writes / GitHub Actions first, or handling partial-window rollback.
6. **No Post-Restore Account Deletion Auth Reconciliation (`DEF-02`):** After restoring a snapshot or PITR timestamp, any in-flight `anonymized_pending_auth` rows in `public.account_deletion_requests` require invoking `reconcile-account-deletions` so GoTrue `auth.users` matches DB state.
7. **No Backup Encryption, Off-Site Replication, or Artifact Hygiene:** Fails to clean historical empty files (e.g. `20261207_153331.dump`, `0` bytes), enforce passphrase/KMS encryption, or replicate backups off the local drive.
8. **Missing Android Keystore Escrow & Client Cutover Verification:** Lacks verification of `C:\LocalExchangeSigning\localexchange-upload.jks` escrow and release endpoint cutover if restoring into a replacement Supabase project.

---

## 8. Backup Schedule & Verification Process

| Cadence / Trigger | Method | Retention | Storage Location | Automated Verification |
|---|---|---|---|---|
| **Continuous (Production)** | Supabase Cloud WAL-G PITR | `7 days` MVP (`14 days` Growth) | Supabase Managed (`ap-south-1`) | Dashboard PITR health monitor + monthly restore test |
| **Every Pre-Migration (`#45+`)** | Interactive/CI `pg_dump -Fc` + metadata JSON | Keep last `10` migration checkpoints | Encrypted local vault + off-site object storage | Mandatory `pg_restore --list` + SHA-256 sidecar before `db push` |
| **Weekly (Scheduled)** | Encrypted `pg_dump -Fc` (single-transaction) | `4` weekly + `3` monthly snapshots | Encrypted off-site object storage | `pg_restore --list` + size > baseline check + SHA-256 |
| **Monthly & Post-Major-Release Drill** | Full Isolated PG `17.12` Docker Restore Test | Drill reports committed to `docs/` | Ephemeral Docker container -> destroyed | `phase4b_post_deployment_validation.sql` + `28/28` SQL suites + aggregate count parity + RTO timing |

---

## 9. Security Considerations

- **PII & Auth Confidentiality:** Production database backups include phone numbers (`auth.users.phone`), staff institutional emails (`auth.users.email`), profiles, exchange coordinates, disputes, and messages — **every off-Cloud `.dump`/`.sql` copy MUST be encrypted at rest** (`age`/GPG/AES-256) and stored with least-privilege ACLs, never inside Git.
- **Credential Hygiene:** Never pass Postgres passwords on command lines or environment files persisted to disk (`create_stage413b_gate1_backup.ps1`'s ephemeral `0600` `.pgpass` overwrite + cleanup pattern should be preserved).
- **Restore Role Least Privilege:** Any pre-created `supabase_realtime_admin` in isolated test containers must keep `NOINHERIT NOLOGIN NOSUPERUSER`; verify `anon`/`authenticated` hold `0` `private` grants and `0` `public.messages` grants post-restore using `phase4b_post_deployment_validation.sql`.

---

## 10. Required Authorizations & Implementation Sequence

### Explicit Owner Authorizations Required Before Execution
1. **Plan / Billing Upgrade Authorization:** Approve Supabase Pro (`$25/mo`) + **7-day PITR (`~$100/mo`)** (or confirm staging vs dedicated production project topology first).
2. **Production Post-`#44` Snapshot Authorization:** Authorize executing one manual/scripted `pg_dump -Fc` (`postgres` password entry by owner) + encrypted off-site upload.
3. **Off-Site Storage & Encryption Key Custody Approval:** Approve encrypted backup bucket/vault destination and key escrow location.
4. **Runbook & Script Update Authorization:** Authorize committing an updated `cls05b_recovery_runbook` / hardened backup script to `C:\Projects\LocalExchange` + `C:\LocalExchangeBackups`.

### Ordered Implementation Sequence (For CLS-05B Execution Phase Upon Approval)
1. **Step 1 (Decision):** Confirm whether `odfnltinkpjwsafvjbon` remains staging with a new dedicated prod project created, or is purged & promoted as production (`CLS05A-LOW-01`).
2. **Step 2 (Immediate Snapshot — Read-Only):** Capture a verified post-CLS-04 (`44/44`) `pg_dump -Fc` snapshot + companion metadata JSON (`schema_migrations`, `cron.job`, `pg_publication_tables`) + SHA-256 manifest, encrypted & copied off-site.
3. **Step 3 (Cloud Protection):** Enable Supabase Pro + **7-day PITR** (`pitr_enabled: true`) on the target production project and verify via `supabase backups list`.
4. **Step 4 (Isolated Drill):** Run the Section 6 post-`#44` isolated PG `17.12` + GoTrue + Storage-API restore drill using the new snapshot (`exit=0`, `44/44` ledger, `29/29` RLS, `97/97` SecDef, `28/28` SQL suites, RTO recorded).
5. **Step 5 (Runbook & Key Escrow Closure):** Replace outdated `#30` references with an updated post-`#44` recovery runbook (`pg_default_acl` reset, `supabase_realtime_admin`, `public.conversations` publication, PITR steps, deletion auth reconcile), confirm offline escrow of `localexchange-upload.jks` + secrets, and remove obsolete empty `0`-byte dump artifacts if approved.
