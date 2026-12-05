-- Stage 4 Phase 6 — Security & Reputation Rule Fixes (Forward-Only Migration)
--
-- Fixes identified during Stage 4 Phase 6 final verification:
--   1. Revoke inherited Supabase default write, TRUNCATE, REFERENCES, and TRIGGER
--      privileges from `authenticated` (as well as `anon` and `PUBLIC`) on the
--      remaining 10 tables from Stage 2 (`202611270005`) and re-apply exact
--      least-privilege SELECT / column-level UPDATE / INSERT / DELETE grants.
--      Notably, TRUNCATE bypasses PostgreSQL RLS unless revoked.
--   2. Align `public.cancel_allocation(...)` with `docs/security/TRUST_AND_SAFETY.md`
--      and Stage 4 rules: ordinary pre-meetup-confirmation reservation cancellation
--      (`reserved` or `meeting_proposed`) releases capacity cleanly and logs neutrally
--      to `match_events` and `audit_logs` WITHOUT automatically incrementing
--      `cancelled_allocations_count` or penalizing reputation. Only post-confirmation
--      late cancellation (`status = 'meeting_confirmed'`) logs `late_cancellation`
--      in `reputation_events` and increments `cancelled_allocations_count`.

-- ============================================================================
-- 1. Strip Remaining Inherited Default Table Privileges & Re-Apply Least-Privilege Grants
-- ============================================================================
REVOKE ALL ON TABLE
    public.appeals,
    public.call_participants,
    public.call_sessions,
    public.conversation_participants,
    public.device_tokens,
    public.disputes,
    public.location_proposals,
    public.messages,
    public.temporary_location_shares,
    public.user_reports
FROM authenticated, anon, PUBLIC;

GRANT SELECT ON public.appeals TO authenticated;
GRANT SELECT ON public.call_participants TO authenticated;
GRANT SELECT ON public.call_sessions TO authenticated;
GRANT SELECT ON public.disputes TO authenticated;
GRANT SELECT ON public.location_proposals TO authenticated;
GRANT SELECT ON public.temporary_location_shares TO authenticated;
GRANT SELECT, DELETE ON public.device_tokens TO authenticated;
GRANT SELECT ON public.conversation_participants TO authenticated;
GRANT UPDATE (last_read_at, is_muted) ON public.conversation_participants TO authenticated;
GRANT SELECT, INSERT ON public.messages TO authenticated;
GRANT UPDATE (deleted_at) ON public.messages TO authenticated;
GRANT SELECT, INSERT ON public.user_reports TO authenticated;

-- ============================================================================
-- 2. Align cancel_allocation Reputation Handling With Approved Non-Punitive Rules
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
    v_is_late_cancellation BOOLEAN;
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

    v_is_late_cancellation := (v_alloc.status = 'meeting_confirmed');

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
            'reason', pg_catalog.left(v_reason, 200),
            'late_cancellation', v_is_late_cancellation
        )
    );

    -- Only cancellations after meeting confirmation (`meeting_confirmed`) record
    -- a `late_cancellation` penalty and increment `cancelled_allocations_count`.
    -- Ordinary pre-confirmation reservation cancellations remain reputation-neutral.
    IF v_is_late_cancellation THEN
        INSERT INTO public.reputation_events (
            user_id, allocation_id, event_type, delta_cancelled, notes
        ) VALUES (
            v_caller_user_id,
            v_alloc.id,
            'late_cancellation',
            1,
            pg_catalog.left(v_reason, 200)
        );

        UPDATE public.user_profiles
        SET cancelled_allocations_count = cancelled_allocations_count + 1
        WHERE user_id = v_caller_user_id;
    END IF;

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
            'released_amount_paise', v_alloc.allocated_amount_paise,
            'late_cancellation', v_is_late_cancellation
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
