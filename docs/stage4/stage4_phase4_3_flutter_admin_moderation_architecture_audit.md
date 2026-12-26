# LocalExchange — Milestone 2, Phase 1: Flutter Admin Moderation Architecture Audit & CLS-02 Part 2 Implementation Plan

**Document Status:** Read-Only Architecture Audit & Implementation Readiness Plan (No application code, tests, or migrations modified)  
**Target Feature:** CLS-02 Part 2 — Admin-Only User Reports Triage (`D1`–`D6`)  
**Workspace:** `C:\Projects\LocalExchange`  
**Git Branch / Expected HEAD:** `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a` (Milestone 1 working-tree state with 43 migrations)  
**Flutter Stack (`pubspec.yaml`):** Dart SDK `^3.12.2`, `flutter_riverpod: ^3.5.0`, `go_router: ^18.1.4`, `supabase_flutter: ^2.18.3`

---

## Executive Verdict & Readiness Summary

| Audit Domain | Status | Summary |
|---|---|---|
| 1. Auth, Session Refresh & AAL2 Lifecycle | **PASS** | `AuthNotifier`, `ModerationCapabilityNotifier`, and `ModeratorMfaGateView` track session/token/AAL transitions and enforce fail-closed client gating while delegating final checks to PostgreSQL. |
| 2. Role, Capability & Admin Separation | **PASS** (Foundation) / **MISSING** (Route & UI) | `get_my_moderation_capabilities()` and `ModerationCapabilities.isAdmin` already separate AAL2 admins (`role == 'admin' && aalVerified`) from moderators (`role == 'moderator'`); admin report routes and sub-guards do not exist yet. |
| 3. Existing Moderation Feature Architecture | **PASS** (Reusable) / **MISSING** (Reports) | Clean layered architecture under `lib/features/moderation/`; dispute queue/detail workflows work cleanly and should remain untouched while adding dedicated admin user-report models/providers/screens. |
| 4. Backend RPC Contract Readiness (`#40`–`#43`) | **PASS** (DB) / **MISSING** (Flutter Client) | All 5 CLS-02 Part 2 RPCs are verified and UTC-pinned in Migrations `#40`–`#43`; no Flutter repository, model, error-mapper, or UI bindings exist yet for them. |
| 5. Design System & Shared Widgets | **PASS** | Complete Material 3 light/dark theme (`AppTheme`, `AppColors`, `AppSpacing`, `AppRadius`), buttons, inputs, and loading/empty/error state views are ready for direct reuse. |
| 6. Direct `public.messages` & Privacy Hygiene | **PASS** (Inspected Core/Chat/Moderation) / **MISSING** (Admin UI Safeguards) | `SupabaseChatRepository` and `SupabaseModerationRepository` use RPCs only (and Conversations Realtime only). Phase 2 must uphold D2/D3/D6 UI redaction, D4 generic notification copy, and D4 no-appeals rules. |
| 7. Error Handling & Logging Security | **PASS** (Core) / **MISSING** (CLS-02 Codes) | `ModerationRepository._mapPostgrestError` lacks `FORBIDDEN_ADMIN_ONLY`, `REPORT_ACCESS_DENIED`, `INVALID_REPORT_FILTER`, `INVALID_RESOLUTION_*`, `REPORT_ALREADY_*`, and `CONCURRENT_REPORT_MODIFICATION`. |
| 8. Navigation & Settings Entry Point | **PASS** (Foundation) / **MISSING** (Admin Entry) | `SettingsPlaceholderScreen` exposes `/moderation` via `shouldExposeEntryPoint`. `ModerationDashboardScreen` needs an admin-only (`caps.isAdmin`) entry card/action to `/moderation/reports`. |
| 9. Moderation Automated Test Foundation | **PASS** (Disputes) / **MISSING** (Admin Reports) | 5 comprehensive test suites cover disputes and AAL2 MFA flows; zero Flutter tests exist yet for CLS-02 Part 2 user-report triage. |
| 10. Non-Regression & Milestone 2 Phase 2 Plan | **PASS** | Clear separation via a new `AdminUserReportsRepository` and separate notifiers/routes preserves existing dispute moderation code and all 5 dispute test suites with zero churn. |

**Recommendation:** **READY FOR MILESTONE 2 PHASE 2 IMPLEMENTATION APPROVAL** once the owner reviews and approves the architecture and file-by-file plan below.

---

## 1. Authentication, Session Refresh & AAL2 Lifecycle Audit

**Classification:** **PASS**

### Verified Implementation
- **Central Auth Controller (`lib/features/auth/presentation/auth_provider.dart`):**
  - `AuthNotifier` subscribes to `repo.onAuthStateChange` (`L41-55`) and handles `AuthChangeEvent.signedIn`, `tokenRefreshed`, `userUpdated`, `initialSession`, `mfaChallengeVerified`, `signedOut`, `passwordRecovery`, and `userDeleted` (`L101-123`).
  - Expired startup sessions trigger `repo.restoreSession()` with a 7s timeout and fall back cleanly to `signOutLocalOnly()` (`L78-99`).
  - Auth stream errors immediately clear local credentials and transition to `AppAuthState.unauthenticated` (`L45-53`).
- **Reactive Capability Tracking (`lib/features/moderation/presentation/moderation_provider.dart`):**
  - `ModerationCapabilityNotifier.build()` (`L31-67`) watches `(s.status, s.session?.user.id, s.session?.accessToken, s.session?.expiresAt)` on `authProvider` AND `identityProvider.select((s) => s.status)`.
  - Any session change (AAL2 step-up via `mfaChallengeVerified`, token refresh downgrade to `aal1`, user switch, or sign-out) increments `_generation` and triggers `_loadCapabilities`, preventing stale authorization state across sessions.
- **TOTP MFA Challenge & Enrollment Gate:**
  - `SupabaseModerationRepository.hasVerifiedTotpFactor()` (`lib/features/moderation/data/moderation_repository.dart:307-315`) queries `client.auth.mfa.listFactors()` for `FactorStatus.verified` TOTP factors.
  - `SupabaseModerationRepository.verifyTotpMfaCode(code)` (`L318-368`) validates 6 digits locally, requires a verified TOTP factor (`code: 'mfa_not_enrolled'`), invokes `client.auth.mfa.challengeAndVerify(...)`, and re-throws mapped `AuthFailureException` / `NetworkException` without leaking secrets.
  - `ModerationCapabilityNotifier.verifyTotpCode(code)` (`lib/features/moderation/presentation/moderation_provider.dart:152-197`) immediately refreshes `get_my_moderation_capabilities()` from the server after MFA verification succeeds before unlocking `canAccessModeration` / `isAdmin`.
  - `ModeratorMfaGateView` (`lib/features/moderation/presentation/widgets/moderator_mfa_gate_view.dart`) renders OTP entry only when `capState.mfaHasEnrolledTotp` is `true`, otherwise showing non-privileged instructions (`L103-116`).
- **Server-Side Authority:** No Flutter code trusts client-decoded JWT claims (`aal`, `role`) as an authorization gate. Every privileged RPC verifies `auth.uid()`, active `platform_users` status/role, and JWT `aal2` server-side.

---

## 2. Authorization, Admin vs. Moderator Separation & Route Guards

**Classification:** **PASS** (Server & Capability Model) / **MISSING** (Admin Routes & Admin Route Guard)

### Verified Capability Contract (`public.get_my_moderation_capabilities()`)
Inspected in `supabase/migrations/20261224120000_phase4_1_moderator_onboarding_hardening.sql:451-530` and parsed in `lib/features/moderation/domain/moderation_capability.dart:73-177`:
- Server computation:
  - `v_is_active := (v_caller_id IS NOT NULL AND v_account_status = 'active')`
  - `v_is_priv_role := (v_caller_id IS NOT NULL AND v_role IN ('moderator', 'admin'))`
  - `v_can_moderate := (v_is_active AND v_is_priv_role AND v_aal_verified AND public.is_moderator_or_admin())`
  - `v_is_admin := (v_can_moderate AND v_role = 'admin' AND public.is_admin_user())`
- Server JSONB keys returned: `is_authenticated`, `is_provisioned`, `is_active`, `account_status`, `role`, `is_privileged_role`, `is_admin`, `aal_verified`, `has_verified_staff_email`, `has_verified_totp`, `can_access_moderation`, `can_claim_disputes`, `can_resolve_disputes`, `can_view_all_assigned`, `reason`.
- Client fail-closed model (`ModerationCapabilities.fromJson`, `L73-128`):
  - `baseAuthorized` requires all 7 invariants (`isAuthenticated && isProvisioned && isActive && accountStatus == AccountStatus.active && isPrivilegedRole && aalVerified && reason == ModerationAccessReason.authorized`).
  - `isAdmin` requires `canAccessModeration && role == 'admin' && json['is_admin'] == true`.
  - Exact differentiation matrix in Flutter state today:
    - **Ordinary user:** `role == 'user'`, `shouldExposeEntryPoint == false`, `canAccessModeration == false`, `isAdmin == false`.
    - **AAL1 admin or moderator:** `requiresMfaStepUp == true`, `shouldExposeEntryPoint == true`, `canAccessModeration == false`, `isAdmin == false` -> shows `ModeratorMfaGateView` on `/moderation`.
    - **AAL2 moderator:** `canAccessModeration == true`, `role == 'moderator'`, `isAdmin == false`.
    - **AAL2 active admin:** `canAccessModeration == true`, `role == 'admin'`, `isAdmin == true`.
    - **Revoked / suspended admin or moderator:** `isAccountBlocked` / `reason == notModerator` or `accountInactive` -> fails closed (`canAccessModeration == false`, `isAdmin == false`).

### Required Route & Navigation Additions (Phase 2)
- **`lib/app/router/route_names.dart`:** Add named routes and path builders:
  - `adminUserReports` / `adminUserReportsPath = '/moderation/reports'`
  - `adminUserReportDetail` / `adminUserReportDetailPath = '/moderation/reports/:reportId'`
  - `adminUserReportDetailPathFor(String reportId) => '/moderation/reports/${Uri.encodeComponent(reportId)}'`
- **`lib/app/router/app_router.dart:124-141`:** Existing prefix guard catches all `${RouteNames.moderationPath}/...` paths for unauthenticated / non-privileged / AAL1 users (`location.startsWith('${RouteNames.moderationPath}/')`). Add an explicit **admin-only sub-guard** inside `isModerationRoute`:
  ```dart
  final isAdminReportsRoute =
      location == RouteNames.adminUserReportsPath ||
      location.startsWith('${RouteNames.adminUserReportsPath}/');
  if (isAdminReportsRoute && !modCap.capabilities.isAdmin) {
    return RouteNames.moderationPath;
  }
  ```
  Wait: when `modCap.isLoading` is `true` or `modCap.requiresMfaStepUp` is `true`, existing checks already send `/moderation/reports/...` cleanly to `/moderation` (`ModerationDashboardScreen`), and once AAL2 capabilities finish loading, only `modCap.capabilities.isAdmin` permits direct deep-linking to `/moderation/reports*`; regular AAL2 moderators are redirected back to `/moderation`!
- **`lib/features/moderation/presentation/moderation_dashboard_screen.dart`:**
  - Keep existing `Overview`, `Queue` (Disputes), and `Access` views intact for both moderators and admins.
  - Conditionally render an **"Admin User Reports Triage"** card inside `_OverviewTab` (and/or AppBar/button) **only when `capState.capabilities.isAdmin` is `true`**. Regular moderators never see or enter the user-reports UI.

---

## 3. Existing Moderation Feature Inventory & Reuse Boundaries

**Classification:** **PASS** (Existing Dispute Stack) / **MISSING** (Admin User Reports Stack)

### Inspected Files (`lib/features/moderation/`)
| Layer | Existing Files | Reuse / Extension Strategy for CLS-02 Part 2 |
|---|---|---|
| **Domain** | `moderation_capability.dart`, `moderation_state.dart`, `moderator_dispute_queue.dart`, `moderator_dispute_detail.dart`, `moderator_dispute_action.dart` | **Reuse** `moderation_capability.dart` & `ModerationCapabilityState` as-is. Add new immutable models for reports queue, detail, messages, actions, and state rather than mutating dispute models. Also do **not** reuse `UserReportStatus.appealed` from `lib/features/trust/domain/user_report.dart` (D4 excludes appeals). |
| **Data** | `moderation_repository.dart` (`abstract class ModerationRepository` + `SupabaseModerationRepository`) | **Create a dedicated `AdminUserReportsRepository`** (`admin_user_reports_repository.dart`) instead of adding methods to `abstract class ModerationRepository`. This prevents breaking existing `implements ModerationRepository` mocks across 5 dispute test suites. Extract shared Postgrest/Auth error mapping into an internal helper if helpful without breaking `ModerationRepository.mapPostgrestError` tests. |
| **Providers** | `moderation_provider.dart` (`ModerationCapabilityNotifier`, `ModerationRouterListenable`, `ModerationQueueNotifier`, `ModerationDetailNotifier`) | **Reuse** `moderationCapabilityProvider` & `moderationRouterListenableProvider`. Create a new `admin_user_reports_provider.dart` (`AdminUserReportsQueueNotifier` + `AdminUserReportDetailNotifier`) watching `moderationCapabilityProvider.select((s) => s.capabilities.isAdmin)` so AAL downgrade, revocation (`forbidden_admin_only`, `mfa_required`, `account_suspended`, `session_expired`), or user switch clears cached report data immediately (mirroring M6-C/M6-D). |
| **Screens** | `moderation_dashboard_screen.dart`, `moderation_queue_screen.dart`, `moderator_dispute_detail_screen.dart` | Add admin shortcut card in `moderation_dashboard_screen.dart` (`isAdmin` only). Add `AdminUserReportsQueueScreen` & `AdminUserReportDetailScreen` mirroring the fail-closed structure (`isLoading`, `isSessionExpired`, `!isAdmin`, error/empty/refresh/pagination). |
| **Widgets** | `moderation_status_banner.dart`, `moderator_mfa_gate_view.dart`, `moderator_dispute_card.dart`, `moderator_resolve_sheet.dart` | **Reuse** `ModerationAccessBlockedView`, `ModeratorMfaGateView`, and `formatModeratorTimestamp`. Add `AdminUserReportCard` (showing computed `D5` priority badge + category + public IDs + status) and `AdminUserReportResolveSheet` (supporting D4 outcomes `resolved_action_taken` / `resolved_dismissed`, generic reporter-notification notice, 10–2000 note validator, explicit `AlertDialog` confirmation). |

---

## 4. Supabase RPC Contract Specification (Migrations `#40`–`#43`)

**Classification:** **PASS** (Backend Contracts Verified) / **MISSING** (Flutter Bindings)

All five RPCs run with `SECURITY DEFINER`, fixed `search_path`, `SET TimeZone = 'UTC'` (Migration `#43`), and `REVOKE ALL ... FROM PUBLIC, anon; GRANT EXECUTE ... TO authenticated;`. Client RPC callers must match these exact parameter names and JSONB shapes:

### 4.1 `public.get_admin_user_reports_queue` (Migration `#41`)
- **Arguments:**
  - `p_status_filter`: `'active'` | `'submitted'` | `'under_review'` | `'resolved'` | `'resolved_action_taken'` | `'resolved_dismissed'` | `'all'` (default `'active'`; `'appealed'` rejected with `22023 INVALID_REPORT_FILTER`)
  - `p_category_filter`: `'all'` | `'no_show'` | `'harassment'` | `'suspected_fraud'` | `'unsafe_location'` | `'off_platform_solicitation'` | `'other'` (default `'all'`)
  - `p_sort_order`: `'priority_desc'` | `'newest'` | `'oldest'` (default `'priority_desc'`)
  - `p_limit`: integer `>= 1` (default `25`, server clamps max `50`)
  - `p_cursor_priority_rank`: smallint `1..3` or `NULL` (required non-null for `'priority_desc'` next-page cursor; must be all-null or all-non-null with timestamp & id)
  - `p_cursor_created_at`: UTC `TIMESTAMPTZ` ISO-8601 string or `NULL`
  - `p_cursor_id`: `UUID` string or `NULL`
- **Response JSONB:**
  - `items`: list of objects `{id, category, priority ('high'|'medium'|'standard'), priority_rank (1|2|3), status, description_preview, reporter_public_id, reported_public_id, allocation_id, conversation_id, has_allocation_context, has_conversation_context, has_linked_dispute, reviewed_by_me, reviewed_by_admin_public_id, review_started_at, resolved_at, created_at, updated_at}`
  - `status_filter`, `category_filter`, `sort_order`, `limit`, `has_more`
  - `next_cursor`: `null` or `{priority_rank, created_at, id}` (`priority_rank` is `null` unless `sort_order == 'priority_desc'`)

### 4.2 `public.get_admin_user_report_detail` (Migration `#41`)
- **Arguments:** `p_report_id` (`UUID`, required).
- **Side Effects:** Audits `'user_report.detail_viewed'` in `public.audit_logs` (metadata only).
- **Response JSONB:**
  - `report`: `{id, category, priority, priority_rank, status, description, evidence_refs, resolution_notes, reviewed_by_admin_public_id, review_started_at, resolved_at, created_at, updated_at}`
  - `reporter`: `{public_id, display_name, preferred_city, account_status, reliability_tier, completed_exchanges_count, cancelled_allocations_count, disputed_allocations_count}`
  - `reported_user`: same fields as `reporter` **plus** `prior_reports_count` (int; self-involved and appealed prior reports excluded server-side)
  - `allocation`: `null` or `{id, match_request_id, allocated_amount_paise, status, reserved_at, completed_at, cancelled_at, cancellation_reason, linked_dispute_id, linked_dispute_status}`
  - `session`: `null` or `{id, status, scheduled_meet_at, agreed_location_proposal_id, proposals[]}` where each proposal is `{id, status, place_name, proposed_by_role ('reporter'|'reported_user'|'unknown'), proposed_meet_at, is_public_place_attested, responded_at, created_at}` (no exact coordinates/addresses)
  - `timeline`: list (max `100`) of `{id, event_type, actor_role ('system'|'reporter'|'reported_user'|'moderator'), payload, created_at}`
  - `timeline_truncated`: `bool`
  - `conversation_summary`: `null` or `{id, status, total_messages_count, deleted_messages_count, has_messages}` (counts scoped to D3/D6 window)

### 4.3 `public.get_admin_user_report_messages` (Migration `#42`)
- **Arguments:**
  - `p_report_id`: `UUID` (required)
  - `p_limit`: `1..200` (default `100`)
  - `p_before_created_at`: UTC `TIMESTAMPTZ` ISO-8601 string or `NULL` (paired with `p_before_id`)
  - `p_before_id`: `UUID` string or `NULL`
- **Side Effects:** Audits `'user_report.messages_viewed'` in `public.audit_logs` (metadata only).
- **Response JSONB:**
  - `report_id`, `conversation_id`, `conversation_status`, `has_conversation`
  - `lookback_days`, `window_start`, `window_end`, `window_end_source`, `report_age_exceeds_30_days`, `has_messages_outside_lookback`, `has_messages_after_window_end`, `window_disclosure`
  - `limit`, `has_more`, `next_before_created_at`, `next_before_id`
  - `messages`: list of `{id, sender_public_id, sender_role ('reporter'|'reported_user'|'other_participant'), body_text (null if is_deleted == true), is_deleted, created_at}`
- **Operational UI Note:** Because every call to `get_admin_user_report_messages` creates a `user_report.messages_viewed` audit log entry, Flutter must only invoke it when `detail.conversationSummary != null` (or upon explicit user load/pagination), never via background polling or Realtime refetch loops.

### 4.4 `public.start_user_report_review` (Migration `#40`)
- **Arguments:** `p_report_id` (`UUID`), optional `p_idempotency_key` (`UUID`, via `IdempotencyKeyManager`).
- **Response JSONB:** `{report_id, status ('under_review'), reviewed_by_admin_public_id, review_started_at}`.
- **Concurrency/Idempotency:** Same admin re-calling on `under_review` replays idempotently; another admin receives `55000 REPORT_ALREADY_IN_REVIEW`; resolved/appealed receive `55000 REPORT_ALREADY_RESOLVED` or `42501 REPORT_ACCESS_DENIED`.

### 4.5 `public.resolve_user_report` (Migration `#41`)
- **Arguments:** `p_report_id` (`UUID`), `p_outcome` (`'resolved_action_taken'` | `'resolved_dismissed'`), `p_resolution_notes` (`10..2000` control-stripped trimmed characters), optional `p_idempotency_key` (`UUID`, via `IdempotencyKeyManager`).
- **Response JSONB:** `{report_id, status, review_started_at, resolved_at, reviewed_by_admin_public_id, resolution_notes, notification_enqueued}`.
- **Notification Fault Isolation:** If `notification_enqueued` is `false`, report resolution still committed; UI must display the resolution success and inform the admin that reporter notification delivery is queued/deferred cleanly without rolling back or claiming failure.

---

## 5. Error Mapping, Logger & Idempotency Analysis

**Classification:** **PASS** (Infrastructure) / **MISSING** (CLS-02 Error Mappings)

- **`AppException` (`lib/core/errors/app_exception.dart`):** Sealed hierarchy (`ValidationException`, `NetworkException`, `AuthFailureException`, `ConfigurationException`, `UnexpectedAppException`) fits CLS-02 cleanly.
- **`AppLogger` (`lib/core/logging/app_logger.dart`):** Debug-only logging (`kDebugMode`) with automatic regex redaction of JWTs, `Authorization`/`Bearer` headers, prefixed API keys, keyed secrets/tokens/OTPs, and E.164 / local Indian phone numbers. **Phase 2 rule:** Never log `err.message` verbatim on Postgrest exceptions or log message `body_text`, `description`, `resolution_notes`, or raw emails/UUIDs.
- **`IdempotencyKeyManager` (`lib/core/network/idempotency_key_manager.dart`):** Stores in-memory UUIDv4 keys keyed by SHA-like non-reversible signature digest (`23h` TTL), reuses key across `NetworkException`/`TimeoutException`, clears key on `ValidationException`/`AuthFailureException`/success/dispose. Ready for `start_user_report_review` and `resolve_user_report`.
- **Missing Postgrest Error Codes to Map in Phase 2:**
  - `FORBIDDEN_ADMIN_ONLY` (`42501`) -> `AuthFailureException(..., code: 'forbidden_admin_only')` (**triggers capability revocation**)
  - `REPORT_ACCESS_DENIED` (`42501`) -> `AuthFailureException(..., code: 'report_access_denied')` (**clears active report detail without revoking valid admin session**, mirroring `dispute_access_denied`)
  - `MFA_REQUIRED`, `ACCOUNT_SUSPENDED`, `UNAUTHORIZED`, `NOT_PROVISIONED`, `PGRST301` / `jwt expired` -> existing capability-revocation codes (`mfa_required`, `account_suspended`, `unauthorized`, `session_expired`)
  - `REPORT_ALREADY_IN_REVIEW` (`55000`) -> `ValidationException(..., code: 'report_already_in_review')` (stale conflict -> refresh detail/queue)
  - `REPORT_ALREADY_RESOLVED` (`55000`) -> `ValidationException(..., code: 'report_already_resolved')` (stale conflict -> refresh detail/queue)
  - `CONCURRENT_REPORT_MODIFICATION` (`55000`) -> `ValidationException(..., code: 'concurrent_report_modification')` (stale conflict -> refresh detail/queue)
  - `INVALID_RESOLUTION_OUTCOME`, `INVALID_RESOLUTION_NOTES`, `INVALID_REPORT_FILTER`, `INVALID_LIMIT`, `INVALID_CURSOR`, `INVALID_REPORT`, `IDEMPOTENCY_CONFLICT` -> `ValidationException` with matching codes.
- **Note on `moderationCapabilityProvider.invalidateOnAuthorizationFailure`:** Extend `_isCapabilityRevocationCode` in `lib/features/moderation/presentation/moderation_provider.dart:1049-1055` to include `'forbidden_admin_only'` when invalidated by admin RPC errors so an admin demoted mid-session is immediately locked out across routes.

---

## 6. Design System, Layout & UX Architecture Review

**Classification:** **PASS**

- **Tokens (`lib/app/theme/app_tokens.dart` & `app_theme.dart`):** Material 3 light & dark themes, semantic status colors (`warningContainerLight`/`Dark`, `errorContainer`, `primaryContainer`, `surfaceContainerHighest`), `AppSpacing`, `AppRadius`, minimum 48dp touch targets.
- **Reusable Widgets (`lib/core/widgets/`):** `LexPrimaryButton`, `LexSecondaryButton`, `LexTextField`, `LexLoadingIndicator`, `LexEmptyState`, `LexErrorState`, plus `ModerationAccessBlockedView`.
- **CLS-02 Specific UI Requirements to Implement in Phase 2:**
  1. **D5 Priority Visibility:** Badge priority deterministically from server `priority` / `priority_rank` (`1` = High, `2` = Medium, `3` = Standard) with no priority selector or editor on any report.
  2. **D4 Queue & Resolve Constraints:** Filter chips for `Active`, `Submitted`, `Under Review`, `Resolved`, `Action Taken`, `Dismissed`, `All` — **explicitly omitting `Appealed`**; resolution bottom sheet exposes only `Action Taken` (`resolved_action_taken`) and `No Action Taken / Dismissed` (`resolved_dismissed`), discloses that the reporter receives a generic status notification without internal notes/evidence, and requires explicit `AlertDialog` confirmation before submitting.
  3. **D3 / D6 Window Disclosure:** Report detail chat card must prominently render server `window_disclosure` (and flags `report_age_exceeds_30_days`, `has_messages_outside_lookback`, `has_messages_after_window_end`), plus `"Load Older Messages"` keyset pagination using `(next_before_created_at, next_before_id)` with `has_more`.
  4. **D2 Deleted Message Redaction:** Even if a test/payload ever attempted to carry `body_text` with `is_deleted: true`, client `fromJson` factory must force `bodyText = null` when `isDeleted == true` (defense-in-depth matching `ModeratorChatMessage.fromJson` in `moderator_dispute_detail.dart:288-295`), and UI must render `[Message deleted by sender — content redacted]` instead of message content.

---

## 7. Direct `public.messages` Access & Privacy Audit

**Classification:** **PASS** (Inspected Repositories) / **MISSING** (New Admin Report UI Compliance)

- **Verified Read-Only Checks on Existing Flutter Data Layer:**
  - `lib/features/chat/data/chat_repository.dart`: All message reads/sends/deletions go strictly through RPCs (`fetchMessages`, `sendMessage`, `deleteMyMessage`). Realtime (`subscribeToConversation`, `L288-315`) subscribes **only** to `public.conversations` updates and triggers RPC refetch; zero direct `public.messages` queries or Realtime subscriptions exist.
  - `lib/features/moderation/data/moderation_repository.dart`: All dispute operations go exclusively through RPCs (`get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail`, `claim_exchange_dispute`, `resolve_exchange_dispute`).
  - `lib/features/trust/data/trust_repository.dart`, `lib/features/auth/data/auth_repository.dart`, `lib/features/identity/data/identity_repository.dart`: Verified RPC-only access patterns.
  - *(Note: Automated full-tree `Select-String` via `run_command` over `C:\Projects\LocalExchange\lib` was blocked by sandbox filesystem permissions outside the default working directory; unrelated non-chat/non-moderation features such as discovery/intents/matching were not exhaustively read line-by-line in this audit, though Milestone 1 and Phase 1 repo inspections already confirmed chat and moderation are RPC-only.)*
- **Phase 2 Guardrails:** No Flutter screen, repository, or test may query `public.messages`, `public.user_reports`, `public.audit_logs`, or `public.notification_events` directly via PostgREST `.from(...)`. Every admin operation must go exclusively through the 5 CLS-02 RPCs and `get_my_moderation_capabilities()`.

---

## 8. Existing Test Coverage vs. CLS-02 Part 2 Test Gaps

**Classification:** **PASS** (Existing Dispute/MFA Suites) / **MISSING** (Admin Report Triage Suite)

### Audited Existing Moderation Tests (`test/features/moderation/`)
1. `moderator_dashboard_test.dart` (`1256` lines): Capabilities, dispute queue filtering & cursor pagination, detail rendering, deleted message redaction placeholder in dispute detail, session expiration, access denial.
2. `moderator_claim_and_resolution_test.dart` (`1087` lines): Dispute claiming/resolution validators, `IdempotencyKeyManager` key reuse vs parameter-change key rotation, self-moderation block, stale conflict refresh.
3. `moderator_m6_c_cache_and_truncation_test.dart` (`825` lines): In-memory cache clearing across user changes & AAL downgrades, bounded message truncation banner.
4. `moderator_m6_d_mfa_navigation_test.dart` (`377` lines): End-to-end `GoRouter` redirect gating (`/moderation`, `/moderation/queue`, `/moderation/disputes/:id`) across ordinary users, AAL1 moderators, AAL2 step-up, and mid-session AAL1 downgrade.
5. `moderator_phase4_1_onboarding_mfa_test.dart` (`271` lines): Tolerant parsing of Phase 4.1 capabilities JSON, hiding TOTP field when no factor enrolled, wrong TOTP failure, synchronous revocation handling (`forbidden_moderator_only`), `not_moderator`, `session_expired`.

### Required New Test Coverage for CLS-02 Part 2 (Milestone 2 Phase 2)
- **Models & Validation Tests:**
  - `AdminUserReportQueuePage.fromJson` / `AdminUserReportDetail.fromJson` / `AdminUserReportMessagesPage.fromJson` / `AdminUserReportMessage.fromJson`: fail-closed parsing on missing/invalid fields; D2 forced `bodyText = null` whenever `is_deleted == true`; D4 outcome & filter exclusion of `'appealed'`; `AdminUserReportResolveValidator` (outcome required, `10..2000` normalized notes).
- **Repository Error-Mapping & Call Verification Tests:**
  - Exact Postgrest mapping for `FORBIDDEN_ADMIN_ONLY`, `MFA_REQUIRED`, `ACCOUNT_SUSPENDED`, `UNAUTHORIZED`, `PGRST301`/`JWT expired`, `REPORT_ACCESS_DENIED`, `REPORT_ALREADY_IN_REVIEW`, `REPORT_ALREADY_RESOLVED`, `CONCURRENT_REPORT_MODIFICATION`, `INVALID_REPORT_FILTER`, `INVALID_RESOLUTION_OUTCOME`, `INVALID_RESOLUTION_NOTES`, `IDEMPOTENCY_CONFLICT`, timeout, network error.
  - Exact RPC parameter keys sent (`p_status_filter`, `p_category_filter`, `p_sort_order`, `p_cursor_priority_rank`, `p_before_created_at`, `p_before_id`, `p_outcome`, `p_resolution_notes`, `p_idempotency_key`).
- **Provider State, Security, Concurrency & Idempotency Tests:**
  - **D1 Access Matrix in Providers & Router:**
    - Admin + AAL2 (`isAdmin: true`): queue loads, detail loads, messages load, start review & resolve succeed.
    - Admin + AAL1 (`requiresMfaStepUp: true`): blocked at `/moderation` MFA gate; deep-link `/moderation/reports` & `/moderation/reports/:id` redirects to `/moderation` with zero report RPC calls.
    - Regular Moderator + AAL2 (`canAccessModeration: true, isAdmin: false`): dispute queue/detail still accessible; `/moderation/reports` & `/moderation/reports/:id` redirect to `/moderation`; dashboard hides admin reports entry; admin report notifiers refuse RPC calls.
    - Ordinary User (`isPrivilegedRole: false`): redirected to `/home`; zero entry points in Settings/Moderation.
    - Revoked / Demoted / Suspended Admin (`forbidden_admin_only` / `account_suspended` / `session_expired` / AAL downgrade): synchronous capability invalidation clears all cached report queue items, detail, and messages immediately and redirects away.
  - **D2/D3/D4/D5/D6 Functional & Widget Tests:**
    - Queue sorting (`priority_desc` default with `high` rank 1 -> `medium` rank 2 -> `standard` rank 3, `newest`, `oldest`), category & status filters, `'priority_desc'` cursor `(priority_rank, created_at, id)` pagination.
    - Detail view showing reporter + reported user reputation stats + `prior_reports_count`, linked allocation/dispute/session proposals (venue name only), timeline truncation disclosure, conversation summary.
    - Message inspection displaying `window_disclosure` banner (30-day age notice, excluded pre-window / post-resolution notices), `"Load Older Messages"` pagination, and `[Message deleted by sender — content redacted]` for deleted messages (`body_text` never displayed).
    - `start_user_report_review` idempotent retry and `REPORT_ALREADY_IN_REVIEW` stale refresh; `resolve_user_report` double-tap guard, confirmation dialog, idempotency key reuse on network error vs rotation on parameter change, and fault-isolated `notification_enqueued: false` messaging without rolling back committed resolution.

---

## 9. Non-Regression Strategy (Dispute Moderation Safety)

**Classification:** **PASS**

To guarantee zero regression in existing Stage 4.45 dispute moderation:
1. Leave existing migrations `#40`–`#43`, earlier SQL migrations, `lib/features/chat/`, `lib/features/trust/`, and existing dispute queue/detail/resolve code (`ModerationQueueNotifier`, `ModerationDetailNotifier`, `ModerationQueueScreen`, `ModeratorDisputeDetailScreen`, `ModeratorResolveSheet`) functionally untouched.
2. Keep `abstract class ModerationRepository` untouched (avoid modifying all 5 existing dispute test files). Introduce `AdminUserReportsRepository` (`adminUserReportsRepositoryProvider`) cleanly beside it.
3. Keep `ModerationCapabilityNotifier` backward-compatible: `canAccessModeration` keeps controlling disputes (`/moderation`, `/moderation/queue`, `/moderation/disputes/:id`), while `capabilities.isAdmin` strictly gates the new `/moderation/reports` & `/moderation/reports/:id` routes and dashboard card.
4. Keep `UserReportStatus` in `lib/features/trust/domain/user_report.dart` untouched so user-facing `get_my_submitted_reports()` tests remain intact; define a dedicated admin triage filter/outcome enum without `appealed`.

---

## 10. File-by-File Milestone 2 Phase 2 Implementation Plan

### Implementation Order
1. **Error Mapping Extension & Capability Invalidation**
   - Update `lib/features/moderation/presentation/moderation_provider.dart` (`_isCapabilityRevocationCode` to recognize `'forbidden_admin_only'`).
2. **Domain Models & Validators (`lib/features/moderation/domain/`)**
   - Create `admin_user_report_queue.dart`: `AdminUserReportStatusFilter`, `AdminUserReportCategoryFilter`, `AdminUserReportSortOrder`, `AdminUserReportStatus`, `AdminUserReportPriority`, `AdminUserReportQueueItem`, `AdminUserReportQueueCursor`, `AdminUserReportQueuePage`.
   - Create `admin_user_report_detail.dart`: `AdminUserReportInfo`, `AdminReportParticipantSummary`, `AdminReportAllocationSummary`, `AdminReportSessionProposal`, `AdminReportSessionSummary`, `AdminReportTimelineEvent`, `AdminReportConversationSummary`, `AdminUserReportDetail`.
   - Create `admin_user_report_messages.dart`: `AdminUserReportMessage`, `AdminUserReportMessagesPage`.
   - Create `admin_user_report_action.dart`: `AdminUserReportOutcome` (`resolvedActionTaken`, `resolvedDismissed` only), `AdminUserReportResolveValidator`, `AdminStartReportReviewResult`, `AdminResolveReportResult`.
   - Create `admin_user_reports_state.dart`: `AdminUserReportsQueueState`, `AdminUserReportDetailState`.
3. **Repository (`lib/features/moderation/data/`)**
   - Create `admin_user_reports_repository.dart`: `AdminUserReportsRepository`, `SupabaseAdminUserReportsRepository`, `adminUserReportsRepositoryProvider` covering all 5 CLS-02 RPCs + exhaustive CLS-02 Postgrest error mapping (`@visibleForTesting mapPostgrestError`) + timeout/socket handling + non-PII logging.
4. **Providers (`lib/features/moderation/presentation/`)**
   - Create `admin_user_reports_provider.dart`: `AdminUserReportsQueueNotifier` (`adminUserReportsQueueProvider`), `AdminUserReportDetailNotifier` (`adminUserReportDetailProvider`) with generation tokens, `IdempotencyKeyManager`, synchronous revocation clearing, and fail-closed `caps.isAdmin` checks.
5. **UI Screens & Widgets (`lib/features/moderation/presentation/`)**
   - Create `widgets/admin_user_report_card.dart` (D5 priority badge + status pill + category + public IDs + context flags + timestamp).
   - Create `widgets/admin_user_report_resolve_sheet.dart` (D4 two outcomes only, 10–2000 note form, generic reporter notification note, `AlertDialog` confirmation).
   - Create `admin_user_reports_queue_screen.dart` (status filter chips excluding `appealed`, category dropdown/chips, sort selector defaulting to `priority_desc`, keyset pagination, fail-closed states).
   - Create `admin_user_report_detail_screen.dart` (fail-closed states, report metadata + evidence refs, reporter/reported cards with `prior_reports_count`, linked allocation/dispute/session cards, bounded timeline with truncation note, scoped messages card with D3/D6 window disclosure banner, D2 deleted-message redaction placeholder, `"Load Older Messages"`, `"Start Review"` & `"Resolve Report"` actions, notification delivery banner).
   - Update `moderation_dashboard_screen.dart`: add admin-only (`capState.capabilities.isAdmin`) User Reports Triage card in `_OverviewTab` (linking to `RouteNames.adminUserReportsPath`) and admin note in `_AccessTab`; unchanged for moderators.
6. **Routing (`lib/app/router/`)**
   - Update `route_names.dart`: add `adminUserReports`, `adminUserReportsPath`, `adminUserReportDetail`, `adminUserReportDetailPath`, `adminUserReportDetailPathFor(reportId)`.
   - Update `app_router.dart`: import new screens and enforce `!modCap.capabilities.isAdmin -> RouteNames.moderationPath` for `/moderation/reports*`.
7. **Comprehensive Unit, Provider & Widget Tests (`test/features/moderation/`)**
   - Create `admin_user_reports_models_and_repo_test.dart`
   - Create `admin_user_reports_provider_test.dart`
   - Create `admin_user_reports_ui_and_routing_test.dart`
8. **Verification & Acceptance Gates for Phase 2**
   - `flutter analyze` passes with `0` errors and `0` warnings.
   - All new CLS-02 Part 2 tests and all existing tests in `test/features/moderation/`, `test/features/auth/`, `test/features/trust/`, and full `flutter test` pass.
   - Verify `lib/` still has zero direct `.from('messages')` / `.from('user_reports')` / `.from('audit_logs')` Postgrest calls and zero `appealed` status/action exposure in admin triage UI.

---

**End of Milestone 2 Phase 1 Architecture Audit Report.**
