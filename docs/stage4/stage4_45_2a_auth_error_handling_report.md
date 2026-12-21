# LocalExchange — Stage 4.45 Batch 2A: Authentication Error Handling Report (`REL-01`)

**Date:** 2026-12-11  
**Workspace:** `C:\Projects\LocalExchange`  
**Previous Milestone:** Stage 4.45.1 Read-Only Dispute Reliability Audit  
**Scope:** Fix `REL-01` only (`lib/features/matching/data/matching_repository.dart`) plus focused unit tests and regression checks. No migrations, Cloud changes, UI edits (`Batch 2B`), or Git operations.

---

## 1. Root Cause

In `SupabaseMatchingRepository._mapPostgrestError` (`lib/features/matching/data/matching_repository.dart`), only the application-defined database markers `UNAUTHORIZED_ACTION`, `UNAUTHORIZED`, `NOT_PROVISIONED`, and `ACCOUNT_SUSPENDED` were mapped to `AuthFailureException`. When PostgREST rejected an expired bearer token with `code = 'PGRST301'` or message `'JWT expired'`, or if an `AuthException` surfaced during an RPC call, it fell through to a generic `UnexpectedAppException` (`code: 'rpc_error'` / `*_unexpected`). As a result:
- Callers (`MatchesNotifier`, UI) did not treat expired-token failures as authentication failures (`session_expired`).
- `IdempotencyKeyManager.handleFailure` only clears pending keys on `ValidationException`, `AuthFailureException`, or `ConfigurationException`, leaving expired-session keys cached instead of rotating cleanly.

---

## 2. Files Changed

| File | Change Type | Purpose |
|---|---|---|
| `lib/features/matching/data/matching_repository.dart` | Modified | Unified RPC invocation via `_invokeRpc`, added `PGRST301` + `\bjwt\s+expired\b` and `AuthException` mapping to `AuthFailureException(code: 'session_expired')`, added `@visibleForTesting` `rpcCaller` / `hasAuthenticatedUserOverride` hooks for isolated unit testing. |
| `test/features/matching/matching_repository_auth_error_test.dart` | Created | Added 6 unit tests covering `PGRST301`, `JWT expired`, unrelated PostgREST errors, network failures (`SocketException`, `TimeoutException`), secret/header redaction, and `MatchesNotifier` non-retry / non-signout behavior. |
| `docs/stage4/stage4_45_2a_auth_error_handling_report.md` | Created | Batch 2A verification report. |

*(Confirmed untouched: all SQL migrations, `supabase/config.toml`, dispute UI files for Batch 2B, and unrelated repositories.)*

---

## 3. Exact Implementation Details

1. **Expired JWT Detection (`lib/features/matching/data/matching_repository.dart:91-94, 443-451`):**
   - Added word-boundary case-insensitive pattern `RegExp(r'\bjwt\s+expired\b', caseSensitive: false)`.
   - In `_mapPostgrestError`, normalized `err.code?.trim().toUpperCase()` and checked `pgCode == 'PGRST301' || _jwtExpiredPattern.hasMatch(msg)`.
   - Returns constant `AuthFailureException('Your session has expired. Please sign in again.', code: 'session_expired')`.
   - Domain expiration codes (`ALLOCATION_EXPIRED`, `REQUEST_EXPIRED`) do **not** match `\bjwt\s+expired\b` and preserve `ValidationException`.
   - Raw server messages, `details`, `hint`, JWTs, and `Authorization` headers are never copied into exposed exception messages.
2. **Centralized RPC Error Guard (`lib/features/matching/data/matching_repository.dart:103-147`):**
   - Consolidated all 8 matching RPC methods (`fetchMyMatchRequests`, `createMatchRequest`, `respondToMatchRequest`, `proposeMeetingPoint`, `respondToMeetingProposal`, `confirmExchangeCompletion`, `cancelAllocation`, `openExchangeDispute`) through `_invokeRpc(...)`.
   - Added `on AuthException catch (err)` -> throws `AuthFailureException('Your session has expired. Please sign in again.', code: err.code ?? err.statusCode ?? 'session_expired')` while logging only status code (`AppLogger.warning`).
   - Preserved exact `TimeoutException` (`code: 'timeout'`), `SocketException` (`code: 'network_error'`), and existing PostgREST mappings without automatic RPC retries or duplicate `signOut()` calls.

---

## 4. Tests Added & Regression Results

### New Focused Tests (`test/features/matching/matching_repository_auth_error_test.dart`)
1. `maps PostgREST PGRST301 (case-insensitive) to AuthFailureException` — verifies direct mapping (`PGRST301`, `' pgrst301 '`) and end-to-end `openExchangeDispute` + `fetchMyMatchRequests` throwing `AuthFailureException(code: 'session_expired')` with zero auto-retries (`rpcCalls == 1`, `2`).
2. `maps JWT expired message to AuthFailureException without misclassifying unrelated expiry errors` — verifies null/`401` PostgREST `'JWT expired'` and `AuthException` `'JWT expired'`, while `ALLOCATION_EXPIRED` and `REQUEST_EXPIRED` remain `ValidationException`.
3. `preserves unrelated PostgREST error mappings` — verifies `DISPUTE_ALREADY_EXISTS`, `UNAUTHORIZED`, and unknown `23503` FK error retain existing exception types/codes.
4. `preserves network failure mappings (SocketException and TimeoutException)` — verifies end-to-end `NetworkException` (`network_error` and `timeout`).
5. `never leaks JWT tokens or authorization headers in exposed error messages` — verifies `eyJ...`, `Bearer`, and `Authorization` injected in server error fields never appear in `AuthFailureException.message` or `toString()`.
6. `MatchesNotifier surfaces AuthFailureException without side-effect sign-out or auto-retry` — verifies `openDisputeCallCount == 1`, `authRepo.signOutCallCount == 0`, and key rotation on subsequent retry after `AuthFailureException`.

### Verification Commands & Actual Outputs

| Command | Result | Exact Count / Exit Code |
|---|---|---|
| `flutter test test/features/matching/matching_repository_auth_error_test.dart test/features/matching/exchange_dispute_test.dart test/features/matching/exchange_session_lifecycle_test.dart test/features/matching/matching_provider_and_flow_test.dart test/features/auth/auth_provider_and_flow_test.dart` | **PASS** | `29/29` passed (`FOCUSED_EXIT=0`) |
| `flutter analyze` | **PASS** | `No issues found!` (`ANALYZE_EXIT=0`) |
| `flutter test` | **PASS** | `116/116` passed (`ALL_TESTS_EXIT=0`) |

---

## 5. Remaining Limitations

- Sibling repositories (`discovery_repository.dart`, `intent_repository.dart`, `identity_repository.dart`) still use their own separate `_mapPostgrestError` methods without `PGRST301` / `JWT expired` checks and were intentionally left untouched in Batch 2A due to strict scope (`REL-01` in matching repository only).
- Batch 2B items (`UI-01` `OpenDisputeSheet` error scoping, `UI-02` `resolved_completed` copy, and `QA-01` UI/replay tests) remain pending for the next approved batch.

---

## 6. Workspace Preservation Verification

- **Git `HEAD`:** `4874f3c4e004257d938a66eba182c94e96ad567a` (matches expected)
- **`supabase/config.toml` SHA-256:** `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A` (matches expected)
- **`git diff --check`:** exited with code `0`
- **Cloud / Migrations / Git History / Dispute UI:** Unmodified
