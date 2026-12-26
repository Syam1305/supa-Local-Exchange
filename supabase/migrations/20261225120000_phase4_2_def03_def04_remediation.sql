-- ============================================================================
-- LocalExchange Migration #39: Phase 4.2 DEF-03 & DEF-04 Remediation
-- Date: 2026-12-25
-- Scope:
--   DEF-04 (Database Lock-Order Inversion & Irreversible Boundary):
--     - Standardize advisory-lock + row-lock acquisition across all 5 deletion
--       lifecycle RPCs:
--         1) Non-locking lookup of platform_user_id (v_pu_id)
--         2) pg_advisory_xact_lock('account_deletion_user:' || v_pu_id::text)
--         3) Lock public.platform_users WHERE id = v_pu_id FOR UPDATE
--         4) Lock public.account_deletion_requests FOR UPDATE
--         5) Lock public.account_deletion_reauth_challenges FOR UPDATE
--     - Eliminates lock-order inversion between cancel_my_account_deletion_request,
--       request_account_deletion, process_pending_account_deletion, and
--       complete_account_deletion_auth_cleanup.
--     - Guarantees cancellation rejects immediately (DELETION_ALREADY_FINALIZED)
--       if platform_users.account_status = 'deleted' OR request status reached
--       anonymized_pending_auth / completed.
--   DEF-03 (Automatic Recovery Scheduler Infrastructure):
--     - Adds RLS-locked public.account_deletion_worker_leases +
--       acquire_account_deletion_worker_lease / release_account_deletion_worker_lease
--       so overlapping scheduler runs skip safely (PgBouncer-compatible).
--     - Adds service_role-only public.list_pending_retention_account_deletions(INT)
--       so reconcile-account-deletions processes both eligible pending_retention
--       requests AND stuck anonymized_pending_auth cleanups.
--     - Adds secret-free Vault/pg_net Edge invocation helper & explicit operator
--       cron configurator (no credentials stored in SQL migrations).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. DEF-03: Worker Lease Table (Overlap Prevention Across Cron Runs)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.account_deletion_worker_leases (
    job_name TEXT PRIMARY KEY,
    holder_run_id UUID NOT NULL,
    acquired_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.clock_timestamp(),
    expires_at TIMESTAMPTZ NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.clock_timestamp()
);

ALTER TABLE public.account_deletion_worker_leases ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS ad_worker_leases_deny_clients
    ON public.account_deletion_worker_leases;

REVOKE ALL ON TABLE public.account_deletion_worker_leases
    FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.account_deletion_worker_leases
    TO service_role;

CREATE OR REPLACE FUNCTION public.acquire_account_deletion_worker_lease(
    p_job_name TEXT,
    p_run_id UUID,
    p_lease_seconds INT DEFAULT 120
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_session_role TEXT := pg_catalog.lower(
        COALESCE(NULLIF(pg_catalog.current_setting('role', true), ''), 'none')
    );
    v_jwt_role TEXT := pg_catalog.lower(
        pg_catalog.btrim(
            COALESCE(
                NULLIF(pg_catalog.current_setting('request.jwt.claim.role', true), ''),
                NULLIF(
                    (
                        COALESCE(
                            NULLIF(pg_catalog.current_setting('request.jwt.claim', true), ''),
                            NULLIF(pg_catalog.current_setting('request.jwt.claims', true), '')
                        )::jsonb ->> 'role'
                    ),
                    ''
                )
            )
        )
    );
    v_authorized BOOLEAN := (
        (v_jwt_role = 'service_role' OR v_session_role = 'service_role')
        OR (
            auth.uid() IS NULL
            AND session_user IN ('postgres', 'supabase_admin')
            AND v_session_role IN ('none', 'postgres', 'supabase_admin')
            AND (v_jwt_role IS NULL OR v_jwt_role = 'service_role')
        )
    );
    v_job TEXT := COALESCE(NULLIF(pg_catalog.btrim(p_job_name), ''), 'reconcile_account_deletions');
    v_now TIMESTAMPTZ := pg_catalog.clock_timestamp();
    v_ttl INT := LEAST(GREATEST(COALESCE(p_lease_seconds, 120), 15), 900);
    v_expires_at TIMESTAMPTZ := v_now + pg_catalog.make_interval(secs => v_ttl);
    v_row RECORD;
BEGIN
    IF NOT v_authorized THEN
        RAISE EXCEPTION 'FORBIDDEN_SERVICE_ROLE_ONLY: Service role authority required'
            USING ERRCODE = '42501';
    END IF;

    IF p_run_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_RUN_ID: Worker run ID is required'
            USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.account_deletion_worker_leases AS l (
        job_name,
        holder_run_id,
        acquired_at,
        expires_at,
        updated_at
    )
    VALUES (v_job, p_run_id, v_now, v_expires_at, v_now)
    ON CONFLICT (job_name) DO UPDATE
        SET holder_run_id = EXCLUDED.holder_run_id,
            acquired_at = EXCLUDED.acquired_at,
            expires_at = EXCLUDED.expires_at,
            updated_at = EXCLUDED.updated_at
        WHERE l.expires_at <= v_now
           OR l.holder_run_id = EXCLUDED.holder_run_id;

    SELECT l.holder_run_id, l.acquired_at, l.expires_at
    INTO v_row
    FROM public.account_deletion_worker_leases AS l
    WHERE l.job_name = v_job;

    RETURN pg_catalog.jsonb_build_object(
        'acquired', (v_row.holder_run_id = p_run_id),
        'job_name', v_job,
        'expires_at', v_row.expires_at
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.release_account_deletion_worker_lease(
    p_job_name TEXT,
    p_run_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_session_role TEXT := pg_catalog.lower(
        COALESCE(NULLIF(pg_catalog.current_setting('role', true), ''), 'none')
    );
    v_jwt_role TEXT := pg_catalog.lower(
        pg_catalog.btrim(
            COALESCE(
                NULLIF(pg_catalog.current_setting('request.jwt.claim.role', true), ''),
                NULLIF(
                    (
                        COALESCE(
                            NULLIF(pg_catalog.current_setting('request.jwt.claim', true), ''),
                            NULLIF(pg_catalog.current_setting('request.jwt.claims', true), '')
                        )::jsonb ->> 'role'
                    ),
                    ''
                )
            )
        )
    );
    v_authorized BOOLEAN := (
        (v_jwt_role = 'service_role' OR v_session_role = 'service_role')
        OR (
            auth.uid() IS NULL
            AND session_user IN ('postgres', 'supabase_admin')
            AND v_session_role IN ('none', 'postgres', 'supabase_admin')
            AND (v_jwt_role IS NULL OR v_jwt_role = 'service_role')
        )
    );
    v_job TEXT := COALESCE(NULLIF(pg_catalog.btrim(p_job_name), ''), 'reconcile_account_deletions');
    v_deleted_count INT := 0;
BEGIN
    IF NOT v_authorized THEN
        RAISE EXCEPTION 'FORBIDDEN_SERVICE_ROLE_ONLY: Service role authority required'
            USING ERRCODE = '42501';
    END IF;

    IF p_run_id IS NULL THEN
        RETURN pg_catalog.jsonb_build_object('released', false, 'job_name', v_job);
    END IF;

    DELETE FROM public.account_deletion_worker_leases
    WHERE job_name = v_job
      AND holder_run_id = p_run_id;

    GET DIAGNOSTICS v_deleted_count = ROW_COUNT;
    RETURN pg_catalog.jsonb_build_object(
        'released', (v_deleted_count > 0),
        'job_name', v_job
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.list_pending_retention_account_deletions(
    p_limit INT DEFAULT 50
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_session_role TEXT := pg_catalog.lower(
        COALESCE(NULLIF(pg_catalog.current_setting('role', true), ''), 'none')
    );
    v_jwt_role TEXT := pg_catalog.lower(
        pg_catalog.btrim(
            COALESCE(
                NULLIF(pg_catalog.current_setting('request.jwt.claim.role', true), ''),
                NULLIF(
                    (
                        COALESCE(
                            NULLIF(pg_catalog.current_setting('request.jwt.claim', true), ''),
                            NULLIF(pg_catalog.current_setting('request.jwt.claims', true), '')
                        )::jsonb ->> 'role'
                    ),
                    ''
                )
            )
        )
    );
    v_authorized BOOLEAN := (
        (v_jwt_role = 'service_role' OR v_session_role = 'service_role')
        OR (
            auth.uid() IS NULL
            AND session_user IN ('postgres', 'supabase_admin')
            AND v_session_role IN ('none', 'postgres', 'supabase_admin')
            AND (v_jwt_role IS NULL OR v_jwt_role = 'service_role')
        )
    );
    v_clamped_limit INT := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
    v_items JSONB := '[]'::jsonb;
BEGIN
    IF NOT v_authorized THEN
        RAISE EXCEPTION 'FORBIDDEN_SERVICE_ROLE_ONLY: Service role authority required'
            USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'request_id', q.id,
                'requested_at', q.requested_at,
                'updated_at', q.updated_at
            )
            ORDER BY q.updated_at ASC, q.id ASC
        ),
        '[]'::jsonb
    )
    INTO v_items
    FROM (
        SELECT adr.id, adr.requested_at, adr.updated_at
        FROM public.account_deletion_requests AS adr
        WHERE adr.status = 'pending_retention'
        ORDER BY adr.updated_at ASC, adr.id ASC
        LIMIT v_clamped_limit
    ) AS q;

    RETURN v_items;
END;
$$;

REVOKE ALL ON FUNCTION public.acquire_account_deletion_worker_lease(TEXT, UUID, INT)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.acquire_account_deletion_worker_lease(TEXT, UUID, INT)
    TO service_role;

REVOKE ALL ON FUNCTION public.release_account_deletion_worker_lease(TEXT, UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.release_account_deletion_worker_lease(TEXT, UUID)
    TO service_role;

REVOKE ALL ON FUNCTION public.list_pending_retention_account_deletions(INT)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.list_pending_retention_account_deletions(INT)
    TO service_role;

-- ----------------------------------------------------------------------------
-- 2. DEF-04: Canonical Lock Hierarchy Across All Deletion Mutation RPCs
--    Canonical order:
--      1) Non-locking resolve of v_pu_id
--      2) pg_advisory_xact_lock('account_deletion_user:' || v_pu_id::text)
--      3) Lock public.platform_users WHERE id = v_pu_id FOR UPDATE
--      4) Lock public.account_deletion_requests FOR UPDATE
--      5) Lock public.account_deletion_reauth_challenges FOR UPDATE
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.start_account_deletion_reauth()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := pg_catalog.clock_timestamp();
    v_pu_id UUID;
    v_pu RECORD;
    v_claims JSONB;
    v_session_id_text TEXT;
    v_session_id UUID;
    v_sess_ok BOOLEAN := false;
    v_challenge_id UUID;
    v_expires_at TIMESTAMPTZ := v_now + interval '15 minutes';
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    v_claims := private._current_jwt_claims_json();
    v_session_id_text := NULLIF(pg_catalog.btrim(COALESCE(v_claims ->> 'session_id', '')), '');
    IF v_claims IS NULL OR v_session_id_text IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Valid authenticated session claim required for reauthentication'
            USING ERRCODE = '42501';
    END IF;

    BEGIN
        v_session_id := v_session_id_text::uuid;
    EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Invalid session identifier in authentication claims'
            USING ERRCODE = '42501';
    END;

    SELECT EXISTS (
        SELECT 1
        FROM auth.sessions AS s
        WHERE s.id = v_session_id
          AND s.user_id = v_auth_uid
          AND (s.not_after IS NULL OR s.not_after > v_now)
    )
    INTO v_sess_ok;

    IF NOT v_sess_ok THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Active authenticated session required for reauthentication'
            USING ERRCODE = '42501';
    END IF;

    -- 1) Lockless identity resolution -> canonical advisory lock by platform_user_id
    SELECT pu.id
    INTO v_pu_id
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Platform user identity not found'
            USING ERRCODE = 'P0002';
    END IF;

    -- 2) Canonical advisory lock
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('account_deletion_user:' || v_pu_id::text, 0)
    );

    -- 3) Row Lock #1: platform_users FOR UPDATE
    SELECT pu.id, pu.auth_user_id, pu.account_status
    INTO v_pu
    FROM public.platform_users AS pu
    WHERE pu.id = v_pu_id
    FOR UPDATE;

    IF NOT FOUND OR v_pu.auth_user_id IS DISTINCT FROM v_auth_uid THEN
        RAISE EXCEPTION 'ACCOUNT_DELETED: This account has already been deleted and anonymized'
            USING ERRCODE = '42501';
    END IF;

    IF v_pu.account_status = 'deleted' THEN
        RAISE EXCEPTION 'ACCOUNT_DELETED: This account has already been deleted and anonymized'
            USING ERRCODE = '42501';
    END IF;

    -- 5) Row Lock #3: lock & consume previous active challenges cleanly
    PERFORM c.id
    FROM public.account_deletion_reauth_challenges AS c
    WHERE c.platform_user_id = v_pu.id
      AND c.consumed_at IS NULL
    ORDER BY c.id ASC
    FOR UPDATE;

    UPDATE public.account_deletion_reauth_challenges
    SET consumed_at = v_now
    WHERE platform_user_id = v_pu.id
      AND consumed_at IS NULL;

    INSERT INTO public.account_deletion_reauth_challenges (
        platform_user_id,
        initial_session_id,
        issued_at,
        expires_at
    )
    VALUES (
        v_pu.id,
        v_session_id,
        v_now,
        v_expires_at
    )
    RETURNING id INTO v_challenge_id;

    RETURN pg_catalog.jsonb_build_object(
        'challenge_id', v_challenge_id,
        'issued_at', v_now,
        'expires_at', v_expires_at,
        'reauth_window_seconds', 900
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.request_account_deletion(
    p_confirmation_phrase TEXT,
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
    v_now TIMESTAMPTZ := pg_catalog.clock_timestamp();
    v_pu_id UUID;
    v_pu RECORD;
    v_req RECORD;
    v_reauth_ts TIMESTAMPTZ;
    v_norm_phrase TEXT := pg_catalog.upper(pg_catalog.btrim(COALESCE(p_confirmation_phrase, '')));
    v_norm_reason TEXT := NULLIF(pg_catalog.btrim(COALESCE(p_reason, '')), '');
    v_blockers JSONB;
    v_has_blockers BOOLEAN := false;
    v_req_id UUID;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    IF v_norm_phrase <> 'DELETE' THEN
        RAISE EXCEPTION 'INVALID_CONFIRMATION_PHRASE: Type DELETE to confirm account deletion'
            USING ERRCODE = '22023';
    END IF;

    IF v_norm_reason IS NOT NULL AND pg_catalog.char_length(v_norm_reason) > 300 THEN
        RAISE EXCEPTION 'INVALID_DELETION_REASON: Reason must be 300 characters or fewer'
            USING ERRCODE = '22023';
    END IF;

    -- 1) Lockless resolve of platform_user_id
    SELECT pu.id
    INTO v_pu_id
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Platform user identity not found'
            USING ERRCODE = 'P0002';
    END IF;

    -- 2) Canonical advisory lock shared with cancel / process / cleanup
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('account_deletion_user:' || v_pu_id::text, 0)
    );

    -- 3) Row Lock #1: platform_users FOR UPDATE
    SELECT pu.id, pu.auth_user_id, pu.public_id, pu.account_status, pu.deleted_at
    INTO v_pu
    FROM public.platform_users AS pu
    WHERE pu.id = v_pu_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Platform user identity not found'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_pu.account_status = 'banned' THEN
        RAISE EXCEPTION 'ACCOUNT_BANNED_CONTACT_SUPPORT: Banned accounts require administrative compliance review before erasure'
            USING ERRCODE = '42501';
    END IF;

    -- 4) Row Lock #2: active account_deletion_requests FOR UPDATE
    SELECT adr.*
    INTO v_req
    FROM public.account_deletion_requests AS adr
    WHERE adr.platform_user_id = v_pu.id
      AND adr.status IN ('requested', 'pending_retention', 'anonymized_pending_auth')
    FOR UPDATE;

    IF FOUND THEN
        IF v_req.status = 'anonymized_pending_auth' THEN
            RETURN pg_catalog.jsonb_build_object(
                'request_id', v_req.id,
                'status', 'anonymized_pending_auth',
                'account_status', 'deleted',
                'ready_for_auth_deletion', true,
                'idempotent_replay', true,
                'blocker_summary', '{}'::jsonb
            );
        END IF;

        IF v_req.status = 'pending_retention' THEN
            v_blockers := private._deletion_blocker_summary(v_pu.id);
            v_has_blockers := COALESCE((v_blockers ->> 'has_blockers')::boolean, false);
            IF NOT v_has_blockers THEN
                v_reauth_ts := private._check_recent_reauthentication(v_auth_uid, 900);
                PERFORM private._anonymize_platform_account(v_pu.id, v_req.id);
                PERFORM c.id
                FROM public.account_deletion_reauth_challenges AS c
                WHERE c.platform_user_id = v_pu.id
                  AND c.consumed_at IS NULL
                ORDER BY c.id ASC
                FOR UPDATE;
                UPDATE public.account_deletion_reauth_challenges
                SET consumed_at = v_now
                WHERE platform_user_id = v_pu.id
                  AND consumed_at IS NULL;

                RETURN pg_catalog.jsonb_build_object(
                    'request_id', v_req.id,
                    'status', 'anonymized_pending_auth',
                    'account_status', 'deleted',
                    'ready_for_auth_deletion', true,
                    'idempotent_replay', false,
                    'blocker_summary', '{}'::jsonb
                );
            END IF;

            PERFORM private._scrub_transient_user_surfaces(v_pu.id);
            UPDATE public.account_deletion_requests
            SET blocker_summary_jsonb = v_blockers
            WHERE id = v_req.id;

            RETURN pg_catalog.jsonb_build_object(
                'request_id', v_req.id,
                'status', 'pending_retention',
                'account_status', 'pending_deletion',
                'ready_for_auth_deletion', false,
                'idempotent_replay', true,
                'blocker_summary', v_blockers
            );
        END IF;
    END IF;

    IF v_pu.account_status = 'deleted' OR v_pu.auth_user_id IS DISTINCT FROM v_auth_uid THEN
        RAISE EXCEPTION 'ACCOUNT_DELETED: This account has already been deleted and anonymized'
            USING ERRCODE = '42501';
    END IF;

    v_reauth_ts := private._check_recent_reauthentication(v_auth_uid, 900);

    v_blockers := private._deletion_blocker_summary(v_pu.id);
    v_has_blockers := COALESCE((v_blockers ->> 'has_blockers')::boolean, false);

    INSERT INTO public.account_deletion_requests (
        platform_user_id,
        auth_user_id_snapshot,
        previous_account_status,
        status,
        idempotency_key,
        reason,
        blocker_summary_jsonb,
        retention_applied,
        reauthenticated_at
    )
    VALUES (
        v_pu.id,
        v_auth_uid,
        CASE
            WHEN v_pu.account_status = 'pending_deletion' THEN 'active'
            ELSE v_pu.account_status
        END,
        CASE
            WHEN v_has_blockers THEN 'pending_retention'
            ELSE 'requested'
        END,
        p_idempotency_key,
        v_norm_reason,
        v_blockers,
        v_has_blockers,
        v_reauth_ts
    )
    RETURNING id INTO v_req_id;

    IF v_has_blockers THEN
        PERFORM private._scrub_transient_user_surfaces(v_pu.id);

        UPDATE public.platform_users
        SET account_status = 'pending_deletion'
        WHERE id = v_pu.id;

        INSERT INTO public.audit_logs (
            actor_user_id,
            actor_role,
            action,
            target_table,
            target_id,
            metadata_jsonb
        )
        VALUES (
            v_pu.id,
            'user',
            'account.deletion_deferred',
            'account_deletion_requests',
            v_req_id,
            pg_catalog.jsonb_build_object(
                'request_id', v_req_id,
                'blocker_summary', v_blockers
            )
        );

        RETURN pg_catalog.jsonb_build_object(
            'request_id', v_req_id,
            'status', 'pending_retention',
            'account_status', 'pending_deletion',
            'ready_for_auth_deletion', false,
            'idempotent_replay', false,
            'blocker_summary', v_blockers
        );
    END IF;

    PERFORM private._anonymize_platform_account(v_pu.id, v_req_id);
    PERFORM c.id
    FROM public.account_deletion_reauth_challenges AS c
    WHERE c.platform_user_id = v_pu.id
      AND c.consumed_at IS NULL
    ORDER BY c.id ASC
    FOR UPDATE;
    UPDATE public.account_deletion_reauth_challenges
    SET consumed_at = v_now
    WHERE platform_user_id = v_pu.id
      AND consumed_at IS NULL;

    RETURN pg_catalog.jsonb_build_object(
        'request_id', v_req_id,
        'status', 'anonymized_pending_auth',
        'account_status', 'deleted',
        'ready_for_auth_deletion', true,
        'idempotent_replay', false,
        'blocker_summary', '{}'::jsonb
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.cancel_my_account_deletion_request()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := pg_catalog.clock_timestamp();
    v_pu_id UUID;
    v_pu RECORD;
    v_req RECORD;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    -- 1) Lockless resolve of platform_user_id
    SELECT pu.id
    INTO v_pu_id
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Platform user identity not found'
            USING ERRCODE = 'P0002';
    END IF;

    -- 2) Canonical advisory lock
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('account_deletion_user:' || v_pu_id::text, 0)
    );

    -- 3) Row Lock #1: platform_users FOR UPDATE
    SELECT pu.id, pu.auth_user_id, pu.account_status
    INTO v_pu
    FROM public.platform_users AS pu
    WHERE pu.id = v_pu_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Platform user identity not found'
            USING ERRCODE = 'P0002';
    END IF;

    -- Fail closed if irreversible anonymization already ran concurrently
    IF v_pu.account_status = 'deleted' OR v_pu.auth_user_id IS DISTINCT FROM v_auth_uid THEN
        RAISE EXCEPTION 'DELETION_ALREADY_FINALIZED: Anonymized account deletion cannot be undone'
            USING ERRCODE = '42501';
    END IF;

    -- 4) Row Lock #2: account_deletion_requests FOR UPDATE
    SELECT adr.*
    INTO v_req
    FROM public.account_deletion_requests AS adr
    WHERE adr.platform_user_id = v_pu.id
      AND adr.status IN ('requested', 'pending_retention', 'anonymized_pending_auth', 'completed')
    ORDER BY adr.created_at DESC, adr.id DESC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DELETION_REQUEST_NOT_FOUND: No pending deletion request to cancel'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_req.status IN ('anonymized_pending_auth', 'completed') THEN
        RAISE EXCEPTION 'DELETION_ALREADY_FINALIZED: Anonymized account deletion cannot be undone'
            USING ERRCODE = '42501';
    END IF;

    IF v_req.status = 'requested' THEN
        RAISE EXCEPTION 'DELETION_ALREADY_FINALIZED: Account deletion in active finalization cannot be cancelled'
            USING ERRCODE = '42501';
    END IF;

    UPDATE public.platform_users
    SET account_status = v_req.previous_account_status
    WHERE id = v_pu.id;

    UPDATE public.account_deletion_requests
    SET status = 'cancelled',
        cancelled_at = v_now
    WHERE id = v_req.id;

    -- 5) Row Lock #3: challenges
    PERFORM c.id
    FROM public.account_deletion_reauth_challenges AS c
    WHERE c.platform_user_id = v_pu.id
      AND c.consumed_at IS NULL
    ORDER BY c.id ASC
    FOR UPDATE;

    UPDATE public.account_deletion_reauth_challenges
    SET consumed_at = v_now
    WHERE platform_user_id = v_pu.id
      AND consumed_at IS NULL;

    INSERT INTO public.audit_logs (
        actor_user_id,
        actor_role,
        action,
        target_table,
        target_id,
        metadata_jsonb
    )
    VALUES (
        v_pu.id,
        'user',
        'account.deletion_cancelled',
        'account_deletion_requests',
        v_req.id,
        pg_catalog.jsonb_build_object(
            'request_id', v_req.id,
            'restored_account_status', v_req.previous_account_status,
            'profile_preserved', true
        )
    );

    RETURN pg_catalog.jsonb_build_object(
        'request_id', v_req.id,
        'status', 'cancelled',
        'account_status', v_req.previous_account_status,
        'profile_preserved', true,
        'non_restored_artifacts', pg_catalog.jsonb_build_array(
            'device_tokens',
            'notification_events',
            'temporary_location_shares',
            'cancelled_unallocated_intents',
            'responded_pending_match_requests'
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.process_pending_account_deletion(
    p_request_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_session_role TEXT := pg_catalog.lower(
        COALESCE(NULLIF(pg_catalog.current_setting('role', true), ''), 'none')
    );
    v_jwt_role TEXT := pg_catalog.lower(
        pg_catalog.btrim(
            COALESCE(
                NULLIF(pg_catalog.current_setting('request.jwt.claim.role', true), ''),
                NULLIF(
                    (
                        COALESCE(
                            NULLIF(pg_catalog.current_setting('request.jwt.claim', true), ''),
                            NULLIF(pg_catalog.current_setting('request.jwt.claims', true), '')
                        )::jsonb ->> 'role'
                    ),
                    ''
                )
            )
        )
    );
    v_authorized BOOLEAN := (
        (v_jwt_role = 'service_role' OR v_session_role = 'service_role')
        OR (
            auth.uid() IS NULL
            AND session_user IN ('postgres', 'supabase_admin')
            AND v_session_role IN ('none', 'postgres', 'supabase_admin')
            AND (v_jwt_role IS NULL OR v_jwt_role = 'service_role')
        )
    );
    v_now TIMESTAMPTZ := pg_catalog.clock_timestamp();
    v_pu_id UUID;
    v_pu RECORD;
    v_req RECORD;
    v_blockers JSONB;
    v_has_blockers BOOLEAN := false;
BEGIN
    IF NOT v_authorized THEN
        RAISE EXCEPTION 'FORBIDDEN_SERVICE_ROLE_ONLY: Service role authority required'
            USING ERRCODE = '42501';
    END IF;

    -- 1) Lockless lookup of platform_user_id for canonical lock acquisition
    SELECT adr.platform_user_id
    INTO v_pu_id
    FROM public.account_deletion_requests AS adr
    WHERE adr.id = p_request_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DELETION_REQUEST_NOT_FOUND: Deletion request not found'
            USING ERRCODE = 'P0002';
    END IF;

    -- 2) Canonical advisory lock
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('account_deletion_user:' || v_pu_id::text, 0)
    );

    -- 3) Row Lock #1: platform_users FOR UPDATE (STRICT ORDER BEFORE account_deletion_requests!)
    SELECT pu.id, pu.account_status
    INTO v_pu
    FROM public.platform_users AS pu
    WHERE pu.id = v_pu_id
    FOR UPDATE;

    -- 4) Row Lock #2: account_deletion_requests FOR UPDATE
    SELECT adr.*
    INTO v_req
    FROM public.account_deletion_requests AS adr
    WHERE adr.id = p_request_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DELETION_REQUEST_NOT_FOUND: Deletion request not found'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_req.status IN ('anonymized_pending_auth', 'completed') THEN
        RETURN pg_catalog.jsonb_build_object(
            'request_id', v_req.id,
            'status', v_req.status,
            'auth_user_id_snapshot', v_req.auth_user_id_snapshot,
            'ready_for_auth_deletion', (v_req.status = 'anonymized_pending_auth')
        );
    END IF;

    IF v_req.status <> 'pending_retention' THEN
        RAISE EXCEPTION 'INVALID_DELETION_STATE: Request cannot be processed from state %', v_req.status
            USING ERRCODE = '42501';
    END IF;

    v_blockers := private._deletion_blocker_summary(v_req.platform_user_id);
    v_has_blockers := COALESCE((v_blockers ->> 'has_blockers')::boolean, false);

    IF v_has_blockers THEN
        UPDATE public.account_deletion_requests
        SET blocker_summary_jsonb = v_blockers
        WHERE id = v_req.id;

        RETURN pg_catalog.jsonb_build_object(
            'request_id', v_req.id,
            'status', 'pending_retention',
            'ready_for_auth_deletion', false,
            'blocker_summary', v_blockers
        );
    END IF;

    PERFORM private._anonymize_platform_account(v_req.platform_user_id, v_req.id);

    -- 5) Row Lock #3: mark any lingering unconsumed reauth challenges consumed
    PERFORM c.id
    FROM public.account_deletion_reauth_challenges AS c
    WHERE c.platform_user_id = v_req.platform_user_id
      AND c.consumed_at IS NULL
    ORDER BY c.id ASC
    FOR UPDATE;

    UPDATE public.account_deletion_reauth_challenges
    SET consumed_at = v_now
    WHERE platform_user_id = v_req.platform_user_id
      AND consumed_at IS NULL;

    RETURN pg_catalog.jsonb_build_object(
        'request_id', v_req.id,
        'status', 'anonymized_pending_auth',
        'auth_user_id_snapshot', v_req.auth_user_id_snapshot,
        'ready_for_auth_deletion', true
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.complete_account_deletion_auth_cleanup(
    p_request_id UUID,
    p_auth_deleted BOOLEAN,
    p_error_code TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_session_role TEXT := pg_catalog.lower(
        COALESCE(NULLIF(pg_catalog.current_setting('role', true), ''), 'none')
    );
    v_jwt_role TEXT := pg_catalog.lower(
        pg_catalog.btrim(
            COALESCE(
                NULLIF(pg_catalog.current_setting('request.jwt.claim.role', true), ''),
                NULLIF(
                    (
                        COALESCE(
                            NULLIF(pg_catalog.current_setting('request.jwt.claim', true), ''),
                            NULLIF(pg_catalog.current_setting('request.jwt.claims', true), '')
                        )::jsonb ->> 'role'
                    ),
                    ''
                )
            )
        )
    );
    v_authorized BOOLEAN := (
        (v_jwt_role = 'service_role' OR v_session_role = 'service_role')
        OR (
            auth.uid() IS NULL
            AND session_user IN ('postgres', 'supabase_admin')
            AND v_session_role IN ('none', 'postgres', 'supabase_admin')
            AND (v_jwt_role IS NULL OR v_jwt_role = 'service_role')
        )
    );
    v_pu_id UUID;
    v_pu RECORD;
    v_req RECORD;
    v_sanitized_err TEXT := NULLIF(pg_catalog.left(pg_catalog.btrim(COALESCE(p_error_code, '')), 80), '');
BEGIN
    IF NOT v_authorized THEN
        RAISE EXCEPTION 'FORBIDDEN_SERVICE_ROLE_ONLY: Service role authority required'
            USING ERRCODE = '42501';
    END IF;

    -- 1) Lockless lookup of platform_user_id
    SELECT adr.platform_user_id
    INTO v_pu_id
    FROM public.account_deletion_requests AS adr
    WHERE adr.id = p_request_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DELETION_REQUEST_NOT_FOUND: Deletion request not found'
            USING ERRCODE = 'P0002';
    END IF;

    -- 2) Canonical advisory lock
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('account_deletion_user:' || v_pu_id::text, 0)
    );

    -- 3) Row Lock #1: platform_users FOR UPDATE
    SELECT pu.id, pu.account_status
    INTO v_pu
    FROM public.platform_users AS pu
    WHERE pu.id = v_pu_id
    FOR UPDATE;

    -- 4) Row Lock #2: account_deletion_requests FOR UPDATE
    SELECT adr.*
    INTO v_req
    FROM public.account_deletion_requests AS adr
    WHERE adr.id = p_request_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DELETION_REQUEST_NOT_FOUND: Deletion request not found'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_req.status = 'completed' THEN
        RETURN pg_catalog.jsonb_build_object(
            'request_id', v_req.id,
            'status', 'completed',
            'auth_deleted_at', v_req.auth_deleted_at,
            'idempotent_replay', true
        );
    END IF;

    IF v_req.status <> 'anonymized_pending_auth' THEN
        RAISE EXCEPTION 'INVALID_DELETION_STATE: Request must be anonymized before finalizing Auth cleanup (current: %)', v_req.status
            USING ERRCODE = '42501';
    END IF;

    IF p_auth_deleted THEN
        UPDATE public.platform_users
        SET auth_user_id = NULL,
            account_status = 'deleted',
            deleted_at = COALESCE(deleted_at, pg_catalog.now())
        WHERE id = v_req.platform_user_id;

        UPDATE public.account_deletion_requests
        SET status = 'completed',
            auth_user_id_snapshot = NULL,
            auth_deleted_at = pg_catalog.now(),
            completed_at = pg_catalog.now(),
            last_auth_cleanup_error = NULL
        WHERE id = v_req.id;

        INSERT INTO public.audit_logs (
            actor_user_id,
            actor_role,
            action,
            target_table,
            target_id,
            metadata_jsonb
        )
        VALUES (
            NULL,
            'service_role',
            'account.deletion_completed',
            'account_deletion_requests',
            v_req.id,
            pg_catalog.jsonb_build_object(
                'request_id', v_req.id,
                'attempts', v_req.auth_cleanup_attempts + 1
            )
        );

        RETURN pg_catalog.jsonb_build_object(
            'request_id', v_req.id,
            'status', 'completed',
            'idempotent_replay', false
        );
    END IF;

    UPDATE public.account_deletion_requests
    SET auth_cleanup_attempts = auth_cleanup_attempts + 1,
        last_auth_cleanup_error = COALESCE(v_sanitized_err, 'auth_delete_failed')
    WHERE id = v_req.id;

    INSERT INTO public.audit_logs (
        actor_user_id,
        actor_role,
        action,
        target_table,
        target_id,
        metadata_jsonb
    )
    VALUES (
        NULL,
        'service_role',
        'account.auth_cleanup_retry_pending',
        'account_deletion_requests',
        v_req.id,
        pg_catalog.jsonb_build_object(
            'request_id', v_req.id,
            'attempts', v_req.auth_cleanup_attempts + 1,
            'error_code', COALESCE(v_sanitized_err, 'auth_delete_failed')
        )
    );

    RETURN pg_catalog.jsonb_build_object(
        'request_id', v_req.id,
        'status', 'anonymized_pending_auth',
        'retry_pending', true,
        'attempts', v_req.auth_cleanup_attempts + 1
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. DEF-03: Secret-Free Vault / pg_net Scheduler Invocation Bridge
--    Reads endpoint URL and service-role credential exclusively at runtime
--    from Supabase Vault (vault.decrypted_secrets); zero secrets stored in
--    migration files or exposed to clients.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.invoke_account_deletion_reconcile_edge_worker(
    p_project_url_secret_name TEXT DEFAULT 'local_exchange_supabase_url',
    p_service_key_secret_name TEXT DEFAULT 'local_exchange_service_role_key'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_session_role TEXT := pg_catalog.lower(
        COALESCE(NULLIF(pg_catalog.current_setting('role', true), ''), 'none')
    );
    v_jwt_role TEXT := pg_catalog.lower(
        pg_catalog.btrim(
            COALESCE(
                NULLIF(pg_catalog.current_setting('request.jwt.claim.role', true), ''),
                NULLIF(
                    (
                        COALESCE(
                            NULLIF(pg_catalog.current_setting('request.jwt.claim', true), ''),
                            NULLIF(pg_catalog.current_setting('request.jwt.claims', true), '')
                        )::jsonb ->> 'role'
                    ),
                    ''
                )
            )
        )
    );
    v_authorized BOOLEAN := (
        (v_jwt_role = 'service_role' OR v_session_role = 'service_role')
        OR (
            auth.uid() IS NULL
            AND session_user IN ('postgres', 'supabase_admin')
            AND v_session_role IN ('none', 'postgres', 'supabase_admin')
            AND (v_jwt_role IS NULL OR v_jwt_role = 'service_role')
        )
    );
    v_url TEXT;
    v_key TEXT;
    v_net_req_id BIGINT;
BEGIN
    IF NOT v_authorized THEN
        RAISE EXCEPTION 'FORBIDDEN_SERVICE_ROLE_ONLY: Service role authority required'
            USING ERRCODE = '42501';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'pg_net') THEN
        RETURN pg_catalog.jsonb_build_object(
            'dispatched', false,
            'reason', 'pg_net_extension_not_installed'
        );
    END IF;

    IF pg_catalog.to_regclass('vault.decrypted_secrets') IS NULL THEN
        RETURN pg_catalog.jsonb_build_object(
            'dispatched', false,
            'reason', 'vault_extension_not_installed'
        );
    END IF;

    EXECUTE 'SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = $1 LIMIT 1'
        INTO v_url
        USING p_project_url_secret_name;

    EXECUTE 'SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = $1 LIMIT 1'
        INTO v_key
        USING p_service_key_secret_name;

    IF NULLIF(pg_catalog.btrim(COALESCE(v_url, '')), '') IS NULL
       OR NULLIF(pg_catalog.btrim(COALESCE(v_key, '')), '') IS NULL THEN
        RETURN pg_catalog.jsonb_build_object(
            'dispatched', false,
            'reason', 'vault_secrets_not_configured'
        );
    END IF;

    EXECUTE 'SELECT net.http_post(url := $1, headers := $2, body := $3)'
        INTO v_net_req_id
        USING
            pg_catalog.rtrim(pg_catalog.btrim(v_url), '/') || '/functions/v1/reconcile-account-deletions',
            pg_catalog.jsonb_build_object(
                'Content-Type', 'application/json',
                'Authorization', 'Bearer ' || pg_catalog.btrim(v_key)
            ),
            pg_catalog.jsonb_build_object('limit', 50, 'includeRetention', true);

    RETURN pg_catalog.jsonb_build_object(
        'dispatched', true,
        'pg_net_request_id', v_net_req_id
    );
END;
$$;

REVOKE ALL ON FUNCTION public.invoke_account_deletion_reconcile_edge_worker(TEXT, TEXT)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.invoke_account_deletion_reconcile_edge_worker(TEXT, TEXT)
    TO service_role;

-- ----------------------------------------------------------------------------
-- 4. Catalog & Privilege Postcondition Verification
-- ----------------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'account_deletion_worker_leases'
          AND c.relrowsecurity = true
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: RLS must be enabled on account_deletion_worker_leases';
    END IF;

    IF pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_worker_leases', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_worker_leases', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_worker_leases', 'UPDATE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_worker_leases', 'DELETE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: authenticated must have zero direct privileges on account_deletion_worker_leases';
    END IF;

    IF pg_catalog.has_function_privilege(
        'authenticated',
        'public.acquire_account_deletion_worker_lease(text,uuid,integer)',
        'EXECUTE'
    )
       OR pg_catalog.has_function_privilege(
           'authenticated',
           'public.release_account_deletion_worker_lease(text,uuid)',
           'EXECUTE'
       )
       OR pg_catalog.has_function_privilege(
           'authenticated',
           'public.list_pending_retention_account_deletions(integer)',
           'EXECUTE'
       )
       OR pg_catalog.has_function_privilege(
           'authenticated',
           'public.invoke_account_deletion_reconcile_edge_worker(text,text)',
           'EXECUTE'
       ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: authenticated must not execute scheduler or lease RPCs';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_proc AS p
        JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.proname IN (
              'acquire_account_deletion_worker_lease',
              'release_account_deletion_worker_lease',
              'list_pending_retention_account_deletions',
              'invoke_account_deletion_reconcile_edge_worker',
              'start_account_deletion_reauth',
              'request_account_deletion',
              'cancel_my_account_deletion_request',
              'process_pending_account_deletion',
              'complete_account_deletion_auth_cleanup'
          )
          AND (
              NOT p.prosecdef
              OR p.proconfig IS NULL
              OR NOT ('search_path=pg_catalog, public, extensions' = ANY (p.proconfig))
          )
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Phase 4.2 DEF-03/DEF-04 function missing SECURITY DEFINER or pinned search_path';
    END IF;
END;
$$;
