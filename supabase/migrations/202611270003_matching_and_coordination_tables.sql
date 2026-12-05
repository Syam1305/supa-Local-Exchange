-- Stage 2 Migration 0003: Domain 3 (Matching) & Domain 4 (Coordination)
-- Tables 6-11 of 25

-- ============================================================================
-- 6. match_requests
-- ============================================================================
CREATE TABLE public.match_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    requester_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    requester_intent_id UUID NOT NULL REFERENCES public.liquidity_intents(id) ON DELETE RESTRICT,
    target_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    target_intent_id UUID NOT NULL REFERENCES public.liquidity_intents(id) ON DELETE RESTRICT,
    proposed_amount_paise BIGINT NOT NULL CHECK (proposed_amount_paise >= 10000),
    status TEXT NOT NULL DEFAULT 'pending' CHECK (
        status IN ('pending', 'declined', 'withdrawn', 'expired', 'converted_to_allocation')
    ),
    idempotency_key UUID NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    responded_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_match_requests_distinct_users CHECK (requester_user_id <> target_user_id),
    CONSTRAINT chk_match_requests_distinct_intents CHECK (requester_intent_id <> target_intent_id),
    CONSTRAINT uq_match_requests_requester_idempotency UNIQUE (requester_user_id, idempotency_key)
);

CREATE UNIQUE INDEX uq_match_requests_pending_pair
    ON public.match_requests (requester_intent_id, target_intent_id)
    WHERE status = 'pending';

CREATE INDEX idx_match_requests_target_status_exp
    ON public.match_requests (target_user_id, status, expires_at);

-- ============================================================================
-- 7. match_allocations
-- ============================================================================
CREATE TABLE public.match_allocations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    match_request_id UUID NOT NULL UNIQUE REFERENCES public.match_requests(id) ON DELETE RESTRICT,
    cash_provider_intent_id UUID NOT NULL REFERENCES public.liquidity_intents(id) ON DELETE RESTRICT,
    upi_provider_intent_id UUID NOT NULL REFERENCES public.liquidity_intents(id) ON DELETE RESTRICT,
    cash_provider_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    upi_provider_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    allocated_amount_paise BIGINT NOT NULL CHECK (allocated_amount_paise >= 10000),
    status TEXT NOT NULL DEFAULT 'reserved' CHECK (
        status IN (
            'reserved',
            'meeting_proposed',
            'meeting_confirmed',
            'in_progress',
            'completed',
            'cancelled_by_cash_provider',
            'cancelled_by_upi_provider',
            'cancelled_by_system',
            'expired',
            'disputed',
            'resolved_completed',
            'resolved_cancelled'
        )
    ),
    cash_provider_confirmed_at TIMESTAMPTZ NULL,
    upi_provider_confirmed_at TIMESTAMPTZ NULL,
    reserved_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    reservation_expires_at TIMESTAMPTZ NOT NULL,
    completed_at TIMESTAMPTZ NULL,
    cancelled_at TIMESTAMPTZ NULL,
    cancellation_reason TEXT NULL,
    idempotency_key UUID NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_match_allocations_distinct_users CHECK (
        cash_provider_user_id <> upi_provider_user_id
    ),
    CONSTRAINT chk_match_allocations_distinct_intents CHECK (
        cash_provider_intent_id <> upi_provider_intent_id
    )
);

CREATE INDEX idx_match_allocations_cash_intent_status
    ON public.match_allocations (cash_provider_intent_id, status);

CREATE INDEX idx_match_allocations_upi_intent_status
    ON public.match_allocations (upi_provider_intent_id, status);

CREATE INDEX idx_match_allocations_expiry_sweep
    ON public.match_allocations (status, reservation_expires_at)
    WHERE status IN ('reserved', 'meeting_proposed', 'meeting_confirmed');

-- ============================================================================
-- 8. match_events
-- ============================================================================
CREATE TABLE public.match_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    match_request_id UUID NULL REFERENCES public.match_requests(id) ON DELETE CASCADE,
    allocation_id UUID NULL REFERENCES public.match_allocations(id) ON DELETE CASCADE,
    actor_user_id UUID NULL REFERENCES public.platform_users(id) ON DELETE SET NULL,
    event_type TEXT NOT NULL,
    payload_jsonb JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_match_events_target_present CHECK (
        match_request_id IS NOT NULL OR allocation_id IS NOT NULL
    )
);

CREATE INDEX idx_match_events_allocation_created
    ON public.match_events (allocation_id, created_at DESC);

-- ============================================================================
-- 9. exchange_sessions
-- ============================================================================
CREATE TABLE public.exchange_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    allocation_id UUID NOT NULL UNIQUE REFERENCES public.match_allocations(id) ON DELETE CASCADE,
    status TEXT NOT NULL DEFAULT 'coordinating' CHECK (
        status IN (
            'coordinating',
            'meeting_agreed',
            'ready_to_meet',
            'awaiting_dual_confirmation',
            'completed',
            'cancelled',
            'disputed'
        )
    ),
    agreed_location_proposal_id UUID NULL,
    scheduled_meet_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================================================
-- 10. location_proposals
-- ============================================================================
CREATE TABLE public.location_proposals (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    exchange_session_id UUID NOT NULL REFERENCES public.exchange_sessions(id) ON DELETE CASCADE,
    proposed_by_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    place_name VARCHAR(160) NOT NULL,
    place_address VARCHAR(300) NOT NULL,
    google_place_id VARCHAR(128) NULL,
    exact_point extensions.geography(Point, 4326) NOT NULL,
    proposed_meet_at TIMESTAMPTZ NOT NULL,
    is_public_place_attested BOOLEAN NOT NULL CHECK (is_public_place_attested = true),
    status TEXT NOT NULL DEFAULT 'proposed' CHECK (
        status IN ('proposed', 'approved', 'rejected', 'superseded', 'withdrawn')
    ),
    responded_by_user_id UUID NULL REFERENCES public.platform_users(id) ON DELETE SET NULL,
    responded_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_location_proposals_session_status
    ON public.location_proposals (exchange_session_id, status);

CREATE UNIQUE INDEX uq_location_proposals_one_approved_per_session
    ON public.location_proposals (exchange_session_id)
    WHERE status = 'approved';

ALTER TABLE public.exchange_sessions
    ADD CONSTRAINT fk_exchange_sessions_agreed_proposal
    FOREIGN KEY (agreed_location_proposal_id)
    REFERENCES public.location_proposals(id)
    ON DELETE SET NULL
    DEFERRABLE INITIALLY DEFERRED;

-- ============================================================================
-- 11. temporary_location_shares
-- ============================================================================
CREATE TABLE public.temporary_location_shares (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    exchange_session_id UUID NOT NULL REFERENCES public.exchange_sessions(id) ON DELETE CASCADE,
    sharer_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    recipient_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    current_point extensions.geography(Point, 4326) NULL,
    accuracy_meters INT NULL CHECK (accuracy_meters IS NULL OR accuracy_meters >= 0),
    consent_granted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at TIMESTAMPTZ NOT NULL,
    revoked_at TIMESTAMPTZ NULL,
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'expired', 'revoked')),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_temp_loc_distinct_users CHECK (sharer_user_id <> recipient_user_id),
    CONSTRAINT chk_temp_loc_max_ttl CHECK (
        expires_at <= consent_granted_at + interval '60 minutes'
    )
);

CREATE INDEX idx_temp_location_shares_session_status
    ON public.temporary_location_shares (exchange_session_id, status);
