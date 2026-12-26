# LocalExchange — Stage 4 Phase 4.2 Remediation Report (`DEF-03` & `DEF-04`)

**Date:** 2026-12-25  
**Repository:** `C:\Projects\LocalExchange` (`https://github.com/Syam1305/supa-Local-Exchange.git`)  
**Branch / Base HEAD:** `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`  
**New Migration:** `#39` — [20261225120000_phase4_2_def03_def04_remediation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261225120000_phase4_2_def03_def04_remediation.sql)  
**Target Environment Safety:** Protected Supabase Cloud (`odfnltinkpjwsafvjbon`), protected local `supabase_db_local_exchange`, and host Docker/containers untouched; changes kept local and uncommitted for owner review.

---

## 1. Executive Summary & Honest State Classification

This remediation addresses `DEF-03` (missing automatic recovery scheduler & pending-retention sweep) and `DEF-04` (Flutter post-relogin cancellation provisioning refresh bug and SQL lock-order inversion) identified during the Phase 4.2 independent security audit.

To avoid conflating source changes with live operational verification:

| Finding | Implemented (Code/SQL/Tests) | Configured for Target | Runtime-Verified (This Session) | Final Status |
| :--- | :--- | :--- | :--- | :--- |
| **`DEF-04` (Flutter cancellation recovery)** | **YES** | **YES** | **YES** (`flutter analyze`: 0 issues; `flutter test`: 214/214 pass incl. 2 new regression tests using fake repositories) | **CLOSED (Flutter)** |
| **`DEF-04` (DB canonical lock order & SQL race tests)** | **YES** (Migration `#39` + SQL test suite) | **LOCAL ONLY** (migration not applied) | **NOT VERIFIED** (Docker Desktop daemon stopped; `psql` absent on host; no DB mutation permitted) | **IMPLEMENTED — PENDING ISOLATED SQL EXECUTION** |
| **`DEF-03` (Automatic recovery scheduler & worker lease)** | **YES** (Migration `#39` + Edge Function + GitHub Actions workflow + Deno/SQL tests) | **IN REPO ONLY** (CI/Vault secrets & Cloud deployment not yet provisioned) | **NOT VERIFIED** (`deno`/`psql` absent on host, Docker stopped; live scheduler & Edge Runtime not executed) | **IMPLEMENTED & REPO-CONFIGURED — NOT RUNTIME-VERIFIED / NOT OPERATIONAL YET** |

> [!IMPORTANT]
> Automatic scheduling for `reconcile-account-deletions` is **NOT operational yet** simply from committing `.github/workflows/reconcile_account_deletions.yml` or creating Migration `#39`. Operational readiness requires deploying Migration `#39`, deploying `reconcile-account-deletions`, provisioning repository/Vault secrets outside source control, and observing an actual scheduled run succeed against target infrastructure.

---

## 2. Exact Changed & Created Files

### Modified Tracked Files (7)
1. [lib/features/identity/presentation/account_deletion_provider.dart](file:///C:/Projects/LocalExchange/lib/features/identity/presentation/account_deletion_provider.dart#L251-L263)  
   - **SHA-256:** `27D2301950D5ADBA5DD6DB33FFC2D1980D75D3B4C226E2A8B44226ED390FA8AC`
2. [lib/features/identity/presentation/delete_account_screen.dart](file:///C:/Projects/LocalExchange/lib/features/identity/presentation/delete_account_screen.dart#L121-L141)  
   - **SHA-256:** `F82668D573307427BD6D1998B559AF68BD414840DCC854EB629E730F228E9CE1`
3. [test/features/identity/account_deletion_test.dart](file:///C:/Projects/LocalExchange/test/features/identity/account_deletion_test.dart#L618-L788)  
   - **SHA-256:** `E70AED4CEB6B55BAF550F03A4AF257D96D07807CECB14E96CCEBB875AABF9172`
4. [supabase/functions/reconcile-account-deletions/index.ts](file:///C:/Projects/LocalExchange/supabase/functions/reconcile-account-deletions/index.ts#L1-L89)  
   - **SHA-256:** `423174B2FC311A6B9CC484553BA38244020E89CEF8B40AAC8D547148D3CD7696`
5. [supabase/functions/reconcile-account-deletions/handler.ts](file:///C:/Projects/LocalExchange/supabase/functions/reconcile-account-deletions/handler.ts#L1-L390)  
   - **SHA-256:** `78AB539747CEDB1B6DFDB155C4D8E82559B5C97D9378DA72081DF55EC22AF5EB`
6. [supabase/functions/reconcile-account-deletions/handler_test.ts](file:///C:/Projects/LocalExchange/supabase/functions/reconcile-account-deletions/handler_test.ts#L1-L261)  
   - **SHA-256:** `2B22E0BC2329B945939CA6B288B8CCC946394016A020A10EC60BEF7391E2EB1F`
7. [docs/stage4/stage4_phase4_2_deletion_lifecycle_and_retention_design.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_phase4_2_deletion_lifecycle_and_retention_design.md#L84-L160)  
   - **SHA-256:** `F5569BF1BB206C1CB1D9975F0A1050014AD4CBA6B396D160D99364A2D02E8527`

### Created Files (5)
8. [supabase/migrations/20261225120000_phase4_2_def03_def04_remediation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261225120000_phase4_2_def03_def04_remediation.sql) *(Migration `#39`)*  
   - **SHA-256:** `9885E22F7A96CB8BE330A483F3B7CCC200998958632712D9DC14EA6AC62E29CD`
9. [.github/workflows/reconcile_account_deletions.yml](file:///C:/Projects/LocalExchange/.github/workflows/reconcile_account_deletions.yml)  
   - **SHA-256:** `3F1721715DCDC681616485096FBD630DF0A2C900ABED17323F1C5C693F2B83E2`
10. [supabase/tests/verify_stage4_phase4_2_def03_def04.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_phase4_2_def03_def04.sql)  
    - **SHA-256:** `985F458D78D3BDA16DFA531D8DB6B10AF8ECDEE9B2B2C89CA514731E091ADBCB`
11. [docs/stage4/stage4_phase4_2_def03_def04_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_phase4_2_def03_def04_remediation_report.md) *(this report)*
12. [docs/stage4/stage4_phase4_2_def03_def04_execution_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_phase4_2_def03_def04_execution_matrix.json)

---

## 3. Remediation Details & Security Decisions

### 3.1 `DEF-04` — Cancellation Recovery & Canonical Lock Hierarchy

1. **Flutter Post-Relogin Provisioning Refresh Fix**
   - **Root cause:** Signing out while `pending_retention` and logging back in causes `provision_user()` to return `ACCOUNT_PENDING_DELETION`, leaving `identityProvider` in `IdentityProvisioningStatus.error`. [AccountDeletionNotifier.cancelPendingRequest()](file:///C:/Projects/LocalExchange/lib/features/identity/presentation/account_deletion_provider.dart#L262) previously called `refreshIdentity()` with default `silent: true`, which short-circuited at [identity_provider.dart](file:///C:/Projects/LocalExchange/lib/features/identity/presentation/identity_provider.dart#L200-L206) when `!state.isReady` without calling `retryProvisioning()`.
   - **Fix:** Updated `cancelPendingRequest()` to call `refreshIdentity(silent: false)`, forcing `retryProvisioning()` when exiting `account_pending_deletion`. Updated [DeleteAccountScreen._confirmCancel()](file:///C:/Projects/LocalExchange/lib/features/identity/presentation/delete_account_screen.dart#L125-L141) to show a confirmation snackbar and route to `/home` when `!Navigator.of(context).canPop() && ref.read(identityProvider).isReady`.
   - **Regression tests added:**
     - `DEF-04 logout + login with account_pending_deletion cancels and refreshes identityProvider to ready cleanly`
     - `DEF-04 cancelling pending deletion for previously suspended user refreshes to account_suspended lock cleanly`

2. **Database Canonical Lock Order & Irreversible Boundary (`20261225120000` `#39`)**
   - **Root cause:** Previously, `request_account_deletion` / `cancel_my_account_deletion_request` acquired advisory lock `account_deletion:<auth_uid>` -> `platform_users FOR UPDATE` -> `account_deletion_requests FOR UPDATE`, whereas `process_pending_account_deletion` acquired `account_deletion_requests FOR UPDATE` without the advisory lock and later updated `platform_users` inside `_anonymize_platform_account()`, introducing a lock-order inversion risk against concurrent user cancellation.
   - **Fix:** All five deletion mutation RPCs (`start_account_deletion_reauth`, `request_account_deletion`, `cancel_my_account_deletion_request`, `process_pending_account_deletion`, `complete_account_deletion_auth_cleanup`) now enforce one canonical lock hierarchy:
     1. Non-locking lookup of `v_pu_id` (`platform_user_id`),
     2. `pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('account_deletion_user:' || v_pu_id::text, 0))`,
     3. Row Lock #1: `public.platform_users WHERE id = v_pu_id FOR UPDATE`,
     4. Row Lock #2: `public.account_deletion_requests FOR UPDATE`,
     5. Row Lock #3: `public.account_deletion_reauth_challenges FOR UPDATE`.
   - **Irreversible boundary enforcement:** Inside `cancel_my_account_deletion_request()`, any concurrent transition where `v_pu.account_status = 'deleted'`, `v_pu.auth_user_id IS DISTINCT FROM v_auth_uid`, or `v_req.status IN ('requested', 'anonymized_pending_auth', 'completed')` fails closed with `DELETION_ALREADY_FINALIZED`. Conversely, once `cancel_my_account_deletion_request()` commits `'cancelled'`, subsequent calls to `process_pending_account_deletion()` and `complete_account_deletion_auth_cleanup()` reject with `INVALID_DELETION_STATE`.

### 3.2 `DEF-03` — Automatic Recovery Scheduler, Lease Concurrency & Retention Sweep

1. **Cron Infrastructure Findings**
   - Existing `pg_cron` jobs in `202612020003`, `20261209154000`, and `20261210160000` execute SQL-only maintenance (`lex_expire_stale_lifecycle_records`, `lex_cleanup_expired_idempotency_keys`).
   - Deleting GoTrue users cannot run purely inside Postgres SQL; it requires invoking the `reconcile-account-deletions` Edge Function with `SUPABASE_SERVICE_ROLE_KEY`.

2. **Two Zero-Committed-Secret Trigger Mechanisms**
   - **Primary External Scheduler ([reconcile_account_deletions.yml](file:///C:/Projects/LocalExchange/.github/workflows/reconcile_account_deletions.yml)):**
     - `*/5 * * * *` cron + `workflow_dispatch`, job-level `concurrency` (`cancel-in-progress: false`).
     - Reads `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` exclusively from GitHub Actions encrypted secrets; validates presence before running; sends `POST /functions/v1/reconcile-account-deletions` with `{"limit":50,"leaseSeconds":120,"includeRetention":true}`; logs only non-PII aggregate JSON counters; fails workflow on non-`200` HTTP status or `ok != true`.
   - **Database-Native Vault + `pg_net` Bridge (`public.invoke_account_deletion_reconcile_edge_worker` in `#39`):**
     - `SECURITY DEFINER`, `service_role`-only, pinned `search_path = pg_catalog, public, extensions`.
     - Reads endpoint URL and service-role credential at runtime from `vault.decrypted_secrets` (`local_exchange_supabase_url`, `local_exchange_service_role_key`) and dispatches via `net.http_post`. Fails closed cleanly with `{ dispatched: false, reason }` if `pg_net`, Vault, or Vault secrets are absent.

3. **Worker Overlap Prevention & Pending Retention Sweep**
   - Added RLS-protected `public.account_deletion_worker_leases` (all privileges revoked from `PUBLIC, anon, authenticated`; `service_role` only) plus `acquire_account_deletion_worker_lease()` and `release_account_deletion_worker_lease()`.
   - Overlapping worker runs exit cleanly (`HTTP 200 { ok: true, skipped: true, reason: "worker_lease_active" }`). Wrong `run_id` cannot release another worker's lease; crashed runs auto-recover after TTL expiry (`15s..900s`, default `120s`).
   - Added `public.list_pending_retention_account_deletions(INT)` (`service_role` only) so each `reconcile-account-deletions` invocation evaluates eligible `pending_retention` requests via `process_pending_account_deletion()` (with still-blocked requests updating `updated_at` via trigger so they rotate to the back of the queue without starvation) **and** then reconciles `anonymized_pending_auth` cleanups against GoTrue Admin API (`getUserById` -> `deleteUser` -> `complete_account_deletion_auth_cleanup`).
   - Added a `finally` block in [reconcile-account-deletions/handler.ts](file:///C:/Projects/LocalExchange/supabase/functions/reconcile-account-deletions/handler.ts#L353-L359) to always attempt lease release.

---

## 4. Verification Results & Non-Executed Suites

### Executed in This Session (Verified)
- **Dart Formatting (`lib/features/identity/presentation/account_deletion_provider.dart`, `delete_account_screen.dart`, `test/features/identity/account_deletion_test.dart`):**  
  `dart format --output=none --set-exit-if-changed ...` -> **`0` changes, exit code `0`**
- **Static Analysis:**  
  `flutter analyze --no-pub` -> **`No issues found! (ran in 35.6s)`, exit code `0`**
- **Full Sequential Flutter Test Suite:**  
  `flutter test --no-pub --no-test-assets -j 1` -> **`214 / 214` passed in `02:56`, exit code `0`**  
  *(Includes all existing tests plus the 2 new `DEF-04` Flutter regression tests; note that Flutter tests exercise fake repositories rather than live Supabase/GoTrue.)*
- **Git Whitespace Check:**  
  `git -C C:\Projects\LocalExchange diff --check` -> **exit code `0`**

### NOT Executed in This Session (Reported Honestly with Reasons)
| Suite / Check | Target File(s) | Status | Reason Not Executed |
| :--- | :--- | :--- | :--- |
| **Migration `#39` Replay (`39/39`)** | [20261225120000_phase4_2_def03_def04_remediation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261225120000_phase4_2_def03_def04_remediation.sql) | **NOT VERIFIED** | Docker Desktop daemon is stopped (`//./pipe/dockerDesktopLinuxEngine` not running); `psql` is absent on host PATH; safety rules forbid starting Docker, provisioning containers, or modifying existing local/Cloud DBs. |
| **SQL Concurrency & Lease Tests** | [verify_stage4_phase4_2_def03_def04.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_phase4_2_def03_def04.sql), [verify_stage4_phase4_2_account_deletion.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_phase4_2_account_deletion.sql) | **NOT VERIFIED** | Requires isolated PostgreSQL 17 instance with all 39 migrations applied (blocked by stopped Docker & no-Docker/no-DB safety rules). |
| **Edge Function Deno Unit Tests** | [reconcile-account-deletions/handler_test.ts](file:///C:/Projects/LocalExchange/supabase/functions/reconcile-account-deletions/handler_test.ts) (4 tests), [request-account-deletion/handler_test.ts](file:///C:/Projects/LocalExchange/supabase/functions/request-account-deletion/handler_test.ts) (5 tests) | **NOT VERIFIED** | `deno` binary is not installed on host PATH and Docker Desktop (`edge-runtime:v1.80.0`) is stopped. |
| **Live GoTrue + Scheduler E2E** | [reconcile_account_deletions.yml](file:///C:/Projects/LocalExchange/.github/workflows/reconcile_account_deletions.yml) + live GoTrue | **NOT VERIFIED** | Requires isolated/staging deployment, Vault or GitHub secrets, and live GoTrue instance. |

---

## 5. Deployment Instructions, Monitoring & Failure Handling (`DEF-03`)

When authorized for staging/Cloud deployment:
1. Review and apply Migration `#39` (`20261225120000_phase4_2_def03_def04_remediation.sql`).
2. Deploy `reconcile-account-deletions` (`supabase functions deploy reconcile-account-deletions --no-verify-jwt`, relying on constant-time `SUPABASE_SERVICE_ROLE_KEY` header validation inside `handler.ts`).
3. Provision **either or both** secret-free scheduler mechanisms:
   - **GitHub Actions:** Add `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` as repository/environment secrets, enable `.github/workflows/reconcile_account_deletions.yml`, and verify via `workflow_dispatch`.
   - **Supabase Vault + `pg_cron`/`pg_net`:** Store `local_exchange_supabase_url` and `local_exchange_service_role_key` in Supabase Vault and schedule `cron.schedule('lex_reconcile_account_deletions', '*/5 * * * *', $$SELECT public.invoke_account_deletion_reconcile_edge_worker();$$)`.
4. **Monitoring & Alerts:**
   - Alert on non-zero exit status / HTTP `207` or `500` from `.github/workflows/reconcile_account_deletions.yml`.
   - Query `public.account_deletion_requests` (`service_role` / DBA only) for rows remaining in `anonymized_pending_auth` with `auth_cleanup_attempts >= 3` or `updated_at < now() - interval '15 minutes'`, inspecting `last_auth_cleanup_error` (sanitized error code only; no PII).

---

## 6. Unresolved Risks Before Cloud Deployment / Sign-Off

1. **Unverified Runtime Execution (SQL, Deno, Live GoTrue):** Migration `#39`, `verify_stage4_phase4_2_def03_def04.sql`, the 4 Deno tests in `handler_test.ts`, and real GoTrue Admin API deletion under concurrent races remain unverified dynamically until run in an isolated Docker PostgreSQL + GoTrue + Edge Runtime harness.
2. **Scheduler Activation Dependency:** `.github/workflows/reconcile_account_deletions.yml` will fail until `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are configured in GitHub Secrets and Migration `#39` + Edge Function are deployed.
3. **True Two-Session Database Lock Contention Test:** `verify_stage4_phase4_2_def03_def04.sql` runs in a single-session transaction (`BEGIN ... ROLLBACK`) and verifies sequential lock ordering, static catalog inspection, and post-commit race invariants; multi-connection concurrent session blocking (`pg_stat_activity` lock-wait verification) should additionally be exercised via an external multi-connection harness (e.g., PowerShell/psql background jobs) once Docker is started.
4. **Remaining `DEF-05` Real GoTrue Verification Scope:** Full E2E verification against live GoTrue `v2.199.0` with the new lease/retention loop must pass in an isolated disposable Docker harness before Phase 4.3 begins.
