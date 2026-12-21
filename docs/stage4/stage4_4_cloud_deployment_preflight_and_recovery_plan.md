# LocalExchange — Stage 4.4: Supabase Cloud Deployment Preflight & Recovery Plan

**Stage:** 4.4 (Cloud Deployment Preflight & Recovery Planning — Strictly Read-Only)  
**Workspace:** `C:\Projects\LocalExchange`  
**Cloud Project Reference:** `odfnltinkpjwsafvjbon` (`praasad1305's Project`)  
**Date:** 2026-12-18  
**Final Verdict:** **READY WITH CONDITIONS**

> **Readiness Summary:** All Cloud target checks, 6 pending migration SHA-256 checksums, dependency ordering, recovery procedures, and post-deployment acceptance checks are verified and ready. Deployment is **conditioned** solely on interactive runtime operator supply of the Cloud database password at the start of the approved maintenance window to (1) take and validate a **fresh post-Stage-4.44 PostgreSQL 17 custom-format backup** (replacing reliance on the `2026-12-11` pre-4.44 archive for recent `migrations 21–24` and staging test users `users=4`), and (2) execute the approved `supabase db push` window cleanly. Zero Cloud writes occurred during Stage 4.4.

---

## 1. Cloud Target Verification (Phase A — Read-Only Evidence)

Verified non-destructively using `env.cloud.local.json`, `supabase/.temp/*`, `npx --offline supabase --workdir "C:\Projects\LocalExchange" migration list --linked`, and `npx --offline supabase --workdir "C:\Projects\LocalExchange" db query --linked --read-only`:

| Check Item | Observed Evidence | Status |
| :--- | :--- | :---: |
| Linked project reference | `supabase/.temp/project-ref` = `odfnltinkpjwsafvjbon`; CLI target = `praasad1305's Project (odfnltinkpjwsafvjbon) · production` | **PASS** |
| Application environment target | `env.cloud.local.json`: `APP_ENV=staging`, `SUPABASE_URL=https://odfnltinkpjwsafvjbon.supabase.co` | **PASS** |
| Cloud PostgreSQL version | `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`server_version_num = 170012`) | **PASS** |
| Pooler host metadata | `aws-1-ap-south-1.pooler.supabase.com:5432`, DB `/postgres`, user `postgres.odfnltinkpjwsafvjbon` | **PASS** |
| Cloud migration count & latest | `24` remote migrations (`202611270001` through `20261210160000`) | **PASS** |
| Pending migrations (`"remote": ""`) | Exactly `6` (`20261211120000`, `20261211130000`, `20261216150000`, `20261216160000`, `20261216170000`, `20261218000000`) | **PASS** |
| Unexpected Cloud-only migrations | `0` | **PASS** |
| Live schema/user delta since Stage 4.3 | `pub_tables = 25`, `users = 4` (staging test accounts), `mods = 0` (`moderator`/`admin` = `0`); zero schema/migration drift | **PASS** |

---

## 2. Migration Package & Checksum Verification (Phase B)

All six pending files match Stage 4.3 byte-for-byte with unique timestamps, strict chronological order, and zero explicit conflicting transaction statements (`explicit_tx_count = 0` across all 6 files):

| Order | Migration Filename | Byte Size | Recomputed SHA-256 Checksum | Matches Stage 4.3 |
| :---: | :--- | :---: | :--- | :---: |
| 1 | `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` | `35,737` | `64117266B4B08939477A2E471AA3D172F3B2AFFEE1FD426990BF439AB86FD7DD` | Exact Match |
| 2 | `20261211130000_stage_4_45_m2_moderator_rpcs.sql` | `24,770` | `667E1F3F7DE952F09B442E896D51124140D83BB81CB36551E47569ABF6AA2CDB` | Exact Match |
| 3 | `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` | `31,344` | `F09844B4133B3DF1521BFD73CDC3EBAD006F9AA3E4131270B4E291879C63D537` | Exact Match |
| 4 | `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql` | `33,421` | `C922B69DFF98DBD7C5EEADAA555CD2A182937E942F20EF0CFDB47FF677A6CFB0` | Exact Match |
| 5 | `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql` | `13,488` | `AF91A6B2703296BE299C20A7FFA1AC93871F71AFC4D45D1C531BFBC738DF842A` | Exact Match |
| 6 | `20261218000000_stage_4_2_f_cld_03_option_a.sql` | `4,205` | `FE51B036DF2ABE482282A9BA9030D72A5187842777923223F4A20479FABACD14` | Exact Match |

---

## 3. Backup Readiness & Archive Verification Evidence (Phase C)

### Existing Backup Inventory (`C:\LocalExchangeBackups\`)
- Latest prior Cloud backup verified intact and untouched:
  - **Path:** `C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_44_20261211_072755.dump`
  - **Timestamp:** `2026-12-11 07:29:00 UTC` (`Format: CUSTOM`, PG `17.12` dumped by `pg_dump 17.12`, gzip-compressed)
  - **Size & SHA-256:** `764,577` bytes (`FE1F3AC7A84053E8DB184B21CC89AF165D21EE21F19CBF178F985F04B316032F`)
  - **PG 17 Archive Verification:** `docker run ... --entrypoint pg_restore public.ecr.aws/supabase/postgres:17.12.0.002 --list ...` returned **`PG_RESTORE_LIST_EXIT=0`** (`735` TOC lines, `726` TOC entries).
- **Available Disk Space:** `12.53 GB` free on `C:` (outside the Git repository).

### Blocker Preventing Automatic Fresh Backup During Stage 4.4
- **Credential Availability:** `HAS_SUPABASE_DB_PASSWORD=False` (no Cloud Postgres password stored in environment variables or workspace files). Non-interactive probe `supabase db dump --remote < NUL` stalled at interactive password prompt (`task-3732` cleanly cancelled; zero files created). While `supabase db query --linked --read-only` uses cached Management API auth for read-only inspection, full custom-format `pg_dump -Fc` requires the runtime Postgres database password.
- **Why Existing Backup Alone Is Insufficient as Pre-Deployment Snapshot:** `localexchange_cloud_pre_stage4_44_20261211_072755.dump` was captured **before** Stage 4.44 deployed migrations `21–24` (`20261209154000`–`20261210160000`) and before the latest staging test user registrations (`users=4`). A **fresh timestamped backup** (without overwriting older dumps) MUST be created immediately before running `supabase db push`.

### Restoration Requirements & Limitations
- Custom-format `pg_dump -Fc` captures schema + table data across `public`, `auth`, `storage`, `cron`, `supabase_migrations`, etc.
- Managed Supabase Cloud superuser-owned schemas/extensions (`extensions`, `pg_cron`, internal auth triggers/roles) cannot simply be `--clean --if-exists` overwritten with a generic client restore if managed role ownership objects conflict; selective table/schema recovery, or Supabase Dashboard PITR / Managed Backups restore via Supabase Support / Dashboard, is cleaner for catastrophic Cloud-wide rollback.

---

## 4. Deployment Sequence & Dependency Analysis (Phase D)

### Exact Execution Order (All 6 Migrations in One Controlled Maintenance Window)
1. `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` (**M1**)
2. `20261211130000_stage_4_45_m2_moderator_rpcs.sql` (**M2**)
3. `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` (**M6-A**)
4. `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql` (**M6-B**)
5. `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql` (**M6-C**)
6. `20261218000000_stage_4_2_f_cld_03_option_a.sql` (**F-CLD-03 Option A**)

### Why M1 and M6-A Must Never Be Separated & All 6 Should Ship Together
- **M1 alone leaves an incomplete RLS & resolution closure:** M1 hardens `_current_jwt_aal()`, `is_moderator_or_admin()`, `audit_logs` immutability, `disputes.assigned_moderator_id` / `claimed_at`, `claim_exchange_dispute`, and 3 policies (`messages`, `location_proposals`, `platform_users`), while **13 remaining tables** keep pre-existing blanket `OR is_moderator_or_admin()` SELECT policies and `resolve_exchange_dispute` still needs M6-A's non-enumerating claim-ownership rewrite.
- **Sequential Dependencies:**
  - **M2** depends on M1's `disputes.assigned_moderator_id`, `disputes.claimed_at`, and `_current_jwt_aal()`.
  - **M6-A** depends on M1's `assigned_moderator_id`, `is_assigned_dispute_moderator_for_conversation`, `is_moderator_or_admin`, and `is_admin_user`.
  - **M6-B** depends on M1/M6-A's `disputes.assigned_moderator_id`, `_current_jwt_aal()`, `is_admin_user()`, and Stage 4.42 SHA-256 idempotency helpers.
  - **M6-C** depends on M2's `get_moderator_dispute_detail` and `idx_messages_conv_created_asc`.
  - **F-CLD-03 Option A** updates `messages_insert_active_non_blocked` cleanly in the same security window so the Cloud database moves straight from baseline `24` to full Stage 4.3 parity (`30`).

### Exact Objects Changed / Created Across the 6 Pending Migrations
- **M1 (`20261211120000`):** Alters `public.disputes` (`assigned_moderator_id`, `claimed_at`, `idx_disputes_status_assigned_created`), `REVOKE MAINTAIN` + triggers `trg_audit_logs_immutable_row` & `trg_audit_logs_immutable_truncate` on `audit_logs`; creates/updates `_current_jwt_aal()`, `is_moderator_or_admin()`, `is_admin_user()`, `prevent_audit_log_mutation()`, `claim_exchange_dispute()`, `is_assigned_dispute_moderator_for_conversation()`, `is_assigned_dispute_moderator_for_session()`, `resolve_exchange_dispute()`; updates policies `audit_logs_select_mod_or_admin`, `messages_select_participant`, `location_proposals_select_participants_or_mod`, replaces `platform_users_select_own_or_mod` with `platform_users_select_own`.
- **M2 (`20261211130000`):** Creates indexes `idx_disputes_queue_order`, `idx_disputes_assigned_created`, `idx_match_events_alloc_created_id`, `idx_messages_conv_created_asc`; creates `get_my_moderation_capabilities()`, `get_moderator_dispute_queue()`, `get_moderator_dispute_detail()`.
- **M6-A (`20261216150000`):** Creates `is_assigned_dispute_moderator_for_allocation()`, `is_assigned_dispute_moderator_for_match_request()`, `is_assigned_dispute_moderator_for_user_profile()`; tightens 13 policies (`disputes_select_participants_or_mod`, `audit_logs_select_mod_or_admin`, `liquidity_intents_select_owner`, `intent_status_history_select_owner`, `user_profiles_select_own_or_assigned_mod`, `match_requests_select_participants`, `match_allocations_select_participants_or_mod`, `match_events_select_participants_or_mod`, `exchange_sessions_select_participants_or_mod`, `conversations_select_participant_or_reported_mod`, `reputation_events_select_own_or_mod`, `user_reports_select_reporter_or_mod`, `appeals_select_appellant_or_mod`); updates `resolve_exchange_dispute()`.
- **M6-B (`20261216160000`):** Creates table `public.dispute_assignment_history` (RLS enabled, `REVOKE MAINTAIN`, `idx_dispute_assignment_history_dispute_created`, `idx_dispute_assignment_history_admin_created`), triggers `trg_dispute_assignment_history_immutable_row` & `trg_dispute_assignment_history_immutable_truncate`, function `prevent_dispute_assignment_history_mutation()`, `is_admin_non_self_for_dispute()`, policy `dispute_assignment_history_select_admin`, and admin RPCs `admin_list_stale_exchange_disputes()`, `admin_reassign_exchange_dispute()`, `admin_recover_stale_exchange_dispute()`.
- **M6-C (`20261216170000`):** Updates `get_moderator_dispute_detail()` with truncation metadata (`returned_message_count`, `messages_truncated`, `messages_limit`).
- **F-CLD-03 Option A (`20261218000000`):** Creates schema `private`, creates `private.is_blocked_pair()`, revokes `PUBLIC`/`anon`/`authenticated` on `public.is_blocked_pair()`, adds `public.is_conversation_pair_unblocked()`, and updates `messages_insert_active_non_blocked` policy on `public.messages`.

### Operational Impact & Measurable Duration Notes
- Live Cloud DDL execution timing is **not measurable pre-push without running DDL on Cloud**; however, `public.disputes = 0` rows / `public.messages = 0` rows / `public.audit_logs` small staging dataset (prior staging baseline `users = 4`, `mods = 0`) means `ALTER TABLE`, index creations, and policy replacements hold minimal table data.
- For reference only (not a Cloud SLA): applying all 6 migrations on an idle isolated PG 17.12 container took under a few seconds, and earlier Stage 4.44 Cloud push of 4 migrations took `18s`.
- **Operational Precaution:** Keep `mods = 0` throughout the migration window so no concurrent moderator/admin session calls intermediate RPC signatures mid-push.

---

## 5. Recovery Plan (Phase E)

| Scenario | Mechanism & Behavior | Safe Handling Rule |
| :--- | :--- | :--- |
| **1. Failure inside a single migration before commit** | Each of the 6 pending SQL files has `explicit_tx_count = 0`, so PostgreSQL / `supabase db push` executes each migration inside a single transaction. Any SQL error inside migration *N* rolls back all DDL in migration *N* automatically; `supabase_migrations.schema_migrations` is NOT updated for *N*. | Inspect the exact failing line, resolve in a forward corrective fix or investigate environmental mismatch, and avoid manually stripping half-completed controls. |
| **2. Partial sequence applied (e.g., M1–M2 committed, M6-A fails)** | Migrations 1..*(N-1)* remain recorded and committed on Cloud. Note that M1 (`20261211120000`) is **not idempotent on raw re-run** (due to `platform_users_select_own` already existing once M1 commits), whereas `supabase db push` skips already-recorded versions in `schema_migrations`. | **Never bypass security** by dropping `audit_logs` immutability triggers, re-widening `is_moderator_or_admin()`, or dropping `dispute_assignment_history`. Keep `mods = 0` and immediately resolve *N*..6 forward-only or restore via fresh pre-deployment snapshot. |
| **3. Forward-only corrective migration (Preferred minor patch)** | If a subtle bug surfaces post-push without data corruption, author a targeted forward migration (`YYYYMMDDHHMMSS_fix_*.sql`), verify on isolated PG 17.12, and push cleanly. | Preserves `audit_logs`, `dispute_assignment_history`, and `supabase_migrations.schema_migrations` monotonicity. |
| **4. Catastrophic / Full database restore from backup** | Requires **Dashboard/CLI database admin password** (for selective table restore via PG 17 `pg_restore`) OR **Supabase Dashboard / Supabase Support PITR restore** (recommended for managed auth/extensions/cron/role consistency across full Cloud project state). | **Do NOT run destructive raw `pg_restore --clean` against live Cloud system schemas**; test restores in a scratch database/project or use Supabase managed backup/PITR during a traffic pause. |

---

## 6. Post-Deployment Acceptance Plan (Phase F)

### Part 1 — Automated Read-Only Cloud SQL & Anon HTTP Verification (Safe Immediately Post-Push)
1. **Migration History:** Confirm `supabase_migrations.schema_migrations` contains exact `30` versions (`202611270001` through `20261218000000`), `0` missing, `0` unexpected.
2. **Table & RLS Parity:** Confirm `25/25` core Stage 2 tables exist + `public.dispute_assignment_history` (`26` total `public` tables) AND **`26/26` have `relrowsecurity = true`**.
3. **PG 17 `MAINTAIN` & Grant Parity:** Confirm `0` `MAINTAIN` privileges for `PUBLIC`, `anon`, and `authenticated` across all `26` tables; verify `private` schema grants (`{postgres,service_role}` only) and `public.is_blocked_pair(uuid,uuid)` revoked from `PUBLIC`, `anon`, and `authenticated`.
4. **Immutability Triggers:** Confirm `trg_audit_logs_immutable_row`, `trg_audit_logs_immutable_truncate`, `trg_dispute_assignment_history_immutable_row`, and `trg_dispute_assignment_history_immutable_truncate` exist on Cloud.
5. **Anon HTTP Boundary:** Confirm live Cloud PostgREST `/rest/v1/rpc/is_blocked_pair`, `/rest/v1/rpc/is_conversation_pair_unblocked`, `/rest/v1/dispute_assignment_history`, and `/rest/v1/rpc/get_moderator_dispute_queue` reject unauthenticated anon calls (`401`/`403`/`404`).

### Part 2 — Live Runtime Acceptance Tests Requiring Dedicated Sessions (Not Executed Automatically)
- **Test Group A (Requires Two Independent Participant Authenticated Sessions):**
  - End-to-end participant matching & exchange coordination (`discover_compatible_intents`, `create_match_request`, `respond_to_match_request`, `propose_meeting_point`, `respond_to_meeting_proposal`, active `messages` INSERT, `confirm_exchange_completion`), cross-account RLS isolation, and `F-CLD-03` bilateral block/unblock verification.
- **Test Group B (Requires Authorized Moderator Account + Enrolled Verified TOTP MFA Factor):**
  - Separate from Participant Accounts A & B; promoted auditedly only when authorized per `docs/stage4/moderator_provisioning_and_revocation_runbook.md`.
  - Verify `AAL1` login denies moderator RPCs (`42501 MFA_REQUIRED`), TOTP `AAL2` unlocks `get_my_moderation_capabilities`, assignment-scoped `get_moderator_dispute_queue` & `get_moderator_dispute_detail`, `claim_exchange_dispute`, unclaimed resolution rejection, self-moderation block, `audit_logs` & `dispute_assignment_history` immutability, and logout downgrade back to `AAL1`.

---

## 7. Exact Commands for Eventual Approved Execution Window

Run strictly by operator after explicit deployment approval (supplying runtime DB password securely when prompted—never storing secrets on disk or in command history):

```powershell
# Step 1: Verify workspace config & migration list before touching Cloud
cd C:\Projects\LocalExchange
(Get-FileHash "supabase\config.toml" -Algorithm SHA256).Hash
npx --offline supabase --workdir "C:\Projects\LocalExchange" migration list --linked

# Step 2: Create & validate fresh pre-deployment Cloud PG 17 custom-format backup (new unique timestamp)
$ts = (Get-Date).ToUniversalTime().ToString("yyyyMMdd_HHmmss")
$dumpFile = "localexchange_cloud_pre_stage4_5_${ts}.dump"
$secPwd = Read-Host "Enter Cloud Postgres password (masked)" -AsSecureString
$bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($secPwd)
$plainPwd = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
[System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)

docker run --rm -e "PGPASSWORD=$plainPwd" -v "C:\LocalExchangeBackups:/backups" `
  --entrypoint pg_dump public.ecr.aws/supabase/postgres:17.12.0.002 `
  -h aws-1-ap-south-1.pooler.supabase.com -p 5432 -U postgres.odfnltinkpjwsafvjbon -d postgres `
  -Fc -f "/backups/$dumpFile"
$plainPwd = $null

docker run --rm -v "C:\LocalExchangeBackups:/backups:ro" --entrypoint pg_restore `
  public.ecr.aws/supabase/postgres:17.12.0.002 --list "/backups/$dumpFile" > $null
Write-Output "BACKUP_LIST_EXIT=$LASTEXITCODE FILE=C:\LocalExchangeBackups\$dumpFile"

# Step 3: Dry-run migration push
npx --offline supabase --workdir "C:\Projects\LocalExchange" db push --remote --skip-vault --dry-run

# Step 4: Execute approved Cloud deployment (ONLY after explicit user authorization & Step 2 backup PASS)
npx --offline supabase --workdir "C:\Projects\LocalExchange" db push --remote --skip-vault --yes

# Step 5: Read-only post-deployment Cloud verification
npx --offline supabase --workdir "C:\Projects\LocalExchange" migration list --remote
```

---

## 8. Explicit List of Actions Requiring User Authorization

1. Supplying the Cloud Postgres password interactively to execute a **fresh post-Stage-4.44 `pg_dump -Fc` backup**.
2. Executing **`supabase db push --remote --skip-vault --yes`** to deploy the 6 pending migrations to `odfnltinkpjwsafvjbon`.
3. Provisioning any dedicated Cloud moderator/admin test user and enrolling TOTP MFA (optional, per runbook).
4. Enabling Cloud Auth leaked-password protection (`F-CLD-04`, Auth Dashboard setting).
5. Any Git `commit` or `push` of Stage 4 changes.

---

**Next Step:** Stopped strictly in read-only mode. Awaiting explicit user authorization to proceed with fresh pre-deployment Cloud backup creation and controlled deployment of the 6 verified migrations.
