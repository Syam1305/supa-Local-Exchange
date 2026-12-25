# LocalExchange — Stage 4 Pre-Staging Verification
## Phase 3A: Live Integration Environment Preflight

**Audit Date:** 2026-12-23  
**Authoritative Workspace:** `C:\Projects\LocalExchange`  
**Git HEAD:** `d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495`  
**Previous Phase Evidence Reviewed:**
- [stage4_pre_staging_phase1_migration_audit.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_pre_staging_phase1_migration_audit.md) (`READY FOR DISPOSABLE STAGING`)
- [stage4_pre_staging_phase2_postgres17_migration_verification.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_pre_staging_phase2_postgres17_migration_verification.md) (`PASS — READY FOR LIVE STAGING INTEGRATION`)
- [stage4_pre_staging_phase2_execution_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_pre_staging_phase2_execution_matrix.json) (`35/35` migrations, `24/24` SQL suites, PostgREST HTTP & concurrency checks passed)

**Final Verdict:** **`READY FOR STAGING CONFIGURATION`**

---

## 1. Executive Summary & Staging Project Availability

### Does a Separate Dedicated Staging Supabase Project Already Exist?
**No.** Static inspection of workspace environment files and Supabase CLI link metadata confirms that **no dedicated, un-protected staging backend is currently configured**:

1. `env.cloud.local.json` (`239` bytes, gitignored) currently sets `APP_ENV = "staging"` with `https://` `SUPABASE_URL` and a `sb_pub...` publishable/anon key **pointing directly to protected Cloud project `odfnltinkpjwsafvjbon`** (previously migrated through `#30` in Stage 4.9 / 4.11A / 4.12).
2. `supabase/.temp/project-ref` and `supabase/.temp/linked-project.json` (`praasad1305's Project`) are likewise linked to **`odfnltinkpjwsafvjbon`**.
3. `env.dev.local.json` (`133` bytes, gitignored) omits `APP_ENV` (defaulting to `development`) and sets an `http://` RFC1918/local host on port `54321` plus a `sb_pub...` key (not matching `odfnltinkpjwsafvjbon`), aligning with the protected local PG `15.20` stack (`supabase_db_local_exchange` in [supabase/config.toml](file:///C:/Projects/LocalExchange/supabase/config.toml)).
4. No `env.staging.local.json` exists, and `supabase` CLI is not installed on Windows `PATH` (`supabase = False`).

Because **neither `odfnltinkpjwsafvjbon`, `supabase_db_local_exchange` (PG `15.20`), nor native Windows PG `18.4` may be used or modified**, live Flutter-to-PostgREST integration requires **provisioning and targeting a dedicated staging target** (either a fresh full-stack disposable Docker Supabase PG `17.12` stack with Kong + Realtime + GoTrue SMS `test_otp`, or a brand-new separate Cloud staging project) and wiring a dedicated untracked env file without touching `env.cloud.local.json` or `supabase/.temp/`.

---

## 2. Part A — Existing Environment & Tooling Inventory (Sanitized)

No secret values, JWTs, API keys, passwords, or private hostnames were printed or altered.

| Artifact / Tool | Observed State | Staging Suitability |
|---|---|---|
| [env.example.json](file:///C:/Projects/LocalExchange/env.example.json) | Template defining `APP_ENV`, `APP_NAME`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `LIVEKIT_WSS_URL` (`--dart-define-from-file`) | Suitable contract template for a dedicated staging config file |
| `env.cloud.local.json` | Gitignored; `APP_ENV=staging`, `https://`, points to protected `odfnltinkpjwsafvjbon`, `sb_pub...` key | **Do NOT use** (targets protected Cloud project at `30` migrations) |
| `env.dev.local.json` | Gitignored; `APP_ENV` omitted (falls back to `development`), `http://<rfc1918_or_local>:54321`, `sb_pub...` key | **Do NOT reuse as-is** (corresponds to local port `54321` dev stack) |
| [supabase/config.toml](file:///C:/Projects/LocalExchange/supabase/config.toml) | `project_id = "local_exchange"`, `major_version = 15`, ports `54321`/`54322`/`54323`, TOTP + `auth.sms.test_otp` enabled | Reference schema/auth configuration only (`supabase_db_local_exchange` is protected) |
| `supabase/.temp/*` | `project-ref` and `linked-project.json` point to `odfnltinkpjwsafvjbon` | **Blocked for CLI deploy commands** (`supabase db push` must never run here) |
| [.gitignore](file:///C:/Projects/LocalExchange/.gitignore) | Ignores `.env`, `.env.*`, `*.local.json`, `env.*.local.json`, `key.properties`, `supabase/.temp/` | Safely protects any new `env.staging*.local.json` from accidental commit |
| Flutter SDK | Installed at `C:\flutter\bin\flutter.bat` (workspace `pubspec.yaml` targets `supabase_flutter: ^2.18.3`, `flutter_riverpod: ^3.5.0`, `go_router: ^18.1.4`) | **Ready** (`6` Android Virtual Devices present: `Pixel`, `Pixel_3a`, `Pixel_7`, `Pixel_9a`, `Resizable_Experimental`, `Small_Phone`) |
| Docker Desktop & Local Images | Running (`29.9.3`); local image cache includes `postgres:17.12.0.002`, `gotrue:v2.199.0`, `postgrest:v16.6`, `kong:2.8.1`, `realtime:v2.181.0`, `storage-api:v1.103.0`, `edge-runtime:v1.80.0` | **Ready** to launch a dedicated local staging stack without downloading base runtime images |
| Supabase CLI (`supabase`) | Not present in `PATH` (`Get-Command supabase` returned absent) | Non-blocking for Docker `psql` deployment, but required if managing a separate Cloud project via CLI |

---

## 3. Part B — Flutter Configuration Readiness

Inspected [lib/main.dart](file:///C:/Projects/LocalExchange/lib/main.dart), [lib/app/config/env_config.dart](file:///C:/Projects/LocalExchange/lib/app/config/env_config.dart), [lib/services/supabase_bootstrap.dart](file:///C:/Projects/LocalExchange/lib/services/supabase_bootstrap.dart), [lib/features/auth/data/auth_repository.dart](file:///C:/Projects/LocalExchange/lib/features/auth/data/auth_repository.dart), [lib/features/auth/presentation/auth_provider.dart](file:///C:/Projects/LocalExchange/lib/features/auth/presentation/auth_provider.dart), [lib/features/chat/data/chat_repository.dart](file:///C:/Projects/LocalExchange/lib/features/chat/data/chat_repository.dart), [lib/features/moderation/presentation/widgets/moderator_mfa_gate_view.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/widgets/moderator_mfa_gate_view.dart), [lib/features/diagnostics/data/supabase_health_repository.dart](file:///C:/Projects/LocalExchange/lib/features/diagnostics/data/supabase_health_repository.dart), [lib/features/trust/data/trust_repository.dart](file:///C:/Projects/LocalExchange/lib/features/trust/data/trust_repository.dart), and [lib/features/trust/presentation/trust_provider.dart](file:///C:/Projects/LocalExchange/lib/features/trust/presentation/trust_provider.dart):

| Readiness Check | Implementation Finding | Status |
|---|---|---|
| Compile/Launch Environment Injection | `EnvConfig.fromDartDefines()` reads `APP_ENV`, `APP_NAME`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `LIVEKIT_WSS_URL`, and `ALLOWED_SUPABASE_HOSTS` exclusively from `--dart-define` / `--dart-define-from-file`. Zero hardcoded Supabase URLs or keys exist in `lib/`. | **PASS** |
| Bootstrap & Secret-Key Guard | `SupabaseBootstrap.initialize()` rejects `sb_secret_` prefixes and JWTs with `role == 'service_role'` before calling `Supabase.initialize(...)`, handles unconfigured startup gracefully without crashing, and verifies backend connectivity cleanly via `SupabaseHealthRepository.checkHealth()` (`health_ping`). | **PASS** |
| Staging URL / TLS Safeguard (`IMPORTANT`) | `EnvConfig.validateSupabaseConfig()` (lines 161–179) enforces **`scheme == 'https'` AND rejects `_isLocalOrPrivateHost(host)`** whenever `APP_ENV=staging`, `APP_ENV=production`, or `kReleaseMode=true`. Local HTTP URLs (`http://127.0.0.1:<port>`, `http://10.0.2.2:<port>`, RFC1918 LAN IPs) are **only permitted in non-release builds with `APP_ENV=development`**. | **PASS WITH CONSTRAINT** |
| Auth Initialization & Session Lifecycle | `AuthNotifier` listens to `onAuthStateChange` (`signedIn`, `tokenRefreshed`, `userUpdated`, `initialSession`, `mfaChallengeVerified`, `signedOut`), recovers expired sessions with a 7s timeout, and clears invalid sessions cleanly. | **PASS** |
| Authentication Method Constraint | `SupabaseAuthRepository` exposes **Phone OTP only** (`signInWithOtp(phone:, shouldCreateUser: true)` + `verifyOTP(..., type: OtpType.sms)`). No email/password sign-in flow exists in Flutter UI. | **PASS WITH CONSTRAINT** |
| Moderation MFA / AAL2 Support | `ModerationRepository` queries `client.auth.mfa.listFactors()` and calls `challengeAndVerify(...)` for TOTP step-up; `ModeratorMfaGateView` gates `aal1` moderators on UI and RPCs enforce `aal2` on the server. | **PASS** |
| Chat Realtime Subscription | `SupabaseChatRepository.subscribeToConversation()` subscribes strictly to `PostgresChangeEvent.update` on `public.conversations` (`id = eq.<conversationId>`), preserving `public.messages` isolation and RPC-only access. | **PASS** |
| Trust Repository Integration | `SupabaseTrustRepository` uses `bootstrapResult.client`, enforces active session checks before RPC calls, calls exclusively `get_my_blocked_users`, `block_counterparty`, `unblock_counterparty`, `submit_counterparty_report`, and `get_my_submitted_reports`, prevents concurrent duplicate calls, generates UUIDv4 idempotency keys via `Random.secure()`, and maps backend errors cleanly without logging descriptions or secrets. | **PASS** |
| Blocked-Users State Preconditions | `BlockedUsersNotifier.build()` activates loading only when `Auth` is authenticated **and** `identityProvider` is `IdentityProvisioningStatus.ready` with `profileCompleted == true`. Synthetic staging test accounts must therefore have completed profiles. | **PASS** |

**Pointing Flutter Safely Without Code Changes:**  
Flutter can be pointed cleanly at an external dedicated HTTPS staging project using `--dart-define-from-file=<dedicated-staging-file>.json` (`APP_ENV=staging`, optionally with `ALLOWED_SUPABASE_HOSTS=<staging-host>`), **or** at a dedicated local Docker Kong gateway (`http://127.0.0.1:<dedicated-port>` for Windows/Chrome or `http://10.0.2.2:<dedicated-port>` for Android emulator) in debug mode using `--dart-define-from-file=<dedicated-local-staging-file>.json` with `APP_ENV=development` — in both cases requiring **zero Flutter source changes** and never referencing `odfnltinkpjwsafvjbon`.

---

## 4. Part C — Required Staging Backend Capabilities

| Capability | Phase 2 Disposable Result (PG `17.12` + GoTrue + PostgREST) | Full Flutter Live Integration Requirement & Gap |
|---|---|---|
| 1. Supabase Auth / GoTrue | **Verified** (`gotrue:v2.199.0` email signup & TOTP in Phase 2) | **Gap for Flutter UI:** Flutter requires **Phone OTP** (`GOTRUE_SMS_ENABLED=true`, `GOTRUE_SMS_AUTOCONFIRM=true` / `GOTRUE_SMS_TEST_OTP` mapping) so test logins succeed without live SMS/Twilio spend. |
| 2. PostgreSQL `17.12` | **Verified** (`17.12.0.002`, `server_version_num = 170012`) | **Ready** via cached Docker image or separate Supabase Cloud PG `17.12` project; target must preload `pg_cron` in `shared_preload_libraries`. |
| 3. PostgREST + API Gateway (`Kong`) | PostgREST `v16.6` **Verified** (`3000` direct in Phase 2); **Kong NOT launched** | **Missing for Flutter:** `supabase_flutter` expects a unified Supabase gateway URL (`/auth/v1/*`, `/rest/v1/*`, `/realtime/v1/*`) exposed via **Kong (`kong:2.8.1`)** on a dedicated non-conflicting host port (not `54321`) or a dedicated HTTPS staging project. |
| 4. PostGIS | **Verified** (`postgis@3.3.7` in `extensions`) | **Ready** after migrations `#1` and `#18`. |
| 5. Row-Level Security (RLS) | **Verified** (`26/26` tables RLS enabled; `messages` & `user_blocks` direct access revoked) | **Ready** across all `35` migrations. |
| 6. Realtime | `supabase_realtime` publication (`public.conversations` only) **Verified** in PG; **Realtime service NOT launched** | **Missing for live Flutter chat tests:** Must run `realtime:v2.181.0` wired through Kong `/realtime/v1/*` + Postgres `wal_level=logical` replication slot if testing live `subscribeToConversation()` updates in Flutter. |
| 7. TOTP / AAL2 | **Verified** via GoTrue TOTP + PostgREST (`verify_stage4_13_a_http_and_aal2.ps1`) | **Ready** when `GOTRUE_MFA_TOTP_ENROLL_ENABLED=true` and `GOTRUE_MFA_TOTP_VERIFY_ENABLED=true`. |
| 8. All 35 Migrations | **Verified** (`35/35` applied cleanly in Phase 2, `0` errors) | Must be applied to the fresh dedicated staging target (not protected environments). |
| 9. Five Day 6–7 Trust RPCs | **Verified** over SQL & PostgREST (`block_counterparty`, `unblock_counterparty`, `get_my_blocked_users`, `submit_counterparty_report`, `get_my_submitted_reports`) | **Ready** once Kong exposes PostgREST `/rest/v1/rpc/*` with valid JWT/anon gateway routing. |

---

## 5. Part D — Synthetic Test-Account Requirements (No Accounts Created)

To verify Phone OTP onboarding boundaries, `BlockedUsersNotifier`, matching/chat `is_counterparty_blocked_by_me`, reporting context rules, `SEC-DB-01`, and `SEC-DB-02a/b/c` in the live Flutter app, the future dedicated staging target will need **only synthetic staging test identities** using reserved/test phone mappings (`test_otp`) and zero real personal numbers, UPI IDs, or PII:

| Persona | Auth & Profile State Required | Domain Data / Relationship Required | Capabilities / Scenarios Tested |
|---|---|---|---|
| **Ordinary User A** | Active (`account_status = 'active'`, `role = 'user'`), synthetic test E.164 phone + staging `test_otp`, provisioned `LEX-XXXXXX`, `user_profiles.profile_completed = true` | Counterparty in an active/reserved shared `match_allocation` + `conversations` row with **User B** (`conversation_participants`) | Interactive Flutter login, block User B, view/unblock on `BlockedUsersScreen`, submit report against User B across categories, view `get_my_submitted_reports`, verify `is_counterparty_blocked_by_me = true` in chat/matching while preserving message history |
| **Ordinary User B** | Active (`account_status = 'active'`, `role = 'user'`), distinct synthetic test E.164 phone + staging `test_otp`, provisioned `LEX-XXXXXX`, `profile_completed = true` | Shared counterfactual participant with **User A** in the allocation/conversation | Confirms `get_my_blocked_users` hides User A's block from User B, `is_counterparty_blocked_by_me` stays `false` for User B, blocked messaging returns neutral `CONVERSATION_UNAVAILABLE`, and `get_my_submitted_reports` never exposes User A's report |
| **Outsider User C** | Active (`account_status = 'active'`, `role = 'user'`), distinct synthetic test phone + `test_otp`, provisioned `LEX-XXXXXX`, `profile_completed = true` | **Zero** shared allocation or conversation with A or B | Negative authorization & `SEC-DB-02c` parity tests (`submit_counterparty_report` referencing A↔B context returns identical neutral `INVALID_ALLOCATION_REF` whether targeting non-participant C or nonexistent valid ID) |
| **Suspended User D** | Suspended (`account_status = 'suspended'`, `role = 'user'`), provisioned `LEX-XXXXXX`, valid public ID | No active allocation required (optional historical setup only) | Confirms `SEC-DB-02a` parity (`block_counterparty` against suspended User D matches nonexistent `LEX-ZZZZ99` -> `COUNTERPARTY_UNAVAILABLE`) and verifies suspended-session lockout |
| **Moderator User M1** *(if moderation/AAL2 included)* | Active (`role = 'moderator'`), enrolled synthetic TOTP authenticator factor, `aal1 -> aal2` step-up capable | Distinct from A/B/C/D (dispute segregation invariant) | Verifies `ModeratorMfaGateView`, TOTP verification, AAL2-gated dispute detail & moderation queue isolation (note: optional if Phase 3B scopes strictly to non-moderator Trust integration; required if running full `m6_*` moderation flows) |

> **Security Hygiene Note:** All test OTPs, JWTs, phone numbers, and TOTP seeds used during future Phase 3B must remain purely synthetic, injected in memory or gitignored staging-only env/script state, and never printed in logs or committed reports.

---

## 6. Missing Configuration & Integration Risks

### Missing Configuration Summary
1. **No dedicated non-protected staging target exists yet** (`odfnltinkpjwsafvjbon` and `supabase_db_local_exchange` are protected).
2. **Unified API Gateway (`Kong`) + `Realtime` service (`v2.181.0`) + GoTrue SMS `test_otp` wiring** are not yet running for an isolated staging stack (`Phase 2` ran bare PG + GoTrue + PostgREST on internal bridge without host ports or Kong).
3. **No gitignored staging Flutter env file** (e.g., `env.staging.disposable.local.json`) pointing to an isolated staging gateway URL + fresh matching anon key.
4. **Google Maps Android `MAPS_API_KEY` check:** Needed if map screens are exercised on Android emulators (discovery/matching navigation during live session).

### Integration Risks
1. **Risk 1 — Accidental Protected Cloud Connection (`HIGH`):** Running Flutter with the existing `env.cloud.local.json` (`APP_ENV=staging`) connects directly to protected `odfnltinkpjwsafvjbon`, where migrations `#31`–`#35` are not applied and writes are prohibited. **Mitigation:** Never pass `env.cloud.local.json`; create a dedicated untracked env file and verify host/ref before launching Flutter.
2. **Risk 2 — `APP_ENV=staging` Rejects Local HTTP Docker URLs (`MEDIUM`):** `EnvConfig.validateSupabaseConfig()` rejects `http://127.0.0.1:<port>` or `http://10.0.2.2:<port>` when `APP_ENV=staging`. **Mitigation:** If targeting a local isolated Docker Kong staging stack (`http://10.0.2.2:<port>` / `http://127.0.0.1:<port>`), configure the env file with `APP_ENV=development` (non-release debug run) or place a local HTTPS reverse proxy + non-private hostname in front of Kong; if targeting a separate HTTPS Cloud staging project, use `APP_ENV=staging` + `ALLOWED_SUPABASE_HOSTS`.
3. **Risk 3 — `pg_cron` Preload Requirement on Docker PG `17.12` (`MEDIUM`):** As observed in Phase 2, Migration `#11` requires `pg_cron` in `shared_preload_libraries`. **Mitigation:** Always boot the disposable `postgres:17.12.0.002` container with its default `postgres -D /etc/postgresql` configuration.
4. **Risk 4 — Phone OTP Required for Real Flutter UI Login (`MEDIUM`):** Because Flutter has no email login UI, an isolated Docker GoTrue instance without `GOTRUE_SMS_ENABLED=true` + `GOTRUE_SMS_TEST_OTP` (matching `auth.sms.test_otp` patterns) will block UI sign-in unless Auth tokens are pre-injected via external test harness.
5. **Risk 5 — Android Emulator Loopback Routing (`LOW`):** Inside Android emulators (`Pixel_7`, etc.), `127.0.0.1` reaches the emulator itself, whereas `10.0.2.2` reaches the Windows host's bound Kong port (or use Windows desktop `flutter run -d windows` against `127.0.0.1:<dedicated-port>`).
6. **Risk 6 — Protected Port Collisions (`LOW`):** Avoid binding any disposable Docker services onto ports `54321`, `54322`, `54323`, or `5432` to ensure zero collision with `supabase_db_local_exchange` or native Windows PostgreSQL `18.4`.

---

## 7. Exact Next Actions (When Phase 3B / Staging Setup Is Authorized)

1. **Choose Dedicated Staging Topology (Excluding Protected Targets):**
   - **Recommended Local Isolated Full-Stack Staging:** Launch disposable isolated Docker stack on dedicated host port (e.g., Kong on `127.0.0.1:54421`, avoiding `54321..54323` and `5432`) comprising: `postgres:17.12.0.002` (default `-D /etc/postgresql`), `gotrue:v2.199.0` (Email + Phone OTP `GOTRUE_SMS_ENABLED=true` + `GOTRUE_SMS_TEST_OTP` + TOTP MFA enabled), `postgrest:v16.6`, `realtime:v2.181.0` (`wal_level=logical`), and `kong:2.8.1` with fresh isolated JWT secret and anon/service keys.
   - *(Alternative)* Provision a **brand-new separate Cloud staging project** (not `odfnltinkpjwsafvjbon`), push `#1`–`#35`, and configure Auth Phone `test_otp` / TOTP MFA.
2. **Apply Migrations & Provision Synthetic Staging Fixtures:**
   - Apply all `35` migrations in manifest order and run `verify_stage4_45_m6_c` / `m6_d` (now unblocked once Kong is up).
   - Seed synthetic `User A`, `User B`, `User C`, `User D` (plus optional `Moderator M1`) with synthetic test E.164 phone numbers, completed profiles, and one shared A↔B `match_allocation` + `conversations` row.
3. **Create Isolated Env Config File (Gitignored):**
   - Create an untracked env file (e.g. `env.prestg.local.json`) pointing only to the dedicated staging Kong URL (`APP_ENV=development` for local HTTP debug runs on `Windows`/`emulator`, or `APP_ENV=staging` if HTTPS) and its matching fresh anon key — never `env.cloud.local.json`.
4. **Execute Live Flutter-to-Supabase Integration Tests:**
   - Launch Flutter with `--dart-define-from-file=<dedicated-env-file>` on `windows` (or `Pixel_7` AVD against `10.0.2.2:<dedicated-port>`) and verify `health_ping`, Phone OTP login (`User A`/`User B`), end-to-end Day 6–7 block/unblock/report flows, `is_counterparty_blocked_by_me` chat/matching privacy, `CONVERSATION_UNAVAILABLE` error handling, Realtime `conversations` status updates, and `SEC-DB-01/02/03` enforcement end-to-end.

---

## 8. Read-Only Safety Confirmation

- **No database writes or migrations run:** `0` SQL statements executed, `0` containers launched, `0` accounts created.
- **Protected environments untouched:** `odfnltinkpjwsafvjbon`, `supabase_db_local_exchange` (PG `15.20`), and native Windows PostgreSQL `18.4` were never connected to or modified.
- **No source/config/Git mutations:** All `.dart`, `.json` env files, `supabase/config.toml`, migrations, SQL tests, and Git `HEAD` (`d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495`) remain unchanged.
- **No secret exposure:** No API keys, JWTs, passwords, OTPs, or private endpoints were printed or stored in this report.

---

**Verdict:** **`READY FOR STAGING CONFIGURATION`** — Flutter configuration and the 35-migration backend schema are ready; the next step is provisioning a dedicated non-protected full-stack staging target (with Kong + Realtime + GoTrue SMS `test_otp` + synthetic identities) and wiring an isolated gitignored env file before running live Flutter integration tests.
