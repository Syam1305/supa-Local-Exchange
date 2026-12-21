# LocalExchange — Stage 4.45 Batch 2C: Final Regression & Preservation Report

**Date:** 2026-12-11  
**Workspace:** `C:\Projects\LocalExchange`  
**Previous Batches:** Stage 4.45 Batch 2A (`REL-01`) & Batch 2B (`UI-01`, `UI-02`, `QA-01`)  
**Scope:** Final local verification and preservation audit only. Zero code, test, SQL, Cloud, role, config, or Git history modifications.

---

## 1. Executive Summary

| Verification Area | Status | Summary |
|---|---|---|
| Batch 2A (`REL-01` Expired JWT Handling) | **PASS** | Verified in `matching_repository.dart` and `matching_repository_auth_error_test.dart` (`6/6` passed): `PGRST301`, `JWT expired`, and `AuthException` map cleanly to `AuthFailureException(code: 'session_expired')` with zero JWT/header leakage, zero silent retries, and zero duplicate sign-out side effects. |
| Batch 2B (`UI-01` & `UI-02` Dispute UI Hardening) | **PASS** | Verified across `open_dispute_sheet.dart`, `matches_provider.dart`, `match_request.dart`, `match_request_detail_screen.dart`, and `exchange_dispute_test.dart` (`10/10` passed): dispute errors remain sheet-scoped and clear on retry/dismissal without erasing unrelated provider errors; `resolved_completed` displays moderator completion copy without pending-confirmation text; normal `awaiting_dual_confirmation` and `resolved_cancelled` UI states remain intact. |
| Combined Flutter Regression Suite | **PASS** | Ordered checks `1–5` (`6/6`, `10/10`, `3/3`, `9/9`, `5/5`) and full `flutter test` (`120/120`) exited with code `0`. |
| Flutter Static Analysis | **PASS** | `flutter analyze` reported `No issues found!` (`ANALYZE_EXIT=0`). |
| Git Working-Tree Scope & Preservation | **PASS** | `git diff --check` exited `0`; `HEAD` (`4874f3c4e004257d938a66eba182c94e96ad567a`) and `supabase/config.toml` SHA-256 (`2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A`) verified unchanged; zero unexpected edits. |
| Migration & Cloud Preservation | **PASS** | Local (`24`) and Cloud (`24`, latest `20261210160000`) migrations unchanged; Cloud `platform_users` unchanged (`2` active `'user'`, `0` moderators); Cloud data unchanged (`intents=2`, `mr=1`, `alloc=1`, `sess=1`, `disp=0`, `rep=2`, `idem=13`). |
| Sibling Repository Expired-JWT Handling | **NOT VERIFIED / DEFERRED** | Outside Batch 2 scope (`discovery_repository.dart`, `intent_repository.dart`, `identity_repository.dart` retain prior `_mapPostgrestError` behavior). |
| Live Cloud Dispute & Replay Runtime E2E | **NOT VERIFIED / BLOCKED** | `resolve_exchange_dispute` remains **BLOCKED** on Cloud (`0` moderator accounts, no moderator UI); live Cloud `open_exchange_dispute` and dropped-response replay were intentionally not run during local verification. |

---

## 2. Batch 2A Verification Results (`REL-01` — **PASS**)

Inspected `lib/features/matching/data/matching_repository.dart` and `test/features/matching/matching_repository_auth_error_test.dart`:
- **`PGRST301` & `JWT expired` Classification:** `_mapPostgrestError` normalizes `err.code?.trim().toUpperCase() == 'PGRST301'` and matches `\bjwt\s+expired\b` (case-insensitive) to return constant `AuthFailureException('Your session has expired. Please sign in again.', code: 'session_expired')`. `_invokeRpc` also catches SDK `AuthException` and maps it to `AuthFailureException` (`code: err.code ?? err.statusCode ?? 'session_expired'`).
- **Preservation of Other Errors:** Domain expiry (`ALLOCATION_EXPIRED`, `REQUEST_EXPIRED`), validation errors (`DISPUTE_ALREADY_EXISTS`, etc.), unknown PostgREST codes (`23503`), `SocketException` (`network_error`), and `TimeoutException` (`timeout`) preserve their exact existing types and codes.
- **No Secret Leakage / No Unsafe Retries:** Returns constant user messages; logs only status/error codes (`AppLogger.warning`); executes each RPC once without auto-retry; `MatchesNotifier` surfaces `AuthFailureException` with `authRepo.signOutCallCount == 0` while rotating pending idempotency keys via `IdempotencyKeyManager.handleFailure`.

---

## 3. Batch 2B Verification Results (`UI-01` & `UI-02` — **PASS**)

Inspected `lib/features/matching/presentation/widgets/open_dispute_sheet.dart`, `lib/features/matching/presentation/matches_provider.dart`, `lib/features/matching/presentation/match_request_detail_screen.dart`, `lib/features/matching/domain/match_request.dart`, and `test/features/matching/exchange_dispute_test.dart`:
- **Error Isolation (`UI-01`):** `OpenDisputeSheet` maintains local `_localError` state, uses `ref.watch(matchesProvider.select((s) => s.isSubmitting))`, clears `_localError` at the start of `_submit()`, on dropdown changes, on Close tap, and in `dispose()` with `if (!mounted) return;` guards. `MatchesNotifier.openExchangeDispute` invokes optional `onError` with `clearError: false` so unrelated `matchesProvider.errorMessage` values are neither displayed inside the sheet nor accidentally wiped, while `state.isSubmitting` preserves duplicate-submission prevention and modal `pop(updated)` behavior.
- **Confirmed/Resolved State Copy (`UI-02`):** `MatchAllocationSummary.isResolvedCompleted` (`status == 'resolved_completed'`) drives `_DualConfirmationSection` to show `"Dispute resolved as completed by moderation. Reserved capacity has been finalized."`, `"Exchange Resolved as Completed — Reserved capacity finalized on the server."`, and `"Not required (resolved by moderator)"` for unconfirmed confirmation rows—eliminating contradictory `"Pending your confirmation"` / `"Both participants independently confirmed..."` text while preserving `awaiting_dual_confirmation` (`in_progress`) and `resolved_cancelled` representations.

---

## 4. Combined Regression Test Results (**PASS**)

All tests executed sequentially in the required order on Windows with loopback proxy bypass (`NO_PROXY=127.0.0.1,localhost`):

| Order | Check | Result | Count / Output | Exit Code |
|---|---|---|---|---|
| 1 | `flutter test test/features/matching/matching_repository_auth_error_test.dart` | **PASS** | `6/6` passed (`All tests passed!`) | `0` |
| 2 | `flutter test test/features/matching/exchange_dispute_test.dart` | **PASS** | `10/10` passed (`All tests passed!`) | `0` |
| 3 | `flutter test test/features/matching/matching_provider_and_flow_test.dart` | **PASS** | `3/3` passed (`All tests passed!`) | `0` |
| 4 | `flutter test test/features/matching/exchange_session_lifecycle_test.dart` | **PASS** | `9/9` passed (`All tests passed!`) | `0` |
| 5 | `flutter test test/features/auth/auth_provider_and_flow_test.dart` | **PASS** | `5/5` passed (`All tests passed!`) | `0` |
| 6 | Full `flutter test` | **PASS** | `120/120` passed (`All tests passed!`) | `0` |
| 8 | `git diff --check` | **PASS** | Clean (CRLF working-copy warnings only) | `0` |

---

## 5. Flutter Analyzer Results (**PASS**)

| Check | Output | Exit Code |
|---|---|---|
| `flutter analyze` | `No issues found! (ran in 13.1s)` | `0` |

---

## 6. Git Working-Tree Classification (**PASS** — Zero Unexpected Changes)

- **Git `HEAD`:** `4874f3c4e004257d938a66eba182c94e96ad567a`
- **`supabase/config.toml` SHA-256:** `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A`

| Classification | Paths |
|---|---|
| **Pre-existing Stage 4 changes (Stages 4.39–4.45.1)** | `M supabase/config.toml`; `M android/app/build.gradle.kts`, `M android/app/src/main/AndroidManifest.xml`, `M ios/Runner/Info.plist`, `?? android/app/proguard-rules.pro`, `?? android/app/src/main/res/xml/`; `?? supabase/migrations/20261209154000..20261210160000` (4 files), `?? supabase/tests/verify_stage4_*.sql` (4 files); `M lib/app/config/env_config.dart`, `M lib/app/router/app_router.dart`, `M lib/core/logging/app_logger.dart`, `?? lib/core/network/idempotency_key_manager.dart`, `M lib/features/auth/...`, `M lib/features/diagnostics/...`, `M lib/features/intents/...`, `?? lib/features/matching/domain/exchange_dispute.dart`, `M lib/features/onboarding/...`, `M lib/features/settings/...`, `M test/features/auth/auth_provider_and_flow_test.dart`, `M test/features/intents/intents_provider_and_flow_test.dart`, `M test/features/matching/matching_provider_and_flow_test.dart`, `?? test/security/` (4 files); `?? docs/stage4/stage4_43_*`, `stage4_44_*`, `stage4_45_1_*` *(Note: `matching_repository.dart`, `match_request.dart`, `match_request_detail_screen.dart`, `matches_provider.dart`, `open_dispute_sheet.dart`, and `exchange_dispute_test.dart` also contain pre-existing Stage 4.39–4.40 edits below the Stage 4.45 Batch 2 deltas).* |
| **Approved Stage 4.45 Batch 2A changes (`REL-01`)** | `M lib/features/matching/data/matching_repository.dart`; `?? test/features/matching/matching_repository_auth_error_test.dart`; `?? docs/stage4/stage4_45_2a_auth_error_handling_report.md` |
| **Approved Stage 4.45 Batch 2B changes (`UI-01`, `UI-02`, `QA-01`)** | `M lib/features/matching/domain/match_request.dart`, `M lib/features/matching/presentation/matches_provider.dart`, `M lib/features/matching/presentation/widgets/open_dispute_sheet.dart`, `M lib/features/matching/presentation/match_request_detail_screen.dart`, `M test/features/matching/exchange_dispute_test.dart`; `?? docs/stage4/stage4_45_2b_dispute_ui_hardening_report.md` |
| **Approved Stage 4.45 Batch 2C output** | `?? docs/stage4/stage4_45_2c_final_regression_report.md` |
| **Unexpected / Unrelated changes** | **None (`0`)** |

---

## 7. Migration & Cloud Preservation Results (**PASS**)

Read-only verification against Cloud `odfnltinkpjwsafvjbon`:
- **Local Migrations:** `24` `.sql` files in `supabase/migrations/` (zero SQL migrations added in Batch 2A or Batch 2B).
- **Cloud Migrations:** `mig_cnt = 24`, `latest_version = 20261210160000`.
- **Cloud Roles & Accounts:** `platform_users` contains `2` `active` `'user'` accounts (`0` moderator/admin accounts provisioned).
- **Cloud Data Unchanged:** `auth_cnt = 2`, `intents_cnt = 2`, `mr_cnt = 1`, `alloc_cnt = 1`, `sess_cnt = 1`, `disp_cnt = 0`, `rep_cnt = 2`, `idem_cnt = 13`.

---

## 8. Known Limitations

1. **Moderator Resolution Blocked on Cloud (`BLOCKED`):** Zero Cloud moderator/admin accounts exist and no moderator resolution UI exists in Flutter, so `resolve_exchange_dispute` cannot be verified end-to-end on live Cloud.
2. **Sibling Repository `PGRST301` Mapping (`NOT VERIFIED` / Deferred):** `discovery_repository.dart`, `intent_repository.dart`, and `identity_repository.dart` were outside Batch 2A scope and do not yet share `PGRST301` / `JWT expired` mapping.
3. **In-Memory Idempotency Keys Across App Restart (`IDM-01`):** `IdempotencyKeyManager` stores retry keys in memory only (process termination resets pending client keys; `open_exchange_dispute` remains guarded server-side by `UNIQUE (allocation_id)`).
4. **Live Cloud Runtime Checks Not Run in Batch 2 (`NOT VERIFIED`):** Batch 2B UI fixes and live Cloud `open_exchange_dispute` / dropped-response replay were verified locally with Flutter tests (`120/120`), not yet exercised on Cloud emulators in Stage 4.45.

---

## 9. Final Local Readiness Decision

- **Stage 4.45 Batch 2 (2A + 2B + 2C) Local Acceptance:** **PASS** (120/120 Flutter tests, `flutter analyze` 0 issues, clean working-tree scope & preservation).
- **Full Production Release Readiness:** **NOT VERIFIED / BLOCKED** (Android Play Store release signing keystore, R8 release verification, Cloud moderator provisioning/tooling, and Cloud E2E dispute resolution remain pending outside local tests).

---

## 10. Recommended Next Stage

Await explicit approval for **Stage 4.45 Batch 3**:
1. Run controlled Cloud staging runtime checks for idempotency replay/conflict on clean cancellable staging intents (without unsafe test hooks) and rebuilt Cloud-staging APK smoke verification of Batch 2A/2B changes.
2. Decide separately whether to extend `PGRST301` handling to sibling repositories (`discovery`, `intents`, `identity`) and whether to provision a controlled staging moderator account/workflow before testing live Cloud dispute opening + resolution E2E.
