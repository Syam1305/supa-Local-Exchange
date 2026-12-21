# LocalExchange — Stage 4.45 M5: Moderator Workflow Integration & Security Audit

**Date (UTC):** 2026-12-16  
**Workspace:** `C:\Projects\LocalExchange`  
**Audit Scope:** Stage 4.45 Batches M1–M4 (Database Security Hardening, Moderator Read RPCs, Flutter Dashboard/Queue/Detail UI, Dispute Claiming & Resolution, Router/Auth/Idempotency Integration, and SQL/Flutter Test Suites)  
**Cloud Status:** **NOT DEPLOYED** (Cloud remains at 24 migrations with 0 moderator/admin accounts; local PostgreSQL 15.20 has 26 migrations applied.)  
**Overall Readiness Verdict:** **`READY WITH CONDITIONS`**

---

## 1. Executive Summary

An end-to-end integration and security audit of the Stage 4.45 M1–M4 moderator workflow found strong defense-in-depth across the **moderation RPCs and Flutter client**:
- Privileged RPCs (`get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail`, `claim_exchange_dispute`, `resolve_exchange_dispute`) consistently enforce server-verified `auth.uid()`, active `platform_users`, privileged role (`moderator`/`admin`), and JWT `aal = 'aal2'` via `SECURITY DEFINER` functions with pinned `search_path` (`pg_catalog, public, extensions`) and revoked `PUBLIC`/`anon` `EXECUTE` privileges.
- `audit_logs` write privileges are revoked from clients and protected by `BEFORE UPDATE OR DELETE` and `BEFORE TRUNCATE` immutability triggers.
- `claim_exchange_dispute` and `resolve_exchange_dispute` enforce deterministic row locking, self-moderation bans, SHA-256 idempotency replay, and defense-in-depth `temporary_location_shares` coordinate scrubbing.
- Flutter UI fails closed on missing capability or `aal1` sessions, enforces client-side validation + confirmation dialog, and reuses UUIDv4 idempotency keys across retryable network errors while clearing state on sign-out/account changes.

However, the audit identified **1 High**, **4 Medium**, and **4 Low** findings that must be addressed (especially the High direct-table RLS bypass and Medium `resolve_exchange_dispute` `'open'`/`'appealed'` ownership gap) **before** deploying M1–M4 to Supabase Cloud or provisioning real moderator accounts. In addition, several end-to-end runtime properties (live GoTrue TOTP `aal2` JWT issuance, live Kong/PostgREST HTTP calls, PG 17 `MAINTAIN` execution, and Cloud MFA settings) remain **UNVERIFIED** locally.

---

## 2. Architecture and Workflow Reviewed

### Backend (PostgreSQL / Supabase Migrations & SQL Suites)
- [202611270002_identity_and_liquidity_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270002_identity_and_liquidity_tables.sql), [202611270003_matching_and_coordination_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270003_matching_and_coordination_tables.sql), [202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql), [202611270005_security_helpers_and_rls.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270005_security_helpers_and_rls.sql)
- [20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql) (`open_exchange_dispute`, initial `resolve_exchange_dispute`)
- [20261210160000_stage_4_42_idempotency_retention_and_sha256.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261210160000_stage_4_42_idempotency_retention_and_sha256.sql) (`_idempotency_request_hash`, `_idempotency_prepare`, `_idempotency_store`)
- [20261211120000_stage_4_45_m1_moderator_security_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql) (M1-A..D)
- [20261211130000_stage_4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211130000_stage_4_45_m2_moderator_rpcs.sql) (M2 capability/queue/detail RPCs + indexes)
- SQL test suites: [verify_stage4_45_m1_moderator_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m1_moderator_hardening.sql), [verify_stage4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m2_moderator_rpcs.sql), [verify_stage4_39_batch2_disputes.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_39_batch2_disputes.sql)
- Operational runbook & config: [moderator_provisioning_and_revocation_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/moderator_provisioning_and_revocation_runbook.md), [config.toml](file:///C:/Projects/LocalExchange/supabase/config.toml)

### Frontend (Flutter / Riverpod / GoRouter)
- Domain models: [moderation_capability.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/moderation_capability.dart), [moderation_state.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/moderation_state.dart), [moderator_dispute_queue.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/moderator_dispute_queue.dart), [moderator_dispute_detail.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/moderator_dispute_detail.dart), [moderator_dispute_action.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/moderator_dispute_action.dart)
- Repository, providers & router: [moderation_repository.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/data/moderation_repository.dart), [moderation_provider.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderation_provider.dart), [app_router.dart](file:///C:/Projects/LocalExchange/lib/app/router/app_router.dart), [auth_provider.dart](file:///C:/Projects/LocalExchange/lib/features/auth/presentation/auth_provider.dart), [idempotency_key_manager.dart](file:///C:/Projects/LocalExchange/lib/core/network/idempotency_key_manager.dart)
- Screens & widgets: [moderation_dashboard_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderation_dashboard_screen.dart), [moderation_queue_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderation_queue_screen.dart), [moderator_dispute_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderator_dispute_detail_screen.dart), [moderator_dispute_card.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/widgets/moderator_dispute_card.dart), [moderator_mfa_gate_view.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/widgets/moderator_mfa_gate_view.dart), [moderator_resolve_sheet.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/widgets/moderator_resolve_sheet.dart), [moderation_status_banner.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/widgets/moderation_status_banner.dart), [settings_placeholder_screen.dart](file:///C:/Projects/LocalExchange/lib/features/settings/presentation/settings_placeholder_screen.dart)
- Flutter moderation & security tests: [moderator_dashboard_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/moderator_dashboard_test.dart), [moderator_claim_and_resolution_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/moderator_claim_and_resolution_test.dart), [stage4_39_batch3_security_test.dart](file:///C:/Projects/LocalExchange/test/security/stage4_39_batch3_security_test.dart)

---

## 3. Findings Grouped by Severity

### Critical
*None identified.*

---

### High

#### H-01: Residual Blanket `is_moderator_or_admin()` Direct `SELECT` RLS Policies Bypass Assignment Isolation and Privacy Scoping
- **Locations:**
  - [202611270005_security_helpers_and_rls.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270005_security_helpers_and_rls.sql#L214-L479):
    - `public.disputes` (`disputes_select_participants_or_mod`, lines 442–444)
    - `public.liquidity_intents` (`liquidity_intents_select_owner_or_mod`, lines 263–265)
    - `public.user_profiles` (`user_profiles_select_own_or_mod`, lines 253–255)
    - `public.match_requests` (`match_requests_select_participants`, lines 280–285)
    - `public.match_allocations` (`match_allocations_select_participants_or_mod`, lines 288–293)
    - `public.match_events` (`match_events_select_participants_or_mod`, lines 296–308)
    - `public.exchange_sessions` (`exchange_sessions_select_participants_or_mod`, lines 311–313)
    - `public.intent_status_history` (`intent_status_history_select_owner_or_mod`, lines 268–277)
    - `public.reputation_events` (`reputation_events_select_own_or_mod`, lines 408–410)
    - `public.user_reports` (`user_reports_select_reporter_or_mod`, lines 429–431)
    - `public.appeals` (`appeals_select_appellant_or_mod`, lines 447–449)
    - `public.conversations` (`conversations_select_participant_or_reported_mod`, lines 334–353)
  - [20261211120000_stage_4_45_m1_moderator_security_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql#L130-L139):
    - `public.audit_logs` (`audit_logs_select_mod_or_admin`, lines 131–139)
- **Live Verification Evidence:** Queried `pg_policies` on local `supabase_db_local_exchange` and confirmed all 14 `SELECT` policies containing `is_moderator_or_admin()` or `is_admin_user()` remain active for role `authenticated`.
- **Risk / Impact:** While M1 tightly scoped `messages`, `location_proposals`, and `platform_users`, and M2 built assignment-scoped RPCs (`get_moderator_dispute_queue`, `get_moderator_dispute_detail`), `authenticated` still holds `GRANT SELECT` plus broad `OR public.is_moderator_or_admin()` policies on the tables above. Any active `aal2` moderator calling Supabase PostgREST directly (outside the Flutter UI) can:
  1. Read **all** rows of `public.disputes` — enumerating unclaimed `description` text, other moderators' `assigned_moderator_id` assignments, and self-involved disputes (bypassing M2's anti-enumeration and assignment isolation).
  2. Read **all** `public.audit_logs` with `target_table IN ('disputes', 'user_reports', 'appeals')`, including actions on other moderators' disputes and self-involved disputes.
  3. Read **all** users' `public.liquidity_intents` (exposing `approx_location`, `approx_geohash`, `area_label`, `notes`, and amounts across non-disputed intents), `match_requests`, `match_allocations`, `match_events`, `exchange_sessions`, and `user_profiles`.
- **Note on High-Sensitivity PII:** `auth.users` phone numbers, `platform_users.auth_user_id`, `location_proposals.exact_point`/`place_address`, `messages`, `temporary_location_shares`, and `idempotency_keys` are **not** exposed by these residual policies.

---

### Medium

#### M-01: `resolve_exchange_dispute` Permits Resolving Unclaimed `'open'` Disputes and Bypasses Assignment Ownership on `'appealed'` Disputes
- **Location:** `public.resolve_exchange_dispute` in [20261211120000_stage_4_45_m1_moderator_security_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql#L618-L630).
- **Evidence:**
  ```sql
  IF v_dispute.status NOT IN ('open', 'under_review', 'appealed') THEN ...
  IF v_dispute.status = 'under_review'
     AND v_dispute.assigned_moderator_id IS NOT NULL
     AND v_dispute.assigned_moderator_id <> v_caller_user_id THEN
      RAISE EXCEPTION 'DISPUTE_CLAIMED_BY_OTHER_MODERATOR: ...';
  END IF;
  ```
- **Risk / Impact:**
  1. **Unclaimed `'open'` bypass:** Although Flutter M4 blocks resolving until claimed (`ModeratorDisputeDetail.canResolveBy`, [moderator_dispute_detail.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/moderator_dispute_detail.dart#L430-L438)), a direct RPC caller can invoke `resolve_exchange_dispute` on an unclaimed `'open'` dispute without claiming it first (skipping `dispute.claimed` `match_events`/`audit_logs` and leaving `assigned_moderator_id = NULL`, which also causes `get_moderator_dispute_detail` to deny access even to the resolving moderator).
  2. **`'appealed'` ownership bypass:** The guard only checks `v_dispute.status = 'under_review'`. If a dispute is in `'appealed'` status with `assigned_moderator_id` set to Moderator A, Moderator B can directly call `resolve_exchange_dispute` and finalize Moderator A's assigned dispute — inconsistent with `get_moderator_dispute_detail` ([M2](file:///C:/Projects/LocalExchange/supabase/migrations/20261211130000_stage_4_45_m2_moderator_rpcs.sql#L422)) and `is_assigned_dispute_moderator_for_*` ([M1](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql#L374-L401)), both of which treat `'appealed'` as assignment-scoped.

#### M-02: No Operational RPC for Admin Reassignment / Stale Claim Release, and Admin Queue Oversight Cannot Open Unassigned Details
- **Locations:**
  - [20261211120000_stage_4_45_m1_moderator_security_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql#L623-L630)
  - [20261211130000_stage_4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211130000_stage_4_45_m2_moderator_rpcs.sql#L246,L422)
  - [moderator_provisioning_and_revocation_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/moderator_provisioning_and_revocation_runbook.md#L154)
- **Risk / Impact:** If a moderator claims a dispute (`status = 'under_review'`) and is subsequently suspended, revoked, or goes offline, the dispute remains locked to that moderator. No audited admin RPC exists to unclaim or reassign it; recovery currently requires manual SQL as `postgres` (runbook §8). Additionally, while `get_moderator_dispute_queue` grants `admin` callers oversight visibility across all moderators' disputes (`v_is_admin`), tapping one in Flutter navigates to `ModeratorDisputeDetailScreen`, where `get_moderator_dispute_detail` rejects them with `DISPUTE_ACCESS_DENIED` (`'Case Access Denied'`).

#### M-03: `get_moderator_dispute_detail` Hard-Caps Messages at First 200 Rows Without Truncation Flag
- **Locations:**
  - [20261211130000_stage_4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211130000_stage_4_45_m2_moderator_rpcs.sql#L521-L527) (`ORDER BY msg.created_at ASC, msg.id ASC LIMIT 200`)
  - [moderator_dispute_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderator_dispute_detail_screen.dart#L615-L623) (`if (messages.length >= 200)`)
- **Risk / Impact:** Conversations exceeding 200 messages silently omit messages 201+ (which are often the most recent messages immediately before the dispute was opened). Additionally, the UI banner triggers heuristically at `>= 200` even when a conversation has exactly 200 messages because the RPC payload provides no `has_more_messages` boolean or total count.

#### M-04: Flutter Capability Provider Stale Cache After Mid-Session Revocation or AAL2 Loss During Mutations
- **Locations:**
  - [moderation_provider.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderation_provider.dart#L410-L428,L679-L691,L809-L832)
  - [moderation_state.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/moderation_state.dart#L221-L228)
- **Evidence:** If a moderator is suspended, demoted, or loses `aal2` mid-session and taps Claim or Resolve, `ModerationQueueNotifier` / `ModerationDetailNotifier` correctly fail closed (`isAccessDenied = true`, `clearDetail = true`) and show `'Queue Access Denied'` / `'Case Access Denied'`. However, `moderationCapabilityProvider` is not invalidated or refreshed on `forbidden_moderator_only`, `account_suspended`, or `mfa_required` exceptions, so navigating back to `ModerationDashboardScreen` or `SettingsPlaceholderScreen` can briefly show stale `canAccessModeration = true` until `'Recheck Access'` is tapped or `authProvider` refreshes. Also note `ModerationDetailState.isAccessDenied` checks `errorCode == 'dispute_access_denied'` (`line 222`) but omits `actionErrorCode == 'dispute_access_denied'` (`lines 226-228`).

---

### Low

#### L-01: `p_idempotency_key` Is Optional (`DEFAULT NULL`) on Privileged Mutation RPCs
- **Location:** [20261211120000_stage_4_45_m1_moderator_security_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql#L153,L481).
- **Evidence:** Both `claim_exchange_dispute` and `resolve_exchange_dispute` default `p_idempotency_key` to `NULL`. Flutter always supplies a UUIDv4 key via `IdempotencyKeyManager`, and SQL row locking + status checks prevent double-claim/double-resolve, so risk is low, though a direct caller omitting the key loses replay convenience on network drops.

#### L-02: `ModerationCapabilityNotifier` Only Verifies `aal2` via JWT Claims; Supabase Auth MFA Config Is Not Enforced in `config.toml`
- **Locations:** [20261211120000_stage_4_45_m1_moderator_security_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql#L14-L15), [config.toml](file:///C:/Projects/LocalExchange/supabase/config.toml#L23-L44).
- **Evidence:** Local `supabase/config.toml` contains no `[auth.mfa]` configuration block, and PostgreSQL cannot enforce GoTrue TOTP enrollment policy directly. Safety currently depends on procedural compliance with [moderator_provisioning_and_revocation_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/moderator_provisioning_and_revocation_runbook.md#L34-L64) (`auth.mfa_factors` pre-check before `role` promotion) and Cloud Auth MFA settings (**UNVERIFIED**).

#### L-03: Deep-Link Cold-Start Redirect Drops Target `disputeId` While Capability Loads & Invalid UUID Produces Generic Retry Error
- **Locations:** [app_router.dart](file:///C:/Projects/LocalExchange/lib/app/router/app_router.dart#L117-L133,L223-L228), [moderation_repository.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/data/moderation_repository.dart#L485-L497).
- **Evidence:** Cold-starting onto `/moderation/disputes/<id>` while `moderationCapabilityProvider.isLoading` redirects to `/moderation` (`app_router.dart:119-122`) without preserving the target route after readiness. Passing a malformed non-UUID `disputeId` hits PostgreSQL `22P02` rather than client-side UUID check, mapping to generic `rpc_error` instead of `invalid_dispute` / `Case Access Denied` (no raw SQL leaks).

#### L-04: `M2` `CASE` Fallbacks Assume Two-Participant Roles Without Explicit `'unknown'` Branch
- **Location:** [20261211130000_stage_4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211130000_stage_4_45_m2_moderator_rpcs.sql#L221-L224,L452-L455,L501-L508,L537-L544).
- **Evidence:** `opened_by_role`, `proposed_by_role`, and `sender_role` use `CASE WHEN ... = cash_provider THEN 'cash_provider' ELSE 'upi_provider' END`. Safe under current two-party allocation invariants, though an explicit `WHEN ... = upi_provider ... ELSE 'unknown'` defensive branch is cleaner.

---

## 4. Verified Security Controls

All controls below were verified by source inspection **and** executed against local PostgreSQL 15.20 (`supabase_db_local_exchange`) and/or the Flutter test suite (`142/142` passing):

1. **Authentication & `aal2` Enforcement on All 5 Privileged RPCs:**
   - Verified in local `pg_proc` and [verify_stage4_45_m1_moderator_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m1_moderator_hardening.sql#L257-L337) + [verify_stage4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m2_moderator_rpcs.sql#L246-L340,L440-L454): unauthenticated, `aal1`, `''`, `'aal3'`, ordinary user (even with `aal2`), suspended moderator, and revoked moderator calls are all rejected (`42501`).
   - `_current_jwt_aal()` ([M1](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql#L16-L42)) reads strictly from server-populated JWT GUCs/JSON claims, never client arguments, and its `EXECUTE` is revoked from `PUBLIC`, `anon`, and `authenticated`.
2. **Function Hardening & Ownership:**
   - Verified in local `pg_proc`: all 11 moderation functions/helpers are owned by `postgres`, marked `SECURITY DEFINER`, have pinned `search_path` (`pg_catalog, public, extensions` or `pg_catalog, public`) with zero `pg_temp`, and have `anon`/`PUBLIC` `EXECUTE` revoked.
3. **`audit_logs` Immutability:**
   - Verified in [verify_stage4_45_m1_moderator_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m1_moderator_hardening.sql#L65-L85,L508-L547): client write privileges (`INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER`) are revoked from `PUBLIC`/`anon`/`authenticated`, and `trg_audit_logs_immutable_row` / `trg_audit_logs_immutable_truncate` reject `UPDATE`, `DELETE`, and `TRUNCATE` even when executed as table owner (`RESET ROLE`).
4. **Scoped Message, Location Proposal & `auth_user_id` Isolation:**
   - Verified in [verify_stage4_45_m1_moderator_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m1_moderator_hardening.sql#L352-L469): `platform_users` RLS (`platform_users_select_own`) prevents moderators/admins from reading other users' `auth_user_id`; `messages` and `location_proposals` RLS allow moderator `SELECT` **only** when actively assigned to that disputed allocation (`under_review`/`appealed`), with `aal2` and non-participant checks; moderators cannot `INSERT` into `messages`.
5. **Anti-Enumeration & PII/Coordinate Redaction in M2 RPCs:**
   - Verified in [verify_stage4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m2_moderator_rpcs.sql#L372-L376,L418-L438,L469-L473): `get_moderator_dispute_detail` returns identical `42501 DISPUTE_ACCESS_DENIED` for missing UUIDs, unclaimed disputes, and other moderators' disputes; queue and detail JSON omit phones, UPI IDs, `auth_user_id`, `place_address`, and `exact_point` coordinates.
6. **Self-Moderation Exclusion:**
   - Verified across `claim_exchange_dispute` ([M1:253-257](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql#L253-L257)), `resolve_exchange_dispute` ([M1:612-616](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql#L612-L616)), `get_moderator_dispute_queue` ([M2:239-240](file:///C:/Projects/LocalExchange/supabase/migrations/20261211130000_stage_4_45_m2_moderator_rpcs.sql#L239-L240)), `get_moderator_dispute_detail` ([M2:420-422](file:///C:/Projects/LocalExchange/supabase/migrations/20261211130000_stage_4_45_m2_moderator_rpcs.sql#L420-L422)), and Flutter UI/notifier guards ([moderator_claim_and_resolution_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/moderator_claim_and_resolution_test.dart#L992-L1014)).
7. **Settlement/Cancellation Atomicity, Single-Application Reputation & Residual Share Scrub:**
   - Verified in [verify_stage4_39_batch2_disputes.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_39_batch2_disputes.sql) and [verify_stage4_45_m1_moderator_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m1_moderator_hardening.sql#L474-L506): deterministic lock ordering (`disputes -> match_allocations -> exchange_sessions -> liquidity_intents id ASC -> user_profiles id ASC`), exact capacity invariants, conversation `read_only`, `temporary_location_shares` `current_point = NULL` + `status = 'revoked'`, `match_events`, `notification_events` (`ON CONFLICT (dedup_key) DO NOTHING`), and `audit_logs`.
8. **Flutter Fail-Closed Capability, Routing, Double-Submit & Idempotency:**
   - Verified across [moderator_dashboard_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/moderator_dashboard_test.dart) (10/10) and [moderator_claim_and_resolution_test.dart](file:///C:/Projects/LocalExchange/test/features/moderation/moderator_claim_and_resolution_test.dart) (7/7): ordinary users cannot see Settings entry or visit `/moderation*`; `ModerationCapabilities.fromJson` ignores spoofed flags; `IdempotencyKeyManager` reuses UUIDv4 keys on retryable network errors and rotates on parameter changes/completion/auth errors; sign-out/account switch disposes and resets notifiers and keys; raw PostgREST SQL errors are never surfaced to UI.

---

## 5. Unverified Controls

| Control / Property | Reason Unverified |
| :--- | :--- |
| **Live GoTrue TOTP MFA Enrollment & `aal2` JWT Propagation** | Local SQL tests inject `request.jwt.claim.aal = 'aal2'` via session GUCs; Flutter tests mock `ModerationRepository`. Live `supabase_auth_local_exchange` TOTP `enroll` -> `challengeAndVerify` -> `aal2` JWT -> Kong/PostgREST `auth.jwt()` flow was not executed end-to-end. |
| **Supabase Cloud Auth MFA Settings & PG 17 Execution** | M1/M2 are not deployed to Cloud; Cloud `auth` MFA settings and PostgreSQL 17 `REVOKE MAINTAIN` execution on `audit_logs` ([M1:94-96](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql#L94-L96)) remain **UNVERIFIED**. |
| **Live HTTP `SupabaseModerationRepository` Integration** | `SupabaseModerationRepository` against local PostgREST (`http://127.0.0.1:54321`) with real HTTP responses was not executed in M5 (Flutter tests use `FakeModerationRepository` or `rpcCaller`). |
| **True Multi-Session Concurrency & Mid-Session Auth Revocation (in M5)** | Ad-hoc two-connection `psql` race scripts documented in M1/M2 reports are not committed under `supabase/tests/` and were not re-executed during M5; live GoTrue refresh-token revocation during an active Flutter session is **UNVERIFIED**. |
| **Notification Delivery Worker Downstream Consumption** | `resolve_exchange_dispute` writes `notification_events`; downstream push delivery is outside M1–M4 and **UNVERIFIED**. |

---

## 6. Missing Test Coverage (by Audit Area)

| Testing Gap | Current State | Missing Coverage |
| :--- | :--- | :--- |
| **1. Direct PostgREST Table RLS Privacy/Isolation** | `verify_stage4_45_m1` tests `messages`, `location_proposals`, and `platform_users`. | No SQL negative tests checking `SELECT` as an `aal2` moderator on `disputes`, `audit_logs`, `liquidity_intents`, `match_allocations`, `match_events`, `exchange_sessions`, `user_profiles`, and `conversations` (Finding **H-01**). |
| **2. Unauthorized Resolution Paths (SQL)** | `verify_stage4_45_m1` tests ordinary user, `aal1`, and Mod B resolving Mod A's `'under_review'` dispute. | Missing SQL tests for: (a) resolving an **unclaimed `'open'` dispute** directly without claiming, (b) Mod B resolving an **`'appealed'` dispute** assigned to Mod A (Finding **M-01**), and (c) self-involved moderator calling `resolve_exchange_dispute` in `verify_stage4_45_m1`. |
| **3. Concurrent Claims (Committed Reproducible Test)** | Covered in M1 report via ad-hoc `psql` script; Flutter tests only sequential mock + in-flight UI guard. | No committed automated concurrency harness (e.g., Dart HTTP or `psql` two-connection test in `test/security/` or `supabase/tests/`) verifying live HTTP concurrent claim/resolve races. |
| **4. Assignment Changes During Detail Access** | Flutter tests `dispute_access_denied` on `loadDispute`, and `dispute_claimed_by_other` in repo unit mapping. | Missing widget/provider test where an assigned moderator has `ModeratorDisputeDetailScreen` open, the dispute is reassigned/claimed by another moderator, and tapping `Resolve Dispute` receives `DISPUTE_CLAIMED_BY_OTHER_MODERATOR` / `DISPUTE_ACCESS_DENIED`. |
| **5. AAL2 Downgrade or Expiration (Flutter)** | Covered in SQL (`aal1`/`''`/`'aal3'`); Flutter tests `mfa_required` only on queue `claimDispute`. | Missing Flutter widget/provider test for live `tokenRefreshed` downgrading `aal2 -> aal1` or `resolveDispute` receiving `mfa_required`, verifying `moderationCapabilityProvider` & detail/dashboard UI lock immediately. |
| **6. Moderator Revocation During Active Session (Flutter)** | SQL tests suspension/revocation mid-session; Flutter tests capability refresh in unit test only. | Missing Flutter widget test where an active `ModeratorDisputeDetailScreen` or `ModerationQueueScreen` receives `account_suspended` / `forbidden_moderator_only` during claim/resolve, and verifies capability + router state lock without stale UI. |
| **7. Audit-Log Tampering (`INSERT` Negative Test)** | SQL checks `UPDATE`/`DELETE`/`TRUNCATE` and static metadata privileges. | Minor: no explicit runtime SQL test asserting `INSERT INTO public.audit_logs` as `authenticated` fails with `42501`. |
| **8. Resolution Retry UI Conflict (`idempotency_conflict`)** | Flutter tests network retry reuse on `resolveDispute`. | Missing Flutter widget test for `resolveDispute` receiving `idempotency_conflict` (`23505`) or `dispute_already_resolved` (`55000`) and surfacing safe non-SQL UI feedback. |

---

## 7. Recommended Corrective Actions (Ordered by Priority)

1. **[P0 — Blocker before Cloud Deploy] Tighten Direct `SELECT` RLS Policies for Moderators (Fix H-01):**
   - Create a forward-only M5/M6 migration removing blanket `OR public.is_moderator_or_admin()` `SELECT` access on `disputes`, `audit_logs`, `liquidity_intents`, `intent_status_history`, `match_requests`, `match_allocations`, `match_events`, `exchange_sessions`, `user_profiles`, `reputation_events`, and `conversations` (or scoping them strictly to `assigned_moderator_id = current_platform_user_id()` / `is_admin_user()` where legitimate oversight is required, while keeping `disputes`, `match_*`, `liquidity_intents` accessible to moderators only via M2 RPCs or assignment-scoped predicates).
   - Scope `audit_logs_select_mod_or_admin` so non-admin moderators can read `audit_logs` only for disputes/reports/appeals assigned to them (leaving full `audit_logs` `SELECT` exclusively to `is_admin_user()`).
   - Add automated SQL negative tests verifying an `aal2` moderator querying those tables directly via `SELECT` sees zero unauthorized/unassigned/self-involved rows.

2. **[P0 — Blocker before Cloud Deploy] Enforce Claim Ownership on `'open'` and `'appealed'` Disputes in `resolve_exchange_dispute` (Fix M-01):**
   - Update `public.resolve_exchange_dispute` in the forward migration:
     - Reject unclaimed `'open'` disputes (require claiming first: `IF v_dispute.status = 'open' OR v_dispute.assigned_moderator_id IS NULL THEN RAISE EXCEPTION 'DISPUTE_NOT_CLAIMED: ...'`).
     - Enforce `v_dispute.assigned_moderator_id <> v_caller_user_id` for **both** `'under_review'` and `'appealed'` statuses.
   - Add SQL negative tests in `verify_stage4_45_m1_moderator_hardening.sql` (or M5/M6 verification) covering direct `resolve_exchange_dispute` on `'open'` and Mod-A-assigned `'appealed'` disputes.

3. **[P1 — Pre-Production Hardening] Add Admin Reassignment / Unclaim RPC & Consistent Admin Detail Oversight (Fix M-02):**
   - Implement an `is_admin_user()`-only, `aal2`-enforced, idempotent `reassign_exchange_dispute(p_dispute_id, p_target_moderator_id, p_reason, p_idempotency_key)` (or `release_dispute_claim`) RPC that blocks self-reassignment, verifies the target is an active non-participant moderator, records `match_events` + `audit_logs`, and resolves stale claims when a moderator is suspended/revoked.
   - Either allow `is_admin_user()` read-only inspection in `get_moderator_dispute_detail` (with self-exclusion preserved) or align `get_moderator_dispute_queue` admin UI expectations cleanly.

4. **[P1 — Pre-Production Hardening] Return Accurate Message Pagination/Truncation Metadata (Fix M-03):**
   - Update `get_moderator_dispute_detail` to fetch `LIMIT 201` (or return `messages_truncated` / `total_message_count`, and confirm whether earliest-200 vs. latest-200 messages is desired for dispute evidence) and update `_MessagesCard` to key the banner off `messagesTruncated`.

5. **[P1 — Pre-Production Hardening] Sync `moderationCapabilityProvider` on Auth/Revocation Errors & Close Flutter Test Gaps (Fix M-04):**
   - Trigger `moderationCapabilityProvider.notifier.refresh()` (or transition capability state fail-closed) when `claimDispute` / `resolveDispute` receives `forbidden_moderator_only`, `account_suspended`, or `mfa_required`, and include `actionErrorCode == 'dispute_access_denied'` in `ModerationDetailState.isAccessDenied`.
   - Add Flutter tests for live `aal2 -> aal1` token downgrade, mid-session revocation during `ModeratorDisputeDetailScreen`, and `dispute_claimed_by_other` / `idempotency_conflict` during `resolveDispute`.

6. **[P2 — Operational & Live Auth Verification]**
   - Configure `[auth.mfa]` TOTP settings in `supabase/config.toml` and verify Supabase Cloud Auth MFA enrollment settings (`totp` enabled), then run a live local HTTP + GoTrue TOTP `aal2` integration test (`SupabaseModerationRepository` -> Kong -> PostgREST -> PostgreSQL).

---

## 8. Cloud Deployment Blockers

Do **not** deploy Stage 4.45 M1–M4 to Supabase Cloud or provision Cloud moderator accounts until all blockers below are cleared:
1. **H-01 Unmitigated:** Direct PostgREST `SELECT` policies still expose unassigned/other-moderator `disputes`, `audit_logs`, `liquidity_intents`, `match_*`, and `user_profiles` to any active `aal2` moderator.
2. **M-01 Unmitigated:** `resolve_exchange_dispute` does not block direct RPC resolution of unclaimed `'open'` or other-moderator `'appealed'` disputes.
3. **Live GoTrue `aal2` + HTTP PostgREST End-to-End Flow Unverified:** TOTP enrollment -> `challengeAndVerify` -> JWT `aal2` -> PostgREST -> Flutter has not yet been tested against a live Supabase Auth + PostgREST stack.
4. **Cloud Migration & PG 17 Verification Pending:** Migrations `20261211120000` (M1), `20261211130000` (M2), and the required M5/M6 remediation migration must be verified against PG 17 (including `REVOKE MAINTAIN`) in a controlled staging/Cloud rollout before provisioning any moderator role.
5. **Cloud Auth MFA Policy & Provisioning Prerequisites:** Cloud Auth TOTP MFA must be confirmed enabled and verified per [moderator_provisioning_and_revocation_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/moderator_provisioning_and_revocation_runbook.md) before promoting any dedicated non-trading operator account.

---

## 9. Checks Executed in This Audit vs. Prior Evidence

| Check | Status in M5 Audit | Observed Output |
| :--- | :--- | :--- |
| Local PostgreSQL migration & `pg_policies` inspection (`supabase_db_local_exchange`) | **EXECUTED (M5)** | `26` migrations (`latest_migration = 20261211130000`), `11` `platform_users` (`0` moderators/admins), `14` moderator/admin RLS policies inspected directly. |
| Local PostgreSQL `pg_proc` privilege & `search_path` inspection | **EXECUTED (M5)** | All 11 moderation functions owned by `postgres`, `SECURITY DEFINER`, pinned `search_path`, zero `PUBLIC`/`anon` `EXECUTE`. |
| `verify_stage4_45_m1_moderator_hardening.sql` (rolled-back tx on PG 15.20) | **EXECUTED (M5)** | **PASS** (exit `0`, `BEGIN ... ROLLBACK`). |
| `verify_stage4_45_m2_moderator_rpcs.sql` (rolled-back tx on PG 15.20) | **EXECUTED (M5)** | **PASS** (exit `0`, `BEGIN ... ROLLBACK`). |
| `verify_stage4_39_batch2_disputes.sql` (rolled-back tx on PG 15.20) | **EXECUTED (M5)** | **PASS** (exit `0`, `BEGIN ... ROLLBACK`). |
| Flutter `flutter analyze` & full `flutter test --no-pub --timeout 30s` | **EXECUTED PRIOR TO M5 (after M4 test fix, zero code changes since)** | `flutter analyze`: `No issues found!`; `flutter test`: `142/142` passed (`moderator_dashboard_test.dart` 10/10, `moderator_claim_and_resolution_test.dart` 7/7, `identity_ui_and_routing_test.dart` 1/1). |
| Live GoTrue TOTP `aal2` HTTP integration & Cloud PG 17 checks | **NOT EXECUTED / UNVERIFIED** | See Section 5. |

---

## 10. Overall Readiness Verdict

**Verdict: `READY WITH CONDITIONS`**

The Stage 4.45 M1–M4 moderator architecture is fundamentally sound on the primary RPC and Flutter application paths, with strong `aal2`, self-moderation, idempotency, anti-enumeration, and audit-immutability controls already verified. However, controlled Cloud deployment is conditioned on completing **P0 remediation (H-01 direct-table RLS tightening and M-01 `resolve_exchange_dispute` claim-ownership enforcement on `'open'`/`'appealed'` disputes)**, closing the **P1 operational/test gaps (M-02..M-04)**, and executing a **live local GoTrue `aal2` + PostgREST HTTP integration test** prior to Cloud rollout.
