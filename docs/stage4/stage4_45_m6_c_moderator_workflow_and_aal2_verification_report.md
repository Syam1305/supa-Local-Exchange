# LocalExchange — Stage 4.45 M6-C: Moderator Workflow Completeness & Live GoTrue AAL2 Verification Report

**Date:** 2026-12-16  
**Workspace:** `C:\Projects\LocalExchange`  
**Local Database State:** `supabase_db_local_exchange` (`PostgreSQL 15.20`), **`29`** applied migrations (`latest_migration = 20261216170000`), `0` active/committed moderator/admin accounts  
**Supabase Cloud Status:** **UNCHANGED** (`24` migrations, `0` provisioned moderators, zero Cloud writes or deployments)

---

## 1. Executive Summary

Stage 4.45 M6-C closes remaining M5 audit findings **M-03** (message truncation metadata on `get_moderator_dispute_detail`) and **M-04** (Flutter moderation capability-cache invalidation, detail `dispute_access_denied` handling, and stale-UI protection), and executes a live HTTP verification suite against the running local **Kong -> GoTrue (`v2.199.0`) -> PostgREST (`v16.6`) -> PostgreSQL (`15.20`)** stack:

- **M-03 Closed:** Updated `public.get_moderator_dispute_detail(UUID)` via forward migration [20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql) to perform a bounded `LIMIT 201` probe over `idx_messages_conv_created_asc`, returning `messages_truncated` (`boolean`), `messages_limit` (`200`), and `returned_message_count` (`0..200`) while keeping the response strictly capped at 200 messages. Updated `ModeratorDisputeDetail` and `_MessagesCard` to key truncation UI off `messages_truncated` instead of `messages.length >= 200`.
- **M-04 Closed:** Updated `AuthNotifier`, `ModerationCapabilityNotifier`, `ModerationQueueNotifier`, `ModerationDetailNotifier`, `ModerationDetailState`, `ModerationQueueBody`, and `ModeratorDisputeDetailScreen` to synchronously invalidate cached capabilities on sign-out, identity switch, token refresh / `mfaChallengeVerified`, and RPC authorization/MFA denials (`forbidden_moderator_only`, `mfa_required`, `account_suspended`, `unauthorized`, `session_expired`), clear sensitive queue/detail payloads immediately, handle action-level `dispute_access_denied`, and guard against stale concurrent refreshes and widget/container disposal.
- **Live GoTrue/PostgREST HTTP Flow (Partial Pass + Honest Blocker):** Real HTTP calls against `http://kong:8000` verified GoTrue signup/signin (`jwt_aal = 'aal1'`), PostgREST `provision_user`, AAL1 `get_my_moderation_capabilities()` returning `reason = 'mfa_required'`, AAL1 `403` (`42501 MFA_REQUIRED`) denials on `get_moderator_dispute_queue` and `get_moderator_dispute_detail`, and real GoTrue logout (`204` -> subsequent `/auth/v1/user` returns `403`). Live GoTrue TOTP factor enrollment/verification to obtain a **real GoTrue `aal2` JWT** is **BLOCKED** locally because `supabase_auth_local_exchange` runs with `GOTRUE_MFA_TOTP_ENROLL_ENABLED=false` and `GOTRUE_MFA_TOTP_VERIFY_ENABLED=false` (returning `422 mfa_totp_enroll_not_enabled` on `POST /auth/v1/factors`), as `supabase/config.toml` has no `[auth.mfa]` configuration and cannot be modified per preservation rules.

---

## 2. M-03 Remediation — Message Truncation Metadata

### 2.1 RPC Response Changes
In [20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql), `public.get_moderator_dispute_detail(p_dispute_id UUID)` preserves every M1/M2/M6-A/M6-B security gate (authentication, active role, AAL2, self-exclusion, assignment ownership, anti-enumeration `42501 DISPUTE_ACCESS_DENIED`, and PII/coordinate redaction), executes a single bounded CTE `LIMIT 201` scan on `public.messages` (`ORDER BY msg.created_at ASC, msg.id ASC`), aggregates at most `rn <= 200` rows, and adds three backward-compatible top-level keys to its JSONB payload:

- `messages_truncated` (`BOOLEAN`): `true` only when `201+` messages exist; `false` for `0`, `1..199`, and **exact `200`** messages.
- `messages_limit` (`INTEGER`): `200`.
- `returned_message_count` (`INTEGER`): exact count returned (`0..200`).

Unauthorized callers fail before touching `messages` and receive zero metadata or counts.

### 2.2 Client Model & UI Updates
- [moderator_dispute_detail.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/moderator_dispute_detail.dart): Added `messagesTruncated` (`json['messages_truncated'] == true`, default `false`), `messagesLimit` (`json['messages_limit'] ?? 200`), and `returnedMessageCount` (`json['returned_message_count'] ?? messages.length`).
- [moderator_dispute_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderator_dispute_detail_screen.dart): `_MessagesCard` now checks `if (messagesTruncated)` instead of `if (messages.length >= 200)` so an exact 200-message conversation no longer shows a false truncation banner.

---

## 3. M-04 Remediation — Flutter Capability-Cache Invalidation & Access Denial UI

### 3.1 Auth & Provider Invalidation Design
- [auth_provider.dart](file:///C:/Projects/LocalExchange/lib/features/auth/presentation/auth_provider.dart): Updated `AuthNotifier._handleAuthEvent` so `AuthChangeEvent.mfaChallengeVerified` propagates the upgraded `Session` alongside `signedIn`, `tokenRefreshed`, `userUpdated`, and `initialSession` (and emits unauthenticated when expired/null).
- [moderation_provider.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderation_provider.dart):
  - `ModerationCapabilityNotifier.build()` watches `(s.status, s.session?.user.id, s.session?.accessToken, s.session?.expiresAt)` and `identityProvider` status; synchronously returns `.unauthenticated()` on sign-out and `.loading()` during identity/session changes while incrementing `_generation` to discard any stale in-flight fetches.
  - Added `invalidateOnAuthorizationFailure({errorCode, errorMessage})` on `ModerationCapabilityNotifier` to increment `_generation` and synchronously replace cached capabilities with fail-closed `ModerationCapabilityState.error(..., capabilities: ModerationCapabilities.none())` (`canAccessModeration = false`, `shouldExposeEntryPoint = false`) on `_isCapabilityRevocationCode(errorCode)` (`forbidden_moderator_only`, `mfa_required`, `account_suspended`, `unauthorized`, `session_expired`).
  - Updated `ModerationQueueNotifier` (`_fetchPage`, `claimDispute`, `build`) to clear `items = const []` / cursors immediately on revocation/MFA errors and preserve the cleared fail-closed access-denied status for the same `authUserId` while completely resetting on user switch/sign-out.
  - Updated `ModerationDetailNotifier` (`loadDispute`, `claimDispute`, `resolveDispute`, `build`) to clear `detail = null` (`clearDetail: err is AuthFailureException || err.code == 'dispute_access_denied'`), clear sensitive chat/case state immediately, and invoke `invalidateOnAuthorizationFailure` on privilege/MFA/session errors (preserving global capabilities when a single case triggers `dispute_access_denied`).
  - Added `_disposed` and `_generation` guards across all async continuations.

### 3.2 Access-Denial UI & State Behavior
- [moderation_state.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/moderation_state.dart): Added `actionErrorCode == 'dispute_access_denied'` to `ModerationDetailState.isAccessDenied`.
- [moderator_dispute_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderator_dispute_detail_screen.dart) & [moderation_queue_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderation_queue_screen.dart): Reordered access-denied / session-expired gates ahead of `!capState.canAccessModeration` while sensitive `detail` and `items` are cleared to `null` / `[]`, ensured `_UnclaimedDisputeClaimView` does not reappear after an action-level `dispute_access_denied`, and surfaced `errorMessage ?? actionErrorMessage` safely.

---

## 4. Workstream C — Live Local GoTrue & PostgREST Integration Results

Script: [verify_stage4_45_m6_c_gotrue_aal2_integration.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_c_gotrue_aal2_integration.ps1) executed against `http://kong:8000` inside `supabase_network_local_exchange` (synthetic ephemeral email user, zero printed tokens/passwords/secrets):

| Step | Check Executed | Result | Observed Evidence |
|---|---|---|---|
| 1 | GoTrue `/auth/v1/health` | **VERIFIED** | HTTP `200`, `version=v2.199.0` |
| 2 | Real GoTrue `POST /auth/v1/signup` & `POST /auth/v1/token?grant_type=password` | **VERIFIED** | HTTP `200`, real JWT issued with `role=authenticated`, `aal=aal1` |
| 3 | Real PostgREST `POST /rest/v1/rpc/provision_user` with GoTrue AAL1 JWT | **VERIFIED** | HTTP `200`, `provisioned=true` |
| 4 | Real PostgREST `POST /rest/v1/rpc/get_my_moderation_capabilities` (after temporary local role promotion) | **VERIFIED** | HTTP `200`, `is_priv=true`, `aal_verified=false`, `can_access=false`, `reason=mfa_required` |
| 5 | Protected RPCs via PostgREST with real GoTrue AAL1 JWT (`get_moderator_dispute_queue`, `get_moderator_dispute_detail`) | **VERIFIED DENIED** | HTTP `403`, `pg_code=42501`, `message=MFA_REQUIRED: Multi-factor authentication (aal2) is required for moderator access` |
| 6 | Real GoTrue TOTP enrollment `POST /auth/v1/factors` (`factor_type: 'totp'`) | **BLOCKED (Config)** | HTTP `422`, `error_code=mfa_totp_enroll_not_enabled`, `msg=MFA enroll is disabled for TOTP` (`GOTRUE_MFA_TOTP_ENROLL_ENABLED=false`, `GOTRUE_MFA_TOTP_VERIFY_ENABLED=false` in `supabase_auth_local_exchange`; `supabase/config.toml` has no `[auth.mfa]` section and is protected from edits) |
| 7 | GoTrue `challenge` + `verify` -> real GoTrue `aal2` JWT -> `aal2` PostgREST RPC access checks | **UNVERIFIED (Blocked by Step 6)** | Cannot mint a live GoTrue `aal2` JWT while `GOTRUE_MFA_TOTP_ENROLL_ENABLED=false` / `GOTRUE_MFA_TOTP_VERIFY_ENABLED=false` |
| 8 | Real GoTrue `POST /auth/v1/logout` + invalidated token probe (`GET /auth/v1/user`) + synthetic user soft-demotion/ban cleanup | **VERIFIED** | Logout HTTP `204`, post-logout `/auth/v1/user` HTTP `403`; synthetic user demoted (`role='user'`, `account_status='deleted'`) & Auth banned, `priv_users = 0` |

---

## 5. Verification & Regression Test Results

### 5.1 SQL Suites (PostgreSQL 15.20, `-v ON_ERROR_STOP=1`, Rolled Back) — **8 / 8 PASSED**
- `verify_stage4_45_m6_c_detail_truncation_metadata.sql` — **PASSED** (0, <200, ==200, >200=205, unauthorized denial, M6-B reassignment detail transfer)
- `verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql` — **PASSED**
- `verify_stage4_45_m6_a_authorization_remediation.sql` — **PASSED**
- `verify_stage4_45_m1_moderator_hardening.sql` — **PASSED**
- `verify_stage4_45_m2_moderator_rpcs.sql` — **PASSED**
- `verify_stage4_39_batch2_disputes.sql` — **PASSED**
- `verify_stage4_35_hardening.sql` — **PASSED**
- `verify_stage4_42_idempotency_retention.sql` — **PASSED**

### 5.2 Live Catalog Verification
- `public.get_moderator_dispute_detail`: `owner = postgres`, `prosecdef = t`, `search_path = pg_catalog, public, extensions`, `PUBLIC` & `anon` `EXECUTE = f`, `authenticated` `EXECUTE = t`.
- `supabase_migrations.schema_migrations`: `total_migrations = 29`, `latest_migration = 20261216170000`.
- Clean DB state: `priv_users = 0`, `disputes = 0`, `hist_rows = 0`.

### 5.3 Flutter Analysis & Full Test Suite — **150 / 150 PASSED (`0` issues)**
- `flutter analyze`: **No issues found!** (`7.6s`)
- `flutter test --no-pub -r compact --timeout 30s`: **`150 / 150` passed** (`0` failures, `0` skips), including:
  - [moderator_m6_c_cache_and_truncation_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/moderator_m6_c_cache_and_truncation_test.dart) (`8` unit/widget tests covering M-04 invalidation cases 1–8 and M-03 truncation UI)
  - [moderator_dashboard_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/moderator_dashboard_test.dart)
  - [moderator_claim_and_resolution_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/moderator_claim_and_resolution_test.dart)
  - [identity_ui_and_routing_test.dart](file:///C:/Projects/LocalExchange/test/features/identity/identity_ui_and_routing_test.dart)

---

## 6. Files Created / Modified & Protected Checks

- **Created:**
  - `supabase/migrations/20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql`
  - `supabase/tests/verify_stage4_45_m6_c_detail_truncation_metadata.sql`
  - `supabase/tests/verify_stage4_45_m6_c_gotrue_aal2_integration.ps1`
  - `test/features/moderation/moderator_m6_c_cache_and_truncation_test.dart`
  - `docs/stage4/stage4_45_m6_c_moderator_workflow_and_aal2_verification_report.md`
- **Modified:**
  - `lib/features/auth/presentation/auth_provider.dart`
  - `lib/features/moderation/domain/moderation_state.dart`
  - `lib/features/moderation/domain/moderator_dispute_detail.dart`
  - `lib/features/moderation/presentation/moderation_provider.dart`
  - `lib/features/moderation/presentation/moderation_queue_screen.dart`
  - `lib/features/moderation/presentation/moderator_dispute_detail_screen.dart`
- **Untouched:** `supabase/config.toml` (SHA-256 unchanged), M1/M2/M6-A/M6-B migrations, Supabase Cloud.
