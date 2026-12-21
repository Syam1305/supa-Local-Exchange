# LocalExchange — Stage 4.45 M7: Production Readiness & Cloud Deployment Audit

**Date:** 2026-12-16  
**Workspace:** `C:\Projects\LocalExchange`  
**Git Branch / HEAD:** `main` @ `4874f3c4e004257d938a66eba182c94e96ad567a`  
**Local Environment Verified:** PostgreSQL `15.20`, Supabase CLI `3.6.0`, GoTrue `v2.199.0`, Kong `2.8.1`, PostgREST `16.6`, Flutter `3.44.8`, Dart `3.12.2`  
**Cloud Project Verified (Read-Only):** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `ap-south-1` · PostgreSQL `17.12` · `24` applied migrations)  
**Cloud Modification Confirmation:** **ZERO Cloud modifications performed.** No migrations pushed, no Cloud SQL writes/DDL, no Auth/MFA changes, and no Cloud roles or users modified.

---

## 1. Executive Summary

An independent, read-only production-readiness and Cloud-deployment audit was conducted across the LocalExchange repository, local Supabase/PostgreSQL `15.20` stack, live Supabase Cloud project `odfnltinkpjwsafvjbon` (read-only), and Flutter Android/iOS release configuration.

- **Database & Moderation Security Architecture (Local):** Strong. All `26 / 26` local `public` tables enforce RLS, `0` `SECURITY DEFINER` functions lack pinned `search_path`, `0` tables grant `anon`/`PUBLIC` privileges, and only `health_ping` is executable by `anon`. M1, M2, M6-A, M6-B, M6-C, and M6-D close AAL2 enforcement, assignment-scoped RLS, immutable audit/assignment logs, stale-claim recovery, message truncation metadata, and live GoTrue TOTP verification (`8 / 8` SQL regression suites and `152 / 152` Flutter tests pass).
- **Cloud Schema Drift:** Live Cloud (`24` migrations through `20261210160000`) is **5 migrations behind** local (`29` migrations through `20261216170000`). Cloud currently retains `15` pre-M1 blanket `is_moderator_or_admin()` RLS policies and pre-M1 `is_moderator_or_admin()` without `aal2` enforcement (mitigated temporarily because Cloud currently has `0` moderator/admin accounts).
- **Release & Operational Blockers:** Android release signing credentials (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`) are absent from `android/key.properties` (only `MAPS_API_KEY` is present), R8 release build verification has not been executed, Cloud GoTrue TOTP MFA settings and production SMS/TRAI DLT settings are unverified, `EnvConfig.validateSupabaseConfig()` does not block `http://` in release/production builds, and all Stage 4.39–4.45 work remains uncommitted locally.

---

## 2. Overall Readiness Verdict & Category Matrix

**Overall Production-Readiness Verdict:** **`NOT READY`** *(for full production release and Cloud moderator operations; controlled Cloud migration deployment of M1–M6-C is **`READY WITH CONDITIONS`**)*

| Audit Category | Classification | Summary Basis |
|---|---|---|
| Repository & Git Integrity | **READY WITH CONDITIONS** | Zero secrets committed/tracked; `.gitignore` covers env/keystores; `51` uncommitted workspace paths (`26` modified, `25` untracked groups) remain uncommitted on `main` |
| Local Database & Moderation Security (M1–M6-D) | **READY** | `29` ordered migrations, `26 / 26` RLS tables, `8 / 8` SQL suites pass, live GoTrue TOTP + PostgREST `aal2` verified |
| Migration Integrity & Cloud Parity | **READY WITH CONDITIONS** | Clean 24-vs-29 linear diff (`5` additive/remediation migrations pending); requires fresh Cloud PG17 backup + `--dry-run` before push |
| PostgreSQL 17 Compatibility | **READY WITH CONDITIONS** | Cloud runs PG `17.12` (`170012`); M1/M6-B include `>= 170000` `REVOKE MAINTAIN` guards, but those branches were not executed on a local PG17 instance |
| Cloud Auth & MFA Readiness | **NOT VERIFIED** | `auth.mfa_factors = 0` on Cloud; GoTrue TOTP flags live in Supabase Dashboard/Auth config (not Postgres), and local `config.toml` does not apply to Cloud |
| Flutter Release & Signing Readiness | **NOT READY** | `android/key.properties` lacks keystore fields (Gradle fails release builds by design); `http://` allowed by `EnvConfig` in prod; R8 build untested; `1.0.0+1` / template label |
| Cloud Live E2E Verification | **NOT VERIFIED** | Participant OTP E2E and AAL2 moderator E2E have not been executed against live Cloud (`0` moderators, `0` disputes on Cloud) |

---

## 3. Workstream A — Repository & Git Integrity Audit

- **Branch & HEAD:** `main` @ `4874f3c4e004257d938a66eba182c94e96ad567a`.
- **Working Tree (`git status --short`):** Preserved intact with pre-existing uncommitted Stage 4.39–4.45 files (`26` modified files + untracked `docs/stage4/`, `lib/core/network/`, `lib/features/moderation/`, `supabase/migrations/` (`20261209154000`–`20261216170000`), `supabase/tests/`, `test/features/moderation/`, `test/security/`).
- **`.gitignore` & Tracked Files Check:**
  - `git ls-files` confirms only [env.example.json](file:///C:/Projects/LocalExchange/env.example.json) (blank placeholders) is tracked; `env.dev.local.json`, `env.cloud.local.json`, `android/key.properties`, `*.jks`, `*.keystore`, `.env*`, and `supabase/.temp/` are untracked/gitignored.
  - Safe secret scan across `lib/`, `test/`, `supabase/`, and `docs/` found `0` live keys/tokens/private keys (`10` pattern matches were strictly validator/redaction/doc strings for `sb_secret_`).
- **Configuration & Backup Integrity:**
  - [config.toml](file:///C:/Projects/LocalExchange/supabase/config.toml) SHA256: `5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E` (M6-D `[auth.mfa]` + `[auth.mfa.totp]` settings intact alongside pre-existing `[auth.sms.test_otp]`).
  - External M6-D backup `C:\LocalExchangeBackups\config.toml.pre_stage4_45_m6_d_20261216_180947.bak` intact with SHA256 `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A`.
  - Pre-Stage-4.44 Cloud backup `C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_44_20261211_072755.dump` (`764,577` bytes) intact.

---

## 4. Workstream B — Migration Reconciliation & Cloud Drift

Verified via `supabase migration list --remote`, `supabase_migrations.schema_migrations` on Cloud (`odfnltinkpjwsafvjbon`), and local `supabase/migrations/` (`29` files, strictly ordered, `0` duplicate versions, `0` Cloud-only migrations).

| # | Migration | Local Status | Cloud Status | Dependency | Risk |
|---|---|---|---|---|---|
| 1 | `202611270001_extensions_and_helpers.sql` | Applied | Applied | Base extensions/helpers | Baseline |
| 2 | `202611270002_identity_and_liquidity_tables.sql` | Applied | Applied | `202611270001` | Baseline |
| 3 | `202611270003_matching_and_coordination_tables.sql` | Applied | Applied | `202611270002` | Baseline |
| 4 | `202611270004_communication_trust_and_ops_tables.sql` | Applied | Applied | `202611270003` | Baseline |
| 5 | `202611270005_security_helpers_and_rls.sql` | Applied | Applied | `202611270004` | Baseline |
| 6 | `202611300001_identity_provisioning_and_profile_rpcs.sql` | Applied | Applied | `202611270005` | Baseline |
| 7 | `202611300002_revoke_authenticated_identity_writes.sql` | Applied | Applied | `202611300001` | Baseline |
| 8 | `202611300003_liquidity_intent_rpcs.sql` | Applied | Applied | `202611300002` | Baseline |
| 9 | `202612020001_intent_discovery_rpc.sql` | Applied | Applied | `202611300003` | Baseline |
| 10 | `202612020002_match_requests_and_allocations.sql` | Applied | Applied | `202612020001` | Baseline |
| 11 | `202612020003_lifecycle_expiry_and_cancel_allocation.sql` | Applied | Applied | `202612020002` | Baseline |
| 12 | `202612020004_phase6_security_and_reputation_fixes.sql` | Applied | Applied | `202612020003` | Baseline |
| 13 | `202612020005_discovery_coarse_zone_coords.sql` | Applied | Applied | `202612020004` | Baseline |
| 14 | `20261205072725_fix_overdue_liquidity_intent_validation.sql` | Applied | Applied | `202612020005` | Baseline |
| 15 | `20261206033449_exchange_session_lifecycle_rpcs.sql` | Applied | Applied | `20261205072725` | Baseline |
| 16 | `20261206082200_fix_location_proposal_ordering.sql` | Applied | Applied | `20261206033449` | Baseline |
| 17 | `20261206102611_harden_notification_events_update_grant.sql` | Applied | Applied | `20261206082200` | Baseline |
| 18 | `20261207100825_enable_postgis_extensions_schema.sql` | Applied | Applied | `20261206102611` | Baseline |
| 19 | `20261207100919_enable_pg_cron.sql` | Applied | Applied | `20261207100825` | Baseline |
| 20 | `20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql` | Applied | Applied | `20261207100919` | Baseline |
| 21 | `20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql` | Applied | Applied | `20261209064322` | Deployed in Stage 4.44 |
| 22 | `20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql` | Applied | Applied | `20261209154000` | Deployed in Stage 4.44 |
| 23 | `20261210150000_stage_4_40_intent_lifecycle_idempotency.sql` | Applied | Applied | `20261209162000` | Deployed in Stage 4.44 |
| 24 | `20261210160000_stage_4_42_idempotency_retention_and_sha256.sql` | Applied | Applied | `20261210150000` | Deployed in Stage 4.44 |
| 25 | `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` | Applied | **Pending** | `20261210160000` | **Medium** (adds AAL2 helpers, `audit_logs` triggers, `disputes` columns, `claim_exchange_dispute`, updates `resolve_exchange_dispute` & 3 policies) |
| 26 | `20261211130000_stage_4_45_m2_moderator_rpcs.sql` | Applied | **Pending** | `20261211120000` | **Low** (adds 4 indexes + 3 read RPCs) |
| 27 | `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` | Applied | **Pending** | `20261211130000` | **Medium** (replaces 13 blanket RLS policies + tightens `resolve_exchange_dispute`) |
| 28 | `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql` | Applied | **Pending** | `20261216150000` | **Low** (new `dispute_assignment_history` table + triggers + 3 `admin_*` RPCs) |
| 29 | `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql` | Applied | **Pending** | `20261216160000` | **Low** (updates `get_moderator_dispute_detail` with `LIMIT 201` truncation probe) |

- **Note on M6-D:** Stage 4.45 M6-D added no database migrations (`config.toml` local TOTP + verification scripts/tests only).

---

## 5. Workstream C — PostgreSQL 17 Compatibility

- **Verified Cloud Version:** `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`server_version_num = 170012`).
- **Extensions on Cloud:** `pg_cron@1.6.4`, `pgcrypto@1.3`, `postgis@3.3.7`, `uuid-ossp@1.1`.
- **Static & Catalog Compatibility Findings Across Pending Migrations (25–29):**
  - **`MAINTAIN` Privilege (PG 17):** M1 (`20261211120000`) on `audit_logs` and M6-B (`20261216160000`) on `dispute_assignment_history` execute `REVOKE MAINTAIN ... FROM PUBLIC, anon, authenticated` guarded by `server_version_num >= 170000`. Note: M6-B runs `REVOKE ALL` then `GRANT SELECT`, and explicitly repeats `REVOKE MAINTAIN` inside the PG17 guard.
  - **`SECURITY DEFINER` & `search_path`:** All new/updated functions in M1, M2, M6-A, M6-B, and M6-C pin `SET search_path = pg_catalog, public, extensions` (or `pg_catalog, public` for trigger functions) and revoke `PUBLIC`/`anon` `EXECUTE`.
  - **PG 17 Replay Gap (`M-03`):** Local `supabase_db_local_exchange` runs PG `15.20`; no local `supabase/postgres:17.12` image (with PostGIS + `pg_cron`) is installed locally. Thus the PG17 `>= 170000` branches in M1 and M6-B were verified statically, not executed locally before Cloud deployment.
  - **Idempotency & Locks:** Row-level `FOR UPDATE` locks (`disputes`, `match_allocations`, `platform_users`) and SHA-256 helpers (`_idempotency_request_hash`, `_idempotency_prepare`, `_idempotency_store`) use identical signatures already deployed and verified on Cloud PG `17.12` in Stage 4.44.

---

## 6. Workstream D — Security Architecture Audit & Findings

### Critical
*None identified.*

### High

#### H-01: Live Cloud Still Runs Pre-M1/M6-A Blanket Moderator RLS Policies Without `aal2` Enforcement
- **Affected Component:** Live Cloud (`odfnltinkpjwsafvjbon`) `public` schema (`pg_policies`, `is_moderator_or_admin()`).
- **Evidence:** Read-only Cloud query confirmed `24` migrations (`20261210160000` latest) and `15` active `SELECT` policies containing `is_moderator_or_admin()` (`appeals`, `audit_logs`, `conversations`, `disputes`, `exchange_sessions`, `intent_status_history`, `liquidity_intents`, `location_proposals`, `match_allocations`, `match_events`, `match_requests`, `platform_users`, `reputation_events`, `user_profiles`, `user_reports`), plus absence of M1/M2/M6-A/M6-B/M6-C functions.
- **Exploit / Failure Scenario:** If any Cloud user were promoted to `moderator`/`admin` before deploying M1–M6-C, they could access moderation without `aal2` and query unrelated intents, profiles, allocations, and audit logs directly via PostgREST.
- **Impact:** High privilege and privacy exposure for Cloud moderation if roles are provisioned prematurely. *(Currently mitigated by `priv_users = 0` on Cloud.)*
- **Recommended Remediation:** Deploy pending migrations `20261211120000` through `20261216170000` before provisioning any Cloud moderator/admin account.
- **New Implementation Stage Required:** No new code stage; requires **Cloud Deployment Gate**.

#### H-02: Android Release Signing Credentials Missing & R8 Release Build Unverified
- **Affected Component:** [android/app/build.gradle.kts](file:///C:/Projects/LocalExchange/android/app/build.gradle.kts#L30-L56,L91-L120), `android/key.properties`.
- **Evidence:** `android/key.properties` defines only `MAPS_API_KEY`; `storeFile`, `storePassword`, `keyAlias`, and `keyPassword` are absent. `gradle.taskGraph.whenReady` throws `GradleException` for `assembleRelease`/`bundleRelease`.
- **Exploit / Failure Scenario:** Release artifact generation fails; additionally, R8 shrinking (`isMinifyEnabled = true`, `isShrinkResources = true`) and [proguard-rules.pro](file:///C:/Projects/LocalExchange/android/app/proguard-rules.pro) have not been tested at runtime against Supabase/Maps/Geolocator reflection.
- **Impact:** Production APK/AAB cannot be built, signed, or store-released.
- **Recommended Remediation:** Provision production Android upload/release keystore outside Git, populate `android/key.properties` (or CI env vars), and execute + smoke-test a release build.
- **New Implementation Stage Required:** Yes — **Release Engineering / Signing Stage**.

#### H-03: Cloud GoTrue TOTP MFA & Production SMS Provider Configuration Unverified
- **Affected Component:** Supabase Cloud Auth (`odfnltinkpjwsafvjbon`).
- **Evidence:** Local M6-D enabled TOTP strictly in local [config.toml](file:///C:/Projects/LocalExchange/supabase/config.toml). Cloud `auth.mfa_factors` currently has `0` rows, and GoTrue MFA flags (`GOTRUE_MFA_TOTP_ENROLL_ENABLED`, `GOTRUE_MFA_TOTP_VERIFY_ENABLED`) and production SMS provider / TRAI DLT / Send SMS Hook settings are not readable via SQL.
- **Exploit / Failure Scenario:** If Cloud TOTP enrollment/verification is disabled, promoted moderators cannot obtain `aal2` JWTs and are permanently gated out of moderation; if production SMS/TRAI DLT is unconfigured, user Phone OTP sign-in fails in production.
- **Impact:** Blocks production authentication and Cloud moderator onboarding.
- **Recommended Remediation:** Verify and enable TOTP MFA and production SMS/DLT configuration in the Supabase Cloud Dashboard, then verify with an explicit non-privileged test probe before provisioning moderators.
- **New Implementation Stage Required:** No code stage; requires **Cloud Auth Configuration Gate**.

### Medium

#### M-01: `EnvConfig.validateSupabaseConfig()` Permits Plain `http://` URLs in Production/Release Builds
- **Affected Component:** [env_config.dart](file:///C:/Projects/LocalExchange/lib/app/config/env_config.dart#L110-L128).
- **Evidence:** `validateSupabaseConfig()` checks `uri.scheme != 'https' && uri.scheme != 'http'`, without rejecting `http` when `isProduction || isReleaseBuild`.
- **Exploit / Failure Scenario:** Misconfigured production `--dart-define` with an `http://` URL passes app startup validation (though Android 9+ default network security blocks cleartext unless overridden).
- **Impact:** Weakens fail-closed transport validation in release/iOS/desktop builds.
- **Recommended Remediation:** Require `uri.scheme == 'https'` whenever `isProduction || isReleaseBuild`.
- **New Implementation Stage Required:** Yes (small hardening patch prior to production release).

#### M-02: Missing Flutter Admin UI for M6-B Reassignment/Recovery & Non-Assigned Admin Detail Gap
- **Affected Component:** [20261216160000](file:///C:/Projects/LocalExchange/supabase/migrations/20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql), [moderator_dispute_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderator_dispute_detail_screen.dart).
- **Evidence:** `admin_list_stale_exchange_disputes`, `admin_reassign_exchange_dispute`, and `admin_recover_stale_exchange_dispute` exist only in SQL; Flutter has no admin reassignment/recovery screen, and an `admin` tapping another moderator's dispute from the queue hits `get_moderator_dispute_detail` -> `Case Access Denied`.
- **Exploit / Failure Scenario:** Operational recovery of a suspended moderator's disputes requires privileged SQL/RPC execution rather than an audited UI workflow.
- **Impact:** Operational friction during moderator offboarding/incidents (not a security bypass).
- **Recommended Remediation:** Either document admin CLI/SQL recovery procedures in the runbook as intentional for MVP or build a dedicated M6-B admin screen in a follow-up stage.
- **New Implementation Stage Required:** Optional for MVP (document or schedule follow-up admin UI stage).

#### M-03: PG 17 `REVOKE MAINTAIN` & M1–M6-C Replay Not Executed Locally on PG 17
- **Affected Component:** [20261211120000](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql), [20261216160000](file:///C:/Projects/LocalExchange/supabase/migrations/20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql).
- **Evidence:** Local Postgres is `15.20`; Cloud is `17.12`. `server_version_num >= 170000` branches were verified statically.
- **Exploit / Failure Scenario:** Low probability of syntax error (`Stage 4.35` used identical `REVOKE MAINTAIN` syntax and deployed cleanly to Cloud PG `17.12`), but exact post-M6-C PG 17 `relacl` state is verified only after Cloud `db push`.
- **Impact:** Must run post-deploy PG 17 `relacl` / `pg_proc` / `pg_policies` check immediately after Cloud push.
- **Recommended Remediation:** Run `supabase db push --dry-run` before deployment and immediately verify `client_maintain_cnt = 0` across all `26` tables on Cloud post-push.
- **New Implementation Stage Required:** No; handled in Cloud Deployment Verification.

#### M-04: Live Cloud Participant OTP & AAL2 Moderator E2E Remain `NOT VERIFIED`
- **Affected Component:** Live Cloud deployment (`odfnltinkpjwsafvjbon`).
- **Evidence:** Cloud currently holds `2` users, `2` intents, `1` allocation, `0` disputes, `0` moderators, `0` MFA factors; no automated Cloud E2E has executed after Stage 4.44 or M1–M6-D.
- **Exploit / Failure Scenario:** Production-only runtime issues (SMS OTP delivery, GoTrue Cloud TOTP, Kong/PostgREST edge headers) could remain undetected until user testing.
- **Impact:** Unverified live Cloud behavior.
- **Recommended Remediation:** Execute controlled two-user participant OTP E2E and dedicated non-participant AAL2 moderator E2E on Cloud after deploying M1–M6-C and enabling Cloud MFA.
- **New Implementation Stage Required:** Post-Deployment Validation Gate.

### Low

- **L-01 (Release Metadata & Staging Config):** `pubspec.yaml` is `1.0.0+1`; [AndroidManifest.xml](file:///C:/Projects/LocalExchange/android/app/src/main/AndroidManifest.xml#L8) sets `android:label="local_exchange"`; [build.gradle.kts](file:///C:/Projects/LocalExchange/android/app/build.gradle.kts#L69) has `// TODO: Specify your own unique Application ID`; `env.cloud.local.json` sets `APP_ENV=staging`; Google Cloud Console package/SHA-1 restrictions on `MAPS_API_KEY` are unverified from repo files. *(Fix before store release.)*
- **L-02 (In-App TOTP Enrollment UI Absent):** [moderator_mfa_gate_view.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/widgets/moderator_mfa_gate_view.dart#L110) only challenges already-enrolled TOTP factors; requires external admin onboarding enrollment before promotion.
- **L-03 (Cold-Start Deep Link & Malformed UUID Mapping):** From M5 `L-03`: cold-starting `/moderation/disputes/<id>` redirects to `/moderation` while capabilities load; non-UUID `disputeId` hits PG `22P02` -> generic `rpc_error`.
- **L-04 (M2 Queue Role Fallback & Optional Idempotency Key + `config.toml` Deprecation):** From M5 `L-01`/`L-04`: `p_idempotency_key DEFAULT NULL` on moderation mutations; `get_moderator_dispute_queue` still has `ELSE 'upi_provider'` (`get_moderator_dispute_detail` updated in M6-C); `supabase/config.toml` logs `WARN: auth.sms.enable_signup is deprecated`.

### Informational

- **I-01 (Unused `expire-stale-allocations` Edge Function & `LIVEKIT_WSS_URL`):** [expire-stale-allocations/index.ts](file:///C:/Projects/LocalExchange/supabase/functions/expire-stale-allocations/index.ts) exists locally (uses exact `Bearer ${serviceRoleKey}` check), while Cloud `pg_cron` already runs `expire_stale_lifecycle_records()` cleanly (`13,107 / 13,107` succeeded); `LIVEKIT_WSS_URL` is read in `EnvConfig` only and not yet wired to any voice-calling UI/repository.
- **I-02 (Uncommitted Workspace State):** All Stage 4.39–4.45 work (`51` status entries) must be reviewed and committed cleanly under change control before release tagging.

---

## 7. Workstream E — Local Database Integrity & Test-Data Provenance

Inspected read-only on `supabase_db_local_exchange` without modifying or deleting any data:

- **Summary Counts:** `26 / 26` tables RLS-enabled, `0` unvalidated foreign keys, `0` orphaned `match_requests`, `0` moderator/admin accounts, `0` `disputes`, `0` `dispute_assignment_history` rows, `4` `liquidity_intents`, `1` `match_allocations`.
- **Provenance of `4` Intents & `1` Allocation:**
  - `2026-12-02 13:14:21 UTC` (`50000` paise, `upi->cash`, Indiranagar, `status='expired'`) and `2026-12-03 05:46:50 UTC` (`88800` paise, `cash->upi`, Madhapur, `status='expired'`) owned by an early `2026-12-02` active `role='user'` dev account.
  - `2026-12-06 07:54:18 UTC` (`50000` paise `cash->upi` and `50000` paise `upi->cash`, Indiranagar, both `status='completed'`) linked to `match_allocations` (`2026-12-06 07:56:29 UTC`, `status='completed'`, `1` completed `exchange_session`, `0` `conversations`, `0` `disputes`), owned by two `2026-12-06` active `role='user'` dev accounts.
  - **Conclusion:** All `4` intents and `1` allocation are legitimate early Stage 2/3 development fixtures predating M1–M6-D by 5–14 days, with zero FK or lifecycle inconsistencies.
- **Synthetic `platform_users` Provenance:** `8` rows from `2026-12-11` (`role='user'`, `account_status='deleted'`) and `26` rows from `2026-12-16` (`role='user'`, `account_status='deleted'`, `banned_until` set) remain soft-deactivated per Runbook §8 because immutable `audit_logs` reference them via `ON DELETE SET NULL`.

---

## 8. Workstream F — Flutter Release Readiness

- **Security Controls Verified:**
  - Zero `service_role` or `sb_secret_` credentials in Flutter; `EnvConfig.isForbiddenSecretKey` explicitly blocks both at startup ([env_config.dart](file:///C:/Projects/LocalExchange/lib/app/config/env_config.dart#L135-L154)).
  - Diagnostics disabled in release and production builds (`!isReleaseBuild && !isProduction`).
  - `AppLogger` wraps `debugPrint` in `kDebugMode` and redacts JWTs, Bearer headers, API keys, OTPs, and phone numbers ([app_logger.dart](file:///C:/Projects/LocalExchange/lib/core/logging/app_logger.dart)).
  - Location is strictly foreground-only (`ACCESS_COARSE_LOCATION`, `ACCESS_FINE_LOCATION` only; no `ACCESS_BACKGROUND_LOCATION`; `NSLocationWhenInUseUsageDescription` in `Info.plist`; `Geolocator` foreground `getCurrentPosition` / `getPositionStream` only for My Location UI).
  - Android backups disabled (`android:allowBackup="false"`, `backup_rules.xml`, `data_extraction_rules.xml` exclude root/file/db/sharedpref/external).
  - Financial model remains strictly non-custodial (integer paise `BIGINT` accounting only).
- **Release Gaps Blocking Store Readiness:**
  - Android release keystore missing (`H-02`); R8/ProGuard build never executed.
  - `EnvConfig` lacks HTTPS-only enforcement in production/release (`M-01`).
  - `android:label="local_exchange"`, `version: 1.0.0+1`, `env.cloud.local.json` has `APP_ENV=staging`, Google Maps API key restrictions unverified (`L-01`).
  - No custom deep-link / App Links intent filters configured in `AndroidManifest.xml`.

---

## 9. Workstream G — Supabase Cloud Readiness (Read-Only Observed)

- **Project Identity:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `ap-south-1` · `PostgreSQL 17.12`).
- **Database Health:** `25 / 25` RLS tables, `pg_cron` jobs healthy (`job 1`: `13,107 / 13,107` succeeded; `job 2`: `126 / 126` succeeded), `users = 2`, `priv_users = 0`, `disputes = 0`, `intents = 2`, `allocations = 1`, `mfa_factors_cnt = 0`.
- **Required Cloud Auth Configuration Changes (Not Executed):**
  1. Enable TOTP MFA enrollment and verification in Supabase Cloud Auth settings (equivalent to `GOTRUE_MFA_TOTP_ENROLL_ENABLED=true`, `GOTRUE_MFA_TOTP_VERIFY_ENABLED=true`, `max_enrolled_factors >= 10`). **Risk if omitted:** Moderators cannot enroll or step up to `aal2`. **Verification:** Enroll and challenge a TOTP factor on a non-privileged test user against Cloud GoTrue and confirm `aal=aal2` in the issued JWT, then clean up.
  2. Confirm production SMS provider credentials, TRAI DLT templates/entity IDs, and rate limits in Cloud Auth before public onboarding.

---

## 10. Workstreams H — Deployment & Rollback Plan

### 10.1 Pre-Deployment Prerequisites
1. Commit/tag the audited code and migrations on `main` (resolving `I-02`).
2. Take a fresh `pg_dump --format=custom` backup of Cloud `odfnltinkpjwsafvjbon` (PG `17.12`) and verify `pg_restore --list` exit `0`.
3. Run `supabase migration list --remote` (confirm exact `24` applied + `5` pending) and `supabase db push --dry-run` (confirm `0` unintended edits/seeds/roles).
4. Confirm Cloud `pg_cron` jobs `1` & `2` have `0` failures and check active connections/locks.
5. Verify Cloud Auth TOTP MFA is enabled **before** any moderator promotion.

### 10.2 Pending Migration Deployment Sequence (`supabase db push --remote`)

| Order | Filename | Dependencies | Purpose | Est. Duration | Locking Implications | Data Impact | Rollback Feasibility | Post-Deploy Verification |
|---|---|---|---|---|---|---|---|---|
| 1 | `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` | `20261210160000` | `_current_jwt_aal`, `aal2` helpers, `audit_logs` immutability triggers + `REVOKE MAINTAIN`, `disputes.assigned_moderator_id`/`claimed_at`, `claim_exchange_dispute`, tightened `messages`/`location_proposals`/`platform_users` policies, hardened `resolve_exchange_dispute` | `< 2s` | Brief `ACCESS EXCLUSIVE` on `disputes` (add nullable columns) & `audit_logs` (triggers); `CREATE INDEX` (non-concurrent) on `disputes` (`0` rows on Cloud) | None (adds nullable columns only) | **Forward-fix preferred** (dropping `assigned_moderator_id` loses claim state once live) | Verify `pg_proc` (`aal2` helpers + `claim_exchange_dispute`), `audit_logs` triggers & PG17 `REVOKE MAINTAIN` |
| 2 | `20261211130000_stage_4_45_m2_moderator_rpcs.sql` | `20261211120000` | 4 queue/timeline/message indexes + `get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail` | `< 2s` | Share lock on `disputes`/`match_events`/`messages` for `CREATE INDEX` (near-instant while tables empty/tiny) | None | Safe forward/drop of new functions & indexes if unused | Verify `pg_proc` (`SECURITY DEFINER`, `search_path`, `authenticated`-only `EXECUTE`) |
| 3 | `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` | `20261211130000` | 3 assignment helpers, replaces 13 blanket RLS `SELECT` policies, hardens `resolve_exchange_dispute` ownership/anti-enumeration | `< 2s` | Brief metadata locks replacing policies & function | None | **Forward-fix only** (reverting policies re-opens `H-01` blanket access) | Query `pg_policies` confirming `0` blanket `is_moderator_or_admin()` policies |
| 4 | `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql` | `20261216150000` | Creates append-only `dispute_assignment_history` + triggers + PG17 `REVOKE MAINTAIN` + `is_admin_non_self_for_dispute` + 3 `admin_*` RPCs | `< 2s` | New table creation only (zero locks on existing tables except FK metadata) | None | Reversible only while `dispute_assignment_history` is empty; otherwise **forward-fix** | Verify `26/26` RLS, `client_maintain_cnt = 0` across all `26` tables, and `admin_*` grants |
| 5 | `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql` | `20261216160000` | Updates `get_moderator_dispute_detail` (`LIMIT 201` probe + `messages_truncated`, `messages_limit`, `returned_message_count`) | `< 1s` | Function replace only (`0` table locks) | None | Safe `CREATE OR REPLACE` forward fix | Verify `get_moderator_dispute_detail` body/grants & `schema_migrations = 29` |

### 10.3 Rollback Strategy
- **Non-Reversible / Forward-Fix Principle:** Never run destructive `DROP TABLE` / `supabase db reset` on production. Because `20261211120000` (M1), `20261216150000` (M6-A), and `20261216160000` (M6-B) harden security boundaries and add audit/assignment tables, rollback after live traffic must use **forward-fix migrations** or full point-in-time / pre-deploy `pg_restore` within an agreed maintenance window.

### 10.4 Post-Deployment Verification & Separated Approval Gates
- **Post-Deploy Checks:** Confirm `29` migrations in `schema_migrations`; `26 / 26` RLS enabled; `client_maintain_cnt = 0` across all `26` tables on PG `17.12`; `0` unsafe `SECURITY DEFINER`; `anon` REST probes return `401`/`404`; Cloud Auth TOTP enrollment + `aal2` JWT minting verified; interactive participant OTP E2E + dedicated non-participant moderator AAL2 E2E executed; `cron.job_run_details` monitored.
- **Separated Approval Gates (none granted by completing M7):**
  1. **Gate 1 — Read-Only Audit Approval:** Review and accept this M7 report.
  2. **Gate 2 — Local Fixes Approval:** Remediate `H-02` (keystore/R8), `M-01` (prod HTTPS check), `L-01` (`APP_ENV=production`, app label, version, Maps key restriction audit), and commit clean working tree.
  3. **Gate 3 — Cloud Configuration Approval:** Enable/verify Cloud Auth TOTP MFA & production SMS/TRAI DLT settings.
  4. **Gate 4 — Cloud Migration Deployment Approval:** Backup Cloud DB + push migrations 25–29 + run PG 17 post-deploy checks + Cloud E2E.
  5. **Gate 5 — Production Release Approval:** Build signed R8 release APK/AAB, verify on physical devices, and authorize rollout.

---

## 11. Workstream I — M7 Local Regression Verification Results

All checks executed non-destructively during M7 with zero source/config edits:

| Check | Result | Scope & Observed Output |
|---|---|---|
| `flutter analyze` | **PASS** | `No issues found!` (`16.2s`) |
| `flutter test --no-pub -r compact --timeout 30s` | **PASS** | `152 / 152` passed (`0` failures, `0` skips; run with `NO_PROXY=127.0.0.1,localhost`) |
| `verify_stage4_45_m6_c_detail_truncation_metadata.sql` | **PASS** | `ROLLBACK` (`ON_ERROR_STOP=1`) |
| `verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql` | **PASS** | `ROLLBACK` (`ON_ERROR_STOP=1`) |
| `verify_stage4_45_m6_a_authorization_remediation.sql` | **PASS** | `ROLLBACK` (`ON_ERROR_STOP=1`) |
| `verify_stage4_45_m1_moderator_hardening.sql` | **PASS** | `ROLLBACK` (`ON_ERROR_STOP=1`) |
| `verify_stage4_45_m2_moderator_rpcs.sql` | **PASS** | `ROLLBACK` (`ON_ERROR_STOP=1`) |
| `verify_stage4_39_batch2_disputes.sql` | **PASS** | `ROLLBACK` (`ON_ERROR_STOP=1`) |
| `verify_stage4_35_hardening.sql` | **PASS** | `ROLLBACK` (`ON_ERROR_STOP=1`) |
| `verify_stage4_42_idempotency_retention.sql` | **PASS** | `ROLLBACK` (`ON_ERROR_STOP=1`) |
| `git --no-pager diff --check` | **PASS** | Exit `0` |
| Migration Filename & Order Check | **PASS** | `29` files, strictly ordered (`ORDERED=True`), unique versions (`UNIQUE_VERSIONS=True`) |
| Secret Scan (`lib/`, `test/`, `supabase/`, `docs/`) | **PASS** | `0` live secrets (`10` benign validator/redaction/doc matches) |
| Config & Backup Integrity | **PASS** | `supabase/config.toml` (`5D05...41E`) and M6-D backup (`2615...18A`) unchanged |

---

## 12. Unverified Assumptions & Final Safety Confirmation

- **Unverified Assumptions:** Cloud Auth TOTP MFA flags, Cloud SMS/TRAI DLT production delivery, Cloud Edge Function deployment state, Google Cloud Console Maps API key restrictions, R8 runtime reflection behavior, iOS Xcode release archive/signing, and live Cloud participant/moderator E2E flows could not be verified under read-only/local constraints.
- **Explicit Cloud & Tree Safety Confirmation:** During M7, zero migrations were pushed, zero Cloud SQL writes/DDL were executed, zero Cloud Auth or role settings were modified, zero source/config files were edited, zero Git commits/pushes/resets occurred, and zero database rows/backups/containers were deleted.
