# LocalExchange — Stage 4.11A: Staging APK Deployment to Two Emulators Report

**Date:** 2026-12-20  
**Workspace:** `C:\Projects\LocalExchange`  
**Supabase Staging Project:** `odfnltinkpjwsafvjbon` (`https://odfnltinkpjwsafvjbon.supabase.co`)  
**Configuration File:** `env.cloud.local.json` (`APP_ENV=staging`)  
**Devices:** User A (`emulator-5554`), User B (`emulator-5556`)  
**Final Verdict:** **`PASS`**

---

## 1. Executive Summary

Both connected Android emulators (`emulator-5554` for User A and `emulator-5556` for User B) have been updated with a freshly built, verified **staging** APK (`com.localexchange.local_exchange`, `versionName=1.0.0`, `versionCode=1`) compiled with `--dart-define-from-file=env.cloud.local.json`. Both emulators completed `SupabaseBootstrap` in **Staging** mode without clearing app data, stopped cleanly on the unauthenticated **Welcome** screen (`Sign In with Phone OTP`), and are ready for Stage 4.11 two-user Phone OTP authentication.

---

## 2. Step 1 — Staging Build Configuration Verification

| Check | Result |
|---|---|
| Config keys present (`env.cloud.local.json`) | `APP_ENV`, `APP_NAME`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `LIVEKIT_WSS_URL` |
| `APP_ENV` | `staging` |
| `SUPABASE_URL` | `https://odfnltinkpjwsafvjbon.supabase.co` (HTTPS valid; staging project ref `odfnltinkpjwsafvjbon`) |
| Production project reference check | None present (staging endpoint only) |
| Anon/publishable key safety | `ANON_KEY_SAFE_NON_SECRET=True` (`publishable`; not `service_role` / `sb_secret_`) |
| Google Maps configuration (`android/key.properties` -> `build.gradle.kts`) | `MAPS_DEBUG_KEY_SET=True` (`manifestPlaceholders["MAPS_API_KEY"]` wired for debug/staging builds) |

No secrets, keys, tokens, or OTPs were printed or modified.

---

## 3. Steps 2 & 3 — Build & Staging APK Verification

| Command / Artifact Check | Result |
|---|---|
| `flutter pub get` | Passed (`PUB_GET_EXIT=0`) |
| `flutter analyze` | Passed — `No issues found! (ran in 164.3s)` (`ANALYZE_EXIT=0`) |
| `flutter build apk --debug --dart-define-from-file=env.cloud.local.json` | Passed — Gradle `assembleDebug` completed in `140.0s` (`BUILD_APK_EXIT=0`) |
| Built APK path & timestamp | `build\app\outputs\flutter-apk\app-debug.apk` (`213,070,358` bytes, `20-12-2026 10:14:40`) |
| Built APK SHA-256 | `365411D71EAFB2BD280969C2BAE79533559E9F1773FE9507415DA143ECE101E6` |
| Unrelated artifacts preserved | `app-release.apk` (`60,293,410` bytes, `17-12-2026 21:32:37`) untouched |
| `aapt2 dump badging` package metadata | `name='com.localexchange.local_exchange'`, `versionCode='1'`, `versionName='1.0.0'`, `compileSdkVersion='36'`, `targetSdkVersion='36'`, `application-debuggable` |
| Compiled Dart kernel (`assets/flutter_assets/kernel_blob.bin`) | `KERNEL_HAS_STAGING_HOST=True` (`odfnltinkpjwsafvjbon.supabase.co`), `KERNEL_HAS_STAGING_ENV=True` (`staging`) |

---

## 4. Step 4 — Device Installation Results (`-r`, App Data Preserved)

| Device ID | Assigned User | Platform | Install Command (`install -r`) | App Data Preserved | Package Version & PID |
|---|---|---|---|---|---|
| `emulator-5554` | User A | `Android 17 (API 37)` (`sdk_gphone16k_x86_64`, `emu64xa16k`) | `Success` (`INSTALL_EXIT_emulator-5554=0`) | Yes | `versionCode=1`, `versionName=1.0.0`, `lastUpdateTime=2026-12-20 10:25:46`, `PID=29011` |
| `emulator-5556` | User B | `Android 17 (API 37)` (`sdk_gphone16k_x86_64`, `emu64xa16k`) | `Success` (`INSTALL_EXIT_emulator-5556=0`) | Yes | `versionCode=1`, `versionName=1.0.0`, `lastUpdateTime=2026-12-20 10:26:23`, `PID=2297` |

---

## 5. Step 5 — Staging Bootstrap Verification & Sanitized Logs

Both devices booted into **Staging** mode, initialized `supabase_flutter` and `SupabaseBootstrap` successfully, and stopped at the unauthenticated Welcome screen showing **`Sign In with Phone OTP`** (pre-authentication, Step 6 honored).

### Sanitized Logcat — `emulator-5554` (User A)

```text
12-20 10:26:09.003 29011 29102 I flutter : [IMPORTANT:flutter/shell/platform/android/android_context_gl_impeller.cc(104)] Using the Impeller rendering backend (OpenGLES).
12-20 10:26:21.566 29011 29011 I flutter : supabase.supabase_flutter: INFO: ***** Supabase init completed *****
12-20 10:26:21.588 29011 29011 I flutter : [INFO][SupabaseBootstrap] Supabase client initialized for Staging.
12-20 10:26:26.377 29011 29011 I flutter : [INFO][SplashScreen] Bootstrapping LocalExchange (Staging)
```

### Sanitized Logcat — `emulator-5556` (User B)

```text
12-20 10:26:55.979  2297  2371 I flutter : [IMPORTANT:flutter/shell/platform/android/android_context_gl_impeller.cc(104)] Using the Impeller rendering backend (OpenGLES).
12-20 10:27:04.749  2297  2297 I flutter : supabase.supabase_flutter: INFO: ***** Supabase init completed *****
12-20 10:27:04.766  2297  2297 I flutter : [INFO][SupabaseBootstrap] Supabase client initialized for Staging.
12-20 10:27:07.624  2297  2297 I flutter : [INFO][SplashScreen] Bootstrapping LocalExchange (Staging)
12-20 10:27:08.431  2297  2297 I flutter : supabase.auth: INFO: Refresh session
12-20 10:27:14.478  2297  2297 I flutter : [WARN][SupabaseAuthRepository] Session recovery timed out; clearing expired local session.
12-20 10:27:14.483  2297  2297 I flutter : supabase.auth: INFO: Signing out user with scope: local
12-20 10:27:15.557  2297  2297 I flutter : supabase.supabase_flutter: WARNING: Invalid Refresh Token: Refresh Token Not Found AuthApiException(message: Invalid Refresh Token: Refresh Token Not Found, statusCode: 400, code: refresh_token_not_found)
12-20 10:27:15.583  2297  2297 I flutter : supabase.auth: INFO: Signing out user with scope: local
```

Bootstrap checklist confirmation across both devices:
- `APP_ENV=staging` / `Staging` mode active: **Yes**
- Supabase bootstrap successful (`Supabase client initialized for Staging.`): **Yes**
- Staging project host `odfnltinkpjwsafvjbon.supabase.co` compiled into APK and live Auth client active: **Yes**
- No `bootstrap_status: unconfigured`: **Confirmed**
- No production endpoint: **Confirmed**
- Both devices stopped cleanly before authentication on Welcome (`Sign In with Phone OTP`): **Confirmed**

---

## 6. Blockers & Safety Confirmation

- **Blockers:** None for Stage 4.11A device preparation. (Independent User A / User B sign-in remains paused per Step 6 until owner-supplied staging test phone numbers and fixed test OTPs are entered during Stage 4.11 execution.)
- **Safety & Preservation Confirmation:**
  - Zero Supabase Cloud schema, data, Auth, Twilio, user, or profile changes were made.
  - Zero production configurations were changed.
  - `supabase/config.toml` remains unchanged (`SHA-256: 5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E`).
  - All uncommitted Git working-tree changes were preserved without reset, clean, stash, commit, or push.
