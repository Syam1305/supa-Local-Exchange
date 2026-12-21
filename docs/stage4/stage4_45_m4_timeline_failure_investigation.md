# LocalExchange — Stage 4.45 M4: Investigation of M3 Timeline Rendering Test Failure

**Workspace:** `C:\Projects\LocalExchange`  
**Status:** Investigation Complete — No production or test fix applied (awaiting approval).  
**Origin of Defect:** Test-code scroll interaction combined with lazy `ListView` extent estimation, triggered by M4's insertion of `_ModeratorDecisionCard` into `ModeratorDisputeDetailScreen`.

---

## 1. Executive Summary

The timeline data pipeline, JSON parsing, provider state, and `_TimelineCard` production widget are all **functioning correctly**. `_sampleDetail()` populates all three timeline events (`allocation.reserved`, `exchange.disputed`, `dispute.claimed`), `ModeratorDisputeDetail.fromJson()` and `ModeratorTimelineEvent.fromJson()` parse them accurately, `ModerationDetailNotifier` exposes them to `ModeratorDisputeDetailScreen`, and `_TimelineCard` always renders the `'Objective Event Timeline'` heading and event rows inside the detail `ListView`.

The failure at `test/features/moderation/moderator_dashboard_test.dart:1176` is caused by **overshooting past the true bottom of the `ListView` during the preceding `scrollUntilVisible` call**:

1. In `test/features/moderation/moderator_dashboard_test.dart:1152-1156`, `tester.scrollUntilVisible(find.textContaining('Indiranagar Metro Gate B'), 250, scrollable: detailScrollable)` runs on an `800×600` test viewport (`ListView` viewport height `544.0`).
2. Because `ListView` builds children lazily via `SliverList`, before children `9..12` (`_TimelineCard` and `_MessagesCard`) are laid out, `SliverList` overestimates `maxScrollExtent` (`1562.29` vs. true `1228.0`).
3. When `_AllocationAndSessionCard` (child `8`) becomes partially visible after two `250px` drags (`pixels = 500.0`), `find.textContaining('Indiranagar Metro Gate B')` matches its child at `Rect.fromLTRB(36.0, 864.0, 764.0, 896.0)`. `WidgetController.dragUntilVisible` (`package:flutter_test/src/controller.dart:2482`) exits its loop and calls `Scrollable.ensureVisible(element(finder))` (`duration: Duration.zero`).
4. `ScrollPosition.ensureVisible` (`package:flutter/src/widgets/scroll_position.dart:838-839, 873`) computes `getOffsetToReveal` (`alignment: 0.0`) = `1308.0`, clamps it against the **overestimated** `maxScrollExtent` (`1562.29`), and synchronously calls `jumpTo(1308.0)` **without pumping a frame**. Note that `1308.0` is already `80.0 px` past the true `maxScrollExtent` (`1228.0`).
5. Immediately afterward, `test/features/moderation/moderator_dashboard_test.dart:1176` calls `tester.scrollUntilVisible(find.text('Objective Event Timeline'), 250, scrollable: detailScrollable)`. On the first downward drag (`Offset(0, -250)`), `pixels` advances to `1558.0`, `ListView` finally lays out `_TimelineCard` and `_MessagesCard` (discovering true `maxScrollExtent = 1228.0`), and `'Objective Event Timeline'` (at scroll offset `1404.0`) is placed at `globalY = -98.0..-74.0` — **154 px above the top of the viewport** (`offstage`).
6. Because `find.text(...)` uses `skipOffstage: true` by default, `finder.evaluate()` remains empty (`0`) while all 50 downward drags keep pushing away from the target (only stretching the Material 3 `StretchingOverscrollIndicator` from `-98.0` to `-130.0`). After `maxIteration == 0`, `dragUntilVisible` calls `element(finder)` -> `finder.evaluate().single`, throwing `StateError: Bad state: No element`.

M4 contributed indirectly by adding `_ModeratorDecisionCard` (`lib/features/moderation/presentation/moderator_dispute_detail_screen.dart:310-322`), which shifted `_AllocationAndSessionCard` and `_TimelineCard` downward in the `ListView` so that `Indiranagar Metro Gate B`'s `getOffsetToReveal` offset (`1308.0`) landed past the true `maxScrollExtent` (`1228.0`) while `maxScrollExtent` was still overestimated.

---

## 2. Exact Failing Test and Stack Trace

- **File:** `test/features/moderation/moderator_dashboard_test.dart`
- **Group:** `Stage 4.45 M3 — Dispute Detail Screen & Privacy States`
- **Test:** `Detail renders timeline, chronological messages, empty messages, missing optional fields, and error states cleanly`
- **Failing Line:** `test/features/moderation/moderator_dashboard_test.dart:1176`

```text
--- TIMELINE SCROLL DIAGNOSTICS ---
Scrollable count: 1
ListView count: 1
Stored scrollable count: 1
Timeline heading count: 0
--- END DIAGNOSTICS ---
══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞════════════════════════════════════════════════════
The following StateError was thrown running a test:
Bad state: No element

When the exception was thrown, this was the stack:
#0      Iterable.single (dart:core/iterable.dart:694:25)
#1      WidgetController.element (package:flutter_test/src/controller.dart:888:30)
#2      WidgetController.dragUntilVisible.<anonymous closure> (package:flutter_test/src/controller.dart:2482:38)
<asynchronous suspension>
#3      TestAsyncUtils.guard.<anonymous closure> (package:flutter_test/src/test_async_utils.dart:130:27)
<asynchronous suspension>
#4      WidgetController.scrollUntilVisible.<anonymous closure> (package:flutter_test/src/controller.dart:2439:7)
<asynchronous suspension>
#5      TestAsyncUtils.guard.<anonymous closure> (package:flutter_test/src/test_async_utils.dart:130:27)
<asynchronous suspension>
#6      main.<anonymous closure>.<anonymous closure> (file:///C:/Projects/LocalExchange/test/features/moderation/moderator_dashboard_test.dart:1176:9)
<asynchronous suspension>
#7      testWidgets.<anonymous closure>.<anonymous closure> (package:flutter_test/src/widget_tester.dart:192:15)
<asynchronous suspension>
#8      TestWidgetsFlutterBinding._runTestBody (package:flutter_test/src/binding.dart:1952:5)
<asynchronous suspension>
<asynchronous suspension>
(elided one frame from package:stack_trace)
```

---

## 3. Reproduction Results

| Command | Environment Notes | Result |
| :--- | :--- | :--- |
| `flutter analyze` | Run in `C:\Projects\LocalExchange` (`BypassSandbox: true` because sandboxed shell denied access to `C:\flutter\`) | **PASS** — `No issues found! (ran in 20.1s)` |
| `flutter test --no-pub test/features/moderation/moderator_dashboard_test.dart --plain-name "Detail renders timeline, chronological messages, empty messages, missing optional fields, and error states cleanly" -r expanded --timeout 30s` | Run with `NO_PROXY=127.0.0.1,localhost` so `flutter_tester` local WebSocket IPC does not route through `http://127.0.0.1:57948` | **FAIL** (reproduced cleanly at `moderator_dashboard_test.dart:1176` with `StateError: Bad state: No element`) |
| `flutter test --no-pub test/features/moderation/moderator_claim_and_resolution_test.dart -r expanded --timeout 30s` | Run with `NO_PROXY=127.0.0.1,localhost` | **PASS** — `00:03 +7: All tests passed!` |

---

## 4. Data-Flow Trace from Fixture to UI

1. **Test Fixture (`test/features/moderation/moderator_dashboard_test.dart:252-394`):**
   - `_sampleDetail(disputeId: 'disp-1')` constructs JSON containing `'timeline'` (`lines 343-365`) with 3 events:
     - `{'id': 'evt-1', 'event_type': 'allocation.reserved', 'actor_role': 'cash_provider', ...}`
     - `{'id': 'evt-2', 'event_type': 'exchange.disputed', 'actor_role': 'cash_provider', ...}`
     - `{'id': 'evt-3', 'event_type': 'dispute.claimed', 'actor_role': 'moderator', ...}`
   - `FakeModerationRepository.fetchDisputeDetail('disp-1')` (`lines 148-154`) calls `detailHandler!('disp-1')` (`lines 1122-1131`), returning `_sampleDetail(disputeId: 'disp-1')`.

2. **JSON Parsing (`lib/features/moderation/domain/moderator_dispute_detail.dart`):**
   - `ModeratorDisputeDetail.fromJson` (`lines 322-404`) reads `json['timeline']` (`line 342`), maps each `Map` via `ModeratorTimelineEvent.fromJson` (`lines 357-366`), and stores it in `timeline` (`line 396`).
   - `ModeratorTimelineEvent.fromJson` (`lines 238-250`) reads `'id'`, `'event_type'` -> `eventType` (`line 243`), `'actor_role'` -> `actorRole` (`line 244`), `'payload'` -> `payload` (`lines 245-247`), and `'created_at'` -> `createdAt` (`line 248`). No key mismatch exists.

3. **Provider & State (`lib/features/moderation/presentation/moderation_provider.dart`):**
   - `ModerationDetailNotifier.loadDispute('disp-1')` (`lines 574-633`) calls `repo.fetchDisputeDetail('disp-1')` (`line 604`) and emits `ModerationDetailState(activeDisputeId: 'disp-1', detail: detail)` (`lines 606-610`).
   - Verified via temporary runtime inspection: `detailState.detail != null`, `detail.timeline.length == 3`, `eventType` list = `[allocation.reserved, exchange.disputed, dispute.claimed]`.

4. **Detail Screen (`lib/features/moderation/presentation/moderator_dispute_detail_screen.dart`):**
   - `_ModeratorDisputeDetailScreenState.initState` (`lines 36-46`) calls `loadDispute(widget.disputeId)` when `canAccessModeration` is `true` (and `ref.listen` at `lines 65-77` handles late readiness).
   - `_buildBody` (`lines 159-337`) verifies `capState.canAccessModeration == true`, non-error/non-loading state, and builds `RefreshIndicator` -> `ListView` (`lines 251-335`) with 13 children:
     - `ModerationReadOnlyBanner` (`line 258`)
     - `SizedBox`, `_DisputeSummaryCard` (`line 308`)
     - `SizedBox`, `_ModeratorDecisionCard` (`lines 310-322`)
     - `SizedBox`, `_ParticipantCardsRow` (`line 324`)
     - `SizedBox`, `_AllocationAndSessionCard` (`line 326`)
     - `SizedBox`, `_TimelineCard(events: detail.timeline)` (`line 328`)
     - `SizedBox`, `_MessagesCard(...)` (`lines 330-333`)

5. **Timeline Widget (`lib/features/moderation/presentation/moderator_dispute_detail_screen.dart:531-579`):**
   - `_TimelineCard` is placed **unconditionally** in `ListView.children`.
   - `_TimelineCard.build` always renders `Text('Objective Event Timeline', style: textTheme.titleMedium)` (`line 546`) regardless of whether `events.isEmpty` (`lines 548-550`) or populated (`lines 551-573`).

6. **Temporary Runtime Widget-Tree & Scroll Evidence (observed, then reverted):**
   - Immediately after `scrollUntilVisible(find.textContaining('Indiranagar Metro Gate B'), 250)` (`line 1152-1156`):
     - `position.pixels = 1308.0`, `position.maxScrollExtent = 1562.2857142857142`, `position.viewportDimension = 544.0`
     - `indRect = Rect.fromLTRB(36.0, 864.0, 764.0, 896.0)` (from the preceding laid-out frame at `pixels = 500.0`; `jumpTo(1308.0)` had not pumped a layout frame yet)
     - `Text` widgets in tree stopped at `• Indiranagar Metro Gate B ...`; `_TimelineCard` was not yet built (`tlAll = 0`, `tlOn = 0`).
   - After 1 downward drag (`Offset(0, -250)` + `pump(50ms)`):
     - `position.pixels = 1558.0`, `position.maxScrollExtent = 1228.0` (true settled max once children `9..12` laid out)
     - `find.text('Objective Event Timeline', skipOffstage: false)` count = **`1`**
     - `find.text('Objective Event Timeline')` (`skipOffstage: true`) count = **`0`**
     - `tlRect = Rect.fromLTRB(36.0, -98.0, 423.6, -74.0)` (above viewport top `y = 56.0`)
   - After drags 2 and 3 (`Offset(0, -250)`):
     - `pixels` remained `1558.0`, `max` remained `1228.0`, `tlOn` remained `0`, and `tlRect` shifted further negative (`-114.0`, `-130.0`) due to overscroll stretch.

---

## 5. Answers to Investigation Questions (1–12)

1. **Does `_sampleDetail()` populate the timeline?** Yes (`moderator_dashboard_test.dart:343-365`, 3 events).
2. **Does `ModeratorDisputeDetail.fromJson()` parse `timeline`?** Yes (`moderator_dispute_detail.dart:342, 357-366, 396`).
3. **Does `ModeratorTimelineEvent.fromJson()` map `event_type`?** Yes (`moderator_dispute_detail.dart:243`).
4. **Is there a JSON key / Dart field mismatch?** No.
5. **Is the provider returning the expected detail object?** Yes (`detailState.detail != null`, `timeline.length == 3`).
6. **Does the detail screen receive the populated timeline?** Yes.
7. **Does `_TimelineCard` render only when non-empty?** No; `_TimelineCard` always renders its card and `'Objective Event Timeline'` heading, and shows `'No timeline events recorded.'` when empty (`moderator_dispute_detail_screen.dart:546-550`).
8. **Is the heading text different?** No; both `moderator_dispute_detail_screen.dart:546` and `moderator_dashboard_test.dart:1177` use `'Objective Event Timeline'`.
9. **Is the timeline widget omitted due to conditional, loading, or error state?** No; `_TimelineCard` is built when scrolled into layout (`skipOffstage: false` finds 1 element after the first drag), but it is positioned off-screen above the viewport (`y = -98.0..-74.0`).
10. **Is the test navigating to the correct detail screen and using the expected fixture?** Yes (`ModeratorDisputeDetailScreen(disputeId: 'disp-1')` -> `_sampleDetail(disputeId: 'disp-1')`).
11. **Could a recent M4 change have caused a regression in M3?** Yes, indirectly: M4 inserted `_ModeratorDecisionCard` into `ModeratorDisputeDetailScreen` (`moderator_dispute_detail_screen.dart:310-322`), pushing `_AllocationAndSessionCard` and `_TimelineCard` down by ~136 px so that revealing `Indiranagar Metro Gate B` jumped `pixels` to `1308.0` (past the true `1228.0` maxScrollExtent while `SliverList` still estimated `1562.29`), causing the subsequent downward `scrollUntilVisible` to jump to `1558.0` and place `_TimelineCard` above the viewport.
12. **Is the failure caused by `scrollUntilVisible` or missing widget?** It is caused by the interaction between two consecutive `tester.scrollUntilVisible(..., 250)` calls on a lazy `ListView` with uneven child heights and an unpumped `Scrollable.ensureVisible` jump (`controller.dart:2482`). `scrollUntilVisible` is both where the failure surfaces and part of the mechanism that overshoots `_TimelineCard`.

---

## 6. Root Cause & Origin Classification

- **Primary Origin:** **Test code** (`test/features/moderation/moderator_dashboard_test.dart:1151-1180`), triggered by **M4 layout growth** in `ModeratorDisputeDetailScreen` (`lib/features/moderation/presentation/moderator_dispute_detail_screen.dart:310-322`) interacting with Flutter's lazy `ListView` (`SliverList`) `estimateMaxScrollOffset` + `WidgetController.scrollUntilVisible` (`package:flutter_test/src/controller.dart:2417-2484`).
- **Production Bug Status:** **No production timeline bug exists.** In real usage, continuous frame pumping and `BallisticScrollActivity` clamp `pixels` to `maxScrollExtent` (`1228.0`), where `_TimelineCard` (`1404.0`) and `_MessagesCard` are cleanly visible. (Note: `SingleChildScrollView` + `Column` would avoid lazy `SliverList` height-estimation skew altogether for a fixed ~13-card detail view, though it is not required to fix the test and `ListView` works correctly in production.)

---

## 7. M4 Contribution Assessment

M4 (`docs/stage4/stage4_45_m4_moderator_claiming_and_resolution_report.md`) added `_ModeratorDecisionCard` at `lib/features/moderation/presentation/moderator_dispute_detail_screen.dart:310-322` (above `_ParticipantCardsRow` and `_AllocationAndSessionCard`). Before M4, `_AllocationAndSessionCard` sat ~136 px higher, so `getOffsetToReveal` for `Indiranagar Metro Gate B` did not overshoot past `maxScrollExtent` in a way that placed `_TimelineCard` above the viewport on the next `250px` drag. Additionally, M4 could not execute `flutter test` at the time due to sandbox restrictions (`stage4_45_m4_moderator_claiming_and_resolution_report.md:15-17`), leaving this test-scroll sensitivity undetected.

---

## 8. Recommended Minimal Fix

Keep all production code and all existing timeline, chronological-order, privacy, and message assertions intact. Fix only the scroll sequence in `test/features/moderation/moderator_dashboard_test.dart`:

1. **Settle layout after `scrollUntilVisible` for `Indiranagar Metro Gate B` (`line 1156`):**
   Add `await tester.pumpAndSettle();` right after `scrollUntilVisible(find.textContaining('Indiranagar Metro Gate B'), ...)`.
   - Pumping settles `ListView` layout and clamps the overshot `ScrollPosition` (`1308.0` -> `1228.0`), bringing both `Indiranagar Metro Gate B` (at `1308.0`, `globalY = 136.0`) and `Objective Event Timeline` (at `1404.0`, `globalY = 232.0`) cleanly inside the `56.0..600.0` viewport, as well as the messages below it (`1550..1772`).
   - Also settle with `await tester.pumpAndSettle();` after any remaining `scrollUntilVisible` calls (or check `find.text('Objective Event Timeline').evaluate().isEmpty` before scrolling) so `Scrollable.ensureVisible` cannot leave an unpumped `jumpTo` in an unsettled layout state.
2. **Remove the temporary `// --- TIMELINE SCROLL DIAGNOSTICS ---` print block** (`lines 1159-1175`) that was added during prior debugging of `moderator_dashboard_test.dart`.

*(Alternative/complementary defensive option in the test: use `await tester.ensureVisible(find.text('Objective Event Timeline'))` only if already built, or scroll with `pumpAndSettle()` after each `scrollUntilVisible`.)*

---

## 9. Files That Would Need Modification

- **Only 1 file:** `test/features/moderation/moderator_dashboard_test.dart` (lines `1151-1212` / removing the `1159-1175` print block and adding `await tester.pumpAndSettle();` after `scrollUntilVisible`).
- **Production files needing modification:** **None.** (`moderator_dispute_detail.dart`, `moderator_dispute_detail_screen.dart`, `moderation_provider.dart`, `moderation_repository.dart`, and `moderator_claim_and_resolution_test.dart` require zero changes.)

---

## 10. Risks and Regression Tests Required

- **Risks:**
  - Low risk if modifying only `moderator_dashboard_test.dart`; adding `pumpAndSettle()` after `scrollUntilVisible` has no production impact and will fail fast if any infinite animation is accidentally introduced on `ModeratorDisputeDetailScreen`.
  - Keep `Scrollable` assertions strict (`findsOneWidget` on `'Objective Event Timeline'`, all 3 event types, chronological order `dy` check, messages, deleted-message tombstone, and `'No chat messages recorded...'` for `disp-empty`) — do not relax or delete any assertion.
- **Required Regression Verification Commands (after fix is approved and applied):**
  1. `flutter analyze`
  2. `flutter test --no-pub test/features/moderation/moderator_dashboard_test.dart -r expanded --timeout 30s`
  3. `flutter test --no-pub test/features/moderation/moderator_claim_and_resolution_test.dart -r expanded --timeout 30s`
  4. `flutter test --no-pub` (full suite)
