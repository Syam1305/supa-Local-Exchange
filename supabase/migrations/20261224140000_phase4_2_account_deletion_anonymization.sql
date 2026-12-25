-- ============================================================================
-- LocalExchange Migration: Phase 4.2 Self-Service Account Deletion & Anonymization
-- Date: 2026-12-24
-- Scope: CLS-02 Part 1 (S4-REQ-03)
-- Purpose:
--   1. Allow platform_users.auth_user_id to unlink cleanly (DROP NOT NULL +
--      ON DELETE SET NULL) after DB anonymization completes so GoTrue hard
--      deletion of auth.users succeeds without breaking non-custodial ledger FKs.
--   2. Add RLS-protected public.account_deletion_requests tracking full state
--      machine ('requested', 'pending_retention', 'anonymized_pending_auth',
--      'completed', 'cancelled', 'rejected') with per-user single-active-request
--      uniqueness and retry metadata.
--   3. Implement server-side-enforced RPCs with recent-auth verification,
--      idempotency/concurrency locking, blocker detection (unresolved
--      exchanges, open disputes, open safety investigations/appeals), immediate
--      scrubbing of transient surfaces, irreversible anonymization, and
--      service_role-only Auth cleanup/recovery synchronization.
--   4. Distinguish ACCOUNT_DELETED and ACCOUNT_PENDING_DELETION in provision_user()
--      so stale sessions cannot reactivate deleted or closing profiles.
-- ============================================================================

CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA private TO postgres, service_role;

-- ----------------------------------------------------------------------------
-- 1. Unlinkable auth_user_id constraint on platform_users
-- ----------------------------------------------------------------------------
ALTER TABLE public.platform_users
    ALTER COLUMN auth_user_id DROP NOT NULL;

ALTER TABLE public.platform_users
    DROP CONSTRAINT IF EXISTS platform_users_auth_user_id_fkey;

ALTER TABLE public.platform_users
    ADD CONSTRAINT platform_users_auth_user_id_fkey
    FOREIGN KEY (auth_user_id)
    REFERENCES auth.users(id)
    ON DELETE SET NULL;

-- ----------------------------------------------------------------------------
-- 2. Account deletion request lifecycle table
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.account_deletion_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    auth_user_id_snapshot UUID NULL,
    previous_account_status TEXT NOT NULL CHECK (
        previous_account_status IN ('active', 'suspended', 'banned')
    ),
    status TEXT NOT NULL CHECK (
        status IN (
            'requested',
            'pending_retention',
            'anonymized_pending_auth',
            'completed',
            'cancelled',
            'rejected'
        )
    ),
    idempotency_key UUID NULL,
    reason TEXT NULL CHECK (
        reason IS NULL OR pg_catalog.char_length(pg_catalog.btrim(reason)) <= 300
    ),
    blocker_summary_jsonb JSONB NOT NULL DEFAULT '{}'::jsonb,
    retention_applied BOOLEAN NOT NULL DEFAULT false,
    reauthenticated_at TIMESTAMPTZ NOT NULL,
    requested_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    anonymized_at TIMESTAMPTZ NULL,
    auth_deleted_at TIMESTAMPTZ NULL,
    completed_at TIMESTAMPTZ NULL,
    cancelled_at TIMESTAMPTZ NULL,
    auth_cleanup_attempts INT NOT NULL DEFAULT 0 CHECK (auth_cleanup_attempts >= 0),
    last_auth_cleanup_error TEXT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_account_deletion_requests_user_created
    ON public.account_deletion_requests (platform_user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_account_deletion_requests_status
    ON public.account_deletion_requests (status, updated_at ASC);

CREATE UNIQUE INDEX IF NOT EXISTS uq_account_deletion_active_per_user
    ON public.account_deletion_requests (platform_user_id)
    WHERE status IN ('requested', 'pending_retention', 'anonymized_pending_auth');

DROP TRIGGER IF EXISTS trg_account_deletion_requests_updated_at
    ON public.account_deletion_requests;

CREATE TRIGGER trg_account_deletion_requests_updated_at
    BEFORE UPDATE ON public.account_deletion_requests
    FOR EACH ROW
    EXECUTE FUNCTION public.set_updated_at();

ALTER TABLE public.account_deletion_requests ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS account_deletion_requests_select_own
    ON public.account_deletion_requests;

CREATE POLICY account_deletion_requests_select_own
    ON public.account_deletion_requests
    FOR SELECT
    TO authenticated
    USING (platform_user_id = public.current_platform_user_id());

REVOKE ALL ON TABLE public.account_deletion_requests
    FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.account_deletion_requests
    TO service_role;

-- ----------------------------------------------------------------------------
-- 3. Private internal helpers (not callable by clients)
-- ----------------------------------------------------------------------------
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
    v_last_sign_in TIMESTAMPTZ;
    v_deleted_at TIMESTAMPTZ;
    v_claims_raw TEXT;
    v_claims_json JSONB;
    v_amr_ts TIMESTAMPTZ;
    v_elem JSONB;
    v_ts_text TEXT;
BEGIN
    SELECT au.last_sign_in_at, au.deleted_at
    INTO v_last_sign_in, v_deleted_at
    FROM auth.users AS au
    WHERE au.id = p_auth_uid;

    IF NOT FOUND OR v_deleted_at IS NOT NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authenticated identity not available'
            USING ERRCODE = '42501';
    END IF;

    v_claims_raw := COALESCE(
        NULLIF(pg_catalog.current_setting('request.jwt.claims', true), ''),
        NULLIF(pg_catalog.current_setting('request.jwt.claim', true), '')
    );

    IF v_claims_raw IS NOT NULL THEN
        BEGIN
            v_claims_json := v_claims_raw::jsonb;
            IF pg_catalog.jsonb_typeof(v_claims_json -> 'amr') = 'array' THEN
                FOR v_elem IN
                    SELECT value
                    FROM pg_catalog.jsonb_array_elements(v_claims_json -> 'amr')
                LOOP
                    v_ts_text := v_elem ->> 'timestamp';
                    IF v_ts_text ~ '^[0-9]+$' THEN
                        v_amr_ts := GREATEST(
                            COALESCE(v_amr_ts, '-infinity'::timestamptz),
                            pg_catalog.to_timestamp(v_ts_text::double precision)
                        );
                    END IF;
                END LOOP;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_amr_ts := NULL;
        END;
    END IF;

    RETURN GREATEST(
        COALESCE(v_last_sign_in, '-infinity'::timestamptz),
        COALESCE(v_amr_ts, '-infinity'::timestamptz)
    );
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
    v_best_ts TIMESTAMPTZ := private._latest_reauth_timestamp(p_auth_uid);
BEGIN
    IF v_best_ts = '-infinity'::timestamptz
       OR v_best_ts < (pg_catalog.now() - pg_catalog.make_interval(secs => p_max_age_seconds)) THEN
        RAISE EXCEPTION 'REAUTHENTICATION_REQUIRED: Recent phone OTP verification within the last 15 minutes is required before deleting your account'
            USING ERRCODE = '42501';
    END IF;

    RETURN v_best_ts;
END;
$$;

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
      AND ma.status IN ('reserved', 'meeting_proposed', 'meeting_confirmed', 'in_progress');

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

CREATE OR REPLACE FUNCTION private._scrub_transient_user_surfaces(
    p_platform_user_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_intent RECORD;
BEGIN
    -- Revoke any temporary live location shares immediately
    UPDATE public.temporary_location_shares
    SET status = 'revoked',
        revoked_at = COALESCE(revoked_at, pg_catalog.now()),
        current_point = NULL,
        accuracy_meters = NULL
    WHERE (sharer_user_id = p_platform_user_id OR recipient_user_id = p_platform_user_id)
      AND (status = 'active' OR current_point IS NOT NULL);

    -- Purge push device tokens & notification inbox items
    DELETE FROM public.device_tokens
    WHERE user_id = p_platform_user_id;

    DELETE FROM public.notification_events
    WHERE recipient_user_id = p_platform_user_id;

    -- Withdraw outgoing pending match requests, decline incoming pending match requests
    UPDATE public.match_requests
    SET status = CASE
            WHEN requester_user_id = p_platform_user_id THEN 'withdrawn'
            ELSE 'declined'
        END,
        responded_at = pg_catalog.now()
    WHERE status = 'pending'
      AND (requester_user_id = p_platform_user_id OR target_user_id = p_platform_user_id);

    -- Cancel open unreserved liquidity intents owned by caller
    FOR v_intent IN
        SELECT id, status, requested_amount_paise, reserved_amount_paise, completed_amount_paise
        FROM public.liquidity_intents
        WHERE owner_user_id = p_platform_user_id
          AND status IN ('draft', 'active', 'paused')
          AND reserved_amount_paise = 0
        FOR UPDATE
    LOOP
        UPDATE public.liquidity_intents
        SET status = 'cancelled'
        WHERE id = v_intent.id;

        INSERT INTO public.intent_status_history (
            intent_id,
            previous_status,
            new_status,
            changed_by_user_id,
            reason,
            snapshot_requested_paise,
            snapshot_reserved_paise,
            snapshot_completed_paise
        )
        VALUES (
            v_intent.id,
            v_intent.status,
            'cancelled',
            p_platform_user_id,
            'Account deletion requested',
            v_intent.requested_amount_paise,
            v_intent.reserved_amount_paise,
            v_intent.completed_amount_paise
        );
    END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION private._anonymize_platform_account(
    p_platform_user_id UUID,
    p_request_id UUID
)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_alphabet CONSTANT TEXT := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    v_bytes BYTEA;
    v_new_public_id VARCHAR(12);
    v_attempt INT;
    v_idx INT;
    v_updated_public_id VARCHAR(12);
BEGIN
    PERFORM private._scrub_transient_user_surfaces(p_platform_user_id);

    -- Delete unmatched intents that have no match requests or allocations; sanitize retained ones
    DELETE FROM public.liquidity_intents AS li
    WHERE li.owner_user_id = p_platform_user_id
      AND NOT EXISTS (
          SELECT 1
          FROM public.match_requests AS mr
          WHERE mr.requester_intent_id = li.id OR mr.target_intent_id = li.id
      )
      AND NOT EXISTS (
          SELECT 1
          FROM public.match_allocations AS ma
          WHERE ma.cash_provider_intent_id = li.id OR ma.upi_provider_intent_id = li.id
      );

    UPDATE public.liquidity_intents
    SET notes = NULL,
        area_label = 'Withdrawn Area',
        status = CASE
            WHEN status IN ('draft', 'active', 'paused') THEN 'cancelled'
            ELSE status
        END
    WHERE owner_user_id = p_platform_user_id;

    -- Remove personal block reasons, verification records, and idempotency keys
    DELETE FROM public.user_blocks
    WHERE blocker_user_id = p_platform_user_id
       OR blocked_user_id = p_platform_user_id;

    DELETE FROM public.verification_records
    WHERE user_id = p_platform_user_id;

    DELETE FROM public.idempotency_keys
    WHERE user_id = p_platform_user_id;

    -- Strip free-text notes on reputation events while preserving ledger counts anonymously
    UPDATE public.reputation_events
    SET notes = NULL
    WHERE user_id = p_platform_user_id
      AND notes IS NOT NULL;

    -- Scrub user profile personal fields and consents
    UPDATE public.user_profiles
    SET display_name = 'Deleted User',
        preferred_city = '',
        preferred_language = 'en',
        bio = NULL,
        profile_completed = false,
        basic_verification_status = 'unverified',
        terms_accepted_at = NULL,
        privacy_accepted_at = NULL
    WHERE user_id = p_platform_user_id;

    -- Rotate opaque public_id so prior public IDs cannot be linked back via ordinary interfaces
    FOR v_attempt IN 1..24 LOOP
        v_bytes := extensions.gen_random_bytes(6);
        v_new_public_id := 'LEX-';
        FOR v_idx IN 0..5 LOOP
            v_new_public_id := v_new_public_id || pg_catalog.substr(
                v_alphabet,
                (pg_catalog.get_byte(v_bytes, v_idx) % 32) + 1,
                1
            );
        END LOOP;

        UPDATE public.platform_users
        SET public_id = v_new_public_id,
            role = 'user',
            account_status = 'deleted',
            deleted_at = COALESCE(deleted_at, pg_catalog.now()),
            suspension_reason = NULL,
            suspended_until = NULL
        WHERE id = p_platform_user_id
          AND NOT EXISTS (
              SELECT 1
              FROM public.platform_users AS dup
              WHERE dup.public_id = v_new_public_id
                AND dup.id <> p_platform_user_id
          )
        RETURNING public_id INTO v_updated_public_id;

        IF v_updated_public_id IS NOT NULL THEN
            EXIT;
        END IF;
    END LOOP;

    IF v_updated_public_id IS NULL THEN
        RAISE EXCEPTION 'ANONYMIZATION_FAILED: Could not allocate replacement opaque identifier'
            USING ERRCODE = 'P0001';
    END IF;

    UPDATE public.account_deletion_requests
    SET status = 'anonymized_pending_auth',
        anonymized_at = COALESCE(anonymized_at, pg_catalog.now()),
        retention_applied = false,
        blocker_summary_jsonb = '{}'::jsonb
    WHERE id = p_request_id;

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
        'system',
        'account.anonymized',
        'platform_users',
        p_platform_user_id,
        pg_catalog.jsonb_build_object(
            'request_id', p_request_id,
            'anonymized_at', pg_catalog.now()
        )
    );

    RETURN v_updated_public_id;
END;
$$;

REVOKE ALL ON FUNCTION private._latest_reauth_timestamp(UUID)
    FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private._check_recent_reauthentication(UUID, INT)
    FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private._deletion_blocker_summary(UUID)
    FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private._scrub_transient_user_surfaces(UUID)
    FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private._anonymize_platform_account(UUID, UUID)
    FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION private._latest_reauth_timestamp(UUID)
    TO postgres, service_role;
GRANT EXECUTE ON FUNCTION private._check_recent_reauthentication(UUID, INT)
    TO postgres, service_role;
GRANT EXECUTE ON FUNCTION private._deletion_blocker_summary(UUID)
    TO postgres, service_role;
GRANT EXECUTE ON FUNCTION private._scrub_transient_user_surfaces(UUID)
    TO postgres, service_role;
GRANT EXECUTE ON FUNCTION private._anonymize_platform_account(UUID, UUID)
    TO postgres, service_role;

-- ----------------------------------------------------------------------------
-- 4. Client & Server Deletion Lifecycle RPCs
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
        AND v_latest_reauth >= (pg_catalog.now() - interval '15 minutes')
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

    -- Serialize concurrent deletion mutations per auth identity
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

    -- Check existing active/in-progress deletion request first for strict idempotency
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
            -- Re-evaluate blockers cleanly on retry
            v_blockers := private._deletion_blocker_summary(v_pu.id);
            v_has_blockers := COALESCE((v_blockers ->> 'has_blockers')::boolean, false);
            IF NOT v_has_blockers THEN
                v_reauth_ts := private._check_recent_reauthentication(v_auth_uid, 900);
                PERFORM private._anonymize_platform_account(v_pu.id, v_req.id);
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

    -- Enforce fresh authentication before any mutation
    v_reauth_ts := private._check_recent_reauthentication(v_auth_uid, 900);

    -- Check blockers BEFORE finalizing; scrub transient surfaces either way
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

        UPDATE public.user_profiles
        SET display_name = 'Account Closing',
            preferred_city = '',
            bio = NULL,
            profile_completed = false
        WHERE user_id = v_pu.id;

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

    -- Restore exact pre-request status (e.g., preserves 'suspended' if suspended before request)
    UPDATE public.platform_users
    SET account_status = v_req.previous_account_status
    WHERE id = v_pu.id;

    UPDATE public.account_deletion_requests
    SET status = 'cancelled',
        cancelled_at = pg_catalog.now()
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
        v_pu.id,
        'user',
        'account.deletion_cancelled',
        'account_deletion_requests',
        v_req.id,
        pg_catalog.jsonb_build_object(
            'request_id', v_req.id,
            'restored_account_status', v_req.previous_account_status
        )
    );

    RETURN pg_catalog.jsonb_build_object(
        'request_id', v_req.id,
        'status', 'cancelled',
        'account_status', v_req.previous_account_status
    );
END;
$$;

-- Server-only RPC called by request-account-deletion Edge Function / retry worker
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
    v_authorized BOOLEAN := false;
    v_req RECORD;
    v_sanitized_err TEXT := NULLIF(pg_catalog.left(pg_catalog.btrim(COALESCE(p_error_code, '')), 80), '');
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
        -- Guarantee auth_user_id is unlinked cleanly regardless of deletion pathway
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

    -- Transient Auth deletion failure: keep anonymized_pending_auth for safe retry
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
    v_authorized BOOLEAN := false;
    v_req RECORD;
    v_blockers JSONB;
    v_has_blockers BOOLEAN := false;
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

    RETURN pg_catalog.jsonb_build_object(
        'request_id', v_req.id,
        'status', 'anonymized_pending_auth',
        'auth_user_id_snapshot', v_req.auth_user_id_snapshot,
        'ready_for_auth_deletion', true
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 5. Update provision_user() so deleted and pending_deletion fail distinctly
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.provision_user()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_auth_phone TEXT;
    v_phone_confirmed_at TIMESTAMPTZ;
    v_phone_verified BOOLEAN := false;
    v_platform_user_id UUID;
    v_public_id VARCHAR(12);
    v_account_status TEXT;
    v_created_new BOOLEAN := false;
    v_alphabet CONSTANT TEXT := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    v_bytes BYTEA;
    v_candidate TEXT;
    v_attempt INT;
    v_idx INT;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(v_auth_uid::text, 0)
    );

    SELECT au.phone, au.phone_confirmed_at
    INTO v_auth_phone, v_phone_confirmed_at
    FROM auth.users AS au
    WHERE au.id = v_auth_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authenticated user record not found'
            USING ERRCODE = '42501';
    END IF;

    v_phone_verified := (
        v_phone_confirmed_at IS NOT NULL
        AND NULLIF(pg_catalog.btrim(COALESCE(v_auth_phone, '')), '') IS NOT NULL
    );

    SELECT pu.id, pu.public_id, pu.account_status
    INTO v_platform_user_id, v_public_id, v_account_status
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_platform_user_id IS NULL THEN
        FOR v_attempt IN 1..16 LOOP
            v_bytes := extensions.gen_random_bytes(6);
            v_candidate := 'LEX-';
            FOR v_idx IN 0..5 LOOP
                v_candidate := v_candidate || pg_catalog.substr(
                    v_alphabet,
                    (pg_catalog.get_byte(v_bytes, v_idx) % 32) + 1,
                    1
                );
            END LOOP;

            INSERT INTO public.platform_users (auth_user_id, public_id)
            VALUES (v_auth_uid, v_candidate)
            ON CONFLICT (public_id) DO NOTHING
            RETURNING id, public_id, account_status
            INTO v_platform_user_id, v_public_id, v_account_status;

            IF v_platform_user_id IS NOT NULL THEN
                v_created_new := true;
                EXIT;
            END IF;
        END LOOP;

        IF v_platform_user_id IS NULL THEN
            RAISE EXCEPTION 'PROVISIONING_FAILED: Could not allocate unique public_id'
                USING ERRCODE = 'P0001';
        END IF;
    END IF;

    IF v_account_status = 'deleted' THEN
        RAISE EXCEPTION 'ACCOUNT_DELETED: This account has been deleted and anonymized'
            USING ERRCODE = '42501';
    END IF;

    IF v_account_status = 'pending_deletion' THEN
        RAISE EXCEPTION 'ACCOUNT_PENDING_DELETION: Account deletion is pending retention review'
            USING ERRCODE = '42501';
    END IF;

    IF v_account_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account status is %', v_account_status
            USING ERRCODE = '42501';
    END IF;

    INSERT INTO public.user_profiles (user_id, basic_verification_status)
    VALUES (
        v_platform_user_id,
        CASE WHEN v_phone_verified THEN 'phone_verified' ELSE 'unverified' END
    )
    ON CONFLICT (user_id) DO NOTHING;

    IF v_phone_verified THEN
        INSERT INTO public.verification_records (
            user_id,
            verification_type,
            status,
            provider,
            verified_at,
            metadata_jsonb
        )
        VALUES (
            v_platform_user_id,
            'phone_otp',
            'verified',
            'supabase_auth',
            COALESCE(v_phone_confirmed_at, pg_catalog.now()),
            pg_catalog.jsonb_build_object('source', 'auth.users')
        )
        ON CONFLICT (user_id, verification_type) WHERE status = 'verified' DO NOTHING;
    END IF;

    IF v_created_new THEN
        INSERT INTO public.audit_logs (
            actor_user_id,
            actor_role,
            action,
            target_table,
            target_id,
            metadata_jsonb
        )
        VALUES (
            v_platform_user_id,
            'user',
            'user.provisioned',
            'platform_users',
            v_platform_user_id,
            pg_catalog.jsonb_build_object(
                'phone_verified', v_phone_verified
            )
        );
    END IF;

    RETURN public._build_my_identity_payload(v_platform_user_id);
END;
$$;

-- ----------------------------------------------------------------------------
-- 6. Least-privilege function grants & catalog assertions
-- ----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.get_my_account_deletion_status()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_account_deletion_status()
    TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.request_account_deletion(TEXT, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_account_deletion(TEXT, TEXT, UUID)
    TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.cancel_my_account_deletion_request()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_my_account_deletion_request()
    TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.complete_account_deletion_auth_cleanup(UUID, BOOLEAN, TEXT)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_account_deletion_auth_cleanup(UUID, BOOLEAN, TEXT)
    TO service_role;

REVOKE ALL ON FUNCTION public.process_pending_account_deletion(UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_pending_account_deletion(UUID)
    TO service_role;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'account_deletion_requests'
          AND c.relrowsecurity = true
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: RLS must be enabled on public.account_deletion_requests';
    END IF;

    IF pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_requests', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_requests', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_requests', 'UPDATE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_requests', 'DELETE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: authenticated must not have direct table privileges on public.account_deletion_requests';
    END IF;

    IF pg_catalog.has_function_privilege(
        'authenticated',
        'public.complete_account_deletion_auth_cleanup(uuid,boolean,text)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: authenticated must not have EXECUTE on complete_account_deletion_auth_cleanup';
    END IF;

    IF pg_catalog.has_function_privilege(
        'authenticated',
        'public.process_pending_account_deletion(uuid)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: authenticated must not have EXECUTE on process_pending_account_deletion';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_proc AS p
        JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
        WHERE (
            (n.nspname = 'public' AND p.proname IN (
                'get_my_account_deletion_status',
                'request_account_deletion',
                'cancel_my_account_deletion_request',
                'complete_account_deletion_auth_cleanup',
                'process_pending_account_deletion',
                'provision_user'
            ))
            OR (n.nspname = 'private' AND p.proname IN (
                '_latest_reauth_timestamp',
                '_check_recent_reauthentication',
                '_deletion_blocker_summary',
                '_scrub_transient_user_surfaces',
                '_anonymize_platform_account'
            ))
        )
          AND (
              NOT p.prosecdef
              OR p.proconfig IS NULL
              OR NOT ('search_path=pg_catalog, public, extensions' = ANY (p.proconfig))
          )
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Phase 4.2 function missing SECURITY DEFINER or pinned search_path';
    END IF;
END;
$$;
