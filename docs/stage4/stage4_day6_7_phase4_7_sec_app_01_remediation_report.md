# LocalExchange — SEC-APP-01 Report Submission Lifecycle Remediation Report

**Date:** 2026-12-23  
**Workspace:** `C:\Projects\LocalExchange`  
**Git HEAD Verified:** `d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495` (unchanged)  
**Basis:** `docs/stage4/stage4_day6_7_phase4_6_sec_app_01_report_dismissal_investigation.md`  
**Overall Verification Verdict:** **BLOCKED** (Implementation, formatting, `flutter analyze`, and `git diff --check` completed with 0 issues; runtime `flutter test` execution blocked by host `http_proxy` rejecting `flutter_tester` loopback WebSocket connections with HTTP 403)

---

## 1. Root Cause Addressed

The SEC-APP-01 investigation identified two interacting defects:

1. **Unprotected modal dismissal during active report submission:**  
   `showSubmitReportSheet` used `showModalBottomSheet` defaults (`isDismissible: true`, `enableDrag: true`) without a `PopScope`. While the header `Close` button was disabled when `isSubmitting == true`, backdrop taps, swipe-down drags, and Android system back could still pop the sheet mid-submission. Furthermore, Flutter's `BottomSheet` drag handler invokes `Navigator.pop(context)` directly rather than `Navigator.maybePop(context)`, meaning `PopScope` alone cannot block swipe-down dismissal.
2. **Unconditional provider reset on sheet open/reopen:**  
   `_SubmitReportSheetState.initState` unconditionally called `ReportSubmissionNotifier.clear()`, and `clear()` unconditionally reset `ReportSubmissionState.initial()`. Reopening `SubmitReportSheet` while an in-flight RPC was still running wiped `isSubmitting: true`, unlocked form inputs and submission controls, bypassed `ReportSubmissionNotifier.submitReport`'s concurrency guard, and broke late completion rendering because confirmation was previously stored only in widget-local `_submittedSummary`.

---

## 2. Exact Files Changed

### Modified Application Files
1. `lib/features/trust/presentation/widgets/submit_report_sheet.dart`
2. `lib/features/trust/presentation/trust_provider.dart`

### Modified Test Files
3. `test/features/trust/trust_provider_test.dart`
4. `test/features/trust/trust_ui_and_routing_test.dart`

### Documentation Created
5. `docs/stage4/stage4_day6_7_phase4_7_sec_app_01_remediation_report.md`

No unrelated Flutter files, trust repositories, models, migrations, SQL tests, or dependencies were modified.

---

## 3. Implementation Details

### A. Modal Route & Sheet Dismissal Protection (`lib/features/trust/presentation/widgets/submit_report_sheet.dart`)
- **`showSubmitReportSheet` (line 24):** Added `enableDrag: false` on `showModalBottomSheet` so `BottomSheet`'s drag handler cannot call `Navigator.pop(context)` directly and bypass `PopScope`.
- **`SubmitReportSheet.build` (lines 118–285):** Wrapped both the confirmation view and form view in `PopScope(canPop: !isSubmitting, ...)`:
  - While `isSubmitting == true`, backdrop taps (`ModalBarrier` calling `Navigator.maybePop`), Android system back (`maybePop`), swipe-down drags (`enableDrag: false`), and the top-right Close `IconButton` (`onPressed: isSubmitting ? null : ...`) are all blocked.
  - While `isSubmitting == false` (idle, after error, or on `"Report Submitted"`), normal dismissal via Close/Done button, backdrop tap, and Android system back remains preserved.
- **Reopened Sheet Lifecycle Sync (lines 60–117, 255–278):**
  - `_SubmitReportSheetState.initState` reads `ref.read(reportSubmissionProvider).isSubmitting` into `_tracksActiveProviderState`. Only when `!initialState.isSubmitting` does it schedule `clear()` (also re-checking `!ref.read(reportSubmissionProvider).isSubmitting` before calling).
  - `_SubmitReportSheetState.build` resolves `submittedSummary = _submittedSummary ?? (_tracksActiveProviderState ? submissionState.lastSubmitted : null)` and `visibleError = _tracksActiveProviderState ? submissionState.errorMessage : null`.
  - This prevents flashing stale results from prior finished sessions on newly opened idle sheets while ensuring that a reopened sheet during an active submission continues showing the disabled form, `"Submitting safety report..."` text, and `LexPrimaryButton(isLoading: true)` spinner—and automatically transitions to `"Report Submitted"` or displays the error + re-enabled retry controls when the in-flight RPC settles.

### B. Provider State & Session Guard (`lib/features/trust/presentation/trust_provider.dart`)
- **`ReportSubmissionNotifier.clear()` (lines 528–533):** Added `if (state.isSubmitting) return;` so active in-flight submission state is never discarded by `clear()`.
- **`ReportSubmissionNotifier.build()` & `submitReport()` generation guard (lines 435–526):** Added `_generation` tracking alongside `_disposed` so sign-out/identity transitions invalidate pre-signout callbacks without aborting live submissions during active UI dismissal/reopening.
- Preserved report categories, description limits (`10–2000` chars), allocation/conversation context requirements, repository contracts, idempotency behavior, duplicate-submission protection, and logging rules.

---

## 4. Regression Tests Added

All requested regression scenarios were implemented using controlled `Completer<void>` gates (without arbitrary delays where controlled futures apply):

1. **`test/features/trust/trust_provider_test.dart`:**
   - Added `'clear() preserves active submission until completion, allows retry after failure, and clears once idle'` verifying:
     - `notifier.clear()` is a no-op while `isSubmitting == true`.
     - Concurrent duplicate `submitReport` calls remain rejected (`submitReportCalls == 1`).
     - Late failure clears `isSubmitting` and surfaces `errorMessage`.
     - Retry after failure succeeds cleanly (`submitReportCalls == 2`).
     - `clear()` resets state once `isSubmitting == false`.
2. **`test/features/trust/trust_ui_and_routing_test.dart` (`group('SubmitReportSheet SEC-APP-01 lifecycle protection')`):**
   - Added `'prevents backdrop, swipe-down, and system-back dismissal while submitting, and preserves idle dismissal'` verifying idle backdrop/back/close dismissal, in-flight blocking of backdrop tap (`(10, 10)`), swipe-down fling, `handlePopRoute()`, and Close button, followed by late completion to `"Report Submitted"` and `"Done"` pop result.
   - Added `'reopening sheet during active submission preserves provider state, blocks duplicates, and reflects late success'` verifying programmatic route pop + sheet reopen preserves `isSubmitting == true`, keeps Submit disabled (`onPressed == null`, `submitReportCalls == 1`), renders spinner + `"Submitting safety report..."`, and updates the reopened sheet to `"Report Submitted"` on late completion.
   - Added `'reopening sheet during active submission surfaces late failure and allows clean retry'` verifying late failure displays on the reopened sheet and subsequent retry succeeds (`submitReportCalls == 2`).

---

## 5. Verification Results

| Check | Command | Outcome | Evidence / Notes |
| :--- | :--- | :---: | :--- |
| **Formatting** | `dart format lib/features/trust/presentation/widgets/submit_report_sheet.dart lib/features/trust/presentation/trust_provider.dart test/features/trust/trust_provider_test.dart test/features/trust/trust_ui_and_routing_test.dart` | **PASS** | `Formatted 4 files (3 changed) in 0.17 seconds.` |
| **Static Analysis** | `flutter analyze` | **PASS** | `Analyzing LocalExchange... No issues found! (ran in 129.0s)` |
| **Diff Whitespace / Conflict Markers** | `git --no-pager diff --check` | **PASS** | Exit code `0` (0 conflict markers / trailing whitespace errors; CRLF/LF warnings only on pre-existing files). |
| **Focused Trust Tests** | `flutter test test/features/trust/trust_provider_test.dart test/features/trust/trust_ui_and_routing_test.dart` | **BLOCKED** | Exit code `1` before loading test suites (`00:00 +0 -2: Some tests failed`). Both suites hit Flutter test harness error: `WebSocketException: Connection to 'http://127.0.0.1:<port>#' was not upgraded to websocket, HTTP status code: 403` because environment variables `http_proxy=http://127.0.0.1:53478` and `https_proxy=http://127.0.0.1:53478` are injected without a loopback exception, causing `flutter_tester` to route `127.0.0.1` WebSocket traffic through the proxy. |
| **Full Flutter Test Suite** | Not run separately (same `flutter_tester` harness failure affects all `flutter test` targets) | **BLOCKED** | Blocked by the same host `http_proxy` WebSocket HTTP 403 loopback restriction; no test suites could load inside this agent runner environment. |

---

## 6. Remaining Limitations

1. **Runtime Flutter test execution pending host shell run without proxy loop:**  
   Because modifying or bypassing the injected `http_proxy` / `https_proxy` proxy restriction is not permitted under agent safety rules, runtime execution of the focused trust tests and full Flutter test suite (`0` passed / `0` assertion failures / harness blocked at isolate load) must be executed by the owner in a standard local terminal where `127.0.0.1` is not routed through `127.0.0.1:53478`.
2. **Idle swipe-down behavior:**  
   Setting `enableDrag: false` disables swipe-down dismissal for `showSubmitReportSheet` in both idle and active states (whereas backdrop tap, Android system back, and the top-right Close button continue working normally whenever `isSubmitting == false`). Enabling drag-when-idle while blocking drag-when-submitting would require a custom `ModalBottomSheetRoute` subclass, which was avoided to keep the fix minimal.

---

## 7. Safety & Workspace Confirmation

- Verified current working directory `C:\Projects\LocalExchange` and confirmed Git `HEAD` remains `d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495`.
- No pre-existing working-tree modifications were reverted, stashed, reset, cleaned, committed, or pushed.
- No database migrations, Supabase Cloud resources, protected local database `supabase_db_local_exchange`, or native PostgreSQL instances were modified or accessed.
- No dependencies were added or upgraded.
