# LocalExchange — Stage 4.45 Batch M3: Flutter Moderator Dashboard & Router Regression Report

**Workspace:** `C:\Projects\LocalExchange`  
**Stage:** Stage 4.45 — Batch M3 (Read-Only Moderator Dashboard + Identity Router Regression Fix)  
**Cloud Deployment Status:** **NOT DEPLOYED** (Local workspace changes only; Cloud remains at 24 migrations and 0 moderator/admin accounts).

---

## 1. Executive Status Summary

| Area | Status | Notes |
| :--- | :--- | :--- |
| M3 Read-Only Moderator UI & Provider Implementation | **PASS (Static / Implemented)** | Integrated `get_my_moderation_capabilities`, `get_moderator_dispute_queue`, and `get_moderator_dispute_detail` with fail-closed state and AAL2 MFA gate. |
| Identity Router Regression Root Cause & Fix | **PASS (Static / Implemented)** | Fixed `ModerationRouterListenable` to subscribe via `ChangeNotifier.addListener` with safe replacement and post-dispose guards. |
| Post-Edit Flutter & Git Verification in Antigravity Sandbox | **BLOCKED / NOT VERIFIED** | Antigravity `run_command` is locked to Standard Sandbox Mode bound to `C:\Users\nsyam\OneDrive\Desktop\supa Localexchange` (`Access is denied` on `AppData\Roaming\.dart-tool` and `supabase/config.toml`, `fatal: not a git repository` on `.git`, and `flutter test` hanging with empty output). |
| Cloud Supabase & Database State | **NOT DEPLOYED / UNTOUCHED** | Zero Cloud writes, zero `db push`, zero `db reset`, zero role/account changes. |

> **Important:** Because post-edit `dart format`, `flutter analyze`, `flutter test`, and `git diff --check` could not run inside the restricted sandbox, M3 runtime/test verification is **NOT VERIFIED** after the final edits and must be executed directly in a normal Windows terminal inside `C:\Projects\LocalExchange`.

---

## 2. M3 Implementation Summary (Read-Only Scope)

Batch M3 implements the read-only Flutter moderator workspace backed by Stage 4.45 M1 security hardening and M2 read RPCs, without claiming, resolving, or mutating disputes or user roles:

### Created Files
- `lib/features/moderation/domain/moderation_capability.dart` — Fail-closed `ModerationCapabilities` and `ModerationAccessReason` models; refuses privileged access unless active, provisioned, privileged role (`moderator`/`admin`), `aal_verified == true`, `reason == 'authorized'`, and `can_access_moderation == true`.
- `lib/features/moderation/domain/moderator_dispute_queue.dart` — `ModeratorQueueFilter` (`active`, `open`, `claimed`, `resolved_completed`, `resolved_cancelled`, `all`), `ModeratorDisputeQueueItem`, and keyset-paginated `ModeratorDisputeQueuePage`.
- `lib/features/moderation/domain/moderator_dispute_detail.dart` — Strictly scoped `ModeratorDisputeDetail` matching `public.get_moderator_dispute_detail(p_dispute_id)` (dispute, allocation, optional session, participant summaries with coarse area and reliability counters only, public venue proposals without GPS coordinates, event timeline, conversation summary, and up to 200 scoped messages).
- `lib/features/moderation/domain/moderation_state.dart` — Immutable `ModerationCapabilityState`, `ModerationQueueState`, and `ModerationDetailState`.
- `lib/features/moderation/data/moderation_repository.dart` — `ModerationRepository` and `SupabaseModerationRepository` calling `get_my_moderation_capabilities`, `get_moderator_dispute_queue`, and `get_moderator_dispute_detail`, plus Supabase MFA TOTP factor lookup/verification and PostgREST/Auth error mapping (`PGRST301`, `MFA_REQUIRED`, `DISPUTE_ACCESS_DENIED`, `ACCOUNT_SUSPENDED`, `FORBIDDEN_MODERATOR_ONLY`).
- `lib/features/moderation/presentation/moderation_provider.dart` — `ModerationCapabilityNotifier`, `ModerationRouterListenable`, `ModerationQueueNotifier`, and `ModerationDetailNotifier`.
- `lib/features/moderation/presentation/moderation_dashboard_screen.dart` — Read-only `ModerationDashboardScreen` (`Overview`, `Queue`, and `Access` views, plus fail-closed `Session Expired`, `ModeratorMfaGateView`, and `ModerationAccessBlockedView` states).
- `lib/features/moderation/presentation/moderation_queue_screen.dart` — Keyset-paginated `ModerationQueueBody` and `ModerationQueueScreen` with filter chips, duplicate suppression, and manual `Refresh` / `Recheck Access`.
- `lib/features/moderation/presentation/moderator_dispute_detail_screen.dart` — Read-only `ModeratorDisputeDetailScreen` rendering summary, privacy-safe participant cards, allocation/session/public-venue summary, chronological timeline, and scoped chat messages (with deleted tombstone handling).
- `lib/features/moderation/presentation/widgets/moderation_status_banner.dart` — `ModerationAccessBlockedView` and `ModerationReadOnlyBanner`.
- `lib/features/moderation/presentation/widgets/moderator_mfa_gate_view.dart` — TOTP step-up verification view (`ModeratorMfaGateView`) and timestamp/currency formatters.
- `lib/features/moderation/presentation/widgets/moderator_dispute_card.dart` — Queue item card widget.
- `test/features/moderation/moderator_dashboard_test.dart` — Unit and widget test suite covering capability model parsing, repository RPC contracts/error mapping, router access guards, MFA gate, suspended/revoked access loss, queue keyset pagination/deduplication/errors, dispute detail rendering/ordering/errors, and router listener forwarding.

### Modified Existing Files
- `lib/app/router/route_names.dart` — Added `moderationPath` (`/moderation`), `moderationQueuePath` (`/moderation/queue`), and `moderationDisputeDetailPath` (`/moderation/disputes/:disputeId`).
- `lib/app/router/app_router.dart` — Switched `GoRouter.refreshListenable` to `moderationRouterListenableProvider`, added fail-closed `/moderation*` redirect rules (ordinary users redirect to `/home`; `mfaRequired` or loading stays on `/moderation` gate rather than queue/detail), and registered the 3 moderation `GoRoute`s.
- `lib/features/settings/presentation/settings_placeholder_screen.dart` — Exposes the `"Moderator Workspace"` (or `"Moderator Workspace (MFA Required)"`) entry tile **only** when server-derived `modCapState.shouldExposeEntryPoint == true`.

### Intentional M3 Scope Exclusions
- No dispute claiming (`claim_exchange_dispute`) or resolution (`resolve_exchange_dispute`) UI or RPC callers.
- No role management, moderator provisioning, or direct table queries bypassing M2 RPCs.

---

## 3. Defects Diagnosed and Fixes Applied

### 3.1 Identity Router Notification Regression (`lib/features/moderation/presentation/moderation_provider.dart`)
- **Reported Symptom:** `test/features/identity/identity_ui_and_routing_test.dart` (`Failed provisioning blocks access to Home, allows Retry, and opens Profile Setup`) failed at line 96 with `Found 0 widgets with text "Home — Authenticated Shell"`.
- **Root Cause:**
  1. `appRouterProvider` (`lib/app/router/app_router.dart:42`) switched `GoRouter.refreshListenable` from `identityRouterListenableProvider` to `moderationRouterListenableProvider`.
  2. `ModerationRouterListenable` previously wrote `ref.listen(identityRouterListenableProvider, (_, _) { notifyListeners(); });`. Because `identityRouterListenableProvider` is a `Provider<IdentityRouterListenable>` that returns a single `ChangeNotifier` instance, calling `notifyListeners()` inside `IdentityRouterListenable` notifies `ChangeNotifier` listeners (`addListener`), **not** Riverpod `ref.listen`.
  3. When `IdentityNotifier.updateProfile()` completed onboarding (`profileCompleted: false` -> `true`), `identityProvider.status` stayed `IdentityProvisioningStatus.ready`. Therefore `ModerationCapabilityNotifier` (`ref.watch(identityProvider.select((s) => s.status))`) did not rebuild, `ModerationRouterListenable` never called `notifyListeners()`, and `GoRouter.redirect` left the user on `/profile-setup` instead of redirecting to `/home`.
- **Exact Correction (`lib/features/moderation/presentation/moderation_provider.dart:199-260`):**
  - Attached directly to `ref.read(identityRouterListenableProvider)` via `_identityListenable.addListener(_notifyIfActive)`.
  - Preserved `ref.listen<IdentityRouterListenable>(identityRouterListenableProvider, ...)` to detach from the old instance (`removeListener`) and attach to the new instance without duplicate registration.
  - Added `bool _disposed` guard inside `_notifyIfActive()`, `_identitySub`, `_modSub`, and `dispose()`, and detached `_identityListenable.removeListener(_notifyIfActive)` before closing subscriptions and calling `super.dispose()`.
  - Preserved `_modSub` (`moderationCapabilityProvider` selector) and all fail-closed authorization checks.

### 3.2 Additional M3 Issues Resolved During Test Investigation
1. **`_createModerationContainer` `FakeAsync` deadlock (`test/features/moderation/moderator_dashboard_test.dart`):** Removed `await Future<void>.delayed(Duration.zero)` from the shared widget-test helper before `tester.pumpWidget(...)`; kept explicit microtask pumping + active `container.listen` subscriptions only in the pure non-widget `test(...)` cases so `FakeAsync` does not deadlock.
2. **Infinite capability/queue refresh loop (`lib/features/moderation/presentation/moderation_provider.dart`):** Removed automatic `unawaited(ref.read(moderationCapabilityProvider.notifier).refresh())` calls on `ModerationQueueNotifier` and `ModerationDetailNotifier` error paths so `Queue Access Denied` / `Case Access Denied` / `Session Expired` fail closed without cycling `loading -> ready -> queue fetch -> denied` forever.
3. **`ModeratorDisputeDetailScreen` deep-link / capability-load readiness (`lib/features/moderation/presentation/moderator_dispute_detail_screen.dart:28-64`):** Guarded `initState()` so `loadDispute` is not called while `moderationCapabilityProvider` is still loading, added `ref.listen<bool>(moderationCapabilityProvider.select((s) => s.canAccessModeration), ...)` to trigger loading as soon as capability becomes authorized, and added `didUpdateWidget` for `disputeId` changes.
4. **`ModeratorDisputeDetailScreen` lazy `ListView` scrolling in widget test (`test/features/moderation/moderator_dashboard_test.dart`):** Added `tester.scrollUntilVisible(...)` in `Dispute Detail Screen & Privacy States` so cards below the `800x600` fold (`_AllocationAndSessionCard`, `_TimelineCard`, `_MessagesCard`, and empty-message notice) are materialized before assertions.
5. **Added Router Notification Regression Tests (`test/features/moderation/moderator_dashboard_test.dart:586-768`):**
   - `ModerationRouterListenable forwards profile completion, auth, and capability changes, and detaches on dispose`
   - `Incomplete profile remains on Profile Setup, completing profile redirects to Home, and sign-out returns to Welcome`

---

## 4. Verification Results & Environment Blocker

### Sandbox Blocker Observed in Current Antigravity Session
- `Get-Location` at command startup returned `C:\Users\nsyam\OneDrive\Desktop\supa Localexchange` rather than `C:\Projects\LocalExchange`.
- Standard Sandbox Mode in this session blocked:
  - `dart.exe format`: `exit 1` (`FileSystemException: Exists failed, path = 'C:\Users\nsyam\AppData\Roaming\.dart-tool' (OS Error: Access is denied, errno = 5)`).
  - `flutter test` (`task-2691` on `identity_ui_and_routing_test.dart`, and earlier `task-2620` / `task-2647`): hung silently with 0-byte task logs and had to be cancelled via `manage_task kill`.
  - `git rev-parse HEAD` / `git status --short` in `C:\Projects\LocalExchange`: `fatal: not a git repository` (sandbox denies access to `C:\Projects\LocalExchange\.git`).
  - `Get-FileHash "C:\Projects\LocalExchange\supabase\config.toml"`: `PermissionDenied / Access is denied`.

### Check Status Matrix (Post-Final-Edit)

| Check | Status | Details / Exit Code |
| :--- | :--- | :--- |
| Isolated identity test (`identity_ui_and_routing_test.dart`) | **BLOCKED / NOT VERIFIED** | `task-2691` hung with empty log in sandbox and was cancelled. (Prior pre-fix failure reported by user: line 96 `Found 0 widgets with text "Home — Authenticated Shell"`.) |
| Complete `identity_ui_and_routing_test.dart` | **BLOCKED / NOT VERIFIED** | Same sandbox blocker as above. |
| All M3 targeted tests (`test/features/moderation/moderator_dashboard_test.dart`) | **BLOCKED / NOT VERIFIED** | Pre-router-fix runs: `task-2508` exited `1` (`+6 -2`); later user manual run passed groups 1–3 (`7/7`) and failed at line 890 prior to scroll fix. Post-final-edit run not executed outside sandbox. |
| `dart format` | **BLOCKED / NOT VERIFIED** | Exited `1` (`Access is denied` on `C:\Users\nsyam\AppData\Roaming\.dart-tool`). |
| `flutter analyze` | **NOT VERIFIED** | Not runnable post-edit inside restricted sandbox (`flutter.bat` hangs). |
| Full `flutter test` suite | **NOT VERIFIED** | Not runnable post-edit inside restricted sandbox. |
| `git diff --check` / `HEAD` / `config.toml` SHA-256 | **BLOCKED / NOT VERIFIED** | Sandbox denied `.git` (`fatal: not a git repository`) and `supabase/config.toml` (`Access is denied`). |

---

## 5. Security & Privacy Regression Checklist (Static Code Verification)

- **Ordinary users hidden/redirected:** `ModerationCapabilities.fromJson` ignores spoofed `is_privileged_role` / `is_admin` / `can_access_moderation` flags when `role` is `'user'` (`lib/features/moderation/domain/moderation_capability.dart:80-103`); `SettingsPlaceholderScreen` renders `"Moderator Workspace"` only when `shouldExposeEntryPoint == true`; `app_router.dart:114-133` redirects ordinary users on `/moderation*` to `/home`. **PASS (Static)**
- **AAL2 mandatory:** `ModerationCapabilities.fromJson` enforces `aalVerified == true && reason == ModerationAccessReason.authorized`; `mfaRequired` routes only to `/moderation` (`ModeratorMfaGateView`), never queue or detail. **PASS (Static)**
- **Suspended/revoked access denied:** `canAccessModeration` requires `isActive && accountStatus == AccountStatus.active`; `ModerationQueueNotifier` and `ModerationDetailNotifier` clear sensitive state on `AuthFailureException` without infinite retry loops. **PASS (Static)**
- **Privacy & RPC boundaries:** `ModerationRepository` calls only M2 RPCs (`get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail`); no direct table queries, phone numbers, UPI IDs, auth UIDs, or exact GPS coordinates are requested or rendered. **PASS (Static)**

---

## 6. Commands Required in Normal Windows Terminal (`C:\Projects\LocalExchange`)

Run the following in a normal Windows PowerShell terminal opened at `C:\Projects\LocalExchange` to complete post-edit verification:

```powershell
cd C:\Projects\LocalExchange
dart format lib/features/moderation/presentation/moderation_provider.dart lib/features/moderation/presentation/moderator_dispute_detail_screen.dart test/features/moderation/moderator_dashboard_test.dart
flutter analyze
flutter test --no-pub test/features/identity/identity_ui_and_routing_test.dart -r expanded
flutter test --no-pub test/features/moderation/moderator_dashboard_test.dart -r expanded --timeout 15s
flutter test --no-pub
git diff --check
git status --short
(Get-FileHash "C:\Projects\LocalExchange\supabase\config.toml" -Algorithm SHA256).Hash
```

---

## 7. Preservation & Cloud Status

- **Cloud Deployment Status:** **NOT DEPLOYED** (0 Cloud writes, 0 migrations pushed, 0 moderator accounts/roles created or changed).
- **Local Modifications Scope:** Only Flutter M3 UI/provider/router/test files and this report were created/edited; no SQL migrations, `supabase/config.toml`, or Git history operations were performed.
