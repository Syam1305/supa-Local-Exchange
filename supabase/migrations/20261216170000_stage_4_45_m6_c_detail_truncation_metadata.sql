-- Stage 4.45 — Batch M6-C: Detail Message Truncation Metadata (Closes M-03)
-- Local forward migration after 20261216160000 (M6-B).
--
-- Updates `public.get_moderator_dispute_detail(UUID)` using a bounded `LIMIT 201`
-- scan on `idx_messages_conv_created_asc` to emit:
--   - `messages` (bounded to at most 200 chronologically ordered rows)
--   - `messages_truncated` (BOOLEAN: true iff > 200 messages exist)
--   - `messages_limit` (INT: 200)
--   - `returned_message_count` (INT: 0..200)
-- Preserves all M1/M2/M6-A/M6-B AAL2, self-exclusion, assignment-ownership,
-- anti-enumeration, and PII/location redaction invariants.

CREATE OR REPLACE FUNCTION public.get_moderator_dispute_detail(
    p_dispute_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_dispute public.disputes%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_conv public.conversations%ROWTYPE;
    v_cash_pu public.platform_users%ROWTYPE;
    v_upi_pu public.platform_users%ROWTYPE;
    v_cash_up public.user_profiles%ROWTYPE;
    v_upi_up public.user_profiles%ROWTYPE;
    v_cash_area VARCHAR(120);
    v_upi_area VARCHAR(120);
    v_proposals JSONB := '[]'::jsonb;
    v_timeline JSONB := '[]'::jsonb;
    v_messages JSONB := '[]'::jsonb;
    v_messages_truncated BOOLEAN := false;
    v_returned_message_count INT := 0;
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

    IF v_caller_role NOT IN ('moderator', 'admin') THEN
        RAISE EXCEPTION 'FORBIDDEN_MODERATOR_ONLY: Only active moderators or admins may inspect dispute details'
            USING ERRCODE = '42501';
    END IF;

    IF public._current_jwt_aal() IS DISTINCT FROM 'aal2'
       OR NOT public.is_moderator_or_admin() THEN
        RAISE EXCEPTION 'MFA_REQUIRED: Multi-factor authentication (aal2) is required for moderator access'
            USING ERRCODE = '42501';
    END IF;

    IF p_dispute_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_DISPUTE: Dispute ID is required'
            USING ERRCODE = '22023';
    END IF;

    SELECT *
    INTO v_dispute
    FROM public.disputes AS d
    WHERE d.id = p_dispute_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DISPUTE_ACCESS_DENIED: Dispute not found or not accessible'
            USING ERRCODE = '42501';
    END IF;

    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = v_dispute.allocation_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DISPUTE_ACCESS_DENIED: Dispute not found or not accessible'
            USING ERRCODE = '42501';
    END IF;

    -- Self-exclusion + strict assignment ownership gate (identical error to prevent enumeration)
    IF v_caller_user_id = v_dispute.opened_by_user_id
       OR v_caller_user_id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id)
       OR v_dispute.assigned_moderator_id IS DISTINCT FROM v_caller_user_id THEN
        RAISE EXCEPTION 'DISPUTE_ACCESS_DENIED: Dispute not found or not accessible'
            USING ERRCODE = '42501';
    END IF;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.allocation_id = v_alloc.id;

    SELECT *
    INTO v_conv
    FROM public.conversations AS c
    WHERE c.allocation_id = v_alloc.id;

    SELECT * INTO v_cash_pu FROM public.platform_users WHERE id = v_alloc.cash_provider_user_id;
    SELECT * INTO v_upi_pu FROM public.platform_users WHERE id = v_alloc.upi_provider_user_id;
    SELECT * INTO v_cash_up FROM public.user_profiles WHERE user_id = v_alloc.cash_provider_user_id;
    SELECT * INTO v_upi_up FROM public.user_profiles WHERE user_id = v_alloc.upi_provider_user_id;
    SELECT li.area_label INTO v_cash_area FROM public.liquidity_intents AS li WHERE li.id = v_alloc.cash_provider_intent_id;
    SELECT li.area_label INTO v_upi_area FROM public.liquidity_intents AS li WHERE li.id = v_alloc.upi_provider_intent_id;

    -- Meeting proposal summary (venue name + status + timestamps only; street address and exact_point redacted)
    IF v_session.id IS NOT NULL THEN
        SELECT COALESCE(
            pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'id', lp.id,
                    'status', lp.status,
                    'place_name', lp.place_name,
                    'proposed_by_role', CASE
                        WHEN lp.proposed_by_user_id = v_alloc.cash_provider_user_id THEN 'cash_provider'
                        WHEN lp.proposed_by_user_id = v_alloc.upi_provider_user_id THEN 'upi_provider'
                        ELSE 'unknown'
                    END,
                    'proposed_meet_at', lp.proposed_meet_at,
                    'is_public_place_attested', lp.is_public_place_attested,
                    'responded_at', lp.responded_at,
                    'created_at', lp.created_at
                )
                ORDER BY lp.created_at ASC, lp.id ASC
            ),
            '[]'::jsonb
        )
        INTO v_proposals
        FROM public.location_proposals AS lp
        WHERE lp.exchange_session_id = v_session.id
          AND lp.status IN ('proposed', 'approved');
    END IF;

    -- Objective timeline scoped strictly to this allocation / match request
    SELECT COALESCE(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'id', me.id,
                'event_type', me.event_type,
                'actor_role', CASE
                    WHEN me.actor_user_id IS NULL THEN 'system'
                    WHEN me.actor_user_id = v_alloc.cash_provider_user_id THEN 'cash_provider'
                    WHEN me.actor_user_id = v_alloc.upi_provider_user_id THEN 'upi_provider'
                    ELSE 'moderator'
                END,
                'payload', me.payload_jsonb,
                'created_at', me.created_at
            )
            ORDER BY me.created_at ASC, me.id ASC
        ),
        '[]'::jsonb
    )
    INTO v_timeline
    FROM public.match_events AS me
    WHERE me.allocation_id = v_alloc.id
       OR me.match_request_id = v_alloc.match_request_id;

    -- Scoped messages strictly for the disputed allocation's conversation (bounded 201-row probe)
    IF v_conv.id IS NOT NULL THEN
        WITH bounded_messages AS (
            SELECT
                msg.id,
                msg.sender_user_id,
                msg.body_text,
                msg.deleted_at,
                msg.created_at,
                row_number() OVER (ORDER BY msg.created_at ASC, msg.id ASC) AS rn
            FROM public.messages AS msg
            WHERE msg.conversation_id = v_conv.id
            ORDER BY msg.created_at ASC, msg.id ASC
            LIMIT 201
        ),
        page_messages AS (
            SELECT *
            FROM bounded_messages
            WHERE rn <= 200
        )
        SELECT
            COALESCE(
                (
                    SELECT pg_catalog.jsonb_agg(
                        pg_catalog.jsonb_build_object(
                            'id', pm.id,
                            'sender_public_id', CASE
                                WHEN pm.sender_user_id = v_alloc.cash_provider_user_id THEN v_cash_pu.public_id
                                WHEN pm.sender_user_id = v_alloc.upi_provider_user_id THEN v_upi_pu.public_id
                                ELSE 'Unknown'
                            END,
                            'sender_role', CASE
                                WHEN pm.sender_user_id = v_alloc.cash_provider_user_id THEN 'cash_provider'
                                WHEN pm.sender_user_id = v_alloc.upi_provider_user_id THEN 'upi_provider'
                                ELSE 'unknown'
                            END,
                            'body_text', CASE
                                WHEN pm.deleted_at IS NULL THEN pm.body_text
                                ELSE NULL
                            END,
                            'is_deleted', (pm.deleted_at IS NOT NULL),
                            'created_at', pm.created_at
                        )
                        ORDER BY pm.created_at ASC, pm.id ASC
                    )
                    FROM page_messages AS pm
                ),
                '[]'::jsonb
            ),
            (SELECT pg_catalog.count(*)::int > 200 FROM bounded_messages),
            (SELECT pg_catalog.count(*)::int FROM page_messages)
        INTO v_messages, v_messages_truncated, v_returned_message_count;
    END IF;

    RETURN pg_catalog.jsonb_build_object(
        'dispute', pg_catalog.jsonb_build_object(
            'id', v_dispute.id,
            'allocation_id', v_dispute.allocation_id,
            'status', v_dispute.status,
            'reason_code', v_dispute.reason_code,
            'description', v_dispute.description,
            'opened_by_public_id', CASE
                WHEN v_dispute.opened_by_user_id = v_alloc.cash_provider_user_id THEN v_cash_pu.public_id
                WHEN v_dispute.opened_by_user_id = v_alloc.upi_provider_user_id THEN v_upi_pu.public_id
                ELSE 'Unknown'
            END,
            'opened_by_role', CASE
                WHEN v_dispute.opened_by_user_id = v_alloc.cash_provider_user_id THEN 'cash_provider'
                WHEN v_dispute.opened_by_user_id = v_alloc.upi_provider_user_id THEN 'upi_provider'
                ELSE 'unknown'
            END,
            'assigned_moderator_id', v_dispute.assigned_moderator_id,
            'claimed_at', v_dispute.claimed_at,
            'resolution_summary', v_dispute.resolution_summary,
            'resolved_at', v_dispute.resolved_at,
            'created_at', v_dispute.created_at,
            'updated_at', v_dispute.updated_at
        ),
        'allocation', pg_catalog.jsonb_build_object(
            'id', v_alloc.id,
            'match_request_id', v_alloc.match_request_id,
            'allocated_amount_paise', v_alloc.allocated_amount_paise,
            'status', v_alloc.status,
            'reserved_at', v_alloc.reserved_at,
            'reservation_expires_at', v_alloc.reservation_expires_at,
            'cash_provider_confirmed_at', v_alloc.cash_provider_confirmed_at,
            'upi_provider_confirmed_at', v_alloc.upi_provider_confirmed_at,
            'completed_at', v_alloc.completed_at,
            'cancelled_at', v_alloc.cancelled_at,
            'cancellation_reason', v_alloc.cancellation_reason
        ),
        'session', CASE
            WHEN v_session.id IS NULL THEN NULL
            ELSE pg_catalog.jsonb_build_object(
                'id', v_session.id,
                'status', v_session.status,
                'scheduled_meet_at', v_session.scheduled_meet_at,
                'agreed_location_proposal_id', v_session.agreed_location_proposal_id
            )
        END,
        'participants', pg_catalog.jsonb_build_object(
            'cash_provider', pg_catalog.jsonb_build_object(
                'public_id', v_cash_pu.public_id,
                'display_name', v_cash_up.display_name,
                'preferred_city', v_cash_up.preferred_city,
                'reliability_tier', v_cash_up.reliability_tier,
                'completed_exchanges_count', v_cash_up.completed_exchanges_count,
                'cancelled_allocations_count', v_cash_up.cancelled_allocations_count,
                'disputed_allocations_count', v_cash_up.disputed_allocations_count,
                'area_label', v_cash_area
            ),
            'upi_provider', pg_catalog.jsonb_build_object(
                'public_id', v_upi_pu.public_id,
                'display_name', v_upi_up.display_name,
                'preferred_city', v_upi_up.preferred_city,
                'reliability_tier', v_upi_up.reliability_tier,
                'completed_exchanges_count', v_upi_up.completed_exchanges_count,
                'cancelled_allocations_count', v_upi_up.cancelled_allocations_count,
                'disputed_allocations_count', v_upi_up.disputed_allocations_count,
                'area_label', v_upi_area
            )
        ),
        'location_proposals', v_proposals,
        'timeline', v_timeline,
        'conversation', CASE
            WHEN v_conv.id IS NULL THEN NULL
            ELSE pg_catalog.jsonb_build_object(
                'id', v_conv.id,
                'status', v_conv.status
            )
        END,
        'messages', v_messages,
        'messages_truncated', v_messages_truncated,
        'messages_limit', 200,
        'returned_message_count', v_returned_message_count
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_moderator_dispute_detail(UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_moderator_dispute_detail(UUID)
    TO authenticated;
