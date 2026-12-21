-- Stage 4.45 — Batch M6-A: Database Authorization Remediation (Local Forward Migration)
-- Closes M5 audit findings:
--   H-01: Remove residual blanket `OR public.is_moderator_or_admin()` direct SELECT
--         RLS bypasses across 13 domain tables, replacing them with assignment-scoped
--         moderator predicates and explicitly scoped non-self admin oversight.
--   M-01: Harden `public.resolve_exchange_dispute(...)` to require strict assignment
--         ownership (`assigned_moderator_id = caller`), reject unclaimed `open`
--         disputes, prevent `appealed` dispute hijacking, block self-moderation,
--         and emit consistent non-enumerating `42501 DISPUTE_ACCESS_DENIED` errors.

-- ============================================================================
-- 1. H-01: Internal Assignment-Scoped Moderator Predicates
-- ============================================================================
CREATE OR REPLACE FUNCTION public.is_assigned_dispute_moderator_for_allocation(
    p_allocation_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.disputes AS d
        JOIN public.match_allocations AS ma ON ma.id = d.allocation_id
        WHERE d.allocation_id = p_allocation_id
          AND public.is_moderator_or_admin()
          AND d.status IN (
              'under_review',
              'appealed',
              'resolved_completed',
              'resolved_cancelled',
              'closed'
          )
          AND d.assigned_moderator_id = public.current_platform_user_id()
          AND d.opened_by_user_id <> public.current_platform_user_id()
          AND public.current_platform_user_id() NOT IN (
              ma.cash_provider_user_id,
              ma.upi_provider_user_id
          )
    );
$$;

CREATE OR REPLACE FUNCTION public.is_assigned_dispute_moderator_for_match_request(
    p_match_request_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.match_allocations AS ma
        JOIN public.disputes AS d ON d.allocation_id = ma.id
        WHERE ma.match_request_id = p_match_request_id
          AND public.is_moderator_or_admin()
          AND d.status IN (
              'under_review',
              'appealed',
              'resolved_completed',
              'resolved_cancelled',
              'closed'
          )
          AND d.assigned_moderator_id = public.current_platform_user_id()
          AND d.opened_by_user_id <> public.current_platform_user_id()
          AND public.current_platform_user_id() NOT IN (
              ma.cash_provider_user_id,
              ma.upi_provider_user_id
          )
    );
$$;

CREATE OR REPLACE FUNCTION public.is_assigned_dispute_moderator_for_user_profile(
    p_user_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.disputes AS d
        JOIN public.match_allocations AS ma ON ma.id = d.allocation_id
        WHERE p_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
          AND public.is_moderator_or_admin()
          AND d.status IN (
              'under_review',
              'appealed',
              'resolved_completed',
              'resolved_cancelled',
              'closed'
          )
          AND d.assigned_moderator_id = public.current_platform_user_id()
          AND d.opened_by_user_id <> public.current_platform_user_id()
          AND public.current_platform_user_id() NOT IN (
              ma.cash_provider_user_id,
              ma.upi_provider_user_id
          )
    );
$$;

REVOKE ALL ON FUNCTION public.is_assigned_dispute_moderator_for_allocation(UUID)
    FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_assigned_dispute_moderator_for_match_request(UUID)
    FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_assigned_dispute_moderator_for_user_profile(UUID)
    FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.is_assigned_dispute_moderator_for_allocation(UUID)
    TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_assigned_dispute_moderator_for_match_request(UUID)
    TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_assigned_dispute_moderator_for_user_profile(UUID)
    TO authenticated;

-- ============================================================================
-- 2. H-01: Remediate Residual Blanket Moderator SELECT RLS Policies
-- ============================================================================

-- 2.1 disputes: participants OR assigned moderator OR non-self aal2 admin oversight
DROP POLICY IF EXISTS disputes_select_participants_or_mod ON public.disputes;
CREATE POLICY disputes_select_participants_or_mod
    ON public.disputes FOR SELECT TO authenticated
    USING (
        public.is_allocation_participant(allocation_id)
        OR public.is_assigned_dispute_moderator_for_allocation(allocation_id)
        OR (
            public.is_admin_user()
            AND opened_by_user_id <> public.current_platform_user_id()
            AND NOT public.is_allocation_participant(allocation_id)
        )
    );

-- 2.2 audit_logs: aal2 admin OR active aal2 moderator strictly for assigned disputes
DROP POLICY IF EXISTS audit_logs_select_mod_or_admin ON public.audit_logs;
CREATE POLICY audit_logs_select_mod_or_admin
    ON public.audit_logs FOR SELECT TO authenticated
    USING (
        public.is_admin_user()
        OR (
            public.is_moderator_or_admin()
            AND target_table = 'disputes'
            AND target_id IS NOT NULL
            AND EXISTS (
                SELECT 1
                FROM public.disputes AS d
                JOIN public.match_allocations AS ma ON ma.id = d.allocation_id
                WHERE d.id = audit_logs.target_id
                  AND d.status IN (
                      'under_review',
                      'appealed',
                      'resolved_completed',
                      'resolved_cancelled',
                      'closed'
                  )
                  AND d.assigned_moderator_id = public.current_platform_user_id()
                  AND d.opened_by_user_id <> public.current_platform_user_id()
                  AND public.current_platform_user_id() NOT IN (
                      ma.cash_provider_user_id,
                      ma.upi_provider_user_id
                  )
            )
        )
    );

-- 2.3 liquidity_intents: owner-only direct SELECT (M2 detail RPC surfaces area_label via SECURITY DEFINER)
DROP POLICY IF EXISTS liquidity_intents_select_owner_or_mod ON public.liquidity_intents;
DROP POLICY IF EXISTS liquidity_intents_select_owner ON public.liquidity_intents;
CREATE POLICY liquidity_intents_select_owner
    ON public.liquidity_intents FOR SELECT TO authenticated
    USING (owner_user_id = public.current_platform_user_id());

-- 2.4 intent_status_history: owner-only direct SELECT
DROP POLICY IF EXISTS intent_status_history_select_owner_or_mod ON public.intent_status_history;
DROP POLICY IF EXISTS intent_status_history_select_owner ON public.intent_status_history;
CREATE POLICY intent_status_history_select_owner
    ON public.intent_status_history FOR SELECT TO authenticated
    USING (
        EXISTS (
            SELECT 1
            FROM public.liquidity_intents AS li
            WHERE li.id = intent_status_history.intent_id
              AND li.owner_user_id = public.current_platform_user_id()
        )
    );

-- 2.5 user_profiles: own profile OR assigned dispute moderator for that dispute's participants
DROP POLICY IF EXISTS user_profiles_select_own_or_mod ON public.user_profiles;
DROP POLICY IF EXISTS user_profiles_select_own_or_assigned_mod ON public.user_profiles;
CREATE POLICY user_profiles_select_own_or_assigned_mod
    ON public.user_profiles FOR SELECT TO authenticated
    USING (
        user_id = public.current_platform_user_id()
        OR public.is_assigned_dispute_moderator_for_user_profile(user_id)
    );

-- 2.6 match_requests: participants OR assigned dispute moderator
DROP POLICY IF EXISTS match_requests_select_participants ON public.match_requests;
CREATE POLICY match_requests_select_participants
    ON public.match_requests FOR SELECT TO authenticated
    USING (
        public.current_platform_user_id() IN (requester_user_id, target_user_id)
        OR public.is_assigned_dispute_moderator_for_match_request(id)
    );

-- 2.7 match_allocations: participants OR assigned dispute moderator
DROP POLICY IF EXISTS match_allocations_select_participants_or_mod ON public.match_allocations;
CREATE POLICY match_allocations_select_participants_or_mod
    ON public.match_allocations FOR SELECT TO authenticated
    USING (
        public.current_platform_user_id() IN (cash_provider_user_id, upi_provider_user_id)
        OR public.is_assigned_dispute_moderator_for_allocation(id)
    );

-- 2.8 match_events: participants OR assigned dispute moderator
DROP POLICY IF EXISTS match_events_select_participants_or_mod ON public.match_events;
CREATE POLICY match_events_select_participants_or_mod
    ON public.match_events FOR SELECT TO authenticated
    USING (
        (allocation_id IS NOT NULL AND public.is_allocation_participant(allocation_id))
        OR (
            match_request_id IS NOT NULL
            AND EXISTS (
                SELECT 1
                FROM public.match_requests AS mr
                WHERE mr.id = match_events.match_request_id
                  AND public.current_platform_user_id() IN (mr.requester_user_id, mr.target_user_id)
            )
        )
        OR (
            allocation_id IS NOT NULL
            AND public.is_assigned_dispute_moderator_for_allocation(allocation_id)
        )
        OR (
            match_request_id IS NOT NULL
            AND public.is_assigned_dispute_moderator_for_match_request(match_request_id)
        )
    );

-- 2.9 exchange_sessions: participants OR assigned dispute moderator
DROP POLICY IF EXISTS exchange_sessions_select_participants_or_mod ON public.exchange_sessions;
CREATE POLICY exchange_sessions_select_participants_or_mod
    ON public.exchange_sessions FOR SELECT TO authenticated
    USING (
        public.is_allocation_participant(allocation_id)
        OR public.is_assigned_dispute_moderator_for_allocation(allocation_id)
    );

-- 2.10 conversations: participants OR assigned dispute moderator OR non-self admin for active reports
DROP POLICY IF EXISTS conversations_select_participant_or_reported_mod ON public.conversations;
CREATE POLICY conversations_select_participant_or_reported_mod
    ON public.conversations FOR SELECT TO authenticated
    USING (
        public.is_conversation_participant(id)
        OR public.is_assigned_dispute_moderator_for_conversation(id)
        OR (
            public.is_admin_user()
            AND NOT public.is_conversation_participant(id)
            AND EXISTS (
                SELECT 1
                FROM public.user_reports AS ur
                WHERE ur.conversation_id = conversations.id
                  AND ur.status IN ('submitted', 'under_review', 'appealed')
                  AND public.current_platform_user_id() NOT IN (
                      ur.reporter_user_id,
                      ur.reported_user_id
                  )
            )
        )
    );

-- 2.11 reputation_events: owner OR assigned dispute moderator (allocation-scoped) OR non-self admin
DROP POLICY IF EXISTS reputation_events_select_own_or_mod ON public.reputation_events;
CREATE POLICY reputation_events_select_own_or_mod
    ON public.reputation_events FOR SELECT TO authenticated
    USING (
        user_id = public.current_platform_user_id()
        OR (
            allocation_id IS NOT NULL
            AND public.is_assigned_dispute_moderator_for_allocation(allocation_id)
        )
        OR (
            public.is_admin_user()
            AND user_id <> public.current_platform_user_id()
        )
    );

-- 2.12 user_reports: reporter OR non-self aal2 admin (prevents moderators/targets enumerating reports)
DROP POLICY IF EXISTS user_reports_select_reporter_or_mod ON public.user_reports;
CREATE POLICY user_reports_select_reporter_or_mod
    ON public.user_reports FOR SELECT TO authenticated
    USING (
        reporter_user_id = public.current_platform_user_id()
        OR (
            public.is_admin_user()
            AND reported_user_id <> public.current_platform_user_id()
        )
    );

-- 2.13 appeals: appellant OR non-self aal2 admin
DROP POLICY IF EXISTS appeals_select_appellant_or_mod ON public.appeals;
CREATE POLICY appeals_select_appellant_or_mod
    ON public.appeals FOR SELECT TO authenticated
    USING (
        user_id = public.current_platform_user_id()
        OR (
            public.is_admin_user()
            AND user_id <> public.current_platform_user_id()
        )
    );

-- ============================================================================
-- 3. M-01: Harden `public.resolve_exchange_dispute(...)` Ownership & Oracle
-- ============================================================================
CREATE OR REPLACE FUNCTION public.resolve_exchange_dispute(
    p_dispute_id uuid,
    p_outcome text,
    p_resolution_summary text,
    p_idempotency_key uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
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
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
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

    IF v_caller_role NOT IN ('moderator', 'admin') THEN
        RAISE EXCEPTION 'FORBIDDEN_MODERATOR_ONLY: Only active moderators or admins may resolve disputes'
            USING ERRCODE = '42501';
    END IF;

    IF public._current_jwt_aal() IS DISTINCT FROM 'aal2'
       OR NOT public.is_moderator_or_admin() THEN
        RAISE EXCEPTION 'MFA_REQUIRED: Multi-factor authentication (aal2) is required for moderator dispute resolution'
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
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'resolve_exchange_dispute',
                p_dispute_id,
                v_outcome,
                v_summary
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_dispute_id::text, v_outcome, v_summary)
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'resolve_exchange_dispute',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different resolution parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN v_replayed_payload;
        END IF;
    END IF;

    -- Consistent locking order: dispute -> allocation -> session -> intents (id ASC)
    SELECT *
    INTO v_dispute
    FROM public.disputes AS d
    WHERE d.id = p_dispute_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DISPUTE_ACCESS_DENIED: Dispute not found or not accessible'
            USING ERRCODE = '42501';
    END IF;

    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = v_dispute.allocation_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DISPUTE_ACCESS_DENIED: Dispute not found or not accessible'
            USING ERRCODE = '42501';
    END IF;

    -- Consistent, non-enumerating authorization gate:
    --   - Missing disputes, unclaimed `open` disputes, disputes assigned to another
    --     moderator (whether `under_review`, `appealed`, or terminal), and
    --     self-involved disputes all fail identically with `42501 DISPUTE_ACCESS_DENIED`.
    IF v_caller_user_id = v_dispute.opened_by_user_id
       OR v_caller_user_id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id)
       OR v_dispute.status = 'open'
       OR v_dispute.assigned_moderator_id IS DISTINCT FROM v_caller_user_id THEN
        RAISE EXCEPTION 'DISPUTE_ACCESS_DENIED: Dispute not found or not accessible'
            USING ERRCODE = '42501';
    END IF;

    IF v_dispute.status NOT IN ('under_review', 'appealed') THEN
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

    -- Defense-in-depth revocation & coordinate scrub on dispute resolution
    IF v_session.id IS NOT NULL THEN
        UPDATE public.temporary_location_shares
        SET status = 'revoked',
            revoked_at = COALESCE(revoked_at, v_now),
            current_point = NULL
        WHERE exchange_session_id = v_session.id
          AND (status <> 'revoked' OR current_point IS NOT NULL);
    END IF;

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
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'resolve_exchange_dispute',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$;

REVOKE ALL ON FUNCTION public.resolve_exchange_dispute(uuid, text, text, uuid)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_exchange_dispute(uuid, text, text, uuid)
    TO authenticated, service_role;
