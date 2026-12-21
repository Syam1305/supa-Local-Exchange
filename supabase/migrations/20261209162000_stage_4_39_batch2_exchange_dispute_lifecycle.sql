-- Stage 4.39 Batch 2 Forward-Only Migration:
-- Exchange Session Dispute Safety Lifecycle (F-08)
--
-- Confirms existing server-controlled moderator model:
--   - `public.platform_users.role` (`user` | `moderator` | `admin`) is non-writable
--     from client roles (`authenticated` holds SELECT only; `provision_user` sets
--     default `'user'`; `update_my_profile` edits `user_profiles` only).
--   - `public.is_moderator_or_admin()` (`SECURITY DEFINER`, safe search_path)
--     verifies `auth.uid()` maps to an active `moderator` or `admin` row in
--     `public.platform_users`.
--
-- Implements:
--   1. Participant dispute opening via `public.open_exchange_dispute(...)`
--      supporting `meeting_confirmed` (unexpired) and `in_progress` states,
--      freezing reserved liquidity, locking session chat to `read_only`,
--      revoking active temporary location shares, recording match/audit events,
--      and notifying the counterparty without auto-penalties or auto-release.
--   2. Moderator dispute resolution via `public.resolve_exchange_dispute(...)`
--      enforcing active moderator/admin authorization, conflict-of-interest
--      guard (`opened_by_user_id` and both allocation participants blocked),
--      deterministic row locking, single-application `resolved_completed` and
--      `resolved_cancelled` transitions, and full audit/session/notification logs.
--   3. Safe viewer-scoped `dispute` projection in `_build_my_match_request_payload`.

-- ============================================================================
-- 1. Update `_build_my_match_request_payload` With Viewer-Safe Dispute Projection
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
    WHERE mr.id = p_request_id
      AND p_viewer_user_id IN (mr.requester_user_id, mr.target_user_id);
$$;

REVOKE ALL ON FUNCTION public._build_my_match_request_payload(UUID, UUID)
    FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 2. Batch 2A: Participant Dispute Opening RPC `public.open_exchange_dispute`
-- ============================================================================
CREATE OR REPLACE FUNCTION public.open_exchange_dispute(
    p_allocation_id UUID,
    p_reason_code TEXT,
    p_description TEXT,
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
    v_reason_code TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_reason_code, '')));
    v_description TEXT := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_description, ''), '[[:cntrl:]]+', ' ', 'g')
    );
    v_request_hash TEXT;
    v_existing_idem RECORD;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_dispute public.disputes%ROWTYPE;
    v_counterparty_id UUID;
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

    IF v_reason_code NOT IN (
        'counterparty_unresponsive_after_confirmation',
        'amount_mismatch',
        'counterparty_no_show',
        'safety_incident',
        'other'
    ) THEN
        RAISE EXCEPTION 'INVALID_DISPUTE_REASON: Unsupported dispute reason code'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_description) < 10
       OR pg_catalog.char_length(v_description) > 2000 THEN
        RAISE EXCEPTION 'INVALID_DISPUTE_DESCRIPTION: Description must be between 10 and 2000 characters'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(v_caller_user_id::text || ':open_dispute:' || p_idempotency_key::text, 0)
        );

        v_request_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_allocation_id::text, v_reason_code, v_description)
        );

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_caller_user_id
          AND ik.operation_name = 'open_exchange_dispute'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different dispute parameters'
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

    -- Serialize concurrent dispute/completion/cancellation attempts on this allocation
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

    -- Backfill session if legacy record lacks one, then lock the session row
    INSERT INTO public.exchange_sessions (allocation_id, status)
    VALUES (
        v_alloc.id,
        CASE
            WHEN v_alloc.status = 'meeting_confirmed' THEN 'meeting_agreed'
            WHEN v_alloc.status = 'in_progress' THEN 'awaiting_dual_confirmation'
            WHEN v_alloc.status IN ('completed', 'resolved_completed') THEN 'completed'
            WHEN v_alloc.status = 'disputed' THEN 'disputed'
            WHEN v_alloc.status IN ('expired', 'resolved_cancelled') OR v_alloc.status LIKE 'cancelled_%' THEN 'cancelled'
            ELSE 'coordinating'
        END
    )
    ON CONFLICT (allocation_id) DO NOTHING;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.allocation_id = v_alloc.id
    FOR UPDATE;

    IF v_alloc.status = 'disputed'
       OR EXISTS (SELECT 1 FROM public.disputes AS d WHERE d.allocation_id = v_alloc.id) THEN
        RAISE EXCEPTION 'DISPUTE_ALREADY_EXISTS: A dispute already exists for this exchange'
            USING ERRCODE = '23505';
    END IF;

    -- Supported transitions per docs/architecture/ARCHITECTURE_DIAGRAMS.md §7:
    -- only `meeting_confirmed` (unexpired) and `in_progress` may enter `disputed`.
    IF v_alloc.status NOT IN ('meeting_confirmed', 'in_progress') THEN
        RAISE EXCEPTION 'DISPUTE_NOT_ALLOWED: Cannot open a dispute when allocation is in status %', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    IF v_session.id IS NULL
       OR v_session.status NOT IN ('meeting_agreed', 'ready_to_meet', 'awaiting_dual_confirmation') THEN
        RAISE EXCEPTION 'INVALID_SESSION_STATUS: Exchange session is not in a disputable state'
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

    BEGIN
        INSERT INTO public.disputes (
            allocation_id,
            opened_by_user_id,
            reason_code,
            description,
            status
        )
        VALUES (
            v_alloc.id,
            v_caller_user_id,
            v_reason_code,
            v_description,
            'open'
        )
        RETURNING * INTO v_dispute;
    EXCEPTION
        WHEN unique_violation THEN
            RAISE EXCEPTION 'DISPUTE_ALREADY_EXISTS: A dispute already exists for this exchange'
                USING ERRCODE = '23505';
    END;

    -- Freeze allocation and session into disputed state without touching reserved liquidity
    -- or applying automatic reputation penalties.
    UPDATE public.match_allocations
    SET status = 'disputed'
    WHERE id = v_alloc.id;

    UPDATE public.exchange_sessions
    SET status = 'disputed'
    WHERE id = v_session.id;

    UPDATE public.conversations
    SET status = 'read_only'
    WHERE allocation_id = v_alloc.id
      AND status = 'active';

    UPDATE public.temporary_location_shares
    SET status = 'revoked',
        revoked_at = COALESCE(revoked_at, v_now),
        current_point = NULL
    WHERE exchange_session_id = v_session.id
      AND status = 'active';

    INSERT INTO public.match_events (
        match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
    )
    VALUES (
        v_alloc.match_request_id,
        v_alloc.id,
        v_caller_user_id,
        'exchange.disputed',
        pg_catalog.jsonb_build_object(
            'dispute_id', v_dispute.id,
            'reason_code', v_dispute.reason_code,
            'previous_allocation_status', v_alloc.status,
            'opened_at', v_now
        )
    );

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb, dedup_key
    )
    VALUES (
        v_counterparty_id,
        'exchange_disputed',
        'Exchange Dispute Opened',
        'A participant opened a dispute on this exchange. Reserved capacity is frozen pending moderator review.',
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'dispute_id', v_dispute.id,
            'reason_code', v_dispute.reason_code
        ),
        'exchange_disputed:' || v_dispute.id::text || ':' || v_counterparty_id::text
    )
    ON CONFLICT (dedup_key) DO NOTHING;

    INSERT INTO public.audit_logs (
        actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
    )
    VALUES (
        v_caller_user_id,
        v_caller_role,
        'dispute.opened',
        'disputes',
        v_dispute.id,
        pg_catalog.jsonb_build_object(
            'allocation_id', v_alloc.id,
            'exchange_session_id', v_session.id,
            'reason_code', v_dispute.reason_code,
            'previous_allocation_status', v_alloc.status
        )
    );

    v_response := public._build_my_match_request_payload(v_alloc.match_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        INSERT INTO public.idempotency_keys (
            user_id, operation_name, idempotency_key, request_hash, response_payload, status
        ) VALUES (
            v_caller_user_id, 'open_exchange_dispute', p_idempotency_key, v_request_hash, v_response, 'completed'
        )
        ON CONFLICT (user_id, operation_name, idempotency_key) DO UPDATE
        SET response_payload = EXCLUDED.response_payload,
            status = 'completed';
    END IF;

    RETURN v_response;
END;
$$;

REVOKE ALL ON FUNCTION public.open_exchange_dispute(UUID, TEXT, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.open_exchange_dispute(UUID, TEXT, TEXT, UUID)
    TO authenticated;

-- ============================================================================
-- 3. Batch 2B: Moderator Dispute Resolution RPC `public.resolve_exchange_dispute`
-- ============================================================================
CREATE OR REPLACE FUNCTION public.resolve_exchange_dispute(
    p_dispute_id UUID,
    p_outcome TEXT,
    p_resolution_summary TEXT,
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
    v_outcome TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_outcome, '')));
    v_summary TEXT := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_resolution_summary, ''), '[[:cntrl:]]+', ' ', 'g')
    );
    v_request_hash TEXT;
    v_existing_idem RECORD;
    v_dispute public.disputes%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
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

    IF v_caller_role NOT IN ('moderator', 'admin')
       OR NOT public.is_moderator_or_admin() THEN
        RAISE EXCEPTION 'FORBIDDEN_MODERATOR_ONLY: Only active moderators or admins may resolve disputes'
            USING ERRCODE = '42501';
    END IF;

    IF p_dispute_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_DISPUTE: Dispute ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF v_outcome NOT IN ('resolved_completed', 'resolved_cancelled') THEN
        RAISE EXCEPTION 'INVALID_RESOLUTION_OUTCOME: Outcome must be resolved_completed or resolved_cancelled'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_summary) < 10
       OR pg_catalog.char_length(v_summary) > 2000 THEN
        RAISE EXCEPTION 'INVALID_RESOLUTION_SUMMARY: Resolution summary must be between 10 and 2000 characters'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(v_caller_user_id::text || ':resolve_dispute:' || p_idempotency_key::text, 0)
        );

        v_request_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_dispute_id::text, v_outcome, v_summary)
        );

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_caller_user_id
          AND ik.operation_name = 'resolve_exchange_dispute'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different resolution parameters'
                    USING ERRCODE = '23505';
            END IF;
            IF v_existing_idem.status = 'completed' AND v_existing_idem.response_payload IS NOT NULL THEN
                RETURN v_existing_idem.response_payload;
            END IF;
        END IF;
    END IF;

    -- Consistent locking order: dispute -> allocation -> session -> intents (id ASC)
    SELECT *
    INTO v_dispute
    FROM public.disputes AS d
    WHERE d.id = p_dispute_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DISPUTE_NOT_FOUND: Dispute record not found'
            USING ERRCODE = 'P0002';
    END IF;

    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = v_dispute.allocation_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_FOUND: Underlying allocation not found for dispute'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_user_id = v_dispute.opened_by_user_id
       OR v_caller_user_id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id) THEN
        RAISE EXCEPTION 'SELF_RESOLUTION_FORBIDDEN: Moderators cannot resolve disputes they opened or participated in'
            USING ERRCODE = '42501';
    END IF;

    IF v_dispute.status NOT IN ('open', 'under_review', 'appealed') THEN
        RAISE EXCEPTION 'DISPUTE_ALREADY_RESOLVED: Dispute is already in status %', v_dispute.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status <> 'disputed' THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION_STATUS: Allocation is not in disputed state (current: %)', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.allocation_id = v_alloc.id
    FOR UPDATE;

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

    IF v_outcome = 'resolved_completed' THEN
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
            'Allocated capacity completed via moderator dispute resolution',
            v_cash_intent.requested_amount_paise, v_cash_new_reserved, v_cash_new_completed
        ),
        (
            v_upi_intent.id, v_upi_intent.status, v_upi_new_status, v_caller_user_id,
            'Allocated capacity completed via moderator dispute resolution',
            v_upi_intent.requested_amount_paise, v_upi_new_reserved, v_upi_new_completed
        );

        UPDATE public.match_allocations
        SET status = 'resolved_completed',
            completed_at = COALESCE(completed_at, v_now)
        WHERE id = v_alloc.id
          AND status = 'disputed';

        IF v_session.id IS NOT NULL THEN
            UPDATE public.exchange_sessions
            SET status = 'completed'
            WHERE id = v_session.id;
        END IF;

        -- Apply objective completion reputation exactly once per user/allocation
        FOR v_prof_row IN
            SELECT user_id, completed_exchanges_count, cancelled_allocations_count,
                   disputed_allocations_count, reliability_tier
            FROM public.user_profiles
            WHERE user_id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id)
            ORDER BY user_id ASC
            FOR UPDATE
        LOOP
            IF NOT EXISTS (
                SELECT 1
                FROM public.reputation_events AS re
                WHERE re.user_id = v_prof_row.user_id
                  AND re.allocation_id = v_alloc.id
                  AND re.event_type = 'exchange_completed'
            ) THEN
                INSERT INTO public.reputation_events (
                    user_id, allocation_id, event_type, delta_completed, notes
                ) VALUES (
                    v_prof_row.user_id,
                    v_alloc.id,
                    'exchange_completed',
                    1,
                    'Dispute resolved as completed by moderator'
                );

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
            END IF;
        END LOOP;
    ELSE
        -- v_outcome = 'resolved_cancelled': release reserved liquidity back cleanly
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
            'Reserved capacity released via moderator dispute cancellation',
            v_cash_intent.requested_amount_paise, v_cash_new_reserved, v_cash_intent.completed_amount_paise
        ),
        (
            v_upi_intent.id, v_upi_intent.status, v_upi_new_status, v_caller_user_id,
            'Reserved capacity released via moderator dispute cancellation',
            v_upi_intent.requested_amount_paise, v_upi_new_reserved, v_upi_intent.completed_amount_paise
        );

        UPDATE public.match_allocations
        SET status = 'resolved_cancelled',
            cancelled_at = COALESCE(cancelled_at, v_now),
            cancellation_reason = pg_catalog.left(v_summary, 200)
        WHERE id = v_alloc.id
          AND status = 'disputed';

        IF v_session.id IS NOT NULL THEN
            UPDATE public.exchange_sessions
            SET status = 'cancelled'
            WHERE id = v_session.id;
        END IF;
    END IF;

    UPDATE public.conversations
    SET status = 'read_only'
    WHERE allocation_id = v_alloc.id
      AND status = 'active';

    UPDATE public.disputes
    SET status = v_outcome,
        resolution_summary = v_summary,
        resolved_by_admin_id = v_caller_user_id,
        resolved_at = v_now
    WHERE id = v_dispute.id;

    INSERT INTO public.match_events (
        match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
    ) VALUES (
        v_alloc.match_request_id,
        v_alloc.id,
        v_caller_user_id,
        CASE WHEN v_outcome = 'resolved_completed' THEN 'dispute.resolved_completed' ELSE 'dispute.resolved_cancelled' END,
        pg_catalog.jsonb_build_object(
            'dispute_id', v_dispute.id,
            'outcome', v_outcome,
            'resolved_at', v_now,
            'allocated_amount_paise', v_alloc.allocated_amount_paise
        )
    );

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb, dedup_key
    ) VALUES
    (
        v_alloc.cash_provider_user_id,
        CASE WHEN v_outcome = 'resolved_completed' THEN 'dispute_resolved_completed' ELSE 'dispute_resolved_cancelled' END,
        'Exchange Dispute Resolved',
        CASE
            WHEN v_outcome = 'resolved_completed' THEN 'A moderator resolved this disputed exchange as completed.'
            ELSE 'A moderator resolved this disputed exchange as cancelled and released reserved capacity.'
        END,
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'dispute_id', v_dispute.id,
            'outcome', v_outcome
        ),
        'dispute_resolved:' || v_dispute.id::text || ':' || v_outcome || ':' || v_alloc.cash_provider_user_id::text
    ),
    (
        v_alloc.upi_provider_user_id,
        CASE WHEN v_outcome = 'resolved_completed' THEN 'dispute_resolved_completed' ELSE 'dispute_resolved_cancelled' END,
        'Exchange Dispute Resolved',
        CASE
            WHEN v_outcome = 'resolved_completed' THEN 'A moderator resolved this disputed exchange as completed.'
            ELSE 'A moderator resolved this disputed exchange as cancelled and released reserved capacity.'
        END,
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'dispute_id', v_dispute.id,
            'outcome', v_outcome
        ),
        'dispute_resolved:' || v_dispute.id::text || ':' || v_outcome || ':' || v_alloc.upi_provider_user_id::text
    )
    ON CONFLICT (dedup_key) DO NOTHING;

    INSERT INTO public.audit_logs (
        actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
    ) VALUES (
        v_caller_user_id,
        v_caller_role,
        CASE WHEN v_outcome = 'resolved_completed' THEN 'dispute.resolved_completed' ELSE 'dispute.resolved_cancelled' END,
        'disputes',
        v_dispute.id,
        pg_catalog.jsonb_build_object(
            'allocation_id', v_alloc.id,
            'exchange_session_id', v_session.id,
            'outcome', v_outcome,
            'allocated_amount_paise', v_alloc.allocated_amount_paise
        )
    );

    v_response := pg_catalog.jsonb_build_object(
        'dispute_id', v_dispute.id,
        'allocation_id', v_alloc.id,
        'status', v_outcome,
        'allocation_status', v_outcome,
        'resolved_at', v_now,
        'allocated_amount_paise', v_alloc.allocated_amount_paise
    );

    IF p_idempotency_key IS NOT NULL THEN
        INSERT INTO public.idempotency_keys (
            user_id, operation_name, idempotency_key, request_hash, response_payload, status
        ) VALUES (
            v_caller_user_id, 'resolve_exchange_dispute', p_idempotency_key, v_request_hash, v_response, 'completed'
        )
        ON CONFLICT (user_id, operation_name, idempotency_key) DO UPDATE
        SET response_payload = EXCLUDED.response_payload,
            status = 'completed';
    END IF;

    RETURN v_response;
END;
$$;

REVOKE ALL ON FUNCTION public.resolve_exchange_dispute(UUID, TEXT, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_exchange_dispute(UUID, TEXT, TEXT, UUID)
    TO authenticated;
