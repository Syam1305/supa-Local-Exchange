# LocalExchange — CLS-04 Phase 4B/4C: Production Release Authorization Checklist

**Project:** LocalExchange  
**Workspace:** `C:\Projects\LocalExchange` (`main` @ `e4427f2e623907dcfd273b2d90879f8139680d5c`)  
**Supabase Cloud Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project`, PostgreSQL `17.12`, CLI `v3.6.0`)  
**Phase 4B Baseline Verdict:** Remediated in CLS-04 Phase 4C — see [stage4_cls04_phase4c_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4c_remediation_report.md).

---

## 1. Step 5 — Backup Verification & Reversibility Matrix

Pre-deployment Cloud backup verified intact at `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350`:
- `roles.sql` (`297` bytes, SHA-256 `25873CEC56A2CC6514E204F420231777F85C03DA818CAA7090CDCDFA89776ECD`)
- `schema.sql` (`379,007` bytes, SHA-256 `09BC94A060F16324AEDF4A3DA4C4B1A299A43B242F1C2DC3D2D73C83CB1EB6E3`)
- `data.sql` (`43,727` bytes, SHA-256 `261DD1F648E1DD4EDC6295E80D375AFC8907060353EB4904527F2D14C7C1A4A7`)
- `platform_excluded_metadata.json` (`8,940` bytes, SHA-256 `9AF2E2724048E85CF159C1D108A5DFE436C6F9094B37BB187775D807446E47D0`)

| Migration Range | Category | Safe Forward Rollback / Mitigation Strategy | Data-Loss Risk on Rollback |
|---|---|---|---|
| `#31`–`#32` (`20261220150000`, `20261221120000`) | Conversations, chat RPCs & message security remediation | **Security pair — forward-fix only unless restoring pre-CLS-04 backup.** Do NOT use destructive `DROP` scripts in production as routine rollback. | Drops chat data if tables removed. |
| `#33`–`#35` (`20261222120000`–`20261222200000`) | Trust, blocks, user reports foundation & permission/enumeration hardening | **Forward-only remediation SQL preferred.** Revokes raw `submit_user_report` in `#34`. | Drops new block/report rows if reverted. |
| `#36` (`20261224120000`) | Moderator onboarding hardening (`grant_moderator_role`, email binding) | Forward-only `CREATE OR REPLACE FUNCTION`; preserves existing `platform_users` roles (`4` rows). | None on RPC replacement. |
| `#37`–`#39` (`20261224140000`–`20261225120000`) | Account deletion, anonymization, reauth OTP & DEF-03/DEF-04 remediation | **Atomic unit (`#37`–`#39`).** Forward-only remediation SQL only; do not drop `account_deletion_requests` once live requests exist. | High after deletion traffic; zero pre-Flutter. |
| `#40`, `#42`–`#44` (`20261226120000`, `20261226140000`–`20261226180000`) | CLS-02 Part 2 admin user-report triage RPCs, audit RLS fix (`#42`), R-02 alignment (`#43`), UTC pinning (`#44`) | **Atomic unit (`#40` + `#42`–`#44`).** Forward-only `CREATE OR REPLACE FUNCTION` / policy replacement; preserves `public.disputes`. | None on RPC/policy replacement. |
| `#41` (`20261226132352`) | Corrective `public.provision_user()` strict `phone_confirmed_at` hardening | Single `CREATE OR REPLACE FUNCTION public.provision_user()`; preserves all `4` existing `'phone_verified'` profiles (`0` downgrades) and blocks unconfirmed Cloud users from self-marking `'phone_verified'`. | None. |

---

## 2. Step 6 — Exact Authorized Cloud Execution Sequence

**Do NOT execute these commands without explicit owner deployment authorization.**

### Phase A — Pre-Push Preflight & Dry Run (Read-Only Stop Gates)
1. Confirm Git & workspace integrity:
   ```powershell
   git -C "C:\Projects\LocalExchange" status --short
   ```
   *(Verify `20261226132352_phase4_4_provision_user_phone_verification_hardening.sql` is present in `supabase/migrations/` and all `44` migration hashes match `stage4_cls04_phase4b_migration_execution_manifest.json`.)*
2. Verify remote migration state (`30` applied, `14` pending `#31`–`#44`):
   ```powershell
   npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes migration list --remote
   ```
   **Stop Gate:** Abort immediately if applied remote count != `30`, remote drift (`remote-only`) exists, or pending list != exact `14` versions (`20261220150000` – `20261226180000`).
3. Run remote CLI dry run:
   ```powershell
   npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes db push --remote --skip-vault --dry-run
   ```
   **Stop Gate:** Abort immediately if `--dry-run` shows unexpected versions or errors.

### Phase B — Authorized SQL Migration Push & Read-Only Validation
4. Apply the `14` pending SQL migrations (`#31`–`#44`) in one uninterrupted window:
   ```powershell
   npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes db push --remote --skip-vault --yes
   ```
   **Stop Gate:** If any migration fails midway, **stop immediately** (do not proceed to Edge Function deployment), capture the exact CLI error and `supabase_migrations.schema_migrations` state, and follow **Section 3 (Migration Pairing Rules) & Section 4 (Recovery Procedure)** below.
5. Run read-only post-deployment validation SQL:
   ```powershell
   npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes db query --remote --read-only -f "C:\Projects\LocalExchange\docs\stage4\stage4_cls04_phase4b_post_deployment_validation.sql"
   ```
   **Verify:** Exit code `0`; `44` applied migrations (`max = 20261226180000`); `29/29` RLS tables; `0` unpinned / `PUBLIC` / `anon` `SECURITY DEFINER` in `public, private`; `0` `private.*` `SECURITY DEFINER` callable by `authenticated`; `messages` & `user_reports` client writes denied; `submit_user_report` raw `authenticated EXECUTE = false`; `provision_user()` strict `AND` check; `6|4|4|4` preserved user/verification rows; `supabase_realtime = {public.conversations}`; `5/5` CLS-02 `TimeZone=UTC`; `2` active `cron.job` rows; `14/14` `matches_expected_contract = true` in Query #11.

### Phase C — Downstream Edge Functions & Scheduler Rollout (Required Before Flutter Rollout)
6. Ensure CI `deno test` (`NBW-02`, `8/8`) passes for `request-account-deletion/handler_test.ts` and `reconcile-account-deletions/handler_test.ts`.
7. Deploy the three undeployed Edge Functions (after verifying `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY` secrets on `odfnltinkpjwsafvjbon`):
   ```powershell
   npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes functions deploy expire-stale-allocations --use-api
   npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes functions deploy request-account-deletion --use-api
   npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes functions deploy reconcile-account-deletions --use-api
   ```
8. Configure GitHub Actions repository secrets (`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`) for `.github/workflows/reconcile_account_deletions.yml` and validate a single `workflow_dispatch` invocation returns HTTP `200` (`ok: true`). Only schedule the optional in-DB `invoke_account_deletion_reconcile_edge_worker()` `pg_cron` trigger after Edge Functions, `pg_net`, `supabase_vault`, and Vault secrets are verified.

---

## 3. Mandatory Migration Pairing Rules (Incomplete State Stop & Recovery Decisions)

Because `supabase db push` executes each `.sql` migration file in its own transaction, a failure at position *N* commits `#01`–`#(N-1)` while rolling back `#N`. **Never leave production Cloud in any of these partial states:**

| Forbidden Partial State | Why It Is Unsafe | Immediate Stop & Recovery Decision |
|---|---|---|
| **`#31` (`20261220150000`) applied WITHOUT `#32` (`20261221120000`)** | Leaves `public.messages` exposed via direct client `INSERT`/`UPDATE` privileges, `supabase_realtime` publication (`messages`), and message body previews in notifications. | **Keep chat disabled in mobile clients. Do NOT deploy Edge Functions or Flutter updates.** Inspect Postgres `SQLSTATE` for `#32` failure, prepare and verify a minimal forward-fix migration against the Phase 3B snapshot in isolated PG 17.12, and push `#32` (or forward-fix) under owner approval; if unrecoverable forward, execute **Section 4 Owner-Approved Backup Restore**. |
| **Partial `#37`–`#39` (`20261224140000`, `20261224180000`, `20261225120000`)** | `#37` without `#38`/`#39` lacks hardened deletion reauth challenge checks (DEF-01), pending-auth reconciliation listing, distributed worker leases (DEF-03), and unified advisory/row lock ordering on cancellation (DEF-04). | **Keep `request-account-deletion` and `reconcile-account-deletions` Edge Functions undeployed.** Users cannot invoke deletion Edge endpoints until `#37`–`#39` all succeed. Remediate the blocking `#38`/`#39` error via forward-fix tested in isolated PG 17.12 and complete `#37`–`#39` before any Edge Function deployment. |
| **`#40` (`20261226120000`) applied WITHOUT `#42`–`#44` (`20261226140000`, `20261226160000`, `20261226180000`)** | `#40` alone leaves `audit_logs` moderator visibility over-broad on `target_table = 'user_reports'` (`F-01`, fixed in `#42`), un-hardened notification exception propagation (`F-02`, fixed in `#42`), `get_admin_user_report_messages` allocation alignment (`R-02`, fixed in `#43`), and non-UTC timestamp serialization (fixed in `#44`). *(Note: `#41` chronologically is `20261226132352` `provision_user()` hardening, which sits safely between `#40` and `#42`.)* | **Pause all admin/moderator report triage and keep staff tokens out of CLS-02 UI.** Remediate and push `#42`–`#44` together (after isolated PG 17.12 verification) before enabling moderator/admin access; if `#42`–`#44` cannot move forward safely, execute **Section 4 Owner-Approved Backup Restore**. |

---

## 4. Production Recovery Procedure (Reference: Phase 3B Recovery Runbook)

**Authoritative Reference:** [stage4_cls04_phase3b_recovery_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase3b_recovery_runbook.md)  
**Verified Pre-Deployment Backup Package:** `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350`

- `roles.sql` (`297` bytes, SHA-256 `25873CEC56A2CC6514E204F420231777F85C03DA818CAA7090CDCDFA89776ECD`)
- `schema.sql` (`379,007` bytes, SHA-256 `09BC94A060F16324AEDF4A3DA4C4B1A299A43B242F1C2DC3D2D73C83CB1EB6E3`)
- `data.sql` (`43,727` bytes, SHA-256 `261DD1F648E1DD4EDC6295E80D375AFC8907060353EB4904527F2D14C7C1A4A7`)
- `platform_excluded_metadata.json` (`8,940` bytes, SHA-256 `9AF2E2724048E85CF159C1D108A5DFE436C6F9094B37BB187775D807446E47D0`)

### Critical Platform Reality
- **PITR is DISABLED on Cloud (`odfnltinkpjwsafvjbon`):** Confirmed `pitr_enabled: false`, `backups: null` in [stage4_cls04_phase3_backup_audit.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase3_backup_audit.md#L29-L40). **Do NOT assume Supabase self-service PITR is available for rollback.**
- **Explicit owner approval required:** Any production restore or disaster-recovery cutover requires explicit owner sign-off.
- **No ad-hoc destructive rollback:** Never run manual `DROP TABLE` / `DROP FUNCTION` / down-migration scripts as a routine recovery path.

### Recovery Assessment & Restoration Steps
1. **When to stop deployment:** Stop immediately on any `migration list --remote` mismatch, `--dry-run` error, abnormal lock wait, or any failed migration during `db push`.
2. **Assess exact applied migrations (read-only):**
   - Run `npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes migration list --remote`
   - Or read `SELECT version, name FROM supabase_migrations.schema_migrations ORDER BY version;` via `supabase db query --remote --read-only`.
3. **Prefer forward-fix when safe; use backup restore only when forward-fix is blocked/unsafe:**
   - First revalidate backup artifact SHA-256 hashes (`roles.sql`, `schema.sql`, `data.sql`, `platform_excluded_metadata.json`) per [stage4_cls04_phase3b_recovery_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase3b_recovery_runbook.md#L10-L17).
   - **Mandatory `pg_default_acl` reset before executing `schema.sql`:** `supabase db dump --schema-only` omits negative `REVOKE ALL ON TABLE` statements because it assumes zero pre-existing default ACLs on tables in `public`, while placing `ALTER DEFAULT PRIVILEGES ... GRANT ALL` at the end of `schema.sql`. Before loading `schema.sql` onto a fresh Postgres target, execute:
     ```sql
     ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated, service_role;
     ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated, service_role;
     ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM PUBLIC, anon, authenticated, service_role;
     ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM PUBLIC, anon, authenticated, service_role;
     ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated, service_role;
     ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated, service_role;
     ```
     Then apply `roles.sql` -> `schema.sql` -> `data.sql` (`ON_ERROR_STOP=1`), reconstruct all `30` `supabase_migrations.schema_migrations` rows and `2` `cron.job` rows from `platform_excluded_metadata.json`, and run the Phase 3B verification gate (`26/26` RLS, `0` unpinned `SECURITY DEFINER`, `6|4|21`, `auth_ins/upd/del = false` on `user_reports`).
4. **Isolated Database Restore vs Recovering Production Cloud:**
   - *Isolated PG 17.12 verification container:* Starts from a clean blank volume (`postgres:17.12.0.002` + `gotrue:v2.199.0` + `storage-api:v1.103.0`); operator controls `supabase_admin` / cluster reset cleanly for dry runs.
   - *Production Supabase Cloud (`odfnltinkpjwsafvjbon`):* Platform-managed `auth`, `storage`, `realtime`, roles, and live Postgres service cannot simply be wiped by `docker rm -v`. Recovering production back to the `#30` pre-CLS-04 state requires either (a) provisioning a clean replacement Supabase Cloud project following [stage4_cls04_phase3b_recovery_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase3b_recovery_runbook.md) (including Auth providers/SMS Hook, Edge Functions, Vault/GitHub secrets, and client cutover), or (b) executing an owner-controlled target clean-schema/table restoration in `odfnltinkpjwsafvjbon` over a direct `postgres` owner connection (`pooler`) with Auth/Storage/Realtime state reconciled and post-restore read-only checks green before reopening traffic.

---

## 5. Step 8 — Issue Classification (`A` / `B` / `C` / `D`)

| Class | Scope & Requirement | Current Status / Items |
|---|---|---|
| **A — Must fix before SQL deploy** | Database security / correctness defects blocking SQL migrations `#31`–`#44` | **0 unresolved items.** The `public.provision_user()` phone-verification defect is fixed in `20261226132352`; Phase 4B post-deployment SQL and checklist remediated and verified in Phase 4C. |
| **B — Must fix before Flutter app rollout** | Operational prerequisites before shipping updated Flutter client / self-service account deletion traffic | 1. Deploy 3 Edge Functions (`expire-stale-allocations`, `request-account-deletion`, `reconcile-account-deletions`).<br>2. Execute `deno test` in CI (`NBW-02`) and configure GitHub Actions secrets (`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`) for `.github/workflows/reconcile_account_deletions.yml`.<br>3. Verify Supabase Cloud Auth settings: TOTP MFA (`AAL2`) and Leaked Password Protection (`auth_leaked_password_protection`).<br>4. Align Flutter app release with `#31`+`#32` (`public.messages` removed from `supabase_realtime`). |
| **C — Accept temporarily with documented risk** | Non-blocking linter / historical items with low operational exposure | 1. `auth_rls_initplan` on `platform_users_select_own` (`4` rows).<br>2. Historical `R-05` (`user_reports_select_reporter_or_mod` direct `SELECT` alignment).<br>3. Postgres advisor `INFO` items (`unindexed_foreign_keys`, `unused_index`). |
| **D — Requires owner decision** | Governance, release timing, and authorization choices | 1. Explicit owner sign-off to execute Step 6 Cloud `supabase db push --remote --skip-vault --yes` for `#31`–`#44`.<br>2. Timing of `git add` / `git commit` / `git push` for `20261226132352` and CLS-04 audit artifacts.<br>3. Whether to add an in-DB Vault + `pg_cron` reconciliation call alongside `.github/workflows/reconcile_account_deletions.yml`. |

---

## 6. Final Authorization Sign-Off Gate

- **SQL Migration Deployment Readiness (`#31`–`#44`):** Remediated and verified in Phase 4C (`stage4_cls04_phase4c_remediation_report.md`).
- **Flutter Production Traffic Readiness:** Conditional on completing Class **B** items immediately after SQL deployment.
- **Owner Action Required:** Review this checklist, [stage4_cls04_phase4c_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4c_remediation_report.md), [stage4_cls04_phase4b_migration_execution_manifest.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_migration_execution_manifest.json), and [stage4_cls04_phase4b_deployment_rehearsal.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_deployment_rehearsal.md), then issue explicit authorization before running `db push`, `functions deploy`, or any production recovery operation.
