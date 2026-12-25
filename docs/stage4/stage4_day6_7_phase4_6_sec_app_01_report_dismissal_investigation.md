# LocalExchange — SEC-APP-01 Report Submission Lifecycle Investigation

**Date:** 2026-12-22  
**Workspace:** `C:\Projects\LocalExchange`  
**Phase:** Day 6–7 — SEC-APP-01 Investigation (Investigation-Only; No Code Modified)  
**Classification:** **CONFIRMED**

---

## 1. Executive Summary and Verdict

**Verdict: CONFIRMED**

Static inspection of `SubmitReportSheet`, `showSubmitReportSheet`, `ReportSubmissionNotifier`, `SupabaseTrustRepository`, and Flutter SDK `ModalBottomSheetRoute` / `BottomSheet` confirms **SEC-APP-01**:

1. **Unblocked in-flight dismissal (`showSubmitReportSheet` / `SubmitReportSheet`):**  
   `showSubmitReportSheet` (`lib/features/trust/presentation/widgets/submit_report_sheet.dart:18-28`) invokes `showModalBottomSheet` with default `isDismissible: true` and `enableDrag: true`, and `SubmitReportSheet` does not wrap its tree in `PopScope`. While `_SubmitReportSheetState.build` disables the top-right Close `IconButton` when `isSubmitting == true` (`line 162`), **swipe-down drag**, **modal backdrop tap**, and **Android system back** all remain enabled and immediately pop the sheet mid-submission.
2. **Important Flutter framework nuance for remediation:**  
   In Flutter's `ModalBottomSheetRoute` (`flutter/lib/src/material/bottom_sheet.dart:769-773`), `BottomSheet.onClosing` calls `Navigator.pop(context)` directly (not `Navigator.maybePop(context)`). Therefore, adding `PopScope(canPop: !isSubmitting)` alone stops Android system back and `ModalBarrier` backdrop taps (`modal_barrier.dart:230`), **but does not stop swipe-down drag** unless drag is disabled.
3. **Compounding state-corruption bug on dismiss + reopen while in flight:**  
   Because `reportSubmissionProvider` is a non-autoDispose `NotifierProvider` (`trust_provider.dart:527-530`), an in-flight `submitCounterpartyReport` call continues executing after premature dismissal. However, `_SubmitReportSheetState.initState` (`submit_report_sheet.dart:61-65`) unconditionally calls `ref.read(reportSubmissionProvider.notifier).clear()`, and `ReportSubmissionNotifier.clear()` (`trust_provider.dart:522-524`) unconditionally overwrites state with `ReportSubmissionState.initial()` (`isSubmitting: false`) **even while a submission is still running**. Reopening the sheet before the slow network request completes wipes `isSubmitting: true`, re-enables the form and Submit button, bypasses `ReportSubmissionNotifier.submitReport`'s `if (state.isSubmitting) return null;` guard, and causes duplicate-tap `ValidationException(code: 'duplicate_action')` errors or silent loss of the `"Report Submitted"` confirmation.

---

## 2. Exact Files and Functions Inspected

### Application & Test Files (`C:\Projects\LocalExchange`)

| File | Functions / Symbols Inspected | Relevant Lines |
| :--- | :--- | :--- |
| `lib/features/trust/presentation/widgets/submit_report_sheet.dart` | `showSubmitReportSheet`, `SubmitReportSheet`, `_SubmitReportSheetState.initState`, `_submit`, `build` | `11-29`, `58-66`, `74-91`, `94-251` |
| `lib/features/trust/presentation/trust_provider.dart` | `ReportSubmissionNotifier.build`, `submitReport`, `clear`, `reportSubmissionProvider` | `427-530` |
| `lib/features/trust/data/trust_repository.dart` | `SupabaseTrustRepository.submitCounterpartyReport`, `_inFlightActions` guard and `finally` cleanup | `305-420` |
| `lib/features/trust/presentation/widgets/block_counterparty_dialog.dart` | `showBlockCounterpartyDialog`, `BlockCounterpartyDialog` (comparison baseline using `barrierDismissible: false`) | `1-146` |
| `lib/features/matching/presentation/widgets/open_dispute_sheet.dart` | Open dispute modal comparison (local `_localError`, `matchesProvider.select((s) => s.isSubmitting)`) | `1-180` |
| `lib/features/chat/presentation/exchange_chat_screen.dart` | Caller invoking `await showSubmitReportSheet(...)` | `189-197` |
| `lib/features/matching/presentation/match_request_detail_screen.dart` | Caller invoking `await showSubmitReportSheet(...)` | `277-289` |
| `lib/features/matching/presentation/widgets/discovery_candidate_action_bar.dart` | Verified other `showModalBottomSheet` call sites in `lib/` | `31` |
| `lib/features/moderation/presentation/moderator_dispute_detail_screen.dart` | Verified other `showModalBottomSheet` call sites in `lib/` | `130` |
| `test/features/trust/trust_provider_test.dart` | `ReportSubmissionNotifier` concurrency, refresh, error, and sign-out reset tests | `301-454` |
| `test/features/trust/trust_ui_and_routing_test.dart` | `SubmitReportSheet` categories, length validation, loading spinner, `"Report Submitted"`, error banner tests | `150-320` |

*Global `lib/` scan verified:* Only 5 `showModalBottomSheet` call sites exist across `lib/`, and zero uses of `PopScope`, `isDismissible`, or `enableDrag` exist anywhere in `lib/`.

### Flutter SDK Reference Inspected (`C:\flutter`)

| File | Symbols Inspected | Relevant Lines |
| :--- | :--- | :--- |
| `packages/flutter/lib/src/material/bottom_sheet.dart` | `BottomSheet._handleDragEnd`, `_ModalBottomSheetState.build`, `ModalBottomSheetRoute` (`isDismissible`, `enableDrag`, `barrierDismissible`), `showModalBottomSheet` | `288-323`, `420-427`, `758-780`, `883-884`, `1102-1103`, `1178-1198`, `1302-1303` |
| `packages/flutter/lib/src/widgets/modal_barrier.dart` | `ModalBarrier.build` (`handleDismiss` calling `Navigator.maybePop(context)`) | `207-235` |

---

## 3. Scenario-by-Scenario Analysis

| # | Scenario | Observed Behavior & Trace | Result |
| :---: | :--- | :--- | :--- |
| **1** | **Submit a report and immediately attempt swipe dismissal** | `showSubmitReportSheet` (`submit_report_sheet.dart:18-28`) uses default `enableDrag: true`. `_BottomSheetGestureDetector` tracks vertical drags (`bottom_sheet.dart:420-427`), `_handleDragEnd` (`bottom_sheet.dart:288-323`) invokes `widget.onClosing()`, and `_ModalBottomSheetState` executes `Navigator.pop(context)` (`bottom_sheet.dart:769-773`). **Swipe-down immediately dismisses the sheet while `isSubmitting == true`.** | **Dismissible (Defect Confirmed)** |
| **2** | **Submit a report and tap the modal backdrop** | `showSubmitReportSheet` uses default `isDismissible: true`. `ModalBottomSheetRoute.barrierDismissible` returns `isDismissible` (`bottom_sheet.dart:1103`), passing `dismissible: true` to `AnimatedModalBarrier` (`bottom_sheet.dart:1190-1198`). Tapping the scrim calls `Navigator.maybePop(context)` (`modal_barrier.dart:225-231`), and no `PopScope` exists to intercept it. **Backdrop tap immediately dismisses the sheet while `isSubmitting == true`.** | **Dismissible (Defect Confirmed)** |
| **3** | **Submit a report and press Android system back** | Neither `showSubmitReportSheet` nor `SubmitReportSheet` wraps the route content in `PopScope`. Android system back invokes route pop (`maybePop`) without restriction while `isSubmitting == true`. **System back immediately dismisses the sheet while `isSubmitting == true`.** | **Dismissible (Defect Confirmed)** |
| **4** | **Submit a report and trigger another dismissal/navigation action** | **In-sheet Close button (`submit_report_sheet.dart:160-167`):** Protected (`onPressed: isSubmitting ? null : () => Navigator.of(context).pop()`). Tapping X does nothing during submission. **Programmatic/auth navigation:** Route pops (`Navigator.pop`) or session expiry (`ReportSubmissionNotifier.build()` watching `authProvider`/`identityProvider`, `trust_provider.dart:437-455`) can still exit or reset the modal context. | **Close button blocked; route pop unprotected** |
| **5** | **Simulate a slow network response** | While the sheet stays open, `LexPrimaryButton(isLoading: isSubmitting)` renders a spinner and inputs/chips/Close button are disabled (`submit_report_sheet.dart:94-251`). If the user dismisses the sheet early (Scenarios 1–3), the RPC future keeps executing in `ReportSubmissionNotifier.submitReport` (`trust_provider.dart:457-520`). Neither `exchange_chat_screen.dart:189-197` nor `match_request_detail_screen.dart:277-289` awaits/displays the `SubmittedReportSummary?` return value. When the slow request completes, `_SubmitReportSheetState.mounted` is `false` (`submit_report_sheet.dart:88`), so confirmation is never shown (though `submittedReportsProvider.notifier.refresh()` still executes on success at `trust_provider.dart:499`). | **Result invisible if dismissed** |
| **6** | **Simulate a failed submission followed by retry** | **Sheet remains open:** `submitReport` resets `isSubmitting: false` and sets `errorMessage` (`trust_provider.dart:457-520`); sheet renders error message and re-enables form/Submit button for clean retry. **Sheet dismissed before failure, then reopened while still in flight:** `initState()` runs `clear()` (`submit_report_sheet.dart:61-65`), hiding `isSubmitting: true`. When the prior in-flight failure lands later, `errorMessage` suddenly appears on the newly opened sheet before the user tapped Submit. | **Clean when open; confusing on dismiss+reopen** |
| **7** | **Simulate successful submission while the sheet is still visible** | `submitReport` returns `SubmittedReportSummary`, sets `lastSubmitted`, refreshes `submittedReportsProvider`, and sets `isSubmitting: false` (`trust_provider.dart:457-520`). `_submit` observes `result != null && mounted` (`submit_report_sheet.dart:88-90`) and calls `setState(() => _submittedSummary = result)`, switching the sheet to the `"Report Submitted"` view (`trust_ui_and_routing_test.dart`). Note: once `_submittedSummary != null`, user dismissal via swipe/backdrop/back/Close works normally. | **Works as intended** |
| **8** | **Check whether duplicate submissions remain prevented** | **Single sheet open:** Protected by UI check (`submit_report_sheet.dart:75`), `ReportSubmissionNotifier` (`if (state.isSubmitting) return null;` at `trust_provider.dart:464`), and `SupabaseTrustRepository._inFlightActions` (`trust_repository.dart:345-352`). **Dismiss + reopen while Request #1 is in flight:** `initState -> clear()` resets `reportSubmissionProvider.isSubmitting` back to `false` (`trust_provider.dart:522-524`), bypassing both UI and notifier guards! For the **same** `(target, allocation, conversation)`, `SupabaseTrustRepository._inFlightActions` still blocks the duplicate RPC with `ValidationException(code: 'duplicate_action')` (`'A report submission for this interaction is already in progress.'`). However, for a **different** target/interaction opened before Request #1 finishes, `_inFlightActions` uses a distinct `actionKey` and allows a second concurrent submission. | **Repo blocks same-key concurrency; notifier guard bypassed on reopen** |
| **9** | **Check whether dismissal can leave stale provider state or misleading success/error messages** | **Dismiss after completion (`isSubmitting == false`), then reopen:** `initState -> clear()` resets old `lastSubmitted` and `errorMessage` cleanly. **Dismiss while `isSubmitting == true`, then reopen before completion:** `initState -> clear()` (`submit_report_sheet.dart:61-65`, `trust_provider.dart:522-524`) destroys live `isSubmitting: true` state! Reopened sheet renders idle controls. If Request #1 succeeds while Sheet #2 is open, `ReportSubmissionNotifier` updates `lastSubmitted`, **not** Sheet #2's local `_submittedSummary`, so Sheet #2 stays stuck on the input form with no confirmation. If Request #1 fails while Sheet #2 is open, Request #1's `errorMessage` pops up unexpectedly inside Sheet #2. | **Confirmed state corruption on in-flight reopen** |
| **10** | **Verify whether a report submission can continue safely if the UI is dismissed** | `reportSubmissionProvider` is non-autoDispose (`NotifierProvider`, `trust_provider.dart:527-530`) and `SupabaseTrustRepository.submitCounterpartyReport` holds no `BuildContext`. Therefore, the async RPC, `_inFlightActions.remove(actionKey)` in `finally` (`trust_repository.dart:383`), and `submittedReportsProvider.notifier.refresh()` (`trust_provider.dart:499`) complete safely without widget-lifecycle exceptions (unless sign-out invalidates `ReportSubmissionNotifier.build()`). Safety only breaks for UX consistency when the sheet is reopened mid-flight (Scenario 9). | **Runtime-safe, UX-broken on reopen** |

---

## 4. Direct Answers to Investigation Questions

1. **Is dismissal currently possible while `isSubmitting == true`?**  
   **Yes.** Via swipe-down drag, modal backdrop tap, and Android system back. Only the top-right `IconButton` (`Icons.close`) is disabled.
2. **Does the underlying submission continue after dismissal?**  
   **Yes.** `reportSubmissionProvider` is a non-autoDispose `NotifierProvider`, so `repo.submitCounterpartyReport(...)` and `submittedReportsProvider.notifier.refresh()` keep running to completion (unless invalidated by sign-out).
3. **Can a user accidentally submit duplicate reports by reopening the sheet?**  
   For the **same** `(reportedPublicId, allocationId, conversationId)`, no concurrent duplicate RPC is sent because `SupabaseTrustRepository._inFlightActions` rejects the overlapping `actionKey` (`trust_repository.dart:345-352`), though the user receives an unexpected `duplicate_action` error after seeing an apparently idle form. Once Request #1 completes and `_inFlightActions` releases in `finally` (`line 383`), the user—having never seen `"Report Submitted"` on the reopened sheet—could believe their report failed/cancelled and manually submit a second report (governed then by backend duplicate/rate-limit rules). Additionally, for a **different** target/interaction, the bypassed `isSubmitting` guard allows two concurrent report submissions.
4. **Does provider state recover correctly after dismissal and reopening?**  
   **No, not while the request is in flight.** `_SubmitReportSheetState.initState` calls `ReportSubmissionNotifier.clear()` (`submit_report_sheet.dart:61-65`, `trust_provider.dart:522-524`), erasing `isSubmitting: true` even though the async call is still executing.
5. **Is the report submission result lost or incorrectly presented?**  
   **Yes.** If dismissed before completion, neither `exchange_chat_screen.dart` nor `match_request_detail_screen.dart` displays any fallback snackbar/banner from the return value, and the `_submittedSummary` local field in the disposed `_SubmitReportSheetState` is discarded. Worse, if reopened before completion, success updates `reportSubmissionProvider.lastSubmitted` without updating Sheet #2's local `_submittedSummary`, leaving the user on an unsubmitted form, while a failure injects Sheet #1's error into Sheet #2.
6. **Does the existing UI clearly communicate that submission is in progress?**  
   Partially—when the sheet stays open, `LexPrimaryButton(isLoading: isSubmitting)` displays a loading indicator and form fields + Close button are disabled (`submit_report_sheet.dart:94-251`). However, allowing immediate dismissal creates an inconsistent affordance compared to the disabled Close button, and reopening mid-flight loses the loading indicator completely.
7. **What is the smallest safe fix?**  
   Prevent dismissal during `isSubmitting == true` across all user dismissal vectors AND prevent `clear()` from wiping an active `isSubmitting: true` state (detailed in Section 6).

---

## 5. Root Cause and User-Facing Impact

### Root Causes
1. **Unprotected Modal Route Dismissal (`submit_report_sheet.dart:18-28, 94-251`):**  
   `showSubmitReportSheet` relies on `showModalBottomSheet` defaults (`isDismissible: true`, `enableDrag: true`) and omits `PopScope(canPop: !isSubmitting)`. Only the header `IconButton` checks `isSubmitting`.
2. **Unsafe State Reset (`submit_report_sheet.dart:61-65` & `trust_provider.dart:522-524`):**  
   `ReportSubmissionNotifier.clear()` unconditionally resets to `ReportSubmissionState.initial()`, ignoring `state.isSubmitting`. Coupled with `_SubmitReportSheetState.initState()` calling `clear()` unconditionally on open and storing confirmation purely in widget-local `_submittedSummary`, reopening during an in-flight request corrupts UI state synchronization.

### User-Facing Impact
- Users tapping the backdrop, swiping down, or pressing Android Back while submitting over a slow network can prematurely close the sheet and never know whether their safety report succeeded or failed.
- Users who immediately reopen the report sheet to check or retry see an unlocked, idle form; re-tapping Submit produces a confusing `"already in progress"` error for the same interaction or silently fails to show `"Report Submitted"`, risking repeated manual submissions once the first RPC finishes.

---

## 6. Minimal Recommended Remediation (Design Proposal Only — Not Implemented)

1. **Block all three modal dismissal paths while submitting (`submit_report_sheet.dart`):**
   - Wrap the sheet content in `SubmitReportSheet.build` with:
     ```dart
     PopScope(
       canPop: !isSubmitting,
       child: ...
     )
     ```
     This blocks **Android system back** and **`ModalBarrier` backdrop taps** (`ModalBarrier` calls `Navigator.maybePop(context)`, `modal_barrier.dart:230`) only while `isSubmitting == true`, while keeping backdrop tap and system back working normally when idle or after `"Report Submitted"`.
   - Set `enableDrag: false` on `showModalBottomSheet` in `showSubmitReportSheet` (`submit_report_sheet.dart:18-28`)—optionally also `isDismissible: false` if parity with `showBlockCounterpartyDialog`'s `barrierDismissible: false` (`block_counterparty_dialog.dart:17`) is desired. Because `BottomSheet._handleDragEnd` invokes `Navigator.pop(context)` directly (`bottom_sheet.dart:769-773`), setting `enableDrag: false` is **mandatory** unless switching to a custom `ModalBottomSheetRoute`; `PopScope` alone will **not** stop swipe-down dismissal.
2. **Guard `ReportSubmissionNotifier.clear()` against wiping live submissions (`trust_provider.dart:522-524`):**
   ```dart
   void clear() {
     if (state.isSubmitting) return;
     state = const ReportSubmissionState.initial();
   }
   ```
   And in `_SubmitReportSheetState.initState()`, only call `clear()` when `!ref.read(reportSubmissionProvider).isSubmitting` (which `clear()` itself now enforces).
   - Even if a route were somehow dismissed programmatically while a request is in flight and reopened, preserving `isSubmitting: true` prevents duplicate `submitReport` bypasses and keeps the spinner visible until completion. (Optionally, also disable Close only while `isSubmitting`—already implemented—and add a brief subtitle `"Submitting report..."` or rely on the existing `LexPrimaryButton` spinner.)

*Note:* If callers later decide dismissal during slow requests should be allowed, they must bind the `reportSubmissionProvider` state directly (no local `_submittedSummary` split) and surface out-of-band `ScaffoldMessenger` feedback—which is larger and unnecessary given `showBlockCounterpartyDialog` already locks dismissal during submission.

---

## 7. Required Regression Tests (For Future Implementation Phase)

Add/extend tests in `test/features/trust/trust_ui_and_routing_test.dart` and `test/features/trust/trust_provider_test.dart`:

1. **Widget test — Backdrop tap blocked while submitting:** Open `showSubmitReportSheet` with a completer-controlled repository future; submit valid form; tap scrim (`tester.tapAt(const Offset(10, 10))`); verify sheet remains visible (`find.byType(SubmitReportSheet)` finds 1 widget) until completer resolves.
2. **Widget test — Swipe-down drag does not dismiss while submitting:** While completer is pending, fling/drag `SubmitReportSheet` downward; verify sheet remains open.
3. **Widget test — System back (`didPopRoute` / `Navigator.maybePop`) blocked while submitting:** While completer is pending, invoke `tester.binding.handlePopRoute()` (or `Navigator.maybePop`); verify sheet remains open; then complete future with success and verify `"Report Submitted"` appears and subsequent back/backdrop/Close dismisses the sheet.
4. **Widget test — Idle dismissal still works:** Before submitting (and after failure/success), verify Close button, backdrop tap, and system back still dismiss the sheet cleanly.
5. **Provider test — `clear()` no-op while submitting:** Start `submitReport` with a pending completer, invoke `notifier.clear()`, verify `state.isSubmitting` remains `true` and a second `submitReport` call returns `null` without calling the repository again; verify `clear()` succeeds once the future settles.

---

## 8. Safety & Workspace Confirmation

- **Investigation-only compliance verified:** No application source files, tests, Supabase migrations, SQL verification scripts, database instances, Supabase Cloud resources, or project dependencies were modified.
- **Git & protected resources untouched:** No Git commits, pushes, resets, rebases, cleans, or stash operations were performed; protected local database `supabase_db_local_exchange` and Supabase Cloud were not accessed or altered.
