# LocalExchange — Stage 4 New-User Onboarding E2E Verification Report

**Date:** 2026-12-18  
**Workspace:** `C:\Projects\LocalExchange`  
**Final Verdict:** `PASS WITH ISSUES`

> End-to-end first-time user onboarding passed cleanly on the Android x64 emulator (`emulator-5554`) against Supabase Staging (`odfnltinkpjwsafvjbon`) using the dedicated configured test phone number (`+91******0004`): client empty/invalid validation blocked bad requests, fixed test OTP verification signed up a brand-new user (`user_signedup`) without invoking Twilio, first-time provisioning generated permanent `Public ID: LEX-MEFAUF` and opened `Complete Your Profile`, synthetic profile submission (`SwapTester`, `Pune`, `English`) routed directly to Home, all 5 navigation tabs worked with zero moderator UI exposed, and `am force-stop` cold restart restored straight to `Home — Authenticated Shell` (`LEX-MEFAUF`).  
> Direct Cloud PostgreSQL SQL queries (`auth.users`, `platform_users`, `user_profiles` row counts and live two-user cross-account SQL RLS probe) could not be executed without stored DB credentials and remain `BLOCKED` (verified via authenticated app RPC persistence + `anon` REST `401` denial instead), hence `PASS WITH ISSUES`.

---

## 1. Emulator & Staging Environment Details

- **Workspace:** `C:\Projects\LocalExchange`
- **Target Device (`flutter devices`, `adb devices -l`):**
  - `emulator-5554` (`sdk_gphone16k_x86_64`, `product: sdk_gphone16k_x86_64`, `device: emu64xa16k`, `Android 17`, `API 37`, `x86_64,arm64-v8a`)
- **Installed Build:** `com.localexchange.local_exchange` (`versionCode=1`, `versionName=1.0.0`, `minSdk=24`, `targetSdk=36`, `flags=[ HAS_CODE ALLOW_CLEAR_USER_DATA ]`) installed from existing staging release APK `build\app\outputs\apk\release\app-release.apk` (`60,293,410` bytes).
- **Staging Environment (`env.cloud.local.json`):**
  - `APP_ENV`: `staging` (confirmed in app `Settings -> Environment: Staging`)
  - `SUPABASE_URL`: `https://odfnltinkpjwsafvjbon.supabase.co`
  - `SUPABASE_ANON_KEY`: Present (`HAS_KEY=True`, redacted)
  - `Settings -> Backend Connection`: `Supabase client initialized (Stage 2 foundation)`
- **Startup Logcat Check:** Clean (`Impeller` GLES initialized; zero startup or auth errors).

---

## 2. Test-Number Readiness (Masked)

- **Phone Number:** `+91******0004` (national input under `+91`)
- **Read-Only Cloud Configuration Check (`npx --offline supabase --workdir "C:\Projects\LocalExchange" config diff --remote=odfnltinkpjwsafvjbon`):**
  - Confirmed target `odfnltinkpjwsafvjbon` (`praasad1305's Project`).
  - Confirmed `auth.sms.test_otp` entry exists on remote (`CLOUD_HAS_0004_REMOTE=True`, `LOCAL_NULL=True`) matching the supplied fixed test OTP (never printed or logged).
  - `supabase/config.toml` untouched (SHA-256: `5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E`).

---

## 3. Input Validation & OTP Authentication Results (Phases B–C)

| Check | Result | Observed Evidence |
| :--- | :--- | :--- |
| Empty phone submit | **PASS** | `Enter your mobile number.` error shown; zero OTP requests in logcat. |
| Invalid phone submit (`12345`) | **PASS** | `Enter a valid 10-digit Indian mobile number.` error shown; zero OTP requests in logcat. |
| Valid test number `+91******0004` -> `Send OTP` | **PASS** | Navigated to `Verify OTP` (`Enter the verification code sent to ••••••0004.`, `Resend OTP in 56s`). |
| Cloud Auth `/otp` log verification | **PASS** | `2026-12-18T13:19:01Z POST /otp status=200` (`auth_event.action=user_confirmation_requested`, `provider=phone`), zero Twilio errors. |
| Manual fixed OTP entry -> `Verify & Continue` | **PASS** | Entered 6 digits (`No characters remaining`); `2026-12-18T13:20:06Z POST /verify status=200` (`auth_event.action=user_signedup`, `action=login`, `login_method=otp`, `user_id=1b4842af-...`). |

---

## 4. First-Time Identity Provisioning & LocalExchange ID Generation (Phase D)

- **New-User Detection:** Account was detected as newly registered (`profile_completed = false`) and routed directly from OTP verification to `Complete Your Profile` (never bypassing onboarding to Home).
- **Generated Permanent Public ID:** **`LEX-MEFAUF`** (`Public ID: LEX-MEFAUF — Assigned automatically. Matched peers see your Public ID and display name — never your phone number.`).
- **Synthetic Profile Submission:**
  - `Display Name`: `SwapTester`
  - `Preferred City / Town`: `Pune`
  - `Preferred Language`: `English`
  - `Short Bio (Optional)`: empty
  - `I accept the Terms of Use and Privacy Policy`: Checked (`checked="true"`)
  - Tapped `Save & Continue` (`update_my_profile(...)`) -> succeeded cleanly and routed straight to Home.

---

## 5. Database Persistence & RLS Verification (Phase E)

- **Authenticated App RPC Persistence (`PASS`):**
  - `provision_user()` generated `LEX-MEFAUF` (`auth_user_id` prefix `1b4842af`, single identity).
  - `update_my_profile(...)` persisted `SwapTester`, `Pune`, `English`, and policy acceptance, hydrated on `Profile` (`New Member • 0 completed exchanges (server-managed)`, `Signed In`, `Phone OTP verified (not KYC or government ID verification)`), and retained the exact same values across cold restart (`am force-stop`).
- **Public / Private Data Separation (`PASS`):**
  - `Profile` marks `+91******0004` (`91******0004`) as `Private to your account — never shown to other users.`
- **Unauthenticated `anon` REST Boundary (`PASS`):**
  - Live Cloud HTTPS REST probes with publishable key only (`https://odfnltinkpjwsafvjbon.supabase.co/rest/v1/...`) returned:
    - `user_profiles`: `DENIED_STATUS=401`
    - `platform_users`: `DENIED_STATUS=401`
    - `audit_logs`: `DENIED_STATUS=401`
- **Direct PostgreSQL Table & Cross-User SQL RLS Probe (`BLOCKED`):**
  - Direct SQL queries against Cloud PostgreSQL (`auth.users`, `platform_users`, `user_profiles` row counts/defaults) and a live two-user SQL RLS isolation test are unavailable cleanly because no Cloud DB password is stored locally and privileged/RLS-bypass access is disallowed.
- **Android Location Permissions:** `dumpsys package` confirmed `ACCESS_FINE_LOCATION` and `ACCESS_COARSE_LOCATION` remained `granted=false`.

---

## 6. Home Navigation & Session Persistence (Phases F–G)

- **Home Navigation (`PASS`):**
  - `Home — Authenticated Shell`: `Welcome, SwapTester (LEX-MEFAUF) • Pune`, `Open intents: 0 • Incoming requests: 0`, `Create Liquidity Intent`, `Manage My Intents`, `Discover Compatible Intents`, `Match Requests (0 incoming)`, `Offline Coordination Ready`.
  - **Intents Tab:** `My Liquidity Intents`, `No Liquidity Intents Yet`.
  - **Matches Tab:** `Match Requests`, `Incoming (0)`, `Outgoing (0)`, `Allocations (0)`.
  - **Profile Tab:** `SwapTester`, `Public ID: LEX-MEFAUF`, masked phone, `City & Language: Pune • English`, `Reliability Standing: New Member • 0 completed exchanges (server-managed)`.
  - **Settings Tab:** `Environment: Staging`, `Backend Connection: Supabase client initialized (Stage 2 foundation)`, non-custodial notice, `Sign Out`. No Moderator/Admin workspace is exposed.
- **Cold-Start Session Persistence (`PASS`):**
  - Executed `adb -s emulator-5554 shell am force-stop com.localexchange.local_exchange` and relaunched `.MainActivity`.
  - Session restored directly to `Home — Authenticated Shell` (`Welcome, SwapTester (LEX-MEFAUF) • Pune`) with the same `LEX-MEFAUF` ID, zero onboarding loop, and zero duplicate profile setup.

---

## 7. Existing-User Regression Protection (Phase H)

- Existing staging personal account (`LEX-XKMTU3`, `••••••0413`) and existing staging accounts (`LEX-MFD6BB`, `LEX-RJM9SD`) were untouched.
- Automated `test/features/auth/` (`21/21`) and `test/features/identity/` (`20/20`) regression tests verified session restoration without re-creating profiles (`Provisioning runs after session restoration and preserves data across retries`, `App restores valid session at startup and routes straight to Home`) and gating when `profile_completed = false`.

---

## 8. Automated Verification Results (Section 11)

| Command | Exit Code | Observed Result |
| :--- | :--- | :--- |
| `flutter test --no-pub test/features/auth/ -r expanded --timeout 30s` | `0` | `21/21` passed (`00:03 +21: All tests passed!`) |
| `flutter test --no-pub test/features/identity/ -r expanded --timeout 30s` | `0` | `20/20` passed (`00:02 +20: All tests passed!`) |
| `flutter analyze` | `0` | `No issues found! (ran in 102.6s)` |
| `git --no-pager diff --check` | `0` | Clean (`exit 0`, CRLF notices only) |

---

## 9. Issues & Remaining Blockers

1. **Direct Cloud SQL / Multi-Account RLS Probe (`BLOCKED`):** Direct read-only SQL checks in `auth.users`, `platform_users`, and `user_profiles` (exact row count = 1, default columns, and cross-user private profile isolation via a second user's JWT or Supabase SQL Editor) could not execute without DB credentials and should be checked read-only in Supabase Dashboard SQL Editor if full DB-level sign-off is required.
2. **Staging Release APK Build Timestamp Note:** The installed staging APK (`build\app\outputs\apk\release\app-release.apk`, modified `2026-12-17`) predated the local `ONB-01/ONB-02` `auth_repository.dart` error-mapping remediation (verified via unit tests `21/21`), which did not affect this clean test-OTP happy path.
3. **Android 17 Emulator Input Quirks:** First-launch Gboard stylus handwriting modal ("Try out your stylus") covered lower controls until dismissed manually on the emulator (emulator IME setup artifact, not a LocalExchange bug).
