# LocalExchange — CLS-04 Phase 2: Production Cloud Deployment Runbook (`#31`–`#43`)

**Target Project:** Supabase Cloud `odfnltinkpjwsafvjbon` (`https://odfnltinkpjwsafvjbon.supabase.co`, PostgreSQL `17.12`)  
**Repository Baseline:** `main` @ `e4427f2e623907dcfd273b2d90879f8139680d5c`  
**Pending Database Scope:** `13` migrations (`#31` `20261220150000` through `#43` `20261226180000`)  
**Edge Functions Scope:** `3` functions (`expire-stale-allocations`, `request-account-deletion`, `reconcile-account-deletions`)

> [!IMPORTANT]
> **Documentation Only:** Zero commands in this runbook have been executed against `odfnltinkpjwsafvjbon`. Proceed to Phase 3 ONLY after explicit owner authorization and clean GitHub Actions Deno unit-test verification (`NBW-02`).

---

## 1. Maintenance Window & Pre-Flight Gates

- **Window:** ~10 minutes during low traffic; ensure all moderator/admin report & dispute triage sessions are idle (`active admin/moderator triage paused`) because migrations `#37` and `#40` acquire brief `ACCESS EXCLUSIVE` locks on `platform_users`, `user_reports`, and `notification_events`.
- **Reversibility Classification:**
  - *Reversible operational steps:* GitHub Actions workflow pause/secret rotation, Edge Function code redeployment, Cron job unscheduling, Auth MFA/SMS Dashboard settings.
  - *Irreversible / forward-only database steps:* Applying `#31`–`#43` via `supabase db push` (do **not** craft ad-hoc `DROP`/down SQL scripts; recovery uses either forward-fix migrations or full PostgreSQL backup/PITR restore).

---

## 2. Step-by-Step Deployment Sequence

### Step 1 — Pre-Deployment Cloud Backup *(Mandatory)*
1. Using the production Cloud PostgreSQL connection string in a secure shell session (never write credentials to disk or commit logs), capture a fresh custom-format dump outside the workspace (`C:\LocalExchangeBackups\`):
   - Filename: `localexchange_cloud_pre_cls04_<YYYYMMDD_HHMMSS>.dump`
   - Flags: `pg_dump -Fc --no-owner --no-privileges` (or full cluster dump alongside Dashboard Managed Backup / PITR checkpoint confirmation).
2. Verify Supabase Dashboard PITR / Managed Backup status is healthy prior to opening the push window.

### Step 2 — Backup Integrity & Restore Verification
1. Verify archive readability: `pg_restore --list <dump_file>` exits `0` with non-zero TOC entries.
2. Perform a test restore against a **disposable isolated PostgreSQL 17.12 container** (never against staging/Cloud).
   - Per Stage 4.7 restoration procedure ([stage4_8_controlled_cloud_deployment_plan.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_8_controlled_cloud_deployment_plan.md)), pre-create `CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN;` if restoring a full raw dump to avoid `realtime.*` role warnings.
3. Confirm row counts of critical tables (`platform_users`, `disputes`, `user_reports`, `conversations`, `messages`) match pre-backup Cloud counts before proceeding.

### Step 3 — Cloud Migration History Recheck *(Read-Only)*
1. Confirm Git HEAD and clean migration checksums match [stage4_cls04_phase1_migration_test_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase1_migration_test_matrix.json).
2. Run:
   - `npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes migration list --linked`
3. **Stop Gate:** Abort immediately if applied remote count is not `30` (`202611270001`–`20261218000000`), if remote drift (`remote-only`) exists, or if pending local count is not `13` (`#31`–`#43`).

### Step 4 — Lock-Sensitive Pre-Check & Dry-Run (`#31`–`#43`)
1. Run read-only query confirming no long-running idle-in-transaction or heavy write queries hold locks on `platform_users`, `auth.users`, `user_reports`, `messages`, or `notification_events`.
2. Execute dry-run:
   - `npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes db push --linked --dry-run`
3. Confirm the exact `13`-file chronological sequence:
   1. `20261220150000_day3_conversations_and_chat_rpcs.sql` (`#31`)
   2. `20261221120000_day3_messages_security_remediation.sql` (`#32` — keep paired immediately with `#31`)
   3. `20261222120000_day6_7_trust_block_report_foundation.sql` (`#33`)
   4. `20261222180000_day6_7_sec_db_01_trust_permission_hardening.sql` (`#34`)
   5. `20261222200000_day6_7_sec_db_02_enumeration_remediation.sql` (`#35`)
   6. `20261224120000_phase4_1_moderator_onboarding_hardening.sql` (`#36`)
   7. `20261224140000_phase4_2_account_deletion_anonymization.sql` (`#37` — *lock-sensitive FK & `DROP NOT NULL`*)
   8. `20261224180000_phase4_2_security_remediation.sql` (`#38`)
   9. `20261225120000_phase4_2_def03_def04_remediation.sql` (`#39`)
   10. `20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` (`#40` — *lock-sensitive backfill, check constraint, non-concurrent indexes*)
   11. `20261226140000_phase4_3_migration40_security_remediation.sql` (`#41`)
   12. `20261226160000_phase4_3_r02_messages_allocation_alignment.sql` (`#42`)
   13. `20261226180000_phase4_3_cls02_utc_serialization.sql` (`#43`)

### Step 5 — Execute Database Migration Push (One Uninterrupted Window)
- Run:
  - `npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes db push --linked`
- Monitor for lock waits (`pg_locks WHERE NOT granted`) from a second read-only session if duration exceeds 10s.
- **Stop Rule:** `#31` and `#32` MUST complete together; `#37`–`#39` MUST complete together; `#40`–`#43` MUST complete together. Never stop midway cleanly without immediate remediation or restore.

### Step 6 — Post-Migration Schema & Security Verification *(Read-Only SQL)*
Run read-only catalog checks against `odfnltinkpjwsafvjbon`:
1. `migration list --linked` shows `43` applied / `0` pending / `0` drift.
2. `0` unpinned `SECURITY DEFINER` functions in `public, private`.
3. `0` `public` tables lacking RLS (excl. `spatial_ref_sys`).
4. `public.messages` has `false,false,false` for `authenticated` (`SELECT, INSERT, UPDATE`), `false` for `anon`, and is **absent** from `pg_publication_tables WHERE pubname = 'supabase_realtime'` (only `public.conversations` present).
5. `5/5` CLS-02 Part 2 RPCs contain `TimeZone=UTC` and `search_path=pg_catalog, private, public, extensions` in `pg_proc.proconfig`.
6. `authenticated` `USAGE` on `private` schema = `false`; `disputes` moderator policy intact.

### Step 7 — Run Deno Unit Gate (`NBW-02`) & Deploy Edge Functions
1. Execute `deno test supabase/functions/request-account-deletion/handler_test.ts supabase/functions/reconcile-account-deletions/handler_test.ts` cleanly in CI (`8/8 PASS`).
2. Deploy Edge Functions in order (`--project-ref odfnltinkpjwsafvjbon`):
   1. `supabase functions deploy expire-stale-allocations --project-ref odfnltinkpjwsafvjbon`
   2. `supabase functions deploy request-account-deletion --project-ref odfnltinkpjwsafvjbon`
   3. `supabase functions deploy reconcile-account-deletions --project-ref odfnltinkpjwsafvjbon`
3. Confirm runtime Edge Function secrets (`SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`) are populated automatically or verified via `supabase secrets list --project-ref odfnltinkpjwsafvjbon` without printing secret values.
4. Confirm `supabase functions list --project-ref odfnltinkpjwsafvjbon` reports all `3` functions active.

### Step 8 — Cron, Vault & GitHub Actions Configuration
1. **GitHub Actions Repository Secrets** (for [reconcile_account_deletions.yml](file:///C:/Projects/LocalExchange/.github/workflows/reconcile_account_deletions.yml)):
   - Set `SUPABASE_URL` = `https://odfnltinkpjwsafvjbon.supabase.co`
   - Set `SUPABASE_SERVICE_ROLE_KEY` = Cloud `service_role` key (encrypted repository secret; never echo/log)
   - Trigger one manual `workflow_dispatch` test run and verify HTTP `200` with `ok: true` and aggregate JSON counters.
2. **Database `pg_cron` Jobs & Optional Vault Bridge:**
   - Verify existing `pg_cron` job `lex_expire_stale_lifecycle_records` (`* * * * *`) is active.
   - *(Optional secondary trigger)* If electing to invoke `invoke_account_deletion_reconcile_edge_worker()` via `pg_cron` in addition to GitHub Actions, ensure `pg_net` and `supabase_vault` extensions are enabled and populate Vault secrets `local_exchange_supabase_url` and `local_exchange_service_role_key`.

### Step 9 — GoTrue MFA & Auth Dashboard Verification
Confirm in Supabase Cloud Dashboard (`odfnltinkpjwsafvjbon` -> Authentication):
1. TOTP MFA **Enroll** and **Verify** are enabled (`AAL2` required for staff roles).
2. Phone OTP authentication provider / Send SMS Hook / TRAI DLT configuration remains operational for ordinary participants.
3. Staff accounts intended for moderator/admin elevation hold provider-verified institutional emails (`email_confirmed_at IS NOT NULL`) per [moderator_provisioning_and_revocation_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/moderator_provisioning_and_revocation_runbook.md).

### Step 10 — Post-Deployment Live Smoke Tests
1. **Unauthenticated & Ordinary User Probes:**
   - `/rest/v1/messages` denies `anon` and `authenticated` (`0` rows / `401`/`403`).
   - Ordinary user calls to `get_admin_user_reports_queue` and `get_moderator_dispute_queue` reject (`403`).
   - `reconcile-account-deletions` and `expire-stale-allocations` reject missing/user JWT (`401`).
   - `request-account-deletion` rejects unauthenticated calls (`401`) and requires `REAUTHENTICATION_REQUIRED` (`403`) on stale login JWTs.
2. **Controlled AAL2 Staff Smoke Test (When Staff Accounts Provisioned):**
   - Verify `AAL1` denial (`403 MFA_REQUIRED`), `AAL2` moderator access to `get_moderator_dispute_queue` (`200`), `AAL2` moderator denial on `get_admin_user_reports_queue` (`403`), and `AAL2` admin access to `get_admin_user_reports_queue` (`200`).

---

## 3. Rollback & Incident Response Strategy

1. **No Ad-Hoc Down Migrations:** Never manually run destructive `DROP TABLE` / `DROP FUNCTION` scripts on Cloud. Reversing `#32`, `#36`, or `#41` re-exposes direct `messages` writes, self-elevation, or `audit_logs` cross-role visibility.
2. **If `supabase db push` Aborts Mid-Sequence at Migration *N*:**
   - Each file executes transactionally (`#01`–`#N-1` committed; `#N` rolled back cleanly).
   - Keep staff provisioning paused (`mods/admins` locked) and inspect the exact Postgres `SQLSTATE`.
   - **Security-Critical Pairs:** Never leave `#31` applied without `#32` (`messages` remediation) or `#40` applied without `#41`–`#43` (`audit_logs` RLS, `R-02`, UTC pinning). Push forward immediately with a verified forward-fix migration, OR execute a clean PITR / Step 1 backup restore under owner authorization.
3. **If Edge Function Regression Surfaces Post-Deploy:**
   - **Reversible:** Disable [reconcile_account_deletions.yml](file:///C:/Projects/LocalExchange/.github/workflows/reconcile_account_deletions.yml) workflow dispatch/schedule immediately or pause deletion UI feature flag while DB tables remain safe (`pending_retention` / `anonymized_pending_auth` states preserve data cleanly until worker resumes).
4. **Incident Restore:** Use Supabase Dashboard PITR to the pre-Step-5 timestamp (retaining Auth + Storage + DB consistency) or selective recovery from the verified Step 1 `pg_dump` artifact.
