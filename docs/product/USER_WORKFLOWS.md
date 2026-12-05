# User Workflows & State Transitions — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)

This document specifies all 10 core user workflows (A–J), validation rules, state transitions, and failure behaviors. Corresponding Mermaid sequence and state diagrams are in [ARCHITECTURE_DIAGRAMS.md](../architecture/ARCHITECTURE_DIAGRAMS.md).

---

## Workflow A: Registration & Identity Provisioning

**Flow:** Phone number → OTP verification → Account provisioning → Permanent Public ID (`LEX-XXXXXX`) → Profile completion

1. **Input & Validation:** User enters an Indian mobile number (`+91` E.164 format). Client validates format; Supabase Auth triggers Phone OTP via the configured DLT-compliant SMS hook/provider.
2. **OTP Verification:** User submits 6-digit OTP. Supabase Auth verifies OTP and issues a JWT containing `auth.users.id` (`sub`).
3. **Server-Side Provisioning (`provision_user`):**
   - Triggered automatically on first authenticated app boot (or `auth.users` insert hook + idempotent RPC fallback).
   - Creates a row in `platform_users` with `auth_user_id = auth.uid()`, a new internal `id` (UUID), and a CSPRNG-generated `public_id` matching `^LEX-[A-Z2-9]{6}$`.
   - Creates initial rows in `user_profiles` (`profile_completed = false`) and `verification_records` (`verification_type = 'phone_otp'`, `status = 'verified'`).
   - **Rule:** Phone number stays exclusively in `auth.users` and is never copied to `user_profiles`.
4. **Profile Completion:** User enters `display_name` (2–40 chars, sanitized), `preferred_city`, `preferred_language`, and accepts Terms / Non-Custodial Disclosure & Privacy Notice. `user_profiles.profile_completed` becomes `true`.

---

## Workflow B: Liquidity Intent Creation & Lifecycle

**Flow:** Declare liquidity → Server validation → Persist in integer paise → Active discovery

1. **Declared Fields:**
   - `have_type`: `'cash'` or `'upi'`
   - `need_type`: automatically opposite (`'upi'` or `'cash'`)
   - `requested_amount_paise`: integer paise (`BIGINT`, e.g., `500000` for ₹5,000; must be a multiple of `10000` paise / ₹100 or `100` paise / ₹1 — MVP recommends ₹100 increments `>= 10000` paise; platform ceiling subject to `LEGAL REVIEW REQUIRED`)
   - `approx_location`: approximate coordinate snapped/fuzzed (never raw home address) + `area_label`
   - `discovery_radius_meters`: `500` to `25000`
   - `available_from` / `available_until`: future-valid window (max MVP window e.g. 72 hours)
   - `notes`: optional short text (`<= 280` chars; screened/warned against sharing phone numbers or UPI IDs publicly)
2. **Intent Lifecycle States:**
   - `draft` → `active` → `paused` ↔ `active`
   - `active` → `partially_allocated` (when `reserved_amount_paise + completed_amount_paise > 0` and `< requested_amount_paise`)
   - `partially_allocated` → `fully_allocated` (when `reserved_amount_paise + completed_amount_paise = requested_amount_paise` and `reserved_amount_paise > 0`)
   - `fully_allocated` / `partially_allocated` → `completed` (when `completed_amount_paise = requested_amount_paise`)
   - `active` / `paused` / `partially_allocated` → `cancelled` (only allowed if `reserved_amount_paise = 0`; active reservations must be cancelled individually first)
   - `active` / `paused` → `expired` (when `now() > available_until` and `reserved_amount_paise = 0`)
3. **Editing Rules:**
   - Owner cannot change `have_type`/`need_type` once any match request or allocation exists.
   - Owner cannot lower `requested_amount_paise` below `reserved_amount_paise + completed_amount_paise`.

---

## Workflow C: Nearby Discovery & Filtering

**Flow:** Query server RPC (`discover_compatible_intents`) → PostGIS `ST_DWithin` → Fuzzed results

1. User selects one of their `active` or `partially_allocated` intents (a user in browse-only mode without an active intent can preview compatible approximate listings, and tapping "Request Match" prompts creating an active opposite-side intent first so `requester_intent_id` is always bound).
2. `discover_compatible_intents` filters:
   - Opposite liquidity (`target.have_type = my.need_type` and `target.need_type = my.have_type`)
   - `target.status IN ('active', 'partially_allocated')`
   - `target.remaining_amount_paise > 0`
   - `target.available_until > now()`
   - Not blocked in either direction (`user_blocks`)
   - `ST_DWithin(target.approx_location, query_point, LEAST(my_radius, target.discovery_radius_meters))`
3. **Privacy Rule:** Response returns `target_intent_id`, counterparty `public_id`, `display_name`, `reliability_tier`, `remaining_amount_paise`, `distance_band` (e.g., `"< 1 km"`, `"1–2 km"`), `area_label`, and `approx_display_point` (snapped grid/centroid, **never** raw user GPS).
4. **Automatic Suggestions:** Ranked by compatible amount overlap, distance band, expiry overlap, and `completed_exchanges_count`.

---

## Workflow D: Partial Matching & Independent Allocations

**Example:**
- User A intent (`I_A`): `have_type = 'cash'`, `requested_amount_paise = 500000` (₹5,000), `reserved = 0`, `completed = 0`, `remaining = 500000`.
- User B intent (`I_B`): `have_type = 'upi'`, `requested_amount_paise = 200000` (₹2,000).
- User C intent (`I_C`): `have_type = 'upi'`, `requested_amount_paise = 300000` (₹3,000).

1. Allocation 1 (`A_1`) reserves `200000` paise from `I_A` and `200000` paise from `I_B`:
   - `I_A`: `reserved = 200000`, `remaining = 300000`, `status = 'partially_allocated'`.
   - `I_B`: `reserved = 200000`, `remaining = 0`, `status = 'fully_allocated'`.
2. Allocation 2 (`A_2`) reserves `300000` paise from `I_A` and `300000` paise from `I_C`:
   - `I_A`: `reserved = 500000`, `remaining = 0`, `status = 'fully_allocated'`.
   - `I_C`: `reserved = 300000`, `remaining = 0`, `status = 'fully_allocated'`.
3. `A_1` and `A_2` have completely independent `exchange_sessions`, `conversations`, `location_proposals`, confirmations, cancellations, and disputes. If `A_1` cancels, `200000` paise returns to `I_A` and `I_B`, while `A_2` proceeds unaffected!

---

## Workflow E: Mutual Match Acceptance & Atomic Reservation

**Critical Separation:** Request → Acceptance → Reservation/Allocation (no unilateral auto-reservation).

1. **Create Match Request (`create_match_request`):**
   - Requester submits `requester_intent_id`, `target_intent_id`, `proposed_amount_paise`, and `idempotency_key`.
   - Server verifies both intents are active/partially allocated, compatible, non-blocked, and `proposed_amount_paise <= min(req_remaining, target_remaining)`.
   - Inserts `match_requests` with `status = 'pending'`, `expires_at = now() + interval '15 minutes'`. Capacity is **not** reserved yet (multiple requests can compete until one is accepted).
2. **Target Responds (`respond_to_match_request`):**
   - Target can `decline` (`status = 'declined'`), or Requester can `withdraw` (`status = 'withdrawn'`).
   - If Target chooses `accept`:
     - Transaction acquires row locks (`SELECT ... FOR UPDATE`) on both `liquidity_intents` rows sorted deterministically by `id ASC` (prevents deadlocks!).
     - Re-checks `remaining_amount_paise >= proposed_amount_paise` on both intents, `expires_at > now()`, and no active blocks.
     - Transitions `match_requests.status` → `'converted_to_allocation'`.
     - Increments `reserved_amount_paise += proposed_amount_paise` on both intents and updates intent statuses.
     - Inserts `match_allocations` (`status = 'reserved'`, `reservation_expires_at = now() + interval '2 hours'`), `exchange_sessions`, `conversations`, and `conversation_participants` atomically in the same transaction.
   - If remaining capacity is insufficient due to a concurrent acceptance, transaction fails cleanly with `INSUFFICIENT_REMAINING_LIQUIDITY` and leaves balances untouched.

---

## Workflow F: Private Text Communication

1. **Availability:** `conversations` is created automatically upon allocation reservation (`match_allocations.status = 'reserved'`).
2. **Authorization:** Only the 2 rows in `conversation_participants` can read/write `messages` or subscribe to the Realtime channel.
3. **Blocking & Reporting:** If either participant blocks the other (`user_blocks`) or a dispute/suspension freezes the session, conversation transitions to `'blocked'` or `'read_only'`; new message inserts are rejected by RLS and triggers.
4. **Retention:** Messages are retained for active coordination + dispute/audit window (e.g., 90 days post-terminal state, subject to legal hold on disputed sessions).

---

## Workflow G: Private In-App Voice Calling

1. **Eligibility:** Both users must have an active `match_allocations` row (`status IN ('reserved','meeting_proposed','meeting_confirmed','in_progress')`), neither user suspended, and no `user_blocks` record between them.
2. **Token Issuance (`create-call-token` Edge Function):**
   - Validates JWT and allocation membership in PostgreSQL.
   - Rate-limits call initiation (e.g., max 5 calls/hour per allocation).
   - Creates or joins `call_sessions` with a server-generated room name (`lex_call_<uuid>`).
   - Generates a short-lived LiveKit access token (**TTL = 5 minutes / 300s**) scoped to that single room, audio-only publish/subscribe grants, and an opaque `livekit_identity` (`public_id`, never phone number).
3. **Termination:** Either user hangs up, room empties, allocation terminates/cancels, or a block/suspension occurs (Edge Function triggers LiveKit `RoomServiceClient.deleteRoom` if active).

---

## Workflow H: Public Meeting-Point Coordination & Optional Live Location Share

1. **Proposal:** Either participant proposes a **public** meeting point (`propose_meeting_point` via Google Places / Map selection) with `place_name`, `place_address`, `google_place_id`, `exact_point`, and `is_public_place_attested = true`.
2. **Mutual Approval:** Only the **other** participant (`proposed_by_user_id <> auth_platform_user_id`) may approve (`respond_to_meeting_proposal`). On approval:
   - `location_proposals.status = 'approved'`
   - `exchange_sessions.agreed_location_proposal_id = proposal.id`
   - `exchange_sessions.status = 'meeting_agreed'`
   - `match_allocations.status = 'meeting_confirmed'`
3. **Temporary Live Location Sharing (Optional):**
   - Off by default. Either user may explicitly opt in for a short duration (e.g., 15–30 min, hard max 60 min) once `meeting_confirmed`.
   - Visible **only** to the paired `recipient_user_id`. Automatically expires (`expires_at`) and can be revoked immediately (`revoked_at`).

---

## Workflow I: Exchange Completion (Dual Independent Confirmation)

1. Users meet at the public location and independently execute their offline cash/UPI exchange outside LocalExchange.
2. **First Confirmation:** User 1 taps "Confirm Exchange Completed". Server checks eligibility and records `cash_provider_confirmed_at` (or `upi_provider_confirmed_at`). Allocation transitions to `'in_progress'` / session `'awaiting_dual_confirmation'`. **Amounts remain in `reserved_amount_paise`!**
3. **Second Confirmation:** User 2 independently taps "Confirm Exchange Completed". In an atomic transaction locking the allocation and both intents:
   - Allocation transitions to `'completed'` (`completed_at = now()`).
   - On both intents: `reserved_amount_paise -= allocated_amount_paise` and `completed_amount_paise += allocated_amount_paise`.
   - Intent status recalculates (`completed` if `completed_amount_paise = requested_amount_paise`, else `partially_allocated` or `active`).
   - Objective `reputation_events` rows are appended for both users.

---

## Workflow J: Cancellation, Expiry, Suspension & Disputes

| Trigger | Rule & State Transition | Monetary Capacity Effect |
|---|---|---|
| **Pre-completion cancellation by participant** | Allowed while `status IN ('reserved','meeting_proposed','meeting_confirmed')` and before dual confirmation. Transitions to `cancelled_by_cash_provider` or `cancelled_by_upi_provider`. | Atomic lock releases `reserved_amount_paise -= allocated_amount_paise` back to `remaining_amount_paise` on both intents. Objective cancellation event logged. |
| **Allocation reservation TTL expiry** | Background job (`expire-stale-allocations`) expires `reserved` / `meeting_proposed` allocations past `reservation_expires_at`, and abandoned `meeting_confirmed` allocations past `scheduled_meet_at + 4 hours` (never auto-expiring `in_progress` or `disputed`). | Atomic lock releases `reserved_amount_paise -= allocated_amount_paise` on both intents. |
| **One-sided confirmation timeout / conflict** | If User 1 confirms and User 2 does not within timeout (e.g., 2 hours) or denies, user opens a **Dispute** (`open_dispute`). | Allocation moves to `'disputed'`. **No automatic completion and no automatic release!** Reservation stays frozen until moderator resolves to `resolved_completed` or `resolved_cancelled`. |
| **User suspended during active allocation** | Account status set to `'suspended'`. Pre-confirmation allocations (`reserved`, `meeting_proposed`, `meeting_confirmed`) transition to `'cancelled_by_system'`; `in_progress` allocations (where one party confirmed) move to `'disputed'` for human review. Chat & calls disabled. | Pre-confirmation releases innocent counterparty's reserved capacity immediately; `in_progress` freezes capacity pending moderator resolution. |
| **User report (`user_reports`)** | Confidential allegation created (`status = 'submitted'`). | **Zero automatic reputation penalty or reservation change.** Reviewed by moderator. |
