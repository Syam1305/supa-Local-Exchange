# LocalExchange — CLS-05B.2: Isolated Post-#44 Restore Drill Plan (Defect-Remediated)

**Status:** **NOT READY FOR FULL DRILL SIGN-OFF — DEFAULT ACL ACCEPTANCE GATE `BLOCKED` (MISSING AUTHORITATIVE POST-`#44` & ISOLATED PG `17.12` LIFECYCLE EVIDENCE); REQUIRES INDEPENDENT FINAL REVIEW & SEPARATE EXPLICIT OWNER AUTHORIZATION BEFORE EXECUTION**  
**Authoritative Repository:** `C:\Projects\LocalExchange` (`main` @ `98e7b43a7a789e769518ad2cc9f96d971b970c2c`)  
**Target Backup Source:** `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227`  
**Expected Baseline:** PostgreSQL `17.12` (`170012`), `44/44` migrations (`202611270001` – `20261226180000`, incl. `#41` `20261226132352`), `29` `public` tables (`29/29` RLS), `97` pinned `SECURITY DEFINER` functions (`86` `public`, `11` `private`), `7` extensions (`pg_cron 1.6.4`, `pg_stat_statements 1.11`, `pgcrypto 1.3`, `plpgsql 1.0`, `postgis 3.3.7`, `supabase_vault 0.3.2`, `uuid-ossp 1.1`), `2` active `pg_cron` jobs, `supabase_realtime` = `["public.conversations"]`.  
**Host Shell Runtime:** Windows PowerShell `5.1` (zero PowerShell 7+ syntax; Win32-quoted argv builder `Format-Win32CommandLineArgument` inside `Invoke-NativeChecked`; SQL/shell helpers staged in ACL-locked BOM-free UTF-8 files under `$drillTmp`).  

---

## 0. Verification Status Reconciliation (`COMPLETED` vs `BLOCKED` vs `PENDING AUTHORIZED DRILL`)

- **`COMPLETED` (Offline Pre-Drill Integrity Checks Verified Without Re-Running):**
  - Post-CLS-04 backup directory hashes (`4/4` files: `.dump.enc`, `roles.sql.enc`, `backup_manifest.json`, `SHA256SUMS.txt`) and prior `#30` backup hashes (`4/4` files).
  - Operator interactive backup decryption of `localexchange_cloud_post_cls04_20261227.dump.enc` and `roles.sql.enc`, temporary plaintext cleanup, and untouched original backup preservation.
  - Independent `pg_restore --list` returning `exit 0` and **`1,907` total lines** (**`15` `;`-prefixed `PrintTOCSummary` header/comment lines + `1,892` active TOC entries** matching `backup_manifest.json`).
  - Cached Docker image verification (`public.ecr.aws/supabase/postgres:17.12.0.002` `1.57 GB`, `gotrue:v2.199.0` `97.3 MB`, `storage-api:v1.103.0` `1.48 GB`, `postgrest:v16.6` `41.1 MB`, `kong:2.8.1` `203 MB`).
- **`BLOCKED — MISSING AUTHORITATIVE EVIDENCE (Default ACL & 6-Statement Reset Acceptance Gate)`:**
  - The `48`-privilege Cloud default ACL matrix implemented in Section `9.8` is derived from **older `#30` (`pre_cls04`) Cloud [schema.sql](file:///C:/LocalExchangeBackups/localexchange_cloud_pre_cls04_20261226_091350/schema.sql#L11848-L11871)** plus checking that all `44` SQL migrations in `supabase/migrations/` contain `0` `ALTER DEFAULT PRIVILEGES` statements. `#30` `schema.sql` is **NOT definitive post-`#44` Cloud catalog evidence**: no saved post-`#44` `pg_restore --list` TOC text (`DEFAULT ACL` entries) or live post-`#44` Cloud `pg_catalog.pg_default_acl` capture exists offline, and `#30` `schema.sql` omits `REVOKE ALL ON FUNCTIONS FROM PUBLIC;`.
  - Likewise, no isolated `public.ecr.aws/supabase/postgres:17.12.0.002` live catalog capture exists offline for pre-reset (`TEMPLATE template0` vs `postgres` DB), post-reset (`02_acl_reset.sql` `6` statements), and post-restore states, so full-lifecycle safety of the `6` reset statements **cannot** be established offline.
  - **Consequence:** Fail-closed SQL checks in `9.8` remain active, `02a_capture_defacl.sql` diagnostic captures (`defacl_postgres_initdb.log`, `defacl_template0_pre_reset.log`, `defacl_post_reset.log`, `defacl_post_restore.log`) are staged into an ACL-locked directory outside `$drillTmp` (`%TEMP%\lex_cls05b2_defacl_evidence_<stamp>\`) preserved across teardown, **and the Default ACL Acceptance Gate is explicitly `BLOCKED` (`$Post44DefaultAclEvidenceVerified = $false`)** until post-`#44` `DEFAULT ACL` TOC/catalog evidence and isolated PG `17.12` lifecycle evidence are safely obtained and independently reviewed.
- **`PENDING AUTHORIZED DRILL` (Awaiting Resolution of Blocked Gate & Explicit Owner Execution Authorization):**
  - Drill-time interactive re-decryption into `$drillTmp`, live generation & replay of `roles_filtered.sql` / `roles_filtered_test.sql` (`00_check_ver.sql`, `00a_check_superusers.sql`, `01_createdb.sql`, `02_acl_reset.sql`, `02a_capture_defacl.sql`, `03_assert_invariants.sql`, `04_row_sig.sql`, `inner_413a.sql`), full `-Fc` `pg_restore --exit-on-error` into `lex_cls05b2_restore_db` (preserving original restored evidence) plus isolated regression twin `lex_cls05b2_test_db` (`pg_cron`-race-free), `27 + inner 4.13A` SQL regression checks (`verify_stage4_13_a_fixtures.sql` verbatim `BLOCKED` on populated snapshot), and post-cleanup absence verification.

---

## 1. Safety Boundaries & Production Isolation Rules

### 1.1 Strictly Excluded Production Operations
During drill preparation or execution, **NEVER**:
1. Connect to Supabase Cloud (`aws-1-ap-south-1.pooler.supabase.com:5432`, `https://odfnltinkpjwsafvjbon.supabase.co`) or run any `npx supabase --linked` / `--remote` command (`db push`, `db reset`, `db query`, `functions deploy`, `migration repair`, `backups restore`, `config push`, `secrets set`).
2. Load or reference `env.cloud.local.json`, `env.staging.local.json`, `supabase/.temp/*`, Cloud `SUPABASE_SERVICE_ROLE_KEY`, Cloud DB password, Twilio credentials, or `test_otp` values.
3. Run [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) without `-DecryptOnly`.
4. Modify, rename, overwrite, or delete any file under `C:\LocalExchangeBackups\*`.
5. Run `docker system prune`, `docker image prune`, `docker volume prune`, or touch existing `supabase_*_local_exchange` containers, `lex_stg_p3_*` containers/network, or native Windows PostgreSQL 18.
6. Pull remote Docker images during the drill (`--pull=never` only against cached local images).
7. Print raw decrypted `roles.sql` contents, plaintext secrets, sensitive role attributes/GUC secrets, SQL literals/`COPY` rows, or domain PII rows to console or persisted logs. Never treat best-effort regex redaction on failure stderr logs (`pg_restore.stderr.restricted.log`) as clean or non-sensitive.
8. Stage, commit, push, reset, or rebase Git changes without separate authorization.

### 1.2 Isolated Infrastructure Specification
- **Network:** `lex_cls05b2_drill_net` created with `--driver bridge --internal` (zero outbound internet / Supabase Cloud egress; verify `Internal == true`). Helper verification containers (`lex_cls05b2_drill_sha256`, `lex_cls05b2_drill_toc`) run under explicit `--network none` with dual ownership labels (`lex.drill.owner=cls05b2`, `lex.drill.run_id=<runStamp>`).
- **Database Container:** `lex_cls05b2_drill_pg17` using cached `public.ecr.aws/supabase/postgres:17.12.0.002` (`1.57 GB`) with `--pull=never`, zero published host ports (`HostConfig.PublishAllPorts == false`, `HostConfig.PortBindings == {}`, `NetworkSettings.Ports == {"5432/tcp":null}` while `State.Running == true`), and `-c cron.database_name=lex_cls05b2_restore_db`.
- **Dedicated Volume:** `lex_cls05b2_drill_pgvol` (destroyed in `finally`).
- **Dedicated Target Databases:**
  - `lex_cls05b2_restore_db` created via `CREATE DATABASE lex_cls05b2_restore_db TEMPLATE template0 ENCODING 'UTF8';` (**NEVER** restore into the pre-initialized `postgres` database) — preserves the primary restored evidence untouched by regression test runs.
  - `lex_cls05b2_test_db` created via `CREATE DATABASE lex_cls05b2_test_db TEMPLATE template0 ENCODING 'UTF8';` and restored from the same decrypted archive (**NOT** targeted by `cron.database_name`) — isolates the `28`-suite SQL regression harness from background `pg_cron` execution (`lex_expire_stale_lifecycle_records`) without disabling/modifying `cron.job` or source backups.
- **Optional Post-Restore Companion Containers (Out of Core DB Drill Scope):**
  - If separately attaching `lex_cls05b2_drill_gotrue` (`gotrue:v2.199.0`), `lex_cls05b2_drill_storage` (`storage-api:v1.103.0`), and `lex_cls05b2_drill_postgrest` (`postgrest:v16.6`) **after** core `-Fc` `pg_restore` validation passes, they must attach solely to `lex_cls05b2_drill_net` (`--internal`), publish zero host ports, use ephemeral drill-only JWT secrets and locally set DB role passwords (`supabase_auth_admin`, `supabase_storage_admin`, `authenticator`), and target `lex_cls05b2_restore_db`.
- **Read-Only Validation Inputs:**
  - [stage4_cls04_phase4b_post_deployment_validation.sql](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql) (`241` lines)
  - `C:\Projects\LocalExchange\supabase\tests\*.sql` (`28` SQL suites: `27` populated-snapshot-compatible suites + [verify_stage4_13_a_fixtures.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql) `L1–L698` inner checks up to `ROLLBACK;`)

---

## 2. Preflight Disk, Hash, Image & Collision Gates

Before decrypting any backup or creating any Docker object, execute these preflight gates (Section 7):
1. **Live Disk Space Gate (`C:`):** Require `>= 2.0 GB` free immediately before execution (`(Get-PSDrive C).Free -ge 2GB`). Latest observed host headroom on `2026-12-27` was **`~6.33 GB` free** (`6,793,875,456` bytes free / `503,943,372,800` bytes used); a fresh live check is mandatory right before running. Expected drill footprint: `~5 MB` in `$drillTmp` (`2.04 MB` `.dump`, `6.17 KB` `roles.sql`, staged SQL/shell helpers, `pg_restore` stdout/stderr logs) plus `~250–400 MB` in `lex_cls05b2_drill_pgvol`. Abort safely if `< 2.0 GB` free.
2. **Pre-Drill Backup Hash Gate (`4/4` + `4/4`):** Verify SHA-256 checksums on all `4` artifacts in `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227` (`localexchange_cloud_post_cls04_20261227.dump.enc`, `roles.sql.enc`, `backup_manifest.json`, `SHA256SUMS.txt`) and all `4` artifacts in `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350` via `Assert-BackupHashesIntact` **before** decryption and again in `finally`.
3. **Cached Image Gate (No Pulls):** Confirm `public.ecr.aws/supabase/postgres:17.12.0.002` exists locally via `docker image inspect` (`--pull=never` everywhere).
4. **Collision Guard:** Confirm zero pre-existing `lex_cls05b2_drill*` containers (including `lex_cls05b2_drill_pg17`, `lex_cls05b2_drill_sha256`, `lex_cls05b2_drill_toc`), volumes, or networks exist. Abort without pruning or touching unrelated workloads if any leftover exists.
5. **Managed Superuser Runtime Preflight Gate (`00a_check_superusers.sql` — Documented Runtime Gate Only):** Before creating target databases or replaying `roles_filtered.sql`, verify inside the isolated `postgres:17.12.0.002` container (`postgres` database, `ON_ERROR_STOP=1`) that both `postgres` and `supabase_admin` exist in `pg_catalog.pg_roles` and hold `rolsuper = true`. Because `ConvertTo-FilteredRoleScript` omits `CREATE ROLE`/`ALTER ROLE` DDL for `postgres` and `supabase_admin` and treats them as the only approved `GRANTED BY` grantors and skipped superuser destinations, this gate fails closed if either managed superuser is missing or lacks superuser privileges. *(Documented runtime gate only — never executed offline.)*

---

## 3. Step 1 — Offline Checksum, Drill-Time Decryption, TOC Audit & Deterministic Role Filtering

Inside an **interactive local Windows PowerShell `5.1` console** (never passing the passphrase through chat, CLI arguments, env vars, or logs), wrapped in `try { ... } finally { ... }` (Section 7):

1. **Pre-Decryption Integrity Check:**
   Run Linux `sha256sum -c SHA256SUMS.txt` inside a tracked, `--network none`, ownership-labeled helper container (`lex_cls05b2_drill_sha256`, `--pull=never`, `docker create` + `docker container inspect` verifying `Id`, dual labels, and `NetworkMode == 'none'` -> `docker start -a` -> explicit verified removal) with `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227` mounted `:ro`. Require `ExitCode == 0` (`OK` on both `.enc` artifacts).
2. **Drill-Time Interactive Decryption (`-DecryptOnly`) & File ACL Verification:**
   Invoke [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) with `-DecryptOnly -DecryptOutputDir $drillTmp` (where `$drillTmp` is `%TEMP%\lex_cls05b2_drill_<guid>`). Enforces constant-time `HMAC-SHA256`, inheritance-enabled directory ACLs plus explicit per-file single-SID NTFS ACLs, and size/`plaintext_sha256` parity (`2,043,967` B & `6,173` B). Immediately afterward, `cls05b2` re-applies and verifies single-SID ACL protection across `$drillTmp` and every file inside it via `Assert-PathAclLockedToCurrentUser`.
3. **TOC Audit Re-Confirmation (`pg_restore --list`):**
   Run `pg_restore --list` on decrypted `localexchange_cloud_post_cls04_20261227.dump` inside a tracked, `--network none`, ownership-labeled helper container (`lex_cls05b2_drill_toc`, `--pull=never`, `:ro` mount, explicit verified removal). Assert `ExitCode == 0` and exact `1,907` output lines (`15` `;` header lines + `1,892` active TOC entries).
4. **Deterministic `roles.sql` Parser (`ConvertTo-FilteredRoleScript` -> `$drillTmp\roles_filtered.sql` & `roles_filtered_test.sql`):**
   Never replay raw `roles.sql` (`pg_dumpall --roles-only --no-role-passwords`). Parse line-by-line using a lexical single-statement SQL scanner (`Test-SingleSqlStatementSyntax` rejecting inline `--`/`/* */` comments, unclosed quotes, and embedded `;` multi-statements) with fail-closed validation on both source and destination roles, logging only sanitized counters/non-secret role categories:
   - **Pre-Created Minimum Role (`supabase_realtime_admin`):** Always emit idempotently:
     ```sql
     DO $$
     BEGIN
         IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'supabase_realtime_admin') THEN
             CREATE ROLE "supabase_realtime_admin" WITH NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOLOGIN NOBYPASSRLS NOREPLICATION;
         END IF;
     END;
     $$;
     ```
   - **Boilerplate & PG `17.12` `pg_dumpall` Framing (`SKIP`):** Empty lines, standalone `--` comments, `\restrict` / `\unrestrict` directives (no `;`/comments), safe `SET ... = ...;` / `RESET ALL;`, and exact `SELECT pg_catalog.set_config('search_path', '<safe>', <bool>);`.
   - **Built-In / Excluded Cluster Roles (`postgres`, `supabase_admin`, `rdsadmin`, `pg_*`):** Validate role attributes (rejecting `PASSWORD` / `ENCRYPTED PASSWORD` / `UNENCRYPTED PASSWORD` and unsupported attributes symmetrically on `CREATE ROLE` and `ALTER ROLE [WITH]`), then skip statements targeting excluded superusers/system roles. Reject `PUBLIC` as a `CREATE ROLE` / `ALTER ROLE` target.
   - **Declared & Quoted Hyphenated Roles (`CREATE ROLE <ident> ...`):** Parse double-quoted (`"role-name"`, `"my""role"`) and valid unquoted identifiers (`[A-Za-z_][A-Za-z0-9_\$]*` — **unquoted hyphens `-` rejected fail-closed**). Validate all role attribute tokens (`Test-SafeRoleAttributeTail`), strip `SUPERUSER`, `CREATEDB`, `CREATEROLE`, `BYPASSRLS`, `REPLICATION`, `INHERIT`, `LOGIN`, and emit an idempotent `IF NOT EXISTS ... NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOLOGIN NOBYPASSRLS NOREPLICATION` placeholder into `$declaredRoles`. Skip safe no-op `ALTER ROLE <declared> [WITH] ...` clauses, while failing closed on `PASSWORD` or unsupported attributes.
   - **Session GUCs (`ALTER ROLE <ident> [IN DATABASE <db>] SET|RESET ...`):**
     - For `ALTER ROLE <ident> SET|RESET ...` (cluster-wide): allowlist `anon`, `authenticated`, `authenticator`, `service_role`, `supabase_auth_admin`, `supabase_storage_admin` (recording `postgres`, `supabase_admin`, `rdsadmin`, `pg_*` in `skipped_managed_roles` only after full `Resolve-SafeGucClause` validation).
     - For `ALTER ROLE <ident> IN DATABASE <db> SET|RESET ...`: parse and validate both role and database identifiers; reject `PUBLIC`, null identifiers, and `pg_*` roles fail-closed; require the source database to be strictly `postgres` (`-cne 'postgres'`); validate the GUC clause via `Resolve-SafeGucClause` **before** deciding whether to skip; record excluded managed roles (`postgres`, `supabase_admin`, `rdsadmin`) in `skipped_managed_roles` and emit no SQL; enforce `$safeGucRoles` allowlist (`anon`, `authenticated`, `authenticator`, `service_role`, `supabase_auth_admin`, `supabase_storage_admin`) for all other roles; and rewrite `IN DATABASE "postgres"` cleanly to `"$TargetDatabase"` (`lex_cls05b2_restore_db` in `roles_filtered.sql`; `lex_cls05b2_test_db` in `roles_filtered_test.sql`).
     - Unified `Resolve-SafeGucClause` restricts GUC keys (`statement_timeout`, `lock_timeout`, `idle_in_transaction_session_timeout`, `search_path`, `TimeZone`, `pgrst.*`) and supports `RESET ALL`, `RESET <guc>`, `'...'`, signed integers (`-?[0-9]+`), case-insensitive `on|off|true|false|DEFAULT`, and multi-schema `search_path` lists (excluding `pg_temp` and `pg_toast`, and rejecting empty segments).
   - **Role Membership (`GRANT <src> TO <dst> [WITH ...] [GRANTED BY <grantor>];`):** Validate **both** `$src` and `$dst` AND fully validate all `GRANT` options **before** skipping grants to `postgres` / `supabase_admin`:
     - Explicitly fail closed if `$src`, `$dst`, or `GRANTED BY` role is `PUBLIC` (`REJECTED_PUBLIC_ROLE_MEMBERSHIP` / `REJECTED_GRANTED_BY_ROLE`).
     - Validate strict comma-separated `WITH` options (reject leading/trailing/empty/missing commas, duplicate keys, and unsupported `INHERIT OPTION`/`SET OPTION`; reject `ADMIN OPTION`/`ADMIN TRUE` for non-admin destinations) and validate `GRANTED BY <grantor>` **before any privileged-destination skip logic** strictly against approved grantors `postgres` and `supabase_admin` (rejecting `rdsadmin`, `PUBLIC`, `pg_*`, non-admin declared roles, and undeclared roles — never silently skipping an invalid `rdsadmin` grantor statement).
     - Fail closed if `$dst` is `rdsadmin`, `pg_*`, any undeclared role, or a least-privilege endpoint (`anon`, `authenticated`, `supabase_realtime_admin`).
     - Fail closed if `$src` is privileged (`postgres`, `supabase_admin`, `rdsadmin`, `pg_*`) targeting a non-admin role.
     - Safely omit (do not emit) benign validated `GRANT ... TO "postgres"|"supabase_admin"` Cloud grants while recording only non-secret counts.
     - Emit canonical `GRANT "<src>" TO "<dst>" [WITH <normalized ADMIN/INHERIT/SET>] [GRANTED BY "<grantor>"];` preserving `INHERIT`, `SET`, `ADMIN FALSE`, and `GRANTED BY` restrictions without widening privileges.
   - **Fail Closed on Unsupported Syntax:** Any unclassified or multi-statement line (e.g., `REVOKE ...`, `COMMENT ON ROLE`, inline comments, unquoted hyphens, embedded `;`) throws an explicit rejection code with line number + sanitized category only (zero secrets printed).

---

## 4. Step 2 — Isolated Container Boot, Clean Target DBs, Roles, Pre-Restore `pg_default_acl` Reset & `-Fc` Restore

1. **Create `--internal` Network & Ephemeral Volume:**
   - `docker network create --driver bridge --internal lex_cls05b2_drill_net` -> verify `CreateOutputId == Id`, `Name`, dual labels, and `Internal == true`.
   - `docker volume create lex_cls05b2_drill_pgvol` -> verify `CreateOutputId == Name` and dual labels.
2. **Stage Ephemeral Credentials & Trap-Safe Helper Inside ACL-Locked `$drillTmp`:**
   - Generate a 24-byte CSPRNG local drill password (`$ephemeralPgPw`) and write every sensitive file (`pg_drill.env`, `pgpass.conf`, `exec_tool.sh`, SQL files) via `Write-LockedUtf8File` (single-SID NTFS ACL applied & verified via `Assert-PathAclLockedToCurrentUser`, BOM-free UTF-8).
   - `exec_tool.sh` registers `trap cleanup_pgpass EXIT INT TERM`, copies `/drill/pgpass.conf` to `/tmp/.pgpass`, `chmod 0600`, executes `"$@"` **without `exec`** under `set +e`, captures `rc=$?`, ensures `trap` deletes `/tmp/.pgpass` on both success and failure, and exits `$rc`.
3. **Boot Isolated `lex_cls05b2_drill_pg17`:**
   - Start `public.ecr.aws/supabase/postgres:17.12.0.002` with `--pull=never --network lex_cls05b2_drill_net --env-file`, `--label lex.drill.owner=cls05b2`, `--label lex.drill.run_id=<runStamp>`, zero `-p` flags, `lex_cls05b2_drill_pgvol:/var/lib/postgresql/data`, `:ro` mounts (`/drill`, `/stage4`, `/sqltests`), and command `postgres -D /etc/postgresql -c listen_addresses=* -c cron.database_name=lex_cls05b2_restore_db`.
   - Verify via `New-OwnedDockerContainer` (`docker container inspect`) that `obsId == CreateOutputId`, `Name` matches, **both** `lex.drill.owner == cls05b2` and `lex.drill.run_id == <runStamp>` match, `State.Running == true` (catching immediate exit with sanitized log tail), `HostConfig.PublishAllPorts == false`, `HostConfig.PortBindings == {}`, `HostConfig.NetworkMode == lex_cls05b2_drill_net`, `NetworkSettings.Ports == {"5432/tcp":null}` (never treating missing/null port metadata on stopped containers as proof of isolation), and `NetworkSettings.Networks` equals strictly `lex_cls05b2_drill_net`.
4. **Strict Container/Volume/Network/Helper State Separation, Ownership Tracking & Post-Cleanup Absence Verification:**
   - Every Docker resource (`lex_cls05b2_drill_sha256`, `lex_cls05b2_drill_toc`, `lex_cls05b2_drill_net`, `lex_cls05b2_drill_pgvol`, `lex_cls05b2_drill_pg17`) tracks three distinct boolean lifecycle states (`CreationAttempted`, `CreationSucceeded`, `OwnershipVerified`) plus `CreateOutputId`, `UnresolvedPartial`, `VerifiedId`, and `RemovedConfirmed`, stamped with **both** `lex.drill.owner=cls05b2` and `lex.drill.run_id=<runStamp>`.
   - If creation succeeds (`CreationSucceeded = $true`) or fails partially and subsequent `inspect` fails, lacks a matching `CreateOutputId`, or lacks verified `Id`/`Name` + matching `owner` + `run_id`, deletion is **strictly refused** and the resource is marked `UnresolvedPartial = $true` so `finally` emits an explicit `UNRESOLVED_PARTIAL_RESOURCE (MANUAL_CLEANUP_REQUIRED)` cleanup error.
   - During teardown (`Remove-OwnedDrillResources`, reverse order `Helpers -> Container -> Volume -> Network`), every `OwnershipVerified` resource undergoes live pre-delete resource-specific `inspect` verification, `rm` execution, and **independent per-resource post-removal absence verification**. Docker inspection failures (anything other than `No such ...`/`not found`) are reported as `UNRESOLVED_CLEANUP_STATUS` errors, while `$primaryError` is preserved alongside all `$CleanupErrors` (and `Assert-BackupHashesIntact` + independent per-file temp cleanup in `finally` are protected from masking `$primaryError`).
5. **Verify TCP PostgreSQL `17.12` (`170012`) Readiness, Managed Superusers & Create Clean `lex_cls05b2_restore_db`:**
   - Wait inside a bounded `45s` `Stopwatch` loop checking container running state, `pg_isready -h localhost -p 5432 -U supabase_admin -d postgres -t 2` (same TCP path used by subsequent `psql` commands, avoiding Unix-socket `initdb` false readiness), **and** a live TCP `psql` query probe (`SELECT CASE WHEN pg_catalog.pg_is_in_recovery() THEN 0 ELSE 1 END;` returning `1`) before executing preparation SQL.
   - Execute `/drill/00_check_ver.sql` (`170012`), `/drill/00a_check_superusers.sql` (documented runtime preflight gate verifying `postgres` and `supabase_admin` exist in `pg_catalog.pg_roles` with `rolsuper = true`), and `/drill/01_createdb.sql` (`CREATE DATABASE lex_cls05b2_restore_db TEMPLATE template0 ENCODING 'UTF8';`).
6. **Apply Filtered Roles, Capture `pg_default_acl` Lifecycle Evidence Outside `$drillTmp` & Execute Pre-Restore Reset (`02_acl_reset.sql`):**
   - Execute `/drill/roles_filtered.sql` against `lex_cls05b2_restore_db` (`ON_ERROR_STOP=1`).
   - **What Can Be Established Offline vs What Requires Live PG `17.12` Evidence:**
     - *Establishable offline (static documentation + PG `17.12` DDL specification only):* Stage 4B ([stage4_cls04_phase4b_deployment_rehearsal.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_deployment_rehearsal.md#L75-L78)) documented `supabase/postgres:17.12.0.002` `initdb` granting `postgres`-DB `TABLES` default privileges to `anon, authenticated`. Under PostgreSQL `17.12` SQL rules, running the `6` `ALTER DEFAULT PRIVILEGES ... REVOKE ALL ... FROM PUBLIC, anon, authenticated, service_role` statements (`FOR ROLE postgres` and `FOR ROLE supabase_admin` across `TABLES`, `FUNCTIONS`, `SEQUENCES`) before `pg_restore` removes client/`PUBLIC` entries from `acldefault(...)` (leaving at most owner-only `EXECUTE` on `'f'`), after which `pg_restore` replays only the archive's explicit `DEFAULT ACL` statements.
     - *Requires isolated PG `17.12` + post-`#44` archive evidence (NOT verified offline):* No live `SELECT ... FROM pg_default_acl` capture from blank `postgres:17.12.0.002` (`TEMPLATE template0` vs `postgres` DB), no post-`02_acl_reset.sql` capture, and no decoded post-`#44` `-Fc` `DEFAULT ACL` TOC payload exist on disk. **Therefore, safety of the `6` reset statements across the complete lifecycle is NOT claimed offline.** During any authorized isolated run, `/drill/02a_capture_defacl.sql` (using `LEFT JOIN LATERAL pg_catalog.aclexplode(...) ON true` with `acl_state`/`acl_cardinality` so empty `{}` arrays never disappear and stay distinct from zero `pg_default_acl` rows) captures `defacl_postgres_initdb.log`, `defacl_template0_pre_reset.log`, `defacl_post_reset.log`, and `defacl_post_restore.log` into a separate ACL-locked evidence directory (`%TEMP%\lex_cls05b2_defacl_evidence_<stamp>\`) **outside `$drillTmp`**, verified for inheritance & single-SID file ACLs and preserved across `finally` even when `DEFAULT_ACL_ACCEPTANCE_BLOCKED` is thrown.
7. **Restore Custom-Format Archive (`pg_restore --exit-on-error`) & Prepare Isolated Regression Twin (`lex_cls05b2_test_db`):**
   - Run `/drill/exec_tool.sh pg_restore -h localhost -p 5432 -U supabase_admin -d lex_cls05b2_restore_db --no-tablespaces --exit-on-error -v /drill/localexchange_cloud_post_cls04_20261227.dump` (preserving owners/ACLs; never `--no-owner` or `--no-acl`).
   - Capture full output into ACL-locked `$drillTmp\pg_restore.stdout.log` and `$drillTmp\pg_restore.stderr.log`.
   - Require `ExitCode == 0` and `0` `(ERROR|FATAL|WARNING):` lines in `$drillTmp\pg_restore.stderr.log`. If failure/warnings occur, `Save-RestrictedRestoreFailureLog` writes a best-effort-redacted but **potentially sensitive** log to `%TEMP%\lex_cls05b2_restore_failure_<stamp>\pg_restore.stderr.restricted.log` (directory + file ACLs locked strictly to current user SID, explicitly warning that regex redaction does **not** guarantee removal of SQL literals or PII) outside `$drillTmp` so `finally` does **not** delete it, prints only the exit code, match count, and protected file path (never raw stderr lines), and wipes `$drillTmp`.
   - After primary post-restore validation (`Step 3.1–3.2`) runs read-only against `lex_cls05b2_restore_db`, restore the same decrypted archive cleanly into isolated `lex_cls05b2_test_db` (`TEMPLATE template0`, `roles_filtered_test.sql`, `02_acl_reset.sql`, `pg_restore`) so the `28`-suite SQL regression harness runs free of `pg_cron` interference (`cron.database_name=lex_cls05b2_restore_db`) while leaving `lex_cls05b2_restore_db` and `cron.job` completely untouched.

---

## 5. Step 3 — Mandatory Non-Mutating Post-Restore Validation Gate (`03_assert_invariants.sql`)

Every validation step runs strictly **read-only** (`ON_ERROR_STOP=1`) and **fails closed** (never patch `ALTER PUBLICATION`, `CREATE EXTENSION`, grants, or roles to mask a defect):

1. **Report-Mode Audit ([stage4_cls04_phase4b_post_deployment_validation.sql](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql)):**
   Run via `/drill/exec_tool.sh psql ... -X -v ON_ERROR_STOP=1 -f /stage4/stage4_cls04_phase4b_post_deployment_validation.sql` into `$drillTmp\post_validation.stdout.log`.
2. **Fail-Closed Catalog, Security, Privilege, Default-ACL & Baseline Assertions (`/drill/03_assert_invariants.sql`):**
   - **Schemas & Managed Tables:** `11` schemas (`auth`, `cron`, `extensions`, `graphql`, `graphql_public`, `private`, `public`, `realtime`, `storage`, `supabase_migrations`, `vault`); `auth` (`27` tables), `storage` (`10` tables).
   - **Migrations:** `44/44` total and distinct versions (`min = 202611270001`, `max = 20261226180000`, `20261226132352` present).
   - **All `29` Named Public Tables, PKs, RLS & Ownership:** Exact `29`-table roster present (`relkind IN ('r','p')`), `29/29` `relrowsecurity = true`, `29/29` owned by `postgres`, `29/29` carry `contype = 'p'` Primary Key.
   - **Extensions (`7/7` Exact Name + Version Parity) & PostGIS SRID `4326`:** Assert exact `extversion` for all `7` extensions (`pg_cron = 1.6.4`, `pg_stat_statements = 1.11`, `pgcrypto = 1.3`, `plpgsql = 1.0`, `postgis = 3.3.7`, `supabase_vault = 0.3.2`, `uuid-ossp = 1.1`); exact `3` `geography(Point,4326)` columns (`liquidity_intents.approx_location`, `location_proposals.exact_point`, `temporary_location_shares.current_point`); `idx_liquidity_intents_approx_location_gist`; plus read-only `extensions.ST_AsText`, `extensions.ST_DWithin`, and `extensions.ST_GeoHash` functional probe.
   - **`9.5` `SECURITY DEFINER` (`97/97`) & Function ACLs (`PUBLIC` OID `0` checked via `proacl IS NULL` + `aclexplode(proacl)`):** Verify `anon`/`authenticated` `USAGE` and `PUBLIC` (`OID 0`) grants on `private` schema are zero; verify `health_ping()` grants `anon`/`authenticated`/`service_role` with `PUBLIC` (`OID 0`) revoked; verify zero other non-extension `public` functions grant `PUBLIC` (`OID 0`) or `anon`.
   - **Default ACL (`pg_default_acl` Fail-Closed Gate — `BLOCKED` Until Authoritative Post-`#44` & PG `17.12` Evidence Obtained):**
     - **Authoritative Evidence Finding:** The `48`-privilege matrix below reflects `#30` (`pre_cls04`) Cloud [schema.sql](file:///C:/LocalExchangeBackups/localexchange_cloud_pre_cls04_20261226_091350/schema.sql#L11848-L11871) plus static inspection of migrations `#01–#44` (`0` `ALTER DEFAULT PRIVILEGES` statements). It is **NOT authoritative proof of post-`#44` Cloud catalog state** (`#30` is treated strictly as a provisional reference, never definitive `#44` proof, and `schema.sql` `L11858–L11861` omits `REVOKE ALL ON FUNCTIONS FROM PUBLIC`). **Because neither decoded post-`#44` `DEFAULT ACL` TOC entries nor live isolated PG `17.12` before/after-reset/after-restore `pg_default_acl` captures are available offline, the Default ACL Acceptance Gate is explicitly `BLOCKED` (`$Post44DefaultAclEvidenceVerified = $false`).**
     - **Fail-Closed SQL Assertions Preserved (`9.8`):** Do **not** remove restored `pg_default_acl` rows. Using `pg_catalog.aclexplode(d.defaclacl)` on schema `public`:
       1. Reject ANY `pg_default_acl` grant to `PUBLIC` (`grantee = 0`).
       2. Reject ANY creator role (`defaclrole`) not in `('postgres', 'supabase_admin')` regardless of grantee. For `supabase_admin`, allow at most empty `{}` OR owner-only `('supabase_admin', 'f', 'supabase_admin', 'EXECUTE', false)`; fail closed on ANY `TABLES`/`SEQUENCES` default ACL or ANY `supabase_admin` grant to `PUBLIC`, `anon`, `authenticated`, `service_role`, or `postgres` (or `is_grantable = true`).
       3. Enforce bidirectional `FULL OUTER JOIN` comparison against the provisional `#30` `48`-privilege reference (`postgres` × `{'r':8,'S':3,'f':1}` × `{'postgres','anon','authenticated','service_role'}`, `is_grantable = false`), failing closed on **any** mismatch, extra grant, missing grant, or `is_grantable = true`, **while blocking overall acceptance** until post-`#44` evidence confirms or updates the reference matrix.
   - **Independent Per-Privilege Object ACL Checks (`aclexplode()` for `PUBLIC` OID `0` + Role Checks Across `29` Tables, Sequences & Functions):**
     - **Never** use invalid `has_table_privilege('public', ...)` or `has_function_privilege('public', ...)` calls. Check `PUBLIC` strictly via PostgreSQL catalog `aclexplode()` with **`grantee = 0`** (plus `proacl IS NULL` default-PUBLIC-EXECUTE detection on `pg_proc`), checking individual privileges rather than aggregate checks!
     - **Functions & `private` Schema:** On all `97` `SECURITY DEFINER` functions (`public` + `private`), all non-extension `public` functions (requiring `health_ping()` = `anon`/`authenticated`/`service_role` with `PUBLIC` revoked, and `0` `anon`/`PUBLIC` elsewhere), `submit_user_report(...)`, and all `14` Edge/Lifecycle RPCs, verify `p.proacl IS NOT NULL` AND `0` `aclexplode(p.proacl)` rows have `grantee = 0 AND privilege_type = 'EXECUTE'`. Verify `private` schema has `0` `PUBLIC` (`grantee = 0`) and `0` `anon`/`authenticated` privileges.
     - **Sequences (`public`):** `0` sequences grant `'USAGE'`, `'SELECT'`, or `'UPDATE'` to `PUBLIC` (`aclexplode` `grantee = 0`), `anon`, or `authenticated`.
     - **Tables (`29`) & Columns:** Check `'SELECT'`, `'INSERT'`, `'UPDATE'`, `'DELETE'`, `'TRUNCATE'`, `'MAINTAIN'`, `'REFERENCES'`, `'TRIGGER'` **independently**:
       - `PUBLIC` (`grantee = 0` via `aclexplode(c.relacl)` AND `aclexplode(a.attacl)`): **`0` matches** on every individual privilege across all `29/29` tables and all non-dropped columns.
       - `anon`: **`false`** independently on every privilege across all `29/29` tables.
       - `service_role` & `postgres`: **`true`** independently (`AND`) for all `8` privileges across all `29/29` tables.
       - `authenticated`: `INSERT`, `TRUNCATE`, `MAINTAIN`, `REFERENCES`, `TRIGGER` all **`false`** across `29/29` tables; `DELETE` **`true` strictly on `public.device_tokens`** (`false` on `28/29`); table-level/column `UPDATE` `false` on `27/29`, column-scoped ONLY to `(last_read_at, is_muted)` on `conversation_participants` and `(read_at)` on `notification_events` (zero table-wide `UPDATE` grant in `relacl`); `SELECT` **`false`** on the `6` server/RPC-only tables and `true` (RLS-gated) on the remaining `23/29`.
       - Explicit assertions on **`public.audit_logs`**, **`public.dispute_assignment_history`**, and **`public.user_reports`** confirming `PUBLIC` (`OID 0` table+column = `0`), `anon` (all `false`), `authenticated` (`SELECT = true`, all `7` write/maintain/DDL flags `false`), and `service_role`/`postgres` (all `8` flags `true`), plus `submit_user_report(...)` `service_role`-only (`PUBLIC` OID `0` `false`).
   - **All `7` Flags of `supabase_realtime_admin`:** Assert `rolsuper = false`, `rolinherit = false`, `rolcreaterole = false`, `rolcreatedb = false`, `rolcanlogin = false`, `rolbypassrls = false`, `rolreplication = false`, and `0` `public.*` grants.
   - **All `20` Named Triggers (`6` Security + `14` `updated_at`), Indexes, Constraints & `*_paise` BIGINT:**
     - Assert every single one of the **`6`** security/immutability triggers (`(audit_logs, trg_audit_logs_immutable_row)`, `(audit_logs, trg_audit_logs_immutable_truncate)`, `(dispute_assignment_history, trg_dispute_assignment_history_immutable_row)`, `(dispute_assignment_history, trg_dispute_assignment_history_immutable_truncate)`, `(messages, trg_messages_before_update_guard)`, `(user_blocks, trg_user_blocks_revoke_location_shares)`) **AND** all **`14`** `updated_at` triggers (`platform_users`, `user_profiles`, `verification_records`, `liquidity_intents`, `match_requests`, `match_allocations`, `exchange_sessions`, `temporary_location_shares`, `conversations`, `user_reports`, `disputes`, `appeals`, `device_tokens`, `account_deletion_requests`) exist as non-internal enabled (`tgenabled <> 'D'`) triggers in `public` (exact `20/20` coverage, no unverified comments or subset checks).
     - Required critical indexes: `idx_liquidity_intents_approx_location_gist`, `uq_match_requests_pending_pair`, `uq_match_requests_pending_unordered_pair`, `uq_match_allocations_request_idempotency`, `uq_location_proposals_one_approved_per_session`, `uq_location_proposals_one_open_per_session`, `uq_verification_records_user_type_verified`, `uq_user_reports_open_interaction`, `idx_user_reports_queue_created_desc`, `idx_user_reports_priority_queue`, `uq_account_deletion_active_per_user`, `idx_notification_events_outbox_pending`, `idx_messages_conv_created_asc`, plus core `liquidity_intents` CHECK constraints (`chk_liquidity_intents_opposite_types`, `chk_liquidity_intents_capacity_invariant`, `chk_liquidity_intents_window`).
     - All `*_paise` columns (`>= 9`) in `public` strictly use `bigint` (`0` non-`bigint`).
   - **RPC Contracts & RLS Policies:** Strict `provision_user()` (`v_phone_confirmed_at IS NOT NULL`, `AND NULLIF`, and zero `OR NULLIF` fallback), `14/14` Edge/Lifecycle RPC contracts, `5/5` CLS-02 `TimeZone=UTC` RPCs, and expected `pg_policies` on `disputes` & `audit_logs`.
   - **Realtime & Cron:** `pg_publication_tables` for `supabase_realtime` equals strictly `ARRAY['public.conversations']` (`puballtables = false`, `public.messages` excluded); `cron.job` contains strictly the `2` expected active jobs (`lex_expire_stale_lifecycle_records` `* * * * *`, `lex_cleanup_expired_idempotency_keys` `0 * * * *`).
   - **Baseline Auth & Domain Row Parity (Zero PII Printed):**
     - `auth.users = 6`, `auth.users(phone_confirmed_at IS NOT NULL) = 4`, `auth.identities = 6`, `auth.mfa_factors = 0`, `vault.secrets = 0`, `storage.buckets = 0`, `storage.objects = 0`.
     - `platform_users = 4`, `verification_records(status='verified') = 4`, `user_profiles(basic_verification_status='phone_verified') = 4`, `liquidity_intents = 2`, `match_requests = 1`, `match_allocations = 1`, `conversations = 1`, `match_events = 6`, `notification_events = 7`, `reputation_events = 2`, `audit_logs = 21`, `messages = 0`, `disputes = 0`, `user_reports = 0`, `user_blocks = 0`, `call_sessions = 0`, `temporary_location_shares = 0`, `appeals = 0`, `device_tokens = 0`, `idempotency_keys = 0`, `account_deletion_requests = 0`.
3. **Classified `28`-Suite SQL Regression Verification (`1` Read-Only + `26` Transactionally Rolled Back + `1` `BLOCKED` Verbatim), `pg_cron` Race Isolation & Rollback Scope Boundaries:**
   - **Cron Job Impact Analysis & Isolated Test-Database Strategy (`AUD-MED-06`):**
     - `cron.job` contains `2` active jobs: `lex_expire_stale_lifecycle_records` (`* * * * *` -> `public.expire_stale_lifecycle_records()` -> `public._run_lifecycle_expiry(NULL)`) and `lex_cleanup_expired_idempotency_keys` (`0 * * * *` -> `public.cleanup_expired_idempotency_keys(5000)`).
     - `_run_lifecycle_expiry(NULL)` expires overdue rows (`match_requests`, `match_allocations`, `liquidity_intents`) and writes `exchange_sessions`, `location_proposals`, `conversations`, `intent_status_history`, `match_events`, `notification_events`, and `audit_logs` in independent committed background transactions whenever `cron.database_name` matches and snapshot timestamps have aged past `now()`.
     - **Isolated Strategy:** Keep `lex_cls05b2_restore_db` (`cron.database_name=lex_cls05b2_restore_db`) completely untouched by regression tests to preserve original restored database evidence without disabling, deleting, or modifying `cron.job` or source backups. Restore a clean twin database `lex_cls05b2_test_db` (`TEMPLATE template0`, `roles_filtered_test.sql`, `02_acl_reset.sql`, `-Fc` `pg_restore` from the same decrypted archive), verify `03_assert_invariants.sql` on `lex_cls05b2_test_db` (verifying `cron.job` remains intact while `pg_cron` cannot schedule background mutations on `lex_cls05b2_test_db`), and run all `28` `supabase/tests/*.sql` suites against `lex_cls05b2_test_db`, monitoring `cron.job_run_details` separately on both `lex_cls05b2_test_db` (`0` runs expected) and `lex_cls05b2_restore_db` (`CRON_BG` telemetry).
     - *Runtime verification still required:* Observe live `pg_cron` behavior (`cron.job.database` vs `-c cron.database_name=lex_cls05b2_restore_db`), confirm `0` `pg_cron` mutations inside `lex_cls05b2_test_db`, and distinguish any minute-boundary background ticks on `lex_cls05b2_restore_db` via `cron.job_run_details`.
   - Assert exact suite count `28` under `supabase/tests/*.sql`. Each executable SQL file runs in its own isolated `psql -X -v ON_ERROR_STOP=1 -f` process (never `-1`) against `lex_cls05b2_test_db`, bracketed by pre- and post-execution **`04_row_sig.sql`** multi-layer snapshots.
   - **What `BEGIN; ... ROLLBACK;` Guarantees vs What It Does NOT Guarantee:**
     - *Guaranteed rolled back atomically:* All heap DML (`INSERT`/`UPDATE`/`DELETE`) across `public`/`auth`/`storage`, transactional DDL (`CREATE TEMP TABLE`, tx-local `CREATE/DROP FUNCTION` & `CREATE/DROP TRIGGER` inside `verify_stage4_cls02_part2_admin_user_reports.sql`), `TRUNCATE` inside `BEGIN...ROLLBACK`, and transaction-local GUCs (`SET LOCAL ROLE`, `set_config(..., true)`). Each `psql` process exit also discards session-scoped GUCs/memory.
     - *NOT rolled back by `BEGIN; ... ROLLBACK;`:*
       1. **Sequences (`nextval`/`setval`):** All `29` `public` domain tables use UUID keys (`0` `public` sequences in `#30` `schema.sql` / migrations `#01–#44`), while `cron.jobid_seq`, `cron.runid_seq`, `realtime.subscription_id_seq`, and `auth.refresh_tokens_id_seq` exist in managed schemas (`verify_stage4_39_batch1.sql` and `verify_stage4_42_idempotency_retention.sql` guard `cron.schedule` behind `IF NOT EXISTS`, which skips when Cloud's `2` jobs exist, though any `cron.schedule()` or sequence call would permanently increment sequences). `04_row_sig.sql` checks all non-`cron.runid_seq` `pg_sequences` explicitly.
       2. **`pg_cron` Background Worker Side Effects (Isolated to `lex_cls05b2_restore_db`):** Any `:00` minute tick under `cron.database_name=lex_cls05b2_restore_db` writes `cron.job_run_details` (`cron.runid_seq`) on `lex_cls05b2_restore_db`, never on `lex_cls05b2_test_db`.
       3. **`pg_stat_statements`, `pg_stat_*`, Heap Dead Tuples & `pg_wal`:** Query execution permanently updates relation/function/statement counters, leaves rolled-back dead tuples (`n_dead_tup`) until autovacuum, and writes WAL. Zero-row-count changes alone are **never** treated as proof of zero side effects.
   - **Extended Privacy-Safe `04_row_sig.sql` Verification:** Executes inside `BEGIN; ... ROLLBACK;` with session-local `pg_temp` table scanner (`\set QUIET on`) capturing:
     - `[CATALOG]` SHA-256 metadata digest across non-system schemas (`nspname`, `nspacl`), `public`/`private`/`auth`/`storage`/`vault`/`supabase_migrations`/`cron` objects (`relkind`, `relrowsecurity`, `relowner`, `relacl`), `public`/`private` column ACLs (`attacl`), `public`/`private` functions (`prosecdef`, `proconfig`, `proacl`), `public`/`auth`/`storage` triggers and RLS policies, `pg_default_acl`, `pg_extension`, `pg_roles` (all 7 flags), and `pg_publication_tables`;
     - `[SEQUENCES]` state (`pg_catalog.pg_sequences` across all non-system/non-`cron.runid_seq` sequences);
     - **`[TBL]`** signatures across **all** base/partitioned tables in `public` (`29`), `private`, `auth` (`27`), `storage` (`10`), `vault`, `supabase_migrations`, and `cron.job` (`>= 68` tables) computing **`count(*)` AND deterministic per-row sorted SHA-256(`row_to_json(t)::text`)** (detecting in-place `UPDATE`s with zero PII emitted);
     - Separate `[CRON_BG]` telemetry (`cron.job_run_details` count/max(`runid`) + `cron.runid_seq`). Any `CATALOG`, `SEQUENCES`, or `TBL` digest/count drift (or unexpected `CRON_BG` activity inside `lex_cls05b2_test_db`) aborts immediately naming the exact diverging artifact.
     - **Read-Only (`1`):** `verify_stage2_schema.sql` (`DO $$` catalog check only, `0` DML/DDL, `0` `BEGIN`/`COMMIT`, compatible with `>= 25` tables).
     - **Transactionally Rolled Back (`26`):** `verify_day3_conversations_and_chat.sql` and all `25` non-4.13A `verify_stage4_*` files (`BEGIN; ... ROLLBACK;`, `0` `COMMIT;`, `0` post-`ROLLBACK;` queries; `4` use tx-local `TEMP TABLE`s, `1` creates/drops tx-local `pg_temp` functions & `notification_events` triggers inside `BEGIN...ROLLBACK`, `2` guard `cron.schedule` behind `IF NOT EXISTS`). Note `verify_stage4_phase4_2_def03_def04.sql` only mentions HTTP in negative assertions verifying zero Vault/pg_net secret dispatch, and `verify_stage4_phase4_2_account_deletion.sql` only passes a literal error-code string (`'http_503'`) to `complete_account_deletion_auth_cleanup(...)` with zero outbound HTTP calls.
     - **`BLOCKED` Verbatim on Populated Snapshot (`1`):** [verify_stage4_13_a_fixtures.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql) runs transactional tests at `L1–L697` ending in `ROLLBACK;` at `L698`, **but** appends an empty-database zero-row assertion at `L700–L726` (`'0|0|...|0'` across `11` tables) that deterministically fails on populated Cloud snapshots. Verbatim file execution is explicitly **`BLOCKED`**; the safe isolated alternative extracts `L1..L698` into `$drillTmp\inner_413a.sql` (bracketed by pre/post `04_row_sig.sql` checks), combines `stdout` + `stderr`, and asserts all **`24`** `STAGE413A_PASS|<key>|` checks (`ID-SETUP`, `SCN-D-DISCOVERY`, `SCN-D-PROPOSAL`, `SCN-D-TTL-CHECK`, `SCN-D-SHARES`, `SCN-E-NEG-DIRECT-SEL`, `SCN-E-NEG-OUTSIDER`, `SCN-E-NEG-DIRECT-INS`, `SCN-E-NEG-EMPTY`, `SCN-E-NEG-2001`, `SCN-C-E-BLOCKED-MSG`, `SCN-C-HELPERS`, `SCN-C-MATCH-DISC`, `SCN-C-UNBLOCK`, `SCN-E-IDEMPOTENT`, `SCN-B-E-READONLY`, `SCN-B-CASCADE`, `SCN-A-PARTICIPANT`, `SCN-F-AAL1-CLAIM`, `SCN-F-UNASSIGNED`, `SCN-F-SELF-GUARD`, `SCN-F-AAL2-FLOW`, `SCN-F-IMMUT-AUDIT`, `SCN-F-IMMUT-HIST`) pass with intact `04_row_sig.sql` core state. Full unmodified `L1–L726` execution is separately safe only on an empty pre-data `--schema-only` clone.
4. **Measured RTO:** Log total drill duration against `<= 60m` / `<= 4h` targets.

---

## 6. External Recovery Dependencies (Non-PostgreSQL Scope — Application Recovery)

**Database restoration is NOT complete application recovery.** A passing `-Fc` PostgreSQL restore recovers database schemas, rows, policies, functions, migrations, publications, and `cron.job` metadata only. Full service restoration requires separately recovering/configuring:

| # | External Dependency | Current State (`odfnltinkpjwsafvjbon`) | Required Application Recovery Action |
|---:|---|---|---|
| 1 | **Supabase Auth Config, SMS/TRAI DLT, `test_otp`, `site_url`, MFA/TOTP** | Twilio configured (`US +1` trial), `2` remote `test_otp` entries, `site_url = http://localhost:3000`, `leaked_password_protection` off, `0` MFA factors | Reconfigure TRAI DLT / Twilio / Send SMS Hook, delete `test_otp` overrides, set HTTPS `site_url`, enable TOTP MFA & Leaked Password Protection, and onboard verified staff + AAL2 factors. |
| 2 | **Edge Functions (`3`) & Secrets** | `0 / 3` deployed (`expire-stale-allocations`, `request-account-deletion`, `reconcile-account-deletions`) | Run `deno test` gate, deploy all `3` from Git `supabase/functions/`, and provision `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`. |
| 3 | **GitHub Actions & Repo Secrets** | `.github/workflows/reconcile_account_deletions.yml` | Set repository secrets `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY`; verify manual `workflow_dispatch` HTTP `200` (`ok: true`). |
| 4 | **Supabase Vault Secrets** | `0` secrets currently | Re-create `local_exchange_supabase_url` and `local_exchange_service_role_key` from encrypted secret vault if using `invoke_account_deletion_reconcile_edge_worker()`. |
| 5 | **Storage Binary Objects** | `0` buckets / `0` objects | Restore binary object buckets/files from off-site object storage if populated post-launch. |
| 6 | **`env.prod.local.json`** | Absent (`False`) | Recreate gitignored production `--dart-define-from-file` config (`APP_ENV=production`, HTTPS URL, publishable anon key only) at release cutover. |
| 7 | **Restricted Google Maps Release API Key** | Single `MAPS_API_KEY` in `android/key.properties` | Configure dedicated `MAPS_API_KEY_RELEASE` restricted in Google Cloud Console to `com.localexchange.local_exchange` + upload/Play App Signing SHA-1. |
| 8 | **Android Upload Keystore** | `C:\LocalExchangeSigning\localexchange-upload.jks` + `android/key.properties` | Maintain encrypted offline escrow of `.jks`, alias, and passwords outside Git. |
| 9 | **Post-Restore Account Deletion Sync & PITR** | `0` pending deletion rows; `pitr_enabled: false` | After any production restore with deletion traffic, invoke `reconcile-account-deletions` to sync `anonymized_pending_auth` rows with GoTrue `auth.users`; enable Supabase Pro + 7-day PITR on production. |

---

## 7. Corrected Reference Execution Script *(PowerShell 5.1 — DO NOT EXECUTE WITHOUT AUTHORIZATION)*

```powershell
# ==============================================================================
# AUTHORIZATION REQUIRED: DO NOT RUN WITHOUT EXPLICIT OWNER APPROVAL
# Windows PowerShell 5.1 Isolated Restore Drill Controller (CLS-05B.2 Audit-Remediated)
# ==============================================================================
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$BackupDir      = 'C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227'
$PrevBkDir      = 'C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350'
$RepoRoot       = 'C:\Projects\LocalExchange'
$PgImage        = 'public.ecr.aws/supabase/postgres:17.12.0.002'
$DrillNet       = 'lex_cls05b2_drill_net'
$DrillVol       = 'lex_cls05b2_drill_pgvol'
$DrillCtr       = 'lex_cls05b2_drill_pg17'
$DrillHelperSha = 'lex_cls05b2_drill_sha256'
$DrillHelperToc = 'lex_cls05b2_drill_toc'
$DrillDb        = 'lex_cls05b2_restore_db'
$TestDb         = 'lex_cls05b2_test_db'
$Utf8NoBom      = New-Object System.Text.UTF8Encoding($false)

# Best-effort temporary file overwrite + removal (NOT claimed as physical SSD forensic erasure)
function Clear-DrillTempFile {
    param([string]$PathToWipe)
    if ([string]::IsNullOrWhiteSpace($PathToWipe) -or -not (Test-Path -LiteralPath $PathToWipe -PathType Leaf)) { return }
    $item = Get-Item -LiteralPath $PathToWipe -Force
    if (($item.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
        $item.Attributes = ($item.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly))
    }
    $len = [int64]$item.Length
    if ($len -gt 0) {
        $zeros = New-Object byte[] 65536
        $fs = [System.IO.File]::Open($PathToWipe, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        try {
            $rem = $len
            while ($rem -gt 0) {
                $n = [int][Math]::Min($rem, $zeros.Length)
                $fs.Write($zeros, 0, $n)
                $rem -= $n
            }
            $fs.Flush()
        }
        finally { $fs.Dispose() }
    }
    Remove-Item -LiteralPath $PathToWipe -Force
}

function Assert-PathAclLockedToCurrentUser {
    param(
        [Parameter(Mandatory)][string]$PathToCheck,
        [switch]$ExpectDirectory
    )
    if (-not (Test-Path -LiteralPath $PathToCheck)) {
        throw "ACL_VERIFICATION_FAILED: Path does not exist: $PathToCheck"
    }
    $currentSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = Get-Acl -LiteralPath $PathToCheck
    if (-not $acl.AreAccessRulesProtected) {
        throw "ACL_VERIFICATION_FAILED: NTFS inheritance is not disabled on $PathToCheck"
    }
    $rules = @($acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]))
    if ($rules.Count -eq 0) {
        throw "ACL_VERIFICATION_FAILED: No ACL entries present on $PathToCheck"
    }
    $hasMatchingFullControl = $false
    $reqInherit = ([System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit)
    foreach ($rule in $rules) {
        if ($rule.IsInherited) {
            throw "ACL_VERIFICATION_FAILED: Unexpected inherited ACE detected on $PathToCheck"
        }
        if ($rule.AccessControlType -ne [System.Security.AccessControl.AccessControlType]::Allow) {
            throw "ACL_VERIFICATION_FAILED: Unexpected non-Allow ACE detected on $PathToCheck"
        }
        if ($rule.IdentityReference.Value -ne $currentSid.Value) {
            throw "ACL_VERIFICATION_FAILED: Non-owner SID ($($rule.IdentityReference.Value)) has ACE on $PathToCheck"
        }
        if (($rule.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::FullControl) -eq [System.Security.AccessControl.FileSystemRights]::FullControl) {
            if (-not $ExpectDirectory -or (($rule.InheritanceFlags -band $reqInherit) -eq $reqInherit)) {
                $hasMatchingFullControl = $true
            }
        }
    }
    if (-not $hasMatchingFullControl) {
        throw "ACL_VERIFICATION_FAILED: Current user SID lacks expected FullControl/inheritance ACE on $PathToCheck"
    }
}

function New-AclLockedDirectory {
    param([Parameter(Mandatory)][string]$DirPath)
    if (Test-Path -LiteralPath $DirPath) { throw "Refusing pre-existing directory: $DirPath" }
    [void][System.IO.Directory]::CreateDirectory($DirPath)
    $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
        $sid,
        [System.Security.AccessControl.FileSystemRights]::FullControl,
        ([System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit),
        [System.Security.AccessControl.PropagationFlags]::None,
        [System.Security.AccessControl.AccessControlType]::Allow
    )
    $acl.SetAccessRule($rule)
    Set-Acl -LiteralPath $DirPath -AclObject $acl
    Assert-PathAclLockedToCurrentUser -PathToCheck $DirPath -ExpectDirectory
    return $DirPath
}

function Set-FileAclLockedToCurrentUser {
    param([Parameter(Mandatory)][string]$FilePath)
    $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $fAcl = New-Object System.Security.AccessControl.FileSecurity
    $fAcl.SetAccessRuleProtection($true, $false)
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
        $sid,
        [System.Security.AccessControl.FileSystemRights]::FullControl,
        [System.Security.AccessControl.AccessControlType]::Allow
    )
    $fAcl.SetAccessRule($rule)
    Set-Acl -LiteralPath $FilePath -AclObject $fAcl
    Assert-PathAclLockedToCurrentUser -PathToCheck $FilePath
}

function Write-LockedUtf8File {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [AllowEmptyString()][Parameter(Mandatory)][string]$Content
    )
    [System.IO.File]::WriteAllText($FilePath, $Content, $Utf8NoBom)
    Set-FileAclLockedToCurrentUser -FilePath $FilePath
}

function Write-LockedUtf8Lines {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [AllowEmptyString()][AllowEmptyCollection()][Parameter(Mandatory)][string[]]$Lines
    )
    $joined = if ($Lines.Count -eq 0) { '' } else { (($Lines -join "`n") + "`n") }
    Write-LockedUtf8File -FilePath $FilePath -Content $joined
}

function Format-Win32CommandLineArgument {
    param([AllowEmptyString()][Parameter(Mandatory)][string]$Arg)
    if ($Arg.Length -eq 0) { return '""' }
    if ($Arg -notmatch '[\s"\t\n\v]') { return $Arg }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $bsCount = 0
    foreach ($ch in $Arg.ToCharArray()) {
        if ($ch -eq '\') {
            $bsCount++
        } elseif ($ch -eq '"') {
            if ($bsCount -gt 0) { [void]$sb.Append(('\' * ($bsCount * 2))) }
            $bsCount = 0
            [void]$sb.Append('\"')
        } else {
            if ($bsCount -gt 0) { [void]$sb.Append(('\' * $bsCount)) }
            $bsCount = 0
            [void]$sb.Append($ch)
        }
    }
    if ($bsCount -gt 0) { [void]$sb.Append(('\' * ($bsCount * 2))) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Format-SafeErrorExcerpt {
    param(
        [AllowEmptyString()][string]$Text,
        [int]$MaxLength = 400
    )
    if ([string]::IsNullOrWhiteSpace($Text)) { return '<empty>' }
    $r = ($Text -replace "[\r\n\t]+", ' ').Trim()
    $r = $r -replace 'postgres(?:ql)?://[^\s''"]+', '<REDACTED_URI>'
    $r = $r -replace '(?i)\bBearer\s+[A-Za-z0-9\-._~+/]+=*', 'Bearer <REDACTED_TOKEN>'
    $r = $r -replace '\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b', '<REDACTED_JWT>'
    $r = $r -replace '(?i)(password|pgpassword|secret|token|apikey|authorization)\s*[=:]\s*(?:''[^'']*''|"[^"]*"|[^\s,;''"]+)', '$1=<REDACTED>'
    $r = $r -replace '\+[1-9][0-9]{7,14}', '<REDACTED_PHONE>'
    if ($r.Length -gt $MaxLength) {
        return ($r.Substring(0, $MaxLength) + '...[TRUNCATED]')
    }
    return $r
}

function Invoke-NativeChecked {
    param(
        [Parameter(Mandatory)][string]$ExePath,
        [AllowEmptyString()][Parameter(Mandatory)][string[]]$ArgList,
        [string]$StdOutLog = '',
        [string]$StdErrLog = ''
    )
    $quotedArgs = New-Object System.Collections.Generic.List[string]
    foreach ($a in $ArgList) {
        $quotedArgs.Add((Format-Win32CommandLineArgument -Arg $a))
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $ExePath
    $psi.Arguments = ($quotedArgs -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $Utf8NoBom
    $psi.StandardErrorEncoding = $Utf8NoBom
    $psi.CreateNoWindow = $true
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    try {
        [void]$p.Start()
        $errTask = $p.StandardError.ReadToEndAsync()
        $stdout = $p.StandardOutput.ReadToEnd()
        $p.WaitForExit()
        $stderr = $errTask.GetAwaiter().GetResult()
        if ($StdOutLog) { Write-LockedUtf8File -FilePath $StdOutLog -Content $stdout }
        if ($StdErrLog) { Write-LockedUtf8File -FilePath $StdErrLog -Content $stderr }
        return [pscustomobject]@{ ExitCode = [int]$p.ExitCode; Stdout = $stdout; Stderr = $stderr }
    }
    finally { $p.Dispose() }
}

function Assert-BackupHashesIntact {
    param(
        [Parameter(Mandatory)][string]$PostDir,
        [Parameter(Mandatory)][string]$PrevDir
    )
    $expectedPostHashes = @{
        'localexchange_cloud_post_cls04_20261227.dump.enc' = 'DA7A35074948ACA0772B1EBB96DDCBEB493198FD5D5D6B61EFA3616B8B60BC13'
        'roles.sql.enc'                                    = 'B0D46359DA21B2A335C55557570AF8C02829DEE7528252DB5320F18CC529C981'
        'backup_manifest.json'                             = '3DFB0A104939FF58852864BC4283C8836CA6E171F436152D0650BA856A6AB668'
        'SHA256SUMS.txt'                                   = '8FA6B0A1FAF9601046E7F47DC731989CE9C531BECEAB8FF7DBB2C969E2F5B066'
    }
    $expectedPrevHashes = @{
        'roles.sql'                       = '25873CEC56A2CC6514E204F420231777F85C03DA818CAA7090CDCDFA89776ECD'
        'schema.sql'                      = '09BC94A060F16324AEDF4A3DA4C4B1A299A43B242F1C2DC3D2D73C83CB1EB6E3'
        'data.sql'                        = '261DD1F648E1DD4EDC6295E80D375AFC8907060353EB4904527F2D14C7C1A4A7'
        'platform_excluded_metadata.json' = '9AF2E2724048E85CF159C1D108A5DFE436C6F9094B37BB187775D807446E47D0'
    }
    $failures = New-Object System.Collections.Generic.List[string]
    foreach ($fn in $expectedPostHashes.Keys) {
        $fp = Join-Path $PostDir $fn
        if (-not (Test-Path -LiteralPath $fp -PathType Leaf)) {
            $failures.Add("Missing post-CLS-04 artifact: $fp")
        } elseif ((Get-FileHash -LiteralPath $fp -Algorithm SHA256).Hash.ToUpperInvariant() -ne $expectedPostHashes[$fn]) {
            $failures.Add("Post-CLS-04 SHA-256 mismatch: $fp")
        }
    }
    foreach ($fn in $expectedPrevHashes.Keys) {
        $fp = Join-Path $PrevDir $fn
        if (-not (Test-Path -LiteralPath $fp -PathType Leaf)) {
            $failures.Add("Missing pre-CLS-04 artifact: $fp")
        } elseif ((Get-FileHash -LiteralPath $fp -Algorithm SHA256).Hash.ToUpperInvariant() -ne $expectedPrevHashes[$fn]) {
            $failures.Add("Pre-CLS-04 SHA-256 mismatch: $fp")
        }
    }
    return ,([string[]]$failures.ToArray())
}

function Resolve-PgIdentToken {
    param([Parameter(Mandatory)][string]$Token)
    $s = $Token.Trim()
    if ($s -match '^"((?:[^"]|"")+)"$') {
        $unq = $Matches[1].Replace('""', '"')
        if ($unq.Length -lt 1 -or $unq.Length -gt 63 -or $unq -match '[\x00-\x1F]') { return $null }
        return $unq
    }
    # Strictly forbid unquoted hyphens or punctuation outside ASCII PostgreSQL unquoted identifier rules
    if ($s -match '^[A-Za-z_][A-Za-z0-9_\$]{0,62}$') {
        if ($s -ieq 'PUBLIC') { return 'PUBLIC' }
        return $s.ToLowerInvariant()
    }
    return $null
}

function Format-PgQuotedIdent {
    param([Parameter(Mandatory)][string]$Ident)
    return ('"' + $Ident.Replace('"', '""') + '"')
}

function Format-PgSingleQuoted {
    param([Parameter(Mandatory)][string]$Val)
    return ("'" + $Val.Replace("'", "''") + "'")
}

function Save-RestrictedRestoreFailureLog {
    param(
        [Parameter(Mandatory)][string]$SourceErrLog,
        [Parameter(Mandatory)][string]$RunStamp
    )
    $failDir = New-AclLockedDirectory -DirPath (Join-Path $env:TEMP ("lex_cls05b2_restore_failure_" + $RunStamp))
    $destPath = Join-Path $failDir 'pg_restore.stderr.restricted.log'
    $headerBanner = @(
        '# =============================================================================='
        '# POTENTIALLY SENSITIVE FAILURE DIAGNOSTIC LOG (ACL-RESTRICTED TO CURRENT USER)'
        '# WARNING: Best-effort regex redaction DOES NOT guarantee removal of SQL'
        '# literals, query parameters, COPY payload data, or PII. Treat as confidential,'
        '# NEVER paste into chat/tickets/Git, and manually delete this file and parent'
        '# directory after triage using standalone PowerShell removal commands.'
        '# =============================================================================='
    ) -join "`n"
    if (Test-Path -LiteralPath $SourceErrLog -PathType Leaf) {
        $rawText = [System.IO.File]::ReadAllText($SourceErrLog, [System.Text.Encoding]::UTF8)
        $redacted = $rawText -replace 'postgres(?:ql)?://[^\s''"]+', '<REDACTED_URI>'
        $redacted = $redacted -replace '(?i)\bBearer\s+[A-Za-z0-9\-._~+/]+=*', 'Bearer <REDACTED_TOKEN>'
        $redacted = $redacted -replace '\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b', '<REDACTED_JWT>'
        $redacted = $redacted -replace '(?i)(password|pgpassword|secret|token|apikey|authorization)\s*[=:]\s*(?:''[^'']*''|"[^"]*"|[^\s,;''"]+)', '$1=<REDACTED>'
        $redacted = $redacted -replace '(?m)^(\s*COPY\s+[^\r\n]+FROM\s+stdin;.*)$', '$1 <COPY_DATA_CONTEXT_OMITTED>'
        $redacted = $redacted -replace '\+[1-9][0-9]{7,14}', '<REDACTED_PHONE>'
        Write-LockedUtf8File -FilePath $destPath -Content ($headerBanner + "`n" + $redacted.TrimEnd() + "`n")
    } else {
        Write-LockedUtf8File -FilePath $destPath -Content ($headerBanner + "`nNo stderr file captured at failure time.`n")
    }
    return $destPath
}

function New-DrillResourceTracker {
    param(
        [Parameter(Mandatory)][string]$RunId,
        [Parameter(Mandatory)][string]$NetworkName,
        [Parameter(Mandatory)][string]$VolumeName,
        [Parameter(Mandatory)][string]$ContainerName,
        [string]$Owner = 'cls05b2'
    )
    return [ordered]@{
        Owner     = $Owner
        RunId     = $RunId
        Helpers   = (New-Object System.Collections.Generic.List[object])
        Network   = [pscustomobject]@{ Kind = 'Network';   Name = $NetworkName;   CreationAttempted = $false; CreationSucceeded = $false; OwnershipVerified = $false; CreateOutputId = $null; VerifiedId = $null; UnresolvedPartial = $false; UnresolvedReason = ''; RemovedConfirmed = $false }
        Volume    = [pscustomobject]@{ Kind = 'Volume';    Name = $VolumeName;    CreationAttempted = $false; CreationSucceeded = $false; OwnershipVerified = $false; CreateOutputId = $null; VerifiedId = $null; UnresolvedPartial = $false; UnresolvedReason = ''; RemovedConfirmed = $false }
        Container = [pscustomobject]@{ Kind = 'Container'; Name = $ContainerName; CreationAttempted = $false; CreationSucceeded = $false; OwnershipVerified = $false; CreateOutputId = $null; VerifiedId = $null; UnresolvedPartial = $false; UnresolvedReason = ''; RemovedConfirmed = $false }
    }
}

function Test-DrillCollisionFree {
    param(
        [Parameter(Mandatory)][hashtable]$Tracker,
        [Parameter(Mandatory)][scriptblock]$InvokeDocker
    )
    $ctrRes = & $InvokeDocker @('ps', '-a', '--filter', 'name=lex_cls05b2_drill', '--format', '{{.Names}}')
    $volRes = & $InvokeDocker @('volume', 'ls', '--filter', 'name=lex_cls05b2_drill', '--format', '{{.Name}}')
    $netRes = & $InvokeDocker @('network', 'ls', '--filter', 'name=lex_cls05b2_drill', '--format', '{{.Name}}')
    if ($ctrRes.ExitCode -ne 0 -or $volRes.ExitCode -ne 0 -or $netRes.ExitCode -ne 0) {
        throw "Docker collision preflight failed ($(Format-SafeErrorExcerpt $ctrRes.Stderr) $(Format-SafeErrorExcerpt $volRes.Stderr) $(Format-SafeErrorExcerpt $netRes.Stderr))."
    }
    $ctrs = @($ctrRes.Stdout -split "\r?\n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    $vols = @($volRes.Stdout -split "\r?\n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    $nets = @($netRes.Stdout -split "\r?\n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    if ($ctrs.Count -gt 0 -or $vols.Count -gt 0 -or $nets.Count -gt 0) {
        throw "COLLISION_DETECTED: Pre-existing drill resource(s) found (ctr=[$($ctrs -join ',')] vol=[$($vols -join ',')] net=[$($nets -join ',')]). Clean manually first; pre-existing resources will NOT be deleted."
    }
}

function New-OwnedDockerNetwork {
    param(
        [Parameter(Mandatory)][hashtable]$Tracker,
        [Parameter(Mandatory)][scriptblock]$InvokeDocker
    )
    $Tracker.Network.CreationAttempted = $true
    $createRes = & $InvokeDocker @('network', 'create', '--driver', 'bridge', '--internal', '--label', "lex.drill.owner=$($Tracker.Owner)", '--label', "lex.drill.run_id=$($Tracker.RunId)", $Tracker.Network.Name)
    $Tracker.Network.CreationSucceeded = ($createRes.ExitCode -eq 0)
    $createId = if ($createRes.Stdout) { $createRes.Stdout.Trim() } else { '' }
    $Tracker.Network.CreateOutputId = $createId

    $inspRes = & $InvokeDocker @('network', 'inspect', '-f', '{{.Id}}|{{.Name}}|{{.Internal}}|{{index .Labels "lex.drill.owner"}}|{{index .Labels "lex.drill.run_id"}}', $Tracker.Network.Name)
    $obsInternal = ''
    if ($inspRes.ExitCode -eq 0) {
        $parts = $inspRes.Stdout.Trim() -split '\|', 5
        if ($parts.Length -eq 5) {
            $obsId       = $parts[0].Trim()
            $obsName     = $parts[1].Trim()
            $obsInternal = $parts[2].Trim()
            $obsOwner    = $parts[3].Trim()
            $obsRunId    = $parts[4].Trim()
            $idMatch     = ($obsId -and $createId -and ($obsId -ieq $createId))
            if ($Tracker.Network.CreationSucceeded -and $idMatch -and $obsName -eq $Tracker.Network.Name -and $obsOwner -eq $Tracker.Owner -and $obsRunId -eq $Tracker.RunId) {
                $Tracker.Network.VerifiedId        = $obsId
                $Tracker.Network.OwnershipVerified = $true
            } else {
                $Tracker.Network.UnresolvedPartial = $true
                $Tracker.Network.UnresolvedReason  = "Network identity/create-ID/dual-label verification failed (createSucceeded=$($Tracker.Network.CreationSucceeded), createId=[$createId], obsId=[$obsId], obsName=[$obsName], owner=[$obsOwner], run=[$obsRunId])."
            }
        } else {
            $Tracker.Network.UnresolvedPartial = $true
            $Tracker.Network.UnresolvedReason  = "Network inspect output was malformed."
        }
    } elseif ($Tracker.Network.CreationSucceeded) {
        $Tracker.Network.UnresolvedPartial = $true
        $Tracker.Network.UnresolvedReason  = "Network creation succeeded (exit 0) but inspect failed (exit $($inspRes.ExitCode)): $(Format-SafeErrorExcerpt $inspRes.Stderr)"
    } elseif ($inspRes.Stderr -notmatch '(?i)no such|not found') {
        $Tracker.Network.UnresolvedPartial = $true
        $Tracker.Network.UnresolvedReason  = "Network creation failed (exit $($createRes.ExitCode)) and follow-up inspect failed (exit $($inspRes.ExitCode)): $(Format-SafeErrorExcerpt $inspRes.Stderr)"
    }

    if (-not $Tracker.Network.CreationSucceeded) {
        throw "Failed creating internal network $($Tracker.Network.Name) (exit $($createRes.ExitCode)): $(Format-SafeErrorExcerpt $createRes.Stderr)"
    }
    if (-not $Tracker.Network.OwnershipVerified) {
        throw "OWNERSHIP_VERIFICATION_FAILED: Network $($Tracker.Network.Name) ($($Tracker.Network.UnresolvedReason))"
    }
    if ($obsInternal -ne 'true') {
        throw "Network $($Tracker.Network.Name) is not --internal ($obsInternal)."
    }
}

function New-OwnedDockerVolume {
    param(
        [Parameter(Mandatory)][hashtable]$Tracker,
        [Parameter(Mandatory)][scriptblock]$InvokeDocker
    )
    $Tracker.Volume.CreationAttempted = $true
    $createRes = & $InvokeDocker @('volume', 'create', '--label', "lex.drill.owner=$($Tracker.Owner)", '--label', "lex.drill.run_id=$($Tracker.RunId)", $Tracker.Volume.Name)
    $Tracker.Volume.CreationSucceeded = ($createRes.ExitCode -eq 0)
    $createId = if ($createRes.Stdout) { $createRes.Stdout.Trim() } else { '' }
    $Tracker.Volume.CreateOutputId = $createId

    $inspRes = & $InvokeDocker @('volume', 'inspect', '-f', '{{.Name}}|{{index .Labels "lex.drill.owner"}}|{{index .Labels "lex.drill.run_id"}}', $Tracker.Volume.Name)
    if ($inspRes.ExitCode -eq 0) {
        $parts = $inspRes.Stdout.Trim() -split '\|', 3
        if ($parts.Length -eq 3) {
            $obsName  = $parts[0].Trim()
            $obsOwner = $parts[1].Trim()
            $obsRunId = $parts[2].Trim()
            $idMatch  = ($obsName -and $createId -and ($obsName -ceq $createId))
            if ($Tracker.Volume.CreationSucceeded -and $idMatch -and $obsName -eq $Tracker.Volume.Name -and $obsOwner -eq $Tracker.Owner -and $obsRunId -eq $Tracker.RunId) {
                $Tracker.Volume.VerifiedId        = $obsName
                $Tracker.Volume.OwnershipVerified = $true
            } else {
                $Tracker.Volume.UnresolvedPartial = $true
                $Tracker.Volume.UnresolvedReason  = "Volume identity/create-ID/dual-label verification failed (createSucceeded=$($Tracker.Volume.CreationSucceeded), createId=[$createId], obsName=[$obsName], owner=[$obsOwner], run=[$obsRunId])."
            }
        } else {
            $Tracker.Volume.UnresolvedPartial = $true
            $Tracker.Volume.UnresolvedReason  = "Volume inspect output was malformed."
        }
    } elseif ($Tracker.Volume.CreationSucceeded) {
        $Tracker.Volume.UnresolvedPartial = $true
        $Tracker.Volume.UnresolvedReason  = "Volume creation succeeded (exit 0) but inspect failed (exit $($inspRes.ExitCode)): $(Format-SafeErrorExcerpt $inspRes.Stderr)"
    } elseif ($inspRes.Stderr -notmatch '(?i)no such|not found') {
        $Tracker.Volume.UnresolvedPartial = $true
        $Tracker.Volume.UnresolvedReason  = "Volume creation failed (exit $($createRes.ExitCode)) and follow-up inspect failed (exit $($inspRes.ExitCode)): $(Format-SafeErrorExcerpt $inspRes.Stderr)"
    }

    if (-not $Tracker.Volume.CreationSucceeded) {
        throw "Failed creating volume $($Tracker.Volume.Name) (exit $($createRes.ExitCode)): $(Format-SafeErrorExcerpt $createRes.Stderr)"
    }
    if (-not $Tracker.Volume.OwnershipVerified) {
        throw "OWNERSHIP_VERIFICATION_FAILED: Volume $($Tracker.Volume.Name) ($($Tracker.Volume.UnresolvedReason))"
    }
}

function New-OwnedDockerContainer {
    param(
        [Parameter(Mandatory)][hashtable]$Tracker,
        [Parameter(Mandatory)][string[]]$RunArgs,
        [Parameter(Mandatory)][scriptblock]$InvokeDocker
    )
    $Tracker.Container.CreationAttempted = $true
    $runRes = & $InvokeDocker $RunArgs
    $Tracker.Container.CreationSucceeded = ($runRes.ExitCode -eq 0)
    $createId = if ($runRes.Stdout) { $runRes.Stdout.Trim() } else { '' }
    $Tracker.Container.CreateOutputId = $createId

    $idRes = & $InvokeDocker @('container', 'inspect', '-f', '{{.Id}}|{{.Name}}|{{index .Config.Labels "lex.drill.owner"}}|{{index .Config.Labels "lex.drill.run_id"}}', $Tracker.Container.Name)
    if ($idRes.ExitCode -eq 0) {
        $parts = $idRes.Stdout.Trim() -split '\|', 4
        if ($parts.Length -eq 4) {
            $obsId    = $parts[0].Trim()
            $obsName  = $parts[1].Trim()
            $obsOwner = $parts[2].Trim()
            $obsRunId = $parts[3].Trim()
            $nameOk   = ($obsName -eq $Tracker.Container.Name -or $obsName -eq ('/' + $Tracker.Container.Name))
            $idMatch  = ($obsId -and $createId -and ($obsId -ieq $createId))
            if ($Tracker.Container.CreationSucceeded -and $idMatch -and $nameOk -and $obsOwner -eq $Tracker.Owner -and $obsRunId -eq $Tracker.RunId) {
                $Tracker.Container.VerifiedId        = $obsId
                $Tracker.Container.OwnershipVerified = $true
            } else {
                $Tracker.Container.UnresolvedPartial = $true
                $Tracker.Container.UnresolvedReason  = "Container identity/create-ID/dual-label verification failed (createSucceeded=$($Tracker.Container.CreationSucceeded), createId=[$createId], obsId=[$obsId], obsName=[$obsName], owner=[$obsOwner], run=[$obsRunId])."
            }
        } else {
            $Tracker.Container.UnresolvedPartial = $true
            $Tracker.Container.UnresolvedReason  = "Container inspect output was malformed."
        }
    } elseif ($Tracker.Container.CreationSucceeded) {
        $Tracker.Container.UnresolvedPartial = $true
        $Tracker.Container.UnresolvedReason  = "Container creation succeeded (exit 0) but inspect failed (exit $($idRes.ExitCode)): $(Format-SafeErrorExcerpt $idRes.Stderr)"
    } elseif ($idRes.Stderr -notmatch '(?i)no such|not found') {
        $Tracker.Container.UnresolvedPartial = $true
        $Tracker.Container.UnresolvedReason  = "Container start failed (exit $($runRes.ExitCode)) and follow-up inspect failed (exit $($idRes.ExitCode)): $(Format-SafeErrorExcerpt $idRes.Stderr)"
    }

    if (-not $Tracker.Container.CreationSucceeded) {
        throw "Failed starting $($Tracker.Container.Name) (exit $($runRes.ExitCode)): $(Format-SafeErrorExcerpt $runRes.Stderr)"
    }
    if (-not $Tracker.Container.OwnershipVerified) {
        throw "OWNERSHIP_VERIFICATION_FAILED: Container $($Tracker.Container.Name) ($($Tracker.Container.UnresolvedReason))"
    }

    $isoRes = & $InvokeDocker @(
        'container', 'inspect', '-f',
        '{{.State.Running}}|{{.State.Status}}|{{.State.ExitCode}}|{{.State.Error}}|{{.HostConfig.PublishAllPorts}}|{{json .HostConfig.PortBindings}}|{{json .NetworkSettings.Ports}}|{{range $k,$v := .NetworkSettings.Networks}}{{$k}},{{end}}',
        $Tracker.Container.VerifiedId
    )
    if ($isoRes.ExitCode -ne 0) {
        throw "Container inspect failed ($(Format-SafeErrorExcerpt $isoRes.Stderr))."
    }
    $isoParts = $isoRes.Stdout.Trim() -split '\|', 8
    if ($isoParts.Length -ne 8) {
        throw "Container isolation inspect returned malformed output: [$($isoRes.Stdout.Trim())]"
    }
    $isRunning       = $isoParts[0].Trim()
    $ctrStatus       = $isoParts[1].Trim()
    $ctrExitCode     = $isoParts[2].Trim()
    $ctrErr          = $isoParts[3].Trim()
    $publishAllPorts = $isoParts[4].Trim()
    $portBind        = $isoParts[5].Trim()
    $netPorts        = $isoParts[6].Trim()
    $ctrNets         = @($isoParts[7].Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    if ($isRunning -ne 'true') {
        throw "CONTAINER_NOT_RUNNING: Container $($Tracker.Container.Name) exited prematurely (Running=$isRunning, Status=$ctrStatus, ExitCode=$ctrExitCode, Err=$(Format-SafeErrorExcerpt $ctrErr))."
    }
    if ($publishAllPorts -ne 'false' -or $portBind -notin @('{}', 'null') -or $netPorts -ne '{"5432/tcp":null}' -or $ctrNets.Count -ne 1 -or $ctrNets[0] -ne $Tracker.Network.Name) {
        throw "Isolation assertion failed: PublishAllPorts=$publishAllPorts PortBindings=$portBind Ports=$netPorts Nets=[$($ctrNets -join ',')]"
    }
}

function Remove-SingleOwnedDockerResource {
    param(
        [Parameter(Mandatory)]$Resource,
        [Parameter(Mandatory)][string]$ExpectedOwner,
        [Parameter(Mandatory)][string]$ExpectedRunId,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[string]]$CleanupErrors,
        [Parameter(Mandatory)][scriptblock]$InvokeDocker
    )
    if ($Resource.RemovedConfirmed) { return }
    if ($Resource.UnresolvedPartial -or ($Resource.CreationSucceeded -and -not $Resource.OwnershipVerified)) {
        $reason = if ($Resource.UnresolvedReason) { $Resource.UnresolvedReason } else { 'Creation attempted/succeeded without verified identity, create-ID parity, and dual ownership labels.' }
        $CleanupErrors.Add("UNRESOLVED_PARTIAL_RESOURCE (MANUAL_CLEANUP_REQUIRED): $($Resource.Kind) '$($Resource.Name)' left unverified; automatic deletion refused. Reason: $reason")
        return
    }
    if (-not $Resource.OwnershipVerified) { return }
    if ([string]::IsNullOrWhiteSpace($Resource.VerifiedId)) {
        $CleanupErrors.Add("OWNERSHIP_REFUSAL (MANUAL_CLEANUP_REQUIRED): Missing VerifiedId for $($Resource.Kind) '$($Resource.Name)'; refusing removal.")
        return
    }
    $deletionAttemptedOrAlreadyGone = $false
    try {
        $inspectArgs = switch ($Resource.Kind) {
            'Container' { @('container', 'inspect', '-f', '{{.Id}}|{{.Name}}|{{index .Config.Labels "lex.drill.owner"}}|{{index .Config.Labels "lex.drill.run_id"}}', $Resource.VerifiedId) }
            'Volume'    { @('volume',    'inspect', '-f', '{{.Name}}|{{index .Labels "lex.drill.owner"}}|{{index .Labels "lex.drill.run_id"}}', $Resource.Name) }
            'Network'   { @('network',   'inspect', '-f', '{{.Id}}|{{.Name}}|{{index .Labels "lex.drill.owner"}}|{{index .Labels "lex.drill.run_id"}}', $Resource.VerifiedId) }
        }
        $insp = & $InvokeDocker $inspectArgs
        if ($insp.ExitCode -ne 0) {
            if ($insp.Stderr -match '(?i)no such|not found') {
                $deletionAttemptedOrAlreadyGone = $true
            } else {
                $CleanupErrors.Add("UNRESOLVED_CLEANUP_STATUS: Failed verifying ownership before deleting $($Resource.Kind) '$($Resource.Name)': $(Format-SafeErrorExcerpt $insp.Stderr)")
                return
            }
        } else {
            $parts = $insp.Stdout.Trim() -split '\|'
            $expectedFieldCount = if ($Resource.Kind -eq 'Volume') { 3 } else { 4 }
            if ($parts.Length -ne $expectedFieldCount) {
                $CleanupErrors.Add("OWNERSHIP_MISMATCH: Malformed inspect output for $($Resource.Kind) '$($Resource.Name)'; refusing deletion.")
                return
            }
            if ($Resource.Kind -eq 'Volume') {
                $liveId    = $parts[0].Trim()
                $liveName  = $parts[0].Trim()
                $liveOwner = $parts[1].Trim()
                $liveRunId = $parts[2].Trim()
                $nameOk    = ($liveName -eq $Resource.Name)
                $idOk      = ($liveId -ceq $Resource.VerifiedId)
            } else {
                $liveId    = $parts[0].Trim()
                $liveName  = $parts[1].Trim()
                $liveOwner = $parts[2].Trim()
                $liveRunId = $parts[3].Trim()
                $nameOk    = ($liveName -eq $Resource.Name -or ($Resource.Kind -eq 'Container' -and $liveName -eq ('/' + $Resource.Name)))
                $idOk      = ($liveId -ieq $Resource.VerifiedId)
            }
            if ([string]::IsNullOrWhiteSpace($liveId) -or -not $idOk -or -not $nameOk -or $liveOwner -ne $ExpectedOwner -or $liveRunId -ne $ExpectedRunId) {
                $CleanupErrors.Add("OWNERSHIP_MISMATCH: Live $($Resource.Kind) '$($Resource.Name)' (id=[$liveId], name=[$liveName], owner=[$liveOwner], run=[$liveRunId]) does not match owned ($($Resource.VerifiedId), $($Resource.Name), $ExpectedOwner, $ExpectedRunId); refusing deletion.")
                return
            }
            $rmArgs = switch ($Resource.Kind) {
                'Container' { @('rm', '-fv', $Resource.VerifiedId) }
                'Volume'    { @('volume', 'rm', '-f', $Resource.Name) }
                'Network'   { @('network', 'rm', $Resource.VerifiedId) }
            }
            $rm = & $InvokeDocker $rmArgs
            $deletionAttemptedOrAlreadyGone = $true
            if ($rm.ExitCode -ne 0 -and $rm.Stderr -notmatch '(?i)no such|not found') {
                $CleanupErrors.Add("Failed to remove owned $($Resource.Kind) '$($Resource.Name)': $(Format-SafeErrorExcerpt $rm.Stderr)")
            }
        }

        if ($deletionAttemptedOrAlreadyGone) {
            $postTargets = New-Object System.Collections.Generic.List[object]
            switch ($Resource.Kind) {
                'Container' {
                    [void]$postTargets.Add([string[]]@('container', 'inspect', '-f', '{{.Id}}', $Resource.VerifiedId))
                    [void]$postTargets.Add([string[]]@('container', 'inspect', '-f', '{{.Id}}', $Resource.Name))
                }
                'Volume' {
                    [void]$postTargets.Add([string[]]@('volume', 'inspect', '-f', '{{.Name}}', $Resource.Name))
                }
                'Network' {
                    [void]$postTargets.Add([string[]]@('network', 'inspect', '-f', '{{.Id}}', $Resource.VerifiedId))
                    [void]$postTargets.Add([string[]]@('network', 'inspect', '-f', '{{.Id}}', $Resource.Name))
                }
            }
            $allAbsent = $true
            foreach ($ptArgs in $postTargets) {
                $absRes = & $InvokeDocker $ptArgs
                if ($absRes.ExitCode -eq 0) {
                    $allAbsent = $false
                    $CleanupErrors.Add("POST_CLEANUP_PRESENT_FAIL (UNRESOLVED_CLEANUP_STATUS): Owned $($Resource.Kind) '$($Resource.Name)' still exists on Docker inspect ($($ptArgs[-1])).")
                } elseif ($absRes.Stderr -notmatch '(?i)no such|not found') {
                    $allAbsent = $false
                    $CleanupErrors.Add("UNRESOLVED_CLEANUP_STATUS: Post-cleanup inspect failed confirming absence of $($Resource.Kind) '$($Resource.Name)' ($($ptArgs[-1])): $(Format-SafeErrorExcerpt $absRes.Stderr)")
                }
            }
            if ($allAbsent) {
                $Resource.RemovedConfirmed = $true
            }
        }
    } catch {
        $CleanupErrors.Add("UNRESOLVED_CLEANUP_STATUS: Exception removing/verifying owned $($Resource.Kind) '$($Resource.Name)': $($_.Exception.Message)")
    }
}

function Invoke-OwnedEphemeralDockerHelper {
    param(
        [Parameter(Mandatory)][hashtable]$Tracker,
        [Parameter(Mandatory)][string]$HelperName,
        [Parameter(Mandatory)][string[]]$CreateBodyArgs,
        [Parameter(Mandatory)][scriptblock]$InvokeDocker
    )
    $helper = [pscustomobject]@{
        Kind              = 'Container'
        Name              = $HelperName
        CreationAttempted = $false
        CreationSucceeded = $false
        OwnershipVerified = $false
        CreateOutputId    = $null
        VerifiedId        = $null
        UnresolvedPartial = $false
        UnresolvedReason  = ''
        RemovedConfirmed  = $false
    }
    [void]$Tracker.Helpers.Add($helper)

    $helper.CreationAttempted = $true
    $createArgs = @(
        'create', '--pull=never', '--network', 'none', '--name', $HelperName,
        '--label', "lex.drill.owner=$($Tracker.Owner)",
        '--label', "lex.drill.run_id=$($Tracker.RunId)"
    ) + $CreateBodyArgs
    $crRes = & $InvokeDocker $createArgs
    $helper.CreationSucceeded = ($crRes.ExitCode -eq 0)
    $createId = if ($crRes.Stdout) { $crRes.Stdout.Trim() } else { '' }
    $helper.CreateOutputId = $createId

    $idRes = & $InvokeDocker @(
        'container', 'inspect', '-f',
        '{{.Id}}|{{.Name}}|{{index .Config.Labels "lex.drill.owner"}}|{{index .Config.Labels "lex.drill.run_id"}}|{{.HostConfig.NetworkMode}}|{{.HostConfig.PublishAllPorts}}|{{json .HostConfig.PortBindings}}|{{range $k,$v := .NetworkSettings.Networks}}{{$k}},{{end}}',
        $HelperName
    )
    if ($idRes.ExitCode -eq 0) {
        $parts = $idRes.Stdout.Trim() -split '\|', 8
        if ($parts.Length -eq 8) {
            $obsId    = $parts[0].Trim()
            $obsName  = $parts[1].Trim()
            $obsOwner = $parts[2].Trim()
            $obsRunId = $parts[3].Trim()
            $netMode  = $parts[4].Trim()
            $pubAll   = $parts[5].Trim()
            $pBind    = $parts[6].Trim()
            $nets     = @($parts[7].Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
            $nameOk   = ($obsName -eq $HelperName -or $obsName -eq ('/' + $HelperName))
            $idMatch  = ($obsId -and $createId -and ($obsId -ieq $createId))
            if ($helper.CreationSucceeded -and $idMatch -and $nameOk -and $obsOwner -eq $Tracker.Owner -and $obsRunId -eq $Tracker.RunId) {
                $helper.VerifiedId        = $obsId
                $helper.OwnershipVerified = $true
            } else {
                $helper.UnresolvedPartial = $true
                $helper.UnresolvedReason  = "Helper container identity/create-ID/dual-label verification failed (createSucceeded=$($helper.CreationSucceeded), createId=[$createId], obsId=[$obsId], obsName=[$obsName], owner=[$obsOwner], run=[$obsRunId])."
            }
            if ($helper.OwnershipVerified) {
                $netOk = ($netMode -eq 'none' -and ($nets.Count -eq 0 -or ($nets.Count -eq 1 -and $nets[0] -eq 'none')))
                if (-not $netOk -or $pubAll -ne 'false' -or $pBind -notin @('{}', 'null')) {
                    throw "Helper container $HelperName failed --network none isolation (NetworkMode=$netMode, PublishAllPorts=$pubAll, PortBindings=$pBind, Nets=[$($nets -join ',')])."
                }
            }
        } else {
            $helper.UnresolvedPartial = $true
            $helper.UnresolvedReason  = "Helper container inspect output was malformed."
        }
    } elseif ($helper.CreationSucceeded) {
        $helper.UnresolvedPartial = $true
        $helper.UnresolvedReason  = "Helper creation succeeded (exit 0) but inspect failed (exit $($idRes.ExitCode)): $(Format-SafeErrorExcerpt $idRes.Stderr)"
    } elseif ($idRes.Stderr -notmatch '(?i)no such|not found') {
        $helper.UnresolvedPartial = $true
        $helper.UnresolvedReason  = "Helper creation failed (exit $($crRes.ExitCode)) and follow-up inspect failed (exit $($idRes.ExitCode)): $(Format-SafeErrorExcerpt $idRes.Stderr)"
    }

    if (-not $helper.CreationSucceeded) {
        throw "Failed creating helper container $HelperName (exit $($crRes.ExitCode)): $(Format-SafeErrorExcerpt $crRes.Stderr)"
    }
    if (-not $helper.OwnershipVerified) {
        throw "OWNERSHIP_VERIFICATION_FAILED: Helper container $HelperName ($($helper.UnresolvedReason))"
    }

    $helperCleanupErrors = New-Object System.Collections.Generic.List[string]
    try {
        return (& $InvokeDocker @('start', '-a', $helper.VerifiedId))
    }
    finally {
        Remove-SingleOwnedDockerResource -Resource $helper -ExpectedOwner $Tracker.Owner -ExpectedRunId $Tracker.RunId -CleanupErrors $helperCleanupErrors -InvokeDocker $InvokeDocker
        if ($helperCleanupErrors.Count -gt 0) {
            throw ("HELPER_CLEANUP_FAILED: " + ($helperCleanupErrors -join ' | '))
        }
    }
}

function Remove-OwnedDrillResources {
    param(
        [Parameter(Mandatory)][hashtable]$Tracker,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[string]]$CleanupErrors,
        [Parameter(Mandatory)][scriptblock]$InvokeDocker
    )
    $allTargets = New-Object System.Collections.Generic.List[object]
    for ($hi = $Tracker.Helpers.Count - 1; $hi -ge 0; $hi--) {
        [void]$allTargets.Add($Tracker.Helpers[$hi])
    }
    [void]$allTargets.Add($Tracker.Container)
    [void]$allTargets.Add($Tracker.Volume)
    [void]$allTargets.Add($Tracker.Network)

    foreach ($res in $allTargets) {
        Remove-SingleOwnedDockerResource -Resource $res -ExpectedOwner $Tracker.Owner -ExpectedRunId $Tracker.RunId -CleanupErrors $CleanupErrors -InvokeDocker $InvokeDocker
    }
}

function Test-SingleSqlStatementSyntax {
    param(
        [Parameter(Mandatory)][string]$Statement,
        [Parameter(Mandatory)][int]$LineNumber
    )
    if ($Statement -match '[\x00-\x08\x0B\x0C\x0E-\x1F]') {
        throw "REJECTED_CONTROL_CHARACTER: Unexpected control byte in roles.sql at line $LineNumber."
    }
    $inSingle = $false
    $inDouble = $false
    $semiPositions = New-Object System.Collections.Generic.List[int]
    $chars = $Statement.ToCharArray()
    for ($i = 0; $i -lt $chars.Length; $i++) {
        $ch = $chars[$i]
        if ($inSingle) {
            if ($ch -eq "'") {
                if (($i + 1) -lt $chars.Length -and $chars[$i + 1] -eq "'") {
                    $i++
                } else {
                    $inSingle = $false
                }
            }
            continue
        }
        if ($inDouble) {
            if ($ch -eq '"') {
                if (($i + 1) -lt $chars.Length -and $chars[$i + 1] -eq '"') {
                    $i++
                } else {
                    $inDouble = $false
                }
            }
            continue
        }
        if ($ch -eq "'") { $inSingle = $true; continue }
        if ($ch -eq '"') { $inDouble = $true; continue }
        if ($ch -eq '-' -and ($i + 1) -lt $chars.Length -and $chars[$i + 1] -eq '-') {
            throw "REJECTED_INLINE_COMMENT: Unquoted '--' comment is not permitted in SQL statement at line $LineNumber."
        }
        if ($ch -eq '/' -and ($i + 1) -lt $chars.Length -and $chars[$i + 1] -eq '*') {
            throw "REJECTED_BLOCK_COMMENT: Block comment token '/*' is not permitted in roles.sql at line $LineNumber."
        }
        if ($ch -eq '*' -and ($i + 1) -lt $chars.Length -and $chars[$i + 1] -eq '/') {
            throw "REJECTED_BLOCK_COMMENT: Block comment token '*/' is not permitted in roles.sql at line $LineNumber."
        }
        if ($ch -eq '$') {
            if ($i -eq 0 -or $chars[$i - 1] -notmatch '[A-Za-z0-9_]') {
                throw "REJECTED_DOLLAR_QUOTING: Dollar-quote token is not permitted in roles.sql at line $LineNumber."
            }
        }
        if ($ch -eq ';') {
            [void]$semiPositions.Add($i)
        }
    }
    if ($inSingle -or $inDouble) {
        throw "REJECTED_UNTERMINATED_LITERAL: Unclosed string or quoted identifier at line $LineNumber."
    }
    if ($semiPositions.Count -ne 1 -or $semiPositions[0] -ne ($chars.Length - 1)) {
        throw "REJECTED_MULTI_STATEMENT: Statement must contain exactly one terminating unquoted ';' at line $LineNumber (found $($semiPositions.Count))."
    }
}

function Test-SafeRoleAttributeTail {
    param(
        [AllowEmptyString()][string]$Tail,
        [Parameter(Mandatory)][int]$LineNumber
    )
    if ([string]::IsNullOrWhiteSpace($Tail)) { return }
    $rem = $Tail.Trim()
    if ($rem -match '^(?i)WITH(?:\s+(.*))?$') {
        if (-not $Matches[1]) {
            throw "REJECTED_ROLE_ATTRIBUTE: Empty WITH clause at line $LineNumber."
        }
        $rem = $Matches[1].Trim()
    }
    while ($rem -ne '') {
        if ($rem -match '^(?i)(?:(?:UN)?ENCRYPTED\s+)?PASSWORD(?=\s|$)') {
            throw "REJECTED_PASSWORD_LITERAL: Unexpected PASSWORD attribute in roles.sql at line $LineNumber."
        }
        if ($rem -match '^(?i)(?:NO)?(?:SUPERUSER|CREATEDB|CREATEROLE|INHERIT|LOGIN|REPLICATION|BYPASSRLS)(?=\s|$)(.*)$') {
            $rem = $Matches[1].Trim()
            continue
        }
        if ($rem -match '^(?i)CONNECTION\s+LIMIT\s+(?:=\s*)?-?[0-9]+(?=\s|$)(.*)$') {
            $rem = $Matches[1].Trim()
            continue
        }
        if ($rem -match "^(?i)VALID\s+UNTIL\s+(?:'(?:[^']|'')*'|NULL)(?=\s|$)(.*)$") {
            $rem = $Matches[1].Trim()
            continue
        }
        throw "REJECTED_UNSUPPORTED_ROLE_ATTRIBUTE: Unrecognized or prohibited role attribute at line $LineNumber."
    }
}

function Resolve-SafeGucClause {
    param(
        [Parameter(Mandatory)][string]$Op,
        [Parameter(Mandatory)][string]$Tail,
        [Parameter(Mandatory)][string]$SafeGucNamePattern,
        [Parameter(Mandatory)][int]$LineNumber
    )
    $t = $Tail.Trim()
    if ($Op -eq 'RESET') {
        if ($t -ieq 'ALL') {
            return 'RESET ALL'
        }
        if ($t -match '^(?:"([^"\x00-\x1F]+)"|([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)?))$') {
            $gucName = if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
            if ($gucName -notmatch $SafeGucNamePattern) {
                throw "REJECTED_UNSAFE_GUC: Disallowed GUC '$gucName' at line $LineNumber."
            }
            $qGuc = Format-PgQuotedIdent -Ident $gucName
            return "RESET $qGuc"
        }
        throw "REJECTED_UNSAFE_GUC_RESET: Unsupported RESET clause at line $LineNumber."
    }
    if ($t -notmatch '^(?:"([^"\x00-\x1F]+)"|([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)?))\s*(?:TO|=)\s*(.+)$') {
        throw "REJECTED_UNSAFE_GUC_VALUE: Unsupported GUC SET expression syntax at line $LineNumber."
    }
    $gucName = if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
    $valExpr = $Matches[3].Trim()
    if ($gucName -notmatch $SafeGucNamePattern) {
        throw "REJECTED_UNSAFE_GUC: Disallowed GUC '$gucName' at line $LineNumber."
    }
    $qGuc = Format-PgQuotedIdent -Ident $gucName

    if ($valExpr -match '^(?i)(on|off|true|false|default)$') {
        $normKw = if ($Matches[1] -ieq 'default') { 'DEFAULT' } else { $Matches[1].ToLowerInvariant() }
        return "SET $qGuc TO $normKw"
    }
    if ($valExpr -match '^-?[0-9]+$') {
        return "SET $qGuc TO $valExpr"
    }
    if ($gucName -ieq 'search_path') {
        # Split comma-separated schema list respecting single/double quotes (scalar quoted search_path also inspected)
        if ($valExpr -match "^'((?:[^']|'')*)'$") {
            $innerSearch = $Matches[1].Replace("''", "'")
            $items = @($innerSearch -split ',' | ForEach-Object { $_.Trim() })
            if ($items.Count -eq 0 -or @($items | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) {
                throw "REJECTED_UNSAFE_GUC_VALUE: Malformed search_path string at line $LineNumber."
            }
            foreach ($spItem in $items) {
                if ($spItem -match '(?i)^"?pg_(?:temp|toast)') {
                    throw "REJECTED_UNSAFE_GUC_VALUE: pg_temp and pg_toast are disallowed in role search_path at line $LineNumber."
                }
            }
            return "SET $qGuc TO $valExpr"
        }
        $spTokens = New-Object System.Collections.Generic.List[string]
        $cur = New-Object System.Text.StringBuilder
        $inSq = $false
        $inDq = $false
        $vc = $valExpr.ToCharArray()
        for ($i = 0; $i -lt $vc.Length; $i++) {
            $c = $vc[$i]
            if ($inSq) {
                [void]$cur.Append($c)
                if ($c -eq "'") {
                    if (($i + 1) -lt $vc.Length -and $vc[$i + 1] -eq "'") {
                        $i++; [void]$cur.Append("'")
                    } else { $inSq = $false }
                }
                continue
            }
            if ($inDq) {
                [void]$cur.Append($c)
                if ($c -eq '"') {
                    if (($i + 1) -lt $vc.Length -and $vc[$i + 1] -eq '"') {
                        $i++; [void]$cur.Append('"')
                    } else { $inDq = $false }
                }
                continue
            }
            if ($c -eq "'") { $inSq = $true; [void]$cur.Append($c); continue }
            if ($c -eq '"') { $inDq = $true; [void]$cur.Append($c); continue }
            if ($c -eq ',') {
                $spTokens.Add($cur.ToString().Trim())
                [void]$cur.Clear()
                continue
            }
            [void]$cur.Append($c)
        }
        $spTokens.Add($cur.ToString().Trim())
        if ($spTokens.Count -lt 1) {
            throw "REJECTED_UNSAFE_GUC_VALUE: Empty search_path at line $LineNumber."
        }
        $normSp = New-Object System.Collections.Generic.List[string]
        foreach ($tok in $spTokens) {
            if ([string]::IsNullOrWhiteSpace($tok)) {
                throw "REJECTED_UNSAFE_GUC_VALUE: Empty/dangling comma in search_path at line $LineNumber."
            }
            if ($tok -match "^'((?:[^']|'')*)'$") {
                $inner = $Matches[1].Replace("''", "'")
                if ([string]::IsNullOrWhiteSpace($inner) -or $inner -match '(?i)^"?pg_(?:temp|toast)') {
                    throw "REJECTED_UNSAFE_GUC_VALUE: Disallowed search_path element at line $LineNumber."
                }
                $normSp.Add($tok)
            } else {
                $id = Resolve-PgIdentToken -Token $tok
                if (-not $id -or $id -match '(?i)^pg_(?:temp|toast)') {
                    throw "REJECTED_UNSAFE_GUC_VALUE: Invalid or disallowed search_path schema token at line $LineNumber."
                }
                if ($id -ceq 'PUBLIC' -and $tok -notmatch '^"') {
                    $id = 'public'
                }
                $normSp.Add((Format-PgQuotedIdent -Ident $id))
            }
        }
        return ("SET $qGuc TO " + ($normSp -join ', '))
    }
    if ($valExpr -match "^'(?:[^']|'')*'$") {
        return "SET $qGuc TO $valExpr"
    }
    throw "REJECTED_UNSAFE_GUC_VALUE: Disallowed or non-literal GUC value at line $LineNumber."
}

function Resolve-SafeRoleGrantOptions {
    param(
        [AllowEmptyString()][string]$GrantOpts,
        [Parameter(Mandatory)][string]$IdentRx,
        [string[]]$ApprovedGrantorRoles = @('postgres', 'supabase_admin'),
        [Parameter(Mandatory)][int]$LineNumber
    )
    $result = [pscustomobject]@{
        HasAdminTrueOrOption = $false
        NormalizedWithOpts   = @()
        GrantedByRole        = $null
        NormalizedSuffix     = ''
    }
    if ([string]::IsNullOrWhiteSpace($GrantOpts)) { return $result }

    $rem = $GrantOpts.Trim()
    $withParts = New-Object System.Collections.Generic.List[string]
    $seenKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    if ($rem -match '^(?i)WITH\b(.*)$') {
        $afterWith = $Matches[1]
        if ([string]::IsNullOrWhiteSpace($afterWith) -or $afterWith -notmatch '^\s+') {
            throw "REJECTED_MALFORMED_GRANT_WITH: Invalid WITH clause in GRANT at line $LineNumber."
        }
        $rem = $afterWith.TrimStart()
        while ($true) {
            if ($rem -match '^(?i)(ADMIN)\s+(OPTION|TRUE|FALSE)(?=\s*(?:,|\bGRANTED\b|$))(.*)$') {
                $optKey = 'ADMIN'
                $optVal = $Matches[2].ToUpperInvariant()
                $tail   = $Matches[3]
                if ($optVal -in @('OPTION', 'TRUE')) { $result.HasAdminTrueOrOption = $true }
            } elseif ($rem -match '^(?i)(INHERIT)\s+(TRUE|FALSE)(?=\s*(?:,|\bGRANTED\b|$))(.*)$') {
                $optKey = 'INHERIT'
                $optVal = $Matches[2].ToUpperInvariant()
                $tail   = $Matches[3]
            } elseif ($rem -match '^(?i)(SET)\s+(TRUE|FALSE)(?=\s*(?:,|\bGRANTED\b|$))(.*)$') {
                $optKey = 'SET'
                $optVal = $Matches[2].ToUpperInvariant()
                $tail   = $Matches[3]
            } else {
                throw "REJECTED_UNSUPPORTED_GRANT_OPTIONS: Unrecognized, duplicate, or prohibited GRANT WITH option at line $LineNumber."
            }
            if (-not $seenKeys.Add($optKey)) {
                throw "REJECTED_DUPLICATE_GRANT_OPTION: Duplicate $optKey option in GRANT WITH clause at line $LineNumber."
            }
            $withParts.Add("$optKey $optVal")
            $rem = $tail.TrimStart()
            if ($rem -eq '') { break }
            if ($rem.StartsWith(',')) {
                $rem = $rem.Substring(1).TrimStart()
                if ($rem -eq '' -or $rem -match '^(?i)GRANTED\b') {
                    throw "REJECTED_MALFORMED_GRANT_COMMA: Trailing comma before end/GRANTED BY in GRANT WITH clause at line $LineNumber."
                }
                continue
            }
            if ($rem -match '^(?i)GRANTED\s+BY\b') { break }
            throw "REJECTED_MALFORMED_GRANT_SYNTAX: Missing comma or unexpected trailing text in GRANT WITH clause at line $LineNumber."
        }
    }

    if ($rem -ne '') {
        if ($rem -notmatch "^(?i)GRANTED\s+BY\s+($IdentRx)$") {
            throw "REJECTED_MALFORMED_GRANTED_BY: Malformed or trailing GRANTED BY clause in GRANT at line $LineNumber."
        }
        $grantor = Resolve-PgIdentToken -Token $Matches[1]
        if (-not $grantor -or $grantor -eq 'PUBLIC' -or $grantor -like 'pg_*') {
            throw "REJECTED_GRANTED_BY_ROLE: Disallowed or malformed GRANTED BY role identifier at line $LineNumber."
        }
        if (-not ($ApprovedGrantorRoles -ccontains $grantor)) {
            throw "REJECTED_GRANTED_BY_ROLE: Grantor '$grantor' is not an approved grantor (allowed: postgres, supabase_admin) at line $LineNumber."
        }
        $result.GrantedByRole = $grantor
    }

    $suffixParts = New-Object System.Collections.Generic.List[string]
    if ($withParts.Count -gt 0) {
        $result.NormalizedWithOpts = [string[]]$withParts.ToArray()
        $suffixParts.Add(('WITH ' + ($withParts -join ', ')))
    }
    if ($null -ne $result.GrantedByRole) {
        $suffixParts.Add(('GRANTED BY ' + (Format-PgQuotedIdent -Ident $result.GrantedByRole)))
    }
    $result.NormalizedSuffix = if ($suffixParts.Count -gt 0) { (' ' + ($suffixParts -join ' ')) } else { '' }
    return $result
}

function ConvertTo-FilteredRoleScript {
    param(
        [AllowEmptyString()][AllowEmptyCollection()][Parameter(Mandatory)][string[]]$RawLines,
        [string]$TargetDatabase = 'lex_cls05b2_restore_db'
    )
    if ([string]::IsNullOrWhiteSpace($TargetDatabase) -or $TargetDatabase.Length -gt 63 -or $TargetDatabase -match '[\x00-\x1F]') {
        throw "INVALID_TARGET_DATABASE: TargetDatabase identifier is empty, too long, or contains control characters."
    }
    $excludedManagedRoles  = @('postgres', 'supabase_admin', 'rdsadmin')
    $approvedGrantorRoles  = @('postgres', 'supabase_admin')
    $builtInOssRoles       = @('anon', 'authenticated', 'service_role', 'authenticator', 'supabase_auth_admin', 'supabase_storage_admin', 'dashboard_user', 'pgbouncer', 'supabase_realtime_admin')
    $leastPrivTargetRoles  = @('anon', 'authenticated', 'supabase_realtime_admin')
    $safeGucRoles          = @('anon', 'authenticated', 'authenticator', 'service_role', 'supabase_auth_admin', 'supabase_storage_admin')
    $safeGucNamePattern    = '^(statement_timeout|lock_timeout|idle_in_transaction_session_timeout|search_path|TimeZone|timezone|pgrst\.[A-Za-z0-9_]+)$'
    $identRx               = '(?:"(?:[^"]|"")+"|[A-Za-z_][A-Za-z0-9_\$]*)'

    $declaredRoles = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    foreach ($b in $builtInOssRoles) { [void]$declaredRoles.Add($b) }

    $sqlOut = New-Object System.Collections.Generic.List[string]
    $sqlOut.Add("DO `$`$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'supabase_realtime_admin') THEN CREATE ROLE `"supabase_realtime_admin`" WITH NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOLOGIN NOBYPASSRLS NOREPLICATION; END IF; END `$`$;")

    $summary = [ordered]@{
        precreated_roles              = [string[]]@('supabase_realtime_admin')
        declared_non_super_roles      = (New-Object System.Collections.Generic.List[string])
        applied_guc_roles             = (New-Object System.Collections.Generic.List[string])
        applied_grants                = (New-Object System.Collections.Generic.List[string])
        skipped_managed_roles         = (New-Object System.Collections.Generic.List[string])
        skipped_superuser_dest_grants = 0
        skipped_boilerplate_count     = 0
    }

    $lineNo = 0
    foreach ($rawLine in $RawLines) {
        $lineNo++
        $t = $rawLine.Trim()
        if ($t -eq '' -or $t.StartsWith('--')) {
            $summary.skipped_boilerplate_count++
            continue
        }
        if ($t -match '^\\(?:restrict|unrestrict)(?:\s+[A-Za-z0-9_-]+)?$') {
            $summary.skipped_boilerplate_count++
            continue
        }
        Test-SingleSqlStatementSyntax -Statement $t -LineNumber $lineNo

        if ($t -match "^(?i)(?:SET\s+(?:default_transaction_read_only|client_encoding|standard_conforming_strings|check_function_bodies|xmloption|client_min_messages|row_security|statement_timeout|lock_timeout|idle_in_transaction_session_timeout)\s*=\s*(?:'[^']*'|""[^""]*""|[A-Za-z0-9_.-]+);|RESET\s+ALL;|SELECT\s+pg_catalog\.set_config\(\s*'search_path'\s*,\s*'(?:|pg_catalog)'\s*,\s*(?:true|false)\s*\);)$") {
            $summary.skipped_boilerplate_count++
            continue
        }
        if ($t -match "^(?i)CREATE\s+ROLE\s+($identRx)(?:\s+(.*?))?\s*;$") {
            $rn = Resolve-PgIdentToken -Token $Matches[1]
            $attrTail = if ($Matches[2]) { $Matches[2] } else { '' }
            if (-not $rn -or $rn -eq 'PUBLIC') { throw "REJECTED_CREATE_ROLE: Invalid or PUBLIC role identifier at line $lineNo." }
            Test-SafeRoleAttributeTail -Tail $attrTail -LineNumber $lineNo
            if ($excludedManagedRoles -ccontains $rn -or $rn -like 'pg_*') {
                if ($summary.skipped_managed_roles -notcontains $rn) { $summary.skipped_managed_roles.Add($rn) }
                continue
            }
            [void]$declaredRoles.Add($rn)
            if ($rn -eq 'supabase_realtime_admin') { continue }
            $qIdent = Format-PgQuotedIdent -Ident $rn
            $qStr = Format-PgSingleQuoted -Val $rn
            $sqlOut.Add("DO `$`$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = $qStr) THEN CREATE ROLE $qIdent WITH NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOLOGIN NOBYPASSRLS NOREPLICATION; END IF; END `$`$;")
            if ($summary.declared_non_super_roles -notcontains $rn) { $summary.declared_non_super_roles.Add($rn) }
            continue
        }
        if ($t -match "^(?i)ALTER\s+ROLE\s+($identRx)\s+IN\s+DATABASE\s+($identRx)\s+(SET|RESET)\s+(.+?)\s*;$") {
            $rn = Resolve-PgIdentToken -Token $Matches[1]
            $dbn = Resolve-PgIdentToken -Token $Matches[2]
            $op = $Matches[3].ToUpperInvariant()
            $tail = $Matches[4].Trim()
            if (-not $rn -or -not $dbn -or $rn -eq 'PUBLIC' -or $dbn -eq 'PUBLIC') {
                throw "REJECTED_ALTER_ROLE_IN_DATABASE: Invalid or PUBLIC role/database identifier at line $lineNo."
            }
            if ($rn -like 'pg_*') {
                throw "REJECTED_ALTER_ROLE_IN_DATABASE: System role '$rn' is not permitted for IN DATABASE GUC setting at line $lineNo."
            }
            if ($dbn -cne 'postgres') {
                throw "REJECTED_ALTER_ROLE_IN_DATABASE: Only Cloud 'postgres' DB GUC remapping is permitted; saw unexpected target DB '$dbn' at line $lineNo."
            }
            $clause = Resolve-SafeGucClause -Op $op -Tail $tail -SafeGucNamePattern $safeGucNamePattern -LineNumber $lineNo
            if ($excludedManagedRoles -ccontains $rn) {
                if ($summary.skipped_managed_roles -notcontains $rn) { $summary.skipped_managed_roles.Add($rn) }
                continue
            }
            if (-not ($safeGucRoles -ccontains $rn)) {
                throw "REJECTED_ALTER_ROLE_IN_DATABASE: Role '$rn' not permitted for IN DATABASE GUC setting at line $lineNo."
            }
            $qRole = Format-PgQuotedIdent -Ident $rn
            $qDb = Format-PgQuotedIdent -Ident $TargetDatabase
            $sqlOut.Add("ALTER ROLE $qRole IN DATABASE $qDb $clause;")
            if ($summary.applied_guc_roles -notcontains $rn) { $summary.applied_guc_roles.Add($rn) }
            continue
        }
        if ($t -match "^(?i)ALTER\s+ROLE\s+($identRx)\s+(SET|RESET)\s+(.+?)\s*;$") {
            $rn = Resolve-PgIdentToken -Token $Matches[1]
            $op = $Matches[2].ToUpperInvariant()
            $tail = $Matches[3].Trim()
            if (-not $rn -or $rn -eq 'PUBLIC') { throw "REJECTED_ALTER_ROLE_GUC: Invalid or PUBLIC target at line $lineNo." }
            if ($excludedManagedRoles -ccontains $rn -or $rn -like 'pg_*') {
                # Still validate clause fail-closed before skipping managed roles
                [void](Resolve-SafeGucClause -Op $op -Tail $tail -SafeGucNamePattern $safeGucNamePattern -LineNumber $lineNo)
                if ($summary.skipped_managed_roles -notcontains $rn) { $summary.skipped_managed_roles.Add($rn) }
                continue
            }
            if (-not ($safeGucRoles -ccontains $rn)) {
                throw "REJECTED_ROLE_GUC_TARGET: Role '$rn' outside GUC allowlist at line $lineNo."
            }
            $clause = Resolve-SafeGucClause -Op $op -Tail $tail -SafeGucNamePattern $safeGucNamePattern -LineNumber $lineNo
            $qRole = Format-PgQuotedIdent -Ident $rn
            $sqlOut.Add("ALTER ROLE $qRole $clause;")
            if ($summary.applied_guc_roles -notcontains $rn) { $summary.applied_guc_roles.Add($rn) }
            continue
        }
        if ($t -match "^(?i)ALTER\s+ROLE\s+($identRx)\s+(.+?)\s*;$") {
            $rn = Resolve-PgIdentToken -Token $Matches[1]
            $attrTail = $Matches[2]
            if (-not $rn -or $rn -eq 'PUBLIC') { throw "REJECTED_ALTER_ROLE: Invalid or PUBLIC target at line $lineNo." }
            Test-SafeRoleAttributeTail -Tail $attrTail -LineNumber $lineNo
            if ($excludedManagedRoles -ccontains $rn -or $rn -like 'pg_*') {
                if ($summary.skipped_managed_roles -notcontains $rn) { $summary.skipped_managed_roles.Add($rn) }
                continue
            }
            if (-not $declaredRoles.Contains($rn)) {
                throw "REJECTED_UNDECLARED_ALTER_ROLE: Role not declared before ALTER ROLE at line $lineNo."
            }
            # Intentionally ignore superuser/inheritance/createrole/bypassrls/replication mutations on built-in or placeholder roles
            $summary.skipped_boilerplate_count++
            continue
        }
        if ($t -match "^(?i)GRANT\s+($identRx)\s+TO\s+($identRx)(?:\s+(.*?))?\s*;$") {
            $srcRole = Resolve-PgIdentToken -Token $Matches[1]
            $dstRole = Resolve-PgIdentToken -Token $Matches[2]
            $grantOpts = if ($Matches[3]) { $Matches[3].Trim() } else { '' }
            if (-not $srcRole -or -not $dstRole) {
                throw "REJECTED_ROLE_GRANT: Malformed role identifier in GRANT at line $lineNo."
            }
            if ($srcRole -eq 'PUBLIC' -or $dstRole -eq 'PUBLIC') {
                throw "REJECTED_PUBLIC_ROLE_MEMBERSHIP: PUBLIC cannot participate in role GRANT at line $lineNo."
            }
            if ($dstRole -eq 'rdsadmin' -or $dstRole -like 'pg_*') {
                throw "REJECTED_UNSUPPORTED_ROLE_DESTINATION: Destination '$dstRole' is not permitted in isolated OSS drill at line $lineNo."
            }
            # Validate ALL GRANT options & GRANTED BY identifiers BEFORE skipping any privileged destination roles
            $parsedGrant = Resolve-SafeRoleGrantOptions `
                -GrantOpts $grantOpts `
                -IdentRx $identRx `
                -ApprovedGrantorRoles $approvedGrantorRoles `
                -LineNumber $lineNo

            if ($excludedManagedRoles -ccontains $srcRole -or $srcRole -like 'pg_*') {
                if ($dstRole -cin @('postgres', 'supabase_admin')) {
                    $summary.skipped_superuser_dest_grants++
                    continue
                }
                throw "REJECTED_PRIVILEGED_ROLE_ESCALATION: Privileged source role '$srcRole' cannot be granted to '$dstRole' at line $lineNo."
            }
            if (-not $declaredRoles.Contains($srcRole)) {
                throw "REJECTED_UNDECLARED_GRANT_SOURCE: Source role '$srcRole' not declared at line $lineNo."
            }
            if ($dstRole -cin @('postgres', 'supabase_admin')) {
                $summary.skipped_superuser_dest_grants++
                continue
            }
            if (-not $declaredRoles.Contains($dstRole)) {
                throw "REJECTED_UNDECLARED_GRANT_DESTINATION: Destination role '$dstRole' not declared at line $lineNo."
            }
            if ($leastPrivTargetRoles -contains $dstRole) {
                throw "REJECTED_LEAST_PRIVILEGE_ROLE_DESTINATION: Least-privilege target role '$dstRole' cannot inherit '$srcRole' at line $lineNo."
            }
            if ($parsedGrant.HasAdminTrueOrOption) {
                throw "REJECTED_ADMIN_OPTION_GRANT: ADMIN OPTION/TRUE role membership not permitted for '$dstRole' at line $lineNo."
            }
            if ($null -ne $parsedGrant.GrantedByRole -and -not ($approvedGrantorRoles -ccontains $parsedGrant.GrantedByRole)) {
                throw "REJECTED_GRANTED_BY_ROLE: Grantor '$($parsedGrant.GrantedByRole)' is not an approved grantor at line $lineNo."
            }
            $qSrc = Format-PgQuotedIdent -Ident $srcRole
            $qDst = Format-PgQuotedIdent -Ident $dstRole
            $sqlOut.Add("GRANT $qSrc TO $qDst$($parsedGrant.NormalizedSuffix);")
            $summary.applied_grants.Add("$srcRole->$dstRole")
            continue
        }
        throw "UNSUPPORTED_ROLES_SQL_STATEMENT: Unsupported or unclassified statement category at line $lineNo; inspect roles.sql manually without printing secrets."
    }

    return [pscustomobject]@{
        SqlLines = [string[]]$sqlOut.ToArray()
        Summary  = $summary
    }
}

$drillStartUtc = (Get-Date).ToUniversalTime()
$runStamp = $drillStartUtc.ToString('yyyyMMddTHHmmssZ') + '_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$drillTmp = Join-Path $env:TEMP ('lex_cls05b2_drill_' + $runStamp)
$defAclDiagDir = $null
$cleanupErrors = New-Object System.Collections.Generic.List[string]
$primaryError = $null
$ephemeralPgPw = $null
$preservedErrLog = $null
$dockerExe = $null
$ownedResources = New-DrillResourceTracker -RunId $runStamp -NetworkName $DrillNet -VolumeName $DrillVol -ContainerName $DrillCtr

try {
    # 0. Disk, Pre-Drill Backup Hashes, Cached Image & Collision Preflight
    $cDrive = Get-PSDrive C
    if ($cDrive.Free -lt 2GB) {
        throw "Insufficient live disk space on C: ($([math]::Round($cDrive.Free / 1GB, 2)) GB free; require >= 2.00 GB)."
    }
    $preHashFails = Assert-BackupHashesIntact -PostDir $BackupDir -PrevDir $PrevBkDir
    if ($preHashFails.Count -gt 0) {
        throw ("Pre-drill backup hash/file check failed: " + ($preHashFails -join ' | '))
    }

    $dockerExe = (Get-Command docker -ErrorAction Stop).Source
    $dockerRunner = { param([string[]]$DockerArgs) Invoke-NativeChecked -ExePath $dockerExe -ArgList $DockerArgs }
    $imgChk = & $dockerRunner @('image', 'inspect', $PgImage)
    if ($imgChk.ExitCode -ne 0) { throw "Required cached image missing ($PgImage): $(Format-SafeErrorExcerpt $imgChk.Stderr)" }

    Test-DrillCollisionFree -Tracker $ownedResources -InvokeDocker $dockerRunner

    # 1. Offline SHA256SUMS.txt Verification (before decryption; --network none + ownership-tracked container)
    $shaRes = Invoke-OwnedEphemeralDockerHelper -Tracker $ownedResources -HelperName $DrillHelperSha -CreateBodyArgs @(
        '-v', "${BackupDir}:/bk:ro", '-w', '/bk', '--entrypoint', 'sha256sum',
        $PgImage, '-c', 'SHA256SUMS.txt'
    ) -InvokeDocker $dockerRunner
    if ($shaRes.ExitCode -ne 0) { throw "SHA256SUMS.txt failed (exit $($shaRes.ExitCode)): $(Format-SafeErrorExcerpt $shaRes.Stderr)" }

    # 2. Drill-Time Interactive Operator Decryption & Defense-in-Depth Per-File ACL Locking
    $psExe = (Get-Command powershell -ErrorAction Stop).Source
    $decRes = & $psExe -NoProfile -ExecutionPolicy Bypass -File "$RepoRoot\docs\stage5\cls05b1_capture_post44_backup.ps1" -DecryptOnly -DecryptOutputDir $drillTmp
    if ($LASTEXITCODE -ne 0) { throw "Operator -DecryptOnly failed with exit code $LASTEXITCODE." }

    Assert-PathAclLockedToCurrentUser -PathToCheck $drillTmp -ExpectDirectory
    foreach ($tmpItem in @(Get-ChildItem -LiteralPath $drillTmp -Force -Recurse)) {
        if ($tmpItem.PSIsContainer) {
            Assert-PathAclLockedToCurrentUser -PathToCheck $tmpItem.FullName -ExpectDirectory
        } else {
            Set-FileAclLockedToCurrentUser -FilePath $tmpItem.FullName
        }
    }

    # 3. pg_restore --list TOC Audit Re-Confirmation (--network none + ownership-tracked container)
    $tocRes = Invoke-OwnedEphemeralDockerHelper -Tracker $ownedResources -HelperName $DrillHelperToc -CreateBodyArgs @(
        '-v', "${drillTmp}:/drill:ro", '--entrypoint', 'pg_restore',
        $PgImage, '--list', '/drill/localexchange_cloud_post_cls04_20261227.dump'
    ) -InvokeDocker $dockerRunner
    if ($tocRes.ExitCode -ne 0) { throw "pg_restore --list failed (exit $($tocRes.ExitCode)): $(Format-SafeErrorExcerpt $tocRes.Stderr)" }
    $tocLines = @($tocRes.Stdout -split "\r?\n")
    $tocHdrCnt = @($tocLines | Where-Object { $_ -match '^;' }).Count
    $tocEntCnt = @($tocLines | Where-Object { $_ -notmatch '^;' -and $_.Trim() -ne '' }).Count
    if ($tocHdrCnt -ne 15 -or $tocEntCnt -ne 1892) {
        throw "Unexpected TOC counts: headers=$tocHdrCnt (expected 15), entries=$tocEntCnt (expected 1892)."
    }

    # 4. Deterministic Role Script Derivation for Both Restore DB and Clean Regression Test DB
    $rawRoleLines    = [System.IO.File]::ReadAllLines((Join-Path $drillTmp 'roles.sql'), [System.Text.Encoding]::UTF8)
    $parsedRoles     = ConvertTo-FilteredRoleScript -RawLines $rawRoleLines -TargetDatabase $DrillDb
    $parsedRolesTest = ConvertTo-FilteredRoleScript -RawLines $rawRoleLines -TargetDatabase $TestDb
    Write-LockedUtf8Lines -FilePath (Join-Path $drillTmp 'roles_filtered.sql')      -Lines $parsedRoles.SqlLines
    Write-LockedUtf8Lines -FilePath (Join-Path $drillTmp 'roles_filtered_test.sql') -Lines $parsedRolesTest.SqlLines
    Write-Host ("Role filter summary: precreated={0} declared={1} guc_roles={2} grants={3} skipped_managed={4} skipped_admin_dest={5}" -f `
        $parsedRoles.Summary.precreated_roles.Count, `
        $parsedRoles.Summary.declared_non_super_roles.Count, `
        $parsedRoles.Summary.applied_guc_roles.Count, `
        $parsedRoles.Summary.applied_grants.Count, `
        $parsedRoles.Summary.skipped_managed_roles.Count, `
        $parsedRoles.Summary.skipped_superuser_dest_grants)

    # 5. Ephemeral Local Credentials & Trap-Safe Container Wrapper Inside ACL-Locked $drillTmp
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $pwBytes = New-Object byte[] 24
    try { $rng.GetBytes($pwBytes) } finally { $rng.Dispose() }
    $ephemeralPgPw = ([Convert]::ToBase64String($pwBytes) -replace '[+/=]', 'x')
    [Array]::Clear($pwBytes, 0, $pwBytes.Length)
    $envFile = Join-Path $drillTmp 'pg_drill.env'
    Write-LockedUtf8File -FilePath $envFile -Content ("POSTGRES_PASSWORD=$ephemeralPgPw`n")

    $pgpassDrill = Join-Path $drillTmp 'pgpass.conf'
    Write-LockedUtf8File -FilePath $pgpassDrill -Content ("*:5432:*:supabase_admin:$ephemeralPgPw`n")

    $execToolSh = @'
#!/bin/sh
set -eu
cleanup_pgpass() {
    rm -f /tmp/.pgpass
}
trap cleanup_pgpass EXIT INT TERM
cp /drill/pgpass.conf /tmp/.pgpass
chmod 0600 /tmp/.pgpass
export PGPASSFILE=/tmp/.pgpass
set +e
"$@"
rc=$?
set -e
exit "$rc"
'@ -replace "`r`n", "`n"
    Write-LockedUtf8File -FilePath (Join-Path $drillTmp 'exec_tool.sh') -Content ($execToolSh.TrimEnd() + "`n")

    # 6. Create Ownership-Tracked Internal Network (--internal), Ephemeral Volume & Isolated PG 17.12 Container
    New-OwnedDockerNetwork -Tracker $ownedResources -InvokeDocker $dockerRunner
    New-OwnedDockerVolume  -Tracker $ownedResources -InvokeDocker $dockerRunner

    $pgRunArgs = @(
        'run', '--pull=never', '-d', '--name', $DrillCtr,
        '--label', "lex.drill.owner=$($ownedResources.Owner)", '--label', "lex.drill.run_id=$runStamp",
        '--network', $DrillNet, '--env-file', $envFile,
        '-v', "${DrillVol}:/var/lib/postgresql/data",
        '-v', "${drillTmp}:/drill:ro",
        '-v', "${RepoRoot}\docs\stage4:/stage4:ro",
        '-v', "${RepoRoot}\supabase\tests:/sqltests:ro",
        $PgImage, 'postgres', '-D', '/etc/postgresql', '-c', 'listen_addresses=*', '-c', "cron.database_name=$DrillDb"
    )
    New-OwnedDockerContainer -Tracker $ownedResources -RunArgs $pgRunArgs -InvokeDocker $dockerRunner

    # Bounded TCP readiness check via localhost:5432 + authenticated psql probe (never Unix-socket-only initdb check)
    $ready = $false
    $readySw = [System.Diagnostics.Stopwatch]::StartNew()
    $lastReadyDetail = 'no probe executed'
    while ($readySw.Elapsed.TotalSeconds -lt 45) {
        $ctrStateRes = & $dockerRunner @('container', 'inspect', '-f', '{{.State.Running}}|{{.State.Status}}|{{.State.ExitCode}}|{{.State.Error}}', $ownedResources.Container.VerifiedId)
        if ($ctrStateRes.ExitCode -ne 0) {
            throw "CONTAINER_INSPECT_FAILED_WAITING_READY: $(Format-SafeErrorExcerpt $ctrStateRes.Stderr)"
        }
        $stParts = $ctrStateRes.Stdout.Trim() -split '\|', 4
        if ($stParts.Length -eq 4 -and $stParts[0].Trim() -ne 'true') {
            throw "CONTAINER_EXITED_BEFORE_READY: Container $DrillCtr exited during startup (Status=$($stParts[1].Trim()), ExitCode=$($stParts[2].Trim()), Err=$(Format-SafeErrorExcerpt $stParts[3].Trim()))."
        }
        $rdy = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'pg_isready', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', 'postgres', '-t', '2')
        if ($rdy.ExitCode -eq 0) {
            $probe = Invoke-NativeChecked -ExePath $dockerExe -ArgList @(
                'exec', $DrillCtr, 'sh', '/drill/exec_tool.sh',
                'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', 'postgres',
                '-X', '-At', '-v', 'ON_ERROR_STOP=1',
                '-c', 'SELECT CASE WHEN pg_catalog.pg_is_in_recovery() THEN 0 ELSE 1 END;'
            )
            if ($probe.ExitCode -eq 0 -and $probe.Stdout.Trim() -eq '1') {
                $ready = $true
                break
            }
            $lastReadyDetail = "psql TCP readiness probe failed (exit $($probe.ExitCode)): $(Format-SafeErrorExcerpt $probe.Stderr)"
        } else {
            $lastReadyDetail = "pg_isready -h localhost -p 5432 exit $($rdy.ExitCode): $(Format-SafeErrorExcerpt $rdy.Stderr)"
        }
        Start-Sleep -Seconds 1
    }
    $readySw.Stop()
    if (-not $ready) {
        throw "PG_READINESS_TIMEOUT: PostgreSQL TCP endpoint (localhost:5432) inside $DrillCtr did not become ready for authenticated queries within 45s. Last probe: $lastReadyDetail"
    }

    # 7. Create Preserved ACL-Locked Default ACL Evidence Dir Outside $drillTmp, Verify PG 17.12, Create Both Target DBs, Roles & Pre-Restore Resets
    $defAclDiagDir = New-AclLockedDirectory -DirPath (Join-Path $env:TEMP ('lex_cls05b2_defacl_evidence_' + $runStamp))

    $verSql = @'
DO $$
BEGIN
    IF pg_catalog.current_setting('server_version_num')::int <> 170012 THEN
        RAISE EXCEPTION 'Expected PostgreSQL 17.12 (170012), got %', pg_catalog.version();
    END IF;
END;
$$;
'@ -replace "`r`n", "`n"
    Write-LockedUtf8File -FilePath (Join-Path $drillTmp '00_check_ver.sql') -Content ($verSql.TrimEnd() + "`n")

    $superuserPreflightSql = @'
DO $$
DECLARE
    v_role TEXT;
    v_is_super BOOLEAN;
BEGIN
    FOREACH v_role IN ARRAY ARRAY['postgres', 'supabase_admin'] LOOP
        SELECT r.rolsuper
          INTO v_is_super
        FROM pg_catalog.pg_roles r
        WHERE r.rolname = v_role;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'FAIL_PREFLIGHT_ROLE_MISSING: Required managed superuser role % does not exist in isolated restore environment.', v_role;
        END IF;
        IF v_is_super IS DISTINCT FROM true THEN
            RAISE EXCEPTION 'FAIL_PREFLIGHT_ROLE_NOT_SUPERUSER: Required managed role % exists in isolated restore environment but rolsuper=% (expected true).', v_role, v_is_super;
        END IF;
    END LOOP;
END;
$$;
'@ -replace "`r`n", "`n"
    Write-LockedUtf8File -FilePath (Join-Path $drillTmp '00a_check_superusers.sql') -Content ($superuserPreflightSql.TrimEnd() + "`n")

    $prepSql = @"
CREATE DATABASE $DrillDb TEMPLATE template0 ENCODING 'UTF8';
CREATE DATABASE $TestDb  TEMPLATE template0 ENCODING 'UTF8';
"@ -replace "`r`n", "`n"
    Write-LockedUtf8File -FilePath (Join-Path $drillTmp '01_createdb.sql') -Content ($prepSql.TrimEnd() + "`n")

    $aclResetSql = @'
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated, service_role;
'@ -replace "`r`n", "`n"
    Write-LockedUtf8File -FilePath (Join-Path $drillTmp '02_acl_reset.sql') -Content ($aclResetSql.TrimEnd() + "`n")

    $defAclCaptureSql = @'
SELECT
    pg_catalog.current_database() AS db_name,
    n.nspname::text AS schema_name,
    cr.rolname::text AS creator_role,
    d.defaclobjtype::text AS objtype,
    CASE
        WHEN d.defaclacl IS NULL THEN 'NULL_DEFAULT'
        WHEN pg_catalog.cardinality(d.defaclacl) = 0 THEN 'EMPTY_ACL'
        ELSE 'NON_EMPTY'
    END AS acl_state,
    COALESCE(pg_catalog.cardinality(d.defaclacl), -1) AS acl_cardinality,
    CASE
        WHEN acl.grantee IS NULL THEN '<NO_ACL_ENTRY>'
        WHEN acl.grantee = 0 THEN 'PUBLIC(OID_0)'
        ELSE COALESCE(gr.rolname::text, 'OID_' || acl.grantee::text)
    END AS grantee_role,
    COALESCE(acl.privilege_type::text, '<NONE>') AS priv,
    acl.is_grantable,
    COALESCE(d.defaclacl::text, '<NULL>') AS raw_defaclacl_text
FROM pg_catalog.pg_default_acl d
JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
JOIN pg_catalog.pg_roles cr ON cr.oid = d.defaclrole
LEFT JOIN LATERAL pg_catalog.aclexplode(d.defaclacl) AS acl ON true
LEFT JOIN pg_catalog.pg_roles gr ON gr.oid = acl.grantee
WHERE n.nspname = 'public'
ORDER BY 1, 2, 3, 4, 7, 8;
'@ -replace "`r`n", "`n"
    Write-LockedUtf8File -FilePath (Join-Path $drillTmp '02a_capture_defacl.sql') -Content ($defAclCaptureSql.TrimEnd() + "`n")

    foreach ($stepFile in @(
        @{ db = 'postgres'; f = '/drill/00_check_ver.sql';        log = '' },
        @{ db = 'postgres'; f = '/drill/00a_check_superusers.sql'; log = '' },
        @{ db = 'postgres'; f = '/drill/01_createdb.sql';         log = '' },
        @{ db = $DrillDb;   f = '/drill/roles_filtered.sql';      log = '' },
        @{ db = $TestDb;    f = '/drill/roles_filtered_test.sql'; log = '' },
        @{ db = 'postgres'; f = '/drill/02a_capture_defacl.sql';  log = 'defacl_postgres_initdb.log' },
        @{ db = $DrillDb;   f = '/drill/02a_capture_defacl.sql';  log = 'defacl_template0_pre_reset.log' },
        @{ db = $DrillDb;   f = '/drill/02_acl_reset.sql';        log = '' },
        @{ db = $TestDb;    f = '/drill/02_acl_reset.sql';        log = '' },
        @{ db = $DrillDb;   f = '/drill/02a_capture_defacl.sql';  log = 'defacl_post_reset.log' }
    )) {
        $stepOutLog = if ($stepFile.log) { Join-Path $defAclDiagDir $stepFile.log } else { '' }
        $sRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $stepFile.db, '-X', '-v', 'ON_ERROR_STOP=1', '-f', $stepFile.f) -StdOutLog $stepOutLog
        if ($sRes.ExitCode -ne 0) { throw "Prep SQL failed ($($stepFile.f) on $($stepFile.db), exit $($sRes.ExitCode)): $(Format-SafeErrorExcerpt $sRes.Stderr)" }
    }

    # 8. Restore Custom-Format Archive Into Primary $DrillDb & Clean Twin $TestDb (--exit-on-error) + Capture Post-Restore pg_default_acl
    $restoreOutLog = Join-Path $drillTmp 'pg_restore.stdout.log'
    $restoreErrLog = Join-Path $drillTmp 'pg_restore.stderr.log'
    $restRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @(
        'exec', $DrillCtr, 'sh', '/drill/exec_tool.sh',
        'pg_restore', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $DrillDb,
        '--no-tablespaces', '--exit-on-error', '-v', '/drill/localexchange_cloud_post_cls04_20261227.dump'
    ) -StdOutLog $restoreOutLog -StdErrLog $restoreErrLog

    $badLines = if (Test-Path -LiteralPath $restoreErrLog -PathType Leaf) {
        @(Select-String -Path $restoreErrLog -Pattern '(?i)(ERROR|FATAL|WARNING):')
    } else { @() }
    if ($restRes.ExitCode -ne 0 -or $badLines.Count -gt 0) {
        $preservedErrLog = Save-RestrictedRestoreFailureLog -SourceErrLog $restoreErrLog -RunStamp $runStamp
        if ($restRes.ExitCode -ne 0) {
            throw "pg_restore into $DrillDb failed (exit $($restRes.ExitCode), error/warning matches=$($badLines.Count)). ACL-restricted diagnostic log (potentially sensitive; do NOT share or leave on disk): $preservedErrLog"
        }
        throw "pg_restore into $DrillDb emitted $($badLines.Count) error/warning line(s). ACL-restricted diagnostic log (potentially sensitive; do NOT share or leave on disk): $preservedErrLog"
    }

    $postDefRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $DrillDb, '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/02a_capture_defacl.sql') -StdOutLog (Join-Path $defAclDiagDir 'defacl_post_restore.log')
    if ($postDefRes.ExitCode -ne 0) { throw "Post-restore pg_default_acl capture failed: $(Format-SafeErrorExcerpt $postDefRes.Stderr)" }

    $testRestOutLog = Join-Path $drillTmp 'pg_restore_test.stdout.log'
    $testRestErrLog = Join-Path $drillTmp 'pg_restore_test.stderr.log'
    $testRestRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @(
        'exec', $DrillCtr, 'sh', '/drill/exec_tool.sh',
        'pg_restore', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $TestDb,
        '--no-tablespaces', '--exit-on-error', '-v', '/drill/localexchange_cloud_post_cls04_20261227.dump'
    ) -StdOutLog $testRestOutLog -StdErrLog $testRestErrLog
    $testBadLines = if (Test-Path -LiteralPath $testRestErrLog -PathType Leaf) {
        @(Select-String -Path $testRestErrLog -Pattern '(?i)(ERROR|FATAL|WARNING):')
    } else { @() }
    if ($testRestRes.ExitCode -ne 0 -or $testBadLines.Count -gt 0) {
        $preservedErrLog = Save-RestrictedRestoreFailureLog -SourceErrLog $testRestErrLog -RunStamp ($runStamp + '_testdb')
        throw "pg_restore into $TestDb failed or warned (exit $($testRestRes.ExitCode), matches=$($testBadLines.Count)). ACL-restricted diagnostic log: $preservedErrLog"
    }

    # 9. Post-Restore Validation SQL & Fail-Closed Invariant Assertions
    $valLog = Join-Path $drillTmp 'post_validation.stdout.log'
    $valRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $DrillDb, '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/stage4/stage4_cls04_phase4b_post_deployment_validation.sql') -StdOutLog $valLog
    if ($valRes.ExitCode -ne 0) { throw "Post-deployment validation SQL on $DrillDb exited $($valRes.ExitCode): $(Format-SafeErrorExcerpt $valRes.Stderr)" }

    $valTestLog = Join-Path $drillTmp 'post_validation_test.stdout.log'
    $valTestRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $TestDb, '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/stage4/stage4_cls04_phase4b_post_deployment_validation.sql') -StdOutLog $valTestLog
    if ($valTestRes.ExitCode -ne 0) { throw "Post-deployment validation SQL on $TestDb exited $($valTestRes.ExitCode): $(Format-SafeErrorExcerpt $valTestRes.Stderr)" }

    $assertSql = @'
DO $$
DECLARE
    v_rt TEXT[];
    v_sch TEXT;
    v_fn TEXT;
    v_priv TEXT;
    v_tbl_name TEXT;
    v_tbl RECORD;
    v_expected_sel BOOLEAN;
    v_expected_del BOOLEAN;
    v_expected_upd BOOLEAN;
    v_trig RECORD;
    v_trig_count INT;
    v_ext RECORD;
    v_idx_name TEXT;
    v_chk_name TEXT;
    v_geog_col TEXT;
    v_paise_total INT;
    v_paise_non_bigint INT;
    v_bad_cols TEXT[];
BEGIN
    -- 9.1 Core Schemas & Managed Auth/Storage Tables
    FOREACH v_sch IN ARRAY ARRAY['auth','cron','extensions','graphql','graphql_public','private','public','realtime','storage','supabase_migrations','vault'] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_namespace WHERE nspname = v_sch) THEN
            RAISE EXCEPTION 'FAIL_SCHEMA: Missing schema %', v_sch;
        END IF;
    END LOOP;
    IF (SELECT count(*) FROM pg_catalog.pg_tables WHERE schemaname = 'auth') <> 27
       OR (SELECT count(*) FROM pg_catalog.pg_tables WHERE schemaname = 'storage') <> 10 THEN
        RAISE EXCEPTION 'FAIL_MANAGED_TABLES: Unexpected auth or storage table count';
    END IF;

    -- 9.2 Migrations Ledger (44/44 distinct)
    IF (SELECT count(*) FROM supabase_migrations.schema_migrations) <> 44
       OR (SELECT count(DISTINCT version) FROM supabase_migrations.schema_migrations) <> 44
       OR (SELECT min(version) FROM supabase_migrations.schema_migrations) <> '202611270001'
       OR (SELECT max(version) FROM supabase_migrations.schema_migrations) <> '20261226180000'
       OR NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '20261226132352') THEN
        RAISE EXCEPTION 'FAIL_MIGRATIONS: Migration ledger mismatch';
    END IF;

    -- 9.3 Exact 29 Public Tables, Ownership, Primary Keys & RLS
    IF (SELECT count(*) FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relkind IN ('r','p')) <> 29
       OR EXISTS (SELECT 1 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relkind IN ('r','p') AND NOT c.relrowsecurity)
       OR EXISTS (SELECT 1 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relkind IN ('r','p') AND c.relowner <> 'postgres'::regrole) THEN
        RAISE EXCEPTION 'FAIL_RLS_TABLES: Expected 29/29 public tables owned by postgres with RLS enabled';
    END IF;
    FOR v_tbl_name IN
        SELECT unnest(ARRAY[
            'account_deletion_reauth_challenges','account_deletion_requests','account_deletion_worker_leases',
            'appeals','audit_logs','call_participants','call_sessions','conversation_participants','conversations',
            'device_tokens','dispute_assignment_history','disputes','exchange_sessions','idempotency_keys',
            'intent_status_history','liquidity_intents','location_proposals','match_allocations','match_events',
            'match_requests','messages','notification_events','platform_users','reputation_events',
            'temporary_location_shares','user_blocks','user_profiles','user_reports','verification_records'
        ])
    LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_catalog.pg_class c
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public' AND c.relname = v_tbl_name AND c.relkind IN ('r','p')
        ) THEN
            RAISE EXCEPTION 'FAIL_TABLE_MISSING: Expected public table % missing', v_tbl_name;
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM pg_catalog.pg_constraint con
            JOIN pg_catalog.pg_class c ON c.oid = con.conrelid
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public' AND c.relname = v_tbl_name AND con.contype = 'p'
        ) THEN
            RAISE EXCEPTION 'FAIL_PRIMARY_KEY: Public table % missing PRIMARY KEY', v_tbl_name;
        END IF;
    END LOOP;

    -- 9.4 Extensions (7/7 Name + Exact Version Parity) & PostGIS SRID 4326
    FOR v_ext IN
        SELECT * FROM (VALUES
            ('pg_cron',            '1.6.4'),
            ('pg_stat_statements', '1.11'),
            ('pgcrypto',           '1.3'),
            ('plpgsql',            '1.0'),
            ('postgis',            '3.3.7'),
            ('supabase_vault',     '0.3.2'),
            ('uuid-ossp',          '1.1')
        ) AS t(extname, exp_ver)
    LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_catalog.pg_extension e WHERE e.extname = v_ext.extname AND e.extversion = v_ext.exp_ver
        ) THEN
            RAISE EXCEPTION 'FAIL_EXTENSION: Extension % missing or version <> %', v_ext.extname, v_ext.exp_ver;
        END IF;
    END LOOP;
    FOREACH v_geog_col IN ARRAY ARRAY[
        'liquidity_intents.approx_location',
        'location_proposals.exact_point',
        'temporary_location_shares.current_point'
    ] LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_catalog.pg_attribute a
            JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public'
              AND (c.relname || '.' || a.attname) = v_geog_col
              AND NOT a.attisdropped
              AND pg_catalog.format_type(a.atttypid, a.atttypmod) ILIKE '%geography(Point,4326)%'
        ) THEN
            RAISE EXCEPTION 'FAIL_POSTGIS_SCHEMA: Column % missing geography(Point,4326)', v_geog_col;
        END IF;
    END LOOP;
    IF NOT EXISTS (
        SELECT 1 FROM pg_catalog.pg_indexes WHERE schemaname = 'public' AND indexname = 'idx_liquidity_intents_approx_location_gist'
    ) THEN
        RAISE EXCEPTION 'FAIL_POSTGIS_INDEX: Missing idx_liquidity_intents_approx_location_gist';
    END IF;
    PERFORM extensions.ST_AsText(extensions.ST_SetSRID(extensions.ST_MakePoint(72.8777, 19.0760), 4326)::extensions.geography);
    PERFORM extensions.ST_GeoHash(extensions.ST_SetSRID(extensions.ST_MakePoint(72.8777, 19.0760), 4326)::extensions.geometry, 6);
    IF NOT extensions.ST_DWithin(
        extensions.ST_SetSRID(extensions.ST_MakePoint(72.8777, 19.0760), 4326)::extensions.geography,
        extensions.ST_SetSRID(extensions.ST_MakePoint(72.8800, 19.0790), 4326)::extensions.geography,
        1000
    ) THEN
        RAISE EXCEPTION 'FAIL_POSTGIS_FUNC: ST_DWithin spatial check failed';
    END IF;

    -- 9.5 SECURITY DEFINER (97/97), Private Schema & Function ACLs (PUBLIC OID 0 via proacl IS NULL / aclexplode + nspacl)
    IF (SELECT count(*) FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname IN ('public','private') AND p.prosecdef) <> 97
       OR EXISTS (
           SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
           WHERE n.nspname IN ('public','private') AND p.prosecdef
             AND (
                 p.proconfig IS NULL
                 OR NOT EXISTS (SELECT 1 FROM unnest(p.proconfig) cfg WHERE cfg LIKE 'search_path=%')
                 OR EXISTS (SELECT 1 FROM unnest(p.proconfig) cfg WHERE cfg ILIKE '%pg_temp%')
                 OR p.proacl IS NULL
                 OR EXISTS (
                     SELECT 1 FROM pg_catalog.aclexplode(p.proacl) AS acl
                     WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
                 )
                 OR has_function_privilege('anon', p.oid, 'EXECUTE')
                 OR (n.nspname = 'private' AND has_function_privilege('authenticated', p.oid, 'EXECUTE'))
             )
       )
       OR EXISTS (
           SELECT 1 FROM pg_catalog.pg_namespace ns
           CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(ns.nspacl, ARRAY[]::aclitem[])) AS acl
           WHERE ns.nspname = 'private' AND acl.grantee = 0
       )
       OR has_schema_privilege('anon', 'private', 'USAGE')
       OR has_schema_privilege('authenticated', 'private', 'USAGE')
       OR EXISTS (
           SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
           WHERE n.nspname = 'public'
             AND NOT EXISTS (
                 SELECT 1 FROM pg_catalog.pg_depend d
                 WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e'
             )
             AND (
                 p.proacl IS NULL
                 OR EXISTS (
                     SELECT 1 FROM pg_catalog.aclexplode(p.proacl) AS acl
                     WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
                 )
                 OR (p.proname <> 'health_ping' AND has_function_privilege('anon', p.oid, 'EXECUTE'))
                 OR (p.proname = 'health_ping' AND (
                     NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                     OR NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                     OR NOT has_function_privilege('service_role', p.oid, 'EXECUTE')
                 ))
             )
       ) THEN
        RAISE EXCEPTION 'FAIL_SECDEF_OR_FUNC_ACL: SECURITY DEFINER, private schema, or PUBLIC(OID 0)/anon function EXECUTE defect';
    END IF;

    -- 9.6 Realtime Publication (Non-Mutating, Strictly public.conversations) & Cron Jobs
    SELECT COALESCE(ARRAY_AGG(schemaname || '.' || tablename ORDER BY schemaname, tablename), ARRAY[]::text[])
      INTO v_rt FROM pg_catalog.pg_publication_tables WHERE pubname = 'supabase_realtime';
    IF v_rt IS DISTINCT FROM ARRAY['public.conversations'] THEN
        RAISE EXCEPTION 'FAIL_REALTIME: Expected strictly {public.conversations}, got %', v_rt;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_publication WHERE pubname = 'supabase_realtime' AND NOT puballtables) THEN
        RAISE EXCEPTION 'FAIL_REALTIME_PUB: Invalid supabase_realtime publication metadata';
    END IF;
    IF (SELECT count(*) FROM cron.job WHERE active = true) <> 2
       OR NOT EXISTS (SELECT 1 FROM cron.job WHERE active = true AND jobname = 'lex_expire_stale_lifecycle_records' AND schedule = '* * * * *')
       OR NOT EXISTS (SELECT 1 FROM cron.job WHERE active = true AND jobname = 'lex_cleanup_expired_idempotency_keys' AND schedule = '0 * * * *') THEN
        RAISE EXCEPTION 'FAIL_CRON: Expected exact 2 active cron jobs not found';
    END IF;

    -- 9.7 All 7 supabase_realtime_admin Flags & Zero Public Table Grants
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'supabase_realtime_admin')
       OR EXISTS (
           SELECT 1 FROM pg_catalog.pg_roles
           WHERE rolname = 'supabase_realtime_admin'
             AND (rolsuper OR rolinherit OR rolcreaterole OR rolcreatedb OR rolcanlogin OR rolbypassrls OR rolreplication)
       )
       OR EXISTS (SELECT 1 FROM information_schema.role_table_grants WHERE table_schema = 'public' AND grantee = 'supabase_realtime_admin') THEN
        RAISE EXCEPTION 'FAIL_REALTIME_ROLE: Missing or overly privileged supabase_realtime_admin';
    END IF;

    -- 9.8 Provisional Reference pg_default_acl Audit (#30 schema.sql L11848-11871; acceptance BLOCKED until post-#44 & live PG 17.12 evidence pinned)
    IF EXISTS (
        SELECT 1 FROM pg_catalog.pg_default_acl d
        JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
        CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(d.defaclacl, ARRAY[]::aclitem[])) AS acl
        WHERE n.nspname = 'public' AND acl.grantee = 0
    ) THEN
        RAISE EXCEPTION 'FAIL_DEFAULT_ACL: Unexpected PUBLIC (OID 0) grantee in public pg_default_acl';
    END IF;
    IF EXISTS (
        SELECT 1 FROM pg_catalog.pg_default_acl d
        JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
        LEFT JOIN pg_catalog.pg_roles cr ON cr.oid = d.defaclrole
        WHERE n.nspname = 'public'
          AND COALESCE(cr.rolname, '') NOT IN ('postgres', 'supabase_admin')
    ) THEN
        RAISE EXCEPTION 'FAIL_DEFAULT_ACL: Unexpected creator role in public pg_default_acl';
    END IF;
    IF EXISTS (
        SELECT 1 FROM pg_catalog.pg_default_acl d
        JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
        JOIN pg_catalog.pg_roles cr ON cr.oid = d.defaclrole
        CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(d.defaclacl, ARRAY[]::aclitem[])) AS acl
        LEFT JOIN pg_catalog.pg_roles gr ON gr.oid = acl.grantee
        WHERE n.nspname = 'public'
          AND cr.rolname = 'supabase_admin'
          AND NOT (
              d.defaclobjtype::text = 'f'
              AND COALESCE(gr.rolname, '') = 'supabase_admin'
              AND acl.privilege_type = 'EXECUTE'
              AND acl.is_grantable = false
          )
    ) THEN
        RAISE EXCEPTION 'FAIL_DEFAULT_ACL: Unexpected privilege, grantee, or object type on FOR ROLE supabase_admin in public pg_default_acl';
    END IF;
    IF (
        WITH expected_default_acl(creator_role, objtype, grantee_role, priv, exp_grantable) AS (
            SELECT 'postgres', 'r', g.role_name, p.priv_name, false
            FROM unnest(ARRAY['postgres','anon','authenticated','service_role']) AS g(role_name)
            CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','MAINTAIN','REFERENCES','TRIGGER']) AS p(priv_name)
            UNION ALL
            SELECT 'postgres', 'S', g.role_name, p.priv_name, false
            FROM unnest(ARRAY['postgres','anon','authenticated','service_role']) AS g(role_name)
            CROSS JOIN unnest(ARRAY['SELECT','UPDATE','USAGE']) AS p(priv_name)
            UNION ALL
            SELECT 'postgres', 'f', g.role_name, 'EXECUTE', false
            FROM unnest(ARRAY['postgres','anon','authenticated','service_role']) AS g(role_name)
        ),
        observed_default_acl AS (
            SELECT
                cr.rolname::text AS creator_role,
                d.defaclobjtype::text AS objtype,
                CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE COALESCE(gr.rolname::text, '') END AS grantee_role,
                acl.privilege_type::text AS priv,
                acl.is_grantable AS obs_grantable
            FROM pg_catalog.pg_default_acl d
            JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
            JOIN pg_catalog.pg_roles cr ON cr.oid = d.defaclrole
            CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(d.defaclacl, ARRAY[]::aclitem[])) AS acl
            LEFT JOIN pg_catalog.pg_roles gr ON gr.oid = acl.grantee
            WHERE n.nspname = 'public' AND cr.rolname = 'postgres'
        )
        SELECT count(*) FROM expected_default_acl e
        FULL OUTER JOIN observed_default_acl o
          ON o.creator_role = e.creator_role
         AND o.objtype = e.objtype
         AND o.grantee_role = e.grantee_role
         AND o.priv = e.priv
        WHERE e.priv IS NULL OR o.priv IS NULL OR o.obs_grantable IS DISTINCT FROM e.exp_grantable
    ) <> 0 THEN
        RAISE EXCEPTION 'FAIL_DEFAULT_ACL: Exact 48-privilege Cloud postgres default ACL matrix mismatch in public pg_default_acl';
    END IF;

    -- 9.9 Independent Per-Privilege Effective Table, Column, Sequence & Function ACL Checks (PUBLIC via aclexplode OID 0)
    FOREACH v_priv IN ARRAY ARRAY['USAGE','SELECT','UPDATE'] LOOP
        IF EXISTS (
            SELECT 1 FROM pg_catalog.pg_class c
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(c.relacl, ARRAY[]::aclitem[])) AS acl
            WHERE n.nspname = 'public' AND c.relkind = 'S'
              AND acl.grantee = 0 AND acl.privilege_type = v_priv
        ) THEN
            RAISE EXCEPTION 'FAIL_SEQUENCE_ACL: Unexpected PUBLIC (OID 0) % privilege on public sequence', v_priv;
        END IF;
        IF EXISTS (
            SELECT 1 FROM pg_catalog.pg_class c
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public' AND c.relkind = 'S'
              AND (has_sequence_privilege('anon', c.oid, v_priv) OR has_sequence_privilege('authenticated', c.oid, v_priv))
        ) THEN
            RAISE EXCEPTION 'FAIL_SEQUENCE_ACL: Unexpected anon/authenticated % privilege on public sequence', v_priv;
        END IF;
    END LOOP;

    FOR v_tbl IN
        SELECT c.oid AS rel_oid, c.relname, c.relacl
        FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p')
        ORDER BY c.relname
    LOOP
        v_tbl_name := v_tbl.relname;
        -- PUBLIC (grantee OID 0 via aclexplode on relacl/attacl) and anon must hold 0 privileges independently on every public table
        FOREACH v_priv IN ARRAY ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','MAINTAIN','REFERENCES','TRIGGER'] LOOP
            IF EXISTS (
                SELECT 1 FROM pg_catalog.aclexplode(COALESCE(v_tbl.relacl, ARRAY[]::aclitem[])) AS acl
                WHERE acl.grantee = 0 AND acl.privilege_type = v_priv
            ) THEN
                RAISE EXCEPTION 'FAIL_PUBLIC_PRIV: PUBLIC (OID 0) holds table % on public.%', v_priv, v_tbl_name;
            END IF;
            IF v_priv IN ('SELECT','INSERT','UPDATE','REFERENCES') AND EXISTS (
                SELECT 1 FROM pg_catalog.pg_attribute a
                CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(a.attacl, ARRAY[]::aclitem[])) AS acl
                WHERE a.attrelid = v_tbl.rel_oid AND a.attnum > 0 AND NOT a.attisdropped
                  AND acl.grantee = 0 AND acl.privilege_type = v_priv
            ) THEN
                RAISE EXCEPTION 'FAIL_PUBLIC_COL_PRIV: PUBLIC (OID 0) holds column % on public.%', v_priv, v_tbl_name;
            END IF;
            IF has_table_privilege('anon', v_tbl.rel_oid, v_priv) THEN
                RAISE EXCEPTION 'FAIL_ANON_PRIV: anon holds % on public.%', v_priv, v_tbl_name;
            END IF;
        END LOOP;

        -- postgres and service_role must hold EVERY core privilege independently (AND, never comma-OR)
        FOREACH v_priv IN ARRAY ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','MAINTAIN','REFERENCES','TRIGGER'] LOOP
            IF NOT has_table_privilege('postgres', v_tbl.rel_oid, v_priv) THEN
                RAISE EXCEPTION 'FAIL_POSTGRES_PRIV: postgres missing % on public.%', v_priv, v_tbl_name;
            END IF;
            IF NOT has_table_privilege('service_role', v_tbl.rel_oid, v_priv) THEN
                RAISE EXCEPTION 'FAIL_SERVICE_ROLE_PRIV: service_role missing % on public.%', v_priv, v_tbl_name;
            END IF;
        END LOOP;

        -- authenticated must NEVER hold INSERT, TRUNCATE, MAINTAIN, REFERENCES, or TRIGGER on any public table
        FOREACH v_priv IN ARRAY ARRAY['INSERT','TRUNCATE','MAINTAIN','REFERENCES','TRIGGER'] LOOP
            IF has_table_privilege('authenticated', v_tbl.rel_oid, v_priv) THEN
                RAISE EXCEPTION 'FAIL_AUTH_PRIV: authenticated unexpectedly holds % on public.%', v_priv, v_tbl_name;
            END IF;
        END LOOP;

        v_expected_sel := v_tbl_name NOT IN (
            'idempotency_keys','messages','user_blocks',
            'account_deletion_requests','account_deletion_reauth_challenges','account_deletion_worker_leases'
        );
        v_expected_del := (v_tbl_name = 'device_tokens');
        v_expected_upd := v_tbl_name IN ('conversation_participants', 'notification_events');

        IF has_table_privilege('authenticated', v_tbl.rel_oid, 'SELECT') <> v_expected_sel THEN
            RAISE EXCEPTION 'FAIL_AUTH_SELECT: SELECT expectation mismatch on public.%', v_tbl_name;
        END IF;
        IF has_table_privilege('authenticated', v_tbl.rel_oid, 'DELETE') <> v_expected_del THEN
            RAISE EXCEPTION 'FAIL_AUTH_DELETE: DELETE expectation mismatch on public.%', v_tbl_name;
        END IF;
        IF has_table_privilege('authenticated', v_tbl.rel_oid, 'UPDATE') <> v_expected_upd THEN
            RAISE EXCEPTION 'FAIL_AUTH_UPDATE: UPDATE expectation mismatch on public.%', v_tbl_name;
        END IF;
    END LOOP;

    -- Verify column-scoped authenticated UPDATE never leaks to table level or wrong columns
    IF EXISTS (
        SELECT 1 FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(c.relacl, ARRAY[]::aclitem[])) AS acl
        JOIN pg_catalog.pg_roles gr ON gr.oid = acl.grantee
        WHERE n.nspname = 'public' AND c.relname IN ('conversation_participants', 'notification_events')
          AND gr.rolname = 'authenticated' AND acl.privilege_type = 'UPDATE'
    ) THEN
        RAISE EXCEPTION 'FAIL_TABLE_LEVEL_UPDATE: authenticated holds whole-table UPDATE grant on column-restricted table';
    END IF;
    SELECT array_agg(a.attname::text ORDER BY a.attname) INTO v_bad_cols
    FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class c ON c.oid = a.attrelid JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'conversation_participants' AND a.attnum > 0 AND NOT a.attisdropped
      AND has_column_privilege('authenticated', c.oid, a.attname, 'UPDATE')
      AND a.attname NOT IN ('last_read_at', 'is_muted');
    IF v_bad_cols IS NOT NULL
       OR NOT has_column_privilege('authenticated', 'public.conversation_participants', 'last_read_at', 'UPDATE')
       OR NOT has_column_privilege('authenticated', 'public.conversation_participants', 'is_muted', 'UPDATE') THEN
        RAISE EXCEPTION 'FAIL_COL_UPDATE: Unexpected or missing authenticated UPDATE columns on conversation_participants: %', v_bad_cols;
    END IF;
    SELECT array_agg(a.attname::text ORDER BY a.attname) INTO v_bad_cols
    FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class c ON c.oid = a.attrelid JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'notification_events' AND a.attnum > 0 AND NOT a.attisdropped
      AND has_column_privilege('authenticated', c.oid, a.attname, 'UPDATE')
      AND a.attname <> 'read_at';
    IF v_bad_cols IS NOT NULL
       OR NOT has_column_privilege('authenticated', 'public.notification_events', 'read_at', 'UPDATE') THEN
        RAISE EXCEPTION 'FAIL_COL_UPDATE: Unexpected or missing authenticated UPDATE columns on notification_events: %', v_bad_cols;
    END IF;

    -- Explicit checks for audit_logs, dispute_assignment_history, user_reports, and submit_user_report RPC (PUBLIC via OID 0)
    FOREACH v_tbl_name IN ARRAY ARRAY['audit_logs', 'dispute_assignment_history', 'user_reports'] LOOP
        IF EXISTS (
            SELECT 1 FROM pg_catalog.pg_class c
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(c.relacl, ARRAY[]::aclitem[])) AS acl
            WHERE n.nspname = 'public' AND c.relname = v_tbl_name AND acl.grantee = 0
        ) OR EXISTS (
            SELECT 1 FROM pg_catalog.pg_attribute a
            JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(a.attacl, ARRAY[]::aclitem[])) AS acl
            WHERE n.nspname = 'public' AND c.relname = v_tbl_name AND a.attnum > 0 AND NOT a.attisdropped AND acl.grantee = 0
        ) THEN
            RAISE EXCEPTION 'FAIL_AUDIT_OR_REPORT_PUBLIC_PRIV: PUBLIC (OID 0) holds privilege on public.%', v_tbl_name;
        END IF;
        IF NOT has_table_privilege('authenticated', 'public.' || v_tbl_name, 'SELECT')
           OR has_table_privilege('authenticated', 'public.' || v_tbl_name, 'INSERT')
           OR has_table_privilege('authenticated', 'public.' || v_tbl_name, 'UPDATE')
           OR has_table_privilege('authenticated', 'public.' || v_tbl_name, 'DELETE')
           OR has_table_privilege('authenticated', 'public.' || v_tbl_name, 'TRUNCATE')
           OR has_table_privilege('authenticated', 'public.' || v_tbl_name, 'MAINTAIN')
           OR has_table_privilege('authenticated', 'public.' || v_tbl_name, 'REFERENCES')
           OR has_table_privilege('authenticated', 'public.' || v_tbl_name, 'TRIGGER') THEN
            RAISE EXCEPTION 'FAIL_AUDIT_OR_REPORT_PRIV: Unexpected authenticated privilege on public.%', v_tbl_name;
        END IF;
    END LOOP;
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_proc WHERE oid = to_regprocedure('public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)'))
       OR EXISTS (
           SELECT 1 FROM pg_catalog.pg_proc p
           WHERE p.oid = to_regprocedure('public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)')
             AND (
                 p.proacl IS NULL
                 OR EXISTS (
                     SELECT 1 FROM pg_catalog.aclexplode(p.proacl) AS acl
                     WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
                 )
             )
       )
       OR has_function_privilege('anon', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE')
       OR has_function_privilege('authenticated', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE')
       OR NOT has_function_privilege('service_role', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE') THEN
        RAISE EXCEPTION 'FAIL_SUBMIT_USER_REPORT: Invalid EXECUTE grants on submit_user_report';
    END IF;

    -- 9.10 Required Triggers (All 6 Security + All 14 updated_at = 20 Exact), Indexes, Constraints & BIGINT _paise Columns
    FOR v_trig IN
        SELECT * FROM (VALUES
            ('audit_logs',                    'trg_audit_logs_immutable_row'),
            ('audit_logs',                    'trg_audit_logs_immutable_truncate'),
            ('dispute_assignment_history',    'trg_dispute_assignment_history_immutable_row'),
            ('dispute_assignment_history',    'trg_dispute_assignment_history_immutable_truncate'),
            ('messages',                      'trg_messages_before_update_guard'),
            ('user_blocks',                   'trg_user_blocks_revoke_location_shares'),
            ('platform_users',                'trg_platform_users_updated_at'),
            ('user_profiles',                 'trg_user_profiles_updated_at'),
            ('verification_records',          'trg_verification_records_updated_at'),
            ('liquidity_intents',             'trg_liquidity_intents_updated_at'),
            ('match_requests',                'trg_match_requests_updated_at'),
            ('match_allocations',             'trg_match_allocations_updated_at'),
            ('exchange_sessions',             'trg_exchange_sessions_updated_at'),
            ('temporary_location_shares',     'trg_temporary_location_shares_updated_at'),
            ('conversations',                 'trg_conversations_updated_at'),
            ('user_reports',                  'trg_user_reports_updated_at'),
            ('disputes',                      'trg_disputes_updated_at'),
            ('appeals',                       'trg_appeals_updated_at'),
            ('device_tokens',                 'trg_device_tokens_updated_at'),
            ('account_deletion_requests',     'trg_account_deletion_requests_updated_at')
        ) AS tr(tbl, tgname)
    LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_catalog.pg_trigger t
            JOIN pg_catalog.pg_class c ON c.oid = t.tgrelid
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public' AND c.relname = v_trig.tbl AND t.tgname = v_trig.tgname AND NOT t.tgisinternal AND t.tgenabled <> 'D'
        ) THEN
            RAISE EXCEPTION 'FAIL_TRIGGER: Missing or disabled trigger %.%', v_trig.tbl, v_trig.tgname;
        END IF;
    END LOOP;
    SELECT count(*) INTO v_trig_count
    FROM pg_catalog.pg_trigger t
    JOIN pg_catalog.pg_class c ON c.oid = t.tgrelid
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND NOT t.tgisinternal;
    IF v_trig_count <> 20 THEN
        RAISE EXCEPTION 'FAIL_TRIGGER_COUNT: Expected 20 non-internal triggers in public, found %', v_trig_count;
    END IF;

    FOREACH v_idx_name IN ARRAY ARRAY[
        'uq_match_requests_pending_pair',
        'uq_match_requests_pending_unordered_pair',
        'uq_match_allocations_request_idempotency',
        'uq_location_proposals_one_approved_per_session',
        'uq_location_proposals_one_open_per_session',
        'uq_verification_records_user_type_verified',
        'uq_user_reports_open_interaction',
        'idx_user_reports_queue_created_desc',
        'idx_user_reports_priority_queue',
        'uq_account_deletion_active_per_user',
        'idx_notification_events_outbox_pending',
        'idx_messages_conv_created_asc'
    ] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_indexes WHERE schemaname = 'public' AND indexname = v_idx_name) THEN
            RAISE EXCEPTION 'FAIL_INDEX: Missing required index %', v_idx_name;
        END IF;
    END LOOP;

    FOREACH v_chk_name IN ARRAY ARRAY[
        'chk_liquidity_intents_opposite_types',
        'chk_liquidity_intents_capacity_invariant',
        'chk_liquidity_intents_window',
        'chk_user_reports_resolved_at_consistency',
        'chk_temp_loc_max_ttl'
    ] LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_catalog.pg_constraint con
            JOIN pg_catalog.pg_namespace n ON n.oid = con.connamespace
            WHERE n.nspname = 'public' AND con.conname = v_chk_name
        ) THEN
            RAISE EXCEPTION 'FAIL_CONSTRAINT: Missing CHECK constraint %', v_chk_name;
        END IF;
    END LOOP;

    SELECT count(*), count(*) FILTER (WHERE data_type <> 'bigint')
      INTO v_paise_total, v_paise_non_bigint
    FROM information_schema.columns
    WHERE table_schema = 'public' AND column_name LIKE '%\_paise' ESCAPE '\';
    IF v_paise_total < 9 OR v_paise_non_bigint <> 0 THEN
        RAISE EXCEPTION 'FAIL_PAISE_BIGINT: Expected >= 9 bigint *_paise columns with 0 non-bigint (total=%, bad=%)', v_paise_total, v_paise_non_bigint;
    END IF;

    -- 9.11 CLS-02 UTC Pinning, RLS Policies, strict provision_user() & 14 RPC Contracts
    FOREACH v_fn IN ARRAY ARRAY[
        'public.get_admin_user_reports_queue(text,text,text,integer,smallint,timestamp with time zone,uuid)',
        'public.get_admin_user_report_detail(uuid)',
        'public.get_admin_user_report_messages(uuid,integer,timestamp with time zone,uuid)',
        'public.start_user_report_review(uuid,uuid)',
        'public.resolve_user_report(uuid,text,text,uuid)'
    ] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_proc WHERE oid = v_fn::regprocedure AND 'TimeZone=UTC' = ANY(proconfig)) THEN
            RAISE EXCEPTION 'FAIL_UTC_PIN: Missing TimeZone=UTC on %', v_fn;
        END IF;
    END LOOP;
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname = 'public' AND tablename = 'audit_logs' AND policyname = 'audit_logs_select_mod_or_admin')
       OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname = 'public' AND tablename = 'disputes') THEN
        RAISE EXCEPTION 'FAIL_RLS_POLICIES: Missing expected RLS policies on disputes or audit_logs';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'provision_user' AND p.pronargs = 0 AND p.prosecdef
          AND pg_get_functiondef(p.oid) ILIKE '%v_phone_confirmed_at IS NOT NULL%'
          AND pg_get_functiondef(p.oid) ILIKE '%AND NULLIF%'
          AND pg_get_functiondef(p.oid) NOT ILIKE '%OR NULLIF(pg_catalog.btrim(COALESCE(v_auth_phone%'
          AND pg_get_functiondef(p.oid) NOT ILIKE '%OR NULLIF(BTRIM(COALESCE(v_auth_phone%'
    ) THEN
        RAISE EXCEPTION 'FAIL_PROVISION_USER: Strict phone_confirmed_at AND guard missing or OR regression detected';
    END IF;
    IF (
        WITH expected_rpcs(sig, exp_pub, exp_anon, exp_auth, exp_sr) AS (
            VALUES
              ('public.expire_stale_lifecycle_records()', false, false, false, true),
              ('public.request_account_deletion(text,text,uuid)', false, false, true, true),
              ('public.complete_account_deletion_auth_cleanup(uuid,boolean,text)', false, false, false, true),
              ('public.acquire_account_deletion_worker_lease(text,uuid,integer)', false, false, false, true),
              ('public.release_account_deletion_worker_lease(text,uuid)', false, false, false, true),
              ('public.list_pending_retention_account_deletions(integer)', false, false, false, true),
              ('public.process_pending_account_deletion(uuid)', false, false, false, true),
              ('public.list_account_deletions_pending_auth(integer)', false, false, false, true),
              ('public.invoke_account_deletion_reconcile_edge_worker(text,text)', false, false, false, true),
              ('public.start_account_deletion_reauth()', false, false, true, true),
              ('public.cancel_my_account_deletion_request()', false, false, true, true),
              ('public.get_my_account_deletion_status()', false, false, true, true),
              ('public.grant_moderator_role(uuid,text,text,text)', false, false, true, true),
              ('public.revoke_moderator_role(uuid,text,text)', false, false, true, true)
        )
        SELECT count(*) FROM expected_rpcs e LEFT JOIN pg_catalog.pg_proc p ON p.oid = to_regprocedure(e.sig)
        WHERE p.oid IS NULL OR NOT p.prosecdef
           OR NOT EXISTS (SELECT 1 FROM unnest(COALESCE(p.proconfig, ARRAY[]::text[])) c WHERE c LIKE 'search_path=%')
           OR ((p.proacl IS NULL OR EXISTS (SELECT 1 FROM pg_catalog.aclexplode(p.proacl) AS acl WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE')) <> e.exp_pub)
           OR has_function_privilege('anon', p.oid, 'EXECUTE') <> e.exp_anon
           OR has_function_privilege('authenticated', p.oid, 'EXECUTE') <> e.exp_auth
           OR has_function_privilege('service_role', p.oid, 'EXECUTE') <> e.exp_sr
    ) <> 0 THEN
        RAISE EXCEPTION 'FAIL_RPC_CONTRACT: One or more of the 14 expected Edge/Lifecycle RPCs failed contract check';
    END IF;

    -- 9.12 Full Auth & Domain Baseline Row Parity (Zero PII Printed; cron-safe on $TestDb and gated on $DrillDb if cron already fired)
    IF pg_catalog.current_database() = 'lex_cls05b2_test_db'
       AND (SELECT count(*) FROM cron.job_run_details) <> 0 THEN
        RAISE EXCEPTION 'FAIL_TESTDB_CRON_ISOLATION: Expected 0 cron.job_run_details rows on lex_cls05b2_test_db';
    END IF;
    IF (SELECT count(*) FROM auth.users) <> 6
       OR (SELECT count(*) FROM auth.users WHERE phone_confirmed_at IS NOT NULL) <> 4
       OR (SELECT count(*) FROM auth.identities) <> 6
       OR (SELECT count(*) FROM auth.mfa_factors) <> 0
       OR (SELECT count(*) FROM public.platform_users) <> 4
       OR (SELECT count(*) FROM public.verification_records WHERE status = 'verified') <> 4
       OR (SELECT count(*) FROM public.user_profiles WHERE basic_verification_status = 'phone_verified') <> 4
       OR (SELECT count(*) FROM vault.secrets) <> 0
       OR (SELECT count(*) FROM storage.buckets) <> 0
       OR (SELECT count(*) FROM storage.objects) <> 0 THEN
        RAISE EXCEPTION 'FAIL_ROW_PARITY: Aggregate Auth/User/Vault/Storage baseline row count mismatch';
    END IF;
    IF (pg_catalog.current_database() = 'lex_cls05b2_test_db' OR (SELECT count(*) FROM cron.job_run_details) = 0)
       AND (
           (SELECT count(*) FROM public.liquidity_intents) <> 2
           OR (SELECT count(*) FROM public.match_requests) <> 1
           OR (SELECT count(*) FROM public.match_allocations) <> 1
           OR (SELECT count(*) FROM public.conversations) <> 1
           OR (SELECT count(*) FROM public.match_events) <> 6
           OR (SELECT count(*) FROM public.notification_events) <> 7
           OR (SELECT count(*) FROM public.reputation_events) <> 2
           OR (SELECT count(*) FROM public.audit_logs) <> 21
           OR (SELECT count(*) FROM public.messages) <> 0
           OR (SELECT count(*) FROM public.disputes) <> 0
           OR (SELECT count(*) FROM public.user_reports) <> 0
           OR (SELECT count(*) FROM public.user_blocks) <> 0
           OR (SELECT count(*) FROM public.call_sessions) <> 0
           OR (SELECT count(*) FROM public.temporary_location_shares) <> 0
           OR (SELECT count(*) FROM public.appeals) <> 0
           OR (SELECT count(*) FROM public.device_tokens) <> 0
           OR (SELECT count(*) FROM public.idempotency_keys) <> 0
           OR (SELECT count(*) FROM public.account_deletion_requests) <> 0
       ) THEN
        RAISE EXCEPTION 'FAIL_ROW_PARITY: Domain baseline row count mismatch (db=%, cron_runs=%)',
            pg_catalog.current_database(), (SELECT count(*) FROM cron.job_run_details);
    END IF;
END;
$$;
'@ -replace "`r`n", "`n"
    Write-LockedUtf8File -FilePath (Join-Path $drillTmp '03_assert_invariants.sql') -Content ($assertSql.TrimEnd() + "`n")
    $invRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $DrillDb, '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/03_assert_invariants.sql')
    if ($invRes.ExitCode -ne 0) { throw "Invariant assertion block on $DrillDb failed (exit $($invRes.ExitCode)): $(Format-SafeErrorExcerpt $invRes.Stderr)" }

    $invTestRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $TestDb, '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/03_assert_invariants.sql')
    if ($invTestRes.ExitCode -ne 0) { throw "Invariant assertion block on $TestDb failed (exit $($invTestRes.ExitCode)): $(Format-SafeErrorExcerpt $invTestRes.Stderr)" }

    # 10. Classified 28-Suite SQL Regression Check on Isolated $TestDb + Dynamic Multi-Schema 04_row_sig.sql Guard
    $sigSql = @'
\set QUIET on
BEGIN;
CREATE FUNCTION pg_temp._lex_snapshot_sigs()
RETURNS TABLE(sig_line text)
LANGUAGE plpgsql
AS $$
DECLARE
    v_rec RECORD;
    v_cnt BIGINT;
    v_dig TEXT;
    v_cat_raw TEXT;
    v_seq_cnt BIGINT;
    v_seq_list TEXT;
    v_cron_runs TEXT;
    v_runid_seq TEXT;
BEGIN
    SELECT
        COALESCE((SELECT pg_catalog.string_agg(n.nspname || ':' || COALESCE(n.nspacl::text, '<NULL>'), ',' ORDER BY n.nspname)
                  FROM pg_catalog.pg_namespace n
                  WHERE n.nspname NOT LIKE 'pg\_%' ESCAPE '\' AND n.nspname <> 'information_schema'), '') || '||' ||
        COALESCE((SELECT pg_catalog.string_agg(n.nspname || '.' || c.relname || ':' || c.relkind::text || ':' || c.relrowsecurity::text || ':' || c.relforcerowsecurity::text || ':' || c.relowner::text || ':' || COALESCE(c.relacl::text, '<NULL>'), ',' ORDER BY n.nspname, c.relname)
                  FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                  WHERE n.nspname IN ('public','private','auth','storage','vault','supabase_migrations','cron') AND c.relkind IN ('r','p','v','m','f','S')), '') || '||' ||
        COALESCE((SELECT pg_catalog.string_agg(n.nspname || '.' || c.relname || '.' || a.attname || ':' || COALESCE(a.attacl::text, '<NULL>'), ',' ORDER BY n.nspname, c.relname, a.attname)
                  FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class c ON c.oid = a.attrelid JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                  WHERE n.nspname IN ('public','private') AND c.relkind IN ('r','p','v','m') AND a.attnum > 0 AND NOT a.attisdropped AND a.attacl IS NOT NULL), '') || '||' ||
        COALESCE((SELECT pg_catalog.string_agg(n.nspname || '.' || p.proname || '(' || pg_catalog.oidvectortypes(p.proargtypes) || '):' || p.prosecdef::text || ':' || COALESCE(array_to_string(p.proconfig, ';'), '') || ':' || COALESCE(p.proacl::text, '<NULL>'), ',' ORDER BY n.nspname, p.proname, pg_catalog.oidvectortypes(p.proargtypes))
                  FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname IN ('public','private')), '') || '||' ||
        COALESCE((SELECT pg_catalog.string_agg(n.nspname || '.' || c.relname || '.' || t.tgname || ':' || t.tgenabled::text, ',' ORDER BY n.nspname, c.relname, t.tgname)
                  FROM pg_catalog.pg_trigger t JOIN pg_catalog.pg_class c ON c.oid = t.tgrelid JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                  WHERE n.nspname IN ('public','private','auth','storage') AND NOT t.tgisinternal), '') || '||' ||
        COALESCE((SELECT pg_catalog.string_agg(p.schemaname || '.' || p.tablename || '.' || p.policyname || ':' || p.cmd || ':' || COALESCE(array_to_string(p.roles, '+'), '') || ':' || COALESCE(p.qual, '') || ':' || COALESCE(p.with_check, ''), ',' ORDER BY p.schemaname, p.tablename, p.policyname)
                  FROM pg_catalog.pg_policies p WHERE p.schemaname IN ('public','private','auth','storage')), '') || '||' ||
        COALESCE((SELECT pg_catalog.string_agg(n.nspname || ':' || d.defaclrole::text || ':' || d.defaclobjtype::text || ':' || COALESCE(d.defaclacl::text, '<NULL>'), ',' ORDER BY n.nspname, d.defaclrole, d.defaclobjtype)
                  FROM pg_catalog.pg_default_acl d JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
                  WHERE n.nspname IN ('public','private')), '') || '||' ||
        COALESCE((SELECT pg_catalog.string_agg(e.extname || ':' || e.extversion, ',' ORDER BY e.extname)
                  FROM pg_catalog.pg_extension e), '') || '||' ||
        COALESCE((SELECT pg_catalog.string_agg(r.rolname || ':' || r.rolsuper::text || r.rolinherit::text || r.rolcreaterole::text || r.rolcreatedb::text || r.rolcanlogin::text || r.rolbypassrls::text || r.rolreplication::text, ',' ORDER BY r.rolname)
                  FROM pg_catalog.pg_roles r WHERE r.rolname NOT LIKE 'pg\_%' ESCAPE '\'), '') || '||' ||
        COALESCE((SELECT pg_catalog.string_agg(pt.schemaname || '.' || pt.tablename, ',' ORDER BY pt.schemaname, pt.tablename)
                  FROM pg_catalog.pg_publication_tables pt WHERE pt.pubname = 'supabase_realtime'), '')
    INTO v_cat_raw;

    sig_line := 'CATALOG|' || pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(v_cat_raw, 'UTF8')), 'hex');
    RETURN NEXT;

    SELECT
        count(*),
        COALESCE(pg_catalog.string_agg(
            s.schemaname || '.' || s.sequencename || '=' || COALESCE(s.last_value::text, '<NULL>'),
            '|' ORDER BY s.schemaname, s.sequencename
        ), '<NONE>')
    INTO v_seq_cnt, v_seq_list
    FROM pg_catalog.pg_sequences s
    WHERE s.schemaname NOT IN ('pg_catalog','information_schema','pg_toast')
      AND NOT (s.schemaname = 'cron' AND s.sequencename = 'runid_seq');

    sig_line := 'SEQUENCES|' || v_seq_cnt::text || '|' || pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(v_seq_list, 'UTF8')), 'hex') || '|' || v_seq_list;
    RETURN NEXT;

    FOR v_rec IN
        SELECT n.nspname AS sch, c.relname AS tbl
        FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE c.relkind IN ('r','p') AND NOT c.relispartition
          AND (
              n.nspname IN ('public','private','auth','storage','vault','supabase_migrations')
              OR (n.nspname = 'cron' AND c.relname = 'job')
          )
        ORDER BY n.nspname, c.relname
    LOOP
        EXECUTE format(
            'SELECT count(*), pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(COALESCE(pg_catalog.string_agg(pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(pg_catalog.row_to_json(t)::text, ''UTF8'')), ''hex''), '','' ORDER BY pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(pg_catalog.row_to_json(t)::text, ''UTF8'')), ''hex'')), ''<EMPTY>''), ''UTF8'')), ''hex'') FROM %I.%I t',
            v_rec.sch, v_rec.tbl
        ) INTO v_cnt, v_dig;
        sig_line := 'TBL|' || v_rec.sch || '.' || v_rec.tbl || '=' || v_cnt::text || ':' || v_dig;
        RETURN NEXT;
    END LOOP;

    v_cron_runs := COALESCE((SELECT count(*)::text || ':' || COALESCE(max(runid)::text, '0') FROM cron.job_run_details), '0:0');
    v_runid_seq := COALESCE((SELECT s.last_value::text FROM pg_catalog.pg_sequences s WHERE s.schemaname = 'cron' AND s.sequencename = 'runid_seq'), '<NULL>');
    sig_line := 'CRON_BG|' || v_cron_runs || '|' || v_runid_seq;
    RETURN NEXT;
END;
$$;
\set QUIET off
SELECT sig_line FROM pg_temp._lex_snapshot_sigs();
\set QUIET on
ROLLBACK;
'@ -replace "`r`n", "`n"
    Write-LockedUtf8File -FilePath (Join-Path $drillTmp '04_row_sig.sql') -Content ($sigSql.TrimEnd() + "`n")
    $sqlFiles = @(Get-ChildItem -LiteralPath "$RepoRoot\supabase\tests" -Filter '*.sql' -File | Sort-Object Name)
    if ($sqlFiles.Count -ne 28) { throw "Expected 28 SQL test suites in supabase\tests, found $($sqlFiles.Count)." }

    $expected413aKeys = @(
        'ID-SETUP','SCN-D-DISCOVERY','SCN-D-PROPOSAL','SCN-D-TTL-CHECK','SCN-D-SHARES',
        'SCN-E-NEG-DIRECT-SEL','SCN-E-NEG-OUTSIDER','SCN-E-NEG-DIRECT-INS','SCN-E-NEG-EMPTY','SCN-E-NEG-2001',
        'SCN-C-E-BLOCKED-MSG','SCN-C-HELPERS','SCN-C-MATCH-DISC','SCN-C-UNBLOCK','SCN-E-IDEMPOTENT',
        'SCN-B-E-READONLY','SCN-B-CASCADE','SCN-A-PARTICIPANT','SCN-F-AAL1-CLAIM','SCN-F-UNASSIGNED',
        'SCN-F-SELF-GUARD','SCN-F-AAL2-FLOW','SCN-F-IMMUT-AUDIT','SCN-F-IMMUT-HIST'
    )

    function Get-ComparableSnapshotLines {
        param([string]$RawOutput)
        $lines = @($RawOutput -split "\r?\n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
        $unexpected = @($lines | Where-Object { $_ -notmatch '^(?:CATALOG|SEQUENCES|TBL|CRON_BG)\|' })
        if ($unexpected.Count -gt 0) {
            throw "Unexpected output lines in 04_row_sig.sql: count=$($unexpected.Count)"
        }
        return [pscustomobject]@{
            CoreLines = @($lines | Where-Object { $_ -match '^(?:CATALOG|SEQUENCES|TBL)\|' } | Sort-Object)
            TblCount  = @($lines | Where-Object { $_ -match '^TBL\|' }).Count
            CronBg    = @($lines | Where-Object { $_ -match '^CRON_BG\|' } | Select-Object -First 1) -join ''
        }
    }

    # Observe primary $DrillDb CRON_BG telemetry without modifying cron.job
    $restorePreSigRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $DrillDb, '-X', '-v', 'ON_ERROR_STOP=1', '-At', '-f', '/drill/04_row_sig.sql')
    if ($restorePreSigRes.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($restorePreSigRes.Stdout)) {
        throw "Primary restore DB baseline signature query failed: $(Format-SafeErrorExcerpt $restorePreSigRes.Stderr)"
    }
    $restorePreSnap = Get-ComparableSnapshotLines -RawOutput $restorePreSigRes.Stdout

    $baseSigRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $TestDb, '-X', '-v', 'ON_ERROR_STOP=1', '-At', '-f', '/drill/04_row_sig.sql')
    if ($baseSigRes.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($baseSigRes.Stdout)) {
        throw "Baseline pre-suite signature query on $TestDb failed: $(Format-SafeErrorExcerpt $baseSigRes.Stderr)"
    }
    $baselineSnap = Get-ComparableSnapshotLines -RawOutput $baseSigRes.Stdout
    if ($baselineSnap.TblCount -lt 68 -or $baselineSnap.CoreLines.Count -lt 70) {
        throw "Unexpected core signature counts on $($TestDb): tables=$($baselineSnap.TblCount), core=$($baselineSnap.CoreLines.Count) (expected >= 68 tables and >= 70 total lines)"
    }
    if ($baselineSnap.CronBg -notmatch '^CRON_BG\|0:0\|') {
        throw "Unexpected initial cron activity inside isolated $($TestDb): $($baselineSnap.CronBg)"
    }

    foreach ($sf in $sqlFiles) {
        $preSigRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $TestDb, '-X', '-v', 'ON_ERROR_STOP=1', '-At', '-f', '/drill/04_row_sig.sql')
        if ($preSigRes.ExitCode -ne 0) { throw "Pre-suite signature query failed before $($sf.Name): $(Format-SafeErrorExcerpt $preSigRes.Stderr)" }
        $preSnap = Get-ComparableSnapshotLines -RawOutput $preSigRes.Stdout

        if ($sf.Name -eq 'verify_stage4_13_a_fixtures.sql') {
            # Verbatim file is BLOCKED on populated snapshots due to L700-L726 post-ROLLBACK zero-row check; run isolated L1..L698 ROLLBACK slice
            $rawLines = [System.IO.File]::ReadAllLines($sf.FullName, [System.Text.Encoding]::UTF8)
            $rbIdx = -1
            for ($li = 0; $li -lt $rawLines.Length; $li++) {
                if ($rawLines[$li].Trim() -eq 'ROLLBACK;') { $rbIdx = $li; break }
            }
            if ($rbIdx -lt 0) { throw 'Could not locate ROLLBACK; boundary in verify_stage4_13_a_fixtures.sql' }
            Write-LockedUtf8Lines -FilePath (Join-Path $drillTmp 'inner_413a.sql') -Lines $rawLines[0..$rbIdx]
            $r413 = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $TestDb, '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/inner_413a.sql')
            if ($r413.ExitCode -ne 0) { throw "verify_stage4_13_a_fixtures.sql inner checks failed: $(Format-SafeErrorExcerpt $r413.Stderr)" }
            $combined413Output = ($r413.Stdout + "`n" + $r413.Stderr)
            foreach ($k in $expected413aKeys) {
                if ($combined413Output -notmatch [regex]::Escape("STAGE413A_PASS|$k|")) {
                    throw "verify_stage4_13_a_fixtures.sql missing expected assertion key: STAGE413A_PASS|$k|"
                }
            }
        } else {
            $tRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $TestDb, '-X', '-v', 'ON_ERROR_STOP=1', '-f', "/sqltests/$($sf.Name)")
            if ($tRes.ExitCode -ne 0) { throw "SQL test $($sf.Name) on $TestDb failed (exit $($tRes.ExitCode)): $(Format-SafeErrorExcerpt $tRes.Stderr)" }
        }

        $postSigRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $TestDb, '-X', '-v', 'ON_ERROR_STOP=1', '-At', '-f', '/drill/04_row_sig.sql')
        if ($postSigRes.ExitCode -ne 0) { throw "Post-suite signature query failed after $($sf.Name): $(Format-SafeErrorExcerpt $postSigRes.Stderr)" }
        $postSnap = Get-ComparableSnapshotLines -RawOutput $postSigRes.Stdout
        if (($postSnap.CoreLines -join "`n") -ne ($preSnap.CoreLines -join "`n") -or ($postSnap.CoreLines -join "`n") -ne ($baselineSnap.CoreLines -join "`n") -or $postSnap.CronBg -ne $baselineSnap.CronBg) {
            $diffKeys = @(Compare-Object -ReferenceObject $preSnap.CoreLines -DifferenceObject $postSnap.CoreLines | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" })
            throw ("SIGNATURE_OR_SEQUENCE_DRIFT_DETECTED after $($sf.Name) on $TestDb (cron_bg pre=[$($preSnap.CronBg)] post=[$($postSnap.CronBg)]): " + ($diffKeys -join ' | '))
        }
    }

    $restorePostSigRes = Invoke-NativeChecked -ExePath $dockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $DrillDb, '-X', '-v', 'ON_ERROR_STOP=1', '-At', '-f', '/drill/04_row_sig.sql')
    if ($restorePostSigRes.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($restorePostSigRes.Stdout)) {
        $restorePostSnap = Get-ComparableSnapshotLines -RawOutput $restorePostSigRes.Stdout
        Write-Host ("Primary restore DB ($DrillDb) CRON_BG telemetry: pre=[$($restorePreSnap.CronBg)] post=[$($restorePostSnap.CronBg)] (test suite isolated to $TestDb)")
    }

    $rtoSec = [math]::Round(((Get-Date).ToUniversalTime() - $drillStartUtc).TotalSeconds, 1)
    $Post44DefaultAclEvidenceVerified = $false
    if (-not $Post44DefaultAclEvidenceVerified) {
        throw "DEFAULT_ACL_ACCEPTANCE_BLOCKED: Core restore and 27+inner-4.13A suites completed (RTO=${rtoSec}s; $TestDb transactional digests/sequences preserved across $($baselineSnap.TblCount) tables; non-transactional stats/WAL/cron ticks isolated from test DB), but Default ACL acceptance remains BLOCKED pending authoritative post-#44 DEFAULT ACL evidence and isolated PG 17.12 pre/post-reset capture review (preserved non-secret diagnostic logs in ACL-locked directory: $defAclDiagDir)."
    }
    Write-Host "CLS-05B.2 ISOLATED RESTORE DRILL PASSED (RTO=${rtoSec}s, 1 read-only + 26 rolled-back + 24/24 4.13A inner PASS on $TestDb)"
}
catch {
    $primaryError = $_
}
finally {
    $ephemeralPgPw = $null
    if ($dockerExe) {
        try {
            $cleanupDockerRunner = { param([string[]]$DockerArgs) Invoke-NativeChecked -ExePath $dockerExe -ArgList $DockerArgs }
            Remove-OwnedDrillResources -Tracker $ownedResources -CleanupErrors $cleanupErrors -InvokeDocker $cleanupDockerRunner
        } catch {
            $cleanupErrors.Add("Docker resource cleanup threw exception: $($_.Exception.Message)")
        }
    }
    if (Test-Path -LiteralPath $drillTmp) {
        $filesToWipe = @()
        try {
            $filesToWipe = @(Get-ChildItem -LiteralPath $drillTmp -Recurse -File -Force -ErrorAction Stop)
        } catch {
            $cleanupErrors.Add("Failed enumerating temp files in $($drillTmp): $($_.Exception.Message)")
        }
        foreach ($tf in $filesToWipe) {
            try {
                Clear-DrillTempFile -PathToWipe $tf.FullName
            } catch {
                $cleanupErrors.Add("Failed cleaning temp file '$($tf.FullName)': $($_.Exception.Message)")
            }
        }
        try {
            Remove-Item -LiteralPath $drillTmp -Recurse -Force -ErrorAction Stop
        } catch {
            $cleanupErrors.Add("Failed removing temp directory $($drillTmp): $($_.Exception.Message)")
        }
        if (Test-Path -LiteralPath $drillTmp) {
            $cleanupErrors.Add("Temp directory still exists after cleanup: $drillTmp")
        }
    }
    if ($defAclDiagDir -and (Test-Path -LiteralPath $defAclDiagDir)) {
        try {
            Assert-PathAclLockedToCurrentUser -PathToCheck $defAclDiagDir -ExpectDirectory
            foreach ($df in @(Get-ChildItem -LiteralPath $defAclDiagDir -File -Force -ErrorAction Stop)) {
                Assert-PathAclLockedToCurrentUser -PathToCheck $df.FullName
            }
        } catch {
            $cleanupErrors.Add("Preserved Default ACL diagnostic evidence ACL check failed for $($defAclDiagDir): $($_.Exception.Message)")
        }
        Write-Warning "Preserved non-secret Default ACL diagnostic logs retained outside drillTmp for operator review: $defAclDiagDir. When review is complete, delete manually with: Remove-Item -LiteralPath '$defAclDiagDir' -Recurse -Force"
    }
    if ($preservedErrLog) {
        Write-Warning "ACL-restricted failure log retained outside drillTmp for triage: $preservedErrLog (POTENTIALLY SENSITIVE: regex redaction may NOT remove all SQL literals or PII; delete manually after triage with: Remove-Item -LiteralPath '$preservedErrLog' -Force; Remove-Item -LiteralPath (Split-Path '$preservedErrLog' -Parent) -Recurse -Force)."
    }
    try {
        foreach ($bf in (Assert-BackupHashesIntact -PostDir $BackupDir -PrevDir $PrevBkDir)) {
            $cleanupErrors.Add($bf)
        }
    } catch {
        $cleanupErrors.Add("Backup hash integrity re-verification failed with exception: $($_.Exception.Message)")
    }
    if ($cleanupErrors.Count -gt 0) {
        Write-Warning ("CLEANUP_ERRORS_DETECTED: " + ($cleanupErrors -join ' | '))
    }
}

if ($null -ne $primaryError -and $cleanupErrors.Count -gt 0) {
    throw ("DRILL_AND_CLEANUP_FAILED | OriginalError=[$($primaryError.Exception.Message)] | CleanupErrors=[$($cleanupErrors -join ' ; ')]")
}
if ($null -ne $primaryError) {
    throw $primaryError
}
if ($cleanupErrors.Count -gt 0) {
    throw ("Cleanup completed with $($cleanupErrors.Count) error(s): " + ($cleanupErrors -join ' | '))
}
```

---

## 8. Acceptance Criteria & Post-Drill Failure Cleanup Policy

### Drill Pass Criteria (With Explicit `BLOCKED` Gate Until Post-`#44` Evidence Obtained)
- Pre-drill disk (`>= 2.0 GB` live free; `~6.33 GB` baseline on `2026-12-27`), `4/4` post-CLS-04 + `4/4` pre-CLS-04 SHA-256 verification, cached image inspect, and zero-collision gates pass without pulling remote images (`0` pre-existing `lex_cls05b2_drill_*` deleted).
- Tracked `--network none` helper containers (`lex_cls05b2_drill_sha256`, `lex_cls05b2_drill_toc` with `lex.drill.owner=cls05b2` + `lex.drill.run_id=<runStamp>` and `CreateOutputId == VerifiedId`) verify `SHA256SUMS.txt` (`ExitCode == 0`) and `pg_restore --list` (`1,907` lines = `15` `;` headers + `1,892` entries, `ExitCode == 0`), and `-DecryptOnly` completes with per-file current-user-only NTFS ACL locking & verification across `$drillTmp`.
- `lex_cls05b2_drill_net` is `--internal`, `lex_cls05b2_drill_pg17` passes `State.Running == true`, `HostConfig.PublishAllPorts == false`, `HostConfig.PortBindings == {}` (or `null`), `NetworkSettings.Ports == {"5432/tcp":null}`, delimited single-network attachment (`lex_cls05b2_drill_net`), bounded TCP `pg_isready -h localhost -p 5432` + authenticated `psql` readiness, PostgreSQL `17.12` (`170012`), `00a_check_superusers.sql` runtime preflight gate (`postgres` and `supabase_admin` exist in `pg_catalog.pg_roles` with `rolsuper = true`), fail-closed `roles_filtered.sql` / `roles_filtered_test.sql`, and `pg_restore --exit-on-error` into both `lex_cls05b2_restore_db` and isolated `lex_cls05b2_test_db` (`TEMPLATE template0`, preceded by `02a_capture_defacl.sql` / `02_acl_reset.sql`) completes with `ExitCode == 0`, `0` errors, and `0` warnings.
- **Default ACL Acceptance Gate (`BLOCKED — NOT READY FOR SIGN-OFF`):**
  - Fail-closed assertions in `9.8` remain active (`0` `PUBLIC` OID `0`, `('postgres','supabase_admin')` creator allowlist, `supabase_admin` `'f'` self-only, and provisional comparison against `#30` `48`-privilege reference).
  - All `4` non-secret Default ACL captures (`defacl_postgres_initdb.log`, `defacl_template0_pre_reset.log`, `defacl_post_reset.log`, `defacl_post_restore.log`, preserving `EMPTY_ACL` `{}` rows distinctly from absent rows via `LEFT JOIN LATERAL`) are retained in an ACL-locked directory `%TEMP%\lex_cls05b2_defacl_evidence_<stamp>\` outside `$drillTmp` across `finally` teardown, **and acceptance remains `BLOCKED`** (`$Post44DefaultAclEvidenceVerified = $false`) until post-`#44` `DEFAULT ACL` TOC/catalog evidence and isolated PG `17.12` pre-reset/post-reset/post-restore captures establish an authoritative post-`#44` baseline.
- `/drill/03_assert_invariants.sql` passes all remaining fail-closed gates on `lex_cls05b2_restore_db` and `lex_cls05b2_test_db` (with `lex_cls05b2_test_db` enforcing `0` `pg_cron` executions and deterministic exact row counts): `11` schemas, `auth = 27` / `storage = 10`, `44/44` migrations, `29/29` named `public` tables owned by `postgres` with PKs & RLS, `7/7` exact extension versions (`postgis = 3.3.7`), `3` `geography(Point,4326)` columns + GIST + `ST_AsText`/`ST_GeoHash`/`ST_DWithin`, `97/97` pinned `SECURITY DEFINER` + function ACLs (`PUBLIC` `OID 0` inspected via `proacl IS NULL` + `aclexplode`), `0` sequence grants (`PUBLIC` `OID 0` / `anon` / `authenticated`), independent per-privilege checks across `29/29` tables (`PUBLIC` `OID 0` via `aclexplode(relacl)` + `aclexplode(attacl)`, `anon`, `authenticated`, `service_role`, `postgres`, `audit_logs`, `dispute_assignment_history`, `user_reports`), all `7` `supabase_realtime_admin` flags false with `0` grants, all `20/20` enabled triggers (`6` security + `14` `updated_at`), required indexes/constraints/`bigint *_paise`, `14/14` RPCs (`PUBLIC` `OID 0` verified via `aclexplode`), `5/5` UTC RPCs, `2/2` exact active cron jobs, strictly `["public.conversations"]` Realtime without patching, `1` read-only + `26` transactionally rolled-back suites + `24/24` `STAGE413A_PASS` inner assertions on `lex_cls05b2_test_db` (`verify_stage4_13_a_fixtures.sql` verbatim marked `BLOCKED` on populated DB) with per-suite **`04_row_sig.sql` `[CATALOG]`, `[SEQUENCES]`, and `>= 68` multi-schema privacy-safe `[TBL]` SHA-256 content digests** unchanged across transactional runs, and full Auth/domain baseline row parity (`RTO <= 60m / 4h`).
- `finally` leaves `0` owned `lex_cls05b2_drill_*` helper/PG containers, volumes, or networks, refuses removal of any `UnresolvedPartial` / ID-mismatch / unverified resource (reporting `UNRESOLVED_PARTIAL_RESOURCE (MANUAL_CLEANUP_REQUIRED)` explicitly), independently verifies per-resource absence after removal, isolates per-file wipe/removal errors (preserving `$primaryError`, `$cleanupErrors`, and wrapped `Assert-BackupHashesIntact`), wipes & removes `$drillTmp`, preserves `$defAclDiagDir` outside `$drillTmp` (`defacl_*.log` evidence), preserves `supabase_*_local_exchange` & `lex_stg_p3_*`, and re-verifies all `4 + 4` backup SHA-256 checksums.

### Evidence Retention & Standalone Post-Triage Cleanup Policy
- **Default ACL Diagnostic Evidence (`%TEMP%\lex_cls05b2_defacl_evidence_<stamp>\`):** Contains non-secret catalog rows (`defacl_postgres_initdb.log`, `defacl_template0_pre_reset.log`, `defacl_post_reset.log`, `defacl_post_restore.log`) retained under current-user-only NTFS ACLs across `finally` for independent audit review. After review concludes, delete manually with standalone PowerShell:
  ```powershell
  Remove-Item -LiteralPath "$env:TEMP\lex_cls05b2_defacl_evidence_<stamp>" -Recurse -Force
  ```
- **Failure Log Retention (`%TEMP%\lex_cls05b2_restore_failure_<stamp>\pg_restore.stderr.restricted.log`):** Written only if `pg_restore` fails or emits errors/warnings, inside an ACL-locked folder outside `$drillTmp`. Treat as potentially sensitive diagnostic output (best-effort regex redaction is **not** assumed to scrub all SQL literals or PII) and never echo raw stderr lines to logs/console. After triage, zero-overwrite (optional) and remove using standalone PowerShell commands only (no script-local functions):
  ```powershell
  $failLog = "$env:TEMP\lex_cls05b2_restore_failure_<stamp>\pg_restore.stderr.restricted.log"
  [System.IO.File]::WriteAllBytes($failLog, (New-Object byte[] (Get-Item -LiteralPath $failLog).Length))
  Remove-Item -LiteralPath ([System.IO.Path]::GetDirectoryName($failLog)) -Recurse -Force
  ```
