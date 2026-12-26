# LocalExchange — Stage 4 CLS-02 Part 2: Admin User Reports Triage Implementation Plan

**Status:** `PLANNING COMPLETE — READY FOR IMPLEMENTATION APPROVAL (ALL OWNER POLICY DECISIONS D1–D6 APPROVED; ZERO OPEN POLICY QUESTIONS)`  
**Document Path:** `docs/stage4/stage4_cls02_part2_admin_user_reports_implementation_plan.md`  
**Authoritative Workspace:** `C:\Projects\LocalExchange`  
**Git Baseline Verified:** Branch `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a` (39 migrations; 18 pre-existing Phase 4.2/CLS-01 working-tree items untouched)  
**Planned Next Migration:** `#40` (pending separate owner implementation approval — do NOT create or execute until approved)

---

## 1. Executive Summary

Stage 4 item **CLS-02 Part 2 (Admin `user_reports` Triage)** is currently **unimplemented**. While end-users can submit structured safety reports via `public.submit_counterparty_report(...)` and view their own submissions via `public.get_my_submitted_reports()`, there are zero backend triage RPCs, zero narrow evidence-inspection RPCs for non-disputed reported conversations, and zero Flutter admin triage screens. Additionally, Migration `#32` (`20261221120000_day3_messages_security_remediation.sql`) properly revoked direct `SELECT` on `public.messages` from `authenticated`, meaning AAL2 administrators currently have no legal, auditable SQL path to inspect chat messages referenced by a standalone `user_reports` row.

Per the **approved owner decisions**:
- **D1 — Admin-Only Access Policy:** CLS-02 Part 2 initial triage access is strictly **ADMIN-ONLY**. Only active `admin` accounts authenticated at `aal2` may list, inspect, review, view narrowly scoped messages for, or resolve `user_reports`. Regular `moderator` accounts are **explicitly denied** access to all CLS-02 Part 2 RPCs regardless of AAL2 status, while **all existing moderator dispute-management permissions (`public.disputes` RPCs) remain preserved and untouched**.
- **D2 — Deleted Message Redaction:** `get_admin_user_report_messages` MUST **never return deleted message content**. For deleted messages (`deleted_at IS NOT NULL`), `body_text` MUST be `NULL`, returning only permitted metadata (`id`, privacy-safe `sender_public_id` & `sender_role`, `created_at`, `is_deleted`), displayed in Flutter with a clear deleted-message placeholder. No alternate RPC, view, Flutter path, or recovery flow may expose deleted message bodies, and all existing `public.messages` deletion, retention, RLS, and direct-table revocations remain preserved.
- **D3 — Message Inspection Lookback: 30 Days:** `get_admin_user_report_messages` MUST enforce a hard server-side **maximum 30-day lookback measured backwards from the selected report's `created_at`** (`msg.created_at >= v_report.created_at - interval '30 days'`). Administrators cannot supply arbitrary date ranges to bypass this limit; queries use bounded keyset pagination within the single verified report-linked conversation; and when a report is older than 30 days (or pre-window messages exist), the window **never silently expands** — only messages within the permitted period are returned and the limitation is explicitly disclosed.
- **D4 — Reporter Notifications & Appeals Exclusion:**
  - Upon terminal resolution, the original reporter receives a strictly **generic** notification (`Resolved`, `Action taken`, or `No action taken`) with **zero** internal moderation notes, evidence, moderator/admin identities, other-user PII, or detailed push-notification preview text. Notification outbox enqueueing is **fault-isolated** from report resolution so delivery/enqueue failures never roll back a resolved report, and `dedup_key` uniqueness guarantees idempotent retries without duplicates. Minimum additive retry-tracking columns & outbox index on `public.notification_events` are documented for safe external push dispatch.
  - **Appeals are explicitly OUT OF SCOPE** for CLS-02 Part 2: no `'appealed'` report transition, appeal filter, appeal workflow RPC, or UI text implying appeal rights is implemented; appeals remain a separately planned future feature requiring its own authorization, workflow, and policy review.
- **D5 — Computed Report Priority:** Report priority is derived deterministically from `public.user_reports.category` using an immutable database-controlled helper `public._user_report_priority_rank(category)`. No separately persisted or client-editable `priority` column is added to `public.user_reports`, queue ordering uses the helper consistently, and clients cannot alter priority via RPC arguments or direct table writes.
- **D6 — Post-Report Message Inspection Window:** Message inspection in `get_admin_user_report_messages` enforces the combined server-side inclusive UTC window `created_at >= report.created_at - INTERVAL '30 days'` AND `created_at <= COALESCE(report.resolved_at, now())`. Pre-report 30-day lookback (**D3**) is preserved, relevant post-submission messages are visible up to `now()` while unresolved or up to `resolved_at` once resolved, and messages outside this combined interval (including post-resolution or anomalous future timestamps) are never exposed.

This plan specifies a minimal, RLS-consistent, `SECURITY DEFINER`, AAL2-enforced architecture that:
1. Reuses existing schema (`public.user_reports`, `public.conversations`, `public.messages`, `public.match_allocations`, `public.exchange_sessions`, `public.match_events`, `public.notification_events`, `public.audit_logs`, and `public.idempotency_keys`) with only minimal forward-only additions in Migration `#40`.
2. Enforces **active `admin` (`role = 'admin' AND account_status = 'active'`) + JWT `aal2` + anti-self-dealing** across all five new `SECURITY DEFINER` RPCs:
   - `public.get_admin_user_reports_queue` *(deterministic priority ordering via `_user_report_priority_rank(category)`)*
   - `public.get_admin_user_report_detail`
   - `public.get_admin_user_report_messages` *(explicit opt-in narrow message inspection, restricted strictly to the selected report's single verified conversation, bounded window `[report.created_at - 30d, COALESCE(report.resolved_at, now())]`, bounded pagination, and `body_text = NULL` for deleted messages)*
   - `public.start_user_report_review`
   - `public.resolve_user_report` *(with fault-isolated, deduplicated generic reporter notification via `public.notification_events` and zero appeal workflow)*
3. **Explicitly prohibits restoring broad direct `SELECT` privileges (or RLS `SELECT` policies) on `public.messages`**, prohibits any persisted client-editable `priority` column, and prohibits any deleted-message recovery feature; preserves Migration `#32` revocations, `public.messages` deletion/retention rules, and `public.user_reports` RLS isolation; logs sensitive detail and message inspections plus every triage state transition in append-only `public.audit_logs` using metadata only (no message bodies or unnecessary PII); and performs **zero automatic suspensions, bans, or reputation penalties**.
4. Preserves existing `public.disputes` moderator capabilities untouched and integrates admin-only report triage into the existing Flutter `lib/features/moderation/` module gated by `ModerationCapabilities.isAdmin`, `ModerationDashboardScreen`, and `GoRouter` `/moderation` MFA enforcement without introducing Firebase, AuthForge, appeals UI, or breaking `lib/features/trust/`.

> **Important Scope Boundary:** No SQL migrations, Dart files, test files, Git operations, Docker provisioning, or Cloud changes were performed in creating or updating this plan. All six owner policy decisions (**D1–D6**) are approved and zero open policy questions remain; Migration `#40` implementation must still wait for explicit owner implementation approval.

---

## 2. Existing Architecture Findings

### 2.1 Confirmed Moderation & Authorization Model
Inspection of Migrations `#25`–`#29`, `#32`–`#36`, and `lib/features/moderation/` establishes the following verified invariants:
- **AAL2 & Active-Account Helpers (`20261211120000_stage_4_45_m1_moderator_security_hardening.sql`):**
  - `public._current_jwt_aal()` extracts `auth.jwt()->>'aal'`.
  - `public.is_moderator_or_admin()` checks `platform_users` (`auth_user_id = auth.uid()`, `account_status = 'active'`, `role IN ('moderator', 'admin')`) AND `_current_jwt_aal() = 'aal2'`.
  - `public.is_admin_user()` checks `platform_users` (`auth_user_id = auth.uid()`, `account_status = 'active'`, `role = 'admin'`) AND `_current_jwt_aal() = 'aal2'`.
- **Onboarding & Capability Enforcement (`20261224120000_phase4_1_moderator_onboarding_hardening.sql`):**
  - `grant_moderator_role` and `revoke_moderator_role` enforce verified staff email binding and emit audit events without exposing raw email PII.
  - `get_my_moderation_capabilities()` returns `can_access_moderation`, `can_view_all_assigned` (`v_role = 'admin'`), `is_admin`, `requires_mfa_step_up`, `has_verified_staff_email`, `has_verified_totp`, and `current_aal`.
  - Flutter mirrors this in `ModerationCapabilities` (`lib/features/moderation/domain/moderation_capability.dart`), `ModerationDashboardScreen`, `ModeratorMfaGateView`, and `app_router.dart` (`L122-L143`).
- **Role Distinction Between Disputes (`disputes`) and Reports (`user_reports`):**
  - **Disputes (`public.disputes`):** Accessible to both `moderator` and `admin` once assigned (`assigned_moderator_id = caller`) via `claim_exchange_dispute`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail`, and `resolve_exchange_dispute`. Every dispute freezes one `match_allocations` row (`disputed`) and its `conversations` row (`read_only`).
  - **User Reports (`public.user_reports`):** Explicitly gated to **`admin`** in existing RLS (`20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql:261-301`):
    - `user_reports_select_reporter_or_mod` permits `reporter_user_id = current_platform_user_id()` OR `(public.is_admin_user() AND reported_user_id <> current_platform_user_id())`. Regular `moderator` accounts are **excluded** from viewing other users' safety reports.
    - `conversations_select_participant_or_reported_mod` similarly grants non-self conversation visibility only to `public.is_admin_user()` when an active `user_reports` row exists in `'submitted'`, `'under_review'`, or `'appealed'`.
    - `public.user_reports.reviewed_by_admin_id` is explicitly named for admin reviewers, and `public.user_reports` has no `assigned_moderator_id` or `claimed_at` column.
  - **Design Implication (Confirmed by Owner Decision):** Requiring active `role = 'admin'` + `aal2` (`public.is_admin_user()`) is **approved** for CLS-02 Part 2. This aligns natively with existing `user_reports` and `conversations` RLS (`20261216150000`), excludes regular `moderator`s regardless of AAL2 status from viewing or acting on user safety reports, and **preserves existing moderator dispute-management permissions (`disputes` RPCs) completely unchanged**.

### 2.2 Confirmed Reporting & Trust Architecture
- `public.submit_user_report(...)` (`20261209154000:49-320`, `20261209064322:38-41`) had direct table `INSERT` revoked from `authenticated, anon, PUBLIC`, and Migration `#34` (`20261222180000:48-55`) revoked `EXECUTE` on `submit_user_report(UUID, ...)` from `PUBLIC, anon, authenticated`.
- Clients submit reports exclusively through `public.submit_counterparty_report(p_reported_public_id, p_category, p_description, p_allocation_id, p_conversation_id, p_evidence_refs)` (`20261222200000:246-452`) and inspect their own filings via `public.get_my_submitted_reports()` (`20261222120000:599`).
- Both `allocation_id` and `conversation_id` are optional individually, **at least one** is mandatory (`INTERACTION_CONTEXT_REQUIRED`), `submit_counterparty_report` verifies caller participation BEFORE looking up the target (`LEX-XXXXXX` non-oracle design), and `submit_user_report` checks that the reported user also participated in that same allocation/conversation (`20261209154000:182-220`), blocks duplicate open reports (`uq_user_reports_open_interaction`), enforces sliding-window rate limits (5/hour, 15/24h), and writes `'user_report.submitted'` into `public.audit_logs`.
- Note on client submission UI (`lib/features/trust/data/trust_repository.dart:364`): `SupabaseTrustRepository.submitCounterpartyReport` always passes `p_evidence_refs: const <String, dynamic>{}`. No file attachments, URLs, or message IDs are currently collected from clients.

### 2.3 Confirmed Day 3 Chat & Message Security Constraints
- Migration `#32` (`20261221120000_day3_messages_security_remediation.sql`) revoked **all** table privileges (`SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER`) on `public.messages` from `PUBLIC, anon, authenticated` and dropped `messages_select_participant`, leaving RLS enabled.
- Therefore, **restoring broad direct `SELECT` privileges (or RLS policies) on `public.messages` is strictly prohibited**. Any report message inspection MUST occur through a single narrow `SECURITY DEFINER` RPC scoped strictly to the selected report's single verified conversation, returning redacted projections (`sender_public_id`, `sender_role`, `body_text` redacted to `NULL` when `deleted_at IS NOT NULL`, `is_deleted`, `created_at`) identical to `get_moderator_dispute_detail` (`20261216170000`).

### 2.4 Schema Terminology Discrepancy Note
The prompt references `match_sessions` and `session_events` as inspection targets. Inspection of `202611270003_matching_and_coordination_tables.sql` confirms those exact table names do **not** exist in LocalExchange. Their actual confirmed table names are:
- `public.exchange_sessions` (`202611270003:111-129`)
- `public.match_events` (`202611270003:89-105`)

---

## 3. Existing Schema Inventory

### 3.1 Confirmed Existing Tables, Columns, Indexes, and Privileges

| Table | Confirmed Existing Structure (Relevant Columns) | Confirmed Constraints / Indexes | Confirmed Client Privileges & RLS |
| :--- | :--- | :--- | :--- |
| `public.user_reports` (`202611270004:132-164`) | `id` (UUID PK), `reporter_user_id` (UUID NOT NULL FK `platform_users`), `reported_user_id` (UUID NOT NULL FK `platform_users`), `allocation_id` (UUID NULL FK `match_allocations`), `conversation_id` (UUID NULL FK `conversations`), `category` (TEXT), `description` (TEXT `10..2000` chars), `evidence_refs_jsonb` (JSONB DEFAULT `'{}'`), `status` (TEXT DEFAULT `'submitted'`), `reviewed_by_admin_id` (UUID NULL FK `platform_users`), `resolution_notes` (TEXT NULL), `created_at`, `updated_at` (`trg_user_reports_updated_at`). | `category IN ('no_show','harassment','suspected_fraud','unsafe_location','off_platform_solicitation','other')`; `status IN ('submitted','under_review','resolved_action_taken','resolved_dismissed','appealed')`; `chk_user_reports_distinct`; `uq_user_reports_open_interaction` (unique active `(reporter, reported, alloc, conv)` where `status IN ('submitted','under_review')`); `idx_user_reports_reported_created`; `idx_user_reports_status_created`; `idx_user_reports_allocation`; `idx_user_reports_conversation`. | `SELECT` granted to `authenticated` (RLS: `user_reports_select_reporter_or_mod` -> reporter OR `is_admin_user()` non-self); `INSERT`/`UPDATE`/`DELETE`/`MAINTAIN` revoked from `PUBLIC, anon, authenticated`. |
| `public.platform_users` (`202611270002:7-22`) | `id` (UUID PK), `auth_user_id` (UUID UNIQUE), `public_id` (`LEX-[A-Z2-9]{6}`), `role` (`'user'\|'moderator'\|'admin'`), `account_status` (`'active'\|'suspended'\|'banned'\|'pending_deletion'\|'deleted'`), `created_at`, `updated_at`. | `idx_platform_users_account_status`. | Direct writes revoked; reads via scoped RLS / `SECURITY DEFINER` RPCs. |
| `public.user_profiles` (`202611270002:27-48`) | `user_id` (PK FK `platform_users`), `display_name`, `preferred_city`, `reliability_tier`, `completed_exchanges_count`, `cancelled_allocations_count`, `disputed_allocations_count`. | `completed/cancelled/disputed >= 0`; `reliability_tier IN ('new','established','trusted','restricted')`. | Direct PII/profile reads blocked across unrelated users. |
| `public.messages` (`202611270004:36-48`) | `id`, `conversation_id`, `sender_user_id`, `body_text` (`1..1000` chars), `client_idempotency_key`, `deleted_at`, `created_at`, `updated_at`. | `idx_messages_conv_created_asc` (`20261211130000` / `20261220150000`), `BEFORE UPDATE` guard trigger `private._messages_before_update_guard()`. | **ALL privileges revoked** from `PUBLIC, anon, authenticated` (`20261221120000`). Access strictly via `SECURITY DEFINER` RPCs. |
| `public.conversations` (`202611270004:8-16`) & `conversation_participants` (`21-31`) | `conversations`: `id`, `allocation_id` (UNIQUE FK `match_allocations`), `status` (`'active'\|'read_only'`), `updated_at`. `conversation_participants`: `(conversation_id, user_id)` PK. | `conversations.allocation_id` is `UNIQUE`. | `conversations_select_participant_or_reported_mod` (`20261216150000:261-275`) allows participant OR (`is_admin_user()` non-self when an active report exists). |
| `public.match_allocations` (`202611270003:37-73`) | `id`, `match_request_id` (UNIQUE), `cash_provider_intent_id`, `upi_provider_intent_id`, `cash_provider_user_id`, `upi_provider_user_id`, `allocated_amount_paise`, `status`, timestamps. | `chk_match_allocations_distinct_users`, expiry/status indexes. | RLS participant/moderator-scoped. |
| `public.exchange_sessions` (`202611270003:111-129`) | `id`, `allocation_id` (UNIQUE), `status`, `agreed_location_proposal_id`, `scheduled_meet_at`. | Unique per allocation. | Participant / dispute-scoped. |
| `public.match_events` (`202611270003:89-105`) | `id`, `match_request_id`, `allocation_id`, `actor_user_id`, `event_type`, `payload_jsonb`, `created_at`. | `idx_match_events_allocation_created`. | Append-only objective match/allocation timeline. |
| `public.disputes` (`202611270004:169-192`) | `id`, `allocation_id` (UNIQUE), `opened_by_user_id`, `assigned_moderator_id`, `status`, `claimed_at`, `resolution_summary`, `resolved_at`. | Separate from `user_reports`; allows non-admin `moderator` role when assigned. | Managed by M1/M2/M6-A/M6-B/M6-C RPCs. |
| `public.audit_logs` (`202611270004:291-304`) | `id`, `actor_user_id`, `actor_role`, `action`, `target_table`, `target_id`, `metadata_jsonb`, `created_at`. | `trg_audit_logs_immutable_row` (`BEFORE UPDATE OR DELETE`), `trg_audit_logs_immutable_truncate`, `REVOKE MAINTAIN` (`20261211120000:100-137`). | Read-only via `audit_logs_select_mod_or_admin` (moderators only see `target_table IN ('disputes','user_reports','appeals')`). Direct client writes revoked. |
| `public.reputation_events` (`202611270004:91-111`) | `id`, `user_id`, `allocation_id`, `event_type`, `delta_completed`, `delta_cancelled`, `delta_disputed`, `notes`. | Objective immutable tally adjustments. | `reputation_events_select_own_or_mod` (`20261216150000`). **No unapproved mutations from report triage.** |
| `public.notification_events` (`202611270004:250-266`) | `id`, `recipient_user_id` (FK `platform_users`), `event_type`, `title` (`VARCHAR(120)`), `body` (`VARCHAR(240)`), `payload_jsonb`, `dedup_key` (`UNIQUE`), `delivery_status` (`'pending'\|'sent'\|'failed'\|'skipped_no_token'`), `read_at`, `created_at`. | `idx_notification_events_recipient_created`; `dedup_key UNIQUE`. No outbox retry columns (`delivery_attempts`, `next_retry_at`) and no active push-dispatch Edge Function in `supabase/functions/` yet. | `SELECT` recipient-only; `UPDATE (read_at)` only (`20261206102611`); `INSERT`/`DELETE`/`TRUNCATE` revoked (`202612020002`). |

### 3.2 Confirmed Existing Schema vs. Proposed Minimum Additions (`Migration #40`)

| Need | Can Reuse Existing Schema? | Proposed Minimum Addition (Clearly Separated from Existing Schema) |
| :--- | :--- | :--- |
| Report workflow status (`submitted`, `under_review`, `resolved_action_taken`, `resolved_dismissed`), category, description, `reviewed_by_admin_id`, `resolution_notes` | **Yes — 100% present** in `public.user_reports` *(legacy `'appealed'` stays unused in table `CHECK` so existing DDL is not destructively altered; **appeals are out of scope in CLS-02 Part 2**)*. | None required for status/category/notes. Keep existing `CHECK` constraints intact; enforce CLS-02 Part 2 scope inside RPCs (`'submitted'`, `'under_review'`, `'resolved_action_taken'`, `'resolved_dismissed'` only). |
| Resolution timestamp & review start timestamp | **Gap:** `public.user_reports` only has `created_at` and `updated_at` (which changes on any update, not strictly initial resolution or claim). | **Add nullable columns:** `review_started_at TIMESTAMPTZ NULL` and `resolved_at TIMESTAMPTZ NULL`, plus a table-level `CHECK` constraint enforcing `resolved_at IS NOT NULL` iff `status IN ('resolved_action_taken', 'resolved_dismissed')` (safe because no triage writes exist yet; verify in migration pre-check). |
| Queue priority sorting (`created_at` + computed priority) | **Gap:** `public.user_reports` has no `priority` column — **and per approved D5, no persisted/editable column shall be added.** | **Approved D5 Design:** Compute deterministic priority strictly via the immutable SQL helper `public._user_report_priority_rank(p_category TEXT)` returning `1` (`'unsafe_location'`, `'suspected_fraud'`), `2` (`'harassment'`, `'off_platform_solicitation'`), `3` (`'no_show'`, `'other'`, or unknown/`NULL` fallback) — backed by partial functional index `idx_user_reports_priority_queue`. Zero `priority` column on `user_reports`, preventing any client tampering. |
| Queue keyset pagination indexes | Partial (`idx_user_reports_status_created` sorts `(status, created_at ASC)`). | Add targeted composite/partial indexes for open-first and full queue scans (`(status, created_at DESC, id DESC)` and `(reviewed_by_admin_id, updated_at DESC) WHERE reviewed_by_admin_id IS NOT NULL`). |
| Linking report to conversation messages | **Yes:** `user_reports.conversation_id` OR `conversations.allocation_id` (unique FK to `user_reports.allocation_id`). Because `submit_user_report` strictly validated mutual participation before creation, every `user_reports` row resolves cleanly to **at most one** `conversations.id`. | **No new FK or junction table needed** for conversation-scoped inspection. `evidence_refs_jsonb` stays untouched. |
| Generic, fault-isolated, duplicate-free reporter notifications & safe push-retry | **Partially present:** `public.notification_events` already has `recipient_user_id`, bounded `title`/`body`, `payload_jsonb`, `dedup_key UNIQUE`, and decoupled `delivery_status` (`'pending'` outbox). **Gaps:** (a) no `delivery_attempts` / `next_retry_at` / `last_attempt_at` retry columns or pending-outbox index on `notification_events`; (b) no push-dispatch Edge Function exists in `supabase/functions/` yet. | **Minimum additions:** (1) Wrap `notification_events` `INSERT ... ON CONFLICT (dedup_key) DO NOTHING` inside a PL/pgSQL `BEGIN ... EXCEPTION WHEN OTHERS` subtransaction inside `resolve_user_report` so enqueue failure never rolls back resolution; (2) Add `delivery_attempts INT NOT NULL DEFAULT 0`, `last_attempt_at TIMESTAMPTZ NULL`, `next_retry_at TIMESTAMPTZ NULL`, and partial outbox index `idx_notification_events_outbox_pending ON (delivery_status, next_retry_at, created_at) WHERE delivery_status IN ('pending', 'failed')` so future/async push delivery can retry safely without duplicate rows. |

---

## 4. Functional Requirements & Scope

> **Approved Cross-RPC Access Policy (Admin-Only):** Every CLS-02 Part 2 RPC below enforces the identical server-side authorization gate: `auth.uid() IS NOT NULL` (`42501 UNAUTHORIZED`) -> `platform_users` provisioned (`P0002 NOT_PROVISIONED`) -> `account_status = 'active'` (`42501 ACCOUNT_SUSPENDED`) -> `role = 'admin'` (`42501 FORBIDDEN_ADMIN_ONLY`; regular `user` AND regular `moderator` accounts are both rejected even at `aal2`) -> `public._current_jwt_aal() = 'aal2' AND public.is_admin_user()` (`42501 MFA_REQUIRED`) -> caller not `reporter_user_id`, `reported_user_id`, or linked allocation/conversation participant (`42501 REPORT_ACCESS_DENIED`). Existing `public.disputes` moderator permissions are untouched.

### 4.1 A. Admin-Only Report Queue — `public.get_admin_user_reports_queue`
- **Authorization:** Active authenticated `platform_users` with `role = 'admin'`, `account_status = 'active'`, AND `public._current_jwt_aal() = 'aal2'` (`public.is_admin_user()`). Regular `moderator` accounts (even at `aal2`), `aal1` admins, revoked/suspended admins, and ordinary users are denied. Must **never** return reports where the caller is `reporter_user_id`, `reported_user_id`, or a participant in `allocation_id` / `conversation_id`.
- **Filtering:**
  - `p_status_filter TEXT DEFAULT 'active'`: `'active'` (`submitted`, `under_review`), `'submitted'`, `'under_review'`, `'resolved'` (`resolved_action_taken`, `resolved_dismissed`), `'resolved_action_taken'`, `'resolved_dismissed'`, or `'all'`. *(`'appealed'` is explicitly excluded per D4: appeals are out of scope for CLS-02 Part 2.)*
  - `p_category_filter TEXT DEFAULT 'all'`: `'all'` or one of the 6 canonical categories (`no_show`, `harassment`, `suspected_fraud`, `unsafe_location`, `off_platform_solicitation`, `other`).
- **Sorting:**
  - `'priority_desc'` (default): deterministic computed priority via `public._user_report_priority_rank(ur.category) ASC` (`1` high -> `3` standard), followed by `ur.created_at ASC, ur.id ASC` (oldest highest-priority reports triaged first).
  - `'newest'`: `ur.created_at DESC, ur.id DESC`.
  - `'oldest'`: `ur.created_at ASC, ur.id ASC`.
- **Pagination & No Client Priority Control:** Keyset cursor (`p_cursor_priority_rank`, `p_cursor_created_at`, `p_cursor_id`) + `p_limit INT DEFAULT 25` clamped to `1..50` (probe `p_limit + 1` for `has_more`, matching `get_moderator_dispute_queue` in `20261211130000`). No RPC accepts a caller-specified `priority` value or override (D5).
- **Minimal Non-PII Projection:** Each item includes `report_id`, `category`, `priority` (`'high' | 'medium' | 'standard'`, derived from `_user_report_priority_rank(ur.category)`), `priority_rank` (`1 | 2 | 3`), `status`, `description_preview` (first 140 chars), `reporter_public_id` (`LEX-...`), `reported_public_id` (`LEX-...`), `has_allocation_context`, `has_conversation_context`, `has_linked_dispute`, `reviewed_by_admin_self` (boolean — avoids leaking other admins' internal UUIDs unnecessarily, or `reviewed_by_admin_public_id`), `created_at`, `updated_at`, `resolved_at`. **Zero** auth UIDs, phone numbers, emails, GPS points, or raw message content.

### 4.2 B. Admin-Only Report Detail — `public.get_admin_user_report_detail`
- **Authorization:** Active `role = 'admin'` + `account_status = 'active'` + `public._current_jwt_aal() = 'aal2'` (`public.is_admin_user()`) + strict non-self gate (`caller NOT IN (reporter_user_id, reported_user_id)` and not a participant of `v_alloc` / `v_conv`). Regular `moderator` accounts (even at `aal2`) and `aal1` admins are rejected before data lookup (`42501 FORBIDDEN_ADMIN_ONLY` / `MFA_REQUIRED`). Missing report or self-involved report returns identical `42501 REPORT_ACCESS_DENIED` (non-enumeration).
- **Authorized Evidence Payload:**
  - Full `report` record (`id`, `category`, `priority`, `status`, `description`, `evidence_refs` sanitized/truncated, `resolution_notes`, `reviewed_by_admin_public_id`, `review_started_at`, `resolved_at`, `created_at`, `updated_at`).
  - `reporter` and `reported_user` redacted profile cards (`public_id`, `display_name`, `preferred_city`, `account_status`, `reliability_tier`, `completed_exchanges_count`, `cancelled_allocations_count`, `disputed_allocations_count`, `prior_reports_against_reported_count` integer summary without leaking other reporters' details). No phone, email, bio-PII, or auth UID.
  - `allocation` summary (`id`, `status`, `allocated_amount_paise`, `reserved_at`, `completed_at`, `cancelled_at`, `cancellation_reason`, plus `linked_dispute_id` / `linked_dispute_status` if a `disputes` row exists for `allocation_id`).
  - `session` summary (`id`, `status`, `scheduled_meet_at`, venue `place_name` only — exact GPS coordinates & street address redacted, matching `get_moderator_dispute_detail`).
  - `timeline`: bounded objective `match_events` for the linked allocation (max 100 events, `actor_role` generalized to `'reporter' | 'reported_user' | 'system' | 'moderator'`).
  - `conversation_summary`: `{ conversation_id, status, message_count, deleted_message_count, has_messages }` — metadata ONLY. Raw chat messages are **NOT** included by default in `get_admin_user_report_detail` so opening metadata does not pull private messages unnecessarily unless the admin explicitly requests message inspection (Section 4.4).
- **Mandatory Audit Trail:** Must be declared **`VOLATILE`** (NOT `STABLE`) so every authorized detail view writes an append-only row into `public.audit_logs` (`action = 'user_report.detail_viewed'`, `target_table = 'user_reports'`, `target_id = p_report_id`).

### 4.3 C. Admin-Only Report Lifecycle & Resolution — `public.start_user_report_review` & `public.resolve_user_report`
- **Authorization:** Both RPCs require active `role = 'admin'` (`42501 FORBIDDEN_ADMIN_ONLY` for users and regular `moderator`s regardless of AAL2) + `aal2` (`42501 MFA_REQUIRED`) + non-self-dealing (`42501 REPORT_ACCESS_DENIED`).
- **Two-Stage vs Direct State Machine:**
  - `public.start_user_report_review(p_report_id UUID, p_idempotency_key UUID DEFAULT NULL)`: Transitions `'submitted'` -> `'under_review'`, sets `reviewed_by_admin_id = caller`, `review_started_at = now()`, logs `'user_report.review_started'`, and replays idempotently if called again by the same admin when already `'under_review'` for that report (or errors cleanly `409 / 55000` if terminal).
  - `public.resolve_user_report(p_report_id UUID, p_outcome TEXT, p_resolution_notes TEXT, p_idempotency_key UUID DEFAULT NULL)`:
    - Valid target outcomes: `'resolved_action_taken'` or `'resolved_dismissed'`. Any `'appealed'` transition or outcome is rejected (`22023 INVALID_RESOLUTION_OUTCOME`).
    - Valid source states: `'submitted'` or `'under_review'`. Terminal states (`'resolved_action_taken'`, `'resolved_dismissed'`) reject re-resolution with `55000 REPORT_ALREADY_RESOLVED` unless replayed with a matching `(idempotency_key, request_hash)` via `public._idempotency_prepare`. (Rows in legacy `'appealed'` state are rejected / out of scope until the separate future appeals feature is designed.)
    - Required `p_resolution_notes`: control characters stripped, trimmed, `char_length BETWEEN 10 AND 2000` (`22023 INVALID_RESOLUTION_NOTES`).
    - Sets `status = p_outcome`, `reviewed_by_admin_id = v_caller_user_id`, `review_started_at = COALESCE(review_started_at, v_now)`, `resolution_notes = v_notes`, `resolved_at = v_now`.
    - **No Unapproved Side Effects:** Does **NOT** suspend/ban `reported_user_id`, does **NOT** insert into `reputation_events`, and does **NOT** freeze `match_allocations` or `conversations` (reports are safety triage records; account enforcement or dispute resolution remains a separate explicitly authorized workflow).
    - **Audit:** Inserts `'user_report.resolved_action_taken'` or `'user_report.resolved_dismissed'` into `public.audit_logs` with `{ outcome, category, resolution_notes_length, previous_status, notification_enqueued }` (no raw notes PII or notification copy dump into `audit_logs`).
    - **Reporter Notification (Approved D4):**
      - Enqueues a `'pending'` row in `public.notification_events` for **`v_report.reporter_user_id` ONLY** (never notifying `reported_user_id`, moderators, or admins).
      - **Strictly generic text & zero push-preview leakage:**
        - `event_type`: `'user_report_resolved'`
        - `title`: `'Report Update: Resolved'` (push-preview safe; zero report category, description, counterparty name/public ID, or admin notes)
        - `body`: `'Status: Action taken.'` when `p_outcome = 'resolved_action_taken'`; `'Status: No action taken.'` when `p_outcome = 'resolved_dismissed'` (restricted strictly to the allowed generic outcomes `Resolved`, `Action taken`, `No action taken`).
        - `payload_jsonb`: ONLY `{ "report_id": v_report.id, "outcome_label": "Action taken" | "No action taken", "status_label": "Resolved" }` — **zero** `resolution_notes`, **zero** `evidence_refs`, **zero** `reviewed_by_admin_id`/admin public ID, and **zero** reported-user PII or public ID.
      - **Fault Isolation, Deduplication & Safe Retry (D4):**
        - `dedup_key`: `'user_report_resolved:' || v_report.id::text` (`UNIQUE` on `notification_events`).
        - Inserted inside a PL/pgSQL subtransaction `BEGIN ... INSERT INTO public.notification_events (...) ON CONFLICT (dedup_key) DO NOTHING; EXCEPTION WHEN OTHERS THEN v_notification_enqueued := false; END;`. If notification enqueueing fails for any reason, or if out-of-band push delivery later hits `'failed'` / `'skipped_no_token'`, **the report resolution commit MUST NOT roll back** (`notification_enqueued` boolean returned in response for observability).
        - Idempotent RPC retries hit `_idempotency_prepare` AND `ON CONFLICT (dedup_key) DO NOTHING`, ensuring **zero duplicate notifications**. Future async push-delivery workers claim `WHERE delivery_status IN ('pending', 'failed') AND (next_retry_at IS NULL OR next_retry_at <= now())` with bounded exponential backoff (`delivery_attempts` / `next_retry_at`), keyed by immutable `notification_events.id` + `dedup_key`.
    - **Appeals Explicitly Out of Scope (D4):** CLS-02 Part 2 introduces **zero** `'appealed'` workflow, zero appeal submission/reopen RPCs, and zero UI implying appeal rights. Appeals are deferred to a separately planned future feature requiring its own authorization, workflow, and policy design.

### 4.4 D. Admin-Only Narrow Message Inspection — `public.get_admin_user_report_messages`
Because Migration `#32` (`20261221120000`) revoked direct `SELECT` on `public.messages`—and **restoring broad direct `SELECT` privileges on `public.messages` is explicitly prohibited**—AAL2 administrators need a tightly bounded, report-scoped `SECURITY DEFINER` inspection RPC rather than widening `public.messages` grants or RLS:
0. **Authorization:** Active `role = 'admin'` (`42501 FORBIDDEN_ADMIN_ONLY` for users and regular `moderator`s regardless of AAL2) + `aal2` (`42501 MFA_REQUIRED`) + non-self-dealing (`42501 REPORT_ACCESS_DENIED`).
1. **Strict Single-Conversation Derivation:** Resolves `v_conv_id` strictly inside PostgreSQL from `v_report` *(selected solely via `p_report_id`)*:
   - If `v_report.conversation_id IS NOT NULL`, use `v_report.conversation_id` (already validated at report creation in `submit_user_report` to contain both `reporter_user_id` and `reported_user_id` and match `allocation_id` if present).
   - Else if `v_report.allocation_id IS NOT NULL`, look up the single row `SELECT id FROM public.conversations WHERE allocation_id = v_report.allocation_id` (`conversations.allocation_id` is `UNIQUE`). Double-check both `reporter_user_id` and `reported_user_id` exist in `public.conversation_participants` for that `v_conv_id`.
   - Else return empty bounded envelope (`has_conversation = false`).
2. **Scope, Combined Lookback + Post-Report Window (Approved D3 & D6), Deleted-Message Redaction (Approved D2) & Bounded Pagination:**
   - **Zero** arbitrary conversation-ID, user-ID, or free-text search inputs, and **no arbitrary date-range parameters**: `get_admin_user_report_messages` accepts **only** `p_report_id` plus bounded keyset pagination (`p_limit`, `p_before_created_at`, `p_before_id`). Administrators cannot pass start dates, end dates, `after` dates, or custom lookback overrides to bypass the window bounds.
   - **Combined Server-Enforced Window (D3 + D6):** Capturing one consistent transaction UTC instant `v_now TIMESTAMPTZ := pg_catalog.now()`, the server computes:
     - `v_window_start := v_report.created_at - INTERVAL '30 days'` *(preserves D3 30-day pre-report lookback)*
     - `v_window_end := COALESCE(v_report.resolved_at, v_now)` *(D6: current server time for unresolved reports; recorded `resolved_at` for resolved reports)*
     Every message query enforces **`msg.created_at >= v_window_start AND msg.created_at <= v_window_end`** (inclusive both ends) within the single verified `v_conv_id`. Messages outside this combined interval—including messages older than 30 days pre-report, messages sent after `resolved_at` on a resolved report, or anomalous future timestamps `> v_now`—are **never exposed**.
   - **Timezone & Timestamp-Boundary Semantics:**
     - All compared columns (`user_reports.created_at`, `user_reports.resolved_at`, `messages.created_at`) and `pg_catalog.now()` are `TIMESTAMPTZ` evaluated in PostgreSQL UTC epoch instants, completely invariant to client/session `TimeZone` settings (`SET TIME ZONE`) and immune to client clock skew.
     - Both boundaries are **closed/inclusive**: `msg.created_at = v_window_start` and `msg.created_at = v_window_end` are included; `v_window_start - interval '1 microsecond'` and `v_window_end + interval '1 microsecond'` are excluded. `resolved_at` consistency (`resolved_at >= created_at`) is guaranteed by setting `resolved_at := pg_catalog.now()` in `resolve_user_report` plus table constraint verification.
   - **Report Older Than 30 Days & Post-Resolution Exclusion Behavior (Strict Non-Expansion & Disclosure):**
     - When `v_now > v_report.created_at + interval '30 days'` (an older/aged report) and/or when messages exist outside `[v_window_start, v_window_end]` (`EXISTS (... created_at < v_window_start OR created_at > v_window_end)`), the RPC **MUST NOT silently expand** the window beyond `[v_window_start, v_window_end]`.
     - It returns only messages inside `[v_window_start, v_window_end]` and sets explicit disclosure fields in the response: `lookback_days = 30`, `window_start`, `window_end`, `window_end_source` (`'now'` | `'resolved_at'`), `report_age_exceeds_30_days`, `has_messages_outside_lookback`, `has_messages_after_window_end`, and `window_disclosure` explaining the exact active inspection window (`created_at >= report.created_at - 30d AND created_at <= COALESCE(resolved_at, now())`).
   - **Bounded Per-Request Result Limit & Keyset Pagination:** `p_limit` defaults to `50` (or `100`), is strictly clamped to `1..100` (probe `LIMIT p_limit + 1` for `has_more`, returning `next_before_created_at`, `next_before_id`). Any caller-supplied `p_before_created_at` cursor outside `[v_window_start, v_window_end]` cannot surface out-of-window rows because `msg.created_at >= v_window_start AND msg.created_at <= v_window_end` remains unconditionally enforced.
   - **Deleted-Message Redaction Mandatory (D2):**
     - **Active message (`deleted_at IS NULL`):** Returns permitted content (`body_text`) plus metadata (`id`, `sender_public_id` formatted `LEX-XXXXXX`, `sender_role` `'reporter' | 'reported_user'`, `is_deleted: false`, `created_at`).
     - **Deleted message (`deleted_at IS NOT NULL`):** **NEVER** returns message content. `body_text` is forced server-side to **`NULL`**, returning ONLY permitted metadata (`id`, `sender_public_id` formatted `LEX-XXXXXX` with zero raw UUID `sender_user_id`, `sender_role`, `is_deleted: true`, `created_at`).
     - **No Alternate Exposure or Recovery:** No alternate RPC, database view, PostgREST resource, Flutter repository helper, or UI widget may read or expose deleted message content or bypass the 30-day lookback, and **no deleted-message recovery functionality may be introduced**.
     - **Preserved Controls:** Existing message deletion (`delete_my_exchange_message`), `_messages_before_update_guard()`, retention rules, RLS, and Migration `#32` direct-table privilege revocations remain untouched.
3. **Mandatory Audit Logging & Retention:**
   - Declared **`VOLATILE`**; on every authorized call, inserts `'user_report.messages_inspected'` into `public.audit_logs` (`target_table = 'user_reports'`, `target_id = p_report_id`, `metadata_jsonb = { conversation_id, allocation_id, lookback_days: 30, window_start, window_end, window_end_source, report_age_exceeds_30_days, has_messages_outside_lookback, has_messages_after_window_end, returned_count, first_msg_at, last_msg_at }`). **Never** stores message bodies (active or deleted) or unnecessary PII in `audit_logs`.
   - **Retention:** Inspection RPC is a read-only projection on `public.messages`; no copy of message content is written to `audit_logs`, `notification_events`, or Flutter disk cache. Report review metadata and audit logs follow platform retention/anonymization rules (`20261224140000` / `20261224180000`).

### 4.5 E. Flutter Admin/Moderator Triage Interface
- Reuse existing `lib/features/moderation/` architecture (Riverpod `StateNotifierProvider` + abstract `ModerationRepository` + `SupabaseModerationRepository` + `ModerationMfaGateView` + `AppException` mapping + `GoRouter` `/moderation` gate).
- Add a top segmented control (`Disputes` | `User Reports`) inside `ModerationDashboardScreen` when `capState.canViewAllAssigned` (`isAdmin`) is true (normal `moderator` users continue seeing only `Disputes` + `Reassignment` or Disputes Queue cleanly).
- Support queue filtering (Status & Category), keyset "Load more" pagination, Report Detail screen (`/moderation/reports/:reportId`) with metadata/timeline/reporter-vs-reported cards, an explicit opt-in **"Inspect Conversation Messages"** expansion card/action (only calls `get_admin_user_report_messages` on user tap, triggering server audit log deliberately), and a confirmation-gated Resolution bottom sheet mirroring `ModeratorResolveSheet`.

---

## 5. Proposed Database & RPC Design

> **Design Note:** Per task constraints, no executable SQL migration file is created in this phase. Below are exact specifications for Migration `#40`.

### 5.1 Proposed Helper & Schema Changes (Additive Only)
1. **Immutable Computed Priority Helper (Approved D5):**
   `public._user_report_priority_rank(p_category TEXT) RETURNS SMALLINT` (`IMMUTABLE`, `SET search_path = pg_catalog, public`)
   - Normalizes input via `pg_catalog.lower(pg_catalog.btrim(COALESCE(p_category, '')))` and never queries or modifies tables.
   - **No persisted `priority` column** is added to `public.user_reports` (prevents drift or client tampering).
   - **Deterministic Category-to-Priority Mapping:**

     | `user_reports.category` | `_user_report_priority_rank` (`SMALLINT`) | Projected Label (`priority`) | Rationale |
     | :--- | :---: | :--- | :--- |
     | `'unsafe_location'` | `1` | `'high'` | Immediate physical safety risk |
     | `'suspected_fraud'` | `1` | `'high'` | Active financial/counterfeit threat |
     | `'harassment'` | `2` | `'medium'` | Interpersonal abuse / misconduct |
     | `'off_platform_solicitation'` | `2` | `'medium'` | Policy/platform abuse |
     | `'no_show'` | `3` | `'standard'` | Coordination / reliability friction |
     | `'other'` | `3` | `'standard'` | General uncategorized concern |
     | *Unknown / malformed / `NULL` fallback* | `3` | `'standard'` | Safe deterministic non-null default |
2. **Additive Columns & Chronological Constraint on `public.user_reports`:**
   - `ALTER TABLE public.user_reports ADD COLUMN IF NOT EXISTS review_started_at TIMESTAMPTZ NULL;`
   - `ALTER TABLE public.user_reports ADD COLUMN IF NOT EXISTS resolved_at TIMESTAMPTZ NULL;`
   - Constraint `chk_user_reports_resolved_at_consistency`: `(status IN ('resolved_action_taken', 'resolved_dismissed') AND resolved_at IS NOT NULL AND resolved_at >= created_at) OR (status NOT IN ('resolved_action_taken', 'resolved_dismissed') AND resolved_at IS NULL)` (backfill any legacy terminal row cleanly in migration `DO` block before adding `CHECK`). Enforces UTC `TIMESTAMPTZ` invariant that `window_end := COALESCE(resolved_at, now())` is always well-ordered (`resolved_at >= created_at >= created_at - 30d`).
3. **Recommended Indexes & Minimum Outbox Additions:**
   - `idx_user_reports_queue_created_desc`: `(status, created_at DESC, id DESC)` on `public.user_reports`
   - `idx_user_reports_priority_queue`: `(public._user_report_priority_rank(category), created_at ASC, id ASC) WHERE status IN ('submitted', 'under_review')` *(excludes `'appealed'` per D4)*
   - `idx_user_reports_reviewed_by_admin`: `(reviewed_by_admin_id, updated_at DESC) WHERE reviewed_by_admin_id IS NOT NULL`
   - **Reused `public.messages` Index:** Existing `idx_messages_conv_created_asc` (`(conversation_id, created_at ASC, id ASC)`, created in `20261211130000` / `20261220150000`) directly supports both bounded backward keyset scans within `[v_window_start, v_window_end]` and the `EXISTS (... created_at < v_window_start)` pre-window check without modifying `public.messages` table DDL or triggers.
   - **Minimum `public.notification_events` Additions (Safe Retry & Non-Blocking Outbox):**
     - `ALTER TABLE public.notification_events ADD COLUMN IF NOT EXISTS delivery_attempts INT NOT NULL DEFAULT 0 CHECK (delivery_attempts >= 0);`
     - `ALTER TABLE public.notification_events ADD COLUMN IF NOT EXISTS last_attempt_at TIMESTAMPTZ NULL;`
     - `ALTER TABLE public.notification_events ADD COLUMN IF NOT EXISTS next_retry_at TIMESTAMPTZ NULL;`
     - Partial outbox index `idx_notification_events_outbox_pending ON public.notification_events (delivery_status, next_retry_at, created_at ASC) WHERE delivery_status IN ('pending', 'failed')` so future/async push workers claim retryable rows idempotently without duplicate inserts or lock contention. (`authenticated` retains ONLY `SELECT` own + `UPDATE (read_at)` per `20261206102611`.)

### 5.2 Proposed SQL RPC Signatures, Authorization Contracts & I/O Contracts

> **Mandatory Authorization Contract (Shared by All 5 CLS-02 Part 2 RPCs):**  
> 1. `v_auth_uid IS NOT NULL` (`42501 UNAUTHORIZED`)  
> 2. `SELECT id, account_status, role FROM public.platform_users WHERE auth_user_id = v_auth_uid` -> `FOUND` (`P0002 NOT_PROVISIONED`), `account_status = 'active'` (`42501 ACCOUNT_SUSPENDED`), `role = 'admin'` (`42501 FORBIDDEN_ADMIN_ONLY` — denies both ordinary `'user'` and regular `'moderator'` regardless of AAL2)  
> 3. `public._current_jwt_aal() = 'aal2' AND public.is_admin_user()` (`42501 MFA_REQUIRED`)  
> 4. Report-scoped non-self-dealing check (excludes caller as reporter, reported user, or allocation/conversation participant; `42501 REPORT_ACCESS_DENIED` on target RPCs)

#### RPC 1: `public.get_admin_user_reports_queue`
- **Signature:**
  ```text
  public.get_admin_user_reports_queue(
      p_status_filter TEXT DEFAULT 'active',
      p_category_filter TEXT DEFAULT 'all',
      p_sort_order TEXT DEFAULT 'priority_desc',
      p_limit INT DEFAULT 25,
      p_cursor_priority_rank SMALLINT DEFAULT NULL,
      p_cursor_created_at TIMESTAMPTZ DEFAULT NULL,
      p_cursor_id UUID DEFAULT NULL
  ) RETURNS JSONB
  LANGUAGE plpgsql STABLE SECURITY DEFINER
  SET search_path = pg_catalog, public, extensions
  ```
- **Authorization Contract:** Active `role = 'admin'` + `aal2` (`public.is_admin_user()`) + anti-self-dealing filter. Denies `user`, `moderator` (even at `aal2`), `aal1` admin, and revoked/suspended admin.
- **Inputs & Validation:** Clamp `p_limit` between `1` and `50` (`INVALID_LIMIT` or clamp). Reject unknown `p_status_filter` / `p_category_filter` / `p_sort_order` with `22023`. Require all-or-none cursor fields if `p_cursor_id IS NOT NULL`. Accepts **no** client priority-override or priority-assignment parameters; priority ranking and labels are always computed server-side via `public._user_report_priority_rank(ur.category)`.
- **Ordering Consistency (D5):** `'priority_desc'` (default) always orders strictly by `public._user_report_priority_rank(ur.category) ASC, ur.created_at ASC, ur.id ASC` (and keyset seeks against `(public._user_report_priority_rank(ur.category), ur.created_at, ur.id) > (p_cursor_priority_rank, p_cursor_created_at, p_cursor_id)`), aligned directly with `idx_user_reports_priority_queue`.
- **Anti-Self-Dealing Filter (Defense-in-Depth):** `WHERE ur.reporter_user_id <> v_caller_user_id AND ur.reported_user_id <> v_caller_user_id` AND not a participant in `ma` (`cash_provider_user_id`, `upi_provider_user_id`) or `cp` (`conversation_participants`).
- **Output Contract (`JSONB`):**
  - `items`: array of `{ id, category, priority ('high'|'medium'|'standard'), priority_rank (1|2|3), status, description_preview, reporter_public_id, reported_public_id, allocation_id, conversation_id, has_linked_dispute, reviewed_by_me, review_started_at, resolved_at, created_at, updated_at }`
  - `has_more`: boolean
  - `next_cursor`: `{ priority_rank, created_at, id }` or `null`
  - `limit`: int

#### RPC 2: `public.get_admin_user_report_detail`
- **Signature:**
  ```text
  public.get_admin_user_report_detail(
      p_report_id UUID
  ) RETURNS JSONB
  LANGUAGE plpgsql VOLATILE SECURITY DEFINER
  SET search_path = pg_catalog, public, extensions
  ```
- **Authorization Contract:** Active `role = 'admin'` + `aal2` (`public.is_admin_user()`) + strict non-self gate (`42501 REPORT_ACCESS_DENIED`). Denies `user`, `moderator` (even at `aal2`), `aal1` admin, and revoked/suspended admin.
- **Why `VOLATILE`:** Writes an append-only `'user_report.detail_viewed'` row to `public.audit_logs` inside the same transaction.
- **Output Contract (`JSONB`):**
  - `report`: `{ id, category, priority, status, description, evidence_refs, resolution_notes, reviewed_by_admin_public_id, review_started_at, resolved_at, created_at, updated_at }`
  - `reporter`: `{ public_id, display_name, preferred_city, account_status, reliability_tier, completed_exchanges_count, cancelled_allocations_count, disputed_allocations_count }`
  - `reported_user`: same shape + `prior_reports_count` (aggregate count only, excluding self-filed/unrelated details)
  - `allocation`: `NULL` or `{ id, match_request_id, status, allocated_amount_paise, reserved_at, completed_at, cancelled_at, cancellation_reason, linked_dispute_id, linked_dispute_status }`
  - `session`: `NULL` or `{ id, status, scheduled_meet_at, agreed_location_proposal_id, proposals: [...] }` (venue `place_name` only; exact GPS coordinates and street addresses redacted)
  - `timeline`: array of max 100 `match_events` `{ id, event_type, actor_role, payload, created_at }` (`timeline_truncated` boolean)
  - `conversation_summary`: `NULL` or `{ id, status, total_messages_count, deleted_messages_count }`

#### RPC 3: `public.get_admin_user_report_messages`
- **Signature:**
  ```text
  public.get_admin_user_report_messages(
      p_report_id UUID,
      p_limit INT DEFAULT 100,
      p_before_created_at TIMESTAMPTZ DEFAULT NULL,
      p_before_id UUID DEFAULT NULL
  ) RETURNS JSONB
  LANGUAGE plpgsql VOLATILE SECURITY DEFINER
  SET search_path = pg_catalog, public, extensions
  ```
- **Authorization Contract:** Active `role = 'admin'` + `aal2` (`public.is_admin_user()`) + strict non-self gate (`42501 REPORT_ACCESS_DENIED`). Denies `user`, `moderator` (even at `aal2`), `aal1` admin, and revoked/suspended admin.
- **Why `VOLATILE`:** Audits every message-inspection read via `audit_logs` (`action = 'user_report.messages_inspected'`) using metadata only (`lookback_days`, `window_start`, `window_end`, `returned_count`, etc.; zero message bodies or PII).
- **Scope Rule, Combined Window (D3 + D6), Timezone Invariants & Deleted-Message Redaction (D2):**
  - Accepts `p_report_id` and bounded pagination (`p_limit`, `p_before_created_at`, `p_before_id`) ONLY — **zero** arbitrary date-range (`start_date`, `end_date`, `after_created_at`, `lookback_days`), `conversation_id`, `user_id`, or free-text search parameters.
  - Resolves `v_conv` strictly from `v_report.conversation_id` OR unique `conversations.allocation_id = v_report.allocation_id`, verifies both reporter and reported exist in `conversation_participants`, and excludes self-involvement.
  - Captures single frozen server UTC instant `v_now TIMESTAMPTZ := pg_catalog.now()`, computes `v_window_start := v_report.created_at - INTERVAL '30 days'` and `v_window_end := COALESCE(v_report.resolved_at, v_now)` (D6), filters strictly **`msg.created_at >= v_window_start AND msg.created_at <= v_window_end`** (inclusive UTC `TIMESTAMPTZ` boundaries independent of session `TimeZone`), clamps `p_limit` `1..100` (`LIMIT p_limit + 1`), and enforces `body_text = CASE WHEN pm.deleted_at IS NULL THEN pm.body_text ELSE NULL END` with `is_deleted = (pm.deleted_at IS NOT NULL)`.
  - Never exposes messages older than `v_window_start`, messages after `resolved_at` (for resolved reports), or future-dated rows `> v_now` (for unresolved reports). Sets `window_end_source` (`'resolved_at'` vs `'now'`), `report_age_exceeds_30_days`, `has_messages_outside_lookback`, `has_messages_after_window_end`, and `window_disclosure`.
  - Direct `SELECT` on `public.messages`, alternate views, and deleted-message recovery remain strictly prohibited.
- **Output Contract (`JSONB`):**
  - Top-level object:
    ```text
    {
      "report_id": UUID,
      "conversation_id": UUID | null,
      "conversation_status": "active" | "read_only" | null,
      "has_conversation": BOOLEAN,
      "lookback_days": 30,
      "window_start": TIMESTAMPTZ,
      "window_end": TIMESTAMPTZ,
      "window_end_source": "now" | "resolved_at",
      "report_age_exceeds_30_days": BOOLEAN,
      "has_messages_outside_lookback": BOOLEAN,
      "has_messages_after_window_end": BOOLEAN,
      "window_disclosure": TEXT | null,
      "limit": INT,
      "has_more": BOOLEAN,
      "next_before_created_at": TIMESTAMPTZ | null,
      "next_before_id": UUID | null,
      "messages": [ ... ]
    }
    ```
  - Per-element schema in `messages`:
    - **Active message (`deleted_at IS NULL`):**
      `{ "id": UUID, "sender_public_id": "LEX-...", "sender_role": "reporter" | "reported_user", "body_text": TEXT, "is_deleted": false, "created_at": TIMESTAMPTZ }`
    - **Deleted message (`deleted_at IS NOT NULL`):**
      `{ "id": UUID, "sender_public_id": "LEX-...", "sender_role": "reporter" | "reported_user", "body_text": null, "is_deleted": true, "created_at": TIMESTAMPTZ }`
    - **Prohibited fields (never emitted):** `sender_user_id` (raw internal UUID), deleted `body_text`, `deleted_at` recovery tokens, or `client_idempotency_key`.

#### RPC 4: `public.start_user_report_review` & `public.resolve_user_report`
- **Signatures:**
  ```text
  public.start_user_report_review(
      p_report_id UUID,
      p_idempotency_key UUID DEFAULT NULL::uuid
  ) RETURNS JSONB
  LANGUAGE plpgsql VOLATILE SECURITY DEFINER
  SET search_path = pg_catalog, public, extensions

  public.resolve_user_report(
      p_report_id UUID,
      p_outcome TEXT,
      p_resolution_notes TEXT,
      p_idempotency_key UUID DEFAULT NULL::uuid
  ) RETURNS JSONB
  LANGUAGE plpgsql VOLATILE SECURITY DEFINER
  SET search_path = pg_catalog, public, extensions
  ```
- **Authorization Contract:** Active `role = 'admin'` + `aal2` (`public.is_admin_user()`) + strict non-self gate (`42501 REPORT_ACCESS_DENIED`). Denies `user`, `moderator` (even at `aal2`), `aal1` admin, and revoked/suspended admin.
- **Locking & Idempotency Strategy:**
  1. Authenticate & authorize caller BEFORE touching row locks or idempotency (`auth.uid()` -> `platform_users` -> `account_status = 'active'` -> `role = 'admin'` -> `_current_jwt_aal() = 'aal2' AND is_admin_user()`).
  2. Validate inputs (`p_report_id IS NOT NULL`, `v_outcome IN ('resolved_action_taken', 'resolved_dismissed')`, trimmed/sanitized `v_notes` length `10..2000`).
  3. If `p_idempotency_key IS NOT NULL`, compute `v_request_hash := public._idempotency_request_hash(jsonb_build_array('resolve_user_report', p_report_id, v_outcome, v_notes))` and call `public._idempotency_prepare(...)` (replays stored payload if identical; raises `IDEMPOTENCY_CONFLICT` on parameter mismatch).
  4. Lock deterministically:
     - `SELECT * FROM public.user_reports WHERE id = p_report_id FOR UPDATE` (if not found -> `42501 REPORT_ACCESS_DENIED`).
     - If `v_report.allocation_id IS NOT NULL`, `SELECT * FROM public.match_allocations WHERE id = v_report.allocation_id FOR SHARE`.
     - If `v_report.conversation_id IS NOT NULL`, check `conversation_participants` (`FOR SHARE`).
  5. Self-dealing gate (`v_caller_user_id IN (v_report.reporter_user_id, v_report.reported_user_id)` or allocation/conversation participant -> `42501 REPORT_ACCESS_DENIED`).
  6. State-transition gate:
     - For `start_user_report_review`: requires `status = 'submitted'` (if already `'under_review'` AND `reviewed_by_admin_id = v_caller_user_id`, return idempotent snapshot; if assigned to another admin or terminal, raise `55000 REPORT_ALREADY_IN_REVIEW` / `REPORT_ALREADY_RESOLVED`).
     - For `resolve_user_report`: requires `status IN ('submitted', 'under_review')` (else raise `55000 REPORT_ALREADY_RESOLVED` for terminal states or `INVALID_REPORT_STATUS` for out-of-scope `'appealed'`). Never transitions into `'appealed'`.
  7. Update `user_reports` with `WHERE id = p_report_id AND status = v_report.status`, insert into `public.audit_logs`, call `public._idempotency_store(...)`.
  8. **Fault-isolated generic reporter notification (D4):** Execute subtransaction `BEGIN ... INSERT INTO public.notification_events (recipient_user_id, event_type, title, body, payload_jsonb, dedup_key) VALUES (v_report.reporter_user_id, 'user_report_resolved', 'Report Update: Resolved', CASE WHEN v_outcome = 'resolved_action_taken' THEN 'Status: Action taken.' ELSE 'Status: No action taken.' END, jsonb_build_object('report_id', v_report.id, 'outcome_label', CASE WHEN v_outcome = 'resolved_action_taken' THEN 'Action taken' ELSE 'No action taken' END, 'status_label', 'Resolved'), 'user_report_resolved:' || v_report.id::text) ON CONFLICT (dedup_key) DO NOTHING; EXCEPTION WHEN OTHERS THEN v_notification_enqueued := false; END;` so enqueue/delivery failure **never** rolls back resolution and retries never duplicate.
  9. Return response JSONB (`report_id`, `status`, `review_started_at`, `resolved_at`, `reviewed_by_admin_public_id`, `resolution_notes`, `notification_enqueued`).

### 5.3 Grants, RLS, Error Codes & Audit Structure

#### Grants, RLS & Explicit Prohibitions
- `public.user_reports`: Keep direct `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER`, and `MAINTAIN` **revoked** from `PUBLIC, anon, authenticated`. Only `SELECT` (gated by `user_reports_select_reporter_or_mod` -> reporter OR `is_admin_user()` non-self) remains if backward compatibility requires it, while clients use exclusively RPCs (`get_my_submitted_reports` + admin-only triage RPCs).
- `public.messages`: **Broad direct `SELECT` privileges (and any RLS `SELECT` policy) for `PUBLIC`, `anon`, or `authenticated` MUST NOT be restored.** All privileges (`SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, MAINTAIN`) remain revoked from `PUBLIC, anon, authenticated`, and existing deletion (`_messages_before_update_guard`), retention, and soft-delete immutability remain preserved with **zero deleted-message recovery RPCs or views**.
- `public.disputes` and dispute RPCs (`get_moderator_dispute_queue`, `get_moderator_dispute_detail`, `claim_exchange_dispute`, `resolve_exchange_dispute`): Unmodified; existing moderator dispute permissions remain preserved.
- All 5 new CLS-02 Part 2 RPCs: `REVOKE ALL ON FUNCTION ... FROM PUBLIC, anon; GRANT EXECUTE ON FUNCTION ... TO authenticated;` (inside each function body, `role = 'admin' AND account_status = 'active' AND aal2` rejects all non-admin callers including AAL2 moderators).

#### Error Code & HTTP Status Contract (PostgREST Mapping)
| Condition | SQL `ERRCODE` | Canonical Exception Prefix | Expected HTTP Status |
| :--- | :--- | :--- | :--- |
| Unauthenticated (`auth.uid() IS NULL`) / expired JWT | `42501` / `PGRST301` | `UNAUTHORIZED` | `401` / `403` |
| Missing `platform_users` profile | `P0002` | `NOT_PROVISIONED` | `404` / `400` |
| Suspended / banned / pending-deletion caller | `42501` | `ACCOUNT_SUSPENDED` | `403` |
| Role `!= 'admin'` (regular user or regular `moderator`) | `42501` | `FORBIDDEN_ADMIN_ONLY` | `403` |
| Caller JWT not `aal2` (`_current_jwt_aal() <> 'aal2'`) | `42501` | `MFA_REQUIRED` | `403` |
| Missing report ID OR self-involved report OR unrelated ID | `42501` | `REPORT_ACCESS_DENIED` | `403` |
| Invalid filter, outcome, limit, cursor, or notes length | `22023` | `INVALID_RESOLUTION_OUTCOME` / `INVALID_RESOLUTION_NOTES` / `INVALID_REPORT_FILTER` | `400` |
| Terminal report resolved concurrently / already resolved | `55000` | `REPORT_ALREADY_RESOLVED` | `409` / `400` |
| Reused `p_idempotency_key` with different parameters | `23505` / `55000` (`_idempotency_prepare`) | `IDEMPOTENCY_CONFLICT` | `409` |

#### Audit Event Structure (`public.audit_logs`)
- `actor_user_id`: `v_caller_user_id`
- `actor_role`: `'admin'` (verified from `platform_users.role`)
- `action`: `'user_report.detail_viewed'` | `'user_report.messages_inspected'` | `'user_report.review_started'` | `'user_report.resolved_action_taken'` | `'user_report.resolved_dismissed'`
- `target_table`: `'user_reports'` *(already whitelisted in `audit_logs_select_mod_or_admin`, `20261211120000:137`)*
- `target_id`: `v_report.id`
- `metadata_jsonb`: Safe non-PII structured metadata only (e.g., `{ report_category, previous_status, new_status, allocation_id, conversation_id, returned_count }`). Never store `body_text`, `resolution_notes`, phone numbers, emails, or GPS coordinates in `audit_logs`.

#### Rollback & Compatibility Considerations
- Forward-only Migration `#40` adds only nullable columns (`review_started_at`, `resolved_at`), additive indexes, and new functions. It does **not** alter existing `submit_counterparty_report`, `get_my_submitted_reports`, `disputes` RPCs, or `messages` grants.
- Rollback pre-Cloud-promotion (or emergency revert via a forward `#41` migration): `REVOKE` & `DROP FUNCTION` for the 5 new RPCs and `_user_report_priority_rank`, `DROP INDEX` for the new indexes, and `ALTER TABLE public.user_reports DROP COLUMN IF EXISTS review_started_at, resolved_at` (with constraint drop first). No existing data or tables are destructively rewritten.

---

## 6. Security & Threat Analysis

| # | Threat Scenario | Attack / Failure Vector | Proposed Control | Required Verification Test |
| :-: | :--- | :--- | :--- | :--- |
| 1 | Ordinary user or regular moderator calling admin report RPCs | Authenticated `role = 'user'` or `role = 'moderator'` (even at `aal2`) invokes queue/detail/messages/start-review/resolve via PostgREST `/rpc/*`. | Explicit `v_caller_role <> 'admin'` + `public.is_admin_user()` check inside all 5 `SECURITY DEFINER` RPCs -> `42501 FORBIDDEN_ADMIN_ONLY`. Existing `disputes` RPCs for moderators remain untouched. | SQL & GoTrue HTTP tests verifying ordinary `user` denied AND `moderator + AAL2` denied across all 5 RPCs, while `moderator + AAL2` retains `disputes` access. |
| 2 | AAL1 admin inspecting or modifying reports | Admin authenticates via password/OTP (`aal1` JWT) without TOTP step-up. | `public._current_jwt_aal() IS DISTINCT FROM 'aal2' OR NOT public.is_admin_user()` -> `42501 MFA_REQUIRED`. | SQL & Live GoTrue test calling all 5 RPCs with real `admin + AAL1` JWT before TOTP verify, asserting denial; then `admin + AAL2` succeeds. |
| 3 | Revoked/suspended admin using an existing AAL2 JWT | Admin is downgraded (`revoke_moderator_role` / role `'moderator'` or `'user'`) or suspended (`account_status != 'active'`), then replays cached unexpired `aal2` JWT. | Every RPC queries `public.platform_users` live on `auth.uid()` and checks `account_status = 'active' AND role = 'admin'` inside the transaction; JWT claims alone are never trusted. | Live GoTrue test matching CLS-01 pattern: mint `admin + AAL2` token, revoke/downgrade admin, replay existing JWT against all 5 RPCs -> assert `403 / 42501`. |
| 4 | Admin accessing unrelated private messages or bypassing the `[report.created_at - 30d, COALESCE(resolved_at, now())]` window | Admin attempts to search users' DMs, inspect an unrelated conversation, supply custom/expanded date ranges or out-of-window cursors, inspect post-resolution/future messages, or view pre-window messages on an aged (>30-day) report. | `get_admin_user_report_messages(p_report_id, p_limit, p_before_created_at, p_before_id)` takes **no** `conversation_id`, `user_id`, or custom date-range/lookback parameters; DB resolves the **one** conversation tied to `v_report`, validates both parties are participants, enforces UTC `TIMESTAMPTZ` bounds `msg.created_at >= v_report.created_at - interval '30 days' AND msg.created_at <= COALESCE(v_report.resolved_at, pg_catalog.now())` unconditionally (never expanding on aged reports), redacts deleted bodies, and logs metadata to `audit_logs`. | SQL/GoTrue tests verifying: (a) inside 30-day pre-report & post-report windows; (b) >30 days old excluded; (c) unresolved vs resolved upper-bound behavior (`<= now()` vs `<= resolved_at`, excluding post-resolution & future timestamps); (d) exact boundary +/-1us & session timezone invariance; (e) unrelated conversations & date-range/cursor bypass denied; bounded `p_limit`; direct `SELECT public.messages` denied. |
| 5 | Admin inspecting or resolving their own report | Admin is `reporter_user_id`, `reported_user_id`, or participant in the linked allocation/conversation. | Queue query filters caller out; Detail, Messages, Start Review, and Resolve return identical `42501 REPORT_ACCESS_DENIED` (non-enumeration). | SQL tests where Admin A files a report or is reported or is counterparty, confirming Admin A cannot see it in queue, inspect detail/messages, or resolve it, while Admin B can. |
| 6 | Concurrent resolution / double submission / duplicate notifications | Admin double-clicks Resolve, or Admin A and Admin B concurrently resolve the same report, or retries replay notification delivery. | `SELECT ... FOR UPDATE` on `user_reports`, status check `IN ('submitted', 'under_review')`, atomic `WHERE status = v_report.status`, `p_idempotency_key` SHA-256 hashing (`_idempotency_prepare` / `_idempotency_store`), plus `dedup_key` uniqueness (`ON CONFLICT DO NOTHING`) inside an isolated subtransaction so notification failure never rolls back resolution. | SQL/HTTP concurrency test: replay same `(key, params)` -> identical response & single notification row (`COUNT(*) = 1`); reuse `key` with different outcome -> `IDEMPOTENCY_CONFLICT`; two concurrent admins -> one succeeds, one fails; injected notification error -> resolution still commits. |
| 7 | Unauthorized direct table access | Client uses PostgREST `/rest/v1/user_reports?select=*` or `PATCH /rest/v1/user_reports` or `/rest/v1/messages`. | Keep `INSERT/UPDATE/DELETE/MAINTAIN` revoked on `user_reports`, keep all privileges revoked on `messages`, keep `user_reports_select_reporter_or_mod` requiring reporter match or AAL2 non-self admin. | SQL & HTTP direct-table tests: user/moderator `UPDATE user_reports` denied (`42501`), user `SELECT` returns only own submitted reports, `SELECT messages` denied for all authenticated roles including AAL2 admin. |
| 8 | Service-role credential exposure | Exposing `service_role` key in Flutter, workflows, or client RPCs to bypass RLS. | All triage RPCs run as `authenticated` via Supabase JWT + `SECURITY DEFINER`; **zero** Edge Functions or Flutter calls use `service_role`. | Static inspection & `flutter test` verification confirming no `service_role` secret exists anywhere in `lib/`. |
| 9 | Audit-log tampering or silent bypass | Admin attempts `UPDATE`/`DELETE`/`TRUNCATE public.audit_logs` to erase evidence of message inspection or bad resolution. | Existing `trg_audit_logs_immutable_row`, `trg_audit_logs_immutable_truncate`, and `REVOKE INSERT/UPDATE/DELETE/MAINTAIN` (`20261211120000`) protect `audit_logs`. `VOLATILE` RPCs write audit rows atomically within the same transaction as the action/read. | SQL verification confirming `UPDATE/DELETE/TRUNCATE` on `audit_logs` fails for `authenticated` & AAL2 admins, and `audit_logs` row count increments on detail, message inspection, and resolution. |
| 10 | Sensitive PII or deleted message bodies leaking in logs, responses, notifications, or alternate paths | Exposing phone numbers, staff emails, exact GPS coordinates, raw internal `auth_user_id`, deleted `body_text`, or raw chat text in `audit_logs`, Flutter logs, or push-notification previews, or introducing an unredacted view/recovery path. | Projections expose only `LEX-XXXXXX` `public_id`, safe `display_name`/`preferred_city`, venue `place_name` (never `exact_point`), and force `body_text = NULL` when `deleted_at IS NOT NULL`. Zero alternate views/RPCs or deleted-message recovery exist. `audit_logs` & `AppLogger` store only safe metadata. Reporter notifications (`title`/`body`/`payload_jsonb`) carry ONLY `'Resolved'`, `'Action taken'`, or `'No action taken'` — zero internal notes, evidence, or PII in push previews. | SQL/GoTrue/Flutter tests verifying active vs deleted projection (`body_text = NULL, is_deleted = true`), absence of `phone`/`email`/`auth_user_id`/`exact_point`/`sender_user_id`/`body_text` in `audit_logs` & logs, push/notification payload free of notes/evidence/details, and no recovery/direct path. |
| 11 | Out-of-scope appeal transitions or UI implying appeal rights | Caller supplies `'appealed'` status/filter or UI suggests reporters can appeal a resolved report. | Queue filter and `resolve_user_report` explicitly reject `'appealed'`; Flutter exposes **zero** appeal buttons, routes, filters, or explanatory appeal rights copy (D4). | SQL & Flutter tests asserting `'appealed'` outcome/filter rejected (`22023`) and zero appeal UI controls/strings exist in moderation or trust triage views. |
| 12 | Client priority manipulation / priority spoofing | Reporter or malicious client attempts to inject priority via `submit_counterparty_report` / `resolve_user_report` / `get_admin_user_reports_queue` args or direct `UPDATE` on `public.user_reports`. | **No** `priority` column exists on `public.user_reports`, direct writes are revoked, and priority is always computed deterministically server-side via immutable `public._user_report_priority_rank(category)` with zero client priority arguments (D5). | SQL/PostgREST tests verifying direct `UPDATE public.user_reports` fails (`42501`), `pg_proc` signatures accept zero priority params, and all categories + unknown/`NULL` fall back deterministically. |

---

## 7. Flutter Implementation Plan

Follow existing Clean/Feature structure in `lib/features/moderation/` and `lib/app/router/`:

1. **Domain Models (`lib/features/moderation/domain/`):**
   - `admin_user_report_queue.dart`: `AdminUserReportFilter` (`active`, `submitted`, `underReview`, `resolved`, `all` — **`appealed` excluded per D4**), `AdminUserReportCategoryFilter`, `AdminUserReportQueueItem`, `AdminUserReportQueueCursor`, `AdminUserReportQueuePage` (reuses `ReportCategory` and safe status parser, without exposing appeal actions or transitions).
   - `admin_user_report_detail.dart`: `AdminUserReportDetail`, `AdminUserReportParticipantSummary`, `AdminUserReportConversationSummary`, `AdminUserReportMessagePage` (including `lookbackDays`, `windowStart`, `windowEnd`, `windowEndSource`, `reportAgeExceeds30Days`, `hasMessagesOutsideLookback`, `hasMessagesAfterWindowEnd`, `windowDisclosure`), `AdminUserReportMessageItem` (explicitly normalizing `bodyText` to `null` whenever `isDeleted == true` so deleted content can never render or enter memory/logs even on defensive fallback; stores parsed UTC timestamps and formats safely for display without sending client bounds back to SQL).
   - `admin_user_report_action.dart`: `UserReportResolutionOutcome` (`resolvedActionTaken`, `resolvedDismissed`), `UserReportResolutionValidator` (10–2000 chars, control-char normalization matching SQL).
2. **Repository (`lib/features/moderation/data/moderation_repository.dart`):**
   - Extend `ModerationRepository` interface + `SupabaseModerationRepository` with:
     - `fetchAdminUserReportsQueue(...)`
     - `fetchAdminUserReportDetail(String reportId)`
     - `fetchAdminUserReportMessages(String reportId, {int limit = 100, DateTime? beforeCreatedAt, String? beforeId})` *(no arbitrary start/end date-range or conversation-ID parameters)*
     - `startUserReportReview(String reportId, {String? idempotencyKey})`
     - `resolveUserReport(String reportId, {required UserReportResolutionOutcome outcome, required String resolutionNotes, String? idempotencyKey})`
   - Never query `public.messages` or any deleted-message view/RPC directly; never implement or call any deleted-message recovery method.
   - Extend `_mapPostgrestError` cleanly for `FORBIDDEN_ADMIN_ONLY`, `REPORT_ACCESS_DENIED`, `REPORT_ALREADY_RESOLVED`, `REPORT_ALREADY_IN_REVIEW`, `INVALID_RESOLUTION_OUTCOME`, `INVALID_RESOLUTION_NOTES`. Never log `description`, `resolutionNotes`, or `bodyText` in `AppLogger`.
3. **Providers (`lib/features/moderation/presentation/moderation_provider.dart`):**
   - Add `adminReportsQueueProvider` (`AdminReportsQueueNotifier` + `AdminReportsQueueState`) and `adminReportDetailProvider` (`AdminReportDetailNotifier` + `AdminReportDetailState` managing separate `messages` lazy-load state, error/session-expired/access-denied flags, and in-flight mutation guards + UUID v4 `idempotencyKey` per resolution intent).
4. **Screens, Widgets & Routing (`lib/features/moderation/presentation/` & `lib/app/router/`):**
   - Update `ModerationDashboardScreen`: add segmented view toggle (`Disputes` vs `User Reports`) visible when `capState.canViewAllAssigned` (active admin), plus clear read-only permission messaging if a non-admin attempts `/moderation/reports/:reportId`.
   - Create `AdminReportsQueueBody` + `AdminReportCard` (queue filters, priority badge, empty/loading/error/access-denied/load-more footer).
   - Create `AdminReportDetailScreen` (`/moderation/reports/:reportId` in `RouteNames` & `AppRouter`): reporter vs reported summaries (`LEX-...` IDs, reliability stats), description, context allocation/session venue name, timeline, lazy **"Inspect Conversation Messages"** button/section with audit notice banner (`"Message inspection is audit-logged"`), an explicit **inspection-window disclosure banner** showing the enforced `[windowStart .. windowEnd]` range (`reportAgeExceeds30Days`, `hasMessagesOutsideLookback`, `hasMessagesAfterWindowEnd`, `windowEndSource`, `windowDisclosure`), bounded **"Load older within inspection window"** pagination control, **"Start Review"** action (`submitted` -> `under_review`), and **"Resolve Report"** button opening `AdminResolveReportSheet` (confirmation dialog mirroring `ModeratorResolveSheet`, displaying generic resolution outcome labels `Action taken` / `No action taken`). For every message where `item.isDeleted` is true, render an unambiguous deleted-message placeholder (e.g., `"Message deleted by sender"` with timestamp, `senderPublicId`, and role badge) rather than message body content, with **zero** reveal/recover buttons and **zero** custom date-range inputs. **Zero appeal controls, appeal buttons, or wording implying a formal appeal right may be rendered anywhere in CLS-02 Part 2 UI (D4).**
   - Update `ModerationRouterListenable` / `app_router.dart`: allow `/moderation/reports/:reportId` under `isModerationRoute`, enforcing `canAccessModeration` + `requiresMfaStepUp` redirect to `/moderation` (MFA gate), and inside `AdminReportDetailScreen` block non-admins (`!capState.canViewAllAssigned`) cleanly without privilege leak.

---

## 8. Test Plan

### 8.1 SQL Unit & Integration Tests (`supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql`)
Execute against disposable isolated PostgreSQL 17.12 after replaying all 40 migrations:
- **Required Access-Control Matrix (Tested Across All 5 RPCs: queue, detail, messages, start_review, resolve):**
  - **Admin + AAL2 (active, non-self):** Authorized (happy path passes across all 5 RPCs).
  - **Admin + AAL1:** Denied (`42501 MFA_REQUIRED`).
  - **Moderator + AAL2:** Denied (`42501 FORBIDDEN_ADMIN_ONLY`) across all 5 report triage RPCs; simultaneously verify existing `disputes` RPCs still work for `Moderator + AAL2`.
  - **Ordinary User (AAL1/AAL2):** Denied (`42501 FORBIDDEN_ADMIN_ONLY`), along with unauthenticated (`42501 UNAUTHORIZED`), unprovisioned (`P0002 NOT_PROVISIONED`), and suspended admin (`42501 ACCOUNT_SUSPENDED`).
  - **Revoked / Downgraded Admin Using Existing AAL2 JWT:** Denied (`42501 FORBIDDEN_ADMIN_ONLY` or `ACCOUNT_SUSPENDED`) immediately after role change/revocation.
- **Direct Table Access & RLS:** Confirm `authenticated` (including `Admin + AAL2` and `Moderator + AAL2`) receives `42501 permission denied` on `SELECT public.messages` and on `INSERT/UPDATE/DELETE/TRUNCATE public.user_reports`; confirm normal user `SELECT public.user_reports` returns only own submitted reports; confirm `audit_logs` `UPDATE/DELETE/TRUNCATE` fails.
- **Anti-Self-Dealing & Non-Enumeration:** Admin who is `reporter`, `reported_user`, or allocation counterparty receives identical `42501 REPORT_ACCESS_DENIED` on detail, messages, start-review, and resolve, and report is absent from their queue.
- **Queue Filters, Deterministic Computed Priority (D5), Sorting & Keyset Pagination:**
  - Verify `_user_report_priority_rank(category)` is `IMMUTABLE` (`pg_proc.provolatile = 'i'`), no `priority` column exists on `public.user_reports`, and zero triage/submission RPCs accept client `priority` parameters.
  - **All 6 supported categories:** Assert exact computed mapping: `'unsafe_location'` -> `(1, 'high')`, `'suspected_fraud'` -> `(1, 'high')`, `'harassment'` -> `(2, 'medium')`, `'off_platform_solicitation'` -> `(2, 'medium')`, `'no_show'` -> `(3, 'standard')`, `'other'` -> `(3, 'standard')`.
  - **Unknown and `NULL` category handling:** Assert `public._user_report_priority_rank(NULL)`, `public._user_report_priority_rank('')`, and `public._user_report_priority_rank('unexpected_value')` deterministically return `3` (`'standard'`) without errors or `NULL` sort ambiguity; verify case/whitespace normalization (`'  SUSPECTED_FRAUD  '` -> `1`).
  - **Deterministic queue ordering & keyset pagination:** Seed mixed-category/mixed-timestamp reports (`limit = 2`), assert `'priority_desc'` returns rank `1 -> 2 -> 3` ordered by `(created_at ASC, id ASC)` within each rank with zero skipped or duplicated items across keyset pages, and verify `'newest'`, `'oldest'`, status filters (`'active'`, `'submitted'`, `'under_review'`, `'resolved'`), and category filters.
  - **Anti-tampering:** Verify direct `INSERT`/`UPDATE` on `public.user_reports` fails (`42501`), preventing any priority spoofing.
- **Narrow Message Inspection, Combined Window (`D3` + `D6`), Boundaries, Timezones & Deleted-Message Redaction (`D2`):**
  - **Unresolved report window (`resolved_at IS NULL`, D6):** Include messages within `[v_report.created_at - interval '30 days', v_now]`, **including messages sent after `v_report.created_at` up to current server time `now()`**; verify `window_end_source = 'now'`.
  - **Resolved report window (`resolved_at IS NOT NULL`, D6):** Include messages within `[v_report.created_at - interval '30 days', v_report.resolved_at]`, **including messages sent between `v_report.created_at` and `v_report.resolved_at`**, and assert messages sent **after `v_report.resolved_at`** are excluded (`has_messages_after_window_end = true`, `window_end_source = 'resolved_at'`, `window_end = v_report.resolved_at`).
  - **Exact boundary timestamps & session timezone invariance (D6):**
    - Insert messages at exact inclusive boundaries (`window_start`, `window_end`) -> **included**; at `window_start - interval '1 microsecond'` and `(for resolved) window_end + interval '1 microsecond'` -> **excluded**.
    - Execute inspection under `SET LOCAL TIME ZONE 'Asia/Kolkata'` vs `'UTC'` -> identical message sets returned (UTC instant comparison invariant).
  - **Future timestamps (D6):** Insert a synthetic/skewed message with `created_at > pg_catalog.now()` (e.g. `now() + interval '1 hour'`) on an unresolved report -> assert it is **excluded** (and similarly > `resolved_at` excluded on resolved reports).
  - **Message older than 30 days:** Insert conversation messages at `v_report.created_at - interval '31 days'` (and test a report whose `created_at` is >30 days in the past, e.g. 45 days ago); verify those older messages are **excluded**, `has_messages_outside_lookback = true`, `report_age_exceeds_30_days` matches reality, `window_disclosure` is non-null, and the window does **not** silently expand.
  - **Message from an unrelated conversation:** Verify unrelated third-party conversation messages never appear (both when linked via `conversation_id` and when derived via `allocation_id`).
  - **Attempts to request an expanded window:** Verify no date-range parameter exists on `get_admin_user_report_messages` (`pg_catalog.pg_proc` signature check), and passing `p_before_created_at < (v_report.created_at - interval '30 days')` or `> window_end` never exposes out-of-window rows.
  - **Pagination and bounded result limits:** Verify `p_limit` is enforced/clamped to `<= 100` (e.g., `p_limit = 500` caps at `100`; `p_limit = 2` iterates cleanly across non-overlapping pages covering both pre-report and post-report messages inside `[window_start, window_end]` and stops cleanly at `window_start`).
  - **Deleted-message redaction (D2):** Soft-delete a message inside `[window_start, window_end]` (via authorized participant RPC/fixture setup), invoke `get_admin_user_report_messages` as `Admin + AAL2`, and assert **`body_text` is JSON `null` (`body_text IS NULL`)**, **`is_deleted = true`**, and only permitted metadata (`id`, `sender_public_id`, `sender_role`, `created_at`) is returned — with zero raw `sender_user_id` UUID exposure and zero deleted-message recovery RPCs.
  - **Audit logging (metadata only):** Verify `'user_report.detail_viewed'` and `'user_report.messages_inspected'` rows are written to `public.audit_logs` containing `{ lookback_days: 30, window_start, window_end, window_end_source, report_age_exceeds_30_days, returned_count }` and assert `metadata_jsonb::text` contains **neither** active/deleted message bodies **nor** unnecessary PII (`phone`, `email`, `auth_user_id`, `sender_user_id`, GPS).
- **Lifecycle, Idempotency, Reporter Notification (D4) & Side-Effect Isolation:**
  - Verify `submitted -> under_review -> resolved_action_taken` / `resolved_dismissed`, `submitted -> resolved_dismissed`, invalid terminal transitions rejected (`REPORT_ALREADY_RESOLVED`), idempotent replay & `IDEMPOTENCY_CONFLICT`, `audit_logs` resolution entries, and **verify `platform_users.account_status`, `reputation_events`, and `match_allocations.status` remain completely unchanged** on resolution.
  - **Reporter notification delivery & privacy (D4):**
    1. Reporter (`recipient_user_id = reporter_user_id`) receives one `public.notification_events` row (`event_type = 'user_report_resolved'`, generic `'Resolved'` / `'Action taken'` / `'No action taken'` copy) when resolved.
    2. Assert `resolution_notes`, `evidence_refs`, moderator/admin identities, `description`, and reported-user PII **never** appear in `title`, `body`, or `payload_jsonb`.
    3. Simulate notification enqueue failure (e.g., subtransaction trigger/constraint fault test fixture or invalid push state -> `'failed'` / `'skipped_no_token'`) and prove `resolve_user_report` **still commits cleanly** (`user_reports.status` updated).
    4. Replay `resolve_user_report` (or re-invoke enqueue with identical `dedup_key`) and prove `COUNT(*) = 1` in `public.notification_events` (**zero duplicate notifications**).
    5. Assert `notification_events.title`, `body`, and `payload_jsonb` (push-notification preview payload) expose **zero** report details (`category`, `description`, `reported_public_id`, `resolution_notes`, message text).
    6. **Appeals exclusion (D4):** Assert `resolve_user_report` rejects `'appealed'` outcome (`22023`), `get_admin_user_reports_queue` rejects `'appealed'` filter (`22023`), and no appeal RPC exists in `pg_proc`.
- **Validation & PII Redaction:** Short/long notes rejected (`22023`), no `phone`/`email`/`auth_user_id`/`exact_point` keys in JSONB responses or `audit_logs`.

### 8.2 Live GoTrue + Concurrency Integration Tests (`supabase/tests/verify_stage4_cls02_part2_gotrue_aal2.ps1`)
Execute against isolated PG 17.12 + GoTrue `v2.199.0` + PostgREST + Kong using real synthetic GoTrue identities and real TOTP/AAL2 tokens:
1. **Access-Control Matrix via Real HTTP & Real JWTs (All 5 RPCs):**
   - `Admin + AAL2`: real TOTP challenge/verify -> HTTP `200` on queue, detail, narrow messages (observing active `body_text` for active messages and `body_text: null, is_deleted: true` + metadata for deleted messages), start review, and resolve.
   - `Admin + AAL1`: real login prior to TOTP verification -> HTTP `403` (`MFA_REQUIRED`).
   - `Moderator + AAL2`: real elevated moderator with real TOTP AAL2 JWT -> HTTP `403` (`FORBIDDEN_ADMIN_ONLY`) on all 5 user-report RPCs (while still passing dispute triage checks).
   - `Ordinary User`: real phone-OTP authenticated `role = 'user'` JWT -> HTTP `403` (`FORBIDDEN_ADMIN_ONLY`).
   - `Revoked Admin Existing JWT`: capture valid `Admin + AAL2` JWT, revoke/downgrade admin via `revoke_moderator_role` (or SQL admin revocation setup), then replay that existing unexpired JWT against queue/detail/messages/start-review/resolve -> HTTP `403` (`FORBIDDEN_ADMIN_ONLY`).
2. **Concurrent Resolution Race:** Fire two parallel HTTP `POST /rest/v1/rpc/resolve_user_report` calls from two `Admin + AAL2` sessions (or distinct idempotency keys) against the same open report -> exactly one HTTP `200`, one conflict/error; same-key parallel replay returns identical payload with single audit transition.
3. **Combined 30-Day + Post-Report Window (D3 + D6), Date-Range Bypass, Bounded Pagination, Direct-Table & D4 Notification/Appeals Checks (HTTP):**
   - Inspect an **unresolved** report with messages at `report.created_at - 31d`, `report.created_at - 5d`, and `report.created_at + 10m` (<= `now()`) -> assert pre-window message excluded, pre-report and post-report messages returned, `window_end_source = 'now'`, and `window_disclosure` / `has_messages_outside_lookback = true` set.
   - Resolve the report (`resolve_user_report`), send/insert a later message at `resolved_at + 1m`, then inspect via HTTP -> assert `window_end_source = 'resolved_at'`, `window_end = resolved_at`, post-resolution message excluded (`has_messages_after_window_end = true`), and aged reports (>30d) never silently expand.
   - Attempt HTTP `POST /rest/v1/rpc/get_admin_user_report_messages` with extra date-range JSON keys (`p_start_date` / `p_end_date` / `p_lookback_days`) -> HTTP `404`/`400` PostgREST schema-cache signature rejection; attempt out-of-window `p_before_created_at` -> never exposes excluded rows.
   - Confirm unrelated conversation messages never appear, `p_limit` stays bounded `<= 100`, deleted message bodies are `null`, direct PostgREST `GET /rest/v1/messages` (even with `Admin + AAL2` JWT) and `PATCH /rest/v1/user_reports` return HTTP `401`/`403`, and generated `audit_logs` rows contain metadata only with zero message text or unnecessary PII.
   - Via reporter HTTP `GET /rest/v1/notification_events`, confirm exactly 1 generic resolution notification exists (after idempotent retries), contains zero internal notes/evidence/report details, and confirm `resolve_user_report` / `get_admin_user_reports_queue` reject `'appealed'` with HTTP `400`.
   - Verify priority in `/rest/v1/rpc/get_admin_user_reports_queue` responses matches server-computed D5 category tiers across all categories and attempts to supply client priority fields via HTTP RPC payloads are rejected by PostgREST schema checks (`404`/`400`) or direct `PATCH /rest/v1/user_reports` (`403`).

### 8.3 Flutter Tests (`test/features/moderation/`)
- **Unit & Repository Tests:** JSON deserialization (`AdminUserReportQueuePage`, `AdminUserReportDetail`, `AdminUserReportMessagePage` including `lookbackDays: 30`, `windowStart`, `windowEnd`, `windowEndSource`, `reportAgeExceeds30Days`, `hasMessagesOutsideLookback`, `hasMessagesAfterWindowEnd`, `windowDisclosure`, and `isDeleted: true` forcing `bodyText == null`, plus server-computed `priority`/`priorityRank` badge mapping across all 6 categories and safe fallback), verifying repository passes only `(p_report_id, p_limit, p_before_created_at, p_before_id)` with no date-range or priority-override parameters, PostgREST error mapping (`MFA_REQUIRED`, `FORBIDDEN_ADMIN_ONLY`, `REPORT_ACCESS_DENIED`, `REPORT_ALREADY_RESOLVED`, `IDEMPOTENCY_CONFLICT`), `UserReportResolutionValidator`, double-submit guard, and `AppLogger` non-leakage check.
- **Provider Tests:** Queue filter/pagination loading (verifying `AdminUserReportFilter.values` excludes `appealed`), MFA gate vs access denied vs session expired state transitions, lazy message loading + bounded "load older within inspection window" pagination state separate from detail state, idempotent resolution state updates refreshing queue item cleanly.
- **Widget & Router Tests:** Non-admin moderation account sees Disputes tab only (and direct navigation to `/moderation/reports/:id` shows permission-denied view); AAL1 admin routed to `/moderation` MFA gate; AAL2 admin can filter queue, open detail, explicitly tap **"Inspect Conversation Messages"** (verifying audit notice banner, window disclosure banner for `[windowStart..windowEnd]` on unresolved/resolved/aged reports, active message text rendering, deleted-message placeholder UI with metadata only and no body/recovery UI, and zero date-range filter controls), and confirm resolution sheet submission — asserting **zero appeal status filters, zero appeal buttons, and zero wording implying appeal rights exist**.

### 8.4 Regression Tests
- Re-run existing SQL suites (`verify_stage4_45_m1_moderator_hardening.sql`, `m2`, `m6_a`, `m6_b`, `m6_c`, `verify_stage4_phase4_1_moderator_onboarding.sql`, and Day 6–7 trust SQL tests).
- Re-run full `flutter analyze --no-pub` and full `flutter test` suite (current baseline + new tests).

---

## 9. Migration Sequence

1. Migrations `#01`–`#39`: Unchanged (`202611270001_...` through `20261225120000_phase4_2_def03_def04_remediation.sql`).
2. **Proposed Migration `#40`:** e.g. `supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql`
   - Executed transactionally after precondition assertions verifying `#32` (`messages` revocation), `#33`–`#35` (`user_reports` trust RPCs/indexes), and `#36` (`phase4_1` admin/moderator helpers).
   - Creates `_user_report_priority_rank`, adds nullable `review_started_at` & `resolved_at` + check constraint, adds queue/reviewer indexes, creates the 5 `SECURITY DEFINER` RPCs with strict `REVOKE ALL` / `GRANT EXECUTE TO authenticated`, and ends with post-condition catalog assertions verifying grants (`messages` remains completely inaccessible to client roles; `user_reports` remains write-locked).
3. Local verification on isolated PostgreSQL 17.12 + GoTrue `v2.199.0` BEFORE any Git commit (`CLS-03`) or Cloud promotion (`odfnltinkpjwsafvjbon`).

---

## 10. Dependencies & Blockers

- **Completed Local Prerequisites:**
  - `CLS-01` Moderator onboarding + real GoTrue AAL2 MFA verification (`20261224120000`, verified locally).
  - Day 3 `messages` security remediation (`20261221120000`, Migration `#32` revoked direct `SELECT` and enforced deleted-message privacy).
  - Day 6–7 trust reporting RPCs (`20261222120000`, `20261222180000`, `20261222200000`).
  - Phase 4.2 DEF-03/DEF-04 local implementation & isolated runtime verification.
- **Remaining Technical / Infrastructure Notes & Blockers:**
  1. **Zero Unresolved Owner Policy Questions:** All six owner policy decisions (**D1** Admin-Only Access, **D2** Deleted Message Redaction, **D3** 30-Day Pre-Report Lookback, **D4** Generic Reporter Notifications & Appeals Exclusion, **D5** Computed Report Priority, and **D6** Post-Report Message Inspection Window) are approved.
  2. **Explicit Implementation Approval Required:** Migration `#40`, SQL/HTTP test scripts, and Flutter triage implementation MUST NOT begin until the owner issues separate implementation approval.
  3. **Outbox External Push Dispatcher (Tracked Separately):** Migration `#40` atomically enqueues fault-isolated generic notifications into `public.notification_events` (including retry-tracking columns & `idx_notification_events_outbox_pending`), while live push delivery depends on deploying an async push-dispatch Edge Function (currently none exists in `supabase/functions/`). In-app `notification_events` retrieval via RLS works immediately regardless.
  4. **Stage 4 Closure Sequencing (`CLS-03`):** Baseline reviewed commit of existing verified Stage 4 work should be coordinated cleanly with the owner either before or alongside CLS-02 Part 2 so working-tree changes remain auditable.

---

## 11. Acceptance Criteria

1. Forward-only Migration `#40` replays cleanly (`40/40`) on isolated PostgreSQL 17.12 without altering earlier migrations, without modifying `disputes` moderator permissions, without altering `public.messages` deletion/retention/RLS rules, and without restoring broad direct `SELECT` privileges or RLS `SELECT` access on `public.messages`.
2. Authorization matrix is enforced server-side and verified in both SQL and live GoTrue HTTP tests across all 5 triage RPCs:
   - `Admin + AAL2` (active, non-self): **authorized**.
   - `Admin + AAL1`: **denied** (`42501 MFA_REQUIRED`).
   - `Moderator + AAL2`: **denied** (`42501 FORBIDDEN_ADMIN_ONLY`) across all user-report triage RPCs, while preserving existing dispute triage permissions.
   - `Ordinary User` (and unauthenticated/unprovisioned/suspended): **denied** (`42501`).
   - `Revoked/Downgraded Admin` replaying an existing AAL2 JWT: **denied** (`42501 FORBIDDEN_ADMIN_ONLY`).
   - Self-involved admin: **denied** (`42501 REPORT_ACCESS_DENIED`).
3. Narrow message inspection enforces **D1**, **D2**, **D3**, and **D6**:
   - **Single conversation only:** Accepts `p_report_id` (and bounded pagination only), resolves strictly to the selected report's single verified conversation, and never exposes unrelated conversations or cross-user search.
   - **Combined inclusive UTC window (`D3` + `D6`):** Restricts results strictly to `created_at >= report.created_at - INTERVAL '30 days'` AND `created_at <= COALESCE(report.resolved_at, now())` using frozen transaction UTC `TIMESTAMPTZ` comparison invariant to client timezone; administrators cannot supply arbitrary date ranges or cursors to bypass either bound; per-request `p_limit` is bounded (`<= 100`) and paginated.
   - **Unresolved vs resolved upper bounds & boundaries (`D6`):** Unresolved reports expose `[report.created_at - 30d, now()]` excluding anomalous future timestamps `> now()`; resolved reports expose `[report.created_at - 30d, report.resolved_at]` excluding post-resolution messages; exact inclusive boundary timestamps are verified.
   - **Reports older than 30 days & excluded messages:** Window never silently expands; only messages within `[window_start, window_end]` are returned and `window_disclosure` / `has_messages_outside_lookback` / `has_messages_after_window_end` / `report_age_exceeds_30_days` clearly disclose the bounds in both API response and Flutter UI.
   - **Active messages (`deleted_at IS NULL`):** Permitted `body_text` and metadata inside the window can be inspected by `Admin + AAL2`.
   - **Deleted messages (`deleted_at IS NOT NULL`) (D2):** `body_text` is **always `NULL`** in RPC responses, returning only permitted metadata (`id`, `sender_public_id`, `sender_role`, `created_at`, `is_deleted: true`).
   - **No alternate exposure or recovery:** No alternate RPC, view, or Flutter repository/UI path exposes deleted content or out-of-window history, **zero deleted-message recovery functionality** exists, and Flutter renders a clear deleted-message placeholder.
4. Direct authenticated access (`SELECT`/`INSERT`/`UPDATE`/`DELETE`) to `public.messages` remains denied (`42501`).
5. Every detail view, message inspection, review start, and resolution produces an immutable, metadata-only row in `public.audit_logs` (`'user_report.messages_inspected'` etc.) containing **no deleted or active message bodies and no unnecessary PII**.
6. Queue priority enforces **D5**:
   - `public._user_report_priority_rank(category)` is `IMMUTABLE`, deterministic across all 6 categories, safely maps unknown/`NULL` categories to rank `3` (`'standard'`), and drives queue ordering (`'priority_desc'`) consistently.
   - Zero persisted/client-editable `priority` column exists on `public.user_reports`, and clients cannot manipulate priority through RPC arguments or direct table writes.
7. Resolution transitions are atomic and idempotent under concurrency, perform **zero** automatic user suspension, ban, or `reputation_events` mutations, and enforce **D4**:
   - Reporter receives one generic notification (`'Resolved'` / `'Action taken'` / `'No action taken'`) without internal moderation notes, evidence, admin identity, reported-user PII, or push-preview report details.
   - Notification enqueue/delivery failure **never** rolls back resolution, and retries produce **zero** duplicate notifications.
   - **Zero** `'appealed'` RPC transitions, queue filters, or Flutter UI implying appeal rights exist in CLS-02 Part 2.
8. New SQL suite, live GoTrue AAL2 + concurrency `.ps1` suite, Flutter unit/provider/widget/router tests, `flutter analyze`, and all prior moderator/dispute/trust regression suites pass cleanly with zero skips.

---

## 12. Recommended Implementation Phases

1. **Phase 1 — Owner Plan Review & Implementation Authorization:** Obtain separate owner sign-off on the completed plan (**all policy decisions D1–D6 are already approved**; zero open policy questions remain). Do not create Migration `#40` prior to authorization.
2. **Phase 2 — Database Migration `#40`:** Implement immutable `_user_report_priority_rank(category)`, additive `user_reports` columns/constraints/indexes (including `resolved_at >= created_at` consistency check and **no** persisted `priority` column), additive `notification_events` safe-retry outbox columns/index, and the 5 `admin`-only AAL2 `SECURITY DEFINER` RPCs (enforcing deterministic D5 queue priority, D3 + D6 inclusive UTC `[report.created_at - 30d, COALESCE(resolved_at, now())]` windowing & disclosure, D2 `body_text = NULL` for deleted messages, D4 fault-isolated deduplicated generic reporter notification and zero appeals workflow, and zero deleted-message recovery paths) with post-condition catalog assertions verifying `public.messages` remains privilege-revoked and `public.disputes` remains unchanged.
3. **Phase 3 — SQL & Live GoTrue Isolated Verification:** Write and run `verify_stage4_cls02_part2_admin_user_reports.sql` and `verify_stage4_cls02_part2_gotrue_aal2.ps1` (proving **D1** access matrix, **D2** deleted redaction, **D3 + D6** combined pre/post-report window across unresolved/resolved states, exact boundary +/-1us, timezone invariance, future-timestamp exclusion & aged-report disclosure, **D4** generic reporter notification / fault isolation / deduplication / no-appeal enforcement, **D5** category-to-priority mapping / deterministic ordering / unknown & `NULL` fallback / anti-tampering, direct `messages` denial, audit-log metadata-only/PII absence, and concurrency) and re-run M1/M2/M6/Day6-7/Phase4.1 regressions on isolated PG 17.12 + GoTrue `v2.199.0`.
4. **Phase 4 — Flutter Admin-Only Triage Feature:** Implement domain models, repository methods/error mapping, Riverpod providers, admin-gated dashboard `Disputes` | `User Reports` toggle, queue/detail/lazy message-inspection UI (with combined-window disclosure banner, bounded pagination, deleted-message placeholder, zero date-range override controls, zero appeal UI/copy, and zero recovery UI), resolve sheet, and GoRouter updates + Flutter tests verifying moderator UI exclusion.
5. **Phase 5 — Final Verification & Stage 4 Closure Readiness (`CLS-03`):** Re-run full `flutter analyze`, full `flutter test`, and prepare implementation report & updated Stage 4 closure matrix for owner Git commit & Cloud deployment approval.

---

## 13. Approved Decisions, Assumptions & Unresolved Questions

### Approved Owner Decisions
1. **D1 — CLS-02 Part 2 Initial Access Policy: ADMIN-ONLY (Approved 2026-12-25):**
   - Only active `admin` accounts (`platform_users.role = 'admin' AND account_status = 'active'`) with verified `aal2` authentication (`public._current_jwt_aal() = 'aal2'`) may view the user-report queue, open report details, inspect report evidence, inspect narrowly scoped messages associated with a selected report, start report reviews, or resolve user reports.
   - Regular `moderator` accounts MUST be denied access to all CLS-02 Part 2 `user_reports` triage RPCs regardless of AAL2 status.
   - Existing `public.disputes` moderator permissions MUST be preserved completely unmodified.
   - Broad direct `SELECT` privileges on `public.messages` MUST NOT be restored.
2. **D2 — Deleted Message Redaction: REDACT CONTENT, RETAIN PERMITTED METADATA (Approved 2026-12-25):**
   - In `public.get_admin_user_report_messages`, **never return the body of a deleted message**; `body_text` MUST be `NULL` when `deleted_at IS NOT NULL`.
   - For deleted messages, return only permitted metadata: message `id`, privacy-safe sender identity (`sender_public_id` formatted `LEX-XXXXXX` + `sender_role`, never raw internal `sender_user_id`), `created_at` timestamp, and deletion status (`is_deleted: true`).
   - No alternate RPC, database view, Flutter repository path, or UI component may expose deleted content, and **no deleted-message recovery functionality** may be introduced.
   - Flutter MUST render a clear deleted-message placeholder rather than message content.
   - Administrative message-inspection reads MUST be audit-logged (`'user_report.messages_inspected'`) without storing message bodies (active or deleted) or unnecessary PII in `audit_logs`.
   - Existing message deletion, retention, RLS, and direct-table privilege restrictions on `public.messages` MUST be preserved.
3. **D3 — Message Inspection Lookback: 30 DAYS (Approved 2026-12-25):**
   - `public.get_admin_user_report_messages` MUST enforce a maximum **30-day lookback measured backwards from the selected report's `created_at`** (`msg.created_at >= v_report.created_at - interval '30 days'`).
   - Messages MUST belong exclusively to the single verified conversation associated with the selected report (`v_report.conversation_id` or unique `conversations.allocation_id = v_report.allocation_id`), with unrelated conversations/messages never exposed.
   - Administrators MUST NOT be able to supply arbitrary date ranges or lookback parameters to bypass the 30-day limit, and results MUST use bounded per-request limits and pagination (`p_limit` clamped `1..100`).
   - When a report is older than 30 days (or messages exist earlier than `v_report.created_at - interval '30 days'`), the window MUST NOT silently expand: return only messages within the permitted period and explicitly disclose the limitation via API metadata (`report_age_exceeds_30_days`, `has_messages_outside_lookback`, `window_disclosure`) and Flutter UI.
   - Preserves D1 Admin-Only access, D2 deleted-message redaction, and metadata-only `audit_logs` logging.
4. **D4 — Reporter Notifications & Appeals Exclusion (Approved 2026-12-25):**
   - **Generic Reporter Notification:** Notify *only* the original reporter (`v_report.reporter_user_id`) upon resolution using generic outcome labels (`Resolved`, `Action taken`, or `No action taken`) via `public.notification_events`. Never include internal `resolution_notes`, evidence, admin/moderator identities, another user's private info, or detailed push-notification previews.
   - **Fault Isolation & Idempotent Retry:** Notification enqueueing runs inside an isolated PL/pgSQL `BEGIN ... EXCEPTION` subtransaction with unique `dedup_key = 'user_report_resolved:' || v_report.id::text` (`ON CONFLICT DO NOTHING`) and out-of-band push delivery (`delivery_status`), so notification failures never roll back report resolution and retries never duplicate notifications. Migration `#40` adds `delivery_attempts`, `last_attempt_at`, `next_retry_at`, and a partial outbox index on `public.notification_events` for safe async retry.
   - **Appeals Explicitly Out of Scope:** CLS-02 Part 2 MUST NOT implement an `'appealed'` report transition, appeal workflow, or UI text implying appeal rights. Appeals are recorded as a separately planned future feature requiring its own authorization, workflow, and policy review.
5. **D5 — Computed Report Priority: `_user_report_priority_rank(category)` (Approved 2026-12-25):**
   - Priority MUST be computed deterministically from `public.user_reports.category` using the immutable, database-controlled function `public._user_report_priority_rank(category)` (`1 / 'high'` for `'unsafe_location'` and `'suspected_fraud'`; `2 / 'medium'` for `'harassment'` and `'off_platform_solicitation'`; `3 / 'standard'` for `'no_show'`, `'other'`, and unknown/`NULL` fallback).
   - **No** separately persisted or client-editable `priority` column may be added to `public.user_reports`.
   - `public.get_admin_user_reports_queue` MUST use `_user_report_priority_rank(ur.category)` consistently for ordering and keyset pagination, backed by partial functional index `idx_user_reports_priority_queue`.
   - Clients MUST NOT be able to influence priority via RPC arguments or direct table writes.
6. **D6 — Post-Report Message Inspection Window (Approved 2026-12-25):**
   - Enforces the combined inclusive UTC `TIMESTAMPTZ` rule on `public.get_admin_user_report_messages`:
     `msg.created_at >= v_report.created_at - INTERVAL '30 days'` AND `msg.created_at <= COALESCE(v_report.resolved_at, pg_catalog.now())`.
   - Unresolved reports (`resolved_at IS NULL`) allow inspecting messages from 30 days prior to report creation up to current transaction server time (`pg_catalog.now()`), excluding anomalous future timestamps `> now()`.
   - Resolved reports (`resolved_at IS NOT NULL`) cap message inspection at the recorded `resolved_at`, excluding post-resolution messages.
   - Preserves D1 Admin-Only access, D2 deleted-message redaction, D3 30-day lookback, single verified conversation scope, no arbitrary date-range overrides, bounded pagination, and metadata-only `audit_logs` logging.

### Assumptions
- Report resolution (`resolved_action_taken` / `resolved_dismissed`) records the administrative outcome without automatically mutating `platform_users.account_status`, `reputation_events`, or `match_allocations.status`.
- Client-side `p_evidence_refs` remains empty `{}` until/unless a separate attachment feature is designed; message context comes strictly from the selected `user_reports.conversation_id` / `user_reports.allocation_id`.

### Unresolved Questions
- **None (0 open owner policy questions remain):** All policy decisions (`D1`–`D6`) are resolved. Remaining non-policy items are solely implementation authorization, out-of-band push-worker deployment timing (separate from Migration `#40` outbox enqueueing), and Stage 4 commit sequencing (`CLS-03`).
