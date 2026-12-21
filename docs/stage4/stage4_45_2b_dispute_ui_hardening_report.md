# LocalExchange — Stage 4.45 Batch 2B: Dispute UI Hardening & Widget Tests Report

**Date:** 2026-12-11  
**Workspace:** `C:\Projects\LocalExchange`  
**Previous Milestone:** Stage 4.45 Batch 2A (`REL-01` PASS — `116/116` tests)  
**Scope:** Fix `UI-01`, `UI-02`, and `QA-01` test coverage in local Flutter code & tests only. Zero changes to `matching_repository.dart`, SQL migrations, `supabase/config.toml`, Cloud state, moderator auth, or Git history.

---

## 1. Root Causes (`UI-01` & `UI-02`)

1. **`UI-01` (Shared Dispute Sheet Error State):** `OpenDisputeSheet` (`lib/features/matching/presentation/widgets/open_dispute_sheet.dart`) watched global `matchesProvider.errorMessage` and called `ref.read(matchesProvider.notifier).clearError()` before submitting. Failed dispute submissions wrote into `matchesProvider.errorMessage` (leaking onto `MatchRequestDetailScreen` after sheet dismissal), while prior unrelated Matches errors appeared inside a newly opened dispute sheet or risked accidental clearing.
2. **`UI-02` (Contradictory `resolved_completed` Confirmation Copy):** `MatchAllocationSummary.isCompleted` (`lib/features/matching/domain/match_request.dart`) includes both `'completed'` and `'resolved_completed'`. Consequently, `_DualConfirmationSection` (`lib/features/matching/presentation/match_request_detail_screen.dart`) rendered `"Both participants independently confirmed completion of the offline exchange."` alongside `"Pending your confirmation"` / `"Waiting for <peer>"` whenever a moderator resolved completion without both participants having independently confirmed.

---

## 2. Files Changed

| File | Change Type | Purpose |
|---|---|---|
| `lib/features/matching/domain/match_request.dart` | Modified | Added `isResolvedCompleted => status == 'resolved_completed'` helper without altering backend status semantics. |
| `lib/features/matching/presentation/matches_provider.dart` | Modified | Added optional `onError` callback on `MatchesNotifier.openExchangeDispute` so scoped sheets receive dispute errors locally without mutating or clearing global `matchesProvider.errorMessage`. |
| `lib/features/matching/presentation/widgets/open_dispute_sheet.dart` | Modified | Isolated sheet errors in local `_localError` state (reset on submit, reason change, Close tap, and dispose), watched `isSubmitting` via `ref.select`, and removed global `clearError()` / `state.errorMessage` coupling. |
| `lib/features/matching/presentation/match_request_detail_screen.dart` | Modified | Updated `_DualConfirmationSection` to show moderator-resolved completion subtitle, banner, and `"Not required (resolved by moderator)"` for unconfirmed confirmation rows on `resolved_completed`, leaving `awaiting_dual_confirmation` and `completed` unchanged. |
| `test/features/matching/exchange_dispute_test.dart` | Modified | Added 4 widget tests (`UI-01` & `UI-02`) covering all 10 `QA-01` regression scenarios. |
| `docs/stage4/stage4_45_2b_dispute_ui_hardening_report.md` | Created | Batch 2B implementation and verification report. |

---

## 3. Exact Implementation Details

1. **Scoped Dispute Error State (`UI-01`):**
   - `MatchesNotifier.openExchangeDispute` (`lib/features/matching/presentation/matches_provider.dart:514-590`) accepts optional `void Function(String message)? onError`. When supplied, `clearError: false` avoids clearing unrelated provider errors and caught errors invoke `onError(message)` without overwriting `matchesProvider.errorMessage`.
   - `OpenDisputeSheet` (`lib/features/matching/presentation/widgets/open_dispute_sheet.dart:33-199`) maintains `String? _localError`, resets it at the start of `_submit()`, on dropdown reason changes, on `Close` button tap, and on `dispose()`, guards async callbacks with `if (!mounted) return;`, and uses `ref.watch(matchesProvider.select((s) => s.isSubmitting))` so loading disable/spinner and duplicate-submit protection work identically.
2. **State-Specific Resolved Completion UI (`UI-02`):**
   - `MatchAllocationSummary.isResolvedCompleted` (`lib/features/matching/domain/match_request.dart:245`) identifies moderator-completed disputes.
   - `_DualConfirmationSection` (`lib/features/matching/presentation/match_request_detail_screen.dart:975-1055`):
     - When `isResolvedCompleted` is `true`, displays `'Dispute resolved as completed by moderation. Reserved capacity has been finalized.'` and banner `'Exchange Resolved as Completed — Reserved capacity finalized on the server.'`.
     - Any confirmation timestamp already recorded displays `'Confirmed (...)'`; any unconfirmed side shows `'Not required (resolved by moderator)'` instead of `'Pending your confirmation'` or `'Waiting for ...'`.
     - Standard `'awaiting_dual_confirmation'` (`in_progress`) and `'completed'` paths retain their exact previous copy and behavior.

---

## 4. Tests Added & Verification Results

### Added `QA-01` Tests (`test/features/matching/exchange_dispute_test.dart`)
1. `UI-01: dispute error stays scoped inside sheet, clears on dismiss and retry, ignores unrelated provider errors, and preserves duplicate guard` — proves unrelated provider errors do not show inside `OpenDisputeSheet` and are not cleared by dispute attempts, dispute errors render only inside `OpenDisputeSheet`, starting a new submission clears the prior local error immediately while disabled loading blocks duplicate taps (`openDisputeCallCount == 2`), dismissing removes local error state across reopens, and successful submit pops cleanly to the disputed state.
2. `UI-02: resolved_completed shows completed moderator copy with no pending-confirmation text` — verifies `'Exchange resolved (completed)'`, moderator completion text, `'Not required (resolved by moderator)'`, and absence of `'Pending your confirmation'`, `'Waiting for LEX-'`, `'Both participants independently confirmed completion'`, and `'Confirm Exchange Completed'`.
3. `UI-02: normal awaiting_dual_confirmation preserves pending confirmation state` — verifies `'Pending your confirmation'` and `'Confirm Exchange Completed'` continue displaying when viewer has not yet confirmed.
4. `UI-02: resolved_cancelled retains cancelled representation and hides completion card` — verifies `'Cancelled (resolved)'`, resolution banner/summary, and `'Exchange Completion'` hidden.

### Commands & Exact Outputs

| Command | Result | Exact Count / Exit Code |
|---|---|---|
| `flutter test test/features/matching/exchange_dispute_test.dart test/features/matching/matching_repository_auth_error_test.dart test/features/matching/matching_provider_and_flow_test.dart test/features/matching/exchange_session_lifecycle_test.dart test/features/auth/auth_provider_and_flow_test.dart` | **PASS** | `33/33` passed (`FOCUSED_EXIT=0`) — confirms Batch 2A (`REL-01`) & matching/auth regression intact |
| `flutter analyze` | **PASS** | `No issues found!` (`ANALYZE_EXIT=0`) |
| `flutter test` | **PASS** | `120/120` passed (`ALL_TESTS_EXIT=0`) |

---

## 5. Workspace Preservation Verification

- **Git `HEAD`:** `4874f3c4e004257d938a66eba182c94e96ad567a` (matches expected)
- **`supabase/config.toml` SHA-256:** `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A` (matches expected)
- **`git diff --check`:** exited with code `0`
- **Excluded targets verified untouched:** `matching_repository.dart`, SQL migrations, Supabase config, Cloud DB, moderator auth, and Git history.

---

## 6. Remaining Known Limitations

- Cloud runtime execution of `open_exchange_dispute` and `resolve_exchange_dispute` remains **NOT VERIFIED / BLOCKED** on Cloud (`0` moderator accounts provisioned; no Flutter moderator resolution UI).
- Sibling repositories (`discovery_repository.dart`, `intent_repository.dart`, `identity_repository.dart`) were not part of Batch 2A/2B scope and still lack `PGRST301` mapping.
- `IdempotencyKeyManager` remains in-memory across cold process termination (`IDM-01`).
