# LocalExchange — ONB-01 & ONB-02 Authentication Error Remediation Report

**Date:** 2026-12-18  
**Workspace:** `C:\Projects\LocalExchange`  
**Target Files:**
- `lib/features/auth/data/auth_repository.dart` (modified)
- `test/features/auth/auth_repository_error_and_logging_test.dart` (created & fixed)

**Verdict:** `FIXED`  
> Remediation for ONB-01 and ONB-02 is implemented and verified in Windows PowerShell against the full Flutter test suite (`170/170` passing), all authentication tests (`21/21` passing), focused ONB-01/ONB-02 tests (`10/10` passing), `flutter analyze` (`No issues found!`), `dart format` (`0 changed`), and `git diff --check` (`exit 0`).

---

## 1. Confirmed Root Causes

### ONB-01 — Authentication error-mapping misclassification
1. **Over-broad SMS/provider keyword matching:** `_mapAuthErrorMessage` collapsed any non-verification `AuthException` whose lowercase message contained `'sms'`, `'provider'`, or `'phone'` into `"Phone sign-in is not available for this configuration. Check Supabase SMS settings."`, misclassifying `sms_send_failed`, provider authentication failures, invalid phone responses, and unrelated auth errors as disabled SMS configuration.
2. **Collapsed bootstrap diagnostics:** `_requireClient()` mapped `SupabaseBootstrapStatus.configurationError` and `SupabaseBootstrapStatus.initializationFailed` alongside `unconfigured` to `code: 'supabase_unconfigured'`, hiding initialization and configuration errors behind a generic unconfigured code.
3. **Missing `AuthRetryableFetchException` handling:** `requestPhoneOtp` and `verifyPhoneOtp` did not catch `AuthRetryableFetchException` (which extends `AuthException`), allowing offline transport failures to fall into generic auth error messages instead of `network_error`.
4. **Structured `otp_invalid` precedence bug caught during test execution:** During initial test execution (`task-3123`), Test 2 failed because `lower.contains('expired')` ran before checking `rawCode == 'otp_invalid' || rawCode == 'invalid_otp'`, misclassifying `AuthException('Token has expired or is invalid', statusCode: '403', code: 'otp_invalid')` as `otp_expired`.

### ONB-02 — Authentication diagnostic logging gaps and raw exception exposure
1. **Missing safe diagnostic fields:** `AuthException` warning logs logged `statusCode` only and omitted `code` and error `category`, making failed OTP diagnostics unnecessarily opaque.
2. **Raw unexpected error logging:** Unexpected `catch (err)` blocks passed raw `err` objects to `AppLogger.error(...)` (`err.toString()`), risking leakage of sensitive exception payloads if upstream exceptions embedded phone numbers, OTPs, headers, tokens, or provider details.

### Test Compilation & Analyzer Fixes Applied
1. **`gotrue 2.27.3` `AuthRetryableFetchException` constructor:** `gotrue-2.27.3\lib\src\types\auth_exception.dart` defines `AuthRetryableFetchException({String message = 'AuthRetryableFetchException', super.statusCode})`. Updated the retryable-network test in `test/features/auth/auth_repository_error_and_logging_test.dart` to pass named `message: 'ClientException with SocketException: Connection refused'`.
2. **Unused import removal:** Removed unused `import 'dart:async';` from line 1 of `test/features/auth/auth_repository_error_and_logging_test.dart`.

---

## 2. Implemented Remediation (`lib/features/auth/data/auth_repository.dart`)

### ONB-01 Fixes
- **Granular auth exception classification (`_classifyAuthException`, `@visibleForTesting mapAuthException`):**
  - Distinguishes `rate_limited` (`429`, rate-limit messages/codes).
  - Restricts `auth_config_error` (`phone_provider_disabled`) strictly to disabled/missing provider indicators (`phone_provider_disabled`, `otp_disabled`, `'phone provider is disabled'`, `'unsupported phone provider'`, `'phone logins are disabled'`, `'sms provider is not configured'`, `'missing sms provider'`).
  - Checks explicit `rawCode == 'otp_invalid' || rawCode == 'invalid_otp'` before substring `'expired'` matching during OTP verification, preventing GoTrue's combined `'Token has expired or is invalid'` message from overriding an explicit invalid-OTP error code while preserving `otp_expired` for expired tokens.
  - Separates `sms_provider_auth_failure` (`sms_provider_auth_failed`, e.g., Twilio `20003` / `401` / credential errors) from `sms_delivery_failure` (`sms_send_failed`, e.g., `Error sending confirmation otp`, `21608`, `21211`, `21614`, carrier/DLT/sender-pool errors).
  - Maps `invalid_phone` (`invalid_phone`, phone `validation_failed`, E.164/format validation messages) cleanly without misclassifying as disabled SMS settings.
  - Handles `AuthRetryableFetchException` before `AuthException` (`allowRetryableNetworkMapping: true`) plus `SocketException` and `IOException` as `network_error`, separate from `TimeoutException` (`timeout`).
  - Preserves a safe sanitized fallback (`auth_unexpected` / `unexpected`) when an error does not match any known category.
- **Distinct bootstrap error mapping (`_mapBootstrapFailure`):**
  - `unconfigured` -> `code: 'supabase_unconfigured'`
  - `configurationError` -> `code: 'supabase_configuration_error'` (with static `bootstrapResult.message`)
  - `initializationFailed` -> `code: 'supabase_initialization_failed'`
- **Testability without bypassing production flow:** Added optional `@visibleForTesting` `requestOtpCaller` (`AuthOtpRequester`) and `verifyOtpCaller` (`AuthOtpVerifier`) parameters while keeping the `AuthRepository` interface and `SupabaseAuthRepository` production call paths intact.

### ONB-02 Fixes
- **Metadata-only safe logging:**
  - `AuthException` warnings log only operation, `category`, `status` (`err.statusCode ?? 'none'`), and sanitized `code` (`_sanitizeErrorCode(err.code)` constrained to `^[a-z0-9_.-]{1,48}$`, defaulting to `'none'`).
  - Bootstrap failures log `category: bootstrap_unavailable` and `bootstrap_status: ${bootstrapResult.status.name}`.
  - Non-`AuthException` `IOException` and unexpected `catch (err)` paths log only `category` and `err.runtimeType`, never raw `err` objects or raw exception messages.
  - User-facing `AuthFailureException` messages remain static safe strings free of phone numbers, OTPs, tokens, SIDs, and keys.

---

## 3. Verification Suite (`test/features/auth/auth_repository_error_and_logging_test.dart`)

Covers all 10 scenarios against `SupabaseAuthRepository` with captured `debugPrint` logs:
1. Invalid phone number (`invalid_phone`, `validation_failed`) without SMS-settings misclassification.
2. Invalid OTP (`otp_invalid` even with `'Token has expired or is invalid'`, `401`) mapped to `invalid_otp`.
3. Expired OTP (`otp_expired`) mapped to `otp_expired`.
4. SMS provider authentication failure (`20003` / `401` / credentials) mapped to `sms_provider_auth_failed`.
5. SMS provider delivery failure (`sms_send_failed`, `21608`, sender pool error) mapped to `sms_send_failed`.
6. Network timeout (`TimeoutException`) and offline/transport failures (`SocketException`, `AuthRetryableFetchException(message: ...)`).
7. Rate-limit responses (`429`, `over_sms_send_rate_limit`).
8. Provider-disabled config (`phone_provider_disabled`), unknown `AuthException`, unexpected runtime error (`StateError`), and distinct bootstrap failures (`unconfigured`, `configurationError`, `initializationFailed`).
9. Non-leakage check confirming phone numbers (`+919849320413`, `9849320413`), OTP (`654321`), JWT tokens, Twilio Account SID (`AC...`), secrets (`sb_secret_...`), and unsafe error-code suffixes never appear in `AuthFailureException.message`, `AuthFailureException.code`, or captured logs.
10. Safe diagnostic metadata verification confirming `category`, `status`, sanitized `code`, and `'none'` fallback for malformed error codes appear in `AppLogger` output.

---

## 4. Verification Execution Results (Windows PowerShell in `C:\Projects\LocalExchange`)

| Check | Command | Exit Code | Observed Result |
| :--- | :--- | :--- | :--- |
| Dart format check | `dart format --output=none --set-exit-if-changed lib/features/auth/data/auth_repository.dart test/features/auth/auth_repository_error_and_logging_test.dart` | `0` | `Formatted 2 files (0 changed) in 0.06 seconds.` (`task-3129`) |
| Focused ONB-01/ONB-02 tests | `flutter test --no-pub test/features/auth/auth_repository_error_and_logging_test.dart -r expanded --timeout 30s` | `0` | `10/10` passed (`00:00 +10: All tests passed!`, `task-3129`) |
| Authentication feature tests | `flutter test --no-pub test/features/auth/ -r expanded --timeout 30s` | `0` | `21/21` passed (`00:08 +21: All tests passed!`, `task-3133`) |
| Full Flutter test suite | `flutter test --no-pub --timeout 30s` | `0` | `170/170` passed (`00:34 +170: All tests passed!`, `task-3137`) |
| Static analyzer | `flutter analyze` | `0` | `No issues found! (ran in 29.2s)` (`task-3133`) |
| Git whitespace check | `git --no-pager diff --check` | `0` | Clean (`exit 0`, CRLF notices only, `task-3133`) |

---

## 5. Safety & Preservation Confirmations
- Preserved `supabase/config.toml` untouched (SHA-256: `5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E`).
- Made no changes to database migrations, RLS policies, Supabase Cloud settings, authentication provider settings, or Twilio settings.
- Introduced no hardcoded OTPs, auth bypasses, or live user registration tests.
- Executed no Git commit, push, reset, stash, or discard operations.
- Verified no sensitive values (OTPs, phone numbers, tokens, SIDs, or API keys) are logged or exposed in UI error messages.
