-- ============================================================================
-- LocalExchange Migration #38: Phase 4.2 Security Remediation (DEF-01..DEF-07)
-- Date: 2026-12-24
-- Scope: Remediates findings from independent CLS-02 Part 1 security review:
--   DEF-01: Challenge-bound server-verified fresh OTP reauthentication (rejects
--           ordinary recent logins, missing/malformed/spoofed claims, and
--           stale/mismatched sessions).
--   DEF-03: Adds service_role-only list_account_deletions_pending_auth() so an
--           independent server recovery worker can reconcile stuck
--           anonymized_pending_auth requests without any user JWT.
--   DEF-04: Preserves reversible user_profiles fields while in
--           pending_retention so cancellation restores account access with
--           an intact profile, while documenting/returning non-restored
--           immediately stopped marketplace/session artifacts.
--   DEF-07: Includes 'disputed' in unresolved allocation blocker detection so
--           disputed allocations always block deletion even across dispute
--           status edge transitions.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. DEF-01: Explicit Reauthentication Challenges Table (RLS + RPC-only)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.account_deletion_reauth_challenges (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    initial_session_id UUID NOT NULL,
    issued_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.clock_timestamp(),
    expires_at TIMESTAMPTZ NOT NULL,
    consumed_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_adr_challenges_user_active
    ON public.account_deletion_reauth_challenges (platform_user_id, issued_at DESC)
    WHERE consumed_at IS NULL;

ALTER TABLE public.account_deletion_reauth_challenges ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS adr_challenges_deny_direct_clients
    ON public.account_deletion_reauth_challenges;

REVOKE ALL ON TABLE public.account_deletion_reauth_challenges
    FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.account_deletion_reauth_challenges
    TO service_role;

-- ----------------------------------------------------------------------------
-- 2. DEF-01: Strict JWT Claim Parser & Challenge-Bound Reauth Verification
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private._current_jwt_claims_json()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_claims_raw TEXT := COALESCE(
        NULLIF(pg_catalog.btrim(pg_catalog.current_setting('request.jwt.claims', true)), ''),
        NULLIF(pg_catalog.btrim(pg_catalog.current_setting('request.jwt.claim', true)), '')
    );
    v_claims JSONB;
BEGIN
    IF v_claims_raw IS NULL THEN
        RETURN NULL;
    END IF;

    BEGIN
        v_claims := v_claims_raw::jsonb;
    EXCEPTION WHEN OTHERS THEN
        RETURN NULL;
    END;

    IF pg_catalog.jsonb_typeof(v_claims) <> 'object' THEN
        RETURN NULL;
    END IF;

    RETURN v_claims;
END;
$$;

CREATE OR REPLACE FUNCTION private._latest_reauth_timestamp(
    p_auth_uid UUID
)
RETURNS TIMESTAMPTZ
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_now TIMESTAMPTZ := pg_catalog.clock_timestamp();
    v_deleted_at TIMESTAMPTZ;
    v_pu_id UUID;
    v_claims JSONB;
    v_sub_text TEXT;
    v_session_id_text TEXT;
    v_session_id UUID;
    v_elem JSONB;
    v_method TEXT;
    v_ts_text TEXT;
    v_claim_amr_epoch DOUBLE PRECISION;
    v_sess RECORD;
    v_challenge RECORD;
BEGIN
    SELECT au.deleted_at
    INTO v_deleted_at
    FROM auth.users AS au
    WHERE au.id = p_auth_uid;

    IF NOT FOUND OR v_deleted_at IS NOT NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authenticated identity not available'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id
    INTO v_pu_id
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = p_auth_uid;

    IF NOT FOUND THEN
        RETURN '-infinity'::timestamptz;
    END IF;

    -- Must have valid structured JWT claims including sub (if set), session_id, and otp amr
    v_claims := private._current_jwt_claims_json();
    IF v_claims IS NULL THEN
        RETURN '-infinity'::timestamptz;
    END IF;

    v_sub_text := NULLIF(pg_catalog.btrim(v_claims ->> 'sub'), '');
    IF v_sub_text IS NOT NULL AND v_sub_text <> p_auth_uid::text THEN
        RETURN '-infinity'::timestamptz;
    END IF;

    v_session_id_text := NULLIF(pg_catalog.btrim(v_claims ->> 'session_id'), '');
    IF v_session_id_text IS NULL THEN
        RETURN '-infinity'::timestamptz;
    END IF;

    BEGIN
        v_session_id := v_session_id_text::uuid;
    EXCEPTION WHEN OTHERS THEN
        RETURN '-infinity'::timestamptz;
    END;

    IF pg_catalog.jsonb_typeof(v_claims -> 'amr') <> 'array' THEN
        RETURN '-infinity'::timestamptz;
    END IF;

    FOR v_elem IN
        SELECT value
        FROM pg_catalog.jsonb_array_elements(v_claims -> 'amr')
    LOOP
        IF pg_catalog.jsonb_typeof(v_elem) <> 'object' THEN
            CONTINUE;
        END IF;
        v_method := pg_catalog.lower(pg_catalog.btrim(COALESCE(v_elem ->> 'method', '')));
        v_ts_text := v_elem ->> 'timestamp';
        IF v_method IN ('otp', 'sms', 'phone') AND v_ts_text ~ '^[0-9]+(\.[0-9]+)?$' THEN
            v_claim_amr_epoch := GREATEST(
                COALESCE(v_claim_amr_epoch, v_ts_text::double precision),
                v_ts_text::double precision
            );
        END IF;
    END LOOP;

    IF v_claim_amr_epoch IS NULL THEN
        RETURN '-infinity'::timestamptz;
    END IF;

    -- Server-verified GoTrue session + OTP AMR row for this exact session & user
    SELECT s.id,
           s.created_at,
           a.created_at AS amr_created_at
    INTO v_sess
    FROM auth.sessions AS s
    JOIN auth.mfa_amr_claims AS a
      ON a.session_id = s.id
     AND pg_catalog.lower(a.authentication_method) IN ('otp', 'sms', 'phone')
    WHERE s.id = v_session_id
      AND s.user_id = p_auth_uid
      AND (s.not_after IS NULL OR s.not_after > v_now)
    ORDER BY a.created_at DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN '-infinity'::timestamptz;
    END IF;

    -- Prevent spoofed/inflated JWT AMR timestamps vs server-recorded AMR row
    IF pg_catalog.abs(pg_catalog.date_part('epoch', v_sess.amr_created_at) - v_claim_amr_epoch) > 5 THEN
        RETURN '-infinity'::timestamptz;
    END IF;

    IF v_sess.amr_created_at > (v_now + interval '5 seconds') THEN
        RETURN '-infinity'::timestamptz;
    END IF;

    -- Must correspond to an explicit active reauthentication challenge that
    -- minted a NEW OTP session distinct from the session active when started.
    SELECT c.id, c.initial_session_id, c.issued_at, c.expires_at
    INTO v_challenge
    FROM public.account_deletion_reauth_challenges AS c
    WHERE c.platform_user_id = v_pu_id
      AND c.consumed_at IS NULL
      AND c.expires_at >= v_now
    ORDER BY c.issued_at DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN '-infinity'::timestamptz;
    END IF;

    IF v_sess.id IS NOT DISTINCT FROM v_challenge.initial_session_id THEN
        RETURN '-infinity'::timestamptz;
    END IF;

    IF v_sess.created_at < v_challenge.issued_at
       OR v_sess.amr_created_at < v_challenge.issued_at THEN
        RETURN '-infinity'::timestamptz;
    END IF;

    RETURN v_sess.amr_created_at;
END;
$$;

CREATE OR REPLACE FUNCTION private._check_recent_reauthentication(
    p_auth_uid UUID,
    p_max_age_seconds INT DEFAULT 900
)
RETURNS TIMESTAMPTZ
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_now TIMESTAMPTZ := pg_catalog.clock_timestamp();
    v_best_ts TIMESTAMPTZ := private._latest_reauth_timestamp(p_auth_uid);
BEGIN
    IF v_best_ts = '-infinity'::timestamptz
       OR v_best_ts < (v_now - pg_catalog.make_interval(secs => p_max_age_seconds)) THEN
        RAISE EXCEPTION 'REAUTHENTICATION_REQUIRED: Fresh phone OTP reauthentication within the last 15 minutes is required before deleting your account'
            USING ERRCODE = '42501';
    END IF;

    RETURN v_best_ts;
END;
$$;

REVOKE ALL ON FUNCTION private._current_jwt_claims_json()
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private._current_jwt_claims_json()
    TO postgres, service_role;

CREATE OR REPLACE FUNCTION public.start_account_deletion_reauth()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := pg_catalog.clock_timestamp();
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

    SELECT pu.id, pu.account_status
    INTO v_pu
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Platform user identity not found'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_pu.account_status = 'deleted' THEN
        RAISE EXCEPTION 'ACCOUNT_DELETED: This account has already been deleted and anonymized'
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

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('account_deletion:' || v_auth_uid::text, 0)
    );

    -- Supersede any previous unconsumed reauth challenges for this user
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

REVOKE ALL ON FUNCTION public.start_account_deletion_reauth()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.start_account_deletion_reauth()
    TO authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 3. DEF-07: Complete Allocation Blocker Coverage (including 'disputed')
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private._deletion_blocker_summary(
    p_platform_user_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_unresolved_exchanges INT := 0;
    v_open_disputes INT := 0;
    v_open_investigations INT := 0;
    v_open_appeals INT := 0;
BEGIN
    SELECT count(*)
    INTO v_unresolved_exchanges
    FROM public.match_allocations AS ma
    WHERE p_platform_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
      AND ma.status IN (
          'reserved',
          'meeting_proposed',
          'meeting_confirmed',
          'in_progress',
          'disputed'
      );

    SELECT count(*)
    INTO v_open_disputes
    FROM public.disputes AS d
    JOIN public.match_allocations AS ma ON ma.id = d.allocation_id
    WHERE (
        p_platform_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
        OR d.opened_by_user_id = p_platform_user_id
        OR d.assigned_moderator_id = p_platform_user_id
    )
      AND d.status IN ('open', 'under_review', 'appealed');

    SELECT count(*)
    INTO v_open_investigations
    FROM public.user_reports AS ur
    WHERE (ur.reported_user_id = p_platform_user_id OR ur.reporter_user_id = p_platform_user_id)
      AND ur.status IN ('submitted', 'under_review', 'appealed');

    SELECT count(*)
    INTO v_open_appeals
    FROM public.appeals AS ap
    WHERE ap.user_id = p_platform_user_id
      AND ap.status IN ('submitted', 'under_review');

    RETURN pg_catalog.jsonb_build_object(
        'unresolved_exchange_count', v_unresolved_exchanges,
        'open_dispute_count', v_open_disputes,
        'open_investigation_count', v_open_investigations,
        'open_appeal_count', v_open_appeals,
        'has_blockers', (
            v_unresolved_exchanges > 0
            OR v_open_disputes > 0
            OR v_open_investigations > 0
            OR v_open_appeals > 0
        )
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 4. DEF-01 + DEF-04: Preserve Reversible Profile State During pending_retention
--    & Consume Reauth Challenges Upon Irreversible Anonymization / Cancellation
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_my_account_deletion_status()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := pg_catalog.clock_timestamp();
    v_pu RECORD;
    v_req RECORD;
    v_blockers JSONB;
    v_latest_reauth TIMESTAMPTZ;
    v_reauth_fresh BOOLEAN := false;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.public_id, pu.account_status, pu.deleted_at
    INTO v_pu
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Platform user identity not found'
            USING ERRCODE = 'P0002';
    END IF;

    v_latest_reauth := private._latest_reauth_timestamp(v_auth_uid);
    v_reauth_fresh := (
        v_latest_reauth <> '-infinity'::timestamptz
        AND v_latest_reauth >= (v_now - interval '15 minutes')
    );

    v_blockers := private._deletion_blocker_summary(v_pu.id);

    SELECT adr.id, adr.status, adr.requested_at, adr.anonymized_at,
           adr.auth_deleted_at, adr.completed_at, adr.cancelled_at,
           adr.blocker_summary_jsonb
    INTO v_req
    FROM public.account_deletion_requests AS adr
    WHERE adr.platform_user_id = v_pu.id
    ORDER BY adr.created_at DESC
    LIMIT 1;

    RETURN pg_catalog.jsonb_build_object(
        'account_status', v_pu.account_status,
        'deleted_at', v_pu.deleted_at,
        'reauth_fresh', v_reauth_fresh,
        'reauth_window_seconds', 900,
        'blocker_summary', v_blockers,
        'has_active_request', (
            v_req.id IS NOT NULL
            AND v_req.status IN ('requested', 'pending_retention', 'anonymized_pending_auth')
        ),
        'latest_request', CASE
            WHEN v_req.id IS NULL THEN NULL
            ELSE pg_catalog.jsonb_build_object(
                'request_id', v_req.id,
                'status', v_req.status,
                'requested_at', v_req.requested_at,
                'anonymized_at', v_req.anonymized_at,
                'auth_deleted_at', v_req.auth_deleted_at,
                'completed_at', v_req.completed_at,
                'cancelled_at', v_req.cancelled_at,
                'blocker_summary', v_req.blocker_summary_jsonb
            )
        END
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

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('account_deletion:' || v_auth_uid::text, 0)
    );

    SELECT pu.id, pu.public_id, pu.account_status, pu.deleted_at
    INTO v_pu
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Platform user identity not found'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_pu.account_status = 'banned' THEN
        RAISE EXCEPTION 'ACCOUNT_BANNED_CONTACT_SUPPORT: Banned accounts require administrative compliance review before erasure'
            USING ERRCODE = '42501';
    END IF;

    -- Existing active/in-progress deletion request check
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

    IF v_pu.account_status = 'deleted' THEN
        RAISE EXCEPTION 'ACCOUNT_DELETED: This account has already been deleted and anonymized'
            USING ERRCODE = '42501';
    END IF;

    -- Enforce server-verified challenge-bound fresh OTP reauthentication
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

        -- DEF-04: Freeze account status without prematurely destroying reversible
        -- user_profiles attributes while the request remains cancellable.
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
    v_pu RECORD;
    v_req RECORD;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('account_deletion:' || v_auth_uid::text, 0)
    );

    SELECT pu.id, pu.account_status
    INTO v_pu
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Platform user identity not found'
            USING ERRCODE = 'P0002';
    END IF;

    SELECT adr.*
    INTO v_req
    FROM public.account_deletion_requests AS adr
    WHERE adr.platform_user_id = v_pu.id
      AND adr.status IN ('pending_retention', 'anonymized_pending_auth', 'completed')
    ORDER BY adr.created_at DESC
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

    -- DEF-04: Restore exact pre-request status while user_profiles remains intact;
    -- invalidate open reauth challenges.
    UPDATE public.platform_users
    SET account_status = v_req.previous_account_status
    WHERE id = v_pu.id;

    UPDATE public.account_deletion_requests
    SET status = 'cancelled',
        cancelled_at = v_now
    WHERE id = v_req.id;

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

-- ----------------------------------------------------------------------------
-- 5. DEF-03: Service-role Recovery Listing RPC (JWT-independent worker queue)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.list_account_deletions_pending_auth(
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
    v_authorized BOOLEAN := false;
    v_clamped_limit INT := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
    v_items JSONB := '[]'::jsonb;
BEGIN
    v_authorized := (
        (v_jwt_role = 'service_role' OR v_session_role = 'service_role')
        OR (
            auth.uid() IS NULL
            AND session_user IN ('postgres', 'supabase_admin')
            AND v_session_role IN ('none', 'postgres', 'supabase_admin')
            AND (v_jwt_role IS NULL OR v_jwt_role = 'service_role')
        )
    );

    IF NOT v_authorized THEN
        RAISE EXCEPTION 'FORBIDDEN_SERVICE_ROLE_ONLY: Service role authority required'
            USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'request_id', q.id,
                'auth_user_id_snapshot', q.auth_user_id_snapshot,
                'anonymized_at', q.anonymized_at,
                'auth_cleanup_attempts', q.auth_cleanup_attempts,
                'last_auth_cleanup_error', q.last_auth_cleanup_error
            )
            ORDER BY q.updated_at ASC, q.id ASC
        ),
        '[]'::jsonb
    )
    INTO v_items
    FROM (
        SELECT adr.id,
               adr.auth_user_id_snapshot,
               adr.anonymized_at,
               adr.auth_cleanup_attempts,
               adr.last_auth_cleanup_error,
               adr.updated_at
        FROM public.account_deletion_requests AS adr
        WHERE adr.status = 'anonymized_pending_auth'
        ORDER BY adr.updated_at ASC, adr.id ASC
        LIMIT v_clamped_limit
    ) AS q;

    RETURN v_items;
END;
$$;

REVOKE ALL ON FUNCTION public.list_account_deletions_pending_auth(INT)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.list_account_deletions_pending_auth(INT)
    TO service_role;

-- ----------------------------------------------------------------------------
-- 6. Catalog & Privilege Postcondition Verification
-- ----------------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'account_deletion_reauth_challenges'
          AND c.relrowsecurity = true
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: RLS must be enabled on account_deletion_reauth_challenges';
    END IF;

    IF pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_reauth_challenges', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_reauth_challenges', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_reauth_challenges', 'UPDATE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_reauth_challenges', 'DELETE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: authenticated must have zero direct privileges on account_deletion_reauth_challenges';
    END IF;

    IF pg_catalog.has_function_privilege(
        'authenticated',
        'public.list_account_deletions_pending_auth(integer)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: authenticated must not execute list_account_deletions_pending_auth';
    END IF;

    IF NOT pg_catalog.has_function_privilege(
        'authenticated',
        'public.start_account_deletion_reauth()',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: authenticated must be able to execute start_account_deletion_reauth';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_proc AS p
        JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
        WHERE (
            (n.nspname = 'public' AND p.proname IN (
                'start_account_deletion_reauth',
                'get_my_account_deletion_status',
                'request_account_deletion',
                'cancel_my_account_deletion_request',
                'list_account_deletions_pending_auth'
            ))
            OR (n.nspname = 'private' AND p.proname IN (
                '_current_jwt_claims_json',
                '_latest_reauth_timestamp',
                '_check_recent_reauthentication',
                '_deletion_blocker_summary'
            ))
        )
          AND (
              NOT p.prosecdef
              OR p.proconfig IS NULL
              OR NOT ('search_path=pg_catalog, public, extensions' = ANY (p.proconfig))
          )
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Phase 4.2 remediation function missing SECURITY DEFINER or pinned search_path';
    END IF;
END;
$$;
