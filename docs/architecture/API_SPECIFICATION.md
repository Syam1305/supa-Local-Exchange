# API Specification — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)  
**Architecture:** Supabase PostgreSQL RPCs (`POST /rest/v1/rpc/*`) + Supabase Edge Functions (`POST /functions/v1/*`) + RLS-scoped PostgREST/Realtime

All authenticated requests require a valid Supabase Auth JWT (`Authorization: Bearer <access_token>`). All monetary inputs and outputs use integer **paise** (`BIGINT`).

---

## 1. Identity & Profile Operations

### 1.1 `provision_user` (PostgreSQL RPC / Edge Function Fallback)
- **Purpose:** Idempotently provisions `platform_users`, `user_profiles`, and initial `verification_records` for `auth.uid()`.
- **Auth & Authorization:** Authenticated JWT; derives `auth_user_id = auth.uid()`.
- **Input:** `{}` (none; identity taken strictly from JWT).
- **Output:** `{ platform_user_id, public_id, account_status, profile_completed }`.
- **Idempotency:** Safe to retry; returns existing record if already provisioned (`ON CONFLICT (auth_user_id)`).
- **Errors:** `401 UNAUTHORIZED`, `403 ACCOUNT_SUSPENDED`.

### 1.2 `update_my_profile` (PostgreSQL RPC)
- **Purpose:** Completes or updates non-credential user profile fields (`display_name`, `preferred_city`, `preferred_language`, `bio`, policy acceptance timestamps).
- **Authorization:** Active `platform_users` owning `user_profiles.user_id`.
- **Validation:** `display_name` length 2–40, stripped of phone/URL patterns; `terms_accepted` and `privacy_accepted` required for `profile_completed = true`.
- **Audit:** Records consent timestamps.

### 1.3 `request-account-deletion` (Edge Function)
- **Purpose:** Validates no open `disputes` or unclosed `match_allocations` (`status IN ('reserved','meeting_proposed','meeting_confirmed','in_progress','disputed')`) block immediate purge; cancels unallocated intents, flags/anonymizes PII in `user_profiles`, revokes `device_tokens`, and deletes/anonymizes `auth.users` via server-only `service_role`.
- **Authorization:** Authenticated user (`auth.uid()`).
- **Errors:** `409 ACTIVE_ALLOCATIONS_OR_DISPUTES_EXIST`.

---

## 2. Liquidity Intent Operations

### 2.1 `create_liquidity_intent` (PostgreSQL RPC)
- **Purpose:** Creates a new cash or UPI liquidity intent in integer paise with approximate location.
- **Authorization:** Active user with `profile_completed = true`.
- **Input:** `have_type`, `requested_amount_paise`, `approx_lat`, `approx_lng`, `area_label`, `discovery_radius_meters`, `available_from`, `available_until`, `notes`, `idempotency_key`.
- **Validation:** `have_type IN ('cash','upi')`, `requested_amount_paise >= 10000` (and `<= platform_max_intent_paise`), `discovery_radius_meters BETWEEN 500 AND 25000`, `available_until > available_from`, snaps/fuzzes coordinates server-side before storing `approx_location`.
- **Transaction & Audit:** Inserts `liquidity_intents` + `intent_status_history` + `audit_logs` atomically.
- **Rate Limit:** Max 10 active intents per user; max 20 creations/day.

### 2.2 `update_liquidity_intent` (PostgreSQL RPC)
- **Purpose:** Edits amount (within allocated floor), radius, availability window, or notes.
- **Authorization:** Owner only (`owner_user_id = current_platform_user_id()`).
- **Transaction:** `SELECT ... FOR UPDATE` on intent row; verifies `new_requested_amount_paise >= reserved_amount_paise + completed_amount_paise`. Recalculates `status` (`partially_allocated` vs `fully_allocated` vs `active`).

### 2.3 `pause_or_resume_intent` / `cancel_liquidity_intent` (PostgreSQL RPC)
- **Authorization:** Owner only.
- **Validation:** `cancel_liquidity_intent` rejects with `409 ACTIVE_RESERVATIONS_EXIST` if `reserved_amount_paise > 0`.

---

## 3. Discovery, Matching & Partial Allocation Operations

### 3.1 `discover_compatible_intents` (PostgreSQL RPC)
- **Purpose:** Returns compatible opposite-side intents ranked by amount fit, proximity band, expiry overlap, and reliability tier.
- **Authorization:** Active user with `profile_completed = true`.
- **Input:** `my_intent_id` (or `need_type`, `approx_lat`, `approx_lng`, `radius_meters`), `min_amount_paise`, `max_amount_paise`, `limit` (`<= 30`).
- **Privacy & Anti-Triangulation:**
  - Excludes blocked users (`user_blocks`), suspended users, and self.
  - Returns **only** `target_intent_id`, `public_id`, `display_name`, `reliability_tier`, `completed_exchanges_count`, `have_type`, `remaining_amount_paise`, `distance_band` (bucketed, e.g., `<1km`, `1-2km`, `2-5km`), `area_label`, and snapped grid `approx_display_point`.
  - Rate-limited (e.g., max 60 queries/hour per user).

### 3.2 `create_match_request` (PostgreSQL RPC)
- **Purpose:** Proposes a match for a full or partial amount without reserving capacity yet.
- **Input:** `requester_intent_id`, `target_intent_id`, `proposed_amount_paise`, `idempotency_key`.
- **Validation:**
  - Requester owns `requester_intent_id`; does not own `target_intent_id`.
  - Both intents `status IN ('active','partially_allocated')` and `available_until > now()`.
  - `have_type` opposite (`req.have_type <> tgt.have_type`).
  - No `user_blocks` between owners.
  - `proposed_amount_paise >= 10000` and `<= LEAST(req.remaining_amount_paise, tgt.remaining_amount_paise)`.
- **Idempotency:** `UNIQUE (requester_user_id, idempotency_key)` returns existing request on retry.

### 3.3 `respond_to_match_request` (PostgreSQL RPC — Mutual Acceptance & Atomic Reservation)
- **Purpose:** Allows target to `accept` or `decline`, or requester to `withdraw`. On `accept`, atomically reserves capacity and creates `match_allocations`, `exchange_sessions`, and `conversations`.
- **Input:** `match_request_id`, `action` (`'accept' | 'decline' | 'withdraw'`), `idempotency_key`.
- **Authorization:** `accept`/`decline` allowed only for `target_user_id`; `withdraw` allowed only for `requester_user_id`.
- **Transaction (on `accept`):**
  1. Lock `match_requests` row (`FOR UPDATE`). If already `'converted_to_allocation'` with same request/idempotency, return existing allocation idempotently.
  2. Verify `status = 'pending'` and `expires_at > now()`.
  3. Lock both `liquidity_intents` rows ordered by `id ASC` (`FOR UPDATE`).
  4. Verify both intents active/partially_allocated, non-blocked, and `remaining_amount_paise >= proposed_amount_paise`.
  5. Update both intents: `reserved_amount_paise += proposed_amount_paise`, recalculate `status`.
  6. Update `match_requests.status = 'converted_to_allocation'`.
  7. Insert `match_allocations` (`status = 'reserved'`), `exchange_sessions`, `conversations`, `conversation_participants` (2 rows), `match_events`, and `notification_events`.
- **Errors:** `409 INSUFFICIENT_REMAINING_LIQUIDITY`, `409 REQUEST_EXPIRED`, `403 USER_BLOCKED`.

### 3.4 `cancel_allocation` (PostgreSQL RPC)
- **Purpose:** Cancels a pre-completion allocation and releases `reserved_amount_paise` back to both intents.
- **Input:** `allocation_id`, `reason`, `idempotency_key`.
- **Authorization:** Either `cash_provider_user_id` or `upi_provider_user_id`.
- **Transaction:** Locks `match_allocations` (`FOR UPDATE`), verifies `status IN ('reserved','meeting_proposed','meeting_confirmed')` (cannot cancel once `'completed'` or `'disputed'`), locks both intents in `id ASC` order, decrements `reserved_amount_paise`, updates intent statuses, sets allocation status to `cancelled_by_cash_provider` or `cancelled_by_upi_provider`, updates conversation to `'read_only'`, appends `reputation_events` and `match_events`.

### 3.5 `expire-stale-allocations` (Edge Function Cron → PostgreSQL RPC)
- **Purpose:** Periodically expires `match_requests` past `expires_at`, `match_allocations` (`status IN ('reserved','meeting_proposed')`) past `reservation_expires_at`, and abandoned `meeting_confirmed` allocations past `scheduled_meet_at + interval '4 hours'`, atomically releasing `reserved_amount_paise` (never auto-expiring `in_progress` or `disputed`).
- **Authorization:** Service-role internal execution only (revoked from `authenticated` and `anon`).

---

## 4. Coordination, Communication & Voice Operations

### 4.1 `propose_meeting_point` / `respond_to_meeting_proposal` (PostgreSQL RPCs)
- **Purpose:** Propose a public venue and require counterparty approval before locking `agreed_location_proposal_id`.
- **Authorization:** Allocation participants only; responder must **not** be `proposed_by_user_id`.

### 4.2 `start_temporary_location_share` / `update_temporary_location_share` / `revoke_temporary_location_share` (PostgreSQL RPCs)
- **Purpose:** Explicit opt-in live coordinate sharing (`<= 60` min TTL), live coordinate refresh, and instant revocation (`revoked_at = now()`, `current_point = NULL`).
- **Authorization:** Only when `exchange_sessions.status IN ('meeting_agreed','ready_to_meet','awaiting_dual_confirmation')` and no block/dispute exists.

### 4.3 Chat Messages (PostgREST RLS INSERT on `messages`)
- **Purpose:** Insert text-only messages (`1..2000` chars) with `client_message_id` idempotency.
- **Authorization:** RLS + BEFORE INSERT trigger checking active `conversation_participants`, `conversations.status = 'active'`, no `user_blocks`, and rate limit (e.g., 30 msgs/min).

### 4.4 `create-call-token` (Edge Function)
- **Purpose:** Mints a 5-minute LiveKit JWT for an eligible active allocation participant.
- **Authorization:** Verifies JWT → calls PostgreSQL eligibility check (`match_allocations` active, user is participant, neither suspended, no `user_blocks`, rate limit `<= 5` calls/hour/allocation) → creates/reuses `call_sessions` + `call_participants` → signs JWT with LiveKit server secret using `identity = platform_user.public_id` and `video: false`.

---

## 5. Completion, Disputes, Safety & Devices

### 5.1 `confirm_exchange_completion` (PostgreSQL RPC)
- **Purpose:** Records independent confirmation from one side; completes allocation and shifts `reserved_amount_paise` → `completed_amount_paise` only when **both** sides have confirmed.
- **Input:** `allocation_id`, `idempotency_key`.
- **Transaction:** Locks `match_allocations` (`FOR UPDATE`). Checks caller is participant and `status IN ('meeting_confirmed','in_progress','reserved','meeting_proposed')` (recommended UX requires `meeting_confirmed`, server permits active non-disputed/non-cancelled states). Records caller's `*_confirmed_at` if NULL. If both `cash_provider_confirmed_at` and `upi_provider_confirmed_at` are now non-NULL, locks both intents (`id ASC`), moves `allocated_amount_paise` from `reserved` to `completed`, transitions allocation & session to `'completed'`, closes conversation to `'read_only'`, and appends `reputation_events`.

### 5.2 `open_dispute` (PostgreSQL RPC)
- **Purpose:** Freezes an allocation into `'disputed'` and creates a `disputes` row for human moderation.
- **Rule:** Never auto-releases or auto-completes funds capacity while disputed.

### 5.3 `block_user` / `unblock_user` & `report_user` (PostgreSQL RPCs)
- `block_user` inserts `user_blocks`, sets any shared active `conversations.status = 'blocked'`, revokes active `temporary_location_shares`, and flags active `call_sessions` for termination.
- `report_user` inserts confidential `user_reports` without modifying `reputation_events`.

### 5.4 `register_device_token` / `unregister_device_token` (PostgreSQL RPCs)
- Upserts or deactivates FCM token strictly for `current_platform_user_id()`.

### 5.5 `submit_appeal` (PostgreSQL RPC)
- **Purpose:** Allows a user (including `suspended` users) to submit a structured `appeals` record targeting a `suspension`, `user_report`, `dispute`, or `reputation_event`.
- **Authorization:** Authenticated `auth.uid()` owning the targeted subject.

### 5.6 `admin-moderation-action` (Edge Function)
- **Purpose:** Moderator/Admin resolution of disputes (`resolved_completed` vs `resolved_cancelled`), report resolution, appeal decisions (`upheld` vs `overturned`), and user suspension/reinstatement.
- **Authorization:** Verifies `platform_users.role IN ('moderator','admin')` server-side; writes mandatory `audit_logs` record.
