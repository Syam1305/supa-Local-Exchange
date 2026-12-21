# LocalExchange — Complete User Onboarding End-to-End Test Report

## A. Executive Summary

- **Overall Verdict:** **PASS WITH ISSUES** *(All 7 completion criteria passed on the physical Android 15 device for the real-SMS existing-user onboarding path: real Indian SMS OTP authentication -> existing-profile detection & hydration -> Home screen -> 5-tab navigation -> cold-start session persistence after `am force-stop`. Live first-time profile submission could not run without mutating the existing `LEX-XKMTU3` account, and direct SQL queries outside the app were blocked in the Antigravity sandbox.)*
- **Device Tested:** Physical OPPO `CPH2467` (`3efcefc9`, `OP5958L1`, Android `15`, `ro.kernel.qemu` empty)
- **Installed Build:** `com.localexchange.local_exchange` (`versionCode=1`, `versionName=1.0.0`, `minSdk=24`, `targetSdk=36`, `flags=[ HAS_CODE ALLOW_CLEAR_USER_DATA ]` — non-debuggable release APK installed `2026-12-17 21:39:20` local)
- **Environment Tested:** Staging (`APP_ENV=staging` confirmed live on `Settings` tab -> `Environment: Staging`, `Backend Connection: Supabase client initialized (Stage 2 foundation)`, Cloud project `odfnltinkpjwsafvjbon`)
- **Test Account:** India (`+91`) `••••••0413` (`Public ID: LEX-XKMTU3`, existing completed profile `sr` / `Chittoor` preserved unmodified)
- **Test Window:** `2026-12-17 21:47` – `22:02` IST (`16:17Z` – `16:32Z` UTC)

---

## B. Test Results (Phases A–H)

| Test ID | Test Description | Expected Result | Actual Result | Status |
|---|---|---|---|---|
| **A-01** | Physical device & release APK verification via ADB | Physical OPPO `CPH2467` (Android 15) online with release `com.localexchange.local_exchange` installed | `3efcefc9` online (`ANDROID=15`, `MODEL=CPH2467`, `QEMU=` empty); release APK (`flags=[ HAS_CODE ALLOW_CLEAR_USER_DATA ]`, `v1.0.0+1`) verified | **PASS** |
| **A-02** | Initial launch & workspace/toolchain check | App launches to Welcome; toolchain verified | Launched cleanly from `force-stop` to Welcome (`Coordinate nearby cash & UPI swaps safely`). `Dart 3.12.2` verified; `flutter --version` & `git` blocked by sandbox (`CWD=OneDrive` folder) | **PASS** (App) / **BLOCKED** (Local CLI) |
| **B-01** | Navigate Welcome -> Phone Sign-In (`+91` default) | `Phone Sign-In` opens with `+91` prefilled | `PhoneEntryScreen` rendered `+91`, empty Mobile Number field, and `Send OTP` button | **PASS** |
| **B-02** | Tap `Send OTP` and enter real Indian number `••••••0413` | Single OTP request sent to Supabase + Twilio; operator receives SMS and verifies OTP | Tapped `Send OTP` once at `16:23:27Z`; button entered busy/disabled state while contacting Supabase; operator received SMS OTP on device and verified OTP cleanly | **PASS** |
| **B-03** | Resend OTP cooldown & manual resend | Cooldown prevents spam without extra SMS | Not triggered live to avoid unnecessary second SMS per §11 (covered by `otp_verification_screen.dart:38-56` & automated widget tests) | **NOT PERFORMED** |
| **C-01** | Post-auth identity provisioning & existing-user detection | App runs `provision_user()`, detects existing `profile_completed = true`, avoids duplicate profile, routes to Home | Resuming `.MainActivity` showed `Account Setup` -> `Setting up your LocalExchange identity...`, loaded `sr (LEX-XKMTU3) • Chittoor`, and routed automatically to `Home — Authenticated Shell` | **PASS** |
| **D-01** | Profile form fields, validation & live Edit screen review | Required/optional fields & policy notice render accurately without modifying existing record | Opened `Edit Profile` read-only: confirmed non-custodial notice, immutable `Public ID: LEX-XKMTU3`, Display Name (`'sr'`, 2–40 chars, 38 remaining), City (`'Chittoor'`, 2–80 chars, 72 remaining), Language (`English`), optional Bio (`0–200`), `Terms of Use & Privacy Policy accepted`, backed out without saving | **PASS** |
| **D-02** | First-time onboarding submission (`Complete Your Profile -> Save & Continue`) | New user creates profile and persists to Cloud | Existing account `LEX-XKMTU3` already had a completed profile (`profile_completed = true`); per §6/§7 rules it was NOT deleted or overwritten | **NOT PERFORMED** (Existing Account Preserved) |
| **D-03** | Live Profile reload (`Refresh Profile`) | Re-hydrates profile from Supabase cleanly | Tapped `Refresh Profile` on `Profile` tab; retained `sr`, `LEX-XKMTU3`, `Chittoor • English`, `New Member • 0 completed exchanges (server-managed)` | **PASS** |
| **E-01** | App-level backend persistence & RLS scope verification | Authenticated RPCs load own user identity/profile (`LEX-XKMTU3`), `0` intents/matches, ordinary user scope | Fresh release install hydrated `LEX-XKMTU3`, `sr`, `Chittoor`, `0` intents, `0/0/0` matches, and hid Moderator Workspace in Settings | **PASS** |
| **E-02** | Direct SQL verification of `auth.users`, `platform_users`, `user_profiles` timestamps & cross-user RLS | Read-only SQL checks confirm DB rows & RLS isolation | Direct DB CLI / network probes blocked by Antigravity Standard Sandbox Mode (and service-role RLS bypass disallowed per §8) | **NOT VERIFIED** |
| **F-01** | Home screen & all 5 main tabs (`Home`, `Intents`, `Matches`, `Profile`, `Settings`) | All tabs render cleanly without crashes, spinners, leaked PII/UIDs, or unexpected permission prompts | Verified all 5 tabs: Home quick actions + non-custodial notice, Intents empty state, Matches 0/0/0 tabs, Profile masked phone notice, Settings `Environment: Staging` / `Supabase client initialized`; `ACCESS_FINE_LOCATION` & `ACCESS_COARSE_LOCATION` remained `granted=false` | **PASS** |
| **G-01** | Session persistence across cold restart (`am force-stop` + relaunch) | App restores directly to Home without login screen | Forced stop and relaunched `.MainActivity`; restored straight to `Home — Authenticated Shell` (`Welcome, sr (LEX-XKMTU3) • Chittoor`) | **PASS** |
| **G-02** | Sign-out (`Logout`) verification | Clears session back to Welcome | Intentionally skipped to keep active verified session and avoid consuming another real SMS OTP (§11) | **NOT PERFORMED** |
| **H-01** | Empty & invalid Indian phone validation | Client blocks empty and invalid (`1234567890`) numbers with clear messages | Empty submit showed `Enter your mobile number.`; `1234567890` showed `Enter a valid 10-digit Indian mobile number.` with zero OTP requests | **PASS** |
| **H-02** | Invalid/expired OTP & offline network interruption live on device | Safe retryable error handling without crash or data corruption | Not triggered on live phone to avoid extra SMS or disrupting the active session (covered in unit/widget tests) | **NOT PERFORMED** |

---

## C. Authentication Results

- **OTP Request:** `POST /auth/v1/otp` succeeded after tapping `Send OTP` once at `2026-12-17T16:23:27Z`. During dispatch (`+5s` UI dump `ui_after_send.xml`), `PhoneEntryScreen` disabled inputs and displayed the loading state (preventing duplicate taps).
- **OTP Verification:** Operator received the real SMS OTP on physical device `CPH2467` and verified it directly through the app interface (OTP value never printed, logged, or stored).
- **Login & Session State:** Authenticated session established cleanly with Supabase Auth; `Profile` tab confirms `Signed In — Active Supabase phone session with provisioned LocalExchange identity` and `Verification Status — Phone OTP verified (not KYC or government ID verification)`.

---

## D. Profile Results

- **User Detection:** Existing provisioned identity detected on post-auth load (`IdentitySetupScreen` -> `provision_user()` -> automatic route to `/home`). No duplicate profile was created.
- **Fields Verified (Live UI `Profile` + `Edit Profile` Read-Only + `profile_validator.dart`):**
  - **Immutable:** `Public ID: LEX-XKMTU3`
  - **Required:** Display Name (`'sr'`, `2–40` chars, blocks phones/URLs/handles), Preferred City / Town (`'Chittoor'`, `2–80` chars, regional context only), Preferred Language (`'English'`), Terms & Privacy acceptance (`accepted`)
  - **Optional:** Short Bio (`0–200` chars, empty)
  - **Not Applicable:** Profile photo upload (not implemented in Stage 4)
- **Persistence:** Verified on a fresh APK install (`firstInstallTime=2026-12-17 21:39:20`), via `Profile -> Refresh Profile`, and across `am force-stop` cold restart.

---

## E. Home Screen Results

- Loaded `Home — Authenticated Shell` with greeting `Welcome, sr (LEX-XKMTU3) • Chittoor`, live summary `Open intents: 0 • Incoming requests: 0`, non-custodial platform banner, all 4 workflow buttons (`Create Liquidity Intent`, `Manage My Intents`, `Discover Compatible Intents`, `Match Requests (0 incoming)`), `Offline Coordination Ready`, and all 5 working `NavigationBar` tabs.
- Zero crashes, zero ANRs, zero unexpected runtime permission dialogs (`dumpsys package` confirms `ACCESS_FINE_LOCATION` and `ACCESS_COARSE_LOCATION` remained ungranted).

---

## F. Backend Verification

- **Verified via Authenticated Client (`PASS`):** `provision_user()` RPC under user JWT (`odfnltinkpjwsafvjbon`) hydrated existing identity `LEX-XKMTU3`, city `Chittoor`, language `English`, reliability tier `New Member • 0 completed exchanges (server-managed)`, `0` intents, and `0` incoming/outgoing/allocated match records. Ordinary user authorization boundary held (`Settings` hid moderator workspace).
- **Not Verified (`NOT VERIFIED`):** Direct SQL table read queries (`auth.users`, `platform_users`, `user_profiles` exact `created_at`/`updated_at` timestamps) and multi-account cross-user RLS probes could not run from this Antigravity session because `run_command` executes in Standard Sandbox Mode without Cloud network/CLI access.

---

## G. Defects and Risks

| ID | Severity | Description | Reproduction / Evidence | Recommended Correction |
|---|---|---|---|---|
| **ONB-01** | **Medium** | `SupabaseAuthRepository._mapAuthErrorMessage` collapses any non-rate-limit OTP request error containing `'sms'`, `'provider'`, or `'phone'` (such as `422 sms_send_failed`) into `"Phone sign-in is not available for this configuration. Check Supabase SMS settings."`, and `line 78` omits `err.code` from warning logs; additionally `_requireClient()` (`lines 45-53`) maps all bootstrap failures (`configurationError`, `initializationFailed`, `unconfigured`) to `'supabase_unconfigured'`. | Inspected `lib/features/auth/data/auth_repository.dart:45-53,75-83,336-341` (previously observed during M7.1.1 / Stage 4.47 audits). | Preserve distinct `AuthFailureException` codes (`supabase_configuration_error`, `supabase_initialization_failed`, `sms_send_failed` vs `phone_provider_disabled`) and include safe `err.code` in `AppLogger.warning`. |
| **ONB-02** | **Low** | No unit tests directly cover `SupabaseAuthRepository._mapAuthErrorMessage` or `_requireClient` across `AuthException` / `SupabaseBootstrapStatus` failure modes (`test/features/auth/*` only mocks `AuthRepository` via `FakeAuthRepository`). | Inspected `test/features/auth/auth_provider_and_flow_test.dart` and `auth_ui_and_routing_test.dart`. | Add targeted unit tests for `SupabaseAuthRepository` error mapping and bootstrap status propagation. |
| **ONB-03** | **Low (Coverage Note)** | Fresh first-time user profile creation (`Complete Your Profile` submit -> `update_my_profile()`) could not be exercised on account `••••••0413` because `LEX-XKMTU3` already had a completed profile (`sr` / `Chittoor`), which was preserved per §6/§7 rules. | Observed automatic route from `IdentitySetupScreen` directly to `Home — Authenticated Shell` (`ui_setup.xml`). | Run one dedicated fresh-number staging test when a new test number is available, and keep `identity_ui_and_routing_test.dart` passing in CI. |

---

## H. Final Verdict Breakdown

- **Tests Passed (`PASS`):** `A-01`, `A-02` (App), `B-01`, `B-02`, `C-01`, `D-01` (read-only live form), `D-03`, `E-01`, `F-01`, `G-01`, `H-01` (`11` test cases passed on physical device `CPH2467`).
- **Tests Failed (`FAIL`):** `0`.
- **Tests Blocked (`BLOCKED`):** Local CLI verification (`flutter analyze`, `flutter test`, `git diff --check`) in Antigravity sandbox (`A-02` CLI portion).
- **Tests Not Performed / Not Verified (`NOT PERFORMED` / `NOT VERIFIED`):** `B-03` (resend cooldown), `D-02` (first-time profile submit — skipped to preserve existing `LEX-XKMTU3` profile), `E-02` (direct SQL/cross-user RLS query from sandbox), `G-02` (logout — avoided extra SMS OTP), `H-02` (invalid/expired OTP & offline probe).

**Overall Assessment:** Real Indian mobile OTP delivery via Supabase Staging (`odfnltinkpjwsafvjbon`) + Twilio works end-to-end on physical Android 15 hardware (`CPH2467`), existing identity hydration (`LEX-XKMTU3`) routes straight to Home, all 5 shell tabs behave cleanly without exposing PII or moderator tools, and authenticated sessions persist cleanly across app restarts.

---

## I. Recommended Next Steps

1. **Optional Fresh-Account Onboarding Run:** If you want a live first-time `Complete Your Profile -> Save & Continue` verification in addition to this existing-user verification (`LEX-XKMTU3`), test once with an unprovisioned staging number without resetting `LEX-XKMTU3`.
2. **Approve Diagnostics Error-Mapping Cleanup (`ONB-01` & `ONB-02`):** Update `SupabaseAuthRepository` (`_requireClient()` and `_mapAuthErrorMessage()`) and add unit tests so bootstrap and SMS delivery errors report exact non-sensitive failure reasons.
3. **Run Local Regression Suite in Normal Terminal (`C:\Projects\LocalExchange`):** Execute `flutter analyze`, `flutter test --no-pub`, and `git --no-pager diff --check` directly in `C:\Projects\LocalExchange`.
