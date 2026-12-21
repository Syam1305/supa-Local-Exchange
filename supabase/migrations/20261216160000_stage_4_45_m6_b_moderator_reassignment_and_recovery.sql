-- Stage 4.45 — Batch M6-B: Admin Moderator Reassignment & Stale-Claim Recovery
-- Closes M5 audit finding M-02 (local forward migration after 20261216150000 M6-A).
--
-- Implements:
--   1. Append-only `public.dispute_assignment_history` table with immutable
--      triggers (BEFORE UPDATE/DELETE/TRUNCATE), revoked client write privileges,
--      and non-self `is_admin_user()`-scoped SELECT RLS.
--   2. `public.admin_list_stale_exchange_disputes(...)`: privacy-preserving admin
--      read RPC identifying active disputes assigned to suspended/revoked/inactive
--      moderators without exposing PII or exact coordinates.
--   3. `public.admin_reassign_exchange_dispute(...)`: active AAL2 admin-only,
--      row-locked, SHA-256 idempotent transfer of a non-terminal dispute to an
--      eligible non-participant moderator.
--   4. `public.admin_recover_stale_exchange_dispute(...)`: active AAL2 admin-only,
--      row-locked, SHA-256 idempotent recovery of a stale-assigned dispute either
--      to an explicit eligible moderator or back to unclaimed `'open'` queue state.

-- ============================================================================
-- 1. Append-Only Assignment & Recovery History Table
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.dispute_assignment_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    dispute_id UUID NOT NULL REFERENCES public.disputes(id) ON DELETE RESTRICT,
    allocation_id UUID NOT NULL REFERENCES public.match_allocations(id) ON DELETE RESTRICT,
    previous_moderator_id UUID NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    new_moderator_id UUID NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    initiated_by_admin_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    action_type TEXT NOT NULL CHECK (action_type IN ('reassigned', 'unassigned', 'recovered')),
    previous_status TEXT NOT NULL CHECK (previous_status IN ('open', 'under_review', 'appealed')),
    new_status TEXT NOT NULL CHECK (new_status IN ('open', 'under_review', 'appealed')),
    reason TEXT NOT NULL CHECK (
        pg_catalog.char_length(pg_catalog.btrim(reason)) >= 10
        AND pg_catalog.char_length(pg_catalog.btrim(reason)) <= 500
    ),
    idempotency_key UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    CONSTRAINT chk_dispute_assignment_history_target_state CHECK (
        (action_type = 'unassigned' AND previous_moderator_id IS NOT NULL AND new_moderator_id IS NULL AND new_status = 'open')
        OR (action_type IN ('reassigned', 'recovered') AND new_moderator_id IS NOT NULL AND new_status IN ('under_review', 'appealed'))
    )
);

CREATE INDEX IF NOT EXISTS idx_dispute_assignment_history_dispute_created
    ON public.dispute_assignment_history (dispute_id, created_at ASC, id ASC);

CREATE INDEX IF NOT EXISTS idx_dispute_assignment_history_admin_created
    ON public.dispute_assignment_history (initiated_by_admin_id, created_at DESC);

ALTER TABLE public.dispute_assignment_history ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.dispute_assignment_history
    FROM PUBLIC, anon, authenticated;

GRANT SELECT ON TABLE public.dispute_assignment_history
    TO authenticated;

DO $$
BEGIN
    IF pg_catalog.current_setting('server_version_num')::int >= 170000 THEN
        EXECUTE 'REVOKE MAINTAIN ON TABLE public.dispute_assignment_history FROM PUBLIC, anon, authenticated';
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.prevent_dispute_assignment_history_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
    RAISE EXCEPTION 'ASSIGNMENT_HISTORY_IMMUTABLE: dispute_assignment_history is append-only and cannot be updated, deleted, or truncated'
        USING ERRCODE = '42501';
END;
$$;

REVOKE ALL ON FUNCTION public.prevent_dispute_assignment_history_mutation()
    FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_dispute_assignment_history_immutable_row ON public.dispute_assignment_history;
CREATE TRIGGER trg_dispute_assignment_history_immutable_row
    BEFORE UPDATE OR DELETE ON public.dispute_assignment_history
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_dispute_assignment_history_mutation();

DROP TRIGGER IF EXISTS trg_dispute_assignment_history_immutable_truncate ON public.dispute_assignment_history;
CREATE TRIGGER trg_dispute_assignment_history_immutable_truncate
    BEFORE TRUNCATE ON public.dispute_assignment_history
    FOR EACH STATEMENT
    EXECUTE FUNCTION public.prevent_dispute_assignment_history_mutation();

CREATE OR REPLACE FUNCTION public.is_admin_non_self_for_dispute(
    p_dispute_id UUID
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
        WHERE d.id = p_dispute_id
          AND public.is_admin_user()
          AND d.opened_by_user_id <> public.current_platform_user_id()
          AND public.current_platform_user_id() NOT IN (
              ma.cash_provider_user_id,
              ma.upi_provider_user_id
          )
    );
$$;

REVOKE ALL ON FUNCTION public.is_admin_non_self_for_dispute(UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_admin_non_self_for_dispute(UUID)
    TO authenticated;

DROP POLICY IF EXISTS dispute_assignment_history_select_admin ON public.dispute_assignment_history;
CREATE POLICY dispute_assignment_history_select_admin
    ON public.dispute_assignment_history FOR SELECT TO authenticated
    USING (public.is_admin_non_self_for_dispute(dispute_id));

-- ============================================================================
-- 2. RPC A: public.admin_list_stale_exchange_disputes(...)
-- ============================================================================
-- Privacy-preserving keyset-paginated read RPC for active AAL2 administrators to
-- identify non-terminal disputes locked to suspended/revoked/inactive moderators.
CREATE OR REPLACE FUNCTION public.admin_list_stale_exchange_disputes(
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
    v_items JSONB := '[]'::jsonb;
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

    IF v_caller_role <> 'admin' THEN
        RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Only active administrators may list stale dispute assignments'
            USING ERRCODE = '42501';
    END IF;

    IF public._current_jwt_aal() IS DISTINCT FROM 'aal2'
       OR NOT public.is_admin_user() THEN
        RAISE EXCEPTION 'MFA_REQUIRED: Multi-factor authentication (aal2) is required for administrator actions'
            USING ERRCODE = '42501';
    END IF;

    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 50 THEN
        RAISE EXCEPTION 'INVALID_LIMIT: Page size must be between 1 and 50'
            USING ERRCODE = '22023';
    END IF;

    IF (p_cursor_created_at IS NULL) <> (p_cursor_id IS NULL) THEN
        RAISE EXCEPTION 'INVALID_CURSOR: Both cursor timestamp and cursor ID are required together'
            USING ERRCODE = '22023';
    END IF;

    WITH stale_candidates AS (
        SELECT
            d.id AS dispute_id,
            d.allocation_id,
            d.status,
            d.reason_code,
            ma.allocated_amount_paise,
            ma.status AS allocation_status,
            d.assigned_moderator_id,
            mod_pu.public_id AS assigned_moderator_public_id,
            mod_pu.role AS assigned_moderator_role,
            mod_pu.account_status AS assigned_moderator_account_status,
            CASE
                WHEN mod_pu.id IS NULL THEN 'moderator_missing'
                WHEN mod_pu.account_status <> 'active' THEN 'moderator_inactive_' || mod_pu.account_status
                ELSE 'moderator_role_revoked'
            END AS stale_reason,
            d.claimed_at,
            d.created_at,
            d.updated_at
        FROM public.disputes AS d
        JOIN public.match_allocations AS ma
          ON ma.id = d.allocation_id
        LEFT JOIN public.platform_users AS mod_pu
          ON mod_pu.id = d.assigned_moderator_id
        WHERE d.status IN ('under_review', 'appealed')
          AND d.assigned_moderator_id IS NOT NULL
          AND d.opened_by_user_id <> v_caller_user_id
          AND v_caller_user_id NOT IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
          AND (
              mod_pu.id IS NULL
              OR mod_pu.account_status <> 'active'
              OR mod_pu.role NOT IN ('moderator', 'admin')
          )
          AND (
              p_cursor_created_at IS NULL
              OR (d.created_at, d.id) > (p_cursor_created_at, p_cursor_id)
          )
        ORDER BY d.created_at ASC, d.id ASC
        LIMIT (p_limit + 1)
    ),
    counted AS (
        SELECT sc.*, row_number() OVER (ORDER BY sc.created_at ASC, sc.dispute_id ASC) AS rn
        FROM stale_candidates AS sc
    ),
    page_rows AS (
        SELECT * FROM counted WHERE rn <= p_limit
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
                        'assigned_moderator_id', pr.assigned_moderator_id,
                        'assigned_moderator_public_id', pr.assigned_moderator_public_id,
                        'assigned_moderator_role', pr.assigned_moderator_role,
                        'assigned_moderator_account_status', pr.assigned_moderator_account_status,
                        'stale_reason', pr.stale_reason,
                        'claimed_at', pr.claimed_at,
                        'created_at', pr.created_at,
                        'updated_at', pr.updated_at
                    )
                    ORDER BY pr.created_at ASC, pr.dispute_id ASC
                )
                FROM page_rows AS pr
            ),
            '[]'::jsonb
        ),
        (SELECT pg_catalog.count(*)::int FROM stale_candidates) > p_limit,
        (SELECT pr.created_at FROM page_rows AS pr ORDER BY pr.rn DESC LIMIT 1),
        (SELECT pr.dispute_id FROM page_rows AS pr ORDER BY pr.rn DESC LIMIT 1)
    INTO v_items, v_has_more, v_next_created_at, v_next_id;

    RETURN pg_catalog.jsonb_build_object(
        'items', v_items,
        'limit', p_limit,
        'has_more', v_has_more,
        'next_cursor_created_at', CASE WHEN v_has_more THEN v_next_created_at ELSE NULL END,
        'next_cursor_id', CASE WHEN v_has_more THEN v_next_id ELSE NULL END
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_list_stale_exchange_disputes(INT, TIMESTAMPTZ, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_stale_exchange_disputes(INT, TIMESTAMPTZ, UUID)
    TO authenticated;

-- ============================================================================
-- 3. RPC B: public.admin_reassign_exchange_dispute(...)
-- ============================================================================
-- Active AAL2 admin-only transfer of a non-terminal dispute ('open',
-- 'under_review', 'appealed') to an explicit eligible active non-participant
-- moderator. Uses deterministic row locks, conditional state/assignee update,
-- SHA-256 idempotency, immutable history, match_events, and audit_logs.
CREATE OR REPLACE FUNCTION public.admin_reassign_exchange_dispute(
    p_dispute_id UUID,
    p_target_moderator_id UUID,
    p_reason TEXT,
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
    v_reason TEXT := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_reason, ''), '[[:cntrl:]]+', ' ', 'g')
    );
    v_request_hash TEXT;
    v_replayed_payload JSONB;
    v_dispute public.disputes%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_target_mod public.platform_users%ROWTYPE;
    v_new_status TEXT;
    v_history_id UUID;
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

    IF v_caller_role <> 'admin' THEN
        RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Only active administrators may reassign disputes'
            USING ERRCODE = '42501';
    END IF;

    IF public._current_jwt_aal() IS DISTINCT FROM 'aal2'
       OR NOT public.is_admin_user() THEN
        RAISE EXCEPTION 'MFA_REQUIRED: Multi-factor authentication (aal2) is required for administrator actions'
            USING ERRCODE = '42501';
    END IF;

    IF p_dispute_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_DISPUTE: Dispute ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF p_target_moderator_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_TARGET_MODERATOR: Target moderator ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_reason) < 10
       OR pg_catalog.char_length(v_reason) > 500 THEN
        RAISE EXCEPTION 'INVALID_REASON: Reassignment reason must be between 10 and 500 characters'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'admin_reassign_exchange_dispute',
                p_dispute_id,
                p_target_moderator_id,
                v_reason
            )
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'admin_reassign_exchange_dispute',
            p_idempotency_key,
            v_request_hash,
            NULL,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different reassignment parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN v_replayed_payload;
        END IF;
    END IF;

    -- Lock dispute -> allocation deterministically to serialize concurrent admin/moderator updates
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

    -- Anti-self-moderation & non-enumeration check for initiating admin
    IF v_caller_user_id = v_dispute.opened_by_user_id
       OR v_caller_user_id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id) THEN
        RAISE EXCEPTION 'DISPUTE_ACCESS_DENIED: Dispute not found or not accessible'
            USING ERRCODE = '42501';
    END IF;

    IF v_dispute.status NOT IN ('open', 'under_review', 'appealed') THEN
        RAISE EXCEPTION 'DISPUTE_NOT_REASSIGNABLE: Terminal dispute in status % cannot be reassigned', v_dispute.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status <> 'disputed' THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION_STATUS: Allocation is not in disputed state (current: %)', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    SELECT *
    INTO v_target_mod
    FROM public.platform_users AS pu
    WHERE pu.id = p_target_moderator_id
    FOR SHARE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'TARGET_MODERATOR_INELIGIBLE: Target moderator does not exist'
            USING ERRCODE = '22023';
    END IF;

    IF v_target_mod.id = v_dispute.opened_by_user_id
       OR v_target_mod.id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id) THEN
        RAISE EXCEPTION 'SELF_MODERATION_FORBIDDEN: Target moderator cannot be involved in the disputed exchange'
            USING ERRCODE = '42501';
    END IF;

    IF v_target_mod.account_status <> 'active'
       OR v_target_mod.role NOT IN ('moderator', 'admin') THEN
        RAISE EXCEPTION 'TARGET_MODERATOR_INELIGIBLE: Target user is not an active moderator or admin'
            USING ERRCODE = '22023';
    END IF;

    IF v_dispute.assigned_moderator_id = v_target_mod.id THEN
        RAISE EXCEPTION 'SAME_ASSIGNED_MODERATOR: Dispute is already assigned to the target moderator'
            USING ERRCODE = '55000';
    END IF;

    v_new_status := CASE
        WHEN v_dispute.status = 'open' THEN 'under_review'
        ELSE v_dispute.status
    END;

    UPDATE public.disputes
    SET status = v_new_status,
        assigned_moderator_id = v_target_mod.id,
        claimed_at = v_now
    WHERE id = v_dispute.id
      AND status = v_dispute.status
      AND assigned_moderator_id IS NOT DISTINCT FROM v_dispute.assigned_moderator_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'CONCURRENT_DISPUTE_MODIFICATION: Dispute assignment changed concurrently'
            USING ERRCODE = '55000';
    END IF;

    INSERT INTO public.dispute_assignment_history (
        dispute_id,
        allocation_id,
        previous_moderator_id,
        new_moderator_id,
        initiated_by_admin_id,
        action_type,
        previous_status,
        new_status,
        reason,
        idempotency_key,
        created_at
    ) VALUES (
        v_dispute.id,
        v_alloc.id,
        v_dispute.assigned_moderator_id,
        v_target_mod.id,
        v_caller_user_id,
        'reassigned',
        v_dispute.status,
        v_new_status,
        v_reason,
        p_idempotency_key,
        v_now
    )
    RETURNING id INTO v_history_id;

    INSERT INTO public.match_events (
        match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
    ) VALUES (
        v_alloc.match_request_id,
        v_alloc.id,
        v_caller_user_id,
        'dispute.reassigned',
        pg_catalog.jsonb_build_object(
            'dispute_id', v_dispute.id,
            'previous_status', v_dispute.status,
            'new_status', v_new_status,
            'reassigned_at', v_now
        )
    );

    INSERT INTO public.audit_logs (
        actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
    ) VALUES (
        v_caller_user_id,
        'admin',
        'dispute.reassigned',
        'disputes',
        v_dispute.id,
        pg_catalog.jsonb_build_object(
            'allocation_id', v_alloc.id,
            'history_id', v_history_id,
            'previous_moderator_id', v_dispute.assigned_moderator_id,
            'new_moderator_id', v_target_mod.id,
            'previous_status', v_dispute.status,
            'new_status', v_new_status,
            'reason', v_reason,
            'idempotency_key', p_idempotency_key
        )
    );

    v_response := pg_catalog.jsonb_build_object(
        'dispute_id', v_dispute.id,
        'allocation_id', v_alloc.id,
        'action_type', 'reassigned',
        'previous_status', v_dispute.status,
        'status', v_new_status,
        'previous_moderator_id', v_dispute.assigned_moderator_id,
        'assigned_moderator_id', v_target_mod.id,
        'assigned_moderator_public_id', v_target_mod.public_id,
        'claimed_at', v_now,
        'history_id', v_history_id
    );

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'admin_reassign_exchange_dispute',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_reassign_exchange_dispute(UUID, UUID, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_reassign_exchange_dispute(UUID, UUID, TEXT, UUID)
    TO authenticated;

-- ============================================================================
-- 4. RPC C: public.admin_recover_stale_exchange_dispute(...)
-- ============================================================================
-- Active AAL2 admin-only stale-claim recovery. Verifies authoritatively from
-- `platform_users` that the currently assigned moderator is suspended, banned,
-- deleted, missing, or role-revoked before either:
--   (a) transferring assignment to an explicit active eligible moderator
--       (p_target_moderator_id IS NOT NULL, action_type = 'recovered'), OR
--   (b) safely unassigning back to unclaimed `open` queue state
--       (p_target_moderator_id IS NULL, action_type = 'unassigned').
CREATE OR REPLACE FUNCTION public.admin_recover_stale_exchange_dispute(
    p_dispute_id UUID,
    p_target_moderator_id UUID DEFAULT NULL::uuid,
    p_reason TEXT DEFAULT 'Recovering dispute locked by inactive or revoked moderator'::text,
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
    v_reason TEXT := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_reason, ''), '[[:cntrl:]]+', ' ', 'g')
    );
    v_request_hash TEXT;
    v_replayed_payload JSONB;
    v_dispute public.disputes%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_prev_mod public.platform_users%ROWTYPE;
    v_target_mod public.platform_users%ROWTYPE;
    v_new_moderator_id UUID := NULL;
    v_new_moderator_public_id VARCHAR(12) := NULL;
    v_stale_reason TEXT;
    v_action_type TEXT;
    v_new_status TEXT;
    v_new_claimed_at TIMESTAMPTZ;
    v_history_id UUID;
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

    IF v_caller_role <> 'admin' THEN
        RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Only active administrators may recover stale dispute assignments'
            USING ERRCODE = '42501';
    END IF;

    IF public._current_jwt_aal() IS DISTINCT FROM 'aal2'
       OR NOT public.is_admin_user() THEN
        RAISE EXCEPTION 'MFA_REQUIRED: Multi-factor authentication (aal2) is required for administrator actions'
            USING ERRCODE = '42501';
    END IF;

    IF p_dispute_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_DISPUTE: Dispute ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_reason) < 10
       OR pg_catalog.char_length(v_reason) > 500 THEN
        RAISE EXCEPTION 'INVALID_REASON: Recovery reason must be between 10 and 500 characters'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'admin_recover_stale_exchange_dispute',
                p_dispute_id,
                p_target_moderator_id,
                v_reason
            )
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'admin_recover_stale_exchange_dispute',
            p_idempotency_key,
            v_request_hash,
            NULL,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different stale recovery parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN v_replayed_payload;
        END IF;
    END IF;

    -- Lock dispute -> allocation deterministically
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

    -- Anti-self-moderation & non-enumeration check
    IF v_caller_user_id = v_dispute.opened_by_user_id
       OR v_caller_user_id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id) THEN
        RAISE EXCEPTION 'DISPUTE_ACCESS_DENIED: Dispute not found or not accessible'
            USING ERRCODE = '42501';
    END IF;

    IF v_dispute.status NOT IN ('open', 'under_review', 'appealed') THEN
        RAISE EXCEPTION 'DISPUTE_NOT_RECOVERABLE: Terminal dispute in status % cannot be recovered', v_dispute.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status <> 'disputed' THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION_STATUS: Allocation is not in disputed state (current: %)', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    IF v_dispute.status = 'open' OR v_dispute.assigned_moderator_id IS NULL THEN
        RAISE EXCEPTION 'DISPUTE_NOT_ASSIGNED: Dispute does not hold a moderator assignment to recover'
            USING ERRCODE = '55000';
    END IF;

    -- Authoritative eligibility verification on current assigned moderator (never trust client flags)
    SELECT *
    INTO v_prev_mod
    FROM public.platform_users AS pu
    WHERE pu.id = v_dispute.assigned_moderator_id
    FOR SHARE;

    IF FOUND
       AND v_prev_mod.account_status = 'active'
       AND v_prev_mod.role IN ('moderator', 'admin') THEN
        RAISE EXCEPTION 'ASSIGNMENT_NOT_STALE: Assigned moderator is currently active and eligible'
            USING ERRCODE = '55000';
    END IF;

    v_stale_reason := CASE
        WHEN v_prev_mod.id IS NULL THEN 'moderator_missing'
        WHEN v_prev_mod.account_status <> 'active' THEN 'moderator_inactive_' || v_prev_mod.account_status
        ELSE 'moderator_role_revoked'
    END;

    IF p_target_moderator_id IS NOT NULL THEN
        SELECT *
        INTO v_target_mod
        FROM public.platform_users AS pu
        WHERE pu.id = p_target_moderator_id
        FOR SHARE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'TARGET_MODERATOR_INELIGIBLE: Target moderator does not exist'
                USING ERRCODE = '22023';
        END IF;

        IF v_target_mod.id = v_dispute.opened_by_user_id
           OR v_target_mod.id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id) THEN
            RAISE EXCEPTION 'SELF_MODERATION_FORBIDDEN: Target moderator cannot be involved in the disputed exchange'
                USING ERRCODE = '42501';
        END IF;

        IF v_target_mod.account_status <> 'active'
           OR v_target_mod.role NOT IN ('moderator', 'admin') THEN
            RAISE EXCEPTION 'TARGET_MODERATOR_INELIGIBLE: Target user is not an active moderator or admin'
                USING ERRCODE = '22023';
        END IF;

        v_action_type := 'recovered';
        v_new_status := v_dispute.status;
        v_new_claimed_at := v_now;
        v_new_moderator_id := v_target_mod.id;
        v_new_moderator_public_id := v_target_mod.public_id;
    ELSE
        v_action_type := 'unassigned';
        v_new_status := 'open';
        v_new_claimed_at := NULL;
        v_new_moderator_id := NULL;
        v_new_moderator_public_id := NULL;
    END IF;

    UPDATE public.disputes
    SET status = v_new_status,
        assigned_moderator_id = v_new_moderator_id,
        claimed_at = v_new_claimed_at
    WHERE id = v_dispute.id
      AND status = v_dispute.status
      AND assigned_moderator_id = v_dispute.assigned_moderator_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'CONCURRENT_DISPUTE_MODIFICATION: Dispute assignment changed concurrently'
            USING ERRCODE = '55000';
    END IF;

    INSERT INTO public.dispute_assignment_history (
        dispute_id,
        allocation_id,
        previous_moderator_id,
        new_moderator_id,
        initiated_by_admin_id,
        action_type,
        previous_status,
        new_status,
        reason,
        idempotency_key,
        created_at
    ) VALUES (
        v_dispute.id,
        v_alloc.id,
        v_dispute.assigned_moderator_id,
        v_new_moderator_id,
        v_caller_user_id,
        v_action_type,
        v_dispute.status,
        v_new_status,
        v_reason,
        p_idempotency_key,
        v_now
    )
    RETURNING id INTO v_history_id;

    INSERT INTO public.match_events (
        match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
    ) VALUES (
        v_alloc.match_request_id,
        v_alloc.id,
        v_caller_user_id,
        CASE WHEN v_action_type = 'unassigned' THEN 'dispute.stale_unassigned' ELSE 'dispute.stale_recovered' END,
        pg_catalog.jsonb_build_object(
            'dispute_id', v_dispute.id,
            'previous_status', v_dispute.status,
            'new_status', v_new_status,
            'stale_reason', v_stale_reason,
            'recovered_at', v_now
        )
    );

    INSERT INTO public.audit_logs (
        actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
    ) VALUES (
        v_caller_user_id,
        'admin',
        CASE WHEN v_action_type = 'unassigned' THEN 'dispute.stale_unassigned' ELSE 'dispute.stale_recovered' END,
        'disputes',
        v_dispute.id,
        pg_catalog.jsonb_build_object(
            'allocation_id', v_alloc.id,
            'history_id', v_history_id,
            'previous_moderator_id', v_dispute.assigned_moderator_id,
            'new_moderator_id', v_new_moderator_id,
            'previous_status', v_dispute.status,
            'new_status', v_new_status,
            'stale_reason', v_stale_reason,
            'reason', v_reason,
            'idempotency_key', p_idempotency_key
        )
    );

    v_response := pg_catalog.jsonb_build_object(
        'dispute_id', v_dispute.id,
        'allocation_id', v_alloc.id,
        'action_type', v_action_type,
        'stale_reason', v_stale_reason,
        'previous_status', v_dispute.status,
        'status', v_new_status,
        'previous_moderator_id', v_dispute.assigned_moderator_id,
        'assigned_moderator_id', v_new_moderator_id,
        'assigned_moderator_public_id', v_new_moderator_public_id,
        'claimed_at', v_new_claimed_at,
        'history_id', v_history_id
    );

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'admin_recover_stale_exchange_dispute',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_recover_stale_exchange_dispute(UUID, UUID, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_recover_stale_exchange_dispute(UUID, UUID, TEXT, UUID)
    TO authenticated;
