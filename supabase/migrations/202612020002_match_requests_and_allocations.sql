-- Stage 4 Phase 4 Migration: Match Requests & Atomic Reserve Allocations
-- Enforces bidirectional pending uniqueness, row-locked deterministic capacity
-- reservation across Cash <-> UPI intents, idempotency, least-privilege grants,
-- and strictly sanitized user-scoped read projections.
-- Does NOT implement chat, meeting coordination, exchange sessions, or payouts.

-- ============================================================================
-- 1. Least-Privilege Hardening & Bidirectional Pending Pair Uniqueness
-- ============================================================================
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.match_requests,
       public.match_allocations,
       public.match_events,
       public.exchange_sessions
    FROM authenticated, anon, PUBLIC;

REVOKE INSERT, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.notification_events
    FROM authenticated, anon, PUBLIC;

CREATE UNIQUE INDEX IF NOT EXISTS uq_match_requests_pending_unordered_pair
    ON public.match_requests (
        LEAST(requester_intent_id, target_intent_id),
        GREATEST(requester_intent_id, target_intent_id)
    )
    WHERE status = 'pending';

-- ============================================================================
-- 2. Internal Viewer-Scoped Projection Helper (never directly callable)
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
                'reservation_expires_at', ma.reservation_expires_at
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
    WHERE mr.id = p_request_id
      AND p_viewer_user_id IN (mr.requester_user_id, mr.target_user_id);
$$;

REVOKE ALL ON FUNCTION public._build_my_match_request_payload(UUID, UUID)
    FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 3. Create Match Request RPC: public.create_match_request(...)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.create_match_request(
    p_requester_intent_id UUID,
    p_target_intent_id UUID,
    p_proposed_amount_paise BIGINT,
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
    v_caller_profile_completed BOOLEAN;
    v_idem_key UUID := COALESCE(p_idempotency_key, gen_random_uuid());
    v_request_hash TEXT;
    v_existing_idem RECORD;
    v_req_intent public.liquidity_intents%ROWTYPE;
    v_tgt_intent public.liquidity_intents%ROWTYPE;
    v_row RECORD;
    v_tgt_account_status TEXT;
    v_tgt_profile_completed BOOLEAN;
    v_expires_at TIMESTAMPTZ;
    v_request_id UUID;
    v_response JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role, up.profile_completed
    INTO v_caller_user_id, v_caller_status, v_caller_role, v_caller_profile_completed
    FROM public.platform_users AS pu
    JOIN public.user_profiles AS up ON up.user_id = pu.id
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_caller_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Provision user identity first'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF COALESCE(v_caller_profile_completed, false) <> true THEN
        RAISE EXCEPTION 'PROFILE_INCOMPLETE: Complete your profile before requesting a match'
            USING ERRCODE = '42501';
    END IF;

    IF p_requester_intent_id IS NULL OR p_target_intent_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_INTENTS: Both requester and target intent IDs are required'
            USING ERRCODE = '22023';
    END IF;

    IF p_requester_intent_id = p_target_intent_id THEN
        RAISE EXCEPTION 'SELF_MATCH_NOT_ALLOWED: Cannot match an intent with itself'
            USING ERRCODE = '22023';
    END IF;

    IF p_proposed_amount_paise IS NULL OR p_proposed_amount_paise < 10000 THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Minimum proposed match amount is 10000 paise (INR 100)'
            USING ERRCODE = '22023';
    END IF;

    -- Idempotency replay protection
    IF p_idempotency_key IS NOT NULL THEN
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(v_caller_user_id::text || ':create_mr:' || p_idempotency_key::text, 0)
        );

        v_request_hash := pg_catalog.md5(
            pg_catalog.concat_ws(
                '|',
                p_requester_intent_id::text,
                p_target_intent_id::text,
                p_proposed_amount_paise::text
            )
        );

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_caller_user_id
          AND ik.operation_name = 'create_match_request'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different request parameters'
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

    -- Deterministic ordered row lock on both intents to prevent deadlocks
    FOR v_row IN
        SELECT *
        FROM public.liquidity_intents AS li
        WHERE li.id IN (p_requester_intent_id, p_target_intent_id)
        ORDER BY li.id ASC
        FOR UPDATE
    LOOP
        IF v_row.id = p_requester_intent_id THEN
            v_req_intent := v_row;
        ELSIF v_row.id = p_target_intent_id THEN
            v_tgt_intent := v_row;
        END IF;
    END LOOP;

    IF v_req_intent.id IS NULL OR v_tgt_intent.id IS NULL THEN
        RAISE EXCEPTION 'INTENT_NOT_FOUND: One or both intents do not exist'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_req_intent.owner_user_id <> v_caller_user_id THEN
        RAISE EXCEPTION 'NOT_INTENT_OWNER: You do not own the requester intent'
            USING ERRCODE = '42501';
    END IF;

    IF v_tgt_intent.owner_user_id = v_caller_user_id THEN
        RAISE EXCEPTION 'SELF_MATCH_NOT_ALLOWED: Cannot send a match request to your own intent'
            USING ERRCODE = '22023';
    END IF;

    SELECT pu.account_status, up.profile_completed
    INTO v_tgt_account_status, v_tgt_profile_completed
    FROM public.platform_users AS pu
    JOIN public.user_profiles AS up ON up.user_id = pu.id
    WHERE pu.id = v_tgt_intent.owner_user_id;

    IF v_tgt_account_status <> 'active' OR COALESCE(v_tgt_profile_completed, false) <> true THEN
        RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Target user is unavailable'
            USING ERRCODE = '55000';
    END IF;

    IF public.is_blocked_pair(v_caller_user_id, v_tgt_intent.owner_user_id) THEN
        RAISE EXCEPTION 'USER_BLOCKED: Cannot match with a blocked user'
            USING ERRCODE = '42501';
    END IF;

    IF v_req_intent.have_type = v_tgt_intent.have_type
       OR v_req_intent.need_type <> v_tgt_intent.have_type
       OR v_tgt_intent.need_type <> v_req_intent.have_type THEN
        RAISE EXCEPTION 'INCOMPATIBLE_INTENTS: Intents must have opposite Cash <-> UPI directions'
            USING ERRCODE = '22023';
    END IF;

    IF v_req_intent.status NOT IN ('active', 'partially_allocated')
       OR v_tgt_intent.status NOT IN ('active', 'partially_allocated')
       OR v_req_intent.available_until <= pg_catalog.now()
       OR v_tgt_intent.available_until <= pg_catalog.now() THEN
        RAISE EXCEPTION 'INTENT_NOT_ELIGIBLE: Both intents must be active or partially allocated and unexpired'
            USING ERRCODE = '55000';
    END IF;

    IF p_proposed_amount_paise > LEAST(v_req_intent.remaining_amount_paise, v_tgt_intent.remaining_amount_paise) THEN
        RAISE EXCEPTION 'INSUFFICIENT_REMAINING_LIQUIDITY: Proposed amount exceeds remaining available capacity'
            USING ERRCODE = '55000';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.match_requests AS mr
        WHERE LEAST(mr.requester_intent_id, mr.target_intent_id) = LEAST(p_requester_intent_id, p_target_intent_id)
          AND GREATEST(mr.requester_intent_id, mr.target_intent_id) = GREATEST(p_requester_intent_id, p_target_intent_id)
          AND mr.status = 'pending'
    ) THEN
        RAISE EXCEPTION 'DUPLICATE_PENDING_REQUEST: A pending match request already exists for this intent pair'
            USING ERRCODE = '23505';
    END IF;

    v_expires_at := LEAST(
        pg_catalog.now() + interval '15 minutes',
        v_req_intent.available_until,
        v_tgt_intent.available_until
    );

    INSERT INTO public.match_requests (
        requester_user_id,
        requester_intent_id,
        target_user_id,
        target_intent_id,
        proposed_amount_paise,
        status,
        idempotency_key,
        expires_at
    )
    VALUES (
        v_caller_user_id,
        v_req_intent.id,
        v_tgt_intent.owner_user_id,
        v_tgt_intent.id,
        p_proposed_amount_paise,
        'pending',
        v_idem_key,
        v_expires_at
    )
    RETURNING id INTO v_request_id;

    INSERT INTO public.match_events (
        match_request_id,
        actor_user_id,
        event_type,
        payload_jsonb
    )
    VALUES (
        v_request_id,
        v_caller_user_id,
        'match_request.created',
        pg_catalog.jsonb_build_object(
            'proposed_amount_paise', p_proposed_amount_paise,
            'expires_at', v_expires_at
        )
    );

    INSERT INTO public.notification_events (
        recipient_user_id,
        event_type,
        title,
        body,
        payload_jsonb
    )
    VALUES (
        v_tgt_intent.owner_user_id,
        'match_request_received',
        'New Match Request',
        'A peer proposed a liquidity match with your intent.',
        pg_catalog.jsonb_build_object(
            'match_request_id', v_request_id,
            'proposed_amount_paise', p_proposed_amount_paise
        )
    );

    INSERT INTO public.audit_logs (
        actor_user_id,
        actor_role,
        action,
        target_table,
        target_id,
        metadata_jsonb
    )
    VALUES (
        v_caller_user_id,
        v_caller_role,
        'match_request.created',
        'match_requests',
        v_request_id,
        pg_catalog.jsonb_build_object(
            'proposed_amount_paise', p_proposed_amount_paise
        )
    );

    v_response := public._build_my_match_request_payload(v_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        INSERT INTO public.idempotency_keys (
            user_id,
            operation_name,
            idempotency_key,
            request_hash,
            response_payload,
            status
        )
        VALUES (
            v_caller_user_id,
            'create_match_request',
            p_idempotency_key,
            v_request_hash,
            v_response,
            'completed'
        )
        ON CONFLICT (user_id, operation_name, idempotency_key) DO UPDATE
        SET response_payload = EXCLUDED.response_payload,
            status = 'completed';
    END IF;

    RETURN v_response;
END;
$$;

REVOKE ALL ON FUNCTION public.create_match_request(UUID, UUID, BIGINT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_match_request(UUID, UUID, BIGINT, UUID)
    TO authenticated;

-- ============================================================================
-- 4. Respond To Match Request RPC: accept / decline / withdraw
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

    -- Idempotency replay protection per caller & action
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

    -- Lock match_request row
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
            match_request_id,
            actor_user_id,
            event_type,
            payload_jsonb
        )
        VALUES (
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
            recipient_user_id,
            event_type,
            title,
            body,
            payload_jsonb
        )
        VALUES (
            v_notify_user_id,
            CASE WHEN v_action = 'decline' THEN 'match_request_declined' ELSE 'match_request_withdrawn' END,
            CASE WHEN v_action = 'decline' THEN 'Match Request Declined' ELSE 'Match Request Withdrawn' END,
            CASE WHEN v_action = 'decline' THEN 'The peer declined your match request.' ELSE 'The peer withdrew their match request.' END,
            pg_catalog.jsonb_build_object('match_request_id', v_mr.id)
        );

        INSERT INTO public.audit_logs (
            actor_user_id,
            actor_role,
            action,
            target_table,
            target_id,
            metadata_jsonb
        )
        VALUES (
            v_caller_user_id,
            v_caller_role,
            CASE WHEN v_action = 'decline' THEN 'match_request.declined' ELSE 'match_request.withdrawn' END,
            'match_requests',
            v_mr.id,
            pg_catalog.jsonb_build_object('action', v_action)
        );
    ELSE
        -- Action = 'accept': Lock both intents in deterministic id ASC order and reserve atomically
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

        INSERT INTO public.match_events (
            match_request_id,
            allocation_id,
            actor_user_id,
            event_type,
            payload_jsonb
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
            recipient_user_id,
            event_type,
            title,
            body,
            payload_jsonb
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
            actor_user_id,
            actor_role,
            action,
            target_table,
            target_id,
            metadata_jsonb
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
            user_id,
            operation_name,
            idempotency_key,
            request_hash,
            response_payload,
            status
        )
        VALUES (
            v_caller_user_id,
            'respond_to_match_request',
            p_idempotency_key,
            v_request_hash,
            v_response,
            'completed'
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
-- 5. Fetch Caller's Own Match Requests & Allocations RPC
-- ============================================================================
CREATE OR REPLACE FUNCTION public.get_my_match_requests(
    p_status_filter TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_filter TEXT := NULLIF(pg_catalog.lower(pg_catalog.btrim(COALESCE(p_status_filter, ''))), '');
    v_result JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status
    INTO v_caller_user_id, v_caller_status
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

    IF v_filter IS NOT NULL AND v_filter NOT IN (
        'pending', 'declined', 'withdrawn', 'expired', 'converted_to_allocation'
    ) THEN
        RAISE EXCEPTION 'INVALID_STATUS: Unsupported match request status filter'
            USING ERRCODE = '22023';
    END IF;

    SELECT COALESCE(
        pg_catalog.jsonb_agg(
            public._build_my_match_request_payload(mr.id, v_caller_user_id)
            ORDER BY mr.created_at DESC
        ),
        '[]'::jsonb
    )
    INTO v_result
    FROM public.match_requests AS mr
    WHERE v_caller_user_id IN (mr.requester_user_id, mr.target_user_id)
      AND (v_filter IS NULL OR mr.status = v_filter);

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_match_requests(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_match_requests(TEXT) TO authenticated;
