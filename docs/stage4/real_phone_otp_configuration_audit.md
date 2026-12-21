# LocalExchange — Real Phone OTP Configuration Error Audit

**Audit Type:** Strictly Read-Only Investigation (no source, migration, env, or Cloud changes made; no real OTPs sent)  
**Target Environment:** Staging APK built with `env.cloud.local.json` (`APP_ENV=staging`, Cloud project `odfnltinkpjwsafvjbon`)  
**Workspace:** `C:\Projects\LocalExchange`

---

## Verdict

1. **Primary Root Cause — Supabase Cloud SMS Provider / India `+91` Delivery Missing or Failing (`Cloud Configuration` + `SMS Provider / India DLT`):**  
   The Flutter app **does not** have any local feature flag, number whitelist, or pre-flight check blocking real numbers. Valid Indian mobile numbers pass `PhoneValidator` cleanly and call `SupabaseClient.auth.signInWithOtp(phone: phoneE164, shouldCreateUser: true)` against Cloud project `odfnltinkpjwsafvjbon`. Configured Supabase test numbers bypass external SMS dispatch inside GoTrue (`gotrue.sms.test_otp`), whereas any real `+91` number invokes the Cloud project's SMS provider (or `Send SMS` Auth Hook), which fails on GoTrue and returns an `AuthException`.
2. **Secondary Cause — Overly Broad Client Error Mapping (`Flutter Application Logic`):**  
   In `lib/features/auth/data/auth_repository.dart:336-341`, `SupabaseAuthRepository._mapAuthErrorMessage` maps **every** `AuthException` during OTP request (`!isVerification`) whose message contains `'sms'`, `'provider'`, or `'phone'` to the single static message:  
   `"Phone sign-in is not available for this configuration. Check Supabase SMS settings."`  
   And `line 78` logs only `err.statusCode` without `err.code`, masking whether GoTrue rejected the call because no SMS provider is configured, an SMS gateway rejected India `+91` (trial restriction / Geo-Permissions / missing TRAI DLT registration), or the phone provider was disabled.
3. **Cloud Changes Required?** **Yes**, if real OTP delivery to Indian mobile numbers is needed on staging (`odfnltinkpjwsafvjbon`): a Cloud SMS provider (or `Send SMS` Auth Hook) with India `+91` Geo-Permissions and TRAI DLT compliance must be configured in the Supabase Cloud Dashboard.

---

## 1. Exact Source File & Line Generating the Error

- **Message literal:** `lib/features/auth/data/auth_repository.dart:340`
- **Mapping function:** `SupabaseAuthRepository._mapAuthErrorMessage` (`lib/features/auth/data/auth_repository.dart:313-345`)
- **Caller during Send OTP:** `SupabaseAuthRepository.requestPhoneOtp` (`lib/features/auth/data/auth_repository.dart:68-105`, catch block at `lines 75-83`)
- **Exact condition (`lines 336-341`):**
  ```dart
  if (!isVerification &&
      (lower.contains('sms') ||
          lower.contains('provider') ||
          lower.contains('phone'))) {
    return 'Phone sign-in is not available for this configuration. Check Supabase SMS settings.';
  }
  ```

---

## 2. Complete Authentication Flow (Send OTP)

1. **Startup & Supabase Initialization (`lib/main.dart:8-21`, `lib/app/config/env_config.dart:64-105`, `lib/services/supabase_bootstrap.dart:34-118`):**
   - `EnvConfig.fromDartDefines()` reads `APP_ENV`, `SUPABASE_URL`, and `SUPABASE_ANON_KEY` (for staging builds: `APP_ENV=staging`, HTTPS URL for Cloud project `odfnltinkpjwsafvjbon`, publishable/anon key; confirmed in `docs/stage4/stage4_44_1_cloud_runtime_acceptance_report.md:4-5,38`).
   - `SupabaseBootstrap.initialize` validates the URL/key and initializes the singleton `SupabaseClient`.
2. **Phone Entry UI (`lib/features/auth/presentation/phone_entry_screen.dart:23-57, 130-168`):**
   - Default country code controller is `'+91'` (`line 23`).
   - Tapping **`Send OTP`** (`lines 163-168`) calls `_submit()` (`lines 34-57`).
3. **Client Phone Format Validation (`lib/features/auth/domain/phone_validator.dart:6-58`):**
   - `PhoneValidator.validate` (`lines 13-43`) strips spaces/hyphens/parentheses and checks `+91` against `RegExp(r'^[6-9]\d{9}$')` (`line 7`).
   - `PhoneValidator.toE164` (`lines 47-58`) formats valid input as `+91XXXXXXXXXX`.
   - No local test-number vs real-number check exists.
4. **Auth Provider (`lib/features/auth/presentation/auth_provider.dart:125-141`):**
   - `AuthNotifier.requestOtp(e164Phone)` sets `isBusy = true`, awaits `repo.requestPhoneOtp(phoneE164: phoneE164)` (`line 129`), and on `AuthFailureException` stores `err.message` into `AppAuthState.errorMessage` (`lines 137-139`).
5. **Auth Repository & Supabase Auth API (`lib/features/auth/data/auth_repository.dart:45-105`):**
   - `_requireClient()` verifies `bootstrapResult.isReady && bootstrapResult.client != null` (`lines 45-53`; if unconfigured it throws `"Authentication service is not configured. Check environment setup."`, code `'supabase_unconfigured'`, NOT the SMS message).
   - Calls `client.auth.signInWithOtp(phone: phoneE164, shouldCreateUser: true)` with a 15-second timeout (`lines 71-73`).
6. **Error Mapping & Display (`auth_repository.dart:75-83, 313-345` -> `phone_entry_screen.dart:130-160`):**
   - `AuthException` from GoTrue is caught at `line 75`, mapped via `_mapAuthErrorMessage(err, isVerification: false)`, rethrown as `AuthFailureException`, and displayed directly in the red error banner on `PhoneEntryScreen` (`lines 130-160`) before navigating to `OtpVerificationScreen`.

---

## 3. Evaluation of Client Check Hypotheses

| Question | Answer | Code Evidence |
| :--- | :--- | :--- |
| Does the app explicitly distinguish test numbers from real numbers? | **No** | `PhoneValidator` (`phone_validator.dart:1-88`) and `SupabaseAuthRepository` (`auth_repository.dart:68-105`) have zero hardcoded or configured test-number lists. |
| Does the app use a local flag for phone-auth availability? | **No** | Only `bootstrapResult.isReady && bootstrapResult.client != null` is checked (`auth_repository.dart:46`). |
| Does the app reject real numbers before calling Supabase? | **No** | Real Indian 10-digit mobile numbers matching `^[6-9]\d{9}$` pass `PhoneValidator` cleanly and trigger `client.auth.signInWithOtp`. |
| Does the app check an environment variable or feature flag? | **No** | `EnvConfig` (`env_config.dart:51-114`) contains only `APP_ENV`, `APP_NAME`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `LIVEKIT_WSS_URL`, `ALLOWED_PRODUCTION_SUPABASE_HOSTS`. |
| Does Flutter misinterpret Supabase provider status? | **Yes (Error Collapsing)** | `_mapAuthErrorMessage` (`auth_repository.dart:336-341`) collapses **any** GoTrue `AuthException` containing `'sms'`, `'provider'`, or `'phone'` (even `sms_send_failed` or downstream carrier/DLT errors when Phone Auth IS enabled) into `"Phone sign-in is not available for this configuration. Check Supabase SMS settings."` |

---

## 4. Is Supabase Contacted for Real Numbers & Why Do Test Numbers Work?

- **Yes, Supabase IS contacted for real numbers:**  
  Because `PhoneValidator` passes and `PhoneEntryScreen` displays the `_mapAuthErrorMessage` result (`lines 336-341`) rather than `supabase_unconfigured` (`line 48`), `network_error` (`line 90`), or `timeout` (`line 85`), the app has initialized `SupabaseClient` against `odfnltinkpjwsafvjbon`, sent `POST /auth/v1/otp`, and received an HTTP `AuthException` response from Supabase GoTrue.
- **Why test numbers work:**  
  Supabase GoTrue evaluates **Test Phone Numbers** (`Test Phone Numbers and OTPs`) inside GoTrue before calling an external SMS provider or `Send SMS` Auth Hook. As established in `docs/stage4/stage4_44_1_cloud_runtime_acceptance_report.md`, Phone Auth was enabled on `odfnltinkpjwsafvjbon` and two configured test accounts signed in with static test OTPs — which requires Phone Auth enabled in GoTrue, **not** an operational SMS gateway.
- **Why real Indian (`+91`) numbers fail at GoTrue:**  
  Real numbers fall through the test-number map to live SMS dispatch. If `odfnltinkpjwsafvjbon` lacks configured/valid SMS provider credentials, has an incomplete `Send SMS` hook, or its upstream SMS provider rejects `+91` (trial-account destination restriction, India Geo-Permissions disabled, or missing India TRAI DLT Entity ID / Sender Header / Template ID), GoTrue returns an `AuthException` mentioning `sms` / `provider` / `phone` (e.g., `Error sending confirmation otp to provider`, `Unsupported phone provider`, or `sms_send_failed`), which Flutter immediately converts into `"Phone sign-in is not available for this configuration. Check Supabase SMS settings."`

---

## 5. Existing Auth Test Coverage Review

Inspected all files in `test/features/auth/` and `test/security/stage4_39_batch3_security_test.dart`:
- `test/features/auth/phone_validator_test.dart` (`lines 1-63`): Tests E.164 normalization, `+91` regex `[6-9]\d{9}`, international numbers, and 6-digit OTP validation. Confirms real Indian numbers (`9876543210` -> `+919876543210`) are accepted client-side.
- `test/features/auth/auth_provider_and_flow_test.dart` (`lines 42-265`): Uses `FakeAuthRepository` (`requestPhoneOtp` throws a fixed `'Could not send OTP right now.'` when `failRequestOtp = true`). Does **not** exercise `SupabaseAuthRepository._mapAuthErrorMessage`.
- `test/features/auth/auth_ui_and_routing_test.dart` (`lines 18-174`): Uses `FakeAuthRepository`; never exercises real GoTrue `AuthException` payloads from `SupabaseAuthRepository`.
- **Coverage Gap:** There is currently **no unit test** testing `SupabaseAuthRepository` / `_mapAuthErrorMessage` against `AuthException` variants (`phone_provider_disabled`, `sms_send_failed`, `over_sms_send_rate_limit`, or invalid phone payloads).

---

## 6. Required Staging Supabase Dashboard Settings (`odfnltinkpjwsafvjbon`)

*(Note: `supabase/config.toml` governs local CLI/Docker only, not Cloud project `odfnltinkpjwsafvjbon`.)*

If real SMS OTP delivery to `+91` mobile numbers is required on staging:

1. **Supabase Dashboard -> Authentication -> Providers -> Phone:**
   - Ensure **Enable Phone provider** is ON.
   - Configure and save a supported **SMS Provider** (e.g., Twilio, MessageBird, Textlocal, Vonage) with live credentials and a valid Sender/Messaging Service SID, **or** enable and point **Authentication -> Hooks -> Send SMS Hook** to an active Edge Function / webhook backed by an SMS gateway.
2. **India (`+91`) SMS Compliance & Provider Settings:**
   - Ensure **Geo-Permissions** in the SMS provider account permit **India (`+91`)**.
   - Ensure the SMS provider account is **not** restricted by trial-mode verified-number-only sending.
   - Ensure **TRAI DLT compliance** (approved Principal Entity ID, approved 6-character Sender Header, and approved OTP SMS Template ID whose exact text matches GoTrue's `SMS Message` template or the `Send SMS` hook payload).
3. **Inspection Note Without Changing Settings:**
   - Inspect **Supabase Dashboard -> Logs -> Auth Logs** on `odfnltinkpjwsafvjbon` immediately after a rejected Send OTP attempt (or check `err.code` / GoTrue HTTP response body) to see whether GoTrue returned `phone_provider_disabled` (no provider configured) or `sms_send_failed` (upstream SMS gateway / India DLT rejection).

---

## 7. Recommended Minimal Fix (Not Implemented — Audit Only)

1. **Cloud Configuration (Required for real SMS):** Configure the staging SMS provider (or `Send SMS` Auth Hook) and India DLT/Geo-Permissions in Cloud project `odfnltinkpjwsafvjbon`, OR keep staging strictly on Supabase **Test Phone Numbers** until production SMS/DLT onboarding is complete.
2. **Minimal Flutter Improvement (`lib/features/auth/data/auth_repository.dart`, when approved):**
   - Log `err.code` safely alongside `err.statusCode` at `line 78`:
     `'OTP request rejected (status: ${err.statusCode}, code: ${err.code}).'` (no phone numbers, OTPs, tokens, or raw upstream messages logged).
   - Refine `_mapAuthErrorMessage(err, isVerification: false)` (`lines 336-341`) so it distinguishes configuration/disabled errors vs upstream SMS delivery failures:
     - `code == 'phone_provider_disabled'` or `lower.contains('phone provider')` / `lower.contains('unsupported phone provider')` -> `"Phone sign-in is not available for this configuration. Check Supabase SMS settings."`
     - `code == 'sms_send_failed'` or `lower.contains('error sending')` / `lower.contains('sending confirmation')` -> `"Could not deliver the verification SMS to this number right now. Please try again later."`
     - Invalid phone rejection (`code == 'validation_failed'` / `lower.contains('invalid phone')`) -> `"Enter a valid mobile number with country code."`
     - Otherwise fall through to `"Unable to send OTP. Please try again."` (`line 344`).

---

## 8. Regression Tests Needed (When Fix Is Approved)

Add unit tests for `SupabaseAuthRepository` (`requestPhoneOtp` / `mapAuthErrorMessage`):
1. `phone_provider_disabled` / `"Unsupported phone provider"` maps to configuration unavailable message.
2. `sms_send_failed` / `"Error sending confirmation otp to provider"` maps cleanly to SMS delivery failure message without confusing it with disabled configuration.
3. `429` / `over_sms_send_rate_limit` maps to rate-limit message.
4. `SocketException` and `TimeoutException` retain `'network_error'` and `'timeout'`.
5. Unconfigured `SupabaseBootstrapResult` returns `'supabase_unconfigured'`.
6. Safe logging check confirms phone numbers and secrets are never emitted on `AuthException`.
7. Existing `phone_validator_test.dart`, `auth_provider_and_flow_test.dart`, and `auth_ui_and_routing_test.dart` continue passing.
