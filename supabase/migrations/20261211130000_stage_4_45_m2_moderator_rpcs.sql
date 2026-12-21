-- Stage 4.45 — Batch M2: Moderator Dashboard Read RPCs & Queue Indexes
-- Local-only forward migration after 20261211120000 (M1).
-- Implements strictly scoped, privacy-preserving read interfaces:
--   1. public.get_my_moderation_capabilities()
--   2. public.get_moderator_dispute_queue(...)
--   3. public.get_moderator_dispute_detail(...)
--
-- Privacy & Security Rules:
--   - Server-verified auth.uid() + platform_users + JWT `aal2` assurance only
--   - Zero phone numbers, UPI IDs, auth_user_id UIDs, or exact GPS coordinates
--   - Unassigned moderators cannot enumerate other moderators' claimed cases
--   - Detail RPC enforces assignment ownership and fails uniformly without oracle
--   - All reads are side-effect-free (`STABLE SECURITY DEFINER`, pinned search_path)

-- ============================================================================
-- 1. Deterministic Queue & Evidence Timeline Indexes
-- ============================================================================
CREATE INDEX IF NOT EXISTS idx_disputes_queue_order
    ON public.disputes (status, assigned_moderator_id, created_at ASC, id ASC);

CREATE INDEX IF NOT EXISTS idx_disputes_assigned_created
    ON public.disputes (assigned_moderator_id, created_at ASC, id ASC)
    WHERE assigned_moderator_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_match_events_alloc_created_id
    ON public.match_events (allocation_id, created_at ASC, id ASC)
    WHERE allocation_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_messages_conv_created_asc
    ON public.messages (conversation_id, created_at ASC, id ASC);

-- ============================================================================
-- 2. RPC A: public.get_my_moderation_capabilities()
-- ============================================================================
CREATE OR REPLACE FUNCTION public.get_my_moderation_capabilities()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_id UUID;
    v_account_status TEXT;
    v_role TEXT;
    v_aal TEXT := public._current_jwt_aal();
    v_aal_verified BOOLEAN := (v_aal = 'aal2');
    v_is_active BOOLEAN := false;
    v_is_priv_role BOOLEAN := false;
    v_can_moderate BOOLEAN := false;
    v_is_admin BOOLEAN := false;
    v_reason TEXT;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_caller_id, v_account_status, v_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    v_is_active := (v_caller_id IS NOT NULL AND v_account_status = 'active');
    v_is_priv_role := (v_caller_id IS NOT NULL AND v_role IN ('moderator', 'admin'));
    v_can_moderate := (
        v_is_active
        AND v_is_priv_role
        AND v_aal_verified
        AND public.is_moderator_or_admin()
    );
    v_is_admin := (
        v_can_moderate
        AND v_role = 'admin'
        AND public.is_admin_user()
    );

    v_reason := CASE
        WHEN v_caller_id IS NULL THEN 'not_provisioned'
        WHEN v_account_status <> 'active' THEN 'account_inactive'
        WHEN v_role NOT IN ('moderator', 'admin') THEN 'not_moderator'
        WHEN NOT v_aal_verified THEN 'mfa_required'
        WHEN NOT v_can_moderate THEN 'denied'
        ELSE 'authorized'
    END;

    RETURN pg_catalog.jsonb_build_object(
        'is_authenticated', true,
        'is_provisioned', (v_caller_id IS NOT NULL),
        'is_active', v_is_active,
        'account_status', COALESCE(v_account_status, 'unprovisioned'),
        'role', COALESCE(v_role, 'user'),
        'is_privileged_role', v_is_priv_role,
        'is_admin', v_is_admin,
        'aal_verified', v_aal_verified,
        'can_access_moderation', v_can_moderate,
        'can_claim_disputes', v_can_moderate,
        'can_resolve_disputes', v_can_moderate,
        'can_view_all_assigned', v_is_admin,
        'reason', v_reason
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_my_moderation_capabilities()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_moderation_capabilities()
    TO authenticated;

-- ============================================================================
-- 3. RPC B: public.get_moderator_dispute_queue(...)
-- ============================================================================
-- Queue visibility policy:
--   - Requires active `moderator` or `admin` with server-verified `aal2`.
--   - Self-involved disputes (caller is opener, cash_provider, or upi_provider)
--     are ALWAYS excluded.
--   - Regular `moderator` callers see:
--       * Unclaimed `open` disputes (`assigned_moderator_id IS NULL`)
--       * Active `under_review` / `appealed` disputes assigned to themselves
--       * Terminal (`resolved_completed`, `resolved_cancelled`, `closed`) disputes
--         assigned to or resolved by themselves
--     They CANNOT enumerate another moderator's claimed/resolved disputes.
--   - Active `aal2` `admin` callers (`is_admin_user()`) have explicit oversight
--     visibility across non-self disputes in all filtered statuses.
CREATE OR REPLACE FUNCTION public.get_moderator_dispute_queue(
    p_status_filter TEXT DEFAULT NULL,
    p_limit INT DEFAULT 25,
    p_cursor_created_at TIMESTAMPTZ DEFAULT NULL,
    p_cursor_id UUID DEFAULT NULL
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
    v_is_admin BOOLEAN := false;
    v_filter TEXT := COALESCE(NULLIF(pg_catalog.lower(pg_catalog.btrim(p_status_filter)), ''), 'active');
    v_limit INT;
    v_items JSONB := '[]'::jsonb;
    v_total_fetched INT := 0;
    v_has_more BOOLEAN := false;
    v_next_created_at TIMESTAMPTZ := NULL;
    v_next_id UUID := NULL;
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
        RAISE EXCEPTION 'FORBIDDEN_MODERATOR_ONLY: Only active moderators or admins may access dispute queue'
            USING ERRCODE = '42501';
    END IF;

    IF public._current_jwt_aal() IS DISTINCT FROM 'aal2'
       OR NOT public.is_moderator_or_admin() THEN
        RAISE EXCEPTION 'MFA_REQUIRED: Multi-factor authentication (aal2) is required for moderator access'
            USING ERRCODE = '42501';
    END IF;

    v_is_admin := (v_caller_role = 'admin' AND public.is_admin_user());

    IF v_filter NOT IN (
        'active',
        'open',
        'under_review',
        'appealed',
        'resolved_completed',
        'resolved_cancelled',
        'closed'
    ) THEN
        RAISE EXCEPTION 'INVALID_STATUS_FILTER: Unsupported dispute queue filter'
            USING ERRCODE = '22023';
    END IF;

    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 50 THEN
        RAISE EXCEPTION 'INVALID_LIMIT: Queue page size must be between 1 and 50'
            USING ERRCODE = '22023';
    END IF;

    IF (p_cursor_created_at IS NULL) <> (p_cursor_id IS NULL) THEN
        RAISE EXCEPTION 'INVALID_CURSOR: Both cursor timestamp and cursor ID are required together'
            USING ERRCODE = '22023';
    END IF;

    v_limit := p_limit;

    WITH ordered_candidates AS (
        SELECT
            d.id AS dispute_id,
            d.allocation_id,
            d.status,
            d.reason_code,
            ma.allocated_amount_paise,
            ma.status AS allocation_status,
            es.status AS session_status,
            cpu.public_id AS cash_provider_public_id,
            upu.public_id AS upi_provider_public_id,
            CASE
                WHEN d.opened_by_user_id = ma.cash_provider_user_id THEN 'cash_provider'
                ELSE 'upi_provider'
            END AS opened_by_role,
            (d.assigned_moderator_id = v_caller_user_id) AS is_assigned_to_me,
            d.claimed_at,
            d.resolved_at,
            d.created_at,
            d.updated_at
        FROM public.disputes AS d
        JOIN public.match_allocations AS ma
          ON ma.id = d.allocation_id
        LEFT JOIN public.exchange_sessions AS es
          ON es.allocation_id = ma.id
        JOIN public.platform_users AS cpu
          ON cpu.id = ma.cash_provider_user_id
        JOIN public.platform_users AS upu
          ON upu.id = ma.upi_provider_user_id
        WHERE d.opened_by_user_id <> v_caller_user_id
          AND v_caller_user_id NOT IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
          AND (
              (v_filter = 'active' AND d.status IN ('open', 'under_review', 'appealed'))
              OR (v_filter <> 'active' AND d.status = v_filter)
          )
          AND (
              v_is_admin
              OR (d.status = 'open' AND d.assigned_moderator_id IS NULL)
              OR (d.status IN ('under_review', 'appealed') AND d.assigned_moderator_id = v_caller_user_id)
              OR (
                  d.status IN ('resolved_completed', 'resolved_cancelled', 'closed')
                  AND (
                      d.assigned_moderator_id = v_caller_user_id
                      OR d.resolved_by_admin_id = v_caller_user_id
                  )
              )
          )
          AND (
              p_cursor_created_at IS NULL
              OR (d.created_at, d.id) > (p_cursor_created_at, p_cursor_id)
          )
        ORDER BY d.created_at ASC, d.id ASC
        LIMIT (v_limit + 1)
    ),
    counted AS (
        SELECT
            oc.*,
            row_number() OVER (ORDER BY oc.created_at ASC, oc.dispute_id ASC) AS rn
        FROM ordered_candidates AS oc
    ),
    page_rows AS (
        SELECT *
        FROM counted
        WHERE rn <= v_limit
    )
    SELECT
        COALESCE(
            (
                SELECT pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object(
                        'dispute_id', pr.dispute_id,
                        'allocation_id', pr.allocation_id,
                        'status', pr.status,
                        'reason_code', pr.reason_code,
                        'allocated_amount_paise', pr.allocated_amount_paise,
                        'allocation_status', pr.allocation_status,
                        'session_status', pr.session_status,
                        'cash_provider_public_id', pr.cash_provider_public_id,
                        'upi_provider_public_id', pr.upi_provider_public_id,
                        'opened_by_role', pr.opened_by_role,
                        'is_assigned_to_me', pr.is_assigned_to_me,
                        'claimed_at', pr.claimed_at,
                        'resolved_at', pr.resolved_at,
                        'created_at', pr.created_at,
                        'updated_at', pr.updated_at
                    )
                    ORDER BY pr.created_at ASC, pr.dispute_id ASC
                )
                FROM page_rows AS pr
            ),
            '[]'::jsonb
        ),
        (SELECT pg_catalog.count(*)::int FROM ordered_candidates) > v_limit,
        (SELECT pr.created_at FROM page_rows AS pr ORDER BY pr.rn DESC LIMIT 1),
        (SELECT pr.dispute_id FROM page_rows AS pr ORDER BY pr.rn DESC LIMIT 1)
    INTO v_items, v_has_more, v_next_created_at, v_next_id;

    RETURN pg_catalog.jsonb_build_object(
        'items', v_items,
        'status_filter', v_filter,
        'limit', v_limit,
        'has_more', v_has_more,
        'next_cursor_created_at', CASE WHEN v_has_more THEN v_next_created_at ELSE NULL END,
        'next_cursor_id', CASE WHEN v_has_more THEN v_next_id ELSE NULL END
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_moderator_dispute_queue(TEXT, INT, TIMESTAMPTZ, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_moderator_dispute_queue(TEXT, INT, TIMESTAMPTZ, UUID)
    TO authenticated;

-- ============================================================================
-- 4. RPC C: public.get_moderator_dispute_detail(UUID)
-- ============================================================================
-- Assignment & Anti-Enumeration Policy:
--   - Requires active `moderator` or `admin` with server-verified `aal2`.
--   - Enforces strict assignment-based access (`assigned_moderator_id = caller`)
--     and self-exclusion (`caller` not opener/participant).
--   - Missing disputes, self-involved disputes, unclaimed `open` disputes, and
--     disputes claimed by another moderator all return the IDENTICAL error
--     (`42501 DISPUTE_ACCESS_DENIED`) so callers cannot probe dispute existence.
--   - Strictly redacts phones, UPI IDs, auth_user_id UIDs, street addresses,
--     and exact GPS coordinates (`exact_point`).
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
                        ELSE 'upi_provider'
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

    -- Scoped messages strictly for the disputed allocation's conversation
    IF v_conv.id IS NOT NULL THEN
        SELECT COALESCE(
            pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'id', m.id,
                    'sender_public_id', CASE
                        WHEN m.sender_user_id = v_alloc.cash_provider_user_id THEN v_cash_pu.public_id
                        ELSE v_upi_pu.public_id
                    END,
                    'sender_role', CASE
                        WHEN m.sender_user_id = v_alloc.cash_provider_user_id THEN 'cash_provider'
                        ELSE 'upi_provider'
                    END,
                    'body_text', CASE
                        WHEN m.deleted_at IS NULL THEN m.body_text
                        ELSE NULL
                    END,
                    'is_deleted', (m.deleted_at IS NOT NULL),
                    'created_at', m.created_at
                )
                ORDER BY m.created_at ASC, m.id ASC
            ),
            '[]'::jsonb
        )
        INTO v_messages
        FROM (
            SELECT msg.id, msg.sender_user_id, msg.body_text, msg.deleted_at, msg.created_at
            FROM public.messages AS msg
            WHERE msg.conversation_id = v_conv.id
            ORDER BY msg.created_at ASC, msg.id ASC
            LIMIT 200
        ) AS m;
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
                ELSE v_upi_pu.public_id
            END,
            'opened_by_role', CASE
                WHEN v_dispute.opened_by_user_id = v_alloc.cash_provider_user_id THEN 'cash_provider'
                ELSE 'upi_provider'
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
        'messages', v_messages
    );
END;
$function$;


REVOKE ALL ON FUNCTION public.get_moderator_dispute_detail(UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_moderator_dispute_detail(UUID)
    TO authenticated;

    

