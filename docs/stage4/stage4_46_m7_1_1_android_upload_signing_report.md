# LocalExchange — Stage 4.46 M7.1.1: Android Upload Keystore & Staging-Signed Release Verification Report

**Workspace Target:** `C:\Projects\LocalExchange`  
**Application ID:** `com.localexchange.local_exchange`  
**Version:** `1.0.0+1` (`pubspec.yaml`)  
**Target Environment for Current Build Request:** **STAGING ONLY** (`env.cloud.local.json` / `APP_ENV=staging` — NOT production)  
**Play Store Upload Status:** **NO PLAY STORE UPLOAD PERFORMED**  
**Cloud / Supabase Status:** **NO SUPABASE CLOUD, PRODUCTION PROJECT, OR GOOGLE CLOUD CONSOLE CHANGES PERFORMED**

---

## 1. Workstream Classification Summary

| Workstream | Classification | Basis / Notes |
| :--- | :--- | :--- |
| **Workstream A — Preflight Checks** | **PARTIALLY VERIFIED** | Gradle Kotlin DSL (`android/app/build.gradle.kts`), `.gitignore`, `proguard-rules.pro`, `android/key.properties.example`, JDK 24 `keytool.exe`, and `jarsigner.exe` verified. Git repository commands and `android/key.properties` access were blocked in Standard Sandbox Mode. |
| **Workstream B — Upload Keystore Generation** | **PARTIALLY VERIFIED (User-Reported)** | User confirmed interactive creation at `C:\LocalExchangeSigning\localexchange-upload.jks` (alias `localexchange-upload`, RSA 2048-bit `PrivateKeyEntry`). Direct `Test-Path` from Antigravity sandbox returned `Access is denied`. |
| **Workstream C — Signing Properties (`android/key.properties`)** | **BLOCKED (Sandbox) / User-Reported** | User confirmed `android/key.properties` exists with signing credentials and preserved `MAPS_API_KEY`. Antigravity `run_command` received `UnauthorizedAccessException` (`Access is denied`), so `MAPS_API_KEY_RELEASE` vs `MAPS_API_KEY` fallback distinction could not be directly verified. |
| **Workstream D — Certificate Verification (`keytool -list -v`)** | **BLOCKED (Sandbox) / User-Reported** | User confirmed `PrivateKeyEntry`, RSA 2048-bit, and SHA-1/SHA-256 generation; exact SHA-1, SHA-256, and expiration date were not displayed to Antigravity and `C:\LocalExchangeSigning\localexchange-upload.jks` returned `Access is denied` in sandbox. |
| **Workstream E — Git & Secret Protection** | **BLOCKED (Sandbox) / User-Reported** | Static `.gitignore` rules (`key.properties`, `android/key.properties`, `*.jks`, `*.keystore`, `*.apk`, `*.aab`) verified. Live `git check-ignore`, `git ls-files`, and `git status --short` failed in sandbox (`fatal: not a git repository` because `CWD=C:\Users\nsyam\OneDrive\Desktop\supa Localexchange`). User reported `git check-ignore -v android/key.properties` passed and `git ls-files` returned empty. |
| **Workstream F — Environment & Staging Release Build (`STAGING ONLY`)** | **BLOCKED / NOT ATTEMPTED** | `Test-Path 'C:\Projects\LocalExchange\env.cloud.local.json'` returned `Access is denied` in Standard Sandbox Mode (`task-2906`). `EnvConfig.validateSupabaseConfig()` permits staging (`APP_ENV=staging` + HTTPS + non-local host) for release builds without using `env.prod.local.json`, but staging-signed APK/AAB generation could not run because signing, Maps, and staging env checks are blocked in sandbox. |
| **Workstream G — Artifact Integrity & Regression Checks** | **BLOCKED / NOT ATTEMPTED** | `flutter analyze`, full `flutter test`, `git diff --check`, and `apksigner` / `jarsigner` could not run inside Standard Sandbox Mode bound to `C:\Users\nsyam\OneDrive\Desktop\supa Localexchange`. No `STAGING ONLY` release APK or AAB artifacts were generated. |
| **Workstream H — Device Readiness (Staging APK)** | **NOT ATTEMPTED** | Blocked because no staging release APK was built and no device install/launch test was performed. |

> **Overall Milestone Determination:** **BLOCKED (Sandbox Boundary).** Signing, `env.cloud.local.json`, Maps key verification, `STAGING ONLY` release APK/AAB builds, artifact signature inspection, and regression tests could not execute from this Antigravity session because `run_command` is confined to `C:\Users\nsyam\OneDrive\Desktop\supa Localexchange`. Production Supabase credentials (`env.prod.local.json`) remain absent (`False`) and were neither invented nor replaced with staging.

---

## 2. Detailed Preflight & Environment Findings

### Gradle & Signing Configuration (`android/app/build.gradle.kts`)
- **Application ID:** `com.localexchange.local_exchange` (line 77).
- **Release Signing Guard (lines 37–63, 85–130):**
  - Reads `storeFile`, `storePassword`, `keyAlias`, `keyPassword` from gitignored `android/key.properties` or environment variables (`ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`).
  - `gradle.taskGraph.whenReady` throws `GradleException` whenever any release packaging/signing task (`assembleRelease`, `bundleRelease`, `validateSigningRelease`, etc.) runs with missing credentials, missing keystore file, or empty `releaseMapsApiKey`. Debug keystore fallback is disabled.
  - Debug builds bind `debugMapsApiKey` and do not require release signing credentials.
- **R8 & Resource Shrinking (lines 100–106, `android/app/proguard-rules.pro`):**
  - `isMinifyEnabled = true`, `isShrinkResources = true`, ProGuard rules configured for Flutter, AndroidX `@Keep`, Google Maps SDK, Geolocator, and Play Core deferred-component `-dontwarn` rules.
  - Runtime R8 build verification was **NOT ATTEMPTED / BLOCKED** in sandbox.
- **Maps Key Distinction (`lines 28–35`):**
  - `releaseMapsApiKey` checks `MAPS_API_KEY_RELEASE` first, then falls back to `MAPS_API_KEY`.
  - Whether `android/key.properties` defines a separate `MAPS_API_KEY_RELEASE` or relies on the `MAPS_API_KEY` fallback is **NOT VERIFIED** due to sandbox `Access is denied` on `android/key.properties`.

### Environment Readiness (`lib/app/config/env_config.dart`)
- `EnvConfig.validateSupabaseConfig()` (lines 131–186) strictly blocks release builds (`kReleaseMode`) when:
  - `APP_ENV` is omitted or `'development'` (`SupabaseConfigStatus.invalidEnvironment`),
  - `SUPABASE_URL` is non-HTTPS or points to a localhost/private IP (`SupabaseConfigStatus.invalidUrl`),
  - `ALLOWED_PRODUCTION_SUPABASE_HOSTS` is non-empty and the URL host is not allowlisted, or
  - `SUPABASE_ANON_KEY` matches `sb_secret_*` or a JWT with `role=service_role` (`SupabaseConfigStatus.forbiddenSecretKey`).
- `C:\Projects\LocalExchange\env.prod.local.json` returned **`False`** from `Test-Path`, confirming no production environment file exists (not used and not invented).
- `C:\Projects\LocalExchange\env.cloud.local.json` (`STAGING ONLY`) returned **`Access is denied`** (`UnauthorizedAccessException`) in `task-2906`, so `APP_ENV=staging`, HTTPS URL, project reference `odfnltinkpjwsafvjbon`, and non-secret publishable key compliance could not be re-verified directly inside the sandbox shell.

---

## 3. Keystore & Certificate Metadata

- **Keystore Path:** `C:\LocalExchangeSigning\localexchange-upload.jks` (outside Git repository)
- **Alias:** `localexchange-upload` *(Note: `android/key.properties.example` lists `localexchange_upload`; `keyAlias` in `android/key.properties` must match `localexchange-upload`.)*
- **Entry Type:** `PrivateKeyEntry` (user-reported; sandbox `Access is denied` prevented direct `keytool` execution)
- **Algorithm / Size:** RSA 2048-bit (user-reported)
- **SHA-1 Fingerprint:** **NOT VERIFIED BY AGENT** (awaiting safe non-secret `keytool -list -v` output from user)
- **SHA-256 Fingerprint:** **NOT VERIFIED BY AGENT** (awaiting safe non-secret `keytool -list -v` output from user)
- **Certificate Expiration Date:** **NOT VERIFIED BY AGENT**

---

## 4. Artifact Integrity & Regression Results

- **Staging-Only Release APK / AAB Generation (`STAGING ONLY`):** **NOT ATTEMPTED / BLOCKED** (pre-build checks for signing, `env.cloud.local.json`, and `MAPS_API_KEY_RELEASE` / fallback were blocked in sandbox; release guards were not bypassed).
- **APK/AAB Paths, Sizes, SHA-256, `apksigner` / `jarsigner`:** Not applicable — no artifacts built.
- **Device Readiness:** **NOT ATTEMPTED** — no APK installed or tested on an Android device.
- **Sandbox Execution Errors Observed in Antigravity Session (`task-2906` + prior checks):**
  - Startup `Get-Location`: `C:\Users\nsyam\OneDrive\Desktop\supa Localexchange`
  - `git status --short` / `git check-ignore` / `git ls-files` in `C:\Projects\LocalExchange`: `fatal: not a git repository (or any of the parent directories): .git`
  - `Test-Path 'C:\LocalExchangeSigning\localexchange-upload.jks'`: `PermissionDenied / UnauthorizedAccessException` (`Access is denied`)
  - `Test-Path 'C:\Projects\LocalExchange\android\key.properties'`: `PermissionDenied / UnauthorizedAccessException` (`Access is denied`)
  - `Test-Path 'C:\Projects\LocalExchange\env.cloud.local.json'`: `PermissionDenied / UnauthorizedAccessException` (`Access is denied`)
  - Prior `dart format` / `flutter` checks in this same sandboxed workspace failed on `C:\Users\nsyam\AppData\Roaming\.dart-tool` (`OS Error: Access is denied, errno = 5`).

---

## 5. Remaining Blockers & Next Commands for Local Windows Terminal (`C:\Projects\LocalExchange`)

1. **Open a normal Windows PowerShell terminal at `C:\Projects\LocalExchange`** (or start an Antigravity session whose active workspace is `C:\Projects\LocalExchange`, not `c:\Users\nsyam\OneDrive\Desktop\supa Localexchange`).
2. **Verify Certificate Fingerprints, Maps Key Names, and Staging Env Metadata (Safe — No Secrets Printed):**
   ```powershell
   & "C:\Program Files\Java\jdk-24\bin\keytool.exe" -list -v `
     -keystore "C:\LocalExchangeSigning\localexchange-upload.jks" `
     -alias localexchange-upload

   # Print ONLY property key names present in android\key.properties (never values):
   Get-Content "C:\Projects\LocalExchange\android\key.properties" |
     Where-Object { $_ -match '=' -and -not $_.TrimStart().StartsWith('#') } |
     ForEach-Object { ($_ -split '=', 2)[0].Trim() }

   # Inspect env.cloud.local.json safely (redacting key values):
   $cfg = Get-Content "C:\Projects\LocalExchange\env.cloud.local.json" -Raw | ConvertFrom-Json
   $cfg.PSObject.Properties | ForEach-Object {
     if ($_.Name -match "KEY|SECRET|TOKEN") { "$($_.Name)=[REDACTED len=$([string]$_.Value | ForEach-Object Length)]" }
     else { "$($_.Name)=$($_.Value)" }
   }
   ```
3. **Run Regression & Git Preservation Checks:**
   ```powershell
   cd C:\Projects\LocalExchange
   flutter analyze
   flutter test --no-pub
   git status --short
   git --no-pager diff --check
   (Get-FileHash "C:\Projects\LocalExchange\supabase\config.toml" -Algorithm SHA256).Hash
   ```
4. **Build & Verify `STAGING ONLY` Signed APK & AAB (Only after steps 2–3 pass):**
   ```powershell
   flutter build apk --release --no-pub --dart-define-from-file=env.cloud.local.json
   flutter build appbundle --release --no-pub --dart-define-from-file=env.cloud.local.json

   # Verify signatures and artifact hashes:
   apksigner verify --verbose --print-certs build\app\outputs\flutter-apk\app-release.apk
   & "C:\Program Files\Java\jdk-24\bin\jarsigner.exe" -verify -verbose -certs build\app\outputs\bundle\release\app-release.aab
   Get-FileHash build\app\outputs\flutter-apk\app-release.apk -Algorithm SHA256
   Get-FileHash build\app\outputs\bundle\release\app-release.aab -Algorithm SHA256
   ```

---

## 6. Google Cloud Console Follow-Up (Deferred — No External Changes Made)

Once the upload certificate SHA-1 is recorded and release builds are verified:
1. Restrict the release Android Google Maps API key in Google Cloud Console to package `com.localexchange.local_exchange` + the upload certificate SHA-1 (and Play App Signing SHA-1 after Google Play enrollment).
2. Keep the debug Maps API key separate (`MAPS_API_KEY_DEBUG`) and restricted only to the debug keystore SHA-1.

---

## 7. Safety & Preservation Confirmation

- **Keystore Location:** Outside repository (`C:\LocalExchangeSigning\localexchange-upload.jks`).
- **Git Commits / Pushes / Resets:** None executed; existing modified and untracked work preserved.
- **Production Supabase Project:** None created.
- **Protected `supabase/config.toml`:** Untouched by this task (expected baseline SHA-256 `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A`; direct shell hash check blocked in sandbox).
- **Supabase Cloud / Google Cloud Console / Google Play:** Zero modifications and **no Play Store upload performed**.
