# LocalExchange — CLS-05A: Production Baseline Audit

**Audit Date:** 2026-12-27  
**Authoritative Repository:** `C:\Projects\LocalExchange` (`https://github.com/Syam1305/supa-Local-Exchange.git`)  
**Branch / HEAD:** `main` @ `acb0310109c4c63c6af8692367476bc6fa196119` (matches live GitHub `refs/heads/main`)  
**Supabase Cloud Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `ap-south-1` · PostgreSQL `17.12.0.002`)  
**Audit Mode:** Strictly **READ-ONLY** (zero DB writes, zero migrations, zero deployments, zero Git mutations, zero secret exposure)

---

## Executive Summary & Overall Production Readiness

- **Overall Production Readiness:** **`NOT READY FOR PUBLIC PRODUCTION LAUNCH`**
- **Core Backend Database Readiness:** **STRONG / CLS-04 CLOSED (`44/44` applied)** — Live PostgreSQL `17.12.0.002` enforces RLS across all `29/29` public tables, pins `search_path` across all `97/97` `SECURITY DEFINER` functions, passes all `14/14` Edge/Lifecycle RPC contracts, and runs `2/2` `pg_cron` jobs actively with zero blocking locks.
- **Why Public Production Launch Is Blocked Today:**
  1. **Critical (`CLS05A-CRIT-01`):** Supabase Cloud PITR and automated backups are disabled (`pitr_enabled: false`, `backups: []`), and no post-CLS-04 (`44/44`) snapshot exists yet (`C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350` reflects baseline `#30`).
  2. **High (`CLS05A-HIGH-01`):** `0 / 3` local Edge Functions (`request-account-deletion`, `reconcile-account-deletions`, `expire-stale-allocations`) are deployed to Cloud, breaking self-service account deletion from Flutter.
  3. **High (`CLS05A-HIGH-02`):** Live `+91` Indian SMS OTP delivery (Twilio Trial US long code vs TRAI DLT / physical device) remains unverified, while `2` active remote `auth.sms.test_otp` overrides and `http://localhost:3000` `site_url` exist on Cloud Auth.
  4. **High (`CLS05A-HIGH-03`):** `.github/workflows/reconcile_account_deletions.yml` has no verified Cloud secrets/live run, and zero CI test/analyzer workflows exist.
  5. **High (`CLS05A-HIGH-04`):** `8` Edge Function Deno unit tests remain unexecuted (`deno` absent on host), full `flutter test` execution was blocked by loopback proxy WebSocket `403` in the current shell (`flutter analyze` passed with `0` issues), `env.prod.local.json` does not exist, and signed staging/production Android release binaries remain unverified on device.
  6. **High (`CLS05A-HIGH-05`):** Production telemetry, release crash reporting, automated ops alerting, and push notification delivery (`notification_events` -> FCM) are not implemented.

---

## 1. Git Repository & Project Integrity

| Check | Verified Observation | Source / Evidence |
|---|---|---|
| Authoritative Workspace Root | `C:\Projects\LocalExchange` | `git -C C:\Projects\LocalExchange rev-parse --show-toplevel` |
| Current Branch & HEAD | `main` @ `acb0310109c4c63c6af8692367476bc6fa196119` (`Update LocalExchange project`, `2026-12-26 21:40:21 +0530`) | `git -C C:\Projects\LocalExchange log -n 8` |
| Live GitHub Synchronization | `git ls-remote https://github.com/Syam1305/supa-Local-Exchange.git refs/heads/main` returns `acb0310109c4c63c6af8692367476bc6fa196119` (`0` divergence, clean working tree `## main...origin/main`) | Verified live read-only |
| CLS-04 Closure Commits Verified | `cad1e81b06a4875a553ba7b89003708d1638298e` (`27` files: corrective migration `#41` `20261226132352_...sql` + `26` `stage4_cls04_*` files) -> `acb0310109c4c63c6af8692367476bc6fa196119` ([stage4_cls04_git_evidence_closure_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_git_evidence_closure_report.md)) | `git log --stat e4427f2..HEAD` |
| Migration Ledger on Disk | `44` SQL files (`202611270001` through `20261226180000_phase4_3_cls02_utc_serialization.sql`) | `supabase/migrations/` |
| Sensitive Local Files Tracked Status | Gitignored & excluded from Git (`env.dev.local.json`, `env.cloud.local.json`, `env.staging.local.json`, `android\key.properties`; `env.prod.local.json` absent). Zero values inspected or printed. | [.gitignore](file:///C:/Projects/LocalExchange/.gitignore) + key-name metadata check |
| Session Environment Note | Current Antigravity chat shell default CWD remained `C:\Users\nsyam\OneDrive\Desktop\supa Localexchange` (whose stale clone must not be used); all CLS-05A checks explicitly targeted `C:\Projects\LocalExchange`. | Observed shell context |

---

## 2. Supabase Cloud Project Health & Migration Status

Read-only queries against `odfnltinkpjwsafvjbon` (`2026-12-27T05:59Z–06:00Z`):
- **Project Health:** `ACTIVE_HEALTHY`, region `ap-south-1`, PostgreSQL `17.12.0.002`, `linked: true`. (Note: separate inactive organization project `wyvmojiovrwhfivbvqja` is unlinked.)
- **Migration Parity:** `44 / 44` local migrations applied on Cloud (`min = 202611270001`, `max = 20261226180000`, including corrective `20261226132352`), `0` pending, `0` remote-only drift (`supabase migration list --remote`).
- **Active Locks:** `0` blocking queries (`supabase inspect db blocking --remote` returned `rows: []`).
- **Cloud Data Footprint (Zero PII):** `auth.users = 6` (`phone_confirmed = 4`, `email_confirmed = 0`), `auth.mfa_factors = 0`, `platform_users = 4` (`admins = 0`, `moderators = 0`), `audit_logs = 21`, `notification_events = 7`, `device_tokens = 0`, `idempotency_keys = 0`, `account_deletion_requests = 0`, `vault.secrets = 0`. Presence of `6` test/staging user rows indicates `odfnltinkpjwsafvjbon` holds staging test state.

---

## 3. Database Security, RLS, Grants & `SECURITY DEFINER` Functions

- **CLS-04 Baseline Verified Intact on Live Cloud:**
  - `29 / 29` `public` tables enforce Row Level Security (`relrowsecurity = true`, `0` missing).
  - `97 / 97` `SECURITY DEFINER` functions across `public` (`86`) and `private` (`11`) pin explicit `search_path`, with `0` unpinned functions, `0` `PUBLIC`/`anon` `EXECUTE` grants, and `0` `authenticated` access on `private` schema/functions (confirmed in CLS-04 Phase 5B & today's `cls05a_cloud_snapshot`).
  - `public.messages` has `SELECT/INSERT/UPDATE/DELETE` revoked from `authenticated`/`anon` and is dropped from `supabase_realtime` (`["public.conversations"]` only).
  - Legacy `public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)` `authenticated` `EXECUTE` is revoked (`service_role` only); live `public.provision_user()` enforces strict `AND` (`phone_confirmed_at IS NOT NULL`).
  - `14 / 14` Edge/Lifecycle RPC contracts match live Cloud signatures and grants.
- **Remaining Database Security / Advisor Items Carried Forward:**
  - **Medium (`CLS05A-MEDIUM-02`):** `public.user_reports` retains direct `authenticated` `SELECT` RLS policy `user_reports_select_reporter_or_mod` (and legacy `user_reports_insert_reporter` policy object without `INSERT` table grant), and `platform_users_select_own` lacks `(SELECT auth.uid())` (`auth_rls_initplan` `WARN`).
  - **Medium (`CLS05A-MEDIUM-01`):** `api.schemas` on Cloud includes `["public", "graphql_public"]` (`config diff`).
  - **Low (`CLS05A-LOW-01`):** Phase 4A recorded `49` `INFO` advisor notices (`28` unindexed FKs, `21` unused indexes) expected at low row volume.

---

## 4. Backup & Disaster Recovery Readiness

- **Managed Backups / PITR (`CLS05A-CRIT-01`):** `supabase backups list` reports `walg_enabled: true`, **`pitr_enabled: false`**, **`backups: []`**. No automated Cloud point-in-time recovery is enabled.
- **Offline Snapshot Inventory:** `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350` was re-verified intact on disk:
  - `roles.sql` (`297` B · `25873CEC56A2CC6514E204F420231777F85C03DA818CAA7090CDCDFA89776ECD`)
  - `schema.sql` (`379,007` B · `09BC94A060F16324AEDF4A3DA4C4B1A299A43B242F1C2DC3D2D73C83CB1EB6E3`)
  - `data.sql` (`43,727` B · `261DD1F648E1DD4EDC6295E80D375AFC8907060353EB4904527F2D14C7C1A4A7`)
  - `platform_excluded_metadata.json` (`8,940` B · `9AF2E2724048E85CF159C1D108A5DFE436C6F9094B37BB187775D807446E47D0`)
- **Critical Gap:** That backup predates migrations `#31`–`#44` (`pre_cls04`), meaning **no post-CLS-04 Cloud snapshot exists yet**, and restoring CLI dumps requires following [stage4_cls04_phase3b_recovery_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase3b_recovery_runbook.md) + clearing initdb `pg_default_acl` grants before `schema.sql`.

---

## 5. Supabase Auth, OTP & Indian SMS Production Readiness

- **Remote Auth Config Diff (`supabase config diff`):**
  - `auth.sms.enable_confirmations = true`, `auth.email.enable_confirmations = true`, `auth.mfa.totp.enroll_enabled = true`, `auth.mfa.totp.verify_enabled = true` align with MFA/OTP requirements.
  - **Active Risk (`CLS05A-HIGH-02`):** Cloud holds **`2` remote-only `auth.sms.test_otp` overrides** (`remote_only`) and **`auth.site_url = http://localhost:3000`**.
  - **Twilio / India `+91` Readiness:** Cloud configures `auth.sms.twilio` (`account_sid`, `message_service_sid`, masked `auth_token`), and [stage4_47_real_otp_delivery_verification_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_47_real_otp_delivery_verification_report.md) records a US `+1` sender on a Twilio Trial account; **live GoTrue -> Twilio -> India `+91` SMS delivery on a physical device remains UNVERIFIED / BLOCKED** and TRAI DLT compliance for domestic Indian OTP routing is unconfirmed.
  - **Flutter Client Auth Hardening (`ONB-01`/`ONB-02`):** Verified in [auth_repository.dart](file:///C:/Projects/LocalExchange/lib/features/auth/data/auth_repository.dart#L415-L560) and [onb_01_onb_02_auth_error_remediation_report.md](file:///C:/Projects/LocalExchange/docs/testing/onb_01_onb_02_auth_error_remediation_report.md) — `AuthRepository` now separates `phone_provider_disabled`, `sms_provider_auth_failed`, `sms_send_failed`, `invalid_phone`, `otp_invalid`, and `otp_expired`, and logs only `category`, `status`, and sanitized `code`.
  - **Staff MFA Readiness (`CLS05A-MEDIUM-01`):** `auth_leaked_password_protection` `WARN` (disabled in Phase 4A), and Cloud currently has `0` admins, `0` moderators, `0` confirmed emails, and `0` MFA factors (`auth.mfa_factors = 0`).

---

## 6. Edge Functions Deployment & Configuration

- **Live Cloud Status (`CLS05A-HIGH-01`):** `supabase functions list --remote=odfnltinkpjwsafvjbon` -> **`{"functions": []}` (`0 / 3` deployed)**.
- **Local Function Inventory (`7` files across `3` functions):**
  - [request-account-deletion](file:///C:/Projects/LocalExchange/supabase/functions/request-account-deletion/index.ts) (`handler.ts`, `handler_test.ts`): Requires `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`; user JWT checked via `auth.getUser`; calls `request_account_deletion` as user then `auth.admin.deleteUser` + `complete_account_deletion_auth_cleanup` as `service_role`.
  - [reconcile-account-deletions](file:///C:/Projects/LocalExchange/supabase/functions/reconcile-account-deletions/index.ts) (`handler.ts`, `handler_test.ts`): Requires `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`; constant-time service-role bearer auth; distributed lease (`15–900s`).
  - [expire-stale-allocations](file:///C:/Projects/LocalExchange/supabase/functions/expire-stale-allocations/index.ts): Service-role bearer auth calling `expire_stale_lifecycle_records()`.
- **Missing Operational Functions (Product Gap):** No Edge Function exists for sending push notifications (`dispatch-notifications` from `public.notification_events`), Indian Send SMS Auth Hook, or Stage 5 LiveKit token minting.

---

## 7. GitHub Actions & CI/CD Readiness

- **Workflow Inventory (`.github/workflows/`):** Only [reconcile_account_deletions.yml](file:///C:/Projects/LocalExchange/.github/workflows/reconcile_account_deletions.yml) exists (`cron: '*/5 * * * *'` + `workflow_dispatch`, `permissions: contents: read`, `cancel-in-progress: false`, redacted `jq` metric output).
- **Readiness Gaps (`CLS05A-HIGH-03`):**
  - Cannot succeed until `reconcile-account-deletions` is deployed to Cloud and GitHub repository secrets `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are provisioned (live `workflow_dispatch` test remains unexecuted).
  - **Zero CI quality/security workflows exist** to automatically run `flutter analyze`, `flutter test -j 1`, `deno test` (`handler_test.ts`), or SQL migration lint on pull requests / pushes to `main`.

---

## 8. Cron Jobs & Background Automation

- **Cloud `pg_cron` Status (Verified Live `2026-12-27T05:59Z–06:00Z`):**
  - `jobid = 1` (`lex_expire_stale_lifecycle_records`, `* * * * *`, `active = true`): Recent runs at `05:54Z` through `05:59Z` all recorded `status = succeeded` (~`6–24 ms`).
  - `jobid = 2` (`lex_cleanup_expired_idempotency_keys`, `0 * * * *`, `active = true`): Recent runs at `04:00Z`, `05:00Z`, and `06:00Z` all recorded `status = succeeded` (~`6–20 ms`).
- **Gaps:** No `pg_cron` failure alerting exists (`CLS05A-HIGH-05`), `vault.secrets` = `0` (`invoke_account_deletion_reconcile_edge_worker` optional DB bridge unused), and GitHub Actions deletion reconciliation (`*/5 * * * *`) is inactive pending Edge deployment + secrets (`CLS05A-HIGH-03`).

---

## 9. Flutter Static Analysis, Tests & Android Release Status

| Check | Executed / Observed Status | Details |
|---|---|---|
| `flutter analyze --no-pub` (`2026-12-27`) | **PASS (`EXIT=0`)** | `No issues found! (ran in 138.7s)` across `120` `lib/*.dart` files and `43` `test/*_test.dart` files. |
| `flutter test --no-pub` (`43` test files) | **BLOCKED IN SHELL / PRIOR M3 RECORD** | In the active proxy shell (`HTTP_PROXY`/`HTTPS_PROXY` set, `NO_PROXY` unset), prior session `flutter test` failed to attach test VM sockets (`WebSocketException ... HTTP 403` on `127.0.0.1`). Historical Milestone 3 run (`2026-12-26`, unchanged Dart/test code) passed `237 / 237` (`-j 1`, `0` skipped) with `NO_PROXY=127.0.0.1,localhost`. Re-verification in clean CI / non-proxied shell is required (`CLS05A-HIGH-04`). |
| Edge `Deno.test` (`8` cases) | **NOT EXECUTED (`deno` absent)** | `DENO_PRESENT=False` on host (`NBW-02` still open). |
| Environment Config Files | **`env.prod.local.json` ABSENT** | `env.cloud.local.json`, `env.staging.local.json`, `env.dev.local.json` exist; `env.prod.local.json` = `False`. [env_config.dart](file:///C:/Projects/LocalExchange/lib/app/config/env_config.dart) strictly enforces HTTPS + explicit `APP_ENV` + no `sb_secret_`/`service_role` in release builds. |
| Android Signing & Release APK/AAB | **PARTIALLY CONFIGURED / UNVERIFIED** | [build.gradle.kts](file:///C:/Projects/LocalExchange/android/app/build.gradle.kts) enforces R8 + release signing guard; `android\key.properties` defines `storeFile,storePassword,keyAlias,keyPassword,MAPS_API_KEY` (no separate `MAPS_API_KEY_RELEASE`). Per [stage4_46_m7_1_1_android_upload_signing_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_46_m7_1_1_android_upload_signing_report.md), keystore fingerprints (`keytool -list -v`), signed APK/AAB build, `apksigner` checks, Google Cloud Maps key SHA-256 restrictions, and physical device verification remain unverified. |

---

## 10. Monitoring, Logging & Incident-Response Readiness

- **Implemented Foundations:**
  - [app_logger.dart](file:///C:/Projects/LocalExchange/lib/core/logging/app_logger.dart): Strict `kDebugMode`-only output + regex redaction of JWTs, Bearer headers, API keys, OTPs, and phone numbers.
  - Database `public.audit_logs` (`21` rows) + immutable triggers; `cron.job_run_details` history; `EnvConfig.isDiagnosticsEnabled` disabled in release/prod; [moderator_provisioning_and_revocation_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/moderator_provisioning_and_revocation_runbook.md) & [stage4_cls04_phase3b_recovery_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase3b_recovery_runbook.md).
- **Critical Operational Gaps (`CLS05A-HIGH-05`):**
  - Zero production mobile crash/error reporting (no Crashlytics/Sentry) — runtime exceptions in release APKs are silently dropped (`kDebugMode` gated).
  - Zero automated alerts on Supabase Auth SMS failures (`422 sms_send_failed`), `pg_cron` job errors, Edge deletion `207`/`5xx` counts, or anomalous dispute/report bursts.
  - `public.notification_events` (`7` queued rows) and `public.device_tokens` (`0` rows) have no FCM/APNs dispatcher or in-app inbox.
  - No unified production incident-response & escalation playbook exists covering live SMS outage, abusive account/moderator compromise, or push-outage response.

---

## 11. Consolidated Findings Register (Classified)

### Critical

#### `CLS05A-CRIT-01` — Supabase Cloud PITR Disabled & No Post-CLS-04 Backup Snapshot
- **Description:** Live Supabase Cloud project `odfnltinkpjwsafvjbon` has Point-in-Time Recovery (PITR) and automated managed backups disabled, and the latest verified local backup precedes migrations `#31`–`#44`.
- **Evidence:** `supabase backups list` returns `{"walg_enabled":true,"pitr_enabled":false,"backups":[]}`; `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350` was captured at baseline `#30` (`2026-12-26T09:13Z`) before Phase 5B pushed `#31`–`#44`.
- **Risk:** Inability to perform low-RPO point-in-time recovery across production `auth`, `public`, and audit/dispute data after an incident or bad operational change.
- **Recommended Remediation:** Enable Supabase Cloud PITR / managed backups, take a fresh verified post-`#44` snapshot outside Git, and confirm clean isolated restore compatibility (`pg_default_acl` + `storage-api` checklist).
- **Dependencies:** Supabase Cloud project plan upgrade / owner dashboard access (and DB password if `-Fc` `pg_dump` is used).
- **Explicit Authorization Required:** **Yes** (`true`).

### High

#### `CLS05A-HIGH-01` — Zero Edge Functions Deployed (`0 / 3`) on Cloud
- **Description:** All three repository Edge Functions (`request-account-deletion`, `reconcile-account-deletions`, `expire-stale-allocations`) exist only in local source and are absent on `odfnltinkpjwsafvjbon`.
- **Evidence:** `supabase functions list --remote=odfnltinkpjwsafvjbon` returned `{"functions":[]}`; [account_deletion_repository.dart](file:///C:/Projects/LocalExchange/lib/features/identity/data/account_deletion_repository.dart) invokes `request-account-deletion`.
- **Risk:** Self-service account deletion fails live on Cloud, leaving CLS-02 Part 1 deletion/reconciliation non-functional in production.
- **Recommended Remediation:** Run `deno test` gate cleanly (`CLS05A-HIGH-04`), deploy all `3` Edge Functions to `odfnltinkpjwsafvjbon` with required Edge secrets (`SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`), and smoke-test authorized vs unauthorized calls.
- **Dependencies:** Passing Deno CI tests (`CLS05A-HIGH-04`), Cloud secrets, owner deployment approval.
- **Explicit Authorization Required:** **Yes** (`true`).

#### `CLS05A-HIGH-02` — Production Indian Phone OTP (`+91`) Unverified & Live Remote `test_otp` Bypass Active
- **Description:** Live `+91` SMS delivery via Supabase Auth + Twilio + Indian carriers has not been verified on a physical device; Cloud Auth still holds `2` active `test_otp` overrides and a `http://localhost:3000` `site_url`.
- **Evidence:** `supabase config diff` confirms `2` `remote_only` `auth.sms.test_otp` entries, `auth.site_url = http://localhost:3000`, and Twilio SIDs configured; [stage4_47_real_otp_delivery_verification_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_47_real_otp_delivery_verification_report.md) documents Twilio Trial + US `+1` sender and `BLOCKED` live test.
- **Risk:** Production Indian mobile users may hit carrier/DLT/trial blocks on OTP signup; static `test_otp` bypasses on production pose an authentication bypass risk if retained into GA.
- **Recommended Remediation:** Provision TRAI DLT compliant Indian SMS routing (or Send SMS Auth Hook), verify real OTP delivery on a physical Android device, delete all `auth.sms.test_otp` entries from Cloud Auth, and set HTTPS production `auth.site_url`.
- **Dependencies:** Twilio/SMS vendor TRAI DLT onboarding, Cloud Auth dashboard access, physical Android APK test.
- **Explicit Authorization Required:** **Yes** (`true`).

#### `CLS05A-HIGH-03` — GitHub Actions Deletion Scheduler Inactive & Missing CI Quality/Security Workflows
- **Description:** `.github/workflows/reconcile_account_deletions.yml` cannot operate until Edge Functions and GitHub repository secrets are configured, and zero CI workflows execute automated Flutter, Deno, or SQL checks.
- **Evidence:** `.github/workflows/` contains only `reconcile_account_deletions.yml` (`1` file); `0` Edge Functions on Cloud; `vault.secrets = 0` on Cloud.
- **Risk:** Account-deletion retention & auth-cleanup recovery jobs never run automatically; code regressions can merge to `main` without automated `flutter analyze`, `flutter test`, or `deno test` gates.
- **Recommended Remediation:** Set GitHub Actions secrets (`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`) after deploying `reconcile-account-deletions`, verify a manual `workflow_dispatch` `200 ok: true` run, and add CI workflows for Flutter (`analyze` + `test -j 1`) and Deno (`handler_test.ts`).
- **Dependencies:** `CLS05A-HIGH-01`, GitHub repository admin permissions.
- **Explicit Authorization Required:** **Yes** (`true`).

#### `CLS05A-HIGH-04` — Unexecuted Deno Unit Tests, Proxy-Blocked Host `flutter test`, Missing `env.prod.local.json`, & Unverified Signed Release APK/AAB
- **Description:** Although `flutter analyze --no-pub` passed (`0` issues), `8` Deno unit tests did not run (`deno` absent), host `flutter test` failed to bind VM WebSockets (`HTTP 403`) under shell proxy settings, `env.prod.local.json` does not exist, and signed release APK/AAB + `MAPS_API_KEY_RELEASE` remain unverified end-to-end.
- **Evidence:** `DENO_PRESENT=False`; prior session `flutter test` exited `1` (`WebSocketException HTTP 403` on `127.0.0.1` across `43/43` files); `Test-Path env.prod.local.json = False`; `android\key.properties` lacks separate `MAPS_API_KEY_RELEASE`; [stage4_46_m7_1_1_android_upload_signing_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_46_m7_1_1_android_upload_signing_report.md) closed `BLOCKED`.
- **Risk:** Unverified Edge Function TypeScript behavior, unverified release APK signing/R8 runtime behavior, potential Maps key over-exposure without release SHA-256 restriction, and missing production `--dart-define-from-file` bundle.
- **Recommended Remediation:** Execute `deno test` and `flutter test --no-pub -j 1` in clean CI / non-proxied shell; verify keystore SHA-1/SHA-256, bind restricted `MAPS_API_KEY_RELEASE`, create non-committed `env.prod.local.json`, build/verify signed `.apk` & `.aab` with `apksigner`, and smoke-test on a physical device.
- **Dependencies:** Clean CI runner, keystore access, Google Cloud Console Maps key restriction, physical Android device.
- **Explicit Authorization Required:** **Yes** (`true`).

#### `CLS05A-HIGH-05` — Missing Production Monitoring, Release Crash Telemetry, Alerting & Push Notification Delivery
- **Description:** Release builds emit zero diagnostic logs (`kDebugMode` only) with no Sentry/Crashlytics reporting, zero automated alerts on Cloud/Auth/cron/Edge errors, no notification dispatcher for `notification_events`, and no unified production incident-response playbook.
- **Evidence:** Zero telemetry/push packages in [pubspec.yaml](file:///C:/Projects/LocalExchange/pubspec.yaml); `lib/` search confirms zero crash/analytics/FCM wiring; `notification_events = 7`, `device_tokens = 0` on live Cloud.
- **Risk:** Silent failures in production OTP, background jobs, deletion reconciliation, and crashes; matched peers miss critical chat/request/dispute updates when backgrounded.
- **Recommended Remediation:** Enable Supabase log monitoring & alerts (`422 sms_send_failed`, `5xx`, `cron` failures), integrate privacy-safe crash reporting, write a production incident-response playbook, and build `device_tokens` + `dispatch-notifications` FCM delivery.
- **Dependencies:** Monitoring service selection, Firebase/FCM config, DPDP privacy review.
- **Explicit Authorization Required:** **Yes** (`true`).

### Medium

#### `CLS05A-MEDIUM-01` — Cloud Auth Hardening & Staff Provisioning Incomplete (`leaked_password_protection`, `localhost` Site URL, `graphql_public`, 0 Staff MFA)
- **Description:** Cloud Auth has Leaked Password Protection disabled (`WARN`), `auth.site_url` set to `http://localhost:3000`, `graphql_public` exposed in `api.schemas`, and zero onboarded/TOTP-enrolled staff (`admins=0`, `moderators=0`, `auth_mfa_factors=0`).
- **Evidence:** `supabase config diff`, `cls05a_cloud_snapshot`, and Phase 4A live advisor report.
- **Risk:** Weakens staff auth defense-in-depth, exposes unneeded GraphQL schema metadata, and leaves dispute/user-report moderation unstaffed at launch.
- **Recommended Remediation:** Enable Leaked Password Protection, configure production HTTPS `site_url`, trim unused `graphql_public` from `api.schemas`, and onboard verified staff + enroll TOTP MFA per [moderator_provisioning_and_revocation_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/moderator_provisioning_and_revocation_runbook.md).
- **Dependencies:** Cloud Dashboard access and verified staff institutional emails.
- **Explicit Authorization Required:** **Yes** (`true`).

#### `CLS05A-MEDIUM-02` — Residual Direct `SELECT` RLS on `public.user_reports`, Unused `INSERT` Policy Object & `auth_rls_initplan` Performance Warning
- **Description:** `public.user_reports` retains direct `authenticated` `SELECT` RLS (`user_reports_select_reporter_or_mod`) and an obsolete `user_reports_insert_reporter` policy despite revoked `INSERT` privilege, while `platform_users_select_own` lacks `(SELECT auth.uid())`.
- **Evidence:** Live Cloud `pg_policies` query (`CLS-04` closure check) and Phase 4A `auth_rls_initplan` advisor `WARN`.
- **Risk:** Direct PostgREST `SELECT` bypasses RPC-projected report access for callers' own rows (AAL2 still enforced for admins), and un-wrapped `auth.uid()` adds per-row plan overhead at scale.
- **Recommended Remediation:** Ship additive Migration `#45` wrapping `(SELECT auth.uid())` on `platform_users_select_own`, dropping unused `user_reports_insert_reporter`, and reviewing revocation of direct `user_reports` client `SELECT` if redundant with RPCs.
- **Dependencies:** Local PG17 test suite verification + Cloud migration approval.
- **Explicit Authorization Required:** **Yes** (`true`).

### Low

#### `CLS05A-LOW-01` — Synthetic Staging Rows in `odfnltinkpjwsafvjbon`, Pre-Launch Advisor `INFO`s, and `1.0.0+1` Release Versioning
- **Description:** `odfnltinkpjwsafvjbon` holds staging test records (`6` auth users, `4` platform users, `7` notification events, `21` audit logs) and `49` pre-launch `INFO` advisor notices (`28` unindexed FKs, `21` unused indexes); [pubspec.yaml](file:///C:/Projects/LocalExchange/pubspec.yaml) remains at `version: 1.0.0+1` (and Supabase CLI is `v3.6.0` vs `v3.8.0`).
- **Evidence:** `cls05a_cloud_snapshot`, Phase 4A review, and `pubspec.yaml:L19`.
- **Risk:** Risk of mixing synthetic test rows with live customer data if `odfnltinkpjwsafvjbon` serves production directly rather than isolating a dedicated prod project.
- **Recommended Remediation:** Separate staging (`odfnltinkpjwsafvjbon`) from a dedicated production project or cleanly purge synthetic rows pre-launch; set explicit release `versionName` + `versionCode` increment process.
- **Dependencies:** Environment topology decision (dedicated prod project vs clean staging promotion).
- **Explicit Authorization Required:** **Yes** (`true`).

### Info

#### `CLS05A-INFO-01` — Core Database Security Posture, Cron Execution & CLS-04 Git Closure Verified Healthy
- **Description:** Core database hardening (`44/44` migrations, `29/29` RLS, `97/97` pinned `SECURITY DEFINER`, `14/14` RPC contracts, `0` blocking queries, `2/2` succeeding `pg_cron` jobs) and GitHub synchronization (`main` @ `acb03101` on `C:\Projects\LocalExchange`) are verified healthy.
- **Evidence:** Live Cloud query `2026-12-27T05:59Z–06:00Z`, `migration list --remote`, `git ls-remote`, and `flutter analyze --no-pub` (`EXIT=0`).
- **Risk:** None on database baseline (only ensure future Antigravity sessions open `C:\Projects\LocalExchange` directly rather than the OneDrive folder).
- **Recommended Remediation:** Open fresh Antigravity sessions directly in `C:\Projects\LocalExchange` for CLS-05B work.
- **Dependencies:** None.
- **Explicit Authorization Required:** **No** (`false`).

---

## Recommended CLS-05B Priorities (In Order)

1. **P0 — Resilience & Environment Hygiene (`CLS05A-CRIT-01`, `CLS05A-LOW-01`):** Decide staging vs dedicated production project topology, enable Cloud PITR + automated backups, and capture a verified post-`#44` Cloud snapshot.
2. **P0 — CI Gate & Edge Deployment (`CLS05A-HIGH-01`, `CLS05A-HIGH-03`, `CLS05A-HIGH-04`):** Execute `deno test` (`8/8`) and `flutter test -j 1` (`43` files) in a clean non-proxied CI runner, deploy all `3` Edge Functions with Cloud secrets, and configure + verify `.github/workflows/reconcile_account_deletions.yml`.
3. **P0 — Production SMS & Auth Hardening (`CLS05A-HIGH-02`, `CLS05A-MEDIUM-01`):** Configure Indian TRAI DLT SMS routing / Send SMS Hook, verify real `+91` OTP delivery on physical device, strip remote `test_otp` overrides, set HTTPS `auth.site_url`, enable Leaked Password Protection, and onboard initial verified staff + TOTP AAL2 factors.
4. **P0 — Signed Android Release & Physical Device E2E (`CLS05A-HIGH-04`):** Separate restricted `MAPS_API_KEY_RELEASE`, build & verify signed release `.apk`/`.aab` with production `--dart-define-from-file` config, and complete end-to-end device testing.
5. **P1 — Monitoring, Alerting, Push & DB Hygiene (`CLS05A-HIGH-05`, `CLS05A-MEDIUM-02`):** Implement log alerts + release crash reporting + incident playbook + `dispatch-notifications` FCM pipeline + optional Migration `#45` RLS/advisor polish.

---

## Verification Results (Live Read-Only Checks Executed During CLS-05A)

| Check | Outcome | Exact Details |
|---|---|---|
| `git -C C:\Projects\LocalExchange` + `git ls-remote` | **PASS** | Branch `main`, clean working tree, local `HEAD = acb0310109c4c63c6af8692367476bc6fa196119` == live GitHub `refs/heads/main`. |
| `supabase projects list` + `migration list --remote` | **PASS** | `odfnltinkpjwsafvjbon` `ACTIVE_HEALTHY`, PG `17.12.0.002`, `44/44` migrations applied, `0` pending, `0` drift. |
| `supabase db query --remote --read-only` (`cls05a_cloud_snapshot` + `cron_job2_check`) | **PASS** | `29/29` RLS, `97` SecDef (`0` unpinned), `vault.secrets=0`, `jobid=1` & `jobid=2` active and succeeding through `2026-12-27T06:00Z`, `admins=0`, `moderators=0`, `auth_mfa_factors=0`. |
| `supabase functions list` / `backups list` / `config diff` / `inspect db blocking` | **PASS (Gaps Confirmed)** | `functions=[]` (`0/3`), `pitr_enabled=false` & `backups=[]`, `17` config diffs (`2` remote `test_otp`, `http://localhost:3000`, `graphql_public`), `0` blocking queries. |
| Backup Checksums (`localexchange_cloud_pre_cls04_20261226_091350`) | **PASS (Pre-CLS-04)** | All `4` backup files readable with exact matching SHA-256 checksums (`roles.sql`, `schema.sql`, `data.sql`, `platform_excluded_metadata.json`). |
| `flutter analyze --no-pub` | **PASS (`EXIT=0`)** | `No issues found! (ran in 138.7s)` across `lib/` and `test/`. |
| `deno --version` & Host `flutter test` | **UNEXECUTED / BLOCKED IN SHELL** | `deno` absent (`DENO_PRESENT=False`); host `flutter test` blocked in proxied shell (`WebSocketException HTTP 403`, prior M3 baseline `237/237` with `NO_PROXY=127.0.0.1,localhost`). |

---

## Exact Deliverables Created

- [cls05a_production_baseline_audit.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05a_production_baseline_audit.md)
- [cls05a_findings_summary.json](file:///C:/Projects/LocalExchange/docs/stage5/cls05a_findings_summary.json)
