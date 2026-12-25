# Stage 4 Pre-Staging Verification — Phase 3F
## Final Technical Gap Review Report

**Date:** 2026-12-24  
**Authoritative Workspace:** `C:\Projects\LocalExchange`  
**Git HEAD:** `d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495` (unchanged)  
**Execution Matrix:** [stage4_pre_staging_phase3f_execution_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_pre_staging_phase3f_execution_matrix.json)  
**Final Verdict:** **`READY WITH CONDITIONS`**

---

## 1. Executive Summary

This read-only technical gap review classifies the two remaining staging conditions identified in Phase 3E and consolidates all open risks across Phases 3A–3F:

1. **Phone-Only Moderator TOTP QR Enrollment (`UPSTREAM GOTRUE LIMITATION`):** GoTrue `v2.199.0` (`POST /auth/v1/factors`) calls `github.com/pquerna/otp/totp.Generate` with `AccountName` derived from `user.GetEmail()`. Because phone-only users (`LEX-STGM99`) have `auth.users.email IS NULL`, factor generation fails with `AccountName must be set` (`HTTP 500 unexpected_failure: Error generating QR Code`) before generating either QR SVG or `otpauth://` URI. No configuration parameter or client-supplied `issuer` bypasses this requirement.
2. **Simultaneous Two-Device Flutter Testing (`HARDWARE LIMITED — ACCEPT AS DOCUMENTED TEST LIMITATION`):** Host telemetry confirms `15,801 MB` physical RAM cannot concurrently sustain Docker Desktop WSL2 (`vmmemWSL` ~`1.03 GB` + Docker backend ~`254 MB`) plus two concurrent Android Virtual Devices (`~6.5 GB` combined, dropping free RAM to `331 MB` and stalling Docker). Single-emulator Flutter UI (`Pixel_3`) plus an independently authenticated live Peer API/Realtime client ran cleanly (`PASS`), and genuine two-screen UI testing remains feasible via a physical Android device for Peer B or a `>=32 GB` host.

Zero source files, migrations, tests, Git state, or protected databases were modified during Phase 3F.

---

## 2. TOTP QR Enrollment Investigation

### Verdict: **`UPSTREAM GOTRUE LIMITATION`**

### Verified Evidence
- **Container & Runtime Behavior (`lex_stg_p3_gotrue:v2.199.0`):**
  - `POST /auth/v1/factors` with `{"factor_type":"totp","friendly_name":"..."}` and with explicit `{"issuer":"LocalExchange"}` for phone-only Moderator M1 (`LEX-STGM99`) both returned `HTTP 500 unexpected_failure: Error generating QR Code`.
  - GoTrue runtime logs recorded the exact server error: `error="AccountName must be set"`.
  - Database query confirmed `LEX-STGM99` has `has_email = false, has_phone = true` (`email IS NULL`) and `0` rows in `auth.mfa_factors` (ruling out stuck unverified factor buildup).
- **Control Comparison (Email-Authenticated Moderators):**
  - In Phase 3B (`verify_stage4_45_m6_d_gotrue_aal2.ps1`), email-provisioned synthetic moderators (`has_email = true`) executed `POST /auth/v1/factors`, challenged/verified TOTP, obtained `aal2` JWTs, and accessed protected moderator RPCs cleanly against the exact same `gotrue:v2.199.0` container.
- **Upstream Source & `pquerna/otp` Mechanism:**
  - GoTrue delegates TOTP generation to `github.com/pquerna/otp/totp.Generate(totp.GenerateOpts{Issuer: ..., AccountName: user.GetEmail()})`. When `AccountName` evaluates to empty (`""`), `pquerna/otp` returns `AccountName must be set`, aborting both QR rendering and `otpauth://` URI generation inside `/auth/v1/factors`. No supported GoTrue environment variable or request field overrides `AccountName` from `phone` in `v2.199.0`.
- **Flutter Compatibility Review:**
  - Inspected [moderation_repository.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/data/moderation_repository.dart#L307-L379) and [moderator_mfa_gate_view.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/widgets/moderator_mfa_gate_view.dart#L75-L120).
  - Flutter does **not** perform client-side TOTP enrollment (`mfa.enroll` is intentionally omitted); it checks `listFactors()` and invokes `challengeAndVerify(factorId:, code:)` only for verified factors enrolled via an administrative onboarding workflow.

### Recommended Safe Next Step (No Code/Auth Bypass)
- Keep Phone OTP + AAL2 TOTP enforcement unchanged and never inject fake emails into ordinary end-user accounts (`LEX-STGA..D`).
- Establish as an operational requirement that **human moderator/admin onboarding attaches an authorized staff email on `auth.users`** alongside role assignment so administrative TOTP enrollment (`POST /auth/v1/factors`) succeeds cleanly and Flutter's existing `ModeratorMfaGateView` → `challengeAndVerify` UI flow can be exercised end-to-end.

---

## 3. Two-Device Testing Feasibility

### Verdict: **`HARDWARE LIMITED — ACCEPT AS DOCUMENTED TEST LIMITATION`**

### Measured Host, WSL2 & AVD Telemetry
- **Host Memory:** `Total Physical Memory = 15,801 MB`; `%USERPROFILE%\.wslconfig` absent (default WSL2 allocation).
- **Single-AVD Staging Footprint (Current Baseline):**
  - `qemu-system-x86_64` (`Pixel_3`, `hw.ramSize=2048`): `1,130.1 MB` active working set (peaked up to `~3.4 GB` under heavy rendering/boot).
  - `vmmemWSL`: `1,028.0 MB` + `com.docker.*` processes: `253.8 MB` (`~1.28 GB` for Docker staging stack).
  - Remaining `Available Physical Memory`: **`588 MB`** (fluctuated `588–1,073 MB` during Phase 3E).
- **Dual-AVD Concurrent Footprint (Observed Earlier):**
  - `Pixel_3` (`3,430.1 MB`) + `Pixel_3a` (`3,065.1 MB`) = **`6,495.2 MB`** across two QEMU instances, dropping `Available Physical Memory` to **`331 MB`** and causing `docker-desktop` WSL2 + all `lex_stg_p3_*` containers to exit (`Exited (255)`).
- **Configured AVD Inventory (`hw.ramSize` / Image):**
  - Play Store Android 37 images (`2048–8192 MB`): `Pixel` (`8192`), `Pixel_3`, `Pixel_3a_2`, `Pixel_7`, `Pixel_9a` (`2048`).
  - AOSP non-Play-Store Android 37 images: `Pixel_5` (`2048`), `Resizable_Experimental` (`2048`), `Small_Phone` (`1024` — previously hung in `QEMU2 CPU0 thread` under low free memory).

### Evaluation of Alternatives (Genuine Dual UI vs. API Peer Verification)
1. **Reduce Emulator RAM (`-memory 1024`):** Insufficient margin (`588 MB` currently free with 1 AVD + IDE + browsers + Docker) and risked QEMU CPU thread hangs seen earlier.
2. **One Emulator + Independently Authenticated Peer API Client (`Verified — Completed in Phases 3C & 3E`):** Proved bi-directional Realtime `conversations` auto-delivery, block composer hiding, `403 CONVERSATION_UNAVAILABLE`, `delete_my_exchange_message`, discovery acceptance, and dispute-freeze UI end-to-end without destabilizing Docker. Kept clearly separate from dual-UI proof.
3. **Physical Android Device for User B:** Most practical zero-RAM alternative for simultaneous two-screen UI verification pre-release.
4. **`>=32 GB` Host / Off-Host Staging:** Would allow running two concurrent AVDs cleanly without WSL2 contention.

---

## 4. Consolidated Stage 4 Outstanding-Risk Table (Phases 3A–3F)

| Risk ID | Description | Severity | Security Impact | Functional Impact | Evidence | Required Action | Blocks Stage 4 Acceptance? |
|---|---|---|---|---|---|---|---|
| **`RSK-P3-01`** | Phone-only moderators (`email IS NULL`) fail GoTrue `v2.199.0` TOTP enrollment (`AccountName must be set` → HTTP `500`) | **MEDIUM** | None / Fail-closed (`403 MFA_REQUIRED` blocks `aal1` moderators cleanly) | Phone-only moderators cannot enroll TOTP to reach `aal2` | Phase 3E `P3E-TOTP-01`; `lex_stg_p3_gotrue` logs; `M6-D` email moderator `PASS` | Require email binding in moderator/admin onboarding; verify Flutter AAL2 TOTP UI step-up using an email-enabled moderator account | **No** *(Accepted Onboarding Condition)* |
| **`RSK-P3-02`** | Simultaneous two-emulator Android UI execution exceeds `15.8 GB` host RAM alongside Docker WSL2 (`331 MB` free) | **LOW** | None (server/Realtime/RLS isolation verified independently) | Peer B screen rendering not observed simultaneously in a 2nd emulator window | Phase 3C `P3C-APP-02`/`03`; Phase 3E `P3E-2DEV-01` & Phase 3F telemetry | Accept single-AVD UI + independent Peer API/Realtime evidence; optionally use a physical phone for dual-UI pre-release check | **No** *(Documented Test Limitation)* |
| **`RSK-P3-03`** | **`DEF-P3C-01` (`CLOSED`):** `BlockedUsersScreen` blank body when populated under `AppTheme.light` | **HIGH** *(Closed)* | None (UI visibility bug only; chat/match unblocks preserved) | Blocked users could not be viewed/unblocked via Settings/Profile screen | Fixed in Phase 3D (`blocked_users_screen.dart` + `203/203` tests); live-verified `PASS` in Phase 3E (`P3E-BLK-01`) | None — closed | **No** |
| **`RSK-P3-04`** | Protected local DB (`supabase_db_local_exchange`, `29` migrations) & Supabase Cloud (`odfnltinkpjwsafvjbon`, `30` migrations) lack `#31`–`#35` | **MEDIUM** | Protected targets remain without Day 3 `messages` & Day 6–7 trust hardening until promoted | New Day 3/Day 6–7 client features cannot target Cloud until migrated | Phase 3A audit (`env.cloud.local.json`, `supabase/.temp`); Phase 2 & 3B `35/35` disposable verification | Obtain owner deployment approval, capture fresh Cloud `pg_dump` backup, and promote `#31`–`#35` in Stage 4 deployment phase | **No** *(Gated Promotion Step — Blocks Cloud Release Only)* |
| **`RSK-P3-05`** | Release-build credentials/config (`MAPS_API_KEY_RELEASE`, signed `.aab`/`.apk`, live SMS OTP provider, `env.prod.local.json`) not verified in staging | **LOW** | Production HTTPS & host allowlist enforced in `EnvConfig` (`test/core` `PASS`) | Release binary & live SMS carrier path untested | Phase 3A §6, Phase 3B §8 | Validate signed release build & carrier SMS OTP against dedicated Cloud staging before store launch | **No** *(Pre-Release Gate)* |
| **`RSK-P3-06`** | `SEC-DB-03` cross-device 23h block idempotency replay toast edge case | **LOW** | None (server prevents resurrecting deleted blocks) | Theoretical stale UI toast before `_refreshAfterTrustMutation()` reconciles state | Day 6–7 Security Acceptance Review §6 & §10 (`EXPECTED BEHAVIOR`) | Accepted by design | **No** |

---

## 5. Recommended Stage 4 Final Acceptance Conditions

1. **Moderator Onboarding Requirement:** Ensure moderator/admin provisioning associates a verified staff email on `auth.users` so GoTrue TOTP enrollment succeeds cleanly before moderator `challengeAndVerify` step-up is used in Flutter.
2. **Test Evidence Scope:** Accept the Phase 3D (`203/203` Flutter tests, `flutter analyze`, `dart format`) + Phase 3E (`Pixel_3` live UI verification for Blocked Users `DEF-P3C-01`, Discovery acceptance, Dispute-Freeze isolation + live Peer HTTP/RPC/Realtime client) verification baseline, noting dual-emulator concurrency as a host hardware limitation (`15.8 GB` RAM).
3. **Authorized Promotion Gate:** Before deploying to `odfnltinkpjwsafvjbon`, execute an authorized Cloud `pg_dump` backup, apply migrations `#31`–`#35`, and run a live Cloud staging smoke check (including AAL2 verification with an email-bound moderator).

---

## 6. Preservation Confirmation & Final Verdict

- **Read-Only Compliance:** Zero Flutter files, tests, migrations, SQL tests, or dependencies were modified in Phase 3F.
- **Git Preservation:** `HEAD` remains `d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495` with all working-tree changes and untracked artifacts preserved.
- **Protected Environments:** Supabase Cloud (`odfnltinkpjwsafvjbon`), protected local DB (`supabase_db_local_exchange`), and native Windows PostgreSQL `18.4` were never connected to or altered.

**Final Verdict:** **`READY WITH CONDITIONS`**
