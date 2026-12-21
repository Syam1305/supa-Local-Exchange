-- LocalExchange — January 10 Sprint Day 3 (GAP-01)
-- Forward-only migration adding secure idempotent conversation creation on match
-- acceptance, server-derived messaging/read-cursor RPCs, and Realtime publication.

-- ============================================================================
-- 1. Internal Helpers (Never executable by PUBLIC, anon, or authenticated)
-- ============================================================================

CREATE OR REPLACE FUNCTION public._ensure_allocation_conversation(
    p_allocation_id UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_alloc public.match_allocations%ROWTYPE;
    v_conv_id UUID;
    v_initial_status TEXT;
BEGIN
    IF p_allocation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION: Allocation ID is required'
            USING ERRCODE = '22023';
    END IF;

    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = p_allocation_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_FOUND: Allocation does not exist'
            USING ERRCODE = 'P0002';
    END IF;

    v_initial_status := CASE
        WHEN v_alloc.status IN ('reserved', 'meeting_proposed', 'meeting_confirmed', 'in_progress')
            THEN 'active'
        ELSE 'read_only'
    END;

    INSERT INTO public.conversations (allocation_id, status)
    VALUES (v_alloc.id, v_initial_status)
    ON CONFLICT (allocation_id) DO NOTHING;

    SELECT c.id
    INTO v_conv_id
    FROM public.conversations AS c
    WHERE c.allocation_id = v_alloc.id;

    INSERT INTO public.conversation_participants (conversation_id, user_id)
    VALUES
        (v_conv_id, v_alloc.cash_provider_user_id),
        (v_conv_id, v_alloc.upi_provider_user_id)
    ON CONFLICT (conversation_id, user_id) DO NOTHING;

    RETURN v_conv_id;
END;
$$;

REVOKE ALL ON FUNCTION public._ensure_allocation_conversation(UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._ensure_allocation_conversation(UUID)
    TO postgres, service_role;

CREATE OR REPLACE FUNCTION public._build_conversation_summary(
    p_conversation_id UUID,
    p_viewer_user_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT pg_catalog.jsonb_build_object(
        'id', c.id,
        'allocation_id', c.allocation_id,
        'match_request_id', ma.match_request_id,
        'status', c.status,
        'allocation_status', ma.status,
        'allocated_amount_paise', ma.allocated_amount_paise,
        'viewer_is_cash_provider', (ma.cash_provider_user_id = p_viewer_user_id),
        'counterparty_public_id', cp_pu.public_id,
        'counterparty_display_name', cp_up.display_name,
        'counterparty_preferred_city', cp_up.preferred_city,
        'counterparty_reliability_tier', cp_up.reliability_tier,
        'last_read_at', viewer_cp.last_read_at,
        'is_muted', viewer_cp.is_muted,
        'unread_count', (
            SELECT pg_catalog.count(*)::int
            FROM public.messages AS m
            WHERE m.conversation_id = c.id
              AND m.sender_user_id <> p_viewer_user_id
              AND m.deleted_at IS NULL
              AND m.created_at > COALESCE(viewer_cp.last_read_at, '-infinity'::timestamptz)
        ),
        'last_message_preview', CASE
            WHEN lm.id IS NULL THEN NULL
            WHEN lm.deleted_at IS NOT NULL THEN 'Message deleted'
            ELSE pg_catalog.left(lm.body_text, 120)
        END,
        'last_message_at', lm.created_at,
        'last_message_from_me', CASE
            WHEN lm.id IS NULL THEN NULL
            ELSE (lm.sender_user_id = p_viewer_user_id)
        END,
        'created_at', c.created_at,
        'updated_at', c.updated_at
    )
    FROM public.conversations AS c
    JOIN public.conversation_participants AS viewer_cp
      ON viewer_cp.conversation_id = c.id
     AND viewer_cp.user_id = p_viewer_user_id
    JOIN public.match_allocations AS ma
      ON ma.id = c.allocation_id
    JOIN public.platform_users AS cp_pu
      ON cp_pu.id = CASE
          WHEN ma.cash_provider_user_id = p_viewer_user_id THEN ma.upi_provider_user_id
          ELSE ma.cash_provider_user_id
      END
    JOIN public.user_profiles AS cp_up
      ON cp_up.user_id = cp_pu.id
    LEFT JOIN LATERAL (
        SELECT m.id, m.sender_user_id, m.body_text, m.deleted_at, m.created_at
        FROM public.messages AS m
        WHERE m.conversation_id = c.id
        ORDER BY m.created_at DESC, m.id DESC
        LIMIT 1
    ) AS lm ON true
    WHERE c.id = p_conversation_id
      AND p_viewer_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id);
$$;

REVOKE ALL ON FUNCTION public._build_conversation_summary(UUID, UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._build_conversation_summary(UUID, UUID)
    TO postgres, service_role;

-- ============================================================================
-- 2. Expose Conversation Reference in _build_my_match_request_payload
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
                'dispute', CASE
                    WHEN d.id IS NULL THEN NULL
                    ELSE pg_catalog.jsonb_build_object(
                        'id', d.id,
                        'reason_code', d.reason_code,
                        'description', d.description,
                        'status', d.status,
                        'opened_by_me', (d.opened_by_user_id = p_viewer_user_id),
                        'resolution_summary', d.resolution_summary,
                        'resolved_at', d.resolved_at,
                        'created_at', d.created_at,
                        'updated_at', d.updated_at
                    )
                END,
                'conversation', CASE
                    WHEN c.id IS NULL THEN NULL
                    ELSE pg_catalog.jsonb_build_object(
                        'id', c.id,
                        'allocation_id', c.allocation_id,
                        'status', c.status,
                        'unread_count', (
                            SELECT pg_catalog.count(*)::int
                            FROM public.messages AS m
                            LEFT JOIN public.conversation_participants AS conv_cp
                              ON conv_cp.conversation_id = c.id
                             AND conv_cp.user_id = p_viewer_user_id
                            WHERE m.conversation_id = c.id
                              AND m.sender_user_id <> p_viewer_user_id
                              AND m.deleted_at IS NULL
                              AND m.created_at > COALESCE(conv_cp.last_read_at, '-infinity'::timestamptz)
                        ),
                        'created_at', c.created_at,
                        'updated_at', c.updated_at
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
                                ORDER BY
                                    CASE lp.status
                                        WHEN 'approved' THEN 0
                                        WHEN 'proposed' THEN 1
                                        WHEN 'rejected' THEN 2
                                        WHEN 'withdrawn' THEN 3
                                        WHEN 'superseded' THEN 4
                                        ELSE 5
                                    END,
                                    lp.created_at DESC,
                                    lp.id DESC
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
                    ORDER BY me.created_at DESC, me.id DESC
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
    LEFT JOIN public.disputes AS d ON d.allocation_id = ma.id
    LEFT JOIN public.conversations AS c ON c.allocation_id = ma.id
    WHERE mr.id = p_request_id
      AND p_viewer_user_id IN (mr.requester_user_id, mr.target_user_id);
$$;

REVOKE ALL ON FUNCTION public._build_my_match_request_payload(UUID, UUID)
    FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 3. Auto-create Conversation & Participants Inside respond_to_match_request
-- ============================================================================

CREATE OR REPLACE FUNCTION public.respond_to_match_request(
    p_match_request_id uuid,
    p_action text,
    p_idempotency_key uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_action TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_action, '')));
    v_idem_key UUID := COALESCE(p_idempotency_key, gen_random_uuid());
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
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
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'respond_to_match_request',
                p_match_request_id,
                v_action
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_match_request_id::text, v_action)
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'respond_to_match_request',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different action'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN public._build_my_match_request_payload(p_match_request_id, v_caller_user_id);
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

        PERFORM public._ensure_allocation_conversation(v_allocation_id);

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
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'respond_to_match_request',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$;

REVOKE ALL ON FUNCTION public.respond_to_match_request(uuid, text, uuid)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.respond_to_match_request(uuid, text, uuid)
    TO authenticated, service_role;

-- ============================================================================
-- 4. Client Conversation & Messaging RPCs (Server-Derived Identity Only)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.ensure_exchange_conversation(
    p_allocation_id UUID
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
    v_alloc public.match_allocations%ROWTYPE;
    v_conv_id UUID;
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

    IF p_allocation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION: Allocation ID is required'
            USING ERRCODE = '22023';
    END IF;

    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = p_allocation_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id);

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_FOUND: Allocation not found for caller'
            USING ERRCODE = 'P0002';
    END IF;

    v_conv_id := public._ensure_allocation_conversation(v_alloc.id);
    RETURN public._build_conversation_summary(v_conv_id, v_caller_user_id);
END;
$$;

REVOKE ALL ON FUNCTION public.ensure_exchange_conversation(UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ensure_exchange_conversation(UUID)
    TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.get_my_conversations()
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

    SELECT COALESCE(
        pg_catalog.jsonb_agg(
            sub.summary
            ORDER BY sub.sort_ts DESC, sub.conv_id DESC
        ),
        '[]'::jsonb
    )
    INTO v_result
    FROM (
        SELECT
            c.id AS conv_id,
            COALESCE(
                (
                    SELECT MAX(m.created_at)
                    FROM public.messages AS m
                    WHERE m.conversation_id = c.id
                ),
                c.updated_at
            ) AS sort_ts,
            public._build_conversation_summary(c.id, v_caller_user_id) AS summary
        FROM public.conversation_participants AS cp
        JOIN public.conversations AS c
          ON c.id = cp.conversation_id
        JOIN public.match_allocations AS ma
          ON ma.id = c.allocation_id
        WHERE cp.user_id = v_caller_user_id
          AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
    ) AS sub
    WHERE sub.summary IS NOT NULL;

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_conversations()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_conversations()
    TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.get_conversation_messages(
    p_conversation_id UUID,
    p_before_created_at TIMESTAMPTZ DEFAULT NULL,
    p_limit INT DEFAULT 50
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
    v_limit INT := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 100);
    v_is_member BOOLEAN;
    v_conv_summary JSONB;
    v_has_more BOOLEAN := false;
    v_messages JSONB;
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

    IF p_conversation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_CONVERSATION: Conversation ID is required'
            USING ERRCODE = '22023';
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM public.conversation_participants AS cp
        JOIN public.conversations AS c
          ON c.id = cp.conversation_id
        JOIN public.match_allocations AS ma
          ON ma.id = c.allocation_id
        WHERE cp.conversation_id = p_conversation_id
          AND cp.user_id = v_caller_user_id
          AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
    ) INTO v_is_member;

    IF NOT v_is_member THEN
        RAISE EXCEPTION 'UNAUTHORIZED: You do not have access to this conversation'
            USING ERRCODE = '42501';
    END IF;

    v_conv_summary := public._build_conversation_summary(p_conversation_id, v_caller_user_id);

    WITH page_plus_one AS (
        SELECT
            m.id,
            m.conversation_id,
            pu.public_id AS sender_public_id,
            (m.sender_user_id = v_caller_user_id) AS is_mine,
            CASE WHEN m.deleted_at IS NULL THEN m.body_text ELSE NULL END AS body_text,
            m.client_message_id,
            m.deleted_at,
            m.created_at
        FROM public.messages AS m
        JOIN public.platform_users AS pu
          ON pu.id = m.sender_user_id
        WHERE m.conversation_id = p_conversation_id
          AND (p_before_created_at IS NULL OR m.created_at < p_before_created_at)
        ORDER BY m.created_at DESC, m.id DESC
        LIMIT v_limit + 1
    ),
    bounded AS (
        SELECT *
        FROM page_plus_one
        ORDER BY created_at DESC, id DESC
        LIMIT v_limit
    )
    SELECT
        (SELECT count(*) > v_limit FROM page_plus_one),
        COALESCE(
            (
                SELECT pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object(
                        'id', b.id,
                        'conversation_id', b.conversation_id,
                        'sender_public_id', b.sender_public_id,
                        'is_mine', b.is_mine,
                        'body_text', b.body_text,
                        'client_message_id', b.client_message_id,
                        'deleted_at', b.deleted_at,
                        'created_at', b.created_at
                    )
                    ORDER BY b.created_at ASC, b.id ASC
                )
                FROM bounded AS b
            ),
            '[]'::jsonb
        )
    INTO v_has_more, v_messages;

    RETURN pg_catalog.jsonb_build_object(
        'conversation', v_conv_summary,
        'messages', v_messages,
        'has_more', v_has_more
    );
END;
$$;

REVOKE ALL ON FUNCTION public.get_conversation_messages(UUID, TIMESTAMPTZ, INT)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_conversation_messages(UUID, TIMESTAMPTZ, INT)
    TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.send_exchange_message(
    p_conversation_id UUID,
    p_body_text TEXT,
    p_client_message_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, private, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := pg_catalog.now();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_public_id TEXT;
    v_conv public.conversations%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_counterparty_id UUID;
    v_client_msg_id UUID := COALESCE(p_client_message_id, gen_random_uuid());
    v_body TEXT := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_body_text, ''), E'[\\x00-\\x09\\x0B-\\x1F\\x7F]+', ' ', 'g')
    );
    v_existing public.messages%ROWTYPE;
    v_inserted public.messages%ROWTYPE;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.public_id
    INTO v_caller_user_id, v_caller_status, v_caller_public_id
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

    IF p_conversation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_CONVERSATION: Conversation ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_body) < 1 OR pg_catalog.char_length(v_body) > 2000 THEN
        RAISE EXCEPTION 'INVALID_MESSAGE_BODY: Message must be between 1 and 2000 characters'
            USING ERRCODE = '22023';
    END IF;

    SELECT c.*
    INTO v_conv
    FROM public.conversations AS c
    WHERE c.id = p_conversation_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Conversation not accessible'
            USING ERRCODE = '42501';
    END IF;

    SELECT ma.*
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = v_conv.allocation_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id);

    IF NOT FOUND OR NOT EXISTS (
        SELECT 1
        FROM public.conversation_participants AS cp
        WHERE cp.conversation_id = v_conv.id
          AND cp.user_id = v_caller_user_id
    ) THEN
        RAISE EXCEPTION 'UNAUTHORIZED: You are not a participant in this conversation'
            USING ERRCODE = '42501';
    END IF;

    IF v_conv.status <> 'active'
       OR v_alloc.status NOT IN ('reserved', 'meeting_proposed', 'meeting_confirmed', 'in_progress')
       OR private.is_blocked_pair(v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id) THEN
        RAISE EXCEPTION 'CONVERSATION_UNAVAILABLE: Messaging is unavailable because this exchange is frozen or blocked'
            USING ERRCODE = '42501';
    END IF;

    SELECT m.*
    INTO v_existing
    FROM public.messages AS m
    WHERE m.conversation_id = v_conv.id
      AND m.sender_user_id = v_caller_user_id
      AND m.client_message_id = v_client_msg_id;

    IF FOUND THEN
        IF v_existing.body_text <> v_body THEN
            RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Client message ID reused with different message text'
                USING ERRCODE = '23505';
        END IF;

        RETURN pg_catalog.jsonb_build_object(
            'id', v_existing.id,
            'conversation_id', v_existing.conversation_id,
            'sender_public_id', v_caller_public_id,
            'is_mine', true,
            'body_text', CASE WHEN v_existing.deleted_at IS NULL THEN v_existing.body_text ELSE NULL END,
            'client_message_id', v_existing.client_message_id,
            'deleted_at', v_existing.deleted_at,
            'created_at', v_existing.created_at
        );
    END IF;

    INSERT INTO public.messages (
        conversation_id,
        sender_user_id,
        body_text,
        client_message_id,
        created_at
    ) VALUES (
        v_conv.id,
        v_caller_user_id,
        v_body,
        v_client_msg_id,
        v_now
    )
    RETURNING * INTO v_inserted;

    UPDATE public.conversations
    SET updated_at = v_now
    WHERE id = v_conv.id;

    UPDATE public.conversation_participants
    SET last_read_at = GREATEST(COALESCE(last_read_at, '-infinity'::timestamptz), v_now)
    WHERE conversation_id = v_conv.id
      AND user_id = v_caller_user_id;

    v_counterparty_id := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN v_alloc.upi_provider_user_id
        ELSE v_alloc.cash_provider_user_id
    END;

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb, dedup_key
    ) VALUES (
        v_counterparty_id,
        'new_message',
        'New Exchange Message',
        pg_catalog.left(v_body, 100),
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'conversation_id', v_conv.id,
            'message_id', v_inserted.id
        ),
        'new_message:' || v_inserted.id::text || ':' || v_counterparty_id::text
    )
    ON CONFLICT (dedup_key) DO NOTHING;

    RETURN pg_catalog.jsonb_build_object(
        'id', v_inserted.id,
        'conversation_id', v_inserted.conversation_id,
        'sender_public_id', v_caller_public_id,
        'is_mine', true,
        'body_text', v_inserted.body_text,
        'client_message_id', v_inserted.client_message_id,
        'deleted_at', v_inserted.deleted_at,
        'created_at', v_inserted.created_at
    );
END;
$$;

REVOKE ALL ON FUNCTION public.send_exchange_message(UUID, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.send_exchange_message(UUID, TEXT, UUID)
    TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.delete_my_exchange_message(
    p_message_id UUID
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
    v_caller_public_id TEXT;
    v_msg public.messages%ROWTYPE;
    v_conv public.conversations%ROWTYPE;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.public_id
    INTO v_caller_user_id, v_caller_status, v_caller_public_id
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

    IF p_message_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_MESSAGE: Message ID is required'
            USING ERRCODE = '22023';
    END IF;

    SELECT m.*
    INTO v_msg
    FROM public.messages AS m
    WHERE m.id = p_message_id
      AND m.sender_user_id = v_caller_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Message not found for caller'
            USING ERRCODE = '42501';
    END IF;

    SELECT c.*
    INTO v_conv
    FROM public.conversations AS c
    WHERE c.id = v_msg.conversation_id;

    IF NOT FOUND OR v_conv.status <> 'active' THEN
        RAISE EXCEPTION 'CONVERSATION_UNAVAILABLE: Messages cannot be deleted when conversation is frozen'
            USING ERRCODE = '42501';
    END IF;

    UPDATE public.messages
    SET deleted_at = COALESCE(deleted_at, v_now)
    WHERE id = v_msg.id
    RETURNING * INTO v_msg;

    RETURN pg_catalog.jsonb_build_object(
        'id', v_msg.id,
        'conversation_id', v_msg.conversation_id,
        'sender_public_id', v_caller_public_id,
        'is_mine', true,
        'body_text', NULL,
        'client_message_id', v_msg.client_message_id,
        'deleted_at', v_msg.deleted_at,
        'created_at', v_msg.created_at
    );
END;
$$;

REVOKE ALL ON FUNCTION public.delete_my_exchange_message(UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_my_exchange_message(UUID)
    TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.mark_conversation_read(
    p_conversation_id UUID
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
    v_last_read_at TIMESTAMPTZ;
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

    IF p_conversation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_CONVERSATION: Conversation ID is required'
            USING ERRCODE = '22023';
    END IF;

    UPDATE public.conversation_participants
    SET last_read_at = GREATEST(COALESCE(last_read_at, '-infinity'::timestamptz), v_now)
    WHERE conversation_id = p_conversation_id
      AND user_id = v_caller_user_id
    RETURNING last_read_at INTO v_last_read_at;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Conversation not found for caller'
            USING ERRCODE = '42501';
    END IF;

    RETURN pg_catalog.jsonb_build_object(
        'conversation_id', p_conversation_id,
        'last_read_at', v_last_read_at
    );
END;
$$;

REVOKE ALL ON FUNCTION public.mark_conversation_read(UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_conversation_read(UUID)
    TO authenticated, service_role;

-- ============================================================================
-- 5. Idempotent Backfill for Legacy Accepted Allocations + Realtime Guard
-- ============================================================================

DO $$
DECLARE
    v_alloc_id UUID;
BEGIN
    FOR v_alloc_id IN
        SELECT ma.id
        FROM public.match_allocations AS ma
        LEFT JOIN public.conversations AS c
          ON c.allocation_id = ma.id
        WHERE c.id IS NULL
    LOOP
        PERFORM public._ensure_allocation_conversation(v_alloc_id);
    END LOOP;
END;
$$;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
        IF NOT EXISTS (
            SELECT 1 FROM pg_publication_tables
            WHERE pubname = 'supabase_realtime'
              AND schemaname = 'public'
              AND tablename = 'conversations'
        ) THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE public.conversations;
        END IF;

        IF NOT EXISTS (
            SELECT 1 FROM pg_publication_tables
            WHERE pubname = 'supabase_realtime'
              AND schemaname = 'public'
              AND tablename = 'messages'
        ) THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE public.messages;
        END IF;
    END IF;
END;
$$;
