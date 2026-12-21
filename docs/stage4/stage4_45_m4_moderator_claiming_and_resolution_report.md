# LocalExchange — Stage 4.45 M4: Moderator Dispute Claiming & Resolution Report

**Workspace:** `C:\Projects\LocalExchange`  
**Milestone:** Stage 4.45 — Batch M4 (Moderator Dispute Claiming & Resolution)  
**Cloud Deployment Status:** **NOT DEPLOYED** (Local workspace changes only; Cloud remains at 24 migrations and 0 moderator/admin accounts.)

---

## 1. Status Classification Summary

| Category | Status | Details |
| :--- | :--- | :--- |
| Repository & Backend RPC Audit | **IMPLEMENTED / VERIFIED (Static)** | Verified M1 (`claim_exchange_dispute`, `resolve_exchange_dispute`) and M2 (`get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail`) SQL contracts. Zero schema/migration gaps found. |
| M4 Claim & Resolution Workflow (Flutter) | **IMPLEMENTED** | Domain models, validators, repository RPC calls, error mappings, idempotency-protected notifiers, queue/detail UI, and confirmation resolution sheet implemented locally. |
| M4 Unit, Provider, and Widget Tests | **IMPLEMENTED (Tests Written) / NOT TESTED (Runtime Blocked)** | Added `moderator_claim_and_resolution_test.dart` and updated `moderator_dashboard_test.dart`; dynamic execution in Antigravity sandbox is **BLOCKED** by Standard Sandbox Mode (`AppData\Roaming\.dart-tool` `Access is denied`). |
| `dart format`, `flutter analyze`, Full `flutter test` | **BLOCKED / NOT TESTED** | Sandbox bound to `C:\Users\nsyam\OneDrive\Desktop\supa Localexchange` blocks `dart.exe` analytics dir access and `flutter.bat`. |
| `git diff --check` & `supabase/config.toml` SHA-256 | **BLOCKED / NOT TESTED** | PowerShell in sandbox cannot access `C:\Projects\LocalExchange\.git` (`fatal: not a git repository`) or `supabase/config.toml` (`Access is denied`). |
| Cloud Supabase & Database State | **NOT DEPLOYED** | Zero Cloud writes, zero `db push`, zero `db reset`, zero role/account changes. |

---

## 2. Initial Repository Audit & Reused Backend RPCs

Inspected `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` and `20261211130000_stage_4_45_m2_moderator_rpcs.sql` prior to coding:

1. **`public.claim_exchange_dispute(p_dispute_id UUID, p_idempotency_key UUID DEFAULT NULL::uuid) RETURNS JSONB`** (M1, lines 151–352)
   - Enforces `auth.uid()`, active `platform_users`, `role IN ('moderator', 'admin')`, server-verified JWT `aal2` (`_current_jwt_aal() = 'aal2'` + `is_moderator_or_admin()`), self-moderation exclusion (`SELF_MODERATION_FORBIDDEN`), deterministic row locking (`disputes` -> `match_allocations`), conditional unclaimed `open` -> `under_review` update (`DISPUTE_ALREADY_CLAIMED`, `DISPUTE_NOT_CLAIMABLE`), idempotency SHA-256 hash/replay (`_idempotency_prepare` / `_idempotency_store`), `match_events` (`dispute.claimed`), and `audit_logs`.
2. **`public.resolve_exchange_dispute(p_dispute_id uuid, p_outcome text, p_resolution_summary text, p_idempotency_key uuid DEFAULT NULL::uuid) RETURNS jsonb`** (M1, lines 477–944)
   - Enforces the same auth/active/role/`aal2` gates, self-moderation exclusion (`SELF_RESOLUTION_FORBIDDEN`), outcome allowlist (`'resolved_completed'` or `'resolved_cancelled'` only; `INVALID_RESOLUTION_OUTCOME`), normalized explanation bounds (`10..2000` chars; `INVALID_RESOLUTION_SUMMARY`), assignment ownership (`DISPUTE_CLAIMED_BY_OTHER_MODERATOR`), open/non-terminal state (`DISPUTE_ALREADY_RESOLVED`), deterministic locks (`disputes` -> `match_allocations` -> `exchange_sessions` -> `liquidity_intents` by `id ASC`), atomic liquidity/session/reputation/conversation/location-share cleanup, `notification_events`, `audit_logs`, and idempotency replay.
3. **Existing M2 Read RPCs Reused:**
   - `public.get_my_moderation_capabilities()` (`can_claim_disputes`, `can_resolve_disputes`, `can_view_all_assigned`).
   - `public.get_moderator_dispute_queue(...)` (returns unclaimed `open` disputes, caller-assigned active/resolved disputes, and admin oversight rows).
   - `public.get_moderator_dispute_detail(p_dispute_id)` (enforces `assigned_moderator_id = v_caller_user_id`; rejects unclaimed `open` disputes or other moderators' disputes uniformly with `42501 DISPUTE_ACCESS_DENIED`).

### Database Changes & Reasons
- **None (0 migrations created or modified).** All required claim, resolution, locking, AAL2, anti-self-moderation, idempotency, and audit-logging guarantees already exist in M1 and M2.

---

## 3. Files Created and Modified

### Created Files
- `lib/features/moderation/domain/moderator_dispute_action.dart` — `ModeratorResolutionOutcome` (`resolvedCompleted`, `resolvedCancelled` only), `ModeratorResolutionValidator` (control-char normalization + `10..2000` char validation), `ModeratorClaimResult`, `ModeratorResolveResult`.
- `lib/features/moderation/presentation/widgets/moderator_resolve_sheet.dart` — Scoped resolution bottom sheet with permitted outcome selection, rationale validation, explicit `AlertDialog` confirmation, duplicate-submit prevention, and inline scoped errors.
- `test/features/moderation/moderator_claim_and_resolution_test.dart` — M4 unit, repository error-mapping, provider idempotency, claim conflict, and widget tests.
- `docs/stage4/stage4_45_m4_moderator_claiming_and_resolution_report.md` — This report.

### Modified Files
- `lib/features/moderation/domain/moderator_dispute_queue.dart` — Added `isUnclaimedOpen`, `isClaimedByAnotherModerator`, and `isResolvableByMe` helpers on `ModeratorDisputeQueueItem`.
- `lib/features/moderation/domain/moderator_dispute_detail.dart` — Added `isAssignedToPlatformUser`, `isCallerInvolved`, and `canResolveBy` helpers on `ModeratorDisputeDetail`.
- `lib/features/moderation/domain/moderation_state.dart` — Added `claimingDisputeIds`, `isClaiming`, `isResolving`, `isMutating`, `actionErrorMessage`, `actionErrorCode`, and `actionSuccessMessage` to `ModerationQueueState` and `ModerationDetailState`.
- `lib/features/moderation/data/moderation_repository.dart` — Added `claimDispute(...)` and `resolveDispute(...)` to `ModerationRepository` and `SupabaseModerationRepository`, plus PostgREST mappings for all M1/M4 error codes (`SELF_MODERATION_FORBIDDEN`, `SELF_RESOLUTION_FORBIDDEN`, `DISPUTE_CLAIMED_BY_OTHER_MODERATOR`, `DISPUTE_ALREADY_CLAIMED`, `DISPUTE_NOT_CLAIMABLE`, `DISPUTE_ALREADY_RESOLVED`, `INVALID_ALLOCATION_STATUS`, `DISPUTE_NOT_FOUND`, `INVALID_RESOLUTION_OUTCOME`, `INVALID_RESOLUTION_SUMMARY`, `IDEMPOTENCY_CONFLICT`).
- `lib/features/moderation/presentation/moderation_provider.dart` — Added `IdempotencyKeyManager`-backed `claimDispute(...)` in `ModerationQueueNotifier` and `claimDispute(...)` / `resolveDispute(...)` in `ModerationDetailNotifier`, with duplicate-submission guards, key reuse on retryable network failures, key reset on sign-out/dispose, and automatic queue + detail refreshes.
- `lib/features/moderation/presentation/widgets/moderator_dispute_card.dart` — Shows explicit assignment status (`Unclaimed • Eligible to claim`, `Assigned to you`, `Claimed by another moderator`, or terminal status) and renders `Claim Dispute` only when permitted for unclaimed open items.
- `lib/features/moderation/presentation/moderation_queue_screen.dart` — Wires queue claiming (`canClaim`, `isClaiming`, `onClaim`) and dismissible success/error banners.
- `lib/features/moderation/presentation/moderator_dispute_detail_screen.dart` — Handles claiming for eligible queue-authorized unclaimed open disputes (`_UnclaimedDisputeClaimView`), renders `_ModeratorDecisionCard` with `Resolve Dispute` only for the assigned non-participant moderator on active cases, and displays final resolution status once resolved.
- `lib/features/moderation/presentation/moderation_dashboard_screen.dart` — Updated Access tab scope copy from M3 read-only deferral to M4 claim/resolution scope (`Server-Verified Moderation Scope`).
- `lib/features/moderation/presentation/widgets/moderation_status_banner.dart` — Updated banner copy to reflect privacy-scoped moderation.
- `test/features/moderation/moderator_dashboard_test.dart` — Implemented `claimDispute` and `resolveDispute` on `FakeModerationRepository` and updated the Access tab scope text expectation to `'Server-Verified Moderation Scope'`.

---

## 4. Workflow & Security Summary

### Claim Workflow
- **Queue:** Unclaimed open rows display `'Unclaimed • Eligible to claim'` and `'Claim Dispute'` only when `capState.capabilities.canClaimDisputes && item.isUnclaimedOpen`. Rows assigned to the caller show `'Assigned to you'`; rows claimed by another moderator show `'Claimed by another moderator'` with no Claim button.
- **Detail Screen:** Because `get_moderator_dispute_detail` rejects unclaimed disputes with `DISPUTE_ACCESS_DENIED`, opening an unclaimed dispute that is already present in `moderationQueueProvider` allows `'Claim Dispute to Review'` using only the queue item's anonymized projection, then automatically loads full detail upon claim. Non-queue / unavailable / other-moderator disputes still fail closed uniformly as `'Case Access Denied'`.
- **Reliability:** `IdempotencyKeyManager` caches UUIDv4 keys per `claim:<disputeId>` across retryable network errors and clears keys on success or definitive validation/auth errors. Concurrent in-flight clicks are blocked by `claimingDisputeIds` / `isClaiming`.

### Resolution Workflow
- **Eligibility:** `_ModeratorDecisionCard` and `ModerationDetailNotifier.resolveDispute` enforce active `aal2` capability (`canResolveDisputes`), assignment ownership (`detail.isAssignedToPlatformUser(identity.platformUserId)`), self-exclusion (`!detail.isCallerInvolved(identity.publicId)`), and active status (`under_review` or `appealed`). Database RPC checks remain authoritative.
- **Outcomes & Confirmation:** `ModeratorResolveSheet` exposes only `resolved_completed` and `resolved_cancelled`, validates a `10..2000` character rationale matching SQL normalization, requires explicit `AlertDialog` confirmation, prevents double submission, refreshes both queue and detail on completion, and removes resolution controls once terminal.

### Security Controls Preserved
- Server `auth.uid()`, `platform_users.account_status = 'active'`, `role IN ('moderator', 'admin')`, JWT `aal2`, assignment ownership, self-moderation bans, RLS policies, and `audit_logs` remain completely intact.
- Zero auth UIDs, phone numbers, UPI IDs, exact GPS coordinates, or service-role keys exist in Flutter moderation UI or repositories.
- Raw SQL errors and tokens are never shown to users (`SupabaseModerationRepository._mapPostgrestError` maps every backend error to a safe localized message).

---

## 5. Verification Gates & Environment Blocker

| Check | Status | Observed Output / Notes |
| :--- | :--- | :--- |
| `dart format` (`dart.exe --disable-analytics format --output=none --set-exit-if-changed lib/features/moderation test/features/moderation`) | **BLOCKED / NOT TESTED** | Exit code `1`: `FileSystemException: Exists failed, path = 'C:\Users\nsyam\AppData\Roaming\.dart-tool' (OS Error: Access is denied, errno = 5)`. |
| `flutter analyze` | **BLOCKED / NOT TESTED** | Not runnable in Standard Sandbox Mode bound to `C:\Users\nsyam\OneDrive\Desktop\supa Localexchange` (`flutter.bat` blocked). |
| Focused M3 + M4 tests (`moderator_dashboard_test.dart`, `moderator_claim_and_resolution_test.dart`) | **BLOCKED / NOT TESTED** | Test files created/updated; execution blocked in sandbox. |
| Identity routing & full Flutter test suite (`flutter test --no-pub`) | **BLOCKED / NOT TESTED** | Same sandbox blocker (`CWD=C:\Users\nsyam\OneDrive\Desktop\supa Localexchange`, no `BypassSandbox` available). |
| `git diff --check` | **BLOCKED / NOT TESTED** | Sandbox denies `C:\Projects\LocalExchange\.git` (`fatal: not a git repository`). |
| `supabase/config.toml` SHA-256 verification | **BLOCKED / NOT TESTED** | PowerShell `(Get-FileHash "C:\Projects\LocalExchange\supabase\config.toml" -Algorithm SHA256)` failed with `Access is denied` in sandbox. Expected preserved hash: `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A` (file was not touched by any write/edit tool). |

### Required Commands for Normal Windows Terminal (`C:\Projects\LocalExchange`)

```powershell
cd C:\Projects\LocalExchange
dart format lib/features/moderation test/features/moderation
flutter analyze
flutter test --no-pub test/features/moderation/moderator_dashboard_test.dart -r expanded --timeout 15s
flutter test --no-pub test/features/moderation/moderator_claim_and_resolution_test.dart -r expanded --timeout 15s
flutter test --no-pub test/features/identity/identity_ui_and_routing_test.dart -r expanded
flutter test --no-pub
git diff --check
git status --short
(Get-FileHash "C:\Projects\LocalExchange\supabase\config.toml" -Algorithm SHA256).Hash
```

---

## 6. Known Limitations & Cloud Status

- **Live Backend / Cloud Execution:** Deferred until an authorized moderator/admin test account with enrolled TOTP AAL2 MFA exists and M1/M2 migrations are approved for Cloud deployment.
- **Cloud Deployment Status:** **NOT DEPLOYED.** Local migrations (26) remain ahead of Cloud migrations (24); 0 Cloud moderator accounts or role changes performed.
