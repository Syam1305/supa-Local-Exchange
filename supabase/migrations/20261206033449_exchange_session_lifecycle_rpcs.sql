-- Stage 4.7 Migration: Exchange Session Lifecycle, Location Proposals & Dual Confirmation
-- Completes the non-custodial allocation coordination workflow:
--   RESERVED -> MEETING_PROPOSED -> MEETING_CONFIRMED -> IN_PROGRESS -> COMPLETED
-- Plus synchronized cancellation, 4-hour post-meetup abandonment expiry,
-- concurrency-safe proposal uniqueness, RLS confidentiality hardening, and
-- objective reputation/tier updates on dual-confirmed completion.

-- ============================================================================
-- 1. Concurrency Protection Index & Location Proposal RLS Hardening
-- ============================================================================
CREATE UNIQUE INDEX IF NOT EXISTS uq_location_proposals_one_open_per_session
    ON public.location_proposals (exchange_session_id)
    WHERE status = 'proposed';

-- Tighten direct PostgREST SELECT visibility on `location_proposals`:
-- exact public-venue coordinates are visible to the two session participants
-- only for open/approved proposals on active, completed, or disputed allocations
-- (or to moderators/admins), never after cancellation/expiry/rejection.
DROP POLICY IF EXISTS location_proposals_select_participants_or_mod
    ON public.location_proposals;

CREATE POLICY location_proposals_select_participants_or_mod
    ON public.location_proposals FOR SELECT TO authenticated
    USING (
        public.is_moderator_or_admin()
        OR (
            public.is_exchange_session_participant(exchange_session_id)
            AND status IN ('proposed', 'approved')
            AND EXISTS (
                SELECT 1
                FROM public.exchange_sessions AS es
                JOIN public.match_allocations AS ma ON ma.id = es.allocation_id
                WHERE es.id = location_proposals.exchange_session_id
                  AND ma.status IN (
                      'reserved',
                      'meeting_proposed',
                      'meeting_confirmed',
                      'in_progress',
                      'completed',
                      'resolved_completed',
                      'disputed'
                  )
            )
        )
    );

-- ============================================================================
-- 2. Backfill Missing Exchange Sessions for Existing Allocations (Idempotent)
-- ============================================================================
INSERT INTO public.exchange_sessions (allocation_id, status)
SELECT
    ma.id,
    CASE
        WHEN ma.status = 'meeting_confirmed' THEN 'meeting_agreed'
        WHEN ma.status = 'in_progress' THEN 'awaiting_dual_confirmation'
        WHEN ma.status IN ('completed', 'resolved_completed') THEN 'completed'
        WHEN ma.status = 'disputed' THEN 'disputed'
        WHEN ma.status IN ('expired', 'resolved_cancelled')
             OR ma.status LIKE 'cancelled_%' THEN 'cancelled'
        ELSE 'coordinating'
    END
FROM public.match_allocations AS ma
ON CONFLICT (allocation_id) DO NOTHING;

-- ============================================================================
-- 3. Internal Helpers: Reliability Tier & Intent Status Recalculation
-- ============================================================================
CREATE OR REPLACE FUNCTION public._recalculate_reliability_tier(
    p_completed_count INT,
    p_cancelled_count INT,
    p_disputed_count INT,
    p_current_tier TEXT
)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT CASE
        WHEN p_current_tier = 'restricted' THEN 'restricted'
        WHEN p_completed_count >= 10
             AND p_disputed_count = 0
             AND p_cancelled_count <= GREATEST(1, p_completed_count / 5)
            THEN 'trusted'
        WHEN p_completed_count >= 3
             AND p_disputed_count <= 1
             AND p_cancelled_count <= GREATEST(1, p_completed_count / 3)
            THEN 'established'
        ELSE 'new'
    END;
$$;

REVOKE ALL ON FUNCTION public._recalculate_reliability_tier(INT, INT, INT, TEXT)
    FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public._compute_intent_status_after_release(
    p_current_status TEXT,
    p_requested_paise BIGINT,
    p_new_reserved_paise BIGINT,
    p_completed_paise BIGINT,
    p_available_until TIMESTAMPTZ
)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT CASE
        WHEN p_current_status IN ('cancelled', 'completed', 'expired') THEN
            p_current_status
        WHEN p_completed_paise >= p_requested_paise THEN
            'completed'
        WHEN p_current_status = 'paused' THEN
            'paused'
        WHEN p_available_until <= pg_catalog.now()
             AND p_new_reserved_paise = 0 THEN
            'expired'
        WHEN (p_new_reserved_paise + p_completed_paise) >= p_requested_paise THEN
            'fully_allocated'
        WHEN (p_new_reserved_paise + p_completed_paise) > 0 THEN
            'partially_allocated'
        ELSE
            'active'
    END;
$$;

REVOKE ALL ON FUNCTION public._compute_intent_status_after_release(TEXT, BIGINT, BIGINT, BIGINT, TIMESTAMPTZ)
    FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 4. Updated Viewer-Scoped Payload Helper (Includes Session, Proposals & Confirms)
-- ============================================================================
CREATE OR REPLACE FUNCTION public._build_my_match_request_payload(
    p_request_id UUID,
    p_viewer_user_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT pg_catalog.jsonb_build_object(
        'id', mr.id,
        'viewer_role', CASE
            WHEN mr.requester_user_id = p_viewer_user_id THEN 'requester'
            ELSE 'target'
        END,
        'requester_intent_id', mr.requester_intent_id,
        'target_intent_id', mr.target_intent_id,
        'proposed_amount_paise', mr.proposed_amount_paise,
        'status', mr.status,
        'expires_at', mr.expires_at,
        'responded_at', mr.responded_at,
        'created_at', mr.created_at,
        'updated_at', mr.updated_at,
        'requester_have_type', ri.have_type,
        'requester_need_type', ri.need_type,
        'requester_area_label', ri.area_label,
        'target_have_type', ti.have_type,
        'target_need_type', ti.need_type,
        'target_area_label', ti.area_label,
        'counterparty_public_id', cp_pu.public_id,
        'counterparty_display_name', cp_up.display_name,
        'counterparty_preferred_city', cp_up.preferred_city,
        'counterparty_reliability_tier', cp_up.reliability_tier,
        'counterparty_completed_exchanges', cp_up.completed_exchanges_count,
        'allocation', CASE
            WHEN ma.id IS NULL THEN NULL
            ELSE pg_catalog.jsonb_build_object(
                'id', ma.id,
                'allocated_amount_paise', ma.allocated_amount_paise,
                'status', ma.status,
                'cash_provider_intent_id', ma.cash_provider_intent_id,
                'upi_provider_intent_id', ma.upi_provider_intent_id,
                'viewer_is_cash_provider', (ma.cash_provider_user_id = p_viewer_user_id),
                'reserved_at', ma.reserved_at,
                'reservation_expires_at', ma.reservation_expires_at,
                'completed_at', ma.completed_at,
                'cancelled_at', ma.cancelled_at,
                'cancellation_reason', ma.cancellation_reason,
                'cash_provider_confirmed_at', ma.cash_provider_confirmed_at,
                'upi_provider_confirmed_at', ma.upi_provider_confirmed_at,
                'my_confirmed_at', CASE
                    WHEN ma.cash_provider_user_id = p_viewer_user_id THEN ma.cash_provider_confirmed_at
                    ELSE ma.upi_provider_confirmed_at
                END,
                'peer_confirmed_at', CASE
                    WHEN ma.cash_provider_user_id = p_viewer_user_id THEN ma.upi_provider_confirmed_at
                    ELSE ma.cash_provider_confirmed_at
                END,
                'viewer_has_confirmed', CASE
                    WHEN ma.cash_provider_user_id = p_viewer_user_id THEN (ma.cash_provider_confirmed_at IS NOT NULL)
                    ELSE (ma.upi_provider_confirmed_at IS NOT NULL)
                END,
                'peer_has_confirmed', CASE
                    WHEN ma.cash_provider_user_id = p_viewer_user_id THEN (ma.upi_provider_confirmed_at IS NOT NULL)
                    ELSE (ma.cash_provider_confirmed_at IS NOT NULL)
                END,
                'exchange_session', CASE
                    WHEN es.id IS NULL THEN NULL
                    ELSE pg_catalog.jsonb_build_object(
                        'id', es.id,
                        'status', es.status,
                        'agreed_location_proposal_id', es.agreed_location_proposal_id,
                        'scheduled_meet_at', es.scheduled_meet_at,
                        'created_at', es.created_at,
                        'updated_at', es.updated_at
                    )
                END,
                'location_proposals', CASE
                    WHEN es.id IS NULL THEN '[]'::jsonb
                    ELSE COALESCE(
                        (
                            SELECT pg_catalog.jsonb_agg(
                                pg_catalog.jsonb_build_object(
                                    'id', lp.id,
                                    'proposed_by_me', (lp.proposed_by_user_id = p_viewer_user_id),
                                    'place_name', lp.place_name,
                                    'place_address', CASE
                                        WHEN lp.status IN ('proposed', 'approved')
                                             AND ma.status IN (
                                                 'reserved', 'meeting_proposed', 'meeting_confirmed',
                                                 'in_progress', 'completed', 'resolved_completed', 'disputed'
                                             )
                                        THEN lp.place_address
                                        ELSE NULL
                                    END,
                                    'google_place_id', CASE
                                        WHEN lp.status IN ('proposed', 'approved')
                                             AND ma.status IN (
                                                 'reserved', 'meeting_proposed', 'meeting_confirmed',
                                                 'in_progress', 'completed', 'resolved_completed', 'disputed'
                                             )
                                        THEN lp.google_place_id
                                        ELSE NULL
                                    END,
                                    'exact_lat', CASE
                                        WHEN lp.status IN ('proposed', 'approved')
                                             AND ma.status IN (
                                                 'reserved', 'meeting_proposed', 'meeting_confirmed',
                                                 'in_progress', 'completed', 'resolved_completed', 'disputed'
                                             )
                                        THEN extensions.ST_Y(lp.exact_point::extensions.geometry)
                                        ELSE NULL
                                    END,
                                    'exact_lng', CASE
                                        WHEN lp.status IN ('proposed', 'approved')
                                             AND ma.status IN (
                                                 'reserved', 'meeting_proposed', 'meeting_confirmed',
                                                 'in_progress', 'completed', 'resolved_completed', 'disputed'
                                             )
                                        THEN extensions.ST_X(lp.exact_point::extensions.geometry)
                                        ELSE NULL
                                    END,
                                    'proposed_meet_at', lp.proposed_meet_at,
                                    'is_public_place_attested', lp.is_public_place_attested,
                                    'status', lp.status,
                                    'responded_by_me', CASE
                                        WHEN lp.responded_by_user_id IS NULL THEN NULL
                                        ELSE (lp.responded_by_user_id = p_viewer_user_id)
                                    END,
                                    'responded_at', lp.responded_at,
                                    'created_at', lp.created_at
                                )
                                ORDER BY lp.created_at DESC
                            )
                            FROM public.location_proposals AS lp
                            WHERE lp.exchange_session_id = es.id
                        ),
                        '[]'::jsonb
                    )
                END
            )
        END,
        'events', COALESCE(
            (
                SELECT pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object(
                        'id', me.id,
                        'event_type', me.event_type,
                        'actor_is_me', (me.actor_user_id = p_viewer_user_id),
                        'payload', me.payload_jsonb,
                        'created_at', me.created_at
                    )
                    ORDER BY me.created_at DESC
                )
                FROM public.match_events AS me
                WHERE me.match_request_id = mr.id
                   OR (ma.id IS NOT NULL AND me.allocation_id = ma.id)
            ),
            '[]'::jsonb
        )
    )
    FROM public.match_requests AS mr
    JOIN public.liquidity_intents AS ri ON ri.id = mr.requester_intent_id
    JOIN public.liquidity_intents AS ti ON ti.id = mr.target_intent_id
    JOIN public.platform_users AS cp_pu ON cp_pu.id = CASE
        WHEN mr.requester_user_id = p_viewer_user_id THEN mr.target_user_id
        ELSE mr.requester_user_id
    END
    JOIN public.user_profiles AS cp_up ON cp_up.user_id = cp_pu.id
    LEFT JOIN public.match_allocations AS ma ON ma.match_request_id = mr.id
    LEFT JOIN public.exchange_sessions AS es ON es.allocation_id = ma.id
    WHERE mr.id = p_request_id
      AND p_viewer_user_id IN (mr.requester_user_id, mr.target_user_id);
$$;

REVOKE ALL ON FUNCTION public._build_my_match_request_payload(UUID, UUID)
    FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 5. Updated respond_to_match_request (Provisions exchange_sessions on accept)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.respond_to_match_request(
    p_match_request_id UUID,
    p_action TEXT,
    p_idempotency_key UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_action TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_action, '')));
    v_idem_key UUID := COALESCE(p_idempotency_key, gen_random_uuid());
    v_request_hash TEXT;
    v_existing_idem RECORD;
    v_mr public.match_requests%ROWTYPE;
    v_req_intent public.liquidity_intents%ROWTYPE;
    v_tgt_intent public.liquidity_intents%ROWTYPE;
    v_row RECORD;
    v_req_owner_status TEXT;
    v_tgt_owner_status TEXT;
    v_req_new_reserved BIGINT;
    v_tgt_new_reserved BIGINT;
    v_req_new_status TEXT;
    v_tgt_new_status TEXT;
    v_cash_intent_id UUID;
    v_upi_intent_id UUID;
    v_cash_user_id UUID;
    v_upi_user_id UUID;
    v_reservation_expires_at TIMESTAMPTZ;
    v_allocation_id UUID;
    v_notify_user_id UUID;
    v_response JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_caller_user_id, v_caller_status, v_caller_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_caller_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Provision user identity first'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF v_action NOT IN ('accept', 'decline', 'withdraw') THEN
        RAISE EXCEPTION 'INVALID_ACTION: Action must be accept, decline, or withdraw'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(v_caller_user_id::text || ':respond_mr:' || p_idempotency_key::text, 0)
        );

        v_request_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_match_request_id::text, v_action)
        );

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_caller_user_id
          AND ik.operation_name = 'respond_to_match_request'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different action'
                    USING ERRCODE = '23505';
            END IF;
            IF v_existing_idem.status = 'completed' AND v_existing_idem.response_payload IS NOT NULL THEN
                RETURN public._build_my_match_request_payload(p_match_request_id, v_caller_user_id);
            END IF;
        END IF;
    END IF;

    SELECT *
    INTO v_mr
    FROM public.match_requests AS mr
    WHERE mr.id = p_match_request_id
      AND v_caller_user_id IN (mr.requester_user_id, mr.target_user_id)
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'REQUEST_NOT_FOUND: Match request not found for caller'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_action IN ('accept', 'decline') AND v_mr.target_user_id <> v_caller_user_id THEN
        RAISE EXCEPTION 'UNAUTHORIZED_ACTION: Only the request recipient can accept or decline'
            USING ERRCODE = '42501';
    END IF;

    IF v_action = 'withdraw' AND v_mr.requester_user_id <> v_caller_user_id THEN
        RAISE EXCEPTION 'UNAUTHORIZED_ACTION: Only the requester can withdraw a pending request'
            USING ERRCODE = '42501';
    END IF;

    IF v_mr.status <> 'pending' THEN
        RAISE EXCEPTION 'REQUEST_NOT_PENDING: Match request is already %', v_mr.status
            USING ERRCODE = '55000';
    END IF;

    IF v_mr.expires_at <= pg_catalog.now() THEN
        RAISE EXCEPTION 'REQUEST_EXPIRED: Match request has expired'
            USING ERRCODE = '55000';
    END IF;

    IF v_action IN ('decline', 'withdraw') THEN
        UPDATE public.match_requests
        SET status = CASE WHEN v_action = 'decline' THEN 'declined' ELSE 'withdrawn' END,
            responded_at = pg_catalog.now()
        WHERE id = v_mr.id;

        INSERT INTO public.match_events (
            match_request_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_mr.id,
            v_caller_user_id,
            CASE WHEN v_action = 'decline' THEN 'match_request.declined' ELSE 'match_request.withdrawn' END,
            pg_catalog.jsonb_build_object('action', v_action)
        );

        v_notify_user_id := CASE
            WHEN v_action = 'decline' THEN v_mr.requester_user_id
            ELSE v_mr.target_user_id
        END;

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb
        ) VALUES (
            v_notify_user_id,
            CASE WHEN v_action = 'decline' THEN 'match_request_declined' ELSE 'match_request_withdrawn' END,
            CASE WHEN v_action = 'decline' THEN 'Match Request Declined' ELSE 'Match Request Withdrawn' END,
            CASE WHEN v_action = 'decline' THEN 'The peer declined your match request.' ELSE 'The peer withdrew their match request.' END,
            pg_catalog.jsonb_build_object('match_request_id', v_mr.id)
        );

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            v_caller_user_id,
            v_caller_role,
            CASE WHEN v_action = 'decline' THEN 'match_request.declined' ELSE 'match_request.withdrawn' END,
            'match_requests',
            v_mr.id,
            pg_catalog.jsonb_build_object('action', v_action)
        );
    ELSE
        FOR v_row IN
            SELECT *
            FROM public.liquidity_intents AS li
            WHERE li.id IN (v_mr.requester_intent_id, v_mr.target_intent_id)
            ORDER BY li.id ASC
            FOR UPDATE
        LOOP
            IF v_row.id = v_mr.requester_intent_id THEN
                v_req_intent := v_row;
            ELSIF v_row.id = v_mr.target_intent_id THEN
                v_tgt_intent := v_row;
            END IF;
        END LOOP;

        IF v_req_intent.id IS NULL OR v_tgt_intent.id IS NULL THEN
            RAISE EXCEPTION 'INTENT_NOT_FOUND: Underlying liquidity intent missing'
                USING ERRCODE = 'P0002';
        END IF;

        IF v_req_intent.owner_user_id = v_tgt_intent.owner_user_id THEN
            RAISE EXCEPTION 'SELF_MATCH_NOT_ALLOWED: Cannot allocate against your own intent'
                USING ERRCODE = '22023';
        END IF;

        SELECT account_status INTO v_req_owner_status
        FROM public.platform_users WHERE id = v_req_intent.owner_user_id;
        SELECT account_status INTO v_tgt_owner_status
        FROM public.platform_users WHERE id = v_tgt_intent.owner_user_id;

        IF v_req_owner_status <> 'active' OR v_tgt_owner_status <> 'active' THEN
            RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Both users must be active'
                USING ERRCODE = '55000';
        END IF;

        IF public.is_blocked_pair(v_req_intent.owner_user_id, v_tgt_intent.owner_user_id) THEN
            RAISE EXCEPTION 'USER_BLOCKED: Cannot accept request between blocked users'
                USING ERRCODE = '42501';
        END IF;

        IF v_req_intent.have_type = v_tgt_intent.have_type
           OR v_req_intent.need_type <> v_tgt_intent.have_type
           OR v_tgt_intent.need_type <> v_req_intent.have_type THEN
            RAISE EXCEPTION 'INCOMPATIBLE_INTENTS: Intents no longer have opposite Cash <-> UPI directions'
                USING ERRCODE = '22023';
        END IF;

        IF v_req_intent.status NOT IN ('active', 'partially_allocated')
           OR v_tgt_intent.status NOT IN ('active', 'partially_allocated')
           OR v_req_intent.available_until <= pg_catalog.now()
           OR v_tgt_intent.available_until <= pg_catalog.now() THEN
            RAISE EXCEPTION 'INTENT_NOT_ELIGIBLE: Both intents must remain active/partially allocated and unexpired'
                USING ERRCODE = '55000';
        END IF;

        IF v_mr.proposed_amount_paise > LEAST(v_req_intent.remaining_amount_paise, v_tgt_intent.remaining_amount_paise) THEN
            RAISE EXCEPTION 'INSUFFICIENT_REMAINING_LIQUIDITY: Remaining capacity on one or both intents is too low'
                USING ERRCODE = '55000';
        END IF;

        v_req_new_reserved := v_req_intent.reserved_amount_paise + v_mr.proposed_amount_paise;
        v_tgt_new_reserved := v_tgt_intent.reserved_amount_paise + v_mr.proposed_amount_paise;

        v_req_new_status := CASE
            WHEN (v_req_new_reserved + v_req_intent.completed_amount_paise) = v_req_intent.requested_amount_paise
                THEN 'fully_allocated'
            ELSE 'partially_allocated'
        END;
        v_tgt_new_status := CASE
            WHEN (v_tgt_new_reserved + v_tgt_intent.completed_amount_paise) = v_tgt_intent.requested_amount_paise
                THEN 'fully_allocated'
            ELSE 'partially_allocated'
        END;

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_req_new_reserved,
            status = v_req_new_status,
            version = v_req_intent.version + 1
        WHERE id = v_req_intent.id;

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_tgt_new_reserved,
            status = v_tgt_new_status,
            version = v_tgt_intent.version + 1
        WHERE id = v_tgt_intent.id;

        INSERT INTO public.intent_status_history (
            intent_id, previous_status, new_status, changed_by_user_id, reason,
            snapshot_requested_paise, snapshot_reserved_paise, snapshot_completed_paise
        ) VALUES
        (
            v_req_intent.id, v_req_intent.status, v_req_new_status, v_caller_user_id,
            'Capacity reserved via match allocation',
            v_req_intent.requested_amount_paise, v_req_new_reserved, v_req_intent.completed_amount_paise
        ),
        (
            v_tgt_intent.id, v_tgt_intent.status, v_tgt_new_status, v_caller_user_id,
            'Capacity reserved via match allocation',
            v_tgt_intent.requested_amount_paise, v_tgt_new_reserved, v_tgt_intent.completed_amount_paise
        );

        UPDATE public.match_requests
        SET status = 'converted_to_allocation',
            responded_at = pg_catalog.now()
        WHERE id = v_mr.id;

        IF v_req_intent.have_type = 'cash' THEN
            v_cash_intent_id := v_req_intent.id;
            v_cash_user_id := v_req_intent.owner_user_id;
            v_upi_intent_id := v_tgt_intent.id;
            v_upi_user_id := v_tgt_intent.owner_user_id;
        ELSE
            v_cash_intent_id := v_tgt_intent.id;
            v_cash_user_id := v_tgt_intent.owner_user_id;
            v_upi_intent_id := v_req_intent.id;
            v_upi_user_id := v_req_intent.owner_user_id;
        END IF;

        v_reservation_expires_at := LEAST(
            pg_catalog.now() + interval '2 hours',
            v_req_intent.available_until,
            v_tgt_intent.available_until
        );

        INSERT INTO public.match_allocations (
            match_request_id,
            cash_provider_intent_id,
            upi_provider_intent_id,
            cash_provider_user_id,
            upi_provider_user_id,
            allocated_amount_paise,
            status,
            reservation_expires_at,
            idempotency_key
        )
        VALUES (
            v_mr.id,
            v_cash_intent_id,
            v_upi_intent_id,
            v_cash_user_id,
            v_upi_user_id,
            v_mr.proposed_amount_paise,
            'reserved',
            v_reservation_expires_at,
            v_idem_key
        )
        RETURNING id INTO v_allocation_id;

        INSERT INTO public.exchange_sessions (allocation_id, status)
        VALUES (v_allocation_id, 'coordinating')
        ON CONFLICT (allocation_id) DO NOTHING;

        INSERT INTO public.match_events (
            match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_mr.id,
            v_allocation_id,
            v_caller_user_id,
            'allocation.reserved',
            pg_catalog.jsonb_build_object(
                'allocated_amount_paise', v_mr.proposed_amount_paise,
                'reservation_expires_at', v_reservation_expires_at
            )
        );

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb
        ) VALUES (
            v_mr.requester_user_id,
            'match_request_accepted',
            'Match Request Accepted',
            'Your match request was accepted and capacity has been reserved.',
            pg_catalog.jsonb_build_object(
                'match_request_id', v_mr.id,
                'allocation_id', v_allocation_id,
                'allocated_amount_paise', v_mr.proposed_amount_paise
            )
        );

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            v_caller_user_id,
            v_caller_role,
            'allocation.reserved',
            'match_allocations',
            v_allocation_id,
            pg_catalog.jsonb_build_object(
                'match_request_id', v_mr.id,
                'allocated_amount_paise', v_mr.proposed_amount_paise
            )
        );
    END IF;

    v_response := public._build_my_match_request_payload(v_mr.id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        INSERT INTO public.idempotency_keys (
            user_id, operation_name, idempotency_key, request_hash, response_payload, status
        ) VALUES (
            v_caller_user_id, 'respond_to_match_request', p_idempotency_key, v_request_hash, v_response, 'completed'
        )
        ON CONFLICT (user_id, operation_name, idempotency_key) DO UPDATE
        SET response_payload = EXCLUDED.response_payload,
            status = 'completed';
    END IF;

    RETURN v_response;
END;
$$;

REVOKE ALL ON FUNCTION public.respond_to_match_request(UUID, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.respond_to_match_request(UUID, TEXT, UUID)
    TO authenticated;

-- ============================================================================
-- 6. Propose Public Meeting Point RPC: public.propose_meeting_point(...)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.propose_meeting_point(
    p_allocation_id UUID,
    p_place_name TEXT,
    p_place_address TEXT,
    p_google_place_id TEXT DEFAULT NULL,
    p_exact_lat DOUBLE PRECISION DEFAULT NULL,
    p_exact_lng DOUBLE PRECISION DEFAULT NULL,
    p_proposed_meet_at TIMESTAMPTZ DEFAULT NULL,
    p_is_public_place_attested BOOLEAN DEFAULT false,
    p_idempotency_key UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_place_name TEXT;
    v_place_address TEXT;
    v_google_place_id TEXT;
    v_request_hash TEXT;
    v_existing_idem RECORD;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_counterparty_id UUID;
    v_counterparty_status TEXT;
    v_min_intent_until TIMESTAMPTZ;
    v_point extensions.geography;
    v_proposal_id UUID;
    v_response JSONB;
    v_phone_pattern CONSTANT TEXT := '(\+?[0-9][0-9\s\-().]{7,}[0-9])';
    v_url_pattern CONSTANT TEXT := '(https?://|www\.|\.(com|in|org|net|io|co)\M)';
    v_handle_pattern CONSTANT TEXT := '@[A-Za-z0-9._-]+';
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_caller_user_id, v_caller_status, v_caller_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_caller_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF p_allocation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION: Allocation ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF COALESCE(p_is_public_place_attested, false) <> true THEN
        RAISE EXCEPTION 'PUBLIC_PLACE_ATTESTATION_REQUIRED: You must confirm the meeting spot is a safe public place'
            USING ERRCODE = '22023';
    END IF;

    v_place_name := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_place_name, ''), '[[:cntrl:]\s]+', ' ', 'g')
    );
    IF pg_catalog.char_length(v_place_name) < 3 OR pg_catalog.char_length(v_place_name) > 160 THEN
        RAISE EXCEPTION 'INVALID_MEETING_LOCATION: Place name must be 3 to 160 characters'
            USING ERRCODE = '22023';
    END IF;
    IF v_place_name ~ v_phone_pattern OR v_place_name ~* v_url_pattern OR v_place_name ~ v_handle_pattern THEN
        RAISE EXCEPTION 'INVALID_MEETING_LOCATION: Place name cannot contain phone numbers, links, or handles'
            USING ERRCODE = '22023';
    END IF;

    v_place_address := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_place_address, ''), '[[:cntrl:]\s]+', ' ', 'g')
    );
    IF pg_catalog.char_length(v_place_address) < 5 OR pg_catalog.char_length(v_place_address) > 300 THEN
        RAISE EXCEPTION 'INVALID_MEETING_LOCATION: Place address must be 5 to 300 characters'
            USING ERRCODE = '22023';
    END IF;
    IF v_place_address ~ v_phone_pattern OR v_place_address ~* v_url_pattern OR v_place_address ~ v_handle_pattern THEN
        RAISE EXCEPTION 'INVALID_MEETING_LOCATION: Place address cannot contain phone numbers, links, or handles'
            USING ERRCODE = '22023';
    END IF;

    v_google_place_id := NULLIF(pg_catalog.btrim(COALESCE(p_google_place_id, '')), '');
    IF v_google_place_id IS NOT NULL AND pg_catalog.char_length(v_google_place_id) > 128 THEN
        RAISE EXCEPTION 'INVALID_MEETING_LOCATION: Place ID exceeds 128 characters'
            USING ERRCODE = '22023';
    END IF;

    IF p_exact_lat IS NULL OR p_exact_lng IS NULL
       OR p_exact_lat < -90 OR p_exact_lat > 90
       OR p_exact_lng < -180 OR p_exact_lng > 180 THEN
        RAISE EXCEPTION 'INVALID_MEETING_LOCATION: Valid public venue coordinates are required'
            USING ERRCODE = '22023';
    END IF;

    IF p_proposed_meet_at IS NULL
       OR p_proposed_meet_at <= pg_catalog.now()
       OR p_proposed_meet_at > pg_catalog.now() + interval '30 days' THEN
        RAISE EXCEPTION 'INVALID_MEETING_TIME: Proposed meeting time must be in the future'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(v_caller_user_id::text || ':propose_meeting:' || p_idempotency_key::text, 0)
        );

        v_request_hash := pg_catalog.md5(
            pg_catalog.concat_ws(
                '|',
                p_allocation_id::text,
                v_place_name,
                v_place_address,
                COALESCE(v_google_place_id, ''),
                p_exact_lat::text,
                p_exact_lng::text,
                p_proposed_meet_at::text
            )
        );

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_caller_user_id
          AND ik.operation_name = 'propose_meeting_point'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different proposal parameters'
                    USING ERRCODE = '23505';
            END IF;
            IF v_existing_idem.status = 'completed' AND v_existing_idem.response_payload IS NOT NULL THEN
                RETURN public._build_my_match_request_payload(
                    (v_existing_idem.response_payload ->> 'id')::uuid,
                    v_caller_user_id
                );
            END IF;
        END IF;
    END IF;

    -- Lock allocation and verify caller is participant
    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = p_allocation_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_FOUND: Allocation not found for caller'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_alloc.status NOT IN ('reserved', 'meeting_proposed') THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION_STATUS: Cannot propose meeting point when allocation is %', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.reservation_expires_at <= pg_catalog.now() THEN
        RAISE EXCEPTION 'ALLOCATION_EXPIRED: Reservation has expired and cannot proceed to a meeting'
            USING ERRCODE = '55000';
    END IF;

    v_counterparty_id := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN v_alloc.upi_provider_user_id
        ELSE v_alloc.cash_provider_user_id
    END;

    SELECT pu.account_status INTO v_counterparty_status
    FROM public.platform_users AS pu
    WHERE pu.id = v_counterparty_id;

    IF v_counterparty_status <> 'active' THEN
        RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Peer account is not active'
            USING ERRCODE = '55000';
    END IF;

    IF public.is_blocked_pair(v_caller_user_id, v_counterparty_id) THEN
        RAISE EXCEPTION 'USER_BLOCKED: Cannot coordinate with a blocked user'
            USING ERRCODE = '42501';
    END IF;

    SELECT LEAST(li_cash.available_until, li_upi.available_until)
    INTO v_min_intent_until
    FROM public.liquidity_intents AS li_cash
    JOIN public.liquidity_intents AS li_upi ON li_upi.id = v_alloc.upi_provider_intent_id
    WHERE li_cash.id = v_alloc.cash_provider_intent_id;

    IF v_min_intent_until IS NOT NULL AND p_proposed_meet_at > v_min_intent_until THEN
        RAISE EXCEPTION 'INVALID_MEETING_TIME: Proposed meeting time cannot exceed either intent availability window'
            USING ERRCODE = '22023';
    END IF;

    -- Ensure session exists and lock it against concurrent proposals
    INSERT INTO public.exchange_sessions (allocation_id, status)
    VALUES (v_alloc.id, 'coordinating')
    ON CONFLICT (allocation_id) DO NOTHING;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.allocation_id = v_alloc.id
    FOR UPDATE;

    IF v_session.status <> 'coordinating' OR v_session.agreed_location_proposal_id IS NOT NULL THEN
        RAISE EXCEPTION 'INVALID_SESSION_STATUS: Meeting point is already agreed or session is closed'
            USING ERRCODE = '55000';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.location_proposals AS lp
        WHERE lp.exchange_session_id = v_session.id
          AND lp.status = 'proposed'
    ) THEN
        RAISE EXCEPTION 'PROPOSAL_ALREADY_PENDING: Another location proposal is already awaiting response'
            USING ERRCODE = '23505';
    END IF;

    v_point := extensions.ST_SetSRID(extensions.ST_MakePoint(p_exact_lng, p_exact_lat), 4326)::extensions.geography;

    BEGIN
        INSERT INTO public.location_proposals (
            exchange_session_id,
            proposed_by_user_id,
            place_name,
            place_address,
            google_place_id,
            exact_point,
            proposed_meet_at,
            is_public_place_attested,
            status
        ) VALUES (
            v_session.id,
            v_caller_user_id,
            v_place_name,
            v_place_address,
            v_google_place_id,
            v_point,
            p_proposed_meet_at,
            true,
            'proposed'
        )
        RETURNING id INTO v_proposal_id;
    EXCEPTION WHEN unique_violation THEN
        RAISE EXCEPTION 'PROPOSAL_ALREADY_PENDING: Another location proposal is already awaiting response'
            USING ERRCODE = '23505';
    END;

    UPDATE public.match_allocations
    SET status = 'meeting_proposed'
    WHERE id = v_alloc.id;

    INSERT INTO public.match_events (
        match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
    ) VALUES (
        v_alloc.match_request_id,
        v_alloc.id,
        v_caller_user_id,
        'meeting.proposed',
        pg_catalog.jsonb_build_object(
            'proposal_id', v_proposal_id,
            'place_name', v_place_name,
            'proposed_meet_at', p_proposed_meet_at
        )
    );

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb
    ) VALUES (
        v_counterparty_id,
        'meeting_proposed',
        'Meeting Point Proposed',
        'Your peer proposed a public meeting location. Review and approve or reject.',
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'proposal_id', v_proposal_id
        )
    );

    INSERT INTO public.audit_logs (
        actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
    ) VALUES (
        v_caller_user_id,
        v_caller_role,
        'meeting.proposed',
        'location_proposals',
        v_proposal_id,
        pg_catalog.jsonb_build_object(
            'allocation_id', v_alloc.id,
            'exchange_session_id', v_session.id,
            'proposed_meet_at', p_proposed_meet_at
        )
    );

    v_response := public._build_my_match_request_payload(v_alloc.match_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        INSERT INTO public.idempotency_keys (
            user_id, operation_name, idempotency_key, request_hash, response_payload, status
        ) VALUES (
            v_caller_user_id, 'propose_meeting_point', p_idempotency_key, v_request_hash, v_response, 'completed'
        )
        ON CONFLICT (user_id, operation_name, idempotency_key) DO UPDATE
        SET response_payload = EXCLUDED.response_payload,
            status = 'completed';
    END IF;

    RETURN v_response;
END;
$$;

REVOKE ALL ON FUNCTION public.propose_meeting_point(
    UUID, TEXT, TEXT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, TIMESTAMPTZ, BOOLEAN, UUID
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.propose_meeting_point(
    UUID, TEXT, TEXT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, TIMESTAMPTZ, BOOLEAN, UUID
) TO authenticated;

-- ============================================================================
-- 7. Respond to Meeting Proposal RPC: public.respond_to_meeting_proposal(...)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.respond_to_meeting_proposal(
    p_proposal_id UUID,
    p_action TEXT,
    p_idempotency_key UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_action TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_action, '')));
    v_request_hash TEXT;
    v_existing_idem RECORD;
    v_proposal public.location_proposals%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_counterparty_id UUID;
    v_counterparty_status TEXT;
    v_next_proposal_status TEXT;
    v_response JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_caller_user_id, v_caller_status, v_caller_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_caller_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF p_proposal_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_PROPOSAL: Proposal ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF v_action NOT IN ('approve', 'reject', 'withdraw') THEN
        RAISE EXCEPTION 'INVALID_ACTION: Action must be approve, reject, or withdraw'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(v_caller_user_id::text || ':respond_proposal:' || p_idempotency_key::text, 0)
        );

        v_request_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_proposal_id::text, v_action)
        );

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_caller_user_id
          AND ik.operation_name = 'respond_to_meeting_proposal'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different action'
                    USING ERRCODE = '23505';
            END IF;
            IF v_existing_idem.status = 'completed' AND v_existing_idem.response_payload IS NOT NULL THEN
                RETURN public._build_my_match_request_payload(
                    (v_existing_idem.response_payload ->> 'id')::uuid,
                    v_caller_user_id
                );
            END IF;
        END IF;
    END IF;

    SELECT lp.*
    INTO v_proposal
    FROM public.location_proposals AS lp
    JOIN public.exchange_sessions AS es ON es.id = lp.exchange_session_id
    JOIN public.match_allocations AS ma ON ma.id = es.allocation_id
    WHERE lp.id = p_proposal_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
    FOR UPDATE OF lp;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'PROPOSAL_NOT_FOUND: Meeting location proposal not found for caller'
            USING ERRCODE = 'P0002';
    END IF;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.id = v_proposal.exchange_session_id
    FOR UPDATE;

    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = v_session.allocation_id
    FOR UPDATE;

    IF v_action IN ('approve', 'reject') AND v_proposal.proposed_by_user_id = v_caller_user_id THEN
        RAISE EXCEPTION 'CANNOT_APPROVE_OWN_PROPOSAL: Only the counterparty can approve or reject a proposal'
            USING ERRCODE = '42501';
    END IF;

    IF v_action = 'withdraw' AND v_proposal.proposed_by_user_id <> v_caller_user_id THEN
        RAISE EXCEPTION 'UNAUTHORIZED_ACTION: Only the original proposer can withdraw this proposal'
            USING ERRCODE = '42501';
    END IF;

    IF v_proposal.status <> 'proposed' THEN
        RAISE EXCEPTION 'PROPOSAL_NOT_PENDING: Proposal is already in status %', v_proposal.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status NOT IN ('reserved', 'meeting_proposed') THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION_STATUS: Cannot respond to proposal when allocation is %', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.reservation_expires_at <= pg_catalog.now() THEN
        RAISE EXCEPTION 'ALLOCATION_EXPIRED: Reservation has expired and cannot confirm a meeting'
            USING ERRCODE = '55000';
    END IF;

    IF v_session.status <> 'coordinating' THEN
        RAISE EXCEPTION 'INVALID_SESSION_STATUS: Session is already in status %', v_session.status
            USING ERRCODE = '55000';
    END IF;

    v_counterparty_id := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN v_alloc.upi_provider_user_id
        ELSE v_alloc.cash_provider_user_id
    END;

    SELECT pu.account_status INTO v_counterparty_status
    FROM public.platform_users AS pu
    WHERE pu.id = v_counterparty_id;

    IF v_counterparty_status <> 'active' THEN
        RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Peer account is not active'
            USING ERRCODE = '55000';
    END IF;

    IF public.is_blocked_pair(v_caller_user_id, v_counterparty_id) THEN
        RAISE EXCEPTION 'USER_BLOCKED: Cannot coordinate with a blocked user'
            USING ERRCODE = '42501';
    END IF;

    IF v_action = 'approve' THEN
        IF v_proposal.proposed_meet_at <= pg_catalog.now() THEN
            RAISE EXCEPTION 'INVALID_MEETING_TIME: Proposed meeting time has already passed'
                USING ERRCODE = '22023';
        END IF;

        IF v_session.agreed_location_proposal_id IS NOT NULL THEN
            RAISE EXCEPTION 'MEETING_ALREADY_CONFIRMED: An approved meeting location already exists'
                USING ERRCODE = '23505';
        END IF;

        UPDATE public.location_proposals
        SET status = 'approved',
            responded_by_user_id = v_caller_user_id,
            responded_at = pg_catalog.now()
        WHERE id = v_proposal.id;

        UPDATE public.exchange_sessions
        SET agreed_location_proposal_id = v_proposal.id,
            scheduled_meet_at = v_proposal.proposed_meet_at,
            status = 'meeting_agreed'
        WHERE id = v_session.id;

        UPDATE public.match_allocations
        SET status = 'meeting_confirmed'
        WHERE id = v_alloc.id;

        INSERT INTO public.match_events (
            match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_alloc.match_request_id,
            v_alloc.id,
            v_caller_user_id,
            'meeting.confirmed',
            pg_catalog.jsonb_build_object(
                'proposal_id', v_proposal.id,
                'place_name', v_proposal.place_name,
                'scheduled_meet_at', v_proposal.proposed_meet_at
            )
        );

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb
        ) VALUES (
            v_counterparty_id,
            'meeting_confirmed',
            'Meeting Confirmed',
            'Your proposed public meeting location was approved.',
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'allocation_id', v_alloc.id,
                'proposal_id', v_proposal.id,
                'scheduled_meet_at', v_proposal.proposed_meet_at
            )
        );

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            v_caller_user_id,
            v_caller_role,
            'meeting.confirmed',
            'location_proposals',
            v_proposal.id,
            pg_catalog.jsonb_build_object(
                'allocation_id', v_alloc.id,
                'exchange_session_id', v_session.id
            )
        );
    ELSE
        v_next_proposal_status := CASE WHEN v_action = 'reject' THEN 'rejected' ELSE 'withdrawn' END;

        UPDATE public.location_proposals
        SET status = v_next_proposal_status,
            responded_by_user_id = v_caller_user_id,
            responded_at = pg_catalog.now()
        WHERE id = v_proposal.id;

        IF NOT EXISTS (
            SELECT 1
            FROM public.location_proposals AS lp
            WHERE lp.exchange_session_id = v_session.id
              AND lp.status = 'proposed'
        ) THEN
            UPDATE public.match_allocations
            SET status = 'reserved'
            WHERE id = v_alloc.id
              AND status = 'meeting_proposed';
        END IF;

        INSERT INTO public.match_events (
            match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_alloc.match_request_id,
            v_alloc.id,
            v_caller_user_id,
            CASE WHEN v_action = 'reject' THEN 'meeting.rejected' ELSE 'meeting.withdrawn' END,
            pg_catalog.jsonb_build_object('proposal_id', v_proposal.id)
        );

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb
        ) VALUES (
            v_counterparty_id,
            CASE WHEN v_action = 'reject' THEN 'meeting_rejected' ELSE 'meeting_withdrawn' END,
            CASE WHEN v_action = 'reject' THEN 'Meeting Proposal Declined' ELSE 'Meeting Proposal Withdrawn' END,
            CASE WHEN v_action = 'reject' THEN 'The peer declined the proposed meeting point.' ELSE 'The peer withdrew their meeting point proposal.' END,
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'allocation_id', v_alloc.id,
                'proposal_id', v_proposal.id
            )
        );

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            v_caller_user_id,
            v_caller_role,
            CASE WHEN v_action = 'reject' THEN 'meeting.rejected' ELSE 'meeting.withdrawn' END,
            'location_proposals',
            v_proposal.id,
            pg_catalog.jsonb_build_object('allocation_id', v_alloc.id)
        );
    END IF;

    v_response := public._build_my_match_request_payload(v_alloc.match_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        INSERT INTO public.idempotency_keys (
            user_id, operation_name, idempotency_key, request_hash, response_payload, status
        ) VALUES (
            v_caller_user_id, 'respond_to_meeting_proposal', p_idempotency_key, v_request_hash, v_response, 'completed'
        )
        ON CONFLICT (user_id, operation_name, idempotency_key) DO UPDATE
        SET response_payload = EXCLUDED.response_payload,
            status = 'completed';
    END IF;

    RETURN v_response;
END;
$$;

REVOKE ALL ON FUNCTION public.respond_to_meeting_proposal(UUID, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.respond_to_meeting_proposal(UUID, TEXT, UUID)
    TO authenticated;

-- ============================================================================
-- 8. Dual Offline Exchange Confirmation RPC: public.confirm_exchange_completion(...)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.confirm_exchange_completion(
    p_allocation_id UUID,
    p_idempotency_key UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := pg_catalog.now();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_request_hash TEXT;
    v_existing_idem RECORD;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_counterparty_id UUID;
    v_counterparty_status TEXT;
    v_is_cash_caller BOOLEAN;
    v_other_confirmed_at TIMESTAMPTZ;
    v_row RECORD;
    v_cash_intent public.liquidity_intents%ROWTYPE;
    v_upi_intent public.liquidity_intents%ROWTYPE;
    v_cash_new_reserved BIGINT;
    v_upi_new_reserved BIGINT;
    v_cash_new_completed BIGINT;
    v_upi_new_completed BIGINT;
    v_cash_new_status TEXT;
    v_upi_new_status TEXT;
    v_prof_row RECORD;
    v_new_tier TEXT;
    v_response JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_caller_user_id, v_caller_status, v_caller_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_caller_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF p_allocation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION: Allocation ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(v_caller_user_id::text || ':confirm_exchange:' || p_idempotency_key::text, 0)
        );

        v_request_hash := pg_catalog.md5(p_allocation_id::text);

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_caller_user_id
          AND ik.operation_name = 'confirm_exchange_completion'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different allocation'
                    USING ERRCODE = '23505';
            END IF;
            IF v_existing_idem.status = 'completed' AND v_existing_idem.response_payload IS NOT NULL THEN
                RETURN public._build_my_match_request_payload(
                    (v_existing_idem.response_payload ->> 'id')::uuid,
                    v_caller_user_id
                );
            END IF;
        END IF;
    END IF;

    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = p_allocation_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_FOUND: Allocation not found for caller'
            USING ERRCODE = 'P0002';
    END IF;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.allocation_id = v_alloc.id
    FOR UPDATE;

    IF v_alloc.status IN ('reserved', 'meeting_proposed') THEN
        RAISE EXCEPTION 'MEETING_NOT_CONFIRMED: Meeting location must be mutually confirmed before confirming exchange completion'
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status NOT IN ('meeting_confirmed', 'in_progress') THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_COMPLETABLE: Allocation cannot be confirmed in status %', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status = 'meeting_confirmed'
       AND COALESCE(v_session.scheduled_meet_at, v_alloc.reservation_expires_at) + interval '4 hours' <= v_now THEN
        RAISE EXCEPTION 'ALLOCATION_EXPIRED: Scheduled meetup window has expired'
            USING ERRCODE = '55000';
    END IF;

    v_counterparty_id := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN v_alloc.upi_provider_user_id
        ELSE v_alloc.cash_provider_user_id
    END;

    SELECT pu.account_status INTO v_counterparty_status
    FROM public.platform_users AS pu
    WHERE pu.id = v_counterparty_id;

    IF v_counterparty_status <> 'active' THEN
        RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Peer account is not active'
            USING ERRCODE = '55000';
    END IF;

    IF public.is_blocked_pair(v_caller_user_id, v_counterparty_id) THEN
        RAISE EXCEPTION 'USER_BLOCKED: Cannot complete exchange with a blocked user'
            USING ERRCODE = '42501';
    END IF;

    v_is_cash_caller := (v_caller_user_id = v_alloc.cash_provider_user_id);

    IF (v_is_cash_caller AND v_alloc.cash_provider_confirmed_at IS NOT NULL)
       OR (NOT v_is_cash_caller AND v_alloc.upi_provider_confirmed_at IS NOT NULL) THEN
        RAISE EXCEPTION 'ALREADY_CONFIRMED: You have already confirmed completion of this exchange'
            USING ERRCODE = '55000';
    END IF;

    v_other_confirmed_at := CASE
        WHEN v_is_cash_caller THEN v_alloc.upi_provider_confirmed_at
        ELSE v_alloc.cash_provider_confirmed_at
    END;

    IF v_other_confirmed_at IS NULL THEN
        -- First participant independent confirmation only (amounts remain reserved)
        UPDATE public.match_allocations
        SET cash_provider_confirmed_at = CASE WHEN v_is_cash_caller THEN v_now ELSE cash_provider_confirmed_at END,
            upi_provider_confirmed_at = CASE WHEN NOT v_is_cash_caller THEN v_now ELSE upi_provider_confirmed_at END,
            status = 'in_progress'
        WHERE id = v_alloc.id;

        IF v_session.id IS NOT NULL THEN
            UPDATE public.exchange_sessions
            SET status = 'awaiting_dual_confirmation'
            WHERE id = v_session.id;
        END IF;

        INSERT INTO public.match_events (
            match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_alloc.match_request_id,
            v_alloc.id,
            v_caller_user_id,
            'exchange.first_confirmation',
            pg_catalog.jsonb_build_object(
                'confirmed_at', v_now,
                'role', CASE WHEN v_is_cash_caller THEN 'cash_provider' ELSE 'upi_provider' END
            )
        );

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb
        ) VALUES (
            v_counterparty_id,
            'exchange_confirmation_pending',
            'Peer Confirmed Exchange',
            'Your peer confirmed completing the offline exchange. Please confirm if your exchange is complete.',
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'allocation_id', v_alloc.id
            )
        );

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            v_caller_user_id,
            v_caller_role,
            'exchange.first_confirmation',
            'match_allocations',
            v_alloc.id,
            pg_catalog.jsonb_build_object('confirmed_at', v_now)
        );
    ELSE
        -- Second independent confirmation: lock both intents deterministically (ORDER BY id ASC)
        FOR v_row IN
            SELECT *
            FROM public.liquidity_intents AS li
            WHERE li.id IN (v_alloc.cash_provider_intent_id, v_alloc.upi_provider_intent_id)
            ORDER BY li.id ASC
            FOR UPDATE
        LOOP
            IF v_row.id = v_alloc.cash_provider_intent_id THEN
                v_cash_intent := v_row;
            ELSIF v_row.id = v_alloc.upi_provider_intent_id THEN
                v_upi_intent := v_row;
            END IF;
        END LOOP;

        IF v_cash_intent.id IS NULL OR v_upi_intent.id IS NULL THEN
            RAISE EXCEPTION 'INTENT_NOT_FOUND: Underlying liquidity intents missing'
                USING ERRCODE = 'P0002';
        END IF;

        IF v_cash_intent.reserved_amount_paise < v_alloc.allocated_amount_paise
           OR v_upi_intent.reserved_amount_paise < v_alloc.allocated_amount_paise THEN
            RAISE EXCEPTION 'CAPACITY_INVARIANT_VIOLATION: Reserved amount < allocation amount'
                USING ERRCODE = 'P0001';
        END IF;

        v_cash_new_reserved := v_cash_intent.reserved_amount_paise - v_alloc.allocated_amount_paise;
        v_upi_new_reserved := v_upi_intent.reserved_amount_paise - v_alloc.allocated_amount_paise;
        v_cash_new_completed := v_cash_intent.completed_amount_paise + v_alloc.allocated_amount_paise;
        v_upi_new_completed := v_upi_intent.completed_amount_paise + v_alloc.allocated_amount_paise;

        v_cash_new_status := public._compute_intent_status_after_release(
            v_cash_intent.status,
            v_cash_intent.requested_amount_paise,
            v_cash_new_reserved,
            v_cash_new_completed,
            v_cash_intent.available_until
        );
        v_upi_new_status := public._compute_intent_status_after_release(
            v_upi_intent.status,
            v_upi_intent.requested_amount_paise,
            v_upi_new_reserved,
            v_upi_new_completed,
            v_upi_intent.available_until
        );

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_cash_new_reserved,
            completed_amount_paise = v_cash_new_completed,
            status = v_cash_new_status,
            version = v_cash_intent.version + 1
        WHERE id = v_cash_intent.id;

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_upi_new_reserved,
            completed_amount_paise = v_upi_new_completed,
            status = v_upi_new_status,
            version = v_upi_intent.version + 1
        WHERE id = v_upi_intent.id;

        INSERT INTO public.intent_status_history (
            intent_id, previous_status, new_status, changed_by_user_id, reason,
            snapshot_requested_paise, snapshot_reserved_paise, snapshot_completed_paise
        ) VALUES
        (
            v_cash_intent.id, v_cash_intent.status, v_cash_new_status, v_caller_user_id,
            'Allocated capacity completed via dual confirmation',
            v_cash_intent.requested_amount_paise, v_cash_new_reserved, v_cash_new_completed
        ),
        (
            v_upi_intent.id, v_upi_intent.status, v_upi_new_status, v_caller_user_id,
            'Allocated capacity completed via dual confirmation',
            v_upi_intent.requested_amount_paise, v_upi_new_reserved, v_upi_new_completed
        );

        UPDATE public.match_allocations
        SET cash_provider_confirmed_at = CASE WHEN v_is_cash_caller THEN v_now ELSE cash_provider_confirmed_at END,
            upi_provider_confirmed_at = CASE WHEN NOT v_is_cash_caller THEN v_now ELSE upi_provider_confirmed_at END,
            status = 'completed',
            completed_at = v_now
        WHERE id = v_alloc.id;

        IF v_session.id IS NOT NULL THEN
            UPDATE public.exchange_sessions
            SET status = 'completed'
            WHERE id = v_session.id;
        END IF;

        UPDATE public.conversations
        SET status = 'read_only'
        WHERE allocation_id = v_alloc.id
          AND status = 'active';

        INSERT INTO public.reputation_events (
            user_id, allocation_id, event_type, delta_completed, notes
        ) VALUES
        (
            v_alloc.cash_provider_user_id,
            v_alloc.id,
            'exchange_completed',
            1,
            'Dual-confirmed offline exchange completed'
        ),
        (
            v_alloc.upi_provider_user_id,
            v_alloc.id,
            'exchange_completed',
            1,
            'Dual-confirmed offline exchange completed'
        );

        -- Lock both user_profiles deterministically (ORDER BY user_id ASC)
        FOR v_prof_row IN
            SELECT user_id, completed_exchanges_count, cancelled_allocations_count,
                   disputed_allocations_count, reliability_tier
            FROM public.user_profiles
            WHERE user_id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id)
            ORDER BY user_id ASC
            FOR UPDATE
        LOOP
            v_new_tier := public._recalculate_reliability_tier(
                v_prof_row.completed_exchanges_count + 1,
                v_prof_row.cancelled_allocations_count,
                v_prof_row.disputed_allocations_count,
                v_prof_row.reliability_tier
            );

            UPDATE public.user_profiles
            SET completed_exchanges_count = v_prof_row.completed_exchanges_count + 1,
                reliability_tier = v_new_tier
            WHERE user_id = v_prof_row.user_id;
        END LOOP;

        INSERT INTO public.match_events (
            match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_alloc.match_request_id,
            v_alloc.id,
            v_caller_user_id,
            'exchange.completed',
            pg_catalog.jsonb_build_object(
                'completed_at', v_now,
                'allocated_amount_paise', v_alloc.allocated_amount_paise
            )
        );

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb
        ) VALUES
        (
            v_alloc.cash_provider_user_id,
            'exchange_completed',
            'Exchange Completed',
            'Both parties confirmed completion of the offline exchange.',
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'allocation_id', v_alloc.id,
                'completed_amount_paise', v_alloc.allocated_amount_paise
            )
        ),
        (
            v_alloc.upi_provider_user_id,
            'exchange_completed',
            'Exchange Completed',
            'Both parties confirmed completion of the offline exchange.',
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'allocation_id', v_alloc.id,
                'completed_amount_paise', v_alloc.allocated_amount_paise
            )
        );

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            v_caller_user_id,
            v_caller_role,
            'exchange.completed',
            'match_allocations',
            v_alloc.id,
            pg_catalog.jsonb_build_object(
                'completed_at', v_now,
                'allocated_amount_paise', v_alloc.allocated_amount_paise
            )
        );
    END IF;

    v_response := public._build_my_match_request_payload(v_alloc.match_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        INSERT INTO public.idempotency_keys (
            user_id, operation_name, idempotency_key, request_hash, response_payload, status
        ) VALUES (
            v_caller_user_id, 'confirm_exchange_completion', p_idempotency_key, v_request_hash, v_response, 'completed'
        )
        ON CONFLICT (user_id, operation_name, idempotency_key) DO UPDATE
        SET response_payload = EXCLUDED.response_payload,
            status = 'completed';
    END IF;

    RETURN v_response;
END;
$$;

REVOKE ALL ON FUNCTION public.confirm_exchange_completion(UUID, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.confirm_exchange_completion(UUID, UUID)
    TO authenticated;

-- ============================================================================
-- 9. Updated cancel_allocation (Synchronizes Session & Open Location Proposals)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.cancel_allocation(
    p_allocation_id UUID,
    p_reason TEXT DEFAULT NULL,
    p_idempotency_key UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_request_hash TEXT;
    v_existing_idem RECORD;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_row RECORD;
    v_cash_intent public.liquidity_intents%ROWTYPE;
    v_upi_intent public.liquidity_intents%ROWTYPE;
    v_cash_new_reserved BIGINT;
    v_upi_new_reserved BIGINT;
    v_cash_new_status TEXT;
    v_upi_new_status TEXT;
    v_new_alloc_status TEXT;
    v_counterparty_id UUID;
    v_is_late_cancellation BOOLEAN;
    v_reason TEXT := COALESCE(
        NULLIF(pg_catalog.btrim(pg_catalog.regexp_replace(COALESCE(p_reason, ''), '[[:cntrl:]]+', ' ', 'g')), ''),
        'Cancelled by participant'
    );
    v_response JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_caller_user_id, v_caller_status, v_caller_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_caller_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF p_allocation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION: Allocation ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(v_caller_user_id::text || ':cancel_alloc:' || p_idempotency_key::text, 0)
        );

        v_request_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_allocation_id::text, pg_catalog.left(v_reason, 200))
        );

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_caller_user_id
          AND ik.operation_name = 'cancel_allocation'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different cancellation parameters'
                    USING ERRCODE = '23505';
            END IF;
            IF v_existing_idem.status = 'completed' AND v_existing_idem.response_payload IS NOT NULL THEN
                RETURN public._build_my_match_request_payload(
                    (v_existing_idem.response_payload ->> 'id')::uuid,
                    v_caller_user_id
                );
            END IF;
        END IF;
    END IF;

    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = p_allocation_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_FOUND: Allocation not found for caller'
            USING ERRCODE = 'P0002';
    END IF;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.allocation_id = v_alloc.id
    FOR UPDATE;

    IF v_alloc.status NOT IN ('reserved', 'meeting_proposed', 'meeting_confirmed') THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_CANCELLABLE: Allocation is already in status %', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status IN ('reserved', 'meeting_proposed')
       AND v_alloc.reservation_expires_at <= pg_catalog.now() THEN
        RAISE EXCEPTION 'ALLOCATION_EXPIRED: Reservation has already expired; refresh to view released capacity'
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status = 'meeting_confirmed'
       AND COALESCE(v_session.scheduled_meet_at, v_alloc.reservation_expires_at) + interval '4 hours' <= pg_catalog.now() THEN
        RAISE EXCEPTION 'ALLOCATION_EXPIRED: Scheduled meetup window has expired; refresh to view released capacity'
            USING ERRCODE = '55000';
    END IF;

    v_is_late_cancellation := (v_alloc.status = 'meeting_confirmed');

    FOR v_row IN
        SELECT *
        FROM public.liquidity_intents AS li
        WHERE li.id IN (v_alloc.cash_provider_intent_id, v_alloc.upi_provider_intent_id)
        ORDER BY li.id ASC
        FOR UPDATE
    LOOP
        IF v_row.id = v_alloc.cash_provider_intent_id THEN
            v_cash_intent := v_row;
        ELSIF v_row.id = v_alloc.upi_provider_intent_id THEN
            v_upi_intent := v_row;
        END IF;
    END LOOP;

    IF v_cash_intent.id IS NULL OR v_upi_intent.id IS NULL THEN
        RAISE EXCEPTION 'INTENT_NOT_FOUND: Underlying liquidity intents missing'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_cash_intent.reserved_amount_paise < v_alloc.allocated_amount_paise
       OR v_upi_intent.reserved_amount_paise < v_alloc.allocated_amount_paise THEN
        RAISE EXCEPTION 'CAPACITY_INVARIANT_VIOLATION: Reserved amount < allocation amount'
            USING ERRCODE = 'P0001';
    END IF;

    v_cash_new_reserved := v_cash_intent.reserved_amount_paise - v_alloc.allocated_amount_paise;
    v_upi_new_reserved := v_upi_intent.reserved_amount_paise - v_alloc.allocated_amount_paise;

    v_cash_new_status := public._compute_intent_status_after_release(
        v_cash_intent.status,
        v_cash_intent.requested_amount_paise,
        v_cash_new_reserved,
        v_cash_intent.completed_amount_paise,
        v_cash_intent.available_until
    );
    v_upi_new_status := public._compute_intent_status_after_release(
        v_upi_intent.status,
        v_upi_intent.requested_amount_paise,
        v_upi_new_reserved,
        v_upi_intent.completed_amount_paise,
        v_upi_intent.available_until
    );

    UPDATE public.liquidity_intents
    SET reserved_amount_paise = v_cash_new_reserved,
        status = v_cash_new_status,
        version = v_cash_intent.version + 1
    WHERE id = v_cash_intent.id;

    UPDATE public.liquidity_intents
    SET reserved_amount_paise = v_upi_new_reserved,
        status = v_upi_new_status,
        version = v_upi_intent.version + 1
    WHERE id = v_upi_intent.id;

    INSERT INTO public.intent_status_history (
        intent_id, previous_status, new_status, changed_by_user_id, reason,
        snapshot_requested_paise, snapshot_reserved_paise, snapshot_completed_paise
    ) VALUES
    (
        v_cash_intent.id, v_cash_intent.status, v_cash_new_status, v_caller_user_id,
        'Reserved capacity released after allocation cancellation',
        v_cash_intent.requested_amount_paise, v_cash_new_reserved, v_cash_intent.completed_amount_paise
    ),
    (
        v_upi_intent.id, v_upi_intent.status, v_upi_new_status, v_caller_user_id,
        'Reserved capacity released after allocation cancellation',
        v_upi_intent.requested_amount_paise, v_upi_new_reserved, v_upi_intent.completed_amount_paise
    );

    v_new_alloc_status := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN 'cancelled_by_cash_provider'
        ELSE 'cancelled_by_upi_provider'
    END;
    v_counterparty_id := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN v_alloc.upi_provider_user_id
        ELSE v_alloc.cash_provider_user_id
    END;

    UPDATE public.match_allocations
    SET status = v_new_alloc_status,
        cancelled_at = pg_catalog.now(),
        cancellation_reason = pg_catalog.left(v_reason, 200)
    WHERE id = v_alloc.id;

    IF v_session.id IS NOT NULL THEN
        UPDATE public.exchange_sessions
        SET status = 'cancelled'
        WHERE id = v_session.id
          AND status NOT IN ('completed', 'cancelled', 'disputed');

        UPDATE public.location_proposals
        SET status = 'withdrawn',
            responded_by_user_id = v_caller_user_id,
            responded_at = pg_catalog.now()
        WHERE exchange_session_id = v_session.id
          AND status = 'proposed';
    END IF;

    UPDATE public.conversations
    SET status = 'read_only'
    WHERE allocation_id = v_alloc.id
      AND status = 'active';

    INSERT INTO public.match_events (
        match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
    ) VALUES (
        v_alloc.match_request_id,
        v_alloc.id,
        v_caller_user_id,
        'allocation.cancelled',
        pg_catalog.jsonb_build_object(
            'status', v_new_alloc_status,
            'released_amount_paise', v_alloc.allocated_amount_paise,
            'reason', pg_catalog.left(v_reason, 200),
            'late_cancellation', v_is_late_cancellation
        )
    );

    IF v_is_late_cancellation THEN
        INSERT INTO public.reputation_events (
            user_id, allocation_id, event_type, delta_cancelled, notes
        ) VALUES (
            v_caller_user_id,
            v_alloc.id,
            'late_cancellation',
            1,
            pg_catalog.left(v_reason, 200)
        );

        UPDATE public.user_profiles
        SET cancelled_allocations_count = cancelled_allocations_count + 1
        WHERE user_id = v_caller_user_id;
    END IF;

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb
    ) VALUES (
        v_counterparty_id,
        'allocation_cancelled',
        'Reservation Cancelled',
        'Your peer cancelled the reservation and capacity was released back to your intent.',
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'released_amount_paise', v_alloc.allocated_amount_paise
        )
    );

    INSERT INTO public.audit_logs (
        actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
    ) VALUES (
        v_caller_user_id,
        v_caller_role,
        'allocation.cancelled',
        'match_allocations',
        v_alloc.id,
        pg_catalog.jsonb_build_object(
            'status', v_new_alloc_status,
            'released_amount_paise', v_alloc.allocated_amount_paise,
            'late_cancellation', v_is_late_cancellation
        )
    );

    v_response := public._build_my_match_request_payload(v_alloc.match_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        INSERT INTO public.idempotency_keys (
            user_id, operation_name, idempotency_key, request_hash, response_payload, status
        ) VALUES (
            v_caller_user_id, 'cancel_allocation', p_idempotency_key, v_request_hash, v_response, 'completed'
        )
        ON CONFLICT (user_id, operation_name, idempotency_key) DO UPDATE
        SET response_payload = EXCLUDED.response_payload,
            status = 'completed';
    END IF;

    RETURN v_response;
END;
$$;

REVOKE ALL ON FUNCTION public.cancel_allocation(UUID, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_allocation(UUID, TEXT, UUID)
    TO authenticated;

-- ============================================================================
-- 10. Updated _run_lifecycle_expiry (Session/Proposal Sync + 4h Grace Period)
-- ============================================================================
CREATE OR REPLACE FUNCTION public._run_lifecycle_expiry(
    p_scope_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_now TIMESTAMPTZ := pg_catalog.now();
    v_mr RECORD;
    v_alloc RECORD;
    v_session_id UUID;
    v_li RECORD;
    v_row RECORD;
    v_cash_intent public.liquidity_intents%ROWTYPE;
    v_upi_intent public.liquidity_intents%ROWTYPE;
    v_cash_new_reserved BIGINT;
    v_upi_new_reserved BIGINT;
    v_cash_new_status TEXT;
    v_upi_new_status TEXT;
    v_expired_requests INT := 0;
    v_expired_allocations INT := 0;
    v_expired_intents INT := 0;
BEGIN
    -- A. Expire stale pending match requests (past expires_at)
    FOR v_mr IN
        SELECT mr.id, mr.requester_user_id, mr.target_user_id, mr.proposed_amount_paise
        FROM public.match_requests AS mr
        WHERE mr.status = 'pending'
          AND mr.expires_at <= v_now
          AND (
              p_scope_user_id IS NULL
              OR p_scope_user_id IN (mr.requester_user_id, mr.target_user_id)
          )
        ORDER BY mr.id ASC
        FOR UPDATE SKIP LOCKED
    LOOP
        UPDATE public.match_requests
        SET status = 'expired'
        WHERE id = v_mr.id
          AND status = 'pending';

        IF FOUND THEN
            v_expired_requests := v_expired_requests + 1;

            INSERT INTO public.match_events (
                match_request_id, actor_user_id, event_type, payload_jsonb
            ) VALUES (
                v_mr.id,
                NULL,
                'match_request.expired',
                pg_catalog.jsonb_build_object(
                    'expired_at', v_now,
                    'proposed_amount_paise', v_mr.proposed_amount_paise
                )
            );

            INSERT INTO public.audit_logs (
                actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
            ) VALUES (
                NULL,
                'system',
                'match_request.expired',
                'match_requests',
                v_mr.id,
                pg_catalog.jsonb_build_object('expired_at', v_now)
            );
        END IF;
    END LOOP;

    -- B. Expire stale `reserved` / `meeting_proposed` allocations past reservation_expires_at,
    --    and abandoned `meeting_confirmed` allocations past scheduled_meet_at + 4 hours.
    --    Never auto-expires `in_progress` or `disputed`.
    FOR v_alloc IN
        SELECT ma.*
        FROM public.match_allocations AS ma
        LEFT JOIN public.exchange_sessions AS es ON es.allocation_id = ma.id
        WHERE (
            (ma.status IN ('reserved', 'meeting_proposed') AND ma.reservation_expires_at <= v_now)
            OR (
                ma.status = 'meeting_confirmed'
                AND COALESCE(es.scheduled_meet_at, ma.reservation_expires_at) + interval '4 hours' <= v_now
            )
        )
          AND (
              p_scope_user_id IS NULL
              OR p_scope_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
          )
        ORDER BY ma.id ASC
        FOR UPDATE OF ma SKIP LOCKED
    LOOP
        IF v_alloc.status NOT IN ('reserved', 'meeting_proposed', 'meeting_confirmed') THEN
            CONTINUE;
        END IF;

        v_session_id := NULL;
        SELECT es.id
        INTO v_session_id
        FROM public.exchange_sessions AS es
        WHERE es.allocation_id = v_alloc.id
        FOR UPDATE;

        v_cash_intent := NULL;
        v_upi_intent := NULL;

        FOR v_row IN
            SELECT *
            FROM public.liquidity_intents AS li
            WHERE li.id IN (v_alloc.cash_provider_intent_id, v_alloc.upi_provider_intent_id)
            ORDER BY li.id ASC
            FOR UPDATE
        LOOP
            IF v_row.id = v_alloc.cash_provider_intent_id THEN
                v_cash_intent := v_row;
            ELSIF v_row.id = v_alloc.upi_provider_intent_id THEN
                v_upi_intent := v_row;
            END IF;
        END LOOP;

        IF v_cash_intent.id IS NULL OR v_upi_intent.id IS NULL THEN
            CONTINUE;
        END IF;

        IF v_cash_intent.reserved_amount_paise < v_alloc.allocated_amount_paise
           OR v_upi_intent.reserved_amount_paise < v_alloc.allocated_amount_paise THEN
            RAISE EXCEPTION 'CAPACITY_INVARIANT_VIOLATION: Reserved amount < allocation amount during expiry (%)' , v_alloc.id
                USING ERRCODE = 'P0001';
        END IF;

        v_cash_new_reserved := v_cash_intent.reserved_amount_paise - v_alloc.allocated_amount_paise;
        v_upi_new_reserved := v_upi_intent.reserved_amount_paise - v_alloc.allocated_amount_paise;

        v_cash_new_status := public._compute_intent_status_after_release(
            v_cash_intent.status,
            v_cash_intent.requested_amount_paise,
            v_cash_new_reserved,
            v_cash_intent.completed_amount_paise,
            v_cash_intent.available_until
        );
        v_upi_new_status := public._compute_intent_status_after_release(
            v_upi_intent.status,
            v_upi_intent.requested_amount_paise,
            v_upi_new_reserved,
            v_upi_intent.completed_amount_paise,
            v_upi_intent.available_until
        );

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_cash_new_reserved,
            status = v_cash_new_status,
            version = v_cash_intent.version + 1
        WHERE id = v_cash_intent.id;

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_upi_new_reserved,
            status = v_upi_new_status,
            version = v_upi_intent.version + 1
        WHERE id = v_upi_intent.id;

        INSERT INTO public.intent_status_history (
            intent_id, previous_status, new_status, changed_by_user_id, reason,
            snapshot_requested_paise, snapshot_reserved_paise, snapshot_completed_paise
        ) VALUES
        (
            v_cash_intent.id, v_cash_intent.status, v_cash_new_status, NULL,
            'Reserved capacity released after allocation expiry',
            v_cash_intent.requested_amount_paise, v_cash_new_reserved, v_cash_intent.completed_amount_paise
        ),
        (
            v_upi_intent.id, v_upi_intent.status, v_upi_new_status, NULL,
            'Reserved capacity released after allocation expiry',
            v_upi_intent.requested_amount_paise, v_upi_new_reserved, v_upi_intent.completed_amount_paise
        );

        UPDATE public.match_allocations
        SET status = 'expired',
            cancelled_at = COALESCE(cancelled_at, v_now),
            cancellation_reason = COALESCE(
                cancellation_reason,
                CASE
                    WHEN v_alloc.status = 'meeting_confirmed' THEN 'Confirmed meetup window elapsed'
                    ELSE 'Reservation expired'
                END
            )
        WHERE id = v_alloc.id
          AND status IN ('reserved', 'meeting_proposed', 'meeting_confirmed');

        IF v_session_id IS NOT NULL THEN
            UPDATE public.exchange_sessions
            SET status = 'cancelled'
            WHERE id = v_session_id
              AND status NOT IN ('completed', 'cancelled', 'disputed');

            UPDATE public.location_proposals
            SET status = 'withdrawn',
                responded_at = COALESCE(responded_at, v_now)
            WHERE exchange_session_id = v_session_id
              AND status = 'proposed';
        END IF;

        UPDATE public.conversations
        SET status = 'read_only'
        WHERE allocation_id = v_alloc.id
          AND status = 'active';

        INSERT INTO public.match_events (
            match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_alloc.match_request_id,
            v_alloc.id,
            NULL,
            'allocation.expired',
            pg_catalog.jsonb_build_object(
                'released_amount_paise', v_alloc.allocated_amount_paise,
                'expired_at', v_now
            )
        );

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb, dedup_key
        ) VALUES
        (
            v_alloc.cash_provider_user_id,
            'allocation_expired',
            'Reservation Expired',
            'A match reservation expired and reserved liquidity was released back to your intent.',
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'allocation_id', v_alloc.id,
                'released_amount_paise', v_alloc.allocated_amount_paise
            ),
            'alloc_expired:' || v_alloc.id::text || ':' || v_alloc.cash_provider_user_id::text
        ),
        (
            v_alloc.upi_provider_user_id,
            'allocation_expired',
            'Reservation Expired',
            'A match reservation expired and reserved liquidity was released back to your intent.',
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'allocation_id', v_alloc.id,
                'released_amount_paise', v_alloc.allocated_amount_paise
            ),
            'alloc_expired:' || v_alloc.id::text || ':' || v_alloc.upi_provider_user_id::text
        )
        ON CONFLICT (dedup_key) DO NOTHING;

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            NULL,
            'system',
            'allocation.expired',
            'match_allocations',
            v_alloc.id,
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'released_amount_paise', v_alloc.allocated_amount_paise
            )
        );

        v_expired_allocations := v_expired_allocations + 1;
    END LOOP;

    -- C. Expire overdue liquidity intents that carry zero open reservations
    FOR v_li IN
        SELECT *
        FROM public.liquidity_intents AS li
        WHERE li.status IN ('draft', 'active', 'paused')
          AND li.available_until <= v_now
          AND li.reserved_amount_paise = 0
          AND (p_scope_user_id IS NULL OR li.owner_user_id = p_scope_user_id)
        ORDER BY li.id ASC
        FOR UPDATE SKIP LOCKED
    LOOP
        UPDATE public.liquidity_intents
        SET status = 'expired',
            version = v_li.version + 1
        WHERE id = v_li.id
          AND status IN ('draft', 'active', 'paused')
          AND reserved_amount_paise = 0;

        IF FOUND THEN
            v_expired_intents := v_expired_intents + 1;

            INSERT INTO public.intent_status_history (
                intent_id, previous_status, new_status, changed_by_user_id, reason,
                snapshot_requested_paise, snapshot_reserved_paise, snapshot_completed_paise
            ) VALUES (
                v_li.id, v_li.status, 'expired', NULL,
                'Intent validity window ended',
                v_li.requested_amount_paise, v_li.reserved_amount_paise, v_li.completed_amount_paise
            );

            INSERT INTO public.audit_logs (
                actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
            ) VALUES (
                NULL,
                'system',
                'intent.expired',
                'liquidity_intents',
                v_li.id,
                pg_catalog.jsonb_build_object('previous_status', v_li.status)
            );
        END IF;
    END LOOP;

    RETURN pg_catalog.jsonb_build_object(
        'expired_requests', v_expired_requests,
        'expired_allocations', v_expired_allocations,
        'expired_intents', v_expired_intents,
        'executed_at', v_now
    );
END;
$$;

REVOKE ALL ON FUNCTION public._run_lifecycle_expiry(UUID)
    FROM PUBLIC, anon, authenticated;
