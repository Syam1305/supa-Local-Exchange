# Database Architecture & Schema Design — LocalExchange

**Document Version:** 1.1 (Stage 0.1 Audited Baseline)  
**Database Engine:** Supabase PostgreSQL (15+) with PostGIS (`SRID 4326`)  
**Total Authoritative Tables:** **25 Tables** across 7 Domains (`3 + 2 + 3 + 3 + 5 + 5 + 4 = 25`)

---

## 1. Core Architectural & Monetary Principles

1. **Integer Paise Representation (`BIGINT`):** All monetary quantities use `BIGINT` in paise (`₹1 = 100 paise`, `₹5,000 = 500000 paise`). Floating-point types (`FLOAT`, `DOUBLE PRECISION`, `REAL`) are prohibited.
2. **Partial Allocation Invariant:** On `liquidity_intents`:
   - `requested_amount_paise > 0`
   - `reserved_amount_paise >= 0`
   - `completed_amount_paise >= 0`
   - `reserved_amount_paise + completed_amount_paise <= requested_amount_paise`
   - `remaining_amount_paise` is a generated stored column: `GENERATED ALWAYS AS (requested_amount_paise - reserved_amount_paise - completed_amount_paise) STORED`.
3. **Concurrency Strategy:** All allocation mutations lock affected `liquidity_intents` rows using `SELECT ... FROM public.liquidity_intents WHERE id IN (intent_a, intent_b) ORDER BY id ASC FOR UPDATE` inside a single PostgreSQL transaction, eliminating race conditions and lock-ordering deadlocks.
4. **Three-Tier Identity:**
   - `auth.users.id` (Supabase Auth UID — never exposed publicly; stores phone number exclusively)
   - `platform_users.id` (Internal UUID PK — referenced by all domain FKs)
   - `platform_users.public_id` (`LEX-XXXXXX`, e.g., `LEX-8F29K7` — permanent, non-credential public identifier)
5. **PostGIS Geography vs. Geometry:** LocalExchange uses **`GEOGRAPHY(Point, 4326)`** rather than `GEOMETRY`. `GEOGRAPHY` computes accurate great-circle (spheroidal) distances in meters natively via `ST_DWithin` without requiring regional UTM SRID projections across India, while still supporting GiST spatial indexing. PostGIS is not zero-cost: spatial indexes and `ST_DWithin` scans consume PostgreSQL RAM, disk, and CPU compute.

---

## 2. Authoritative 25-Table Inventory

| # | Domain | Table Name | Primary Key | Sensitivity | RLS |
|---|---|---|---|---|---|
| 1 | Identity | `platform_users` | `id` (UUID) | Restricted / Internal | Enabled |
| 2 | Identity | `user_profiles` | `user_id` (UUID) | Public-Safe / Internal | Enabled |
| 3 | Identity | `verification_records` | `id` (UUID) | Confidential | Enabled |
| 4 | Liquidity | `liquidity_intents` | `id` (UUID) | Mixed (Approx Geo) | Enabled |
| 5 | Liquidity | `intent_status_history` | `id` (UUID) | Internal Audit | Enabled |
| 6 | Matching | `match_requests` | `id` (UUID) | Participant-Private | Enabled |
| 7 | Matching | `match_allocations` | `id` (UUID) | Participant-Private | Enabled |
| 8 | Matching | `match_events` | `id` (UUID) | Participant-Private | Enabled |
| 9 | Coordination | `exchange_sessions` | `id` (UUID) | Participant-Private | Enabled |
| 10 | Coordination | `location_proposals` | `id` (UUID) | Participant-Private (Exact Venue) | Enabled |
| 11 | Coordination | `temporary_location_shares` | `id` (UUID) | Highly Sensitive (Live GPS) | Enabled |
| 12 | Communication | `conversations` | `id` (UUID) | Participant-Private | Enabled |
| 13 | Communication | `conversation_participants` | `(conversation_id, user_id)` | Participant-Private | Enabled |
| 14 | Communication | `messages` | `id` (UUID) | Confidential (Chat) | Enabled |
| 15 | Communication | `call_sessions` | `id` (UUID) | Participant-Private | Enabled |
| 16 | Communication | `call_participants` | `id` (UUID) | Participant-Private | Enabled |
| 17 | Trust & Safety | `reputation_events` | `id` (UUID) | Public-Aggregate / Audit | Enabled |
| 18 | Trust & Safety | `user_blocks` | `id` (UUID) | Private (Blocker-Only) | Enabled |
| 19 | Trust & Safety | `user_reports` | `id` (UUID) | Confidential (Admin/Reporter) | Enabled |
| 20 | Trust & Safety | `disputes` | `id` (UUID) | Confidential (Participants/Mod) | Enabled |
| 21 | Trust & Safety | `appeals` | `id` (UUID) | Confidential (Appellant/Mod) | Enabled |
| 22 | Notifications/Audit | `device_tokens` | `id` (UUID) | Secret/Private (FCM Token) | Enabled |
| 23 | Notifications/Audit | `notification_events` | `id` (UUID) | Private (Recipient) | Enabled |
| 24 | Notifications/Audit | `idempotency_keys` | `(user_id, operation_name, idempotency_key)` | Internal Server Control | Enabled |
| 25 | Notifications/Audit | `audit_logs` | `id` (UUID) | Restricted Security Audit | Enabled |

---

## 3. Detailed Table Specifications

### Domain 1: Identity

#### 1. `platform_users`
- **Purpose:** Canonical internal user identity mapping `auth.users` to internal UUIDs and permanent public `LEX-XXXXXX` IDs.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `auth_user_id` `UUID UNIQUE NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT`
  - `public_id` `VARCHAR(12) UNIQUE NOT NULL CHECK (public_id ~ '^LEX-[A-Z2-9]{6}$')`
  - `role` `TEXT NOT NULL DEFAULT 'user' CHECK (role IN ('user','moderator','admin'))`
  - `account_status` `TEXT NOT NULL DEFAULT 'active' CHECK (account_status IN ('active','suspended','banned','pending_deletion','deleted'))`
  - `suspension_reason` `TEXT NULL`
  - `suspended_until` `TIMESTAMPTZ NULL`
  - `deleted_at` `TIMESTAMPTZ NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Indexes:** `UNIQUE(auth_user_id)`, `UNIQUE(public_id)`, `INDEX(account_status)`.
- **Retention:** Retained in anonymized form if linked to financial-dispute/audit history; `auth_user_id` decoupled/purged upon completion of DPDP deletion workflow.

#### 2. `user_profiles`
- **Purpose:** Non-credential user profile and objective aggregate trust metrics. Never stores phone numbers or home addresses.
- **Columns:**
  - `user_id` `UUID PRIMARY KEY REFERENCES platform_users(id) ON DELETE CASCADE`
  - `display_name` `VARCHAR(40) NOT NULL DEFAULT ''`
  - `preferred_city` `VARCHAR(80) NOT NULL DEFAULT ''`
  - `preferred_language` `VARCHAR(16) NOT NULL DEFAULT 'en'`
  - `bio` `VARCHAR(200) NULL`
  - `profile_completed` `BOOLEAN NOT NULL DEFAULT false`
  - `basic_verification_status` `TEXT NOT NULL DEFAULT 'phone_verified' CHECK (basic_verification_status IN ('unverified','phone_verified'))`
  - `completed_exchanges_count` `INT NOT NULL DEFAULT 0 CHECK (completed_exchanges_count >= 0)`
  - `cancelled_allocations_count` `INT NOT NULL DEFAULT 0 CHECK (cancelled_allocations_count >= 0)`
  - `disputed_allocations_count` `INT NOT NULL DEFAULT 0 CHECK (disputed_allocations_count >= 0)`
  - `reliability_tier` `TEXT NOT NULL DEFAULT 'new' CHECK (reliability_tier IN ('new','established','trusted','restricted'))`
  - `terms_accepted_at` `TIMESTAMPTZ NULL`
  - `privacy_accepted_at` `TIMESTAMPTZ NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Indexes:** `INDEX(preferred_city) WHERE profile_completed = true`.
- **Retention:** Anonymized (`display_name = 'Deleted User'`, `bio = NULL`) upon account deletion.

#### 3. `verification_records`
- **Purpose:** Tracks verification events (Phone OTP in MVP; extensible for future approved checks).
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `user_id` `UUID NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE`
  - `verification_type` `TEXT NOT NULL CHECK (verification_type IN ('phone_otp'))`
  - `status` `TEXT NOT NULL CHECK (status IN ('pending','verified','expired','revoked'))`
  - `provider` `TEXT NOT NULL`
  - `verified_at` `TIMESTAMPTZ NULL`
  - `expires_at` `TIMESTAMPTZ NULL`
  - `metadata_jsonb` `JSONB NOT NULL DEFAULT '{}'::jsonb` (must never store raw OTPs or phone numbers)
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Indexes:** `INDEX(user_id, verification_type)`.

---

### Domain 2: Liquidity

#### 4. `liquidity_intents`
- **Purpose:** Core declaration of cash or UPI liquidity availability and partial-allocation capacity accounting.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `owner_user_id` `UUID NOT NULL REFERENCES platform_users(id) ON DELETE RESTRICT`
  - `have_type` `TEXT NOT NULL CHECK (have_type IN ('cash','upi'))`
  - `need_type` `TEXT NOT NULL CHECK (need_type IN ('cash','upi'))`
  - `requested_amount_paise` `BIGINT NOT NULL CHECK (requested_amount_paise >= 10000)` (min ₹100; max enforced by app/config subject to legal review)
  - `reserved_amount_paise` `BIGINT NOT NULL DEFAULT 0 CHECK (reserved_amount_paise >= 0)`
  - `completed_amount_paise` `BIGINT NOT NULL DEFAULT 0 CHECK (completed_amount_paise >= 0)`
  - `remaining_amount_paise` `BIGINT GENERATED ALWAYS AS (requested_amount_paise - reserved_amount_paise - completed_amount_paise) STORED`
  - `approx_location` `GEOGRAPHY(Point, 4326) NOT NULL` (fuzzed/grid-snapped centroid, never exact home coordinate)
  - `approx_geohash` `VARCHAR(12) NOT NULL`
  - `area_label` `VARCHAR(120) NOT NULL`
  - `discovery_radius_meters` `INT NOT NULL CHECK (discovery_radius_meters BETWEEN 500 AND 25000)`
  - `available_from` `TIMESTAMPTZ NOT NULL`
  - `available_until` `TIMESTAMPTZ NOT NULL`
  - `notes` `VARCHAR(280) NULL`
  - `status` `TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('draft','active','paused','partially_allocated','fully_allocated','completed','cancelled','expired'))`
  - `version` `INT NOT NULL DEFAULT 1`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Table Check Constraints:**
  - `CHECK (have_type <> need_type)`
  - `CHECK (reserved_amount_paise + completed_amount_paise <= requested_amount_paise)`
  - `CHECK (available_until > available_from)`
- **Indexes:**
  - `GIST (approx_location)` (partial index `WHERE status IN ('active','partially_allocated')`)
  - `INDEX (owner_user_id, status)`
  - `INDEX (have_type, status, available_until) WHERE remaining_amount_paise > 0`
- **Retention:** 180 days post-terminal state unless linked to an active/archived dispute; geospatial point generalized/nulled after retention window.

#### 5. `intent_status_history`
- **Purpose:** Append-only history of intent transitions and monetary capacity snapshots.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `intent_id` `UUID NOT NULL REFERENCES liquidity_intents(id) ON DELETE CASCADE`
  - `previous_status` `TEXT NULL`
  - `new_status` `TEXT NOT NULL`
  - `changed_by_user_id` `UUID NULL REFERENCES platform_users(id)`
  - `reason` `TEXT NULL`
  - `snapshot_requested_paise` `BIGINT NOT NULL`
  - `snapshot_reserved_paise` `BIGINT NOT NULL`
  - `snapshot_completed_paise` `BIGINT NOT NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Indexes:** `INDEX(intent_id, created_at DESC)`.

---

### Domain 3: Matching & Partial Allocation

#### 6. `match_requests`
- **Purpose:** Pre-reservation bilateral match proposal requiring explicit target acceptance.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `requester_user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `requester_intent_id` `UUID NOT NULL REFERENCES liquidity_intents(id)`
  - `target_user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `target_intent_id` `UUID NOT NULL REFERENCES liquidity_intents(id)`
  - `proposed_amount_paise` `BIGINT NOT NULL CHECK (proposed_amount_paise >= 10000)`
  - `status` `TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','declined','withdrawn','expired','converted_to_allocation'))`
  - `idempotency_key` `UUID NOT NULL`
  - `expires_at` `TIMESTAMPTZ NOT NULL`
  - `responded_at` `TIMESTAMPTZ NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Constraints & Indexes:**
  - `CHECK (requester_user_id <> target_user_id)`
  - `CHECK (requester_intent_id <> target_intent_id)`
  - `UNIQUE (requester_user_id, idempotency_key)`
  - `UNIQUE (requester_intent_id, target_intent_id) WHERE status = 'pending'` (prevents duplicate simultaneous pending spam between same intent pair)
  - `INDEX (target_user_id, status, expires_at)`

#### 7. `match_allocations`
- **Purpose:** Independent confirmed partial-allocation slice linking one cash-provider intent and one UPI-provider intent.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `match_request_id` `UUID UNIQUE NOT NULL REFERENCES match_requests(id)`
  - `cash_provider_intent_id` `UUID NOT NULL REFERENCES liquidity_intents(id)`
  - `upi_provider_intent_id` `UUID NOT NULL REFERENCES liquidity_intents(id)`
  - `cash_provider_user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `upi_provider_user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `allocated_amount_paise` `BIGINT NOT NULL CHECK (allocated_amount_paise >= 10000)`
  - `status` `TEXT NOT NULL DEFAULT 'reserved' CHECK (status IN ('reserved','meeting_proposed','meeting_confirmed','in_progress','completed','cancelled_by_cash_provider','cancelled_by_upi_provider','cancelled_by_system','expired','disputed','resolved_completed','resolved_cancelled'))`
  - `cash_provider_confirmed_at` `TIMESTAMPTZ NULL`
  - `upi_provider_confirmed_at` `TIMESTAMPTZ NULL`
  - `reserved_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `reservation_expires_at` `TIMESTAMPTZ NOT NULL`
  - `completed_at` `TIMESTAMPTZ NULL`
  - `cancelled_at` `TIMESTAMPTZ NULL`
  - `cancellation_reason` `TEXT NULL`
  - `idempotency_key` `UUID UNIQUE NOT NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Constraints & Indexes:**
  - `CHECK (cash_provider_user_id <> upi_provider_user_id)`
  - `CHECK (cash_provider_intent_id <> upi_provider_intent_id)`
  - `INDEX (cash_provider_intent_id, status)`
  - `INDEX (upi_provider_intent_id, status)`
  - `INDEX (status, reservation_expires_at) WHERE status IN ('reserved','meeting_proposed')`

#### 8. `match_events`
- **Purpose:** Immutable timeline of match request and allocation state transitions.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `match_request_id` `UUID NULL REFERENCES match_requests(id) ON DELETE CASCADE`
  - `allocation_id` `UUID NULL REFERENCES match_allocations(id) ON DELETE CASCADE`
  - `actor_user_id` `UUID NULL REFERENCES platform_users(id)`
  - `event_type` `TEXT NOT NULL`
  - `payload_jsonb` `JSONB NOT NULL DEFAULT '{}'::jsonb`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Constraint:** `CHECK (match_request_id IS NOT NULL OR allocation_id IS NOT NULL)`.

---

### Domain 4: Exchange Coordination & Location Sharing

#### 9. `exchange_sessions`
- **Purpose:** Coordination state container (1:1 with `match_allocations`) tracking agreed meeting location and dual-confirmation progress.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `allocation_id` `UUID UNIQUE NOT NULL REFERENCES match_allocations(id) ON DELETE CASCADE`
  - `status` `TEXT NOT NULL DEFAULT 'coordinating' CHECK (status IN ('coordinating','meeting_agreed','ready_to_meet','awaiting_dual_confirmation','completed','cancelled','disputed'))`
  - `agreed_location_proposal_id` `UUID NULL` (FK added after `location_proposals` creation)
  - `scheduled_meet_at` `TIMESTAMPTZ NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`

#### 10. `location_proposals`
- **Purpose:** Public meeting-point proposals requiring mutual approval before coordinate agreement.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `exchange_session_id` `UUID NOT NULL REFERENCES exchange_sessions(id) ON DELETE CASCADE`
  - `proposed_by_user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `place_name` `VARCHAR(160) NOT NULL`
  - `place_address` `VARCHAR(300) NOT NULL`
  - `google_place_id` `VARCHAR(128) NULL`
  - `exact_point` `GEOGRAPHY(Point, 4326) NOT NULL`
  - `proposed_meet_at` `TIMESTAMPTZ NOT NULL`
  - `is_public_place_attested` `BOOLEAN NOT NULL CHECK (is_public_place_attested = true)`
  - `status` `TEXT NOT NULL DEFAULT 'proposed' CHECK (status IN ('proposed','approved','rejected','superseded','withdrawn'))`
  - `responded_by_user_id` `UUID NULL REFERENCES platform_users(id)`
  - `responded_at` `TIMESTAMPTZ NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Indexes & Constraints:** `INDEX(exchange_session_id, status)`, `UNIQUE(exchange_session_id) WHERE status = 'approved'`.

#### 11. `temporary_location_shares`
- **Purpose:** Explicit-consent, auto-expiring, revocable live location sharing during an active confirmed meetup.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `exchange_session_id` `UUID NOT NULL REFERENCES exchange_sessions(id) ON DELETE CASCADE`
  - `sharer_user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `recipient_user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `current_point` `GEOGRAPHY(Point, 4326) NULL`
  - `accuracy_meters` `INT NULL CHECK (accuracy_meters >= 0)`
  - `consent_granted_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `expires_at` `TIMESTAMPTZ NOT NULL`
  - `revoked_at` `TIMESTAMPTZ NULL`
  - `status` `TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','expired','revoked'))`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Constraints:** `CHECK (sharer_user_id <> recipient_user_id)`, `CHECK (expires_at <= consent_granted_at + interval '60 minutes')`.
- **Retention:** Coordinate (`current_point`) purged/nulled immediately upon expiry/revocation or within 24 hours by cleanup job.

---

### Domain 5: Communication & Voice Calling

#### 12. `conversations`
- **Purpose:** Private text chat room bound 1:1 to a `match_allocations` record.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `allocation_id` `UUID UNIQUE NOT NULL REFERENCES match_allocations(id) ON DELETE CASCADE`
  - `status` `TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','read_only','closed','blocked'))`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`

#### 13. `conversation_participants`
- **Purpose:** Authoritative membership table governing chat RLS and Realtime authorization.
- **Columns:**
  - `conversation_id` `UUID NOT NULL REFERENCES conversations(id) ON DELETE CASCADE`
  - `user_id` `UUID NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE`
  - `joined_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `last_read_at` `TIMESTAMPTZ NULL`
  - `is_muted` `BOOLEAN NOT NULL DEFAULT false`
  - `PRIMARY KEY (conversation_id, user_id)`
- **Indexes:** `INDEX(user_id)`.

#### 14. `messages`
- **Purpose:** Text-only private coordination messages.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `conversation_id` `UUID NOT NULL REFERENCES conversations(id) ON DELETE CASCADE`
  - `sender_user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `body_text` `TEXT NOT NULL CHECK (char_length(body_text) BETWEEN 1 AND 2000)`
  - `client_message_id` `UUID NOT NULL`
  - `deleted_at` `TIMESTAMPTZ NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Constraints & Indexes:** `UNIQUE (conversation_id, sender_user_id, client_message_id)`, `INDEX (conversation_id, created_at DESC)`.
- **Retention:** Purged 90 days after allocation reaches terminal non-disputed state.

#### 15. `call_sessions`
- **Purpose:** Tracks LiveKit audio-only call lifecycle for an active allocation.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `allocation_id` `UUID NOT NULL REFERENCES match_allocations(id) ON DELETE CASCADE`
  - `conversation_id` `UUID NOT NULL REFERENCES conversations(id) ON DELETE CASCADE`
  - `livekit_room_name` `VARCHAR(128) UNIQUE NOT NULL`
  - `initiated_by_user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `status` `TEXT NOT NULL DEFAULT 'initiated' CHECK (status IN ('initiated','ringing','active','ended','failed','terminated_by_system'))`
  - `started_at` `TIMESTAMPTZ NULL`
  - `ended_at` `TIMESTAMPTZ NULL`
  - `duration_seconds` `INT NULL CHECK (duration_seconds >= 0)`
  - `end_reason` `TEXT NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Indexes:** `INDEX(allocation_id, created_at DESC)`.

#### 16. `call_participants`
- **Purpose:** Tracks authorized call participants, opaque LiveKit identities, and token expiration timestamps.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `call_session_id` `UUID NOT NULL REFERENCES call_sessions(id) ON DELETE CASCADE`
  - `user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `livekit_identity` `VARCHAR(64) NOT NULL` (uses `public_id` or opaque session handle, never phone number)
  - `token_issued_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `token_expires_at` `TIMESTAMPTZ NOT NULL`
  - `joined_at` `TIMESTAMPTZ NULL`
  - `left_at` `TIMESTAMPTZ NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Constraint:** `UNIQUE(call_session_id, user_id)`.

---

### Domain 6: Trust, Safety & Moderation

#### 17. `reputation_events`
- **Purpose:** Transparent, verifiable ledger of objective platform events affecting user reliability counts.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `user_id` `UUID NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE`
  - `allocation_id` `UUID NULL REFERENCES match_allocations(id)`
  - `event_type` `TEXT NOT NULL CHECK (event_type IN ('exchange_completed','post_reservation_cancellation','late_cancellation','moderation_confirmed_violation','appeal_reversal'))`
  - `is_verified_platform_event` `BOOLEAN NOT NULL DEFAULT true`
  - `delta_completed` `INT NOT NULL DEFAULT 0`
  - `delta_cancelled` `INT NOT NULL DEFAULT 0`
  - `delta_disputed` `INT NOT NULL DEFAULT 0`
  - `reversed_by_event_id` `UUID NULL REFERENCES reputation_events(id)`
  - `notes` `TEXT NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Indexes:** `INDEX(user_id, created_at DESC)`.

#### 18. `user_blocks`
- **Purpose:** Immediate bilateral interaction barrier between two users.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `blocker_user_id` `UUID NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE`
  - `blocked_user_id` `UUID NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE`
  - `reason` `VARCHAR(200) NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Constraints:** `CHECK (blocker_user_id <> blocked_user_id)`, `UNIQUE (blocker_user_id, blocked_user_id)`.

#### 19. `user_reports`
- **Purpose:** Confidential user-submitted allegations queued for human moderation (never auto-punitive).
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `reporter_user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `reported_user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `allocation_id` `UUID NULL REFERENCES match_allocations(id)`
  - `conversation_id` `UUID NULL REFERENCES conversations(id)`
  - `category` `TEXT NOT NULL CHECK (category IN ('no_show','harassment','suspected_fraud','unsafe_location','off_platform_solicitation','other'))`
  - `description` `TEXT NOT NULL CHECK (char_length(description) BETWEEN 10 AND 2000)`
  - `evidence_refs_jsonb` `JSONB NOT NULL DEFAULT '{}'::jsonb`
  - `status` `TEXT NOT NULL DEFAULT 'submitted' CHECK (status IN ('submitted','under_review','resolved_action_taken','resolved_dismissed','appealed'))`
  - `reviewed_by_admin_id` `UUID NULL REFERENCES platform_users(id)`
  - `resolution_notes` `TEXT NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Constraint:** `CHECK (reporter_user_id <> reported_user_id)`.

#### 20. `disputes`
- **Purpose:** Formal allocation disputes freezing reservation capacity until moderator resolution.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `allocation_id` `UUID UNIQUE NOT NULL REFERENCES match_allocations(id)`
  - `opened_by_user_id` `UUID NOT NULL REFERENCES platform_users(id)`
  - `reason_code` `TEXT NOT NULL CHECK (reason_code IN ('counterparty_unresponsive_after_confirmation','amount_mismatch','counterparty_no_show','safety_incident','other'))`
  - `description` `TEXT NOT NULL CHECK (char_length(description) BETWEEN 10 AND 2000)`
  - `status` `TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open','under_review','resolved_completed','resolved_cancelled','appealed','closed'))`
  - `resolution_summary` `TEXT NULL`
  - `resolved_by_admin_id` `UUID NULL REFERENCES platform_users(id)`
  - `resolved_at` `TIMESTAMPTZ NULL`
  - `appeal_notes` `TEXT NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`

#### 21. `appeals`
- **Purpose:** Structured appeal intake for suspensions, `user_reports` actions, `disputes` outcomes, or `reputation_events`.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `user_id` `UUID NOT NULL REFERENCES platform_users(id) ON DELETE RESTRICT`
  - `target_type` `TEXT NOT NULL CHECK (target_type IN ('suspension','user_report','dispute','reputation_event'))`
  - `target_id` `UUID NOT NULL`
  - `reason` `TEXT NOT NULL CHECK (char_length(trim(reason)) BETWEEN 10 AND 2000)`
  - `status` `TEXT NOT NULL DEFAULT 'submitted' CHECK (status IN ('submitted','under_review','upheld','overturned'))`
  - `reviewed_by_admin_id` `UUID NULL REFERENCES platform_users(id)`
  - `decision_notes` `TEXT NULL`
  - `reviewed_at` `TIMESTAMPTZ NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Indexes:** `INDEX(user_id, created_at DESC)`, `INDEX(status, created_at ASC)`.

---

### Domain 7: Notifications, Idempotency & Auditing

#### 22. `device_tokens`
- **Purpose:** Stores private FCM registration tokens per user device.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `user_id` `UUID NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE`
  - `fcm_token` `TEXT UNIQUE NOT NULL`
  - `platform` `TEXT NOT NULL CHECK (platform IN ('android','ios'))`
  - `device_label` `VARCHAR(80) NULL`
  - `is_active` `BOOLEAN NOT NULL DEFAULT true`
  - `last_seen_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
  - `updated_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Indexes:** `INDEX(user_id) WHERE is_active = true`.

#### 23. `notification_events`
- **Purpose:** Tracks notification dispatch state, deduplication keys, and in-app read status.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `recipient_user_id` `UUID NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE`
  - `event_type` `TEXT NOT NULL`
  - `title` `VARCHAR(120) NOT NULL`
  - `body` `VARCHAR(240) NOT NULL` (privacy-minimized; never contains exact addresses or raw amounts if avoidable on lock screen)
  - `payload_jsonb` `JSONB NOT NULL DEFAULT '{}'::jsonb`
  - `dedup_key` `TEXT UNIQUE NULL`
  - `delivery_status` `TEXT NOT NULL DEFAULT 'pending' CHECK (delivery_status IN ('pending','sent','failed','skipped_no_token'))`
  - `read_at` `TIMESTAMPTZ NULL`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Indexes:** `INDEX(recipient_user_id, created_at DESC)`.

#### 24. `idempotency_keys`
- **Purpose:** Guarantees replay-safe idempotency for all mutating RPCs (`create_liquidity_intent`, `create_match_request`, `respond_to_match_request`, `cancel_allocation`, `confirm_exchange_completion`, `open_dispute`).
- **Columns:**
  - `user_id` `UUID NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE`
  - `operation_name` `TEXT NOT NULL`
  - `idempotency_key` `UUID NOT NULL`
  - `request_hash` `TEXT NOT NULL`
  - `response_payload` `JSONB NULL`
  - `status` `TEXT NOT NULL DEFAULT 'in_progress' CHECK (status IN ('in_progress','completed','failed'))`
  - `expires_at` `TIMESTAMPTZ NOT NULL DEFAULT (now() + interval '24 hours')`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Constraints & Indexes:** `PRIMARY KEY (user_id, operation_name, idempotency_key)`, `INDEX(expires_at)`.
- **Retention:** Purged 24–72 hours after `expires_at` by cleanup sweep.

#### 25. `audit_logs`
- **Purpose:** Append-only security, monetary-capacity, call-token, and moderation audit log.
- **Columns:**
  - `id` `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
  - `actor_user_id` `UUID NULL REFERENCES platform_users(id)`
  - `actor_role` `TEXT NOT NULL`
  - `action` `TEXT NOT NULL`
  - `target_table` `TEXT NOT NULL`
  - `target_id` `UUID NULL`
  - `request_id` `UUID NULL`
  - `metadata_jsonb` `JSONB NOT NULL DEFAULT '{}'::jsonb`
  - `created_at` `TIMESTAMPTZ NOT NULL DEFAULT now()`
- **Indexes:** `INDEX(target_table, target_id)`, `INDEX(actor_user_id, created_at DESC)`.
- **Retention:** Minimum 1–3 years (subject to Indian legal/DPDP retention review).

---

## 4. Partial Allocation Mathematical & Concurrency Specification

1. **Invariant:** At commit of every transaction touching `liquidity_intents` or `match_allocations`:
   - `reserved_amount_paise = SUM(allocated_amount_paise)` across all `match_allocations` for that intent where `status IN ('reserved','meeting_proposed','meeting_confirmed','in_progress','disputed')`.
   - `completed_amount_paise = SUM(allocated_amount_paise)` across all `match_allocations` for that intent where `status IN ('completed','resolved_completed')`.
   - `reserved_amount_paise + completed_amount_paise <= requested_amount_paise`.
2. **Deadlock-Free Locking:** Whenever two intents (`intent_1`, `intent_2`) must be locked in `respond_to_match_request`, `cancel_allocation`, `confirm_exchange_completion`, or `expire_stale_allocations`, PostgreSQL acquires row locks in deterministic ascending UUID order:
   ```sql
   PERFORM id FROM public.liquidity_intents
   WHERE id IN (v_cash_intent_id, v_upi_intent_id)
   ORDER BY id ASC
   FOR UPDATE;
   ```
3. **Idempotency:** Every mutating RPC (`create_liquidity_intent`, `create_match_request`, `respond_to_match_request`, `confirm_exchange_completion`, `cancel_allocation`, `open_dispute`) requires a client-generated `idempotency_key` (`UUID`) persisted in `idempotency_keys` (`PRIMARY KEY (user_id, operation_name, idempotency_key)`) with `request_hash` verification, ensuring network retries never double-create, double-reserve, double-cancel, or double-complete.
