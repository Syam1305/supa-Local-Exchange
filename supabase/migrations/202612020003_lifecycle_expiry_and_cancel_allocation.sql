-- Stage 4 Phase 5 Migration: Lifecycle Expiry, Reservation Release, and
-- Allocation Cancellation
-- Ensures idempotent, concurrency-safe expiry of pending match requests (15m)
-- and reserved allocations (2h), deterministic release of reserved amounts back
-- to intents without reactivating paused/cancelled/expired intents, user-driven
-- pre-coordination allocation cancellation (`cancel_allocation`), pg_cron scheduling,
-- and lazy persistence on user intent/match reads.

-- ============================================================================
-- 1. Revoke inherited default write/TRUNCATE grants on remaining Stage 4 tables
-- ============================================================================
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.reputation_events,
       public.conversations
    FROM authenticated, anon, PUBLIC;

-- ============================================================================
-- 2. Enable pg_cron (preloaded in Postgres) if available
-- ============================================================================
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_extension
        WHERE extname = 'pg_cron'
    )
    AND EXISTS (
        SELECT 1
        FROM pg_catalog.pg_available_extensions
        WHERE name = 'pg_cron'
    ) THEN
        CREATE EXTENSION IF NOT EXISTS pg_cron;
    END IF;
EXCEPTION
    WHEN insufficient_privilege OR undefined_file THEN
        NULL;
END;
$$;

-- ============================================================================
-- 3. Deterministic Intent Status Helper After Capacity Release
--    Rule: Never reactivate paused, cancelled, completed, or expired intents.
-- ============================================================================
CREATE OR REPLACE FUNCTION public._compute_intent_status_after_release(
    p_current_status TEXT,
    p_requested_paise BIGINT,
    p_new_reserved_paise BIGINT,
    p_completed_paise BIGINT,
    p_available_until TIMESTAMPTZ
)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT CASE
        WHEN p_current_status IN ('paused', 'cancelled', 'completed', 'expired') THEN
            p_current_status
        WHEN p_available_until <= pg_catalog.now()
             AND (p_new_reserved_paise + p_completed_paise) = 0 THEN
            'expired'
        WHEN (p_new_reserved_paise + p_completed_paise) >= p_requested_paise THEN
            'fully_allocated'
        WHEN (p_new_reserved_paise + p_completed_paise) > 0 THEN
            'partially_allocated'
        ELSE
            'active'
    END;
$$;

REVOKE ALL ON FUNCTION public._compute_intent_status_after_release(TEXT, BIGINT, BIGINT, BIGINT, TIMESTAMPTZ)
    FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 4. Core Idempotent & Concurrency-Safe Expiry Engine (internal helper)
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
                match_request_id,
                actor_user_id,
                event_type,
                payload_jsonb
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
                actor_user_id,
                actor_role,
                action,
                target_table,
                target_id,
                metadata_jsonb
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

    -- B. Expire stale reserved/meeting_proposed allocations & release capacity atomically
    FOR v_alloc IN
        SELECT ma.*
        FROM public.match_allocations AS ma
        WHERE ma.status IN ('reserved', 'meeting_proposed')
          AND ma.reservation_expires_at <= v_now
          AND (
              p_scope_user_id IS NULL
              OR p_scope_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
          )
        ORDER BY ma.id ASC
        FOR UPDATE SKIP LOCKED
    LOOP
        -- Re-verify status under lock
        IF v_alloc.status NOT IN ('reserved', 'meeting_proposed') THEN
            CONTINUE;
        END IF;

        v_cash_intent := NULL;
        v_upi_intent := NULL;

        -- Deterministic ordered lock on both liquidity intents to prevent deadlocks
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
            cancellation_reason = COALESCE(cancellation_reason, 'Reservation expired')
        WHERE id = v_alloc.id
          AND status IN ('reserved', 'meeting_proposed');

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

    -- C. Expire overdue liquidity intents that carry zero open reservations
    FOR v_li IN
        SELECT *
        FROM public.liquidity_intents AS li
        WHERE li.status IN ('draft', 'active', 'paused')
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
          AND status IN ('draft', 'active', 'paused')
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
                pg_catalog.jsonb_build_object('previous_status', v_li.status)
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

REVOKE ALL ON FUNCTION public._run_lifecycle_expiry(UUID) FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 5. System / Service-Role Global Expiry Sweep RPC (never callable by clients)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.expire_stale_lifecycle_records()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
BEGIN
    RETURN public._run_lifecycle_expiry(NULL);
END;
$$;

REVOKE ALL ON FUNCTION public.expire_stale_lifecycle_records() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.expire_stale_lifecycle_records() TO service_role;

-- Schedule 1-minute cron job if pg_cron extension installed cleanly
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'pg_cron') THEN
        IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'lex_expire_stale_lifecycle_records') THEN
            PERFORM cron.schedule(
                'lex_expire_stale_lifecycle_records',
                '* * * * *',
                $cron$SELECT public.expire_stale_lifecycle_records();$cron$
            );
        END IF;
    END IF;
EXCEPTION WHEN insufficient_privilege OR undefined_table THEN
    NULL;
END;
$$;

-- ============================================================================
-- 6. Participant Allocation Cancellation & Atomic Release: public.cancel_allocation(...)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.cancel_allocation(
    p_allocation_id UUID,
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
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_request_hash TEXT;
    v_existing_idem RECORD;
    v_alloc public.match_allocations%ROWTYPE;
    v_row RECORD;
    v_cash_intent public.liquidity_intents%ROWTYPE;
    v_upi_intent public.liquidity_intents%ROWTYPE;
    v_cash_new_reserved BIGINT;
    v_upi_new_reserved BIGINT;
    v_cash_new_status TEXT;
    v_upi_new_status TEXT;
    v_new_alloc_status TEXT;
    v_counterparty_id UUID;
    v_reason TEXT := COALESCE(
        NULLIF(pg_catalog.btrim(pg_catalog.regexp_replace(COALESCE(p_reason, ''), '[[:cntrl:]]+', ' ', 'g')), ''),
        'Cancelled by participant'
    );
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

    -- Idempotency replay guard
    IF p_idempotency_key IS NOT NULL THEN
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(v_caller_user_id::text || ':cancel_alloc:' || p_idempotency_key::text, 0)
        );

        v_request_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_allocation_id::text, pg_catalog.left(v_reason, 200))
        );

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_caller_user_id
          AND ik.operation_name = 'cancel_allocation'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different cancellation parameters'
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

    -- Lock allocation row and verify caller is participant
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

    IF v_alloc.status NOT IN ('reserved', 'meeting_proposed', 'meeting_confirmed') THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_CANCELLABLE: Allocation is already in status %', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status IN ('reserved', 'meeting_proposed')
       AND v_alloc.reservation_expires_at <= pg_catalog.now() THEN
        RAISE EXCEPTION 'ALLOCATION_EXPIRED: Reservation has already expired; refresh to view released capacity'
            USING ERRCODE = '55000';
    END IF;

    -- Lock both underlying liquidity_intents in deterministic id ASC order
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
        'Reserved capacity released after allocation cancellation',
        v_cash_intent.requested_amount_paise, v_cash_new_reserved, v_cash_intent.completed_amount_paise
    ),
    (
        v_upi_intent.id, v_upi_intent.status, v_upi_new_status, v_caller_user_id,
        'Reserved capacity released after allocation cancellation',
        v_upi_intent.requested_amount_paise, v_upi_new_reserved, v_upi_intent.completed_amount_paise
    );

    v_new_alloc_status := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN 'cancelled_by_cash_provider'
        ELSE 'cancelled_by_upi_provider'
    END;
    v_counterparty_id := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN v_alloc.upi_provider_user_id
        ELSE v_alloc.cash_provider_user_id
    END;

    UPDATE public.match_allocations
    SET status = v_new_alloc_status,
        cancelled_at = pg_catalog.now(),
        cancellation_reason = pg_catalog.left(v_reason, 200)
    WHERE id = v_alloc.id;

    -- Keep existing conversation safe if one was created in later stages
    UPDATE public.conversations
    SET status = 'read_only'
    WHERE allocation_id = v_alloc.id
      AND status = 'active';

    INSERT INTO public.match_events (
        match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
    ) VALUES (
        v_alloc.match_request_id,
        v_alloc.id,
        v_caller_user_id,
        'allocation.cancelled',
        pg_catalog.jsonb_build_object(
            'status', v_new_alloc_status,
            'released_amount_paise', v_alloc.allocated_amount_paise,
            'reason', pg_catalog.left(v_reason, 200)
        )
    );

    INSERT INTO public.reputation_events (
        user_id, allocation_id, event_type, delta_cancelled, notes
    ) VALUES (
        v_caller_user_id,
        v_alloc.id,
        'post_reservation_cancellation',
        1,
        pg_catalog.left(v_reason, 200)
    );

    UPDATE public.user_profiles
    SET cancelled_allocations_count = cancelled_allocations_count + 1
    WHERE user_id = v_caller_user_id;

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb
    ) VALUES (
        v_counterparty_id,
        'allocation_cancelled',
        'Reservation Cancelled',
        'Your peer cancelled the reservation and capacity was released back to your intent.',
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'released_amount_paise', v_alloc.allocated_amount_paise
        )
    );

    INSERT INTO public.audit_logs (
        actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
    ) VALUES (
        v_caller_user_id,
        v_caller_role,
        'allocation.cancelled',
        'match_allocations',
        v_alloc.id,
        pg_catalog.jsonb_build_object(
            'status', v_new_alloc_status,
            'released_amount_paise', v_alloc.allocated_amount_paise
        )
    );

    v_response := public._build_my_match_request_payload(v_alloc.match_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        INSERT INTO public.idempotency_keys (
            user_id, operation_name, idempotency_key, request_hash, response_payload, status
        ) VALUES (
            v_caller_user_id, 'cancel_allocation', p_idempotency_key, v_request_hash, v_response, 'completed'
        )
        ON CONFLICT (user_id, operation_name, idempotency_key) DO UPDATE
        SET response_payload = EXCLUDED.response_payload,
            status = 'completed';
    END IF;

    RETURN v_response;
END;
$$;

REVOKE ALL ON FUNCTION public.cancel_allocation(UUID, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_allocation(UUID, TEXT, UUID) TO authenticated;

-- ============================================================================
-- 7. Upgrade Read & Update RPCs to Enforce Lazy Expiry & Overdue Intent Protection
-- ============================================================================
CREATE OR REPLACE FUNCTION public.get_my_liquidity_intents(
    p_include_history BOOLEAN DEFAULT false
)
RETURNS JSONB
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_platform_user_id UUID;
    v_account_status TEXT;
    v_result JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status
    INTO v_platform_user_id, v_account_status
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_platform_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_account_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    -- Persist any overdue request/allocation/intent expiries scoped to caller before returning
    PERFORM public._run_lifecycle_expiry(v_platform_user_id);

    SELECT COALESCE(
        pg_catalog.jsonb_agg(
            public._build_my_intent_payload(li, COALESCE(p_include_history, false))
            ORDER BY li.created_at DESC
        ),
        '[]'::jsonb
    )
    INTO v_result
    FROM public.liquidity_intents AS li
    WHERE li.owner_user_id = v_platform_user_id;

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_liquidity_intents(BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_liquidity_intents(BOOLEAN) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_my_match_requests(
    p_status_filter TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_filter TEXT := NULLIF(pg_catalog.lower(pg_catalog.btrim(COALESCE(p_status_filter, ''))), '');
    v_result JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status
    INTO v_caller_user_id, v_caller_status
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

    IF v_filter IS NOT NULL AND v_filter NOT IN (
        'pending', 'declined', 'withdrawn', 'expired', 'converted_to_allocation'
    ) THEN
        RAISE EXCEPTION 'INVALID_STATUS: Unsupported match request status filter'
            USING ERRCODE = '22023';
    END IF;

    -- Persist any overdue request/allocation/intent expiries scoped to caller before returning
    PERFORM public._run_lifecycle_expiry(v_caller_user_id);

    SELECT COALESCE(
        pg_catalog.jsonb_agg(
            public._build_my_match_request_payload(mr.id, v_caller_user_id)
            ORDER BY mr.created_at DESC
        ),
        '[]'::jsonb
    )
    INTO v_result
    FROM public.match_requests AS mr
    WHERE v_caller_user_id IN (mr.requester_user_id, mr.target_user_id)
      AND (v_filter IS NULL OR mr.status = v_filter);

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_match_requests(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_match_requests(TEXT) TO authenticated;
