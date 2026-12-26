# LocalExchange — CLS-04 Phase 2: Pre-Deployment Risk Closure & Warning Disposition

**Date:** 2026-12-26  
**Role:** Senior PostgreSQL/Supabase Release Engineer & Independent Security Auditor  
**Workspace:** `C:\Projects\LocalExchange` (`main` @ `e4427f2e623907dcfd273b2d90879f8139680d5c`)  
**Linked Cloud Project:** `odfnltinkpjwsafvjbon` (strictly read-only — zero Cloud modifications executed)

---

## Final Verdict

**`B. READY FOR PHASE 3 WITH DOCUMENTED NON-BLOCKING WARNINGS`**

All Phase 1 verification telemetry was independently validated (`43/43` migrations, `28/28` SQL suites, `2/2` live GoTrue v2.199.0 + Kong + PostgREST E2E suites, `2/2` multi-session PG 17.12 concurrency suites, `3/3` Edge Function `edge-runtime:v1.80.0` bundles, and clean disposable teardown). None of `NBW-01`, `NBW-02`, `NBW-03`, or historical `R-05` represents a blocking PostgreSQL migration or security vulnerability, and **zero** source code, migration, workflow, or Cloud changes are needed before scheduling controlled Phase 3 execution — provided the Edge Function co-deployment, CI Deno unit-test gate, and low-traffic maintenance-window controls below are followed.

---

## 1. Phase 1 Evidence Integrity Cross-Check (Step 1)

Independently inspected and cross-checked:
- [stage4_cls04_phase1_migration_audit.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase1_migration_audit.md)
- [stage4_cls04_phase1_migration_test_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase1_migration_test_matrix.json)
- [stage4_cls04_phase1_runtime_execution_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase1_runtime_execution_report.md)

| Evidence Dimension | Verified Value in JSON Matrix | Agreement Across MD Reports | Verdict Support |
|---|---|---:|---|
| Migration count & scope | `43` total (`30` `applied_baseline`, `13` `pending_cloud`) | Exact match (`#01`–`#43`, `14,391.5 ms`) | Supports Verdict B |
| SQL suite execution | `total: 28`, `passed: 28`, `failed: 0` | Exact match (`28/28 PASS`) | Supports Verdict B |
| Live GoTrue & PG concurrency | `4/4 PASS` (CLS-01 GoTrue, CLS-02 GoTrue, CLS-02 Conc, P4.2 Cancel/Process Conc) | Exact match | Supports Verdict B |
| Edge Function validation | `3/3` `bundle_check: PASS`, `3/3` `db_rpc_catalog_match: PASS`, `3/3` `deno_host_unit_tests: NOT_VERIFIED_DENO_ABSENT` | Exact match | Correctly triggered Verdict B (`NBW-02`) |
| Catalog & log hygiene | `0` unpinned SecDef, `0` unprotected RLS tables, `4,023` log lines clean (`0` JWT/TOTP/Bearer), `0` `lex_cls04_*` leftovers | Exact match | Supports Verdict B |

---

## 2. `NBW-01` — Edge Function & Scheduler Readiness (Step 2)

Detailed machine-readable inventory is recorded in [stage4_cls04_phase2_edge_function_dependency_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase2_edge_function_dependency_matrix.json).

### 2.1 Function-by-Function Security & Operational Assessment

1. **`expire-stale-allocations`** ([index.ts](file:///C:/Projects/LocalExchange/supabase/functions/expire-stale-allocations/index.ts#L1-L49))
   - **Dependencies:** `https://esm.sh/@supabase/supabase-js@2`; requires `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`.
   - **AuthZ & Service-Role Boundary:** Rejects non-`POST` (`405`). Enforces `Authorization === "Bearer " + serviceRoleKey` (`401`). Creates `service_role` Supabase client (`persistSession: false, autoRefreshToken: false`) and calls `public.expire_stale_lifecycle_records()` (`service_role`-only; revoked from `PUBLIC, anon, authenticated`).
   - **Idempotency & Error Handling:** Underlying DB sweep is idempotent. Returns generic `500 {"error": "Expiry sweep failed"}` on RPC failure; logs zero tokens/PII.
   - **Scheduler Dependency:** Secondary/optional HTTP trigger — `pg_cron` job `lex_expire_stale_lifecycle_records` (`* * * * *`) is already registered in DB migrations (`202612020003:L389`, `20261209154000:L836`, `20261210160000:L3914`).

2. **`request-account-deletion`** ([index.ts](file:///C:/Projects/LocalExchange/supabase/functions/request-account-deletion/index.ts#L1-L96), [handler.ts](file:///C:/Projects/LocalExchange/supabase/functions/request-account-deletion/handler.ts#L1-L270))
   - **Dependencies:** `https://esm.sh/@supabase/supabase-js@2`, `./handler.ts`; requires `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`.
   - **AuthZ & Privilege Separation:** Handles `OPTIONS` (`204`) and `POST` (`405` otherwise). Extracts Bearer JWT, explicitly rejects missing token or `jwt === serviceRoleKey` (`401`), verifies session server-side via `adminClient.auth.getUser(jwt)`. Calls user-scoped RPC `request_account_deletion` (`authenticated`) using user JWT (`anonKey` + `Authorization`), then escalates strictly server-side (`service_role` admin client) for `auth.admin.deleteUser(authUserId, false)` and `complete_account_deletion_auth_cleanup` (`service_role`-only RPC).
   - **Retry & `DEF-02` Safety:** Never returns `200 completed` unless both Auth deletion (`deleted` or `alreadyMissing`) and `complete_account_deletion_auth_cleanup(p_auth_deleted: true)` succeed; otherwise records `p_auth_deleted: false` + sanitized error code (`<=64` chars `[a-zA-Z0-9_.-]`) and returns `503` (`auth_deletion_retry_pending` or `auth_cleanup_finalization_pending`), leaving `status = 'anonymized_pending_auth'` for worker recovery.
   - **Logging & Deploy Config:** Logs zero JWTs, OTPs, phone numbers, or emails; user errors mapped to safe UX codes (`403 reauthentication_required`, `400 invalid_confirmation_phrase`, `409 account_deleted`, etc.). Supports standard Supabase gateway JWT verification (`verify_jwt = true`).

3. **`reconcile-account-deletions`** ([index.ts](file:///C:/Projects/LocalExchange/supabase/functions/reconcile-account-deletions/index.ts#L1-L147), [handler.ts](file:///C:/Projects/LocalExchange/supabase/functions/reconcile-account-deletions/handler.ts#L1-L390))
   - **Dependencies:** `https://esm.sh/@supabase/supabase-js@2`, `./handler.ts`; requires `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`.
   - **AuthZ & Service-Role Boundary:** Rejects non-`POST` (`405`). Enforces `constantTimeEquals(bearer, options.serviceRoleKey)` (`401` on user JWTs or missing header). All `6` RPC calls (`acquire_account_deletion_worker_lease`, `release_account_deletion_worker_lease`, `list_pending_retention_account_deletions`, `process_pending_account_deletion`, `list_account_deletions_pending_auth`, `complete_account_deletion_auth_cleanup`) execute as `service_role` and are revoked from `authenticated` / `anon` / `PUBLIC`.
   - **Concurrency, Retry & Logging:** Acquires lease (`leaseSeconds` clamped `[15, 900]`, default `120`); overlapping invocations exit `200 { ok: true, skipped: true, reason: "worker_lease_active" }`. Releases lease cleanly in `finally` (TTL auto-expires after crash). Handles concurrent cancel race (`INVALID_DELETION_STATE` -> `skipped_state_changed`), already-missing GoTrue user (`404` -> `completed_already_missing`), and transient Auth/RPC faults (`207` partial failure + incremented retry metadata). Logs only `runId` and aggregate counters (`console.info`).
   - **Scheduler & GitHub Actions Secrets:** Primary trigger [reconcile_account_deletions.yml](file:///C:/Projects/LocalExchange/.github/workflows/reconcile_account_deletions.yml#L1-L59) runs every 5 minutes (`*/5 * * * *`) + `workflow_dispatch`, uses least-privilege `permissions: contents: read`, non-canceling `concurrency: group: lex-reconcile-account-deletions, cancel-in-progress: false`, and requires GitHub Actions repository secrets **`SUPABASE_URL`** and **`SUPABASE_SERVICE_ROLE_KEY`**. Optional DB-native bridge `invoke_account_deletion_reconcile_edge_worker` (`#39:L1100-L1192`) requires `pg_net` + Supabase Vault secrets `local_exchange_supabase_url` and `local_exchange_service_role_key` + a `pg_cron` schedule if used instead of or alongside GitHub Actions.

### 2.2 Disposition of `NBW-01`

**STATUS: DOCUMENTED CO-DEPLOYMENT REQUIREMENT (Non-Blocking for DB Migrations `#31`–`#43`, Mandatory Before Enabling Live Account Deletion).**  
Database migrations `#31`–`#43` do not break existing app flows when Edge Functions are still at `0`; however, all `3` Edge Functions + scheduler secrets MUST be deployed immediately after `#31`–`#43` in Phase 3 before self-service deletion traffic is enabled.

---

## 3. `NBW-02` — Deno Test Execution & Limitation Record (Step 3)

- **Test Inspection:**
  - [request-account-deletion/handler_test.ts](file:///C:/Projects/LocalExchange/supabase/functions/request-account-deletion/handler_test.ts#L1-L206): `4` `Deno.test` cases (auth/service_role rejection, `REAUTHENTICATION_REQUIRED` surfacing, `pending_retention` Auth preservation, `DEF-02` failure/retry state safety). Imports only `./handler.ts` (`0` external imports).
  - [reconcile-account-deletions/handler_test.ts](file:///C:/Projects/LocalExchange/supabase/functions/reconcile-account-deletions/handler_test.ts#L1-L261): `4` `Deno.test` cases (auth rejection, `DEF-03` lease overlap skip, `pending_retention` sweep + concurrent cancel skip, `already_missing` + transient `502`/`503` retry tracking + lease release). Imports only `./handler.ts` (`0` external imports).
- **Runtime Availability Check:**
  - Windows Host: `deno` absent (`Get-Command deno` empty; `%USERPROFILE%\.deno\bin\deno.exe` = `False`).
  - WSL Ubuntu: `deno` absent (`NO_WSL_DENO`).
  - Docker Image `public.ecr.aws/supabase/edge-runtime:v1.80.0`: `/usr/local/bin/edge-runtime` is present without a standalone `deno` CLI binary (`edge-runtime` exposes `start`, `bundle`, `unbundle`, `help` — not `test`).
- **Strict Boundary Compliance:** Because installing Deno globally or altering project config/dependencies was prohibited, unit tests were **not** executed here, and `edge-runtime:v1.80.0 bundle` compilation (`3/3 PASS`) is **explicitly recorded as bundle-compilation evidence only, NOT unit-test execution**.

### Disposition of `NBW-02`

**STATUS: OPEN (NON-BLOCKING FOR DB PUSH; REQUIRED CI GATE PRIOR TO EDGE FUNCTION DEPLOYMENT).**  
Run `deno test supabase/functions/request-account-deletion/handler_test.ts supabase/functions/reconcile-account-deletions/handler_test.ts` inside a clean Linux/GitHub Actions runner (`denoland/setup-deno`) before promoting Edge Functions to Cloud.

---

## 4. `NBW-03` — Migration `#37` & `#40` Lock & Rewrite Analysis (Step 4)

Static DDL audit across all `13` pending migrations (`#31`–`#43`) confirmed that **neither `lock_timeout` nor `statement_timeout` is explicitly overridden inside any SQL file**, so `supabase db push` inherits Cloud PostgreSQL defaults.

| Migration & Statement | Target Table(s) | Lock Mode Acquired | Rewrite / Scan Behavior | Lock Duration & Traffic Impact |
|---|---|---|---|---|
| **#37 (`L29-30`)** `ALTER TABLE public.platform_users ALTER COLUMN auth_user_id DROP NOT NULL` | `public.platform_users` | `ACCESS EXCLUSIVE` | Metadata-only catalog update (**no table rewrite**). | Held until `#37` tx commit (`333.2 ms` empty/dev replay). Blocks reads/writes on `platform_users` during `#37` tx. |
| **#37 (`L32-40`)** `DROP CONSTRAINT ...` + `ADD CONSTRAINT platform_users_auth_user_id_fkey FOREIGN KEY (auth_user_id) REFERENCES auth.users(id) ON DELETE SET NULL` | `public.platform_users`, `auth.users` | `ACCESS EXCLUSIVE` (`platform_users`) + `SHARE ROW EXCLUSIVE` (`auth.users`) | Scans `platform_users` rows to validate non-null `auth_user_id` FK references against `auth.users(id)` (**no table rewrite**). | Held until `#37` tx commit. Temporarily blocks auth/profile/session RPCs touching `platform_users` and `auth.users` DML. |
| **#40 (`L96-98`)** `ALTER TABLE public.user_reports ADD COLUMN review_started_at, resolved_at` | `public.user_reports` | `ACCESS EXCLUSIVE` | Nullable metadata-only (**no rewrite**). | Held until `#40` tx commit (`326.1 ms` empty/dev replay). |
| **#40 (`L101-118`)** `UPDATE public.user_reports` backfill | `public.user_reports` | `ROW EXCLUSIVE` | Updates only resolved/non-resolved rows with inconsistent `resolved_at`. | Brief row locks until `#40` commit. |
| **#40 (`L120-134`)** `ADD CONSTRAINT chk_user_reports_resolved_at_consistency` | `public.user_reports` | `ACCESS EXCLUSIVE` | Full scan of `public.user_reports` to validate check constraint (**no rewrite**). | Held until `#40` tx commit. Blocks report submissions/queries during `#40`. |
| **#40 (`L136-145, 153`)** `CREATE INDEX IF NOT EXISTS` (`3` on `user_reports`, `1` on `notification_events`) | `public.user_reports`, `public.notification_events` | `SHARE` (blocks writes, allows `SELECT` — non-`CONCURRENTLY`) | Index builds (`CREATE INDEX CONCURRENTLY` invalid inside Supabase CLI per-file transaction). | Held until `#40` tx commit. |
| **#40 (`L148-151`)** `ALTER TABLE public.notification_events ADD COLUMN delivery_attempts INT NOT NULL DEFAULT 0 ...` | `public.notification_events` | `ACCESS EXCLUSIVE` | PG 17 fast-default metadata-only (**no table rewrite**). | Held until `#40` tx commit. Temporarily blocks notification inserts/reads during `#40`. |

- **Splitting / Future Optimization:** Splitting `#37` or `#40` is **unnecessary** for `odfnltinkpjwsafvjbon` (staging row counts are minimal, replay <`0.35s` per file). For future high-scale zero-downtime migrations, adopt two-step `ADD CONSTRAINT ... NOT VALID` + `VALIDATE CONSTRAINT`, non-transactional `CREATE INDEX CONCURRENTLY` files, and explicit `SET LOCAL lock_timeout = '5s'`.
- **Deployment Window & Monitoring:** Execute during a **5-minute low-traffic maintenance window** (`moderator/admin` triage idle), verify zero long-running transactions on `platform_users`, `user_reports`, `notification_events`, and `auth.users` beforehand, and monitor `pg_stat_activity` + `pg_locks WHERE NOT granted` if a lock stalls.

### Disposition of `NBW-03`

**STATUS: MITIGATED BY CONTROLLED MAINTENANCE WINDOW (Non-Blocking).**

---

## 5. Historical `R-05` Formal Disposition (Step 5)

- **Source Record:** [stage4_phase4_3_migration41_independent_security_review.md:L101-L103](file:///C:/Projects/LocalExchange/docs/stage4/stage4_phase4_3_migration41_independent_security_review.md#L101-L103) referencing `user_reports_select_reporter_or_mod` in [20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql:L294-L303](file:///C:/Projects/LocalExchange/supabase/migrations/20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql#L294-L303).
- **Exact Catalog Policy:**
  ```sql
  CREATE POLICY user_reports_select_reporter_or_mod
      ON public.user_reports FOR SELECT TO authenticated
      USING (
          reporter_user_id = public.current_platform_user_id()
          OR (
              public.is_admin_user()
              AND reported_user_id <> public.current_platform_user_id()
          )
      );
  ```
- **Assessment Matrix:**
  1. **Security vulnerability vs. policy inconsistency:** **Policy inconsistency / informational cleanup.**
  2. **Does it affect current authorization?** No escalation to ordinary users, AAL1 admins, suspended/revoked admins, or moderators (`public.is_admin_user()` enforces `role = 'admin'`, `account_status = 'active'`, `_current_jwt_aal() = 'aal2'`). Does **not** expose `public.messages` (zero client privileges, fail-closed RLS) and does **not** expose `public.audit_logs` (Migration `#41` uses `public.is_admin_non_self_for_user_report(target_id)`). Direct write privileges on `public.user_reports` remain revoked (`20261209064322`, `#40`). The minor delta vs CLS-02 RPCs is only that direct PostgREST `SELECT /rest/v1/user_reports` by an AAL2 admin checks `reported_user_id <> caller` rather than full `_is_user_report_self_involved(caller, ur)` (allocation/conversation edge case) and `'appealed'` exclusion.
  3. **Production deployment blocker?** **NO.**
  4. **Future migration required immediately?** **NO** (Flutter moderation screens invoke CLS-02 RPCs only, never direct `SELECT * FROM user_reports`).
  5. **Safe to defer?** **YES** — track for post-release hardening (`DROP/CREATE POLICY user_reports_select_reporter_or_mod` using `public.is_admin_non_self_for_user_report(id)` if direct table parity is desired later). Historical `R-05` remains explicitly preserved in project records.
