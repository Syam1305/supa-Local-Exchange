# LocalExchange — CLS-05B.3: Isolated Restore Drill Plan Technical & Safety Review

**Review Date:** 2026-12-27  
**Role:** Senior PostgreSQL Disaster Recovery Engineer & Supabase Infrastructure Architect  
**Authoritative Repository:** `C:\Projects\LocalExchange` (`main` @ `acb0310109c4c63c6af8692367476bc6fa196119`)  
**Review Mode:** Strictly **READ-ONLY** *(No restore executed, no Docker containers started/stopped/removed, no databases created, no decryption run, no Cloud connections, no backup/code/Git mutations)*  
**Target Plan Reviewed:** [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md)  
**Verified Backup Package:** `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227`  

---

## Final Verdict

**`APPROVED AFTER CORRECTIONS`**

The isolated PostgreSQL `17.12` backup artifact (`localexchange_cloud_post_cls04_20261227.dump.enc` + `roles.sql.enc`), `LEXENCv1` `-DecryptOnly` path, cached local Supabase Docker images, and overall restore-and-validate architecture are fundamentally sound. **However, [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) must NOT be executed verbatim until the 9 mandatory technical, isolation, validation, and cleanup corrections in Section 4 are applied.** Most critically, restoring the full `-Fc` dump into `postgres:17.12.0.002`'s pre-initialized `postgres` database without creating an empty target database will cause object-collision failures across `auth`, `storage`, `realtime`, `cron`, and `extensions`; silently patching `supabase_realtime` mid-verification would mask backup defects; `verify_stage4_13_a_fixtures.sql` is known to assert `0` post-`ROLLBACK` rows (`27/28`, not `28/28`, on populated Cloud backups); `Remove-FileSecurely` is not an exported shell command; and external non-PostgreSQL recovery steps were omitted despite being cross-referenced from [cls05b2_independent_backup_verification.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_independent_backup_verification.md).

---

## 1. Inspected Files & Baseline Evidence

| Artifact | Purpose & Observed Facts |
|---|---|
| [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) | `82` lines; defines `lex_cls05b2_drill_net`, `lex_cls05b2_drill_pg17` (`postgres:17.12.0.002`), optional companion images, `-DecryptOnly` step, `supabase_realtime_admin` pre-creation, `pg_restore` into `-d postgres`, post-restore checks, and cleanup. |
| [cls05b2_independent_backup_verification.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_independent_backup_verification.md) | `93` lines; confirms `SHA-256` parity (`DA7A3507...B8B60BC13`, `B0D46359...529C981`), no-BOM UTF-8 `backup_manifest.json` & `SHA256SUMS.txt` (`sha256sum -c` exit `0`), `LEXENCv1` header alignment, untouched prior `#30` backup, and `4` cached Docker images. Explicitly delegates external dependency tracking/recovery to `cls05b2_isolated_restore_drill_plan.md`. |
| [cls05b2_restore_readiness_report.json](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_restore_readiness_report.json) | `113` lines; verdict `READY_FOR_AUTHORIZED_DRILL_CONDITIONAL`, baseline PG `17.12`, `44` migrations (`max = 20261226180000`), `29` `public` tables, manifest `plaintext_bytes` (`2,043,967` & `6,173`), `pg_restore_toc_entries = 1892`. |
| [cls05b2_1_decrypt_only_security_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_1_decrypt_only_security_review.md) | `149` lines; `14/14` security checks `PASS` (`APPROVED FOR OPERATOR EXECUTION`) confirming `-DecryptOnly` exits cleanly at `L697` with zero Cloud/Docker/DB calls, constant-time `HMAC-SHA256` before plaintext writes, single-SID NTFS ACLs, and secure wipe on failure. |
| [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) | `987` lines; `L141-169` defines `Remove-FileSecurely` internally; `L678-697` handles `-DecryptOnly`; `L937-945` parses `pg_restore --list` stdout (`$_ -notmatch '^;' -and $_.Trim() -ne ''`) yielding `1,892`. |
| [backup_manifest.json](file:///C:/LocalExchangeBackups/localexchange_cloud_post_cls04_20261227/backup_manifest.json) | Verified `project_ref = odfnltinkpjwsafvjbon`, `database_version = 17.12`, `migration_count = 44`, `latest_migration = 20261226180000`, `public_tables_count = 29`, `2` active `cron_jobs`, `realtime_publications = ["public.conversations"]`, `decryption_verified = true`, `pg_restore_list_exit_code = 0`, `pg_restore_toc_entries = 1892`. |
| [stage4_cls04_phase4b_post_deployment_validation.sql](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql) | `241` lines; `11` read-only `SELECT` assertions (`44` migrations incl. `20261226132352`, `29/29` RLS, `97` SecDef in `public`+`private`, `messages`/`user_reports`/`submit_user_report` locks, strict `provision_user()`, aggregate counts, `supabase_realtime`, `5` UTC RPCs, `2` `cron.job`s, `14` RPC contracts). Emits result sets without throwing SQL exceptions on mismatch. |
| Supporting Stage 4 Precedents & Test Suites | [stage4_7_postgresql_restore_error_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_7_postgresql_restore_error_remediation_report.md), [stage4_13_b_gate1_restore_verification_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_13_b_gate1_restore_verification_report.md), [stage4_cls04_phase4b_deployment_rehearsal.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_deployment_rehearsal.md), [stage4_cls04_phase4b_release_authorization_checklist.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_release_authorization_checklist.md), [verify_stage4_13_a_fixtures.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql). |

---

## 2. Investigation: Capture Manifest (`1,892`) vs. Independent `pg_restore --list` (`1,907`)

### Conclusion
**Confirmed counting-convention difference caused by `15` `;`-prefixed `PrintTOCSummary` header/comment lines — NOT an archive corruption, truncation, or missing-object discrepancy.**

### Evidence & Mathematical Verification
1. **How the Capture Manifest Computed `1,892`:**  
   In [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1#L937-L945), the capture script split `pg_restore --list` stdout on `\r?\n` and explicitly filtered out comment lines (`^;`) and blank/trailing-newline lines:
   ```powershell
   $tocLines = @($tocRes.Stdout -split "\r?\n")
   $tocCount = ($tocLines | Where-Object { $_ -notmatch '^;' -and $_.Trim() -ne '' }).Count
   ```
   That yielded `$tocCount = 1892` (stored as `pg_restore_toc_entries: 1892` in `backup_manifest.json`).
2. **How PostgreSQL 17 `pg_restore --list` Produces `1,907` Lines:**  
   In PostgreSQL `17.12` (`src/bin/pg_dump/pg_backup_archiver.c`, `PrintTOCSummary()`), `pg_restore --list` always prepends a **`15`-line `;`-prefixed metadata header block** before printing the active TOC entries:
   - Line 1: `;`
   - Line 2: `; Archive created at <timestamp>`
   - Line 3: `; dbname: <dbname>`
   - Line 4: `; TOC Entries: <internal_count>`
   - Line 5: `; Compression: <level>`
   - Line 6: `; Dump Version: <version>`
   - Line 7: `; Format: CUSTOM`
   - Line 8: `; Integer: 4 bytes`
   - Line 9: `; Offset: 8 bytes`
   - Line 10: `; Dumped from database version: <version>`
   - Line 11: `; Dumped by pg_dump version: <version>`
   - Line 12: `;`
   - Line 13: `;`
   - Line 14: `; Selected TOC Entries:`
   - Line 15: `;`
   *(Followed by the `1,892` non-`;` printed TOC entry lines; without `-v`, no commented-out TOC entries are printed.)*
3. **Exact Reconciliation:**
   $$\text{1,892 non-comment TOC entry lines} + \text{15 header/comment lines} = \text{1,907 total output lines}$$
4. **Distinction from Internal Header Counter (`; TOC Entries:`):**  
   As previously observed in [stage4_6_postgresql_17_full_restore_validation_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_6_postgresql_17_full_restore_validation_report.md) (`1,714` printed entries vs. `; TOC Entries: 1721`), the `; TOC Entries:` integer printed on header line 4 also includes internal `SECTION_NONE` / `REQ_SPECIAL` entries (such as `ENCODING`, `STDSTRINGS`, `SEARCHPATH`) that `pg_restore --list` without `-v` does not emit as entry lines. During the authorized drill, confirm both:
   - `($lines | Where-Object { $_ -match '^;' }).Count -eq 15`
   - `($lines | Where-Object { $_ -notmatch '^;' -and $_.Trim() -ne '' }).Count -eq 1892`

---

## 3. Requirement-by-Requirement Review Matrix (`17` Requirements + Pre-Drill Status)

*(Only statuses `PASS`, `FAIL`, and `BLOCKED` are assigned.)*

| # | Review Requirement | Status | Findings & Concrete Evidence |
|---:|---|---|---|
| **1** | Complete isolation from Supabase Cloud | **FAIL** | Plan names disposable local Docker resources and uses `-DecryptOnly` (verified safe in `cls05b2_1_decrypt_only_security_review.md`), **but** omits `docker network create --internal` (leaving container outbound NAT open), omits `HostConfig.PortBindings` inspection, and omits explicit prohibition against loading `env.cloud.local.json`, `env.staging.local.json`, `supabase/.temp/`, or `supabase --linked`/`--remote` CLI commands. |
| **2** | Separate local Docker network & dedicated containers | **PASS** | Defines unique `lex_cls05b2_drill_net` and `lex_cls05b2_drill_pg17` (`postgres:17.12.0.002`) plus optional `gotrue:v2.199.0`, `storage-api:v1.103.0`, `postgrest:v16.6`, separate from live `supabase_*_local_exchange` and stopped `lex_stg_p3_*` workloads. *(Correction needed: define explicit names for optional companion containers and volume `lex_cls05b2_drill_pgvol`, plus preflight collision checks.)* |
| **3** | No production credentials or secrets in commands or logs | **PASS** | Plan collects passphrase strictly interactively via `Read-Host -AsSecureString` inside `-DecryptOnly`, uses ACL-locked `$drillTmp`, forbids printing `roles.sql` sensitive attributes, and prints aggregate counts only (no PII). *(Correction needed: generate an ephemeral CSPRNG password/JWT secret inside `$drillTmp` env files for local drill containers instead of inline CLI secrets, and capture `pg_restore -v` logs inside `$drillTmp` so logs are scrubbed/wiped.)* |
| **4** | Correct PostgreSQL `17.12` environment | **PASS** | Plan pins `public.ecr.aws/supabase/postgres:17.12.0.002`, matching `backup_manifest.json` (`17.12`) and isolating away from `supabase/config.toml` (`major_version = 15`). *(Correction needed: add pre-restore `SELECT version(), current_setting('server_version_num');` assertion expecting `17.12` / `170012`.)* |
| **5** | Correct role creation & filtering of Supabase-managed roles | **FAIL** *(+ **BLOCKED** for raw `roles.sql` content inspection)* | Plan instructs *"derive a filtered non-superuser OSS role script"* without providing an explicit allowlist/denylist, idempotent `IF NOT EXISTS` wrapper, or protection against `postgres` / `supabase_admin` attribute conflicts from `pg_dumpall --roles-only --no-role-passwords` (`6,173` B). Exact role statements inside `roles.sql.enc` remain **BLOCKED** from inspection in this read-only session because decryption is prohibited. |
| **6** | Safe restoration of the custom-format PostgreSQL dump | **FAIL** | Plan executes `pg_restore -U supabase_admin -d postgres --no-tablespaces -v ...` directly into `postgres:17.12.0.002`'s pre-initialized `postgres` database without `--clean --if-exists` or creating an empty target DB (`CREATE DATABASE lex_cls05b2_restore_db TEMPLATE template0;`), causing object/migration collisions across `auth`, `storage`, `realtime`, `cron`, and `extensions`. It also omits `--exit-on-error` and tolerates vague "non-fatal managed-role notices" instead of enforcing Stage 4.13B Gate 1's `exit 0`, `0` errors, `0` warnings standard (without `--no-owner` or `--no-acl`). |
| **7** | Correct handling of Auth and Storage schemas | **FAIL** | Plan correctly notes not to run `gotrue`/`storage-api` migrations before `-Fc` `pg_restore`, **but** targets `-d postgres` where `postgres:17.12.0.002` `initdb` already pre-creates `auth` (`27` tables) and `storage` (`10` tables). Also omits DB target routing, isolated password alignment (`supabase_auth_admin`, `supabase_storage_admin`, `authenticator` omitted by `--no-role-passwords`), and post-restore `auth.*` / `storage.*` table-count verification when attaching companion containers after restore. |
| **8** | Required Supabase extensions & initialization | **FAIL** | Plan relies implicitly on `postgres:17.12.0.002` without verifying `shared_preload_libraries`, without using a clean empty DB (causing `CREATE EXTENSION` collisions in `postgres`), and without post-restore verification of all `7` expected Cloud extensions (`pg_cron 1.6.4`, `pg_stat_statements 1.11`, `pgcrypto 1.3`, `plpgsql 1.0`, `postgis 3.3.7`, `supabase_vault 0.3.2`, `uuid-ossp 1.1`) and PostGIS SRID `4326` spatial columns/GIST index. |
| **9** | `supabase_realtime_admin` role handling | **PASS** | Correctly specifies pre-creating `CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN;` per Stage 4.7 and Stage 4.13B Gate 1. *(Correction needed: wrap in `IF NOT EXISTS` `DO` block so filtered `roles.sql` cannot collide, and add post-restore `pg_roles` + `role_table_grants` `0`-grant verification.)* |
| **10** | `pg_default_acl` and privilege verification | **FAIL** | Plan's reset runs only `ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated;`, omitting `ROLE supabase_admin`, `PUBLIC`, `ON FUNCTIONS`, and `ON SEQUENCES` (documented as required in [stage4_cls04_phase4b_release_authorization_checklist.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_release_authorization_checklist.md#L114-L121)). Plan also omits post-restore queries checking `pg_default_acl`, `public.user_reports` `relacl` (`auth_ins/upd/del=false`), `public.user_blocks` / `public.account_deletion_worker_leases` client revocations, `0` `anon` table grants, and `0` PG 17 `MAINTAIN` privileges. |
| **11** | RLS policies and `SECURITY DEFINER` verification | **PASS** | Plan executes [stage4_cls04_phase4b_post_deployment_validation.sql](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql) covering `29/29` RLS, `97/97` pinned `SECURITY DEFINER` (`86` `public`, `11` `private`, `0` defects), `messages`/`submit_user_report` revocations, strict `provision_user()`, and `14/14` RPC contracts. *(Correction needed: assert exact query outputs programmatically because the `.sql` file runs `SELECT` statements that exit `0` even on mismatches, and assert `4` immutability triggers + `5/5` CLS-02 `TimeZone=UTC` RPCs.)* |
| **12** | Realtime publication verification (`public.conversations` included, `public.messages` excluded) | **FAIL** | Section 4 Step 2 instructs `(if missing, run ALTER PUBLICATION supabase_realtime ADD TABLE public.conversations; and re-verify public.messages is absent)`. Modifying `supabase_realtime` during verification masks backup/restore defects and invalidates drill proof; any deviation from strictly `["public.conversations"]` immediately after `pg_restore` must fail the drill. |
| **13** | Cron configuration and `cron.database_name` | **FAIL** | Plan pairs `-c cron.database_name=postgres` with the colliding `postgres` database instead of a clean target DB (`-c cron.database_name=lex_cls05b2_restore_db`), and omits asserting `cron.job.database` semantics and verifying `pg_cron` cannot dispatch external `pg_net` traffic (`--internal` network + `vault.secrets = 0`). |
| **14** | Validation of all `44` migrations & `29` `public` tables | **FAIL** | Plan checks `44/44` migrations (`max = 20261226180000` incl. `#41` `20261226132352`) and `29/29` tables, **but** wrongly requires `28 / 28` `supabase/tests/*.sql` pass against the restored Cloud DB. Directly inspected [verify_stage4_13_a_fixtures.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql#L702-L726) and [stage4_cls04_phase4b_deployment_rehearsal.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_deployment_rehearsal.md) prove `verify_stage4_13_a_fixtures.sql` asserts `0|0|...|0` rows after `ROLLBACK`, failing on populated Cloud snapshots (`27/28` pass; its `24` inner assertions pass inside the transaction). Plan also implies wrapping self-transactional `.sql` suites in `psql -1` and omits exact pre-drill aggregate row baseline numbers. |
| **15** | Safe handling of failed restores and partial containers | **FAIL** | Plan lacks `try { ... } finally { ... }` teardown on abort/failure, leaves `--exit-on-error` off `pg_restore`, and specifies no procedure to prevent reusing partial containers/DBs or leaving plaintext `$drillTmp` files behind after a failed step. |
| **16** | Cleanup without touching original backup or existing Docker workloads | **FAIL** | Cleanup specifies calling `Remove-FileSecurely`, which is an internal function scoped inside `cls05b1_capture_post44_backup.ps1` (`L141-169`) and throws `CommandNotFoundException` in a standalone PowerShell shell. Also omits explicit verification that `supabase_*_local_exchange`, `lex_stg_p3_*`, and native PG 18 remain untouched and `$drillTmp` no longer exists. |
| **17** | Recovery of external dependencies excluded from PostgreSQL dumps | **FAIL** | Despite [cls05b2_independent_backup_verification.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_independent_backup_verification.md) explicitly stating external dependencies must be tracked/restored per `cls05b2_isolated_restore_drill_plan.md`, the drill plan omits all external non-Postgres dependencies (Cloud PITR, Auth SMS/TRAI DLT/`test_otp` removal/`site_url`/TOTP MFA, `3` Edge Functions + secrets, GitHub Actions secrets, Vault secrets, Storage objects, `env.*.local.json`, restricted `MAPS_API_KEY_RELEASE`, `C:\LocalExchangeSigning\localexchange-upload.jks`, and post-recovery `reconcile-account-deletions`). |

### Pre-Drill Offline Verification Status Summary
- **Backup Artifact SHA-256 & No-BOM `sha256sum -c`:** **`PASS`** (per `cls05b2_independent_backup_verification.md`)
- **`-DecryptOnly` Security Audit (`14/14`):** **`PASS`** (per `cls05b2_1_decrypt_only_security_review.md`)
- **Independent Decryption + `pg_restore --list` (`1,907` lines vs `1,892` entries):** **`PASS`** (reconciled cleanly in Section 2)
- **Live Decryption / Raw `roles.sql` Inspection in This Review Session:** **`BLOCKED`** (prohibited by read-only / no-re-decryption review boundary; must run interactively at drill start via `-DecryptOnly`)

---

## 4. Required Corrections Before Authorization

1. **CORR-01 — Restore Into a Clean Empty Database (`lex_cls05b2_restore_db`), Not Pre-Initialized `postgres`:**  
   Boot `lex_cls05b2_drill_pg17` with `-c cron.database_name=lex_cls05b2_restore_db`, run `CREATE DATABASE lex_cls05b2_restore_db TEMPLATE template0 ENCODING 'UTF8';`, apply role pre-creation + `pg_default_acl` reset inside `lex_cls05b2_restore_db`, and restore into `-d lex_cls05b2_restore_db` (matching Stage 4.7 and Stage 4.13B Gate 1).
2. **CORR-02 — Enforce Strict Network & Host Isolation (`--internal` + No Cloud Context):**  
   Create the drill network with `docker network create --internal lex_cls05b2_drill_net`, verify `HostConfig.PortBindings` is `{}` (or `127.0.0.1:<ephemeral>` only if running optional companion API tests), and explicitly prohibit `supabase --linked`/`--remote`, `env.cloud.local.json`, or `env.staging.local.json`.
3. **CORR-03 — Deterministic `roles.sql` Filtering & Idempotent `supabase_realtime_admin`:**  
   At interactive drill start, parse decrypted `roles.sql` deterministically:
   - Ignore `CREATE ROLE` / privilege-escalating `ALTER ROLE` statements for pre-existing OSS superusers (`postgres`, `supabase_admin`).
   - Idempotently create `supabase_realtime_admin` (`WITH NOINHERIT NOLOGIN`) and any missing Cloud non-superuser roles referenced by `.dump` ACLs (e.g., `supabase_read_only_user`, `supabase_replication_admin` if present in `roles.sql`) via `DO $$ BEGIN IF NOT EXISTS ... END $$;`.
   - Apply only safe non-superuser `ALTER ROLE ... SET <guc> = ...` settings (never altering passwords, `SUPERUSER`, `BYPASSRLS`, or `REPLICATION`), then assert `pg_roles` attributes and `0` `public.*` grants for `supabase_realtime_admin`.
4. **CORR-04 — Strict `pg_restore` Flags & Zero-Error Gate:**  
   Run `pg_restore -U supabase_admin -d lex_cls05b2_restore_db --no-tablespaces --exit-on-error -v /drill/localexchange_cloud_post_cls04_20261227.dump` (keeping ownership and ACLs intact; never `--no-owner` or `--no-acl`), capturing stderr to an ACL-locked log inside `$drillTmp` and requiring **exit code `0`**, **`0` errors**, and **`0` warnings**.
5. **CORR-05 — Full `pg_default_acl` Reset & Complete Privilege/Extension Verification:**  
   Reset default ACLs for BOTH `postgres` and `supabase_admin` across `TABLES`, `FUNCTIONS`, and `SEQUENCES` (`FROM PUBLIC, anon, authenticated, service_role`) before `pg_restore`, then post-restore explicitly query `pg_default_acl`, `pg_extension` (`7` extensions + PostGIS SRID `4326`), `public.messages`, `public.user_reports`, `public.user_blocks`, `public.account_deletion_worker_leases`, `anon` grants (`0`), and PG 17 `MAINTAIN` grants (`0`).
6. **CORR-06 — Fail Drill on Realtime Publication Mismatch (Never Patch Mid-Test):**  
   Remove the `ALTER PUBLICATION supabase_realtime ADD TABLE public.conversations;` fallback from the validation step. Assert `ARRAY_AGG(schemaname || '.' || tablename)` equals strictly `{"public.conversations"}` directly from the restored dump.
7. **CORR-07 — Fix SQL Regression Suite Expectation (`27/28` Populated + `verify_stage4_13_a_fixtures.sql` Scope):**  
   Execute all `28` `supabase/tests/*.sql` files with `psql -X -v ON_ERROR_STOP=1` (NOT `-1`, because suites open their own `BEGIN; ... ROLLBACK;`). Expect **`27 / 28` full-file passes** on the populated Cloud snapshot, and verify `verify_stage4_13_a_fixtures.sql` executes all `24` inner transactional checks (`STAGE413A_PASS|*`) before its post-`ROLLBACK` empty-DB check (optionally verifying `28/28` on a separate clean empty DB). Also wrap/assert all `11` queries of `stage4_cls04_phase4b_post_deployment_validation.sql` programmatically so any wrong count fails closed, and assert exact pre-drill aggregate row counts (`6` `auth.users`, `4` confirmed, `4` `platform_users`, `4` verified `verification_records`, `4` `phone_verified` profiles, `21` `audit_logs`, `7` `notification_events`, `0` `device_tokens` / `idempotency_keys` / `account_deletion_requests` / `vault.secrets` / `storage.buckets` / `storage.objects`).
8. **CORR-08 — Wrap Entire Drill in `try { ... } finally { ... }` & Fix Self-Contained Secure Wipe:**  
   Never call unexported `Remove-FileSecurely` standalone. Define a self-contained zero-overwrite wipe helper in the drill script inside `finally { ... }` so any failure in Steps 1–3 automatically destroys all `lex_cls05b2_drill_*` containers/volumes/networks, securely wipes `$drillTmp` (including decrypted files, ephemeral env files, and `pg_restore` logs), and verifies backup SHA-256 preservation. Never reuse a failed partial container/DB.
9. **CORR-09 — Add Explicit External Dependencies & Companion Container Attachment Section:**  
   Document companion container attachment (`gotrue:v2.199.0`, `storage-api:v1.103.0`, `postgrest:v16.6`) **after** `-Fc` restore using ephemeral local secrets and local role passwords (`supabase_auth_admin`, `supabase_storage_admin`, `authenticator`) pointed to `lex_cls05b2_restore_db`, plus the complete non-PostgreSQL recovery checklist (Section 8 below).

---

## 5. Exact Docker Commands & Execution Sequence

### 5.1 Commands & Sequence Proposed by Existing [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md)

The existing plan specifies the following verbatim fragments (notice missing container/network/volume creation commands, `...` placeholders, `-d postgres`, and unexported `Remove-FileSecurely`):

```powershell
# Step 1 (Existing Plan — truncated docker command)
docker run ... --entrypoint sha256sum ... -c SHA256SUMS.txt
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Projects\LocalExchange\docs\stage5\cls05b1_capture_post44_backup.ps1" -DecryptOnly -DecryptOutputDir $drillTmp
# (Prose only: "Run pg_restore --list on decrypted .dump inside postgres:17.12.0.002")
# (Prose only: "Inspect decrypted roles.sql locally ... derive a filtered non-superuser OSS role script")

# Step 2 (Existing Plan — no exact docker network/run commands; targets `-d postgres`)
# Boot lex_cls05b2_drill_pg17 with -c cron.database_name=postgres and mount $drillTmp :ro
# SQL: CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN;
# SQL: (apply filtered roles.sql)
# SQL: ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated;
pg_restore -U supabase_admin -d postgres --no-tablespaces -v /drill/localexchange_cloud_post_cls04_20261227.dump

# Step 3 (Existing Plan — prose + 2 inline SQL queries + fallback mutation)
# Run stage4_cls04_phase4b_post_deployment_validation.sql
SELECT schemaname || '.' || tablename FROM pg_publication_tables WHERE pubname = 'supabase_realtime';
# (If missing: ALTER PUBLICATION supabase_realtime ADD TABLE public.conversations;)
SELECT jobid, jobname, schedule, active FROM cron.job ORDER BY jobid;
# Run 28 supabase/tests/*.sql scripts inside transactions (ON_ERROR_STOP=1)

# Cleanup (Existing Plan)
docker rm -fv lex_cls05b2_drill_pg17   # + any companion containers
docker network rm lex_cls05b2_drill_net
# Securely wipe $drillTmp using Remove-FileSecurely  <-- fails standalone (not exported)
```

### 5.2 Corrected Reference Docker & Validation Sequence *(DO NOT EXECUTE WITHOUT EXPLICIT OWNER AUTHORIZATION)*

```powershell
# ==============================================================================
# REFERENCE ONLY — DO NOT EXECUTE WITHOUT EXPLICIT OWNER AUTHORIZATION
# Runs strictly offline against C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227
# Zero Cloud connections, zero env.cloud.local.json, zero supabase --remote calls
# ==============================================================================
$ErrorActionPreference = 'Stop'
$BackupDir = 'C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227'
$RepoRoot  = 'C:\Projects\LocalExchange'
$PgImage   = 'public.ecr.aws/supabase/postgres:17.12.0.002'
$DrillNet  = 'lex_cls05b2_drill_net'
$DrillVol  = 'lex_cls05b2_drill_pgvol'
$DrillCtr  = 'lex_cls05b2_drill_pg17'
$DrillDb   = 'lex_cls05b2_restore_db'

function Invoke-ZeroWipeFile {
    param([string]$PathToWipe)
    if ([string]::IsNullOrWhiteSpace($PathToWipe) -or -not (Test-Path -LiteralPath $PathToWipe -PathType Leaf)) { return }
    try {
        $len = (Get-Item -LiteralPath $PathToWipe).Length
        if ($len -gt 0) {
            $zeros = New-Object byte[] 65536
            $fs = [System.IO.File]::Open($PathToWipe, 'Open', 'Write', 'None')
            try {
                $rem = $len
                while ($rem -gt 0) {
                    $n = [int][Math]::Min($rem, $zeros.Length)
                    $fs.Write($zeros, 0, $n)
                    $rem -= $n
                }
                $fs.Flush()
            } finally { $fs.Dispose() }
        }
    } catch {}
    Remove-Item -LiteralPath $PathToWipe -Force -ErrorAction SilentlyContinue
}

# Preflight: require >= 2.0 GB free on C:, zero pre-existing drill resources
if ((Get-PSDrive C).Free -lt 2GB) { throw 'Insufficient free space on C: (require >= 2.0 GB).' }
if (docker ps -a --filter 'name=lex_cls05b2_drill' --format '{{.Names}}') { throw 'Pre-existing lex_cls05b2_drill container found.' }

$drillTmp = Join-Path $env:TEMP ('lex_cls05b2_drill_' + [guid]::NewGuid().ToString('N'))

try {
    # Step 1A: Verify backup SHA-256 offline before decrypting
    docker run --rm -v "${BackupDir}:/bk:ro" -w /bk --entrypoint sha256sum $PgImage -c SHA256SUMS.txt
    if ($LASTEXITCODE -ne 0) { throw 'SHA256SUMS.txt verification failed.' }

    # Step 1B: Interactive operator passphrase decryption into ACL-locked $drillTmp
    powershell -NoProfile -ExecutionPolicy Bypass -File "$RepoRoot\docs\stage5\cls05b1_capture_post44_backup.ps1" `
        -DecryptOnly -DecryptOutputDir $drillTmp
    if ($LASTEXITCODE -ne 0) { throw 'Operator decryption failed.' }

    # Step 1C: Independent pg_restore --list TOC check (1,907 total lines / 1,892 entries)
    $tocOut = docker run --rm -v "${drillTmp}:/drill:ro" --entrypoint pg_restore $PgImage --list "/drill/localexchange_cloud_post_cls04_20261227.dump"
    if ($LASTEXITCODE -ne 0) { throw 'pg_restore --list failed.' }
    $tocHeaderCount = ($tocOut | Where-Object { $_ -match '^;' }).Count
    $tocEntryCount  = ($tocOut | Where-Object { $_ -notmatch '^;' -and $_.Trim() -ne '' }).Count
    if ($tocHeaderCount -ne 15 -or $tocEntryCount -ne 1892) {
        throw "Unexpected TOC counts: header=$tocHeaderCount entries=$tocEntryCount"
    }

    # Step 1D: Derive deterministic filtered role script from decrypted roles.sql
    # (Skip pre-existing superuser/managed CREATE/ALTER ROLE mutations on postgres & supabase_admin;
    #  retain safe SET config statements & idempotently create missing non-superuser roles.)
    $filteredRolesPath = Join-Path $drillTmp 'roles_filtered.sql'
    $rawRoleLines = Get-Content -LiteralPath (Join-Path $drillTmp 'roles.sql') -Encoding UTF8
    $safeLines = New-Object System.Collections.Generic.List[string]
    $safeLines.Add("DO `$`$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'supabase_realtime_admin') THEN CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN; END IF; END `$`$;")
    foreach ($line in $rawRoleLines) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('--')) { continue }
        # Skip raw CREATE/ALTER statements mutating built-in cluster superusers or passwords
        if ($t -match '^(CREATE|ALTER)\s+ROLE\s+"?(postgres|supabase_admin)"?\s+(WITH|$)') { continue }
        if ($t -match '^CREATE\s+ROLE\s+"?([A-Za-z0-9_]+)"?(.*)$') {
            $rname = $Matches[1]
            $rattrs = $Matches[2].TrimEnd(';')
            if ($rname -eq 'supabase_realtime_admin') { continue }
            $safeLines.Add("DO `$`$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '$rname') THEN CREATE ROLE `"$rname`"$rattrs; END IF; END `$`$;")
            continue
        }
        if ($t -match '^ALTER\s+ROLE\s+"?([A-Za-z0-9_]+)"?\s+SET\s+') {
            $safeLines.Add($t)
        }
    }
    [System.IO.File]::WriteAllLines($filteredRolesPath, $safeLines, (New-Object System.Text.UTF8Encoding($false)))

    # Generate ephemeral CSPRNG Postgres password into ACL-locked env file (never hardcoded in CLI)
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $pwBytes = New-Object byte[] 24
    try { $rng.GetBytes($pwBytes) } finally { $rng.Dispose() }
    $ephemeralPgPw = [Convert]::ToBase64String($pwBytes) -replace '[+/=]', 'x'
    [Array]::Clear($pwBytes, 0, $pwBytes.Length)
    $envFile = Join-Path $drillTmp 'pg_drill.env'
    [System.IO.File]::WriteAllText($envFile, "POSTGRES_PASSWORD=$ephemeralPgPw`n", (New-Object System.Text.UTF8Encoding($false)))

    # Step 2A: Create strictly internal Docker network (zero Cloud/internet egress) & ephemeral volume
    docker network create --internal $DrillNet | Out-Null
    docker volume create $DrillVol | Out-Null

    # Step 2B: Start isolated PG 17.12 with zero host port bindings and cron.database_name=$DrillDb
    docker run -d --name $DrillCtr `
        --network $DrillNet `
        --env-file $envFile `
        -v "${DrillVol}:/var/lib/postgresql/data" `
        -v "${drillTmp}:/drill:ro" `
        -v "${RepoRoot}\docs\stage4:/stage4:ro" `
        -v "${RepoRoot}\supabase\tests:/sqltests:ro" `
        $PgImage `
        postgres -D /etc/postgresql -c listen_addresses=* -c "cron.database_name=$DrillDb" | Out-Null

    # Wait for readiness (PG 17.12 check) & assert zero host port bindings
    $portsJson = docker inspect -f '{{json .HostConfig.PortBindings}}' $DrillCtr
    if ($portsJson -ne '{}') { throw "Expected zero host port bindings, got: $portsJson" }

    # Step 2C: Create empty target database ($DrillDb), apply filtered roles & full pg_default_acl reset
    docker exec -e "PGPASSWORD=$ephemeralPgPw" $DrillCtr psql -U supabase_admin -d postgres -X -v ON_ERROR_STOP=1 -c "SELECT version(), current_setting('server_version_num');"
    docker exec -e "PGPASSWORD=$ephemeralPgPw" $DrillCtr psql -U supabase_admin -d postgres -X -v ON_ERROR_STOP=1 -c "CREATE DATABASE $DrillDb TEMPLATE template0 ENCODING 'UTF8';"
    docker exec -e "PGPASSWORD=$ephemeralPgPw" $DrillCtr psql -U supabase_admin -d $DrillDb -X -v ON_ERROR_STOP=1 -f /drill/roles_filtered.sql
    docker exec -e "PGPASSWORD=$ephemeralPgPw" $DrillCtr psql -U supabase_admin -d $DrillDb -X -v ON_ERROR_STOP=1 -c @"
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated, service_role;
"@

    # Step 2D: Execute full -Fc restore (--exit-on-error, preserving owner & ACLs)
    $restoreLog = Join-Path $drillTmp 'pg_restore.stderr.log'
    docker exec -e "PGPASSWORD=$ephemeralPgPw" $DrillCtr pg_restore -U supabase_admin -d $DrillDb --no-tablespaces --exit-on-error -v /drill/localexchange_cloud_post_cls04_20261227.dump 2> $restoreLog
    if ($LASTEXITCODE -ne 0) { throw "pg_restore failed with exit code $LASTEXITCODE (inspect $restoreLog)." }
    if (Select-String -Path $restoreLog -Pattern '(ERROR|FATAL|WARNING):') {
        throw "Unexpected ERROR/FATAL/WARNING detected in $restoreLog."
    }

    # Step 3: Mandatory Post-Restore Validation (non-mutating; fail-closed)
    docker exec -e "PGPASSWORD=$ephemeralPgPw" $DrillCtr psql -U supabase_admin -d $DrillDb -X -v ON_ERROR_STOP=1 -f /stage4/stage4_cls04_phase4b_post_deployment_validation.sql
    # (Plus programmatic assertions verifying all 11 query thresholds, 7 extensions, pg_default_acl,
    #  supabase_realtime_admin 0 grants, 4 immutability triggers, and exact row counts: 6/4/4/4/4/21/7/0.)
    # Execute 27 populated-snapshot SQL suites (-X -v ON_ERROR_STOP=1; no -1) + verify_stage4_13_a_fixtures.sql inner 24 checks.
}
finally {
    # Step 4: Guaranteed Teardown & Backup Preservation Verification
    $ephemeralPgPw = $null
    docker rm -fv $DrillCtr 2>$null | Out-Null
    docker volume rm -f $DrillVol 2>$null | Out-Null
    docker network rm $DrillNet 2>$null | Out-Null
    if (Test-Path -LiteralPath $drillTmp) {
        Get-ChildItem -LiteralPath $drillTmp -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            Invoke-ZeroWipeFile -PathToWipe $_.FullName
        }
        Remove-Item -LiteralPath $drillTmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    # Verify 0 lex_cls05b2_drill_* objects remain & re-verify SHA-256 on both backup directories
}
```

*(If optionally attaching `gotrue:v2.199.0`, `storage-api:v1.103.0`, and `postgrest:v16.6` **after** `pg_restore` succeeds for HTTP smoke tests, start them on `--network $DrillNet` with `127.0.0.1` loopback-only gateway binding if tested from host, ephemeral drill-only `JWT_SECRET`, and locally assigned passwords on `supabase_auth_admin` / `supabase_storage_admin` / `authenticator` pointing to `lex_cls05b2_restore_db`.)*

---

## 6. Expected Disk Space & Resource Requirements

Observed live host environment prior to drill (`2026-12-27`):
- **Host Volume (`C:`):** `469.27 GB` used, **`6.39 GB` free** (`Get-PSDrive C`).
- **Cached Required Docker Images (Already Present Locally — `0 B` Download Required):**
  - `public.ecr.aws/supabase/postgres:17.12.0.002` — `1.57 GB`
  - `public.ecr.aws/supabase/gotrue:v2.199.0` — `97.3 MB` *(optional companion)*
  - `public.ecr.aws/supabase/storage-api:v1.103.0` — `1.48 GB` *(optional companion)*
  - `public.ecr.aws/supabase/postgrest:v16.6` — `41.1 MB` *(optional companion)*
  - `public.ecr.aws/supabase/kong:2.8.1` — `203 MB` *(optional loopback gateway)*
- **Existing Unrelated Docker Workloads (Must Remain Untouched):**
  - Active local dev stack: `10` `supabase_*_local_exchange` containers + `supabase_network_local_exchange`
  - Stopped historical containers: `6` `lex_stg_p3_*` containers + `lex_stg_p3_net`
- **Expected Ephemeral Drill Footprint:**
  - Decrypted staging (`$drillTmp`): `~5 MB` (`2.04 MB` `.dump` + `6.17 KB` `roles.sql` + `pg_restore` stderr logs + ephemeral env files).
  - Core PG17 container + `lex_cls05b2_drill_pgvol` (`initdb` + `~27.4 MB` restored database + WAL/temp sort buffers + test rollbacks): **`~250–400 MB`**.
  - With optional companion containers (`gotrue`, `storage-api`, `postgrest`, `kong`): **`~450–700 MB`**.
  - **Pre-Drill Disk Gate:** Require `>= 2.0 GB` free on `C:` (satisfied at `6.39 GB`, with tight headroom — requires immediate volume/container teardown).
  - **Compute & Duration:** `1–2` vCPU, `512 MB–1 GB` RAM (core DB drill) or `1.5–2.5 GB` RAM (full stack); expected duration `2–5 minutes` (well within `<= 60m` PITR / `<= 4h` full-rebuild RTO targets).

---

## 7. Mandatory Acceptance Criteria (Drill Pass Gate)

1. **Pre-Restore Integrity:** `SHA256SUMS.txt` passes (`sha256sum -c`, exit `0`); operator decryption succeeds with manifest `plaintext_bytes` and `plaintext_sha256` exact parity; `pg_restore --list` exits `0` with `1,907` total lines (`15` `;` headers + `1,892` TOC entries).
2. **Isolation & Engine Parity:** `lex_cls05b2_drill_net` is `--internal`; `HostConfig.PortBindings` is `{}` (or strictly `127.0.0.1` for API smoke tests); PostgreSQL reports `17.12` (`170012`); zero Cloud connections occur.
3. **Clean Restore:** `pg_restore --exit-on-error` (without `--no-owner`/`--no-acl`) into clean `lex_cls05b2_restore_db` exits `0` with `0` errors and `0` warnings.
4. **Role & Privilege Parity:** `supabase_realtime_admin` has `rolsuper=false, rolinherit=false, rolcanlogin=false` and `0` `public.*` grants; `pg_default_acl` matches Cloud; `public.messages` and `public.user_blocks` and `public.account_deletion_worker_leases` revoke all client DML/SELECT; `public.user_reports` revokes `INSERT/UPDATE/DELETE` from `anon`/`authenticated`; `anon` holds `0` `public` table privileges; `0` `MAINTAIN` privileges exist.
5. **Extensions, Schema & Security Parity:** All `7` Cloud extensions (`pg_cron 1.6.4`, `pg_stat_statements 1.11`, `pgcrypto 1.3`, `plpgsql 1.0`, `postgis 3.3.7`, `supabase_vault 0.3.2`, `uuid-ossp 1.1`) and SRID `4326` PostGIS columns/GIST index exist; `44/44` `schema_migrations` (`202611270001`–`20261226180000`, incl. `20261226132352`); `29/29` `public` tables with `relrowsecurity = true`; `97/97` pinned `SECURITY DEFINER` (`86` `public`, `11` `private`, `0` defects); strict `provision_user()`; `submit_user_report(...)` revoked from `authenticated`; `14/14` Edge/Lifecycle RPC contracts match; `5/5` CLS-02 RPCs pin `TimeZone=UTC`; `4` immutability triggers present on `audit_logs` & `dispute_assignment_history`.
6. **Realtime & Cron Parity:** `pg_publication_tables` for `supabase_realtime` returns **exclusively** `public.conversations` (`public.messages` absent) without post-restore manual `ALTER PUBLICATION`; `cron.job` contains both active jobs (`lex_expire_stale_lifecycle_records` `* * * * *`, `lex_cleanup_expired_idempotency_keys` `0 * * * *`).
7. **Behavioral Regression & Row Parity (No PII Printed):** `27/27` populated-DB `supabase/tests/*.sql` suites pass + `verify_stage4_13_a_fixtures.sql` inner `24` assertions pass (and/or `28/28` on an empty DB control); aggregate counts match Cloud baseline (`auth.users = 6`, `phone_confirmed = 4`, `platform_users = 4`, `verification_records(verified) = 4`, `user_profiles(phone_verified) = 4`, `audit_logs = 21`, `notification_events = 7`, `device_tokens = 0`, `idempotency_keys = 0`, `account_deletion_requests = 0`, `vault.secrets = 0`, `storage.buckets = 0`, `storage.objects = 0`); measured RTO documented.
8. **Clean Teardown:** `0` `lex_cls05b2_drill_*` containers/volumes/networks remain; `$drillTmp` is wiped and removed; pre-existing Docker workloads remain intact; both `localexchange_cloud_post_cls04_20261227` and `localexchange_cloud_pre_cls04_20261226_091350` SHA-256 digests match identically.

---

## 8. Recovery of External Dependencies (Excluded From PostgreSQL Dumps)

Even a `100%` passing PostgreSQL `-Fc` restore does **not** recover the following external dependencies; all must be tracked in the disaster-recovery checklist and restored separately during an actual Cloud incident or replacement-project cutover:

| External Dependency | Current Verified State (`odfnltinkpjwsafvjbon`) | Required Recovery Source / Action |
|---|---|---|
| **Supabase Cloud PITR / Managed Backups** | `pitr_enabled: false`, `backups: []` (`CLS05A-CRIT-01`) | Enable Supabase Pro (`$25/mo`) + 7-day PITR (`~$100/mo`) on production project after owner billing approval. |
| **Supabase Auth Dashboard & SMS Routing** | Twilio configured (`US +1` trial), `2` remote `test_otp` overrides, `site_url = http://localhost:3000`, `leaked_password_protection` disabled | Reconfigure TRAI DLT / Twilio / Send SMS Hook, remove all `test_otp` entries, set HTTPS production `site_url`, enable TOTP MFA & Leaked Password Protection, and re-enroll staff AAL2 factors. |
| **Edge Functions & Secrets** | `0 / 3` deployed on Cloud (`expire-stale-allocations`, `request-account-deletion`, `reconcile-account-deletions`) | Deploy from Git `supabase/functions/` after `deno test` gate; provision `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`. |
| **Post-Restore Account Deletion Sync (`DEF-02`)** | `0` pending rows currently | After any production restore with live deletion traffic, run `reconcile-account-deletions` so `anonymized_pending_auth` rows reconcile with GoTrue `auth.users`. |
| **GitHub Actions & Vault Secrets** | `.github/workflows/reconcile_account_deletions.yml`; `vault.secrets = 0` | Provision GitHub Secrets (`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`) and optional Vault secrets (`local_exchange_supabase_url`, `local_exchange_service_role_key`) from encrypted secret vault. |
| **Storage Binary Objects** | `0` buckets / `0` objects | Restore external S3/Storage objects separately if buckets are populated post-launch. |
| **Mobile Env, Maps Keys & Signing Escrow** | `env.prod.local.json` absent; `android/key.properties` lacks `MAPS_API_KEY_RELEASE`; `C:\LocalExchangeSigning\localexchange-upload.jks` | Maintain encrypted offline escrow of `localexchange-upload.jks` + passwords, restrict `MAPS_API_KEY_RELEASE` to release SHA-1 + package ID, and generate `env.prod.local.json` at cutover. |

---

## 9. Cleanup & Failure/Rollback Procedure

1. **Automated `finally` Containment (Both Pass & Failure Paths):**
   - Execute `docker rm -fv lex_cls05b2_drill_pg17` (plus any `lex_cls05b2_drill_*` companion containers), `docker volume rm -f lex_cls05b2_drill_pgvol`, and `docker network rm lex_cls05b2_drill_net`.
   - Zero-overwrite every file inside `$drillTmp` (`localexchange_cloud_post_cls04_20261227.dump`, `roles.sql`, `roles_filtered.sql`, `pg_drill.env`, `pg_restore.stderr.log`) via an inline byte-overwrite helper and remove `$drillTmp`.
   - Clear `$ephemeralPgPw` and any in-memory secret variables.
2. **Failed Restore Policy (No Dirty Reuse):**
   - If `pg_restore` or any preflight/validation check fails, **immediately abort**, retain only sanitized non-PII/non-secret error summary lines, tear down all `lex_cls05b2_drill_*` containers/volumes/networks, wipe `$drillTmp`, and require a clean fresh run after fixing the defect. Never re-run `pg_restore` into a half-restored DB.
3. **Post-Cleanup Verification:**
   - Assert `docker ps -a --filter "name=lex_cls05b2_drill"` is empty, `docker volume ls --filter "name=lex_cls05b2_drill"` is empty, `docker network ls --filter "name=lex_cls05b2_drill"` is empty, and `Test-Path $drillTmp` is `$false`.
   - Confirm `supabase_*_local_exchange` and `lex_stg_p3_*` workloads remain untouched.
   - Re-verify `SHA-256` checksums on `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227` (`DA7A3507...`, `B0D46359...`, `3DFB0A10...`, `8FA6B0A1...`) and `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350` (`25873CEC...`, `09BC94A0...`, `261DD1F6...`, `9AF2E272...`).

---

## 10. Explicit Operations Touching Production (Strictly Excluded)

The following operations **MUST NEVER** be executed during drill preparation or drill execution:
1. Connecting to `aws-1-ap-south-1.pooler.supabase.com:5432` or `https://odfnltinkpjwsafvjbon.supabase.co`.
2. Running any `npx supabase --linked` or `--remote` command (`db push`, `db reset`, `db query`, `functions deploy`, `migration repair`, `backups restore`, `config push`, `secrets set`).
3. Sourcing or passing `env.cloud.local.json`, `env.staging.local.json`, `supabase/.temp/*`, Cloud `SUPABASE_SERVICE_ROLE_KEY`, Cloud Postgres password, Twilio credentials, or `test_otp` values.
4. Executing `cls05b1_capture_post44_backup.ps1` without `-DecryptOnly`.
5. Modifying, renaming, overwriting, decrypting-in-place, or deleting any file inside `C:\LocalExchangeBackups\*`.
6. Running `docker system prune`, `docker volume prune`, or touching `supabase_*_local_exchange`, `lex_stg_p3_*`, or native Windows PostgreSQL 18.
7. Triggering `.github/workflows/reconcile_account_deletions.yml`, Cloud Auth settings mutations, or `invoke_account_deletion_reconcile_edge_worker` against Cloud URLs.
8. Staging, committing, or pushing Git changes during review or drill execution without explicit owner approval.
