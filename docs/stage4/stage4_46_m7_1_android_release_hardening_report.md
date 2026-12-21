# LocalExchange — Stage 4.46 (M7.1): Release Hardening & Android Signing Preparation Report

**Date:** 2026-12-16  
**Workspace:** `C:\Projects\LocalExchange`  
**Git Branch / HEAD:** `main` @ `4874f3c4e004257d938a66eba182c94e96ad567a`  
**Toolchain Verified:** Flutter `3.44.8`, Dart `3.12.2`, Gradle `9.1.0`  
**Cloud & Config Preservation:** Supabase Cloud **UNTOUCHED** (`0` migrations pushed, `0` Auth/role changes); [config.toml](file:///C:/Projects/LocalExchange/supabase/config.toml) **UNCHANGED** (M6-D local TOTP intact, SHA256 `5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E`).

---

## 1. Initial Repository State & Files Inspected

- **Initial Git State:** `main` @ `4874f3c4e004257d938a66eba182c94e96ad567a`, preserving all pre-existing Stage 4.39–4.45 uncommitted changes (`26` modified files + untracked Stage 4 code, migrations, tests, and reports).
- **Files Inspected:**
  - [pubspec.yaml](file:///C:/Projects/LocalExchange/pubspec.yaml), [.flutter-plugins-dependencies](file:///C:/Projects/LocalExchange/.flutter-plugins-dependencies), [.gitignore](file:///C:/Projects/LocalExchange/.gitignore)
  - [env_config.dart](file:///C:/Projects/LocalExchange/lib/app/config/env_config.dart), [supabase_bootstrap.dart](file:///C:/Projects/LocalExchange/lib/services/supabase_bootstrap.dart), [main.dart](file:///C:/Projects/LocalExchange/lib/main.dart), [app_logger.dart](file:///C:/Projects/LocalExchange/lib/core/logging/app_logger.dart), [user_location_controller.dart](file:///C:/Projects/LocalExchange/lib/features/discovery/presentation/user_location_controller.dart)
  - [env.example.json](file:///C:/Projects/LocalExchange/env.example.json), `env.dev.local.json`, `env.cloud.local.json` *(inspected key names/schemes only; values redacted)*
  - [android/build.gradle.kts](file:///C:/Projects/LocalExchange/android/build.gradle.kts), [android/gradle.properties](file:///C:/Projects/LocalExchange/android/gradle.properties), [android/app/build.gradle.kts](file:///C:/Projects/LocalExchange/android/app/build.gradle.kts), [AndroidManifest.xml](file:///C:/Projects/LocalExchange/android/app/src/main/AndroidManifest.xml), [proguard-rules.pro](file:///C:/Projects/LocalExchange/android/app/proguard-rules.pro), `android/key.properties` *(key names only)*
  - [app_logger_and_env_test.dart](file:///C:/Projects/LocalExchange/test/core/app_logger_and_env_test.dart), [stage4_39_batch3_security_test.dart](file:///C:/Projects/LocalExchange/test/security/stage4_39_batch3_security_test.dart), [stage4_44_1_cloud_runtime_acceptance_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_44_1_cloud_runtime_acceptance_report.md), [stage4_45_m7_production_readiness_and_cloud_deployment_audit.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_45_m7_production_readiness_and_cloud_deployment_audit.md)

---

## 2. Files Created & Modified

| File | Action | Purpose |
|---|---|---|
| [env_config.dart](file:///C:/Projects/LocalExchange/lib/app/config/env_config.dart) | Modified | Strict HTTPS enforcement for `production`/`staging`/release builds, explicit `APP_ENV` check in release builds, local/private HTTP restriction to non-release `development`, optional `ALLOWED_SUPABASE_HOSTS` allowlist, malformed/userinfo/query/fragment URL rejection |
| [supabase_bootstrap.dart](file:///C:/Projects/LocalExchange/lib/services/supabase_bootstrap.dart) | Modified | Handle `SupabaseConfigStatus.invalidEnvironment` cleanly and gate `Supabase.initialize(..., debug: config.isDiagnosticsEnabled && kDebugMode)` |
| [app_logger_and_env_test.dart](file:///C:/Projects/LocalExchange/test/core/app_logger_and_env_test.dart) | Modified | Added 8 comprehensive `EnvConfig` / `SupabaseBootstrap` validation test cases |
| [build.gradle.kts](file:///C:/Projects/LocalExchange/android/app/build.gradle.kts) | Modified | Debug/release Google Maps key separation (`MAPS_API_KEY_DEBUG` / `MAPS_API_KEY_RELEASE` with `MAPS_API_KEY` fallback), release Maps key presence check, removed template `TODO` with documented `applicationId` rationale |
| [AndroidManifest.xml](file:///C:/Projects/LocalExchange/android/app/src/main/AndroidManifest.xml) | Modified | Unified `android:label="LocalExchange"` |
| [proguard-rules.pro](file:///C:/Projects/LocalExchange/android/app/proguard-rules.pro) | Modified | Added exact 11 `-dontwarn` rules for unused Flutter Play Core deferred-component stubs discovered during R8 execution |
| [.gitignore](file:///C:/Projects/LocalExchange/.gitignore) | Modified | Added `*.p12`, `*.pk8`, `*.pem`, `*.apk`, `*.aab` ignore patterns |
| [key.properties.example](file:///C:/Projects/LocalExchange/android/key.properties.example) | Created | Non-secret template documenting external keystore path, credential properties, and debug/release Maps key separation |
| [stage4_46_m7_1_android_release_hardening_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_46_m7_1_android_release_hardening_report.md) | Created | This M7.1 release hardening & signing preparation report |

---

## 3. Workstream Results & Classification

| Workstream | Classification | Summary Basis |
|---|---|---|
| A — Repository & Environment Inspection | **VERIFIED** | Actual files, plugins, manifests, and Git state inspected |
| B — HTTPS-Only Production Configuration | **VERIFIED** | Implemented in `EnvConfig` + `SupabaseBootstrap`; all `8` test cases pass |
| C — Android Release Signing Preparation | **PARTIALLY VERIFIED** | Hardened Gradle/template/`.gitignore` and verified missing-keystore fail-closed guard (`exit 1`); no genuine production keystore exists locally yet |
| D — R8 & Release Build Verification | **PARTIALLY VERIFIED** | Debug APK built (`exit 0`); `:app:processReleaseMainManifest` + `:app:minifyReleaseWithR8` succeeded (`exit 0`) after fixing Play Core stub warnings; signed APK/AAB generation blocked by missing keystore (`H-02`) |
| E — Application Identity & Metadata | **VERIFIED** | `applicationId` retained intentionally, `android:label="LocalExchange"` updated, versioning strategy documented, merged manifest verified |
| F — Google Maps API Key Security | **PARTIALLY VERIFIED** | Debug/release Gradle placeholder separation implemented; Cloud Console key restrictions cannot be read from repo and remain operator-verified |
| G — Release Environment & Logging Security | **VERIFIED** | `kDebugMode` + `AppLogger.redact`, `Supabase.initialize` debug gated, `0` `Clipboard` calls, `0` coordinate/secret logs |
| H — Git & Artifact Safety | **VERIFIED** | `.gitignore` updated, redacted secret scan `0` live hits, `git diff --check` exit `0`, 4-part commit plan prepared |

---

## 4. Workstream B — HTTPS-Only Production & Release Validation

Updated [env_config.dart](file:///C:/Projects/LocalExchange/lib/app/config/env_config.dart) and [supabase_bootstrap.dart](file:///C:/Projects/LocalExchange/lib/services/supabase_bootstrap.dart):

- **Production & Release Builds (`isProduction || isReleaseBuild`):**
  - Requires `isEnvironmentExplicit == true` and `environment != AppEnvironment.development` in release builds (`SupabaseConfigStatus.invalidEnvironment` otherwise — prevents silent development fallback when `APP_ENV` is omitted).
  - Requires `https` scheme and rejects loopback/private/local hosts (`localhost`, `127.0.0.1`, `10.0.2.2`, `10.0.3.2`, `::1`, `0.0.0.0`, `*.local`, `*.localhost`, RFC1918 IPv4).
  - Enforces optional `ALLOWED_SUPABASE_HOSTS` (comma-separated lowercase host allowlist) when configured.
  - Rejects whitespace, missing authority/host, userinfo (`user:pass@`), query strings, and fragments (`SupabaseConfigStatus.invalidUrl`).
- **Staging (`AppEnvironment.staging`):** Requires `https://` and non-local/non-private hosts.
- **Development (`AppEnvironment.development`, `!isReleaseBuild`):** Preserves local workflow by allowing `http://` for local/private development hosts (`127.0.0.1`, `localhost`, `10.0.2.2`, RFC1918 LAN IPs) or `https://`, while rejecting non-local public `http://` URLs.
- **Secret Key Protection:** Continues rejecting `service_role` JWTs and `sb_secret_*` keys (`SupabaseConfigStatus.forbiddenSecretKey`).

---

## 5. Workstream C — Android Release Signing Architecture & Keystore Status

- **Current Keystore Status:** No production/upload release keystore exists on disk (only `C:\Users\nsyam\.android\debug.keystore` exists). `android/key.properties` currently contains only `MAPS_API_KEY`.
- **Signing Architecture Hardened:**
  - [android/app/build.gradle.kts](file:///C:/Projects/LocalExchange/android/app/build.gradle.kts) loads `storeFile`, `storePassword`, `keyAlias`, and `keyPassword` from gitignored `android/key.properties` or CI environment variables (`ANDROID_KEYSTORE_PATH` / `STORE_FILE`, `ANDROID_KEYSTORE_PASSWORD` / `STORE_PASSWORD`, `ANDROID_KEY_ALIAS` / `KEY_ALIAS`, `ANDROID_KEY_PASSWORD` / `KEY_PASSWORD`).
  - Debug keystore fallback is disabled for release builds; `gradle.taskGraph.whenReady` throws `GradleException` whenever `assembleRelease`, `bundleRelease`, or signing tasks run without complete credentials or a valid keystore file, or without a release Maps API key.
  - Debug builds (`assembleDebug`) continue working without a release keystore.
  - Template added at [key.properties.example](file:///C:/Projects/LocalExchange/android/key.properties.example).
- **Recommended Safe Keystore Creation (Operator Step — No Passwords Invented Here):**
  - Store outside Git at `C:\LocalExchangeSigning\localexchange-upload.jks`:
    ```powershell
    New-Item -ItemType Directory -Force -Path C:\LocalExchangeSigning
    keytool -genkeypair -v -keystore C:\LocalExchangeSigning\localexchange-upload.jks -storetype PKCS12 -keyalg RSA -keysize 2048 -validity 10000 -alias localexchange_upload
    ```
  - Populate gitignored `android/key.properties` (from [key.properties.example](file:///C:/Projects/LocalExchange/android/key.properties.example)) using the operator-chosen passwords, back up the `.jks` file and passwords to an offline/password-manager vault, and enroll with Play App Signing.

---

## 6. Workstream D — R8, ProGuard & Build Verification Results

- **R8 & Shrinking Configuration:** `isMinifyEnabled = true` and `isShrinkResources = true` remain enabled for `release` in [android/app/build.gradle.kts](file:///C:/Projects/LocalExchange/android/app/build.gradle.kts).
- **Pub Cache Plugin Audit:** Checked all 7 Android plugins (`app_links`, `geolocator_android`, `google_maps_flutter_android`, `shared_preferences_android`, `url_launcher_android`, `package_info_plus`, `jni`); `jni-1.2.1` provides `consumer-rules.pro`.
- **Real R8 Execution Discovery & Fix:**
  - Initial `.\gradlew.bat :app:processReleaseMainManifest :app:minifyReleaseWithR8 --no-daemon` **FAILED** because Flutter's `FlutterPlayStoreSplitApplication` / `PlayStoreDeferredComponentManager` reference 11 optional `com.google.android.play.core.split*` and `tasks.*` classes reported in `build/app/outputs/mapping/release/missing_rules.txt`.
  - Added those exact 11 targeted `-dontwarn` rules to [proguard-rules.pro](file:///C:/Projects/LocalExchange/android/app/proguard-rules.pro) (avoiding broad wildcards) and re-ran `:app:processReleaseMainManifest :app:minifyReleaseWithR8` -> **`BUILD SUCCESSFUL`** (`R8_CHECK_EXIT=0`, `2m 4s`).
- **Build Command Matrix:**
  - `flutter build apk --debug --no-pub`: **PASS** (`Built build\app\outputs\flutter-apk\app-debug.apk`, `146.5s`).
  - `flutter build apk --release --no-pub`: **PASS (Expected Guard Failure)** (`RELEASE_GUARD_EXIT=1`; halted cleanly with `Release signing credentials are missing... Debug signing fallback is disabled for release builds.`).
  - `.\gradlew.bat :app:processReleaseMainManifest :app:minifyReleaseWithR8 --no-daemon`: **PASS** (`R8_CHECK_EXIT=0`).
  - Signed release APK / AAB (`bundleRelease`): **NOT VERIFIED / BLOCKED** until operator provides a genuine release keystore.

---

## 7. Workstreams E, F & G — App Identity, Maps Key & Logging Security

- **Application Identity & Versioning:**
  - Retained `applicationId = "com.localexchange.local_exchange"` and namespace `com.localexchange.local_exchange` (already used in Stage 4.44.1 Cloud runtime verification and bound to Maps/Play identifiers; avoids breaking existing installs).
  - Updated [AndroidManifest.xml](file:///C:/Projects/LocalExchange/android/app/src/main/AndroidManifest.xml#L8) `android:label="LocalExchange"` (consistent with `APP_NAME` and iOS `"Local Exchange"`).
  - Baseline version in [pubspec.yaml](file:///C:/Projects/LocalExchange/pubspec.yaml#L19): `1.0.0+1`; Gradle consumes `flutter.versionCode` / `flutter.versionName`, incremented monotonically per release via `--build-name=<x.y.z> --build-number=<n>`.
  - Merged release manifest (`build/app/intermediates/merged_manifest/release/processReleaseMainManifest/AndroidManifest.xml`) verified: `minSdkVersion="24"`, `targetSdkVersion="36"`, `android:allowBackup="false"`, `INTERNET`, `ACCESS_COARSE_LOCATION`, `ACCESS_FINE_LOCATION`, `ACCESS_NETWORK_STATE`, and `0` `ACCESS_BACKGROUND_LOCATION` declarations.
- **Google Maps API Key Security:**
  - Gradle now supports `MAPS_API_KEY_DEBUG` vs `MAPS_API_KEY_RELEASE` (with `MAPS_API_KEY` fallback) and rejects empty release Maps keys.
  - **Operator Verification Required in Google Cloud Console** *(cannot be verified from repo)*:
    1. Open Google Cloud Console -> *APIs & Services -> Credentials* for the project's Android key(s).
    2. Set **Application restrictions** to **Android apps**, adding package `com.localexchange.local_exchange` and the **release/Play App Signing SHA-1** (and separate debug SHA-1 for the debug key).
    3. Set **API restrictions** to **Maps SDK for Android** (and only actually used Maps APIs).
- **Logging & Secret Security:**
  - `AppLogger` executes `debugPrint` only when `kDebugMode` is true and redacts JWTs, Bearer tokens, API keys, OTPs, and phone numbers.
  - `Supabase.initialize` now sets `debug: config.isDiagnosticsEnabled && kDebugMode` so production/release builds never emit Supabase client debug logs.
  - Zero `Clipboard` calls, zero coordinate logging, and zero `service_role` credentials exist in `lib/`.

---

## 8. Workstream H & Regression Results

- **Formatting (`dart format`):** `3` files checked (`1` updated), exit `0`.
- **Static Analysis (`flutter analyze`):** **`No issues found!`** (`11.1s`).
- **Full Flutter Test Suite (`flutter test --no-pub -r compact --timeout 30s`, `NO_PROXY=127.0.0.1,localhost`):** **`160 / 160` passed** (`0` failures, `0` skips — includes all 8 new `EnvConfig` HTTPS/release validation tests plus existing auth, TOTP/AAL2 navigation, moderation cache, identity, matching, and idempotency suites).
- **Git Integrity & Secret Scan:**
  - `git --no-pager diff --check`: exit `0`.
  - Redacted secret scan across `lib/`, `test/`, `supabase/`, `docs/`, `android/key.properties.example`: `0` live secrets or signing keys.
  - `supabase/config.toml` SHA256 unchanged (`5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E`).

### Recommended Commit Plan (Do Not Execute Without Review)
1. **Release & Gradle Config:** `.gitignore`, `android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml`, `android/app/proguard-rules.pro`
2. **Signing Template & Docs:** `android/key.properties.example`, `docs/stage4/stage4_46_m7_1_android_release_hardening_report.md`
3. **Environment & Bootstrap Validation:** `lib/app/config/env_config.dart`, `lib/services/supabase_bootstrap.dart`
4. **Tests:** `test/core/app_logger_and_env_test.dart`

---

## 9. Remaining Blockers & Recommended Next Stage

1. **Provision Genuine Release Keystore (`H-02`):** Operator creates `C:\LocalExchangeSigning\localexchange-upload.jks` and populates gitignored `android/key.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`, `MAPS_API_KEY_RELEASE`).
2. **Verify Google Cloud Console Maps Key Restrictions:** Confirm Android package `com.localexchange.local_exchange` + release/debug SHA-1 + `Maps SDK for Android` restriction.
3. **Build & Smoke-Test Signed Release AAB/APK:** Run `flutter build appbundle --release --dart-define-from-file=<prod-env.json>` (with `APP_ENV=production` and `https://` URL) and smoke-test R8 runtime behavior (Auth, Maps, Geolocator, Moderation AAL2) on a physical Android device.
4. **Cloud Deployment Gates (from M7):** Backup Cloud DB, verify Cloud Auth TOTP MFA & production SMS/TRAI DLT settings, and deploy pending migrations `M1`–`M6-C`.
