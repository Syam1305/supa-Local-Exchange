-- Stage 4.45 — Batch M1: Moderator Database Security Hardening (Local Migration)
-- Implements strictly scoped, defense-in-depth moderator database controls:
--   M1-A: MFA (`aal2`) assurance enforcement in moderator/admin helpers and RPCs
--   M1-B: Append-only `public.audit_logs` immutability triggers + explicit revocations
--   M1-C: Concurrency-safe `public.claim_exchange_dispute(...)` + scoped `messages` RLS
--   M1-D: Restrict moderator direct visibility on `location_proposals` &
--         `platform_users.auth_user_id`, plus defense-in-depth
--         `temporary_location_shares` revocation in `resolve_exchange_dispute`.

-- ============================================================================
-- 1. M1-A: JWT Authentication Assurance Level (`aal`) Helper & Hardened Roles
-- ============================================================================
-- Reads `aal` exclusively from server-verified JWT GUC/claims (never client params).
-- Note: This enforces JWT `aal2` claim verification in PostgreSQL; it does not
-- verify or configure GoTrue MFA enrollment policy on Supabase Auth.
CREATE OR REPLACE FUNCTION public._current_jwt_aal()
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT pg_catalog.lower(
        pg_catalog.btrim(
            COALESCE(
                NULLIF(pg_catalog.current_setting('request.jwt.claim.aal', true), ''),
                NULLIF(
                    (
                        COALESCE(
                            NULLIF(pg_catalog.current_setting('request.jwt.claim', true), ''),
                            NULLIF(pg_catalog.current_setting('request.jwt.claims', true), '')
                        )::jsonb ->> 'aal'
                    ),
                    ''
                )
            )
        )
    );
$$;

REVOKE ALL ON FUNCTION public._current_jwt_aal()
    FROM PUBLIC, anon, authenticated;

-- Fail-closed moderator/admin check: requires active account, privileged role,
-- and server-verified JWT assurance level `aal2`.
CREATE OR REPLACE FUNCTION public.is_moderator_or_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.platform_users AS pu
        WHERE pu.auth_user_id = auth.uid()
          AND pu.account_status = 'active'
          AND pu.role IN ('moderator', 'admin')
          AND public._current_jwt_aal() = 'aal2'
    );
$$;

CREATE OR REPLACE FUNCTION public.is_admin_user()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.platform_users AS pu
        WHERE pu.auth_user_id = auth.uid()
          AND pu.account_status = 'active'
          AND pu.role = 'admin'
          AND public._current_jwt_aal() = 'aal2'
    );
$$;

REVOKE ALL ON FUNCTION public.is_moderator_or_admin() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_admin_user() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_moderator_or_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_admin_user() TO authenticated;

-- ============================================================================
-- 2. M1-B: Append-Only `public.audit_logs` Immutability Protections
-- ============================================================================
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON TABLE public.audit_logs
    FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
    IF pg_catalog.current_setting('server_version_num')::int >= 170000 THEN
        EXECUTE 'REVOKE MAINTAIN ON TABLE public.audit_logs FROM PUBLIC, anon, authenticated';
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.prevent_audit_log_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
    RAISE EXCEPTION 'AUDIT_LOG_IMMUTABLE: audit_logs is append-only and cannot be updated, deleted, or truncated'
        USING ERRCODE = '42501';
END;
$$;

REVOKE ALL ON FUNCTION public.prevent_audit_log_mutation()
    FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_audit_logs_immutable_row ON public.audit_logs;
CREATE TRIGGER trg_audit_logs_immutable_row
    BEFORE UPDATE OR DELETE ON public.audit_logs
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_audit_log_mutation();

DROP TRIGGER IF EXISTS trg_audit_logs_immutable_truncate ON public.audit_logs;
CREATE TRIGGER trg_audit_logs_immutable_truncate
    BEFORE TRUNCATE ON public.audit_logs
    FOR EACH STATEMENT
    EXECUTE FUNCTION public.prevent_audit_log_mutation();

-- Restrict global direct audit_logs SELECT to `aal2` admins while keeping
-- moderation-scoped audit visibility (`disputes`, `user_reports`, `appeals`)
-- for active `aal2` moderators.
DROP POLICY IF EXISTS audit_logs_select_mod_or_admin ON public.audit_logs;
CREATE POLICY audit_logs_select_mod_or_admin
    ON public.audit_logs FOR SELECT TO authenticated
    USING (
        public.is_admin_user()
        OR (
            public.is_moderator_or_admin()
            AND target_table IN ('disputes', 'user_reports', 'appeals')
        )
    );

-- ============================================================================
-- 3. M1-C: Dispute Claim Columns, `claim_exchange_dispute(...)` & Scoped RLS
-- ============================================================================
ALTER TABLE public.disputes
    ADD COLUMN IF NOT EXISTS assigned_moderator_id UUID NULL REFERENCES public.platform_users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS claimed_at TIMESTAMPTZ NULL;

CREATE INDEX IF NOT EXISTS idx_disputes_status_assigned_created
    ON public.disputes (status, assigned_moderator_id, created_at ASC);

CREATE OR REPLACE FUNCTION public.claim_exchange_dispute(
    p_dispute_id UUID,
    p_idempotency_key UUID DEFAULT NULL::uuid
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := pg_catalog.now();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_request_hash TEXT;
    v_replayed_payload JSONB;
    v_dispute public.disputes%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_cash_public_id VARCHAR(12);
    v_upi_public_id VARCHAR(12);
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
        RAISE EXCEPTION 'FORBIDDEN_MODERATOR_ONLY: Only active moderators or admins may claim disputes'
            USING ERRCODE = '42501';
    END IF;

    IF public._current_jwt_aal() IS DISTINCT FROM 'aal2'
       OR NOT public.is_moderator_or_admin() THEN
        RAISE EXCEPTION 'MFA_REQUIRED: Multi-factor authentication (aal2) is required for moderator actions'
            USING ERRCODE = '42501';
    END IF;

    IF p_dispute_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_DISPUTE: Dispute ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'claim_exchange_dispute',
                p_dispute_id
            )
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'claim_exchange_dispute',
            p_idempotency_key,
            v_request_hash,
            NULL,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different dispute claim parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN v_replayed_payload;
        END IF;
    END IF;

    -- Lock dispute -> allocation deterministically to serialize concurrent claims.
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
        RAISE EXCEPTION 'SELF_MODERATION_FORBIDDEN: Moderators cannot claim disputes they opened or participated in'
            USING ERRCODE = '42501';
    END IF;

    IF v_dispute.status = 'under_review' THEN
        RAISE EXCEPTION 'DISPUTE_ALREADY_CLAIMED: Dispute has already been claimed for moderation review'
            USING ERRCODE = '55000';
    END IF;

    IF v_dispute.status <> 'open' OR v_dispute.assigned_moderator_id IS NOT NULL THEN
        RAISE EXCEPTION 'DISPUTE_NOT_CLAIMABLE: Only unclaimed open disputes may be claimed (current: %)', v_dispute.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status <> 'disputed' THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION_STATUS: Allocation is not in disputed state (current: %)', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    UPDATE public.disputes
    SET status = 'under_review',
        assigned_moderator_id = v_caller_user_id,
        claimed_at = v_now
    WHERE id = v_dispute.id
      AND status = 'open'
      AND assigned_moderator_id IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DISPUTE_ALREADY_CLAIMED: Dispute was claimed concurrently'
            USING ERRCODE = '55000';
    END IF;

    SELECT pu.public_id INTO v_cash_public_id
    FROM public.platform_users AS pu
    WHERE pu.id = v_alloc.cash_provider_user_id;

    SELECT pu.public_id INTO v_upi_public_id
    FROM public.platform_users AS pu
    WHERE pu.id = v_alloc.upi_provider_user_id;

    INSERT INTO public.match_events (
        match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
    ) VALUES (
        v_alloc.match_request_id,
        v_alloc.id,
        v_caller_user_id,
        'dispute.claimed',
        pg_catalog.jsonb_build_object(
            'dispute_id', v_dispute.id,
            'claimed_at', v_now
        )
    );

    INSERT INTO public.audit_logs (
        actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
    ) VALUES (
        v_caller_user_id,
        v_caller_role,
        'dispute.claimed',
        'disputes',
        v_dispute.id,
        pg_catalog.jsonb_build_object(
            'allocation_id', v_alloc.id,
            'previous_status', v_dispute.status,
            'new_status', 'under_review',
            'claimed_at', v_now
        )
    );

    v_response := pg_catalog.jsonb_build_object(
        'dispute_id', v_dispute.id,
        'allocation_id', v_dispute.allocation_id,
        'status', 'under_review',
        'assigned_moderator_id', v_caller_user_id,
        'claimed_at', v_now,
        'reason_code', v_dispute.reason_code,
        'cash_provider_public_id', v_cash_public_id,
        'upi_provider_public_id', v_upi_public_id
    );

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'claim_exchange_dispute',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$;

REVOKE ALL ON FUNCTION public.claim_exchange_dispute(UUID, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_exchange_dispute(UUID, UUID)
    TO authenticated, service_role;

-- Internal scoping helpers linking an active aal2 assigned moderator ONLY to the
-- claimed dispute's conversation or exchange session (never unrelated exchanges
-- and never their own participant exchanges).
CREATE OR REPLACE FUNCTION public.is_assigned_dispute_moderator_for_conversation(
    p_conversation_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.conversations AS c
        JOIN public.match_allocations AS ma ON ma.id = c.allocation_id
        JOIN public.disputes AS d ON d.allocation_id = ma.id
        WHERE c.id = p_conversation_id
          AND public.is_moderator_or_admin()
          AND ma.status = 'disputed'
          AND d.status IN ('under_review', 'appealed')
          AND d.assigned_moderator_id = public.current_platform_user_id()
          AND d.opened_by_user_id <> public.current_platform_user_id()
          AND public.current_platform_user_id() NOT IN (
              ma.cash_provider_user_id,
              ma.upi_provider_user_id
          )
    );
$$;

CREATE OR REPLACE FUNCTION public.is_assigned_dispute_moderator_for_session(
    p_session_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.exchange_sessions AS es
        JOIN public.match_allocations AS ma ON ma.id = es.allocation_id
        JOIN public.disputes AS d ON d.allocation_id = ma.id
        WHERE es.id = p_session_id
          AND public.is_moderator_or_admin()
          AND ma.status = 'disputed'
          AND d.status IN ('under_review', 'appealed')
          AND d.assigned_moderator_id = public.current_platform_user_id()
          AND d.opened_by_user_id <> public.current_platform_user_id()
          AND public.current_platform_user_id() NOT IN (
              ma.cash_provider_user_id,
              ma.upi_provider_user_id
          )
    );
$$;

REVOKE ALL ON FUNCTION public.is_assigned_dispute_moderator_for_conversation(UUID)
    FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_assigned_dispute_moderator_for_session(UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_assigned_dispute_moderator_for_conversation(UUID)
    TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_assigned_dispute_moderator_for_session(UUID)
    TO authenticated;

-- Scoped message visibility: participants retain their access; moderators read
-- messages ONLY when assigned to an active claimed dispute for that allocation.
DROP POLICY IF EXISTS messages_select_participant ON public.messages;
CREATE POLICY messages_select_participant
    ON public.messages FOR SELECT TO authenticated
    USING (
        public.is_conversation_participant(conversation_id)
        OR public.is_assigned_dispute_moderator_for_conversation(conversation_id)
    );

-- ============================================================================
-- 4. M1-D: Restrict Moderator Visibility (`location_proposals`, `platform_users`)
-- ============================================================================
-- Remove blanket moderator SELECT across unrelated `location_proposals`; allow
-- moderators only on open/approved proposals for a dispute actively assigned
-- to them (preserving all existing participant visibility rules).
DROP POLICY IF EXISTS location_proposals_select_participants_or_mod
    ON public.location_proposals;

CREATE POLICY location_proposals_select_participants_or_mod
    ON public.location_proposals FOR SELECT TO authenticated
    USING (
        (
            public.is_assigned_dispute_moderator_for_session(exchange_session_id)
            AND status IN ('proposed', 'approved')
        )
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

-- Remove blanket moderator visibility to `platform_users` (including private
-- `auth_user_id`); callers read only their own `platform_users` row.
DROP POLICY IF EXISTS platform_users_select_own_or_mod ON public.platform_users;
CREATE POLICY platform_users_select_own
    ON public.platform_users FOR SELECT TO authenticated
    USING (auth_user_id = auth.uid());

-- ============================================================================
-- 5. Update `public.resolve_exchange_dispute(...)` with M1-A/C/D Protections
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

    -- If a dispute has been claimed (`under_review` with an assigned moderator),
    -- only the claiming moderator may resolve it unless explicitly reassigned.
    IF v_dispute.status = 'under_review'
       AND v_dispute.assigned_moderator_id IS NOT NULL
       AND v_dispute.assigned_moderator_id <> v_caller_user_id THEN
        RAISE EXCEPTION 'DISPUTE_CLAIMED_BY_OTHER_MODERATOR: Dispute is currently claimed by another moderator'
            USING ERRCODE = '42501';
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
