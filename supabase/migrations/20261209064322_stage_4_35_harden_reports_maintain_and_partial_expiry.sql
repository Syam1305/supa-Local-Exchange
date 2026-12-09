-- Stage 4.35B Forward-Only Migration: Security & Lifecycle Expiry Hardening
--
-- 1. Hardens public.user_reports INSERT:
--    - Tightens RLS policy user_reports_insert_reporter to constrain initial
--      status/admin fields as defense-in-depth.
--    - Revokes direct table INSERT from authenticated, anon, PUBLIC.
--    - Adds SECURITY DEFINER RPC public.submit_user_report(...) enforcing
--      auth.uid()-derived reporter identity, participant/allocation/conversation
--      referential integrity, forced initial status/null admin fields, and
--      immutable audit logging.
-- 2. Revokes inherited PostgreSQL 17 MAINTAIN privilege across the 14 affected
--    domain tables from authenticated, anon, PUBLIC while preserving all
--    SELECT, column-level UPDATE (e.g. notification_events.read_at),
--    user_blocks INSERT/SELECT/DELETE, and service_role/postgres privileges.
-- 3. Updates public._run_lifecycle_expiry(UUID) Section C to expire overdue
--    `partially_allocated` intents carrying zero open reservations without
--    altering completed amounts, completed allocations, or active holds.

-- ============================================================================
-- 1. Harden public.user_reports & Add public.submit_user_report(...) RPC
-- ============================================================================
DROP POLICY IF EXISTS user_reports_insert_reporter
    ON public.user_reports;

CREATE POLICY user_reports_insert_reporter
    ON public.user_reports FOR INSERT TO authenticated
    WITH CHECK (
        reporter_user_id = public.current_platform_user_id()
        AND reporter_user_id <> reported_user_id
        AND public.is_active_platform_user()
        AND status = 'submitted'
        AND reviewed_by_admin_id IS NULL
        AND resolution_notes IS NULL
    );

-- Enforce RPC-only report creation by removing direct table-level and any
-- inherited column-level INSERT permissions for client/public roles.
REVOKE INSERT ON public.user_reports
    FROM authenticated, anon, PUBLIC;

CREATE OR REPLACE FUNCTION public.submit_user_report(
    p_reported_user_id UUID,
    p_category TEXT,
    p_description TEXT,
    p_allocation_id UUID DEFAULT NULL,
    p_conversation_id UUID DEFAULT NULL,
    p_evidence_refs JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_reporter_id UUID;
    v_reporter_status TEXT;
    v_reporter_role TEXT;
    v_reported_exists BOOLEAN;
    v_alloc public.match_allocations%ROWTYPE;
    v_conv public.conversations%ROWTYPE;
    v_category TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_category, '')));
    v_description TEXT := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_description, ''), '[[:cntrl:]]+', ' ', 'g')
    );
    v_evidence JSONB := COALESCE(p_evidence_refs, '{}'::jsonb);
    v_report public.user_reports%ROWTYPE;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_reporter_id, v_reporter_status, v_reporter_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_reporter_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_reporter_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF p_reported_user_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_REPORTED_USER: Reported user is required'
            USING ERRCODE = '22023';
    END IF;

    IF p_reported_user_id = v_reporter_id THEN
        RAISE EXCEPTION 'SELF_REPORT_NOT_ALLOWED: Cannot report your own account'
            USING ERRCODE = '22023';
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM public.platform_users AS pu
        WHERE pu.id = p_reported_user_id
    ) INTO v_reported_exists;

    IF NOT v_reported_exists THEN
        RAISE EXCEPTION 'REPORTED_USER_NOT_FOUND: Reported user does not exist'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_category NOT IN (
        'no_show',
        'harassment',
        'suspected_fraud',
        'unsafe_location',
        'off_platform_solicitation',
        'other'
    ) THEN
        RAISE EXCEPTION 'INVALID_REPORT_CATEGORY: Unsupported report category'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_description) < 10
       OR pg_catalog.char_length(v_description) > 2000 THEN
        RAISE EXCEPTION 'INVALID_REPORT_DESCRIPTION: Description must be between 10 and 2000 characters'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.jsonb_typeof(v_evidence) <> 'object' THEN
        RAISE EXCEPTION 'INVALID_EVIDENCE_PAYLOAD: Evidence metadata must be a JSON object'
            USING ERRCODE = '22023';
    END IF;

    IF p_allocation_id IS NOT NULL THEN
        SELECT ma.*
        INTO v_alloc
        FROM public.match_allocations AS ma
        WHERE ma.id = p_allocation_id
          AND v_reporter_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
          AND p_reported_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id);

        IF NOT FOUND THEN
            RAISE EXCEPTION 'INVALID_ALLOCATION_REF: Reporter and reported user are not participants in allocation'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    IF p_conversation_id IS NOT NULL THEN
        SELECT c.*
        INTO v_conv
        FROM public.conversations AS c
        WHERE c.id = p_conversation_id
          AND EXISTS (
              SELECT 1
              FROM public.conversation_participants AS cp_r
              WHERE cp_r.conversation_id = c.id
                AND cp_r.user_id = v_reporter_id
          )
          AND EXISTS (
              SELECT 1
              FROM public.conversation_participants AS cp_t
              WHERE cp_t.conversation_id = c.id
                AND cp_t.user_id = p_reported_user_id
          );

        IF NOT FOUND THEN
            RAISE EXCEPTION 'INVALID_CONVERSATION_REF: Reporter and reported user are not participants in conversation'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    IF p_allocation_id IS NOT NULL
       AND p_conversation_id IS NOT NULL
       AND v_conv.allocation_id <> p_allocation_id THEN
        RAISE EXCEPTION 'MISMATCHED_REPORT_REFS: Conversation does not belong to supplied allocation'
            USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.user_reports (
        reporter_user_id,
        reported_user_id,
        allocation_id,
        conversation_id,
        category,
        description,
        evidence_refs_jsonb,
        status,
        reviewed_by_admin_id,
        resolution_notes
    )
    VALUES (
        v_reporter_id,
        p_reported_user_id,
        p_allocation_id,
        p_conversation_id,
        v_category,
        v_description,
        v_evidence,
        'submitted',
        NULL,
        NULL
    )
    RETURNING * INTO v_report;

    INSERT INTO public.audit_logs (
        actor_user_id,
        actor_role,
        action,
        target_table,
        target_id,
        metadata_jsonb
    )
    VALUES (
        v_reporter_id,
        v_reporter_role,
        'user_report.submitted',
        'user_reports',
        v_report.id,
        pg_catalog.jsonb_build_object(
            'category', v_report.category,
            'has_allocation', (p_allocation_id IS NOT NULL),
            'has_conversation', (p_conversation_id IS NOT NULL)
        )
    );

    RETURN pg_catalog.jsonb_build_object(
        'id', v_report.id,
        'reported_user_id', v_report.reported_user_id,
        'allocation_id', v_report.allocation_id,
        'conversation_id', v_report.conversation_id,
        'category', v_report.category,
        'status', v_report.status,
        'created_at', v_report.created_at
    );
END;
$$;

REVOKE ALL ON FUNCTION public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)
    TO authenticated;

-- ============================================================================
-- 2. Revoke Inherited PostgreSQL 17 MAINTAIN Privileges Across 14 Tables
-- ============================================================================
-- MAINTAIN was introduced in PostgreSQL 17 (Cloud runs PG 17.12; local stacks
-- may run PG 15/16). Guarding via server_version_num >= 170000 keeps the
-- migration portable across local and Cloud while surgically stripping `m`
-- on PG 17+ without altering SELECT, column UPDATE, or service_role ACLs.
DO $$
BEGIN
    IF pg_catalog.current_setting('server_version_num')::int >= 170000 THEN
        EXECUTE 'REVOKE MAINTAIN ON TABLE
            public.audit_logs,
            public.conversations,
            public.exchange_sessions,
            public.intent_status_history,
            public.liquidity_intents,
            public.match_allocations,
            public.match_events,
            public.match_requests,
            public.notification_events,
            public.platform_users,
            public.reputation_events,
            public.user_blocks,
            public.user_profiles,
            public.verification_records
        FROM authenticated, anon, PUBLIC';
    END IF;
END;
$$;

-- ============================================================================
-- 3. Fix Overdue `partially_allocated` Intent Expiry in _run_lifecycle_expiry()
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

    -- C. Expire overdue liquidity intents carrying zero open reservations
    --    Includes `partially_allocated` intents whose completed portion already
    --    settled (`completed_amount_paise` preserved, no open reservations).
    FOR v_li IN
        SELECT *
        FROM public.liquidity_intents AS li
        WHERE li.status IN ('draft', 'active', 'paused', 'partially_allocated')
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
          AND status IN ('draft', 'active', 'paused', 'partially_allocated')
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
                pg_catalog.jsonb_build_object(
                    'previous_status', v_li.status,
                    'completed_amount_paise', v_li.completed_amount_paise
                )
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
