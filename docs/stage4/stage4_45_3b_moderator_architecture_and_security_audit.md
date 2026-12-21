# LocalExchange — Stage 4.45 Batch 3B Report
## Moderator Dispute Workflow Design & Authorization Audit

**Date (UTC):** 2026-12-11
**Stage:** 4.45 — Batch 3B (Read-Only Architecture & Security Audit)
**Workspace:** `C:\Projects\LocalExchange`
**Cloud Project Ref:** `odfnltinkpjwsafvjbon` (PostgreSQL `17.12` · `24` deployed migrations · `0` moderator/admin accounts)
**Git HEAD:** `4874f3c4e004257d938a66eba182c94e96ad567a`
**Scope:** Strictly read-only inspection, threat modeling, UX architecture, and roadmap planning. Zero source files, tests, migrations, Cloud records, roles, policies, or `supabase/config.toml` were altered.

---

## 1. Executive Summary

LocalExchange already possesses a hardened **server-side core** for exchange dispute escalation and resolution: `platform_users.role` is non-writable by clients, `is_moderator_or_admin()` is `SECURITY DEFINER` with a pinned `search_path`, `open_exchange_dispute` atomically freezes reservations/sessions/chat and revokes live location shares, and `resolve_exchange_dispute` enforces active moderator authorization, self-resolution conflict guards, deterministic row locking, single-application accounting, SHA-256 idempotency, deduplicated notifications, and audit logging.

However, an end-to-end moderator workflow is **currently BLOCKED from runtime or production operation** by four architectural gaps:
1. **Zero Provisioned Moderator Identities (`BLOCKED`):** Cloud `platform_users` contains `2` `'user'` accounts and `0` `'moderator'` / `'admin'` accounts, and no documented/automated provisioning + MFA enrollment runbook exists yet.
2. **Zero Moderator UI or Capability Layer (`NOT IMPLEMENTED`):** Flutter (`lib/`) has zero callers for `resolve_exchange_dispute`, no moderator screens or routes, and `PlatformIdentity` / `_build_my_identity_payload` intentionally omit `role`.
3. **Missing Triage/Queue/Evidence RPCs (`NOT IMPLEMENTED`):** No RPCs exist to list pending disputes, claim `'open'` -> `'under_review'`, fetch scoped evidence timelines/messages, review `user_reports`, process `appeals`, or sanction confirmed abusers.
4. **Moderator RLS Scoping & Security Hardening Gaps (`FAIL / REMEDIATION REQUIRED`):**
   - `messages_select_participant` (`202611270005:366-368`) omits `is_moderator_or_admin()`, blocking moderator direct reads of disputed chat evidence despite `conversations_select_participant_or_reported_mod` (`202611270005:334-353`) intending access.
   - `location_proposals_select_participants_or_mod` (`20261206033449:22-45`) and `platform_users_select_own_or_mod` (`202611270005:248-250`) give moderators overly broad direct table visibility (including non-disputed exact venue coordinates and `platform_users.auth_user_id`), rather than restricting moderators to strictly scoped, dispute-bound `SECURITY DEFINER` RPC projections.
   - `is_moderator_or_admin()` and `resolve_exchange_dispute()` do not yet enforce `aal2` MFA verification, `audit_logs` has no append-only DB immutability trigger, and suspending a moderator does not immediately invalidate an active JWT access token at the Auth layer.

---

## 2. Current Dispute Architecture (Implemented vs. Proposed)

### 2.1 Implemented & Deployed Backend Objects (`24` Migrations)

| Component | Exact Location | Current Verified Behavior |
|---|---|---|
| **Role & Status Model (`platform_users`)** | `202611270002:7-20`, `202611270005:214,248-250`, `202611300002:6-10` | `role IN ('user', 'moderator', 'admin')` (default `'user'`), `account_status IN ('active', 'suspended', 'banned', 'pending_deletion', 'deleted')`. Client roles hold `SELECT` only (`INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER` and PostgreSQL 17 `MAINTAIN` revoked). `_build_my_identity_payload` (`202611300001:15-40`) excludes `role`. |
| **Authorization Helper (`is_moderator_or_admin`)** | `202611270005:43-57,144,153` | `STABLE SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`. Verifies `pu.auth_user_id = auth.uid() AND pu.account_status = 'active' AND pu.role IN ('moderator', 'admin')`. Granted only to `authenticated` (`PUBLIC`, `anon` revoked). |
| **Participant Dispute Opening (`open_exchange_dispute`)** | `20261210160000:3107-3375,3849-3850` | Active participant check (`auth.uid()` -> `platform_users` -> `cash_provider_user_id`/`upi_provider_user_id`), eligible states `('meeting_confirmed' [unexpired 4h window], 'in_progress')`, SHA-256 idempotency, advisory + `FOR UPDATE` row locks, `disputes` insert (`UNIQUE (allocation_id)`), sets `match_allocations.status = 'disputed'`, `exchange_sessions.status = 'disputed'`, `conversations.status = 'read_only'`, revokes `temporary_location_shares` (`current_point = NULL`), writes `match_events`, `notification_events`, and `audit_logs`. Preserves reserved liquidity and triggers zero auto-penalties. |
| **Moderator Dispute Resolution (`resolve_exchange_dispute`)** | `20261210160000:3379-3813,3852-3853` | Requires `auth.uid()`, `account_status = 'active'`, `role IN ('moderator', 'admin') AND is_moderator_or_admin()`. Blocks self-resolution (`opened_by_user_id`, `cash_provider_user_id`, `upi_provider_user_id`). Locks `disputes -> match_allocations -> exchange_sessions -> liquidity_intents (ORDER BY id ASC) -> user_profiles (ORDER BY user_id ASC)`. Accepts only `'resolved_completed'` or `'resolved_cancelled'`. Updates both intents atomically via `_compute_intent_status_after_release`, updates allocation/session/conversation/dispute, emits `match_events`, deduplicated `notification_events`, and `audit_logs`. Granted to `authenticated, service_role`. |
| **Supporting Dispute & Safety Tables** | `202611270003:37-130`, `202611270004:91-308`, `202611270005:214-479` | `disputes` (`UNIQUE allocation_id`, statuses `open`, `under_review`, `resolved_completed`, `resolved_cancelled`, `appealed`, `closed`), `match_allocations`, `exchange_sessions`, `reputation_events`, `user_reports`, `appeals`, `audit_logs` (`SELECT` for `is_moderator_or_admin()` only, zero client write grants). |
| **Participant Dispute UI (Flutter)** | `open_dispute_sheet.dart`, `match_request_detail_screen.dart:1090-1165`, `matches_provider.dart`, `matching_repository.dart:389-424`, `exchange_dispute.dart` | Participants can open disputes from `meeting_confirmed` / `in_progress`, see frozen/read-only banners, view dispute reason/opener/summary/timestamps, and handle `PGRST301` JWT expiry (`REL-01`), scoped sheet errors (`UI-01`), and clean `resolved_completed` state (`UI-02`). |

### 2.2 Proposed / Missing Components (Not Yet Implemented)

| Component | Current Status | Needed Addition |
|---|---|---|
| **Moderator Provisioning & MFA Enforcement** | Not implemented (`0` moderators) | Dedicated admin provisioning runbook/SQL + MFA (`aal2`) enforcement inside `is_moderator_or_admin()` / resolution RPCs + immediate session revocation on suspension. |
| **Moderator Queue, Detail & Evidence RPCs** | Not implemented | `get_my_moderation_capabilities()`, `get_moderator_dispute_queue(...)`, `claim_exchange_dispute(...)`, `get_moderator_dispute_detail(...)` (projection-filtered with `LEX-XXXXXX` only, redacted exact coords unless actively disputed). |
| **RLS Least-Privilege Fixes** | Partial / flawed | Restrict direct moderator table `SELECT` on PII/coordinates (`platform_users`, `location_proposals`) in favor of safe projections, and scope `messages`/`conversation_participants` moderator access strictly to active disputed/reported cases (or expose exclusively via `get_moderator_dispute_detail`). |
| **Audit-Log DB Immutability Trigger** | Table grant revoked only | Add `BEFORE UPDATE OR DELETE` trigger on `public.audit_logs` (and `public.reputation_events`) rejecting mutations at engine level. |
| **Report Review, Sanctions & Appeals RPCs** | Tables exist; no mod RPCs | `review_user_report(...)`, `apply_account_moderation_action(...)`, `submit_appeal(...)`, `resolve_appeal(...)`. |
| **Flutter Moderator Module** | Not implemented | `lib/features/moderation/` (router guards, capability provider, queue dashboard, dispute detail + evidence viewer, idempotent resolution sheet, resolution history). |

---

## 3. Moderator Provisioning & Identity Proposal

### 3.1 Security Requirements Check
- No client RPC or PostgREST policy may ever write `platform_users.role` (`user`, `moderator`, `admin`).
- Never store or read authorization roles from user-writable `auth.users.raw_user_meta_data`.
- Never place `service_role` keys or hardcoded moderator credentials in Flutter (`EnvConfig` already blocks `service_role` tokens).
- Never provide self-registration or public sign-up for moderators.
- Require **dedicated operational moderator accounts** (separate phone/email identity that does **not** hold liquidity intents or participate in consumer exchanges) to eliminate accidental dual-hatting and enforce strict separation of duties.

### 3.2 Recommended Provisioning Workflow

1. **Create Identity in Supabase Auth:** Admin creates a dedicated operator user in Supabase Auth (or invites via Supabase Dashboard / controlled admin CLI script) bound to a corporate/operator credential, with TOTP MFA enabled (`auth.mfa`).
2. **Provision Platform Record & Elevate Role (DB Admin Only):**
   - Operator authenticates once (or admin script runs under `postgres`/`service_role` with change-control ticket), creating/binding a `platform_users` row (`account_status = 'active'`).
   - Promotion to `role = 'moderator'` (or `'admin'`) occurs **only** via a privileged SQL migration / runbook function (`service_role` or `postgres` owner) that logs an immutable row into `public.audit_logs` (`action = 'role.granted'`, `target_table = 'platform_users'`, reason/ticket ID).
   - **No self-promotion RPC** is exposed to `authenticated` (not even `admin` via mobile app for initial launch; role changes stay out-of-band in Supabase SQL/admin tooling until a dedicated Web Admin Console with dual-control approval exists).
3. **MFA / Authentication Assurance (`aal2`):**
   - Moderators must enroll a TOTP factor (`supabase.auth.mfa.enroll` / `challengeAndVerify`) to obtain JWT claim `aal = 'aal2'`.
   - Update privileged moderation RPCs (`resolve_exchange_dispute`, future triage/sanction RPCs) to enforce:
     `NULLIF(pg_catalog.current_setting('request.jwt.claims', true)::jsonb ->> 'aal', '') = 'aal2'` (raising `42501 MFA_REQUIRED`), ensuring a stolen phone OTP alone (`aal1`) cannot resolve disputes.
4. **Revocation, Suspension & Termination Handling:**
   - **Step A (Immediate DB lock):** Update `platform_users` (`role = 'user'`, `account_status = 'suspended'`, `suspension_reason = ...`) inside a transaction writing `audit_logs` (`role.revoked` / `account.suspended`). Because `is_moderator_or_admin()` re-evaluates `platform_users` per call, all subsequent RPCs and RLS checks reject immediately.
   - **Step B (Immediate Auth session termination):** Call Supabase Auth Admin `signOut(auth_user_id, 'global')` and ban/disable the `auth.users` record (`banned_until = 'infinity'`) so existing refresh tokens cannot mint new JWTs and short-lived access tokens are terminated across devices.
5. **Safe Capability Exposure to Flutter:**
   - Expose read-only `get_my_moderation_capabilities()` (`SECURITY DEFINER`) returning `{is_moderator: bool, role: 'moderator'|'admin'|'user', aal_verified: bool}` derived purely from `auth.uid()` + `platform_users` + JWT `aal`. Flutter uses this strictly to control menu/route visibility; every data query and mutation still enforces server-side RBAC.

---

## 4. End-to-End Moderator Dispute Resolution Workflow

### 4.1 12-Step Operational Sequence

1. **Moderator Authentication:** Dedicated operator signs in via Supabase Auth + verifies TOTP MFA (`aal2`).
2. **Moderator Dashboard Entry:** App invokes `get_my_moderation_capabilities()`; if authorized (`is_moderator = true` and `aal_verified = true`), user may enter the `/moderation` workspace.
3. **Pending Dispute Queue:** `get_moderator_dispute_queue(p_status_filter, p_limit, p_cursor)` returns anonymized queue cards (`dispute_id`, `allocation_id`, `status`, `reason_code`, age/SLA, INR hold amount, cash/UPI `LEX-XXXXXX` IDs, opener `LEX-XXXXXX`).
4. **Dispute Detail & Claim (`open` -> `under_review`):** Opening or claiming a case calls idempotent `claim_exchange_dispute(p_dispute_id, p_idempotency_key)`, transitioning `'open'` -> `'under_review'`, assigning `reviewed_by_admin_id` (requires a nullable column addition or reuse/rename on `disputes` — currently `disputes` only has `resolved_by_admin_id`), and writing `audit_logs`.
5. **Exchange & Participant History:** Detail projection displays both participants' `LEX-XXXXXX` public IDs, display names, `reliability_tier`, aggregate `completed_exchanges_count` / `cancelled_allocations_count` / `disputed_allocations_count`, plus chronological `match_events` and `intent_status_history` for this allocation only.
6. **Evidence & Report Review:** Shows `disputes.reason_code` & `description`, read-only `messages` belonging solely to `conversations.allocation_id = disputed.allocation_id`, agreed venue `place_name` & `area_label` (and exact coordinates **only** if strictly required for a safety-incident investigation, logged in `audit_logs`), plus any linked `user_reports` referencing that same `allocation_id`/`conversation_id`.
7. **Resolution Decision:** Moderator selects outcome `'resolved_completed'` or `'resolved_cancelled'` and writes a factual resolution summary (`10..2000` chars). Client generates a stable UUIDv4 retry key via `IdempotencyKeyManager`.
8. **Resolution Confirmation:** Two-step confirmation dialog summarizes exact financial capacity and reputation impacts (e.g., `"₹X hold will be finalized as completed and both parties receive +1 completed count"` vs `"₹X hold will be released back to both intents with no automatic penalty"`) and prevents double-submit.
9. **Server-Side Authorization:** `resolve_exchange_dispute` validates `auth.uid()`, active `platform_users.account_status`, `role IN ('moderator', 'admin')`, `aal2` MFA, `is_moderator_or_admin()`, conflict-of-interest guard (`caller != opener` and `caller NOT IN participants`), valid disputable status, SHA-256 idempotency, and deterministic `FOR UPDATE` locking.
10. **Audit Event Creation:** Appends immutable `audit_logs` entry (`action = 'dispute.resolved_completed' | 'dispute.resolved_cancelled'`, `actor_user_id`, `actor_role`, `target_table = 'disputes'`, `target_id`, metadata).
11. **Participant Notifications:** Inserts deduplicated `notification_events` for both `cash_provider_user_id` and `upi_provider_user_id` (`ON CONFLICT (dedup_key) DO NOTHING`).
12. **Final Exchange & Reputation State:** Participants see the updated terminal status, `resolution_summary`, and `resolved_at` in `MatchRequestDetailScreen` with chat locked `read_only`.

### 4.2 Moderator Data Visibility & Privacy Boundary

| Data Element | Moderator Visibility | Rationale & Rule |
|---|---|---|
| **Public IDs (`LEX-XXXXXX`), display name, city, tier, summary counts** | **Allowed (Dispute-scoped)** | Needed to review participant reliability and attribution without revealing PII. |
| **Dispute reason, description, `match_events`, dual-confirmation timestamps** | **Allowed (Dispute-scoped)** | Core objective evidence for determining completion vs cancellation. |
| **Disputed session `messages` & linked `user_reports`** | **Allowed (Scoped to disputed `allocation_id`)** | Required by `TRUST_AND_SAFETY.md §3.1`; must never leak unrelated conversations. |
| **Venue `place_name`, `area_label`, `scheduled_meet_at`** | **Allowed (Dispute-scoped)** | Supports no-show / venue timeline review. |
| **Exact `location_proposals` coordinates (`exact_point`)** | **Restricted (Audit-logged break-glass or masked by default)** | Default to `place_name` + `area_label`; remove blanket `is_moderator_or_admin()` `SELECT` across non-disputed proposals (`20261206033449:25`). |
| **Phone numbers (`auth.users.phone`), OTPs, tokens, UPI IDs / bank details** | **NEVER EXPOSED** | Strictly excluded from `platform_users` and all moderator projections (`SECURITY_ARCHITECTURE.md`). |
| **`auth.users.id` (`platform_users.auth_user_id`), `My Location` GPS, live `temporary_location_shares`** | **NEVER EXPOSED** | Revoked on dispute opening (`current_point = NULL`); no business need for auth UIDs in moderation UI. |

---

## 5. Existing Resolution Outcomes & Database Consequences

Per the live contract in `public.resolve_exchange_dispute` (`20261210160000:3379-3813`), **only two outcomes** are accepted (`INVALID_RESOLUTION_OUTCOME` `22023` otherwise): `'resolved_completed'` and `'resolved_cancelled'`. Note that `disputes.status` CHECK constraint (`202611270004:183-192`) also permits `'open'`, `'under_review'`, `'appealed'`, and `'closed'`, which currently have no state-transition RPCs.

| Dimension | Outcome 1: `resolved_completed` (`3554-3652`) | Outcome 2: `resolved_cancelled` (`3653-3709`) |
|---|---|---|
| **`disputes` row** | `status = 'resolved_completed'`, `resolution_summary = v_summary`, `resolved_by_admin_id = v_caller_user_id`, `resolved_at = v_now` | `status = 'resolved_cancelled'`, `resolution_summary = v_summary`, `resolved_by_admin_id = v_caller_user_id`, `resolved_at = v_now` |
| **`match_allocations` row** | `status = 'resolved_completed'`, `completed_at = COALESCE(completed_at, v_now)` (guarded by `WHERE status = 'disputed'`) | `status = 'resolved_cancelled'`, `cancelled_at = COALESCE(cancelled_at, v_now)`, `cancellation_reason = left(v_summary, 200)` (guarded by `WHERE status = 'disputed'`) |
| **`exchange_sessions` row** | `status = 'completed'` | `status = 'cancelled'` |
| **Both `liquidity_intents`** | `reserved_amount_paise -= allocated`, `completed_amount_paise += allocated`, `version += 1`, `status` via `_compute_intent_status_after_release` (becomes `completed` if `remaining = 0` & `reserved = 0`); 2 `intent_status_history` rows appended (`changed_by_user_id = moderator`) | `reserved_amount_paise -= allocated`, `completed_amount_paise` unchanged, `version += 1`, `status` via `_compute_intent_status_after_release` (reverts to `active`/`partially_allocated` or `completed`/`expired`); 2 `intent_status_history` rows appended |
| **`reputation_events` & `user_profiles`** | Inserts `exchange_completed` (`delta_completed = 1`) **once per `(user_id, allocation_id)`** (`NOT EXISTS` guard), increments `completed_exchanges_count`, recomputes `reliability_tier` | **Zero `reputation_events` inserted and zero profile counters changed** (`disputed_allocations_count` is not modified automatically, consistent with neutral review; confirmed violations require a separate moderation sanction RPC) |
| **`conversations`** | Sets `status = 'read_only'` if `'active'` | Sets `status = 'read_only'` if `'active'` |
| **`match_events`** | Inserts `event_type = 'dispute.resolved_completed'`, `actor_user_id = moderator` | Inserts `event_type = 'dispute.resolved_cancelled'`, `actor_user_id = moderator` |
| **`notification_events`** | 2 rows (`dispute_resolved_completed`) for cash & UPI providers, `dedup_key = 'dispute_resolved:<dispute_id>:resolved_completed:<user_id>'` | 2 rows (`dispute_resolved_cancelled`) for cash & UPI providers, `dedup_key = 'dispute_resolved:<dispute_id>:resolved_cancelled:<user_id>'` |
| **`audit_logs`** | `action = 'dispute.resolved_completed'`, `actor_role = v_caller_role`, `target_table = 'disputes'` | `action = 'dispute.resolved_cancelled'`, `actor_role = v_caller_role`, `target_table = 'disputes'` |

**Minor Gap Noted:** Unlike `open_exchange_dispute`, `resolve_exchange_dispute` does not explicitly run a defense-in-depth `UPDATE temporary_location_shares SET status = 'revoked', current_point = NULL` sweep; adding it makes resolution unconditionally safe even if legacy rows had stale active shares.

---

## 6. Security Threat Model (12 Moderator Attack & Failure Scenarios)

| # | Threat | Existing Protection | Remaining Gap | Recommended Mitigation | Required Test |
|---|---|---|---|---|---|
| **1** | **Ordinary user invokes moderator RPC** | `resolve_exchange_dispute` checks `v_caller_role IN ('moderator', 'admin') AND is_moderator_or_admin()` (`20261210160000:3434-3438`); `role` is client-immutable. | No capability/queue/claim RPCs exist yet; future RPCs must enforce same check before any state read. | Enforce uniform `_require_active_moderator(require_aal2 => true)` helper at entry of every moderation RPC. | SQL + PostgREST tests invoking `resolve_exchange_dispute`, queue, claim, and detail RPCs as `'user'` -> assert `42501`. |
| **2** | **Moderator attempts self-resolution (as dispute opener)** | Explicit check `v_caller_user_id = v_dispute.opened_by_user_id` raises `SELF_RESOLUTION_FORBIDDEN` (`42501`) (`20261210160000:3504-3508`). | None in `resolve_exchange_dispute`; future `claim_exchange_dispute` and `get_moderator_dispute_detail` could expose counterparty info if not blocked there too. | Enforce self-exclusion on **queue visibility, claim, detail read, and resolution**, plus forbid moderator accounts from creating liquidity intents/matches (`role = 'user'` required for trading RPCs). | Two-role SQL test where moderator opens a dispute -> rejected on resolve, claim, and detail. |
| **3** | **Moderator resolves dispute involving own account (non-opener participant)** | `v_caller_user_id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id)` raises `42501` (`20261210160000:3505-3507`). | Moderators could inspect their own counterparty's `user_reports` via `is_moderator_or_admin()` RLS (`user_reports_select_reporter_or_mod`, `202611270005:431`) if not filtered! | Exclude `reported_user_id = me` and participant disputes in RLS & moderation RPCs; mandate non-trading operational accounts. | SQL test verifying moderator cannot view `user_reports` targeting themselves or resolve peer disputes. |
| **4** | **Suspended moderator invokes RPC** | `resolve_exchange_dispute` checks `v_caller_status <> 'active'` (`42501`) and `is_moderator_or_admin()` checks `account_status = 'active'`. | An active JWT access token remains valid until expiry if `auth.users` isn't also banned/signed out globally. | On suspension, atomically set `account_status = 'suspended'`, revoke `role = 'user'`, ban `auth.users`, and revoke all refresh sessions. | SQL test with suspended moderator JWT -> rejected `42501`; Flutter test shows access-denied / forced sign-out. |
| **5** | **Revoked moderator session** | `resolve_exchange_dispute` verifies `auth.uid()` live against `platform_users`; client `REL-01` handles `PGRST301`. | Cached Flutter provider state could still render moderator route briefly on cold resume before capability re-check finishes. | Never persist `isModerator` across app restarts; gate moderator routes on fresh live `get_my_moderation_capabilities()` + `aal2` check; redirect immediately on `401`/`PGRST301`. | Flutter router & provider test simulating `PGRST301` / revoked capability -> immediate redirect out of `/moderation`. |
| **6** | **Two moderators resolve same dispute concurrently** | Both serialize on `SELECT ... FROM public.disputes FOR UPDATE` (`3482-3486`); second sees `v_dispute.status NOT IN ('open','under_review','appealed')` and raises `DISPUTE_ALREADY_RESOLVED` (`55000`). | No optimistic lock (`updated_at` / claim owner) prevents Mod B from overwriting Mod A while status is `under_review` before commit. | Add `claim_exchange_dispute` (`assigned_moderator_id`) + warn/require handoff override if claimed by another moderator. | **Two-connection** `psql` concurrency test verifying only 1 moderator commits and intents update once. |
| **7** | **Duplicate resolution requests (retry vs altered payload)** | SHA-256 `_idempotency_prepare` with transaction advisory lock replays identical outcome cleanly and rejects changed payload with `23505 IDEMPOTENCY_CONFLICT` (`3456-3479`). | Replay currently hits `RETURN v_replayed_payload` **after** checking role/status (`3434-3438`) — good! No Flutter `IdempotencyKeyManager` scope exists yet for resolution. | Bind Flutter resolution sheet to `IdempotencyKeyManager` (`scope: 'resolve_dispute:$disputeId'`) reusing key on network/dropped HTTP 200 and clearing on validation/conflict. | Local loopback HTTP dropped-200 test + SQL replay/conflict test for `resolve_exchange_dispute`. |
| **8** | **Unauthorized evidence access (chats, coordinates, PII)** | Direct `messages` & `temporary_location_shares` block non-participants today; phones never stored in `public.*`. | `messages_select_participant` blocks moderators from *legitimate* dispute chat; `location_proposals_select_participants_or_mod` & `platform_users_select_own_or_mod` allow moderators to `SELECT` *non-disputed* rows & `auth_user_id`! | Serve dispute detail strictly through scoped `get_moderator_dispute_detail` (redacting `auth_user_id`, exact coordinates unless incident-justified & logged), drop blanket moderator `SELECT` on non-disputed `location_proposals` / `platform_users`, and scope moderator RLS cleanly. | Negative SQL RLS tests: moderator `SELECT` on non-disputed `messages`, non-disputed `location_proposals`, and `auth_user_id` returns 0 rows / denied. |
| **9** | **Privilege escalation via client-supplied parameters** | `provision_user` hardcodes `'user'`; `resolve_exchange_dispute` derives `v_caller_user_id`, `v_caller_role` solely from `auth.uid()` + DB `platform_users`. | Future moderator RPCs could accidentally accept `p_actor_id` or read `raw_user_meta_data` if poorly written. | Ban any `p_moderator_id` / `p_role` parameter on RPCs; always derive actor from `auth.uid()` -> `platform_users`. | Static SQL audit & negative test passing forged role claims in `raw_user_meta_data`. |
| **10** | **Direct table writes bypassing RPC authorization** | `platform_users`, `disputes`, `match_allocations`, `liquidity_intents`, `reputation_events`, `audit_logs` have RLS ON and `INSERT`/`UPDATE`/`DELETE`/`TRUNCATE`/`MAINTAIN` revoked from `authenticated`/`anon`/`PUBLIC`. | Need continuous schema regression check so no new migration re-grants default table write privileges. | Keep existing Stage 4 privilege assertion tests active for all new moderation tables/columns. | SQL privilege matrix check (`information_schema.role_table_grants` + `relacl` `MAINTAIN` check). |
| **11** | **Audit-log tampering** | `audit_logs` grants `SELECT` only to `is_moderator_or_admin()`; zero `INSERT`/`UPDATE`/`DELETE` grants to client roles. | No DB trigger stops accidental `UPDATE`/`DELETE` from `SECURITY DEFINER` bugs or `service_role` scripts; `audit_logs_select_mod_or_admin` lets non-admin moderators read all admin actions. | Add `BEFORE UPDATE OR DELETE` immutability trigger on `public.audit_logs` raising `42501`; restrict full `audit_logs` reads to `is_admin_user()` (give moderators dispute-scoped `audit_logs` in detail RPC). | SQL test attempting `UPDATE`/`DELETE` on `audit_logs` under `postgres`/`service_role` fails with immutability error. |
| **12** | **Moderator account takeover (SIM swap / stolen device)** | Phone OTP verified via Supabase Auth; `platform_users` isolates session mapping. | Single-factor SMS OTP alone is vulnerable to SIM-swap; `is_moderator_or_admin()` does not check MFA `aal2`. | Require TOTP MFA (`aal2`) for moderator RPCs + `resolved_by_admin_id` short session timeout + alerts on moderator login/resolution. | SQL test calling moderator RPC with `aal1` JWT -> rejected `42501 MFA_REQUIRED`; succeeds with `aal2`. |

---

## 7. Moderator UI Architecture (Flutter Proposal)

### 7.1 Design Tokens & Component Reuse
Keep all moderator screens consistent with `AppColors`, `AppSpacing`, `AppRadius`, `LexPrimaryButton`, `LexSecondaryButton`, `LexStateViews`, and Material 3 flat cards (`lib/app/theme/app_tokens.dart`, `lib/core/widgets/`):
- **Palette:** Use `AppColors.deepPlum` / `AppColors.turmericYellow` sparingly for high-clarity escalation/queue badges while keeping neutral `surfaceLight`/`surfaceDark` cards and `>=48dp` interactive touch targets.
- **Zero-Custody & PII Consistency:** Display amounts exclusively via `PaiseFormatter.formatInr(...)` and participant identities strictly as `LEX-XXXXXX` + `displayName` + `reliabilityTier`. Never include free-form payment instructions, phone numbers, or UPI IDs.

### 7.2 Feature Structure (`lib/features/moderation/`)
- **`domain/`:** `moderation_capability.dart`, `moderator_dispute_item.dart`, `moderator_dispute_detail.dart`, `resolution_decision.dart`.
- **`data/`:** `moderation_repository.dart` (`getMyModerationCapabilities`, `fetchDisputeQueue`, `claimDispute`, `fetchDisputeDetail`, `resolveExchangeDispute` mapping `PGRST301`, `FORBIDDEN_MODERATOR_ONLY`, `MFA_REQUIRED`, `SELF_RESOLUTION_FORBIDDEN`, `DISPUTE_ALREADY_RESOLVED`, `IDEMPOTENCY_CONFLICT`).
- **`presentation/`:**
  - `moderation_provider.dart` (holds `capabilities`, queue pagination, filters, detail state, and scoped `IdempotencyKeyManager`).
  - `moderation_queue_screen.dart`: Status filter chips (`All Open`, `Open`, `Under Review`, `Appealed`, `Resolved History`), SLA age badge, hold amount (`₹`), dispute reason chip, `LEX-XXXXXX` pair summary.
  - `moderator_dispute_detail_screen.dart`: Case header + claim indicator, anonymized cash vs UPI participant summary cards, objective `match_events` timeline, scoped evidence tabs (dispute text, read-only session chat transcript, agreed venue metadata, linked `user_reports`), and sticky **Resolve Dispute** action panel.
  - `resolve_dispute_sheet.dart`: Scoped error state (following `UI-01` isolation), outcome radio (`Resolve as Completed` vs `Resolve as Cancelled`), factual summary validator (`10..2000` chars), and explicit confirmation summary dialog showing exact intent/reputation impacts before invoking `resolve_exchange_dispute`.
  - **Access-Denied & Expired-Session Views:** Standard non-moderators attempting `/moderation/...` are redirected to `/home` in `appRouterProvider` (`go_router` redirect) plus backed by a fail-closed `ModerationAccessDeniedView`; `aal1` prompts MFA step-up; `PGRST301` routes cleanly to sign-in.

### 7.3 Navigation & Entry Point
- Expose a **"Moderation Queue"** entry tile inside `SettingsPlaceholderScreen` **only** when `moderationCapabilityProvider.value?.isAuthorized == true` (never rendered for standard users, and routes guarded in `appRouterProvider` against deep-links, `loading`, `unauthenticated`, and non-moderator roles).
- Consumer bottom `NavigationBar` (`MainShellScreen`, `5` destinations) remains unchanged for normal participants.

---

## 8. Verification & Test Strategy

### 8.1 Local Automated Tests (No Cloud Account Required)
1. **SQL Authorization & Isolation (`supabase/tests/`):**
   - `ordinary_user` rejected (`42501`) on `resolve_exchange_dispute`, capability/queue/claim/detail RPCs.
   - Moderator self-resolution rejected (`42501`) as opener and as cash/UPI participant.
   - Suspended moderator (`account_status <> 'active'`) and `aal1` non-MFA moderator rejected (`42501`).
   - Negative RLS verification: moderator blocked from non-disputed `messages`, non-disputed exact `location_proposals`, `auth_user_id`, and `audit_logs` `UPDATE`/`DELETE`.
   - Resolution outcomes (`resolved_completed` and `resolved_cancelled`): exact reservation subtraction, `completed_amount_paise`, `_compute_intent_status_after_release`, `intent_status_history`, `reputation_events` uniqueness, `audit_logs`, and `notification_events` dedup.
   - SHA-256 idempotent replay and `23505 IDEMPOTENCY_CONFLICT` on `resolve_exchange_dispute`.
2. **PostgreSQL Two-Connection Concurrency Tests:**
   - Mod A and Mod B concurrently call `resolve_exchange_dispute` on the same dispute -> exactly 1 succeeds, second fails `DISPUTE_ALREADY_RESOLVED` (`55000`), intent amounts update exactly once.
   - Simultaneous participant completion confirmation vs moderator resolution -> serialized cleanly on `match_allocations FOR UPDATE`.
3. **Flutter Unit, Widget & Loopback HTTP Tests (`flutter test`):**
   - `ModerationRepository` error mapping (`PGRST301` -> `AuthFailureException`, `42501` -> `AuthFailureException`, `23505` -> `ValidationException`).
   - Loopback HTTP dropped-200 replay test for `resolveExchangeDispute` via `IdempotencyKeyManager`.
   - Router guard tests: standard user blocked from `/moderation`, `aal1` forced to MFA step-up, `loading` prevents UI flash, expired session recovers cleanly.
   - Widget tests: queue filter chips, `LEX-XXXXXX`-only detail rendering (assert zero PII strings), scoped resolution sheet error isolation, confirmation dialog copy, and double-tap suppression.

### 8.2 Controlled Cloud E2E Tests (Requires Approved Cloud Moderator Provisioning)
- **Prerequisite:** Provision **two isolated test moderator accounts** (`MOD-TEST-1`, `MOD-TEST-2`, `role = 'moderator'`, TOTP MFA enrolled, zero active trading intents) plus existing consumer test accounts `User A` & `User B` on staging Cloud `odfnltinkpjwsafvjbon`.
- **Cloud Checks:**
  1. `User A` / `User B` attempt calling moderator queue/resolve RPCs on Cloud -> confirm `42501`.
  2. `MOD-TEST-1` authenticates via MFA (`aal2`), views pending dispute created during staging run, claims `'open'` -> `'under_review'`, confirms no phone/UPI/`auth_user_id` in network payloads, and resolves (`resolved_completed` in Run 1; `resolved_cancelled` on a second throwaway test allocation in Run 2).
  3. Verify Cloud `match_allocations`, `liquidity_intents`, `reputation_events`, `notification_events`, and `audit_logs`, plus verify suspension/revocation immediately blocks `MOD-TEST-1`.

---

## 9. Prioritized Implementation Roadmap

| Batch | Title | Scope & Deliverables | Dependencies | Approval Gate |
|---|---|---|---|---|
| **M1** | **Moderator Security Hardening & MFA Schema** | Update `is_moderator_or_admin()` (`aal2` option/check), add `claim_exchange_dispute` (`assigned_moderator_id`), add `audit_logs` immutability trigger, tighten `location_proposals` / `platform_users` moderator RLS, add defense-in-depth `temporary_location_shares` revoke in `resolve_exchange_dispute`, and fix `messages` moderator dispute scope. | None (builds on 24 existing migrations) | Architecture & migration review before Cloud deploy |
| **M2** | **Moderator Provisioning, Queue & Detail RPCs** | Implement `get_my_moderation_capabilities()`, `get_moderator_dispute_queue()`, `get_moderator_dispute_detail()`, plus initial SQL regression & 2-connection concurrency tests; document admin-only moderator provisioning + MFA + suspension-revocation runbook. | **M1** | Security audit of all `SECURITY DEFINER` projections (`0` PII leaked) |
| **M3** | **Flutter Moderator Auth Capability, Guards & Queue** | Implement `moderation` repository, `ModerationCapabilityNotifier`, MFA (`aal2`) prompt/gate, `app_router.dart` fail-closed guards, and `ModerationQueueScreen` with status filters + resolution history + unit/widget tests. | **M2** | `flutter analyze` + router security test sign-off |
| **M4** | **Dispute Detail & Scoped Evidence Review UI** | Implement `ModeratorDisputeDetailScreen` showing participant `LEX-XXXXXX` summaries, `match_events` timeline, read-only session chat, agreed venue details, and linked `user_reports`. | **M3** | PII redaction widget verification |
| **M5** | **Resolution Workflow & Idempotency UI** | Implement `ResolveDisputeSheet` (scoped error handling, summary validator, outcome confirmation dialog, `IdempotencyKeyManager`, dropped-HTTP-200 loopback tests). | **M4** | Full local Flutter + SQL regression sign-off |
| **M6** | **Report/Sanction/Appeal RPCs (Optional Pre-Launch or Post-M5)** | Add `review_user_report`, `apply_account_moderation_action` (`moderation_confirmed_violation` + suspension), `submit_appeal`, `resolve_appeal`. | **M2** | Policy alignment with `TRUST_AND_SAFETY.md` |
| **M7** | **Controlled Cloud Provisioning & E2E Acceptance** | Explicit user-approved Cloud migration push (`M1–M2`), provisioning of controlled Cloud moderator account(s) with MFA, live Cloud E2E dispute resolution verification, and release readiness review. | **M1–M5** + explicit user approval | Explicit approval required for **every** Cloud write/role/migration step |

---

## 10. Risks, Blockers & Unresolved Product/Architecture Decisions

1. **P1 Blocker — Zero Cloud Moderator Accounts:** Live Cloud verification of `resolve_exchange_dispute` cannot occur until approved moderator provisioning runs.
2. **Product Decision — Moderator Auth Factor & App Surface:** LocalExchange currently uses phone-OTP login for consumers. Decide whether moderators sign in via Supabase Auth Email/Password + TOTP MFA (or Phone OTP + TOTP MFA) inside a role-gated mobile route vs. a separate admin/web build (`kIsWeb` / separate app flavor). Using separate non-trading moderator accounts with TOTP MFA is strongly recommended.
3. **Product Decision — Counterparty Rebuttal Field (`MOD-02`):** Because `disputes` holds one `description` from `opened_by_user_id` and immediately locks `conversations` to `'read_only'`, decide whether to add an optional structured `counterparty_response` (submitted once via RPC within 24h) before or during `'under_review'`.
4. **Policy Decision — Post-Cancellation Sanctions (`resolved_cancelled`):** Today `resolved_cancelled` is financially and reputationally neutral. Decide when `M6` (`moderation_confirmed_violation` + temporary suspension for confirmed no-show/fraud) must ship relative to initial production launch.
5. **Policy Decision — Exact Coordinates in Moderator View:** Confirm whether moderators see only `area_label` + `place_name` by default, revealing `exact_point` only under an explicit audit-logged `reason = 'safety_incident'` action.

---

## 11. Exact Files & Database Objects Inspected

- **Migrations & SQL Tests:**
  - [202611270002_identity_and_liquidity_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270002_identity_and_liquidity_tables.sql) (`platform_users`, `user_profiles`, `liquidity_intents`)
  - [202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql) (`reputation_events`, `user_blocks`, `user_reports`, `disputes`, `appeals`, `notification_events`, `idempotency_keys`, `audit_logs`)
  - [202611270005_security_helpers_and_rls.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270005_security_helpers_and_rls.sql) (`is_moderator_or_admin`, `is_admin_user`, grants, and all 25-table RLS policies including `conversations`, `messages`, `user_reports`, `disputes`, `audit_logs`)
  - [202611300001_identity_provisioning_and_profile_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611300001_identity_provisioning_and_profile_rpcs.sql) (`_build_my_identity_payload`, `provision_user`)
  - [202611300002_revoke_authenticated_identity_writes.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611300002_revoke_authenticated_identity_writes.sql)
  - [202612020004_phase6_security_and_reputation_fixes.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202612020004_phase6_security_and_reputation_fixes.sql) (least-privilege grants & neutral pre-confirmation cancellation)
  - [20261206033449_exchange_session_lifecycle_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261206033449_exchange_session_lifecycle_rpcs.sql) (`_recalculate_reliability_tier`, `location_proposals_select_participants_or_mod`)
  - [20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql) (`user_reports` hardening, `submit_user_report`, `MAINTAIN` revocations)
  - [20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql) (`_build_my_match_request_payload`)
  - [20261210160000_stage_4_42_idempotency_retention_and_sha256.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261210160000_stage_4_42_idempotency_retention_and_sha256.sql) (`open_exchange_dispute`, `resolve_exchange_dispute`, grants)
  - [verify_stage4_39_batch2_disputes.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_39_batch2_disputes.sql)
- **Architecture, Policy & Audit Docs:**
  - [TRUST_AND_SAFETY.md](file:///C:/Projects/LocalExchange/docs/security/TRUST_AND_SAFETY.md)
  - [stage4_45_1_read_only_dispute_reliability_audit.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_45_1_read_only_dispute_reliability_audit.md)
- **Flutter Files:**
  - [app_router.dart](file:///C:/Projects/LocalExchange/lib/app/router/app_router.dart), [app_tokens.dart](file:///C:/Projects/LocalExchange/lib/app/theme/app_tokens.dart), [main_shell_screen.dart](file:///C:/Projects/LocalExchange/lib/features/shell/presentation/main_shell_screen.dart)
  - [platform_identity.dart](file:///C:/Projects/LocalExchange/lib/features/identity/domain/platform_identity.dart), [exchange_dispute.dart](file:///C:/Projects/LocalExchange/lib/features/matching/domain/exchange_dispute.dart)
  - [matching_repository.dart](file:///C:/Projects/LocalExchange/lib/features/matching/data/matching_repository.dart), [open_dispute_sheet.dart](file:///C:/Projects/LocalExchange/lib/features/matching/presentation/widgets/open_dispute_sheet.dart), [match_request_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/matching/presentation/match_request_detail_screen.dart)

---

## 12. Workspace Preservation Verification

Verified against `C:\Projects\LocalExchange`:
- **Git HEAD:** `4874f3c4e004257d938a66eba182c94e96ad567a` (matches expected)
- **`supabase/config.toml` SHA-256:** `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A` (matches expected)
- **Local migration count:** `24` `.sql` files (unchanged)
- **Cloud DB / Auth / Roles:** Untouched (`0` Cloud queries/mutations executed in Batch 3B; baseline account/migration facts cite Stage 4.45 Batch 1 & Batch 3A read-only preflights)

---

## 13. Audit Classification Matrix (`PASS` / `FAIL` / `NOT VERIFIED` / `BLOCKED`)

| Audit Area | Classification | Rationale |
|---|---|---|
| **Server-controlled `platform_users.role` immutability** | **PASS** | Client roles hold `SELECT` only; `provision_user` hardcodes `'user'`; all write/`MAINTAIN` privileges stripped. |
| **Participant dispute opening (`open_exchange_dispute`) & participant Flutter UI (`REL-01`, `UI-01`, `UI-02`)** | **PASS** | Atomically freezes capacity/chat, revokes live location shares, logs events/notifications, and passes local security/widget/HTTP tests (`125/125`). |
| **`resolve_exchange_dispute` core authorization, locking, conflict guard & SHA-256 idempotency** | **PASS** | Enforces active moderator role, blocks opener & participant self-resolution, locks deterministically, updates liquidity once, writes audit/notifications. |
| **Moderator RLS scoping (`messages` blocked vs `location_proposals`/`platform_users` over-broad) & `audit_logs` trigger/MFA `aal2`** | **FAIL (Hardening Required before Moderator Launch)** | Moderators cannot read disputed `messages` via RLS, have overly broad direct `SELECT` on non-disputed `location_proposals` / `platform_users.auth_user_id`, lack an `audit_logs` immutability trigger, and have no `aal2` MFA requirement yet. |
| **Moderator queue/claim/detail/report/appeal/sanction RPCs & Flutter Moderator UI** | **NOT VERIFIED (Not Yet Implemented)** | Zero Flutter moderator screens/repositories or backend queue/triage/detail RPCs exist to test yet. |
| **Live Cloud moderator provisioning & Cloud E2E resolution** | **BLOCKED** | Zero moderator/admin accounts exist on Cloud (`odfnltinkpjwsafvjbon`), and Cloud writes/account creation are prohibited in this audit stage. |
