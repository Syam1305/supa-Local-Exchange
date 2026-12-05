-- Stage 4 Phase 5 Database, Lifecycle Expiry, Cancellation & RLS Verification Script
-- Run inside a rolled-back transaction against local Supabase Postgres.

BEGIN;

-- ============================================================================
-- 1. Static Security & Privilege Checks
-- ============================================================================
DO $$
DECLARE
    v_bad_fn_count INT;
    v_client_expiry_exec INT;
    v_rep_privs INT;
BEGIN
    SELECT count(*) INTO v_bad_fn_count
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
          '_compute_intent_status_after_release',
          '_run_lifecycle_expiry',
          'expire_stale_lifecycle_records',
          'cancel_allocation',
          'get_my_liquidity_intents',
          'get_my_match_requests'
      )
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );

    IF v_bad_fn_count <> 0 THEN
        RAISE EXCEPTION 'Found % Phase 5 functions with unsafe SECURITY DEFINER / search_path', v_bad_fn_count;
    END IF;

    SELECT count(*) INTO v_client_expiry_exec
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name IN ('expire_stale_lifecycle_records', '_run_lifecycle_expiry', '_compute_intent_status_after_release')
      AND grantee IN ('PUBLIC', 'anon', 'authenticated');

    IF v_client_expiry_exec <> 0 THEN
        RAISE EXCEPTION 'Client roles must not execute internal/worker expiry functions (%)', v_client_expiry_exec;
    END IF;

    SELECT count(*) INTO v_rep_privs
    FROM information_schema.role_table_grants
    WHERE table_schema = 'public'
      AND table_name IN ('reputation_events', 'conversations')
      AND grantee IN ('authenticated', 'anon', 'PUBLIC')
      AND privilege_type IN ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE');

    IF v_rep_privs <> 0 THEN
        RAISE EXCEPTION 'Unexpected direct write privileges (%) on reputation_events/conversations', v_rep_privs;
    END IF;
END;
$$;

-- ============================================================================
-- 2. Verify Client Cannot Call expire_stale_lifecycle_records()
-- ============================================================================
DO $$
BEGIN
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM public.expire_stale_lifecycle_records();
        RAISE EXCEPTION 'authenticated must not call expire_stale_lifecycle_records()';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RESET ROLE;
END;
$$;

-- ============================================================================
-- 3. Seed Isolated Users & Test Expiry, Restoration, Pause/Expired Guards & Cancellation
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
(
    'eeee1111-1111-4111-8111-111111111111',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919300000001', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    'eeee2222-2222-4222-8222-222222222222',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919300000002', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    'eeee3333-3333-4333-8333-333333333333',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919300000003', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
)
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_u1_cash_5k UUID;
    v_u1_cash_paused UUID;
    v_u1_cash_overdue UUID;
    v_u2_upi_3k UUID;
    v_u2_upi_3k_b UUID;
    v_u2_upi_2k UUID;
    v_u3_upi_2k UUID;
    v_mr_pending_exp UUID;
    v_mr_accepted_1 UUID;
    v_mr_accepted_2 UUID;
    v_mr_paused_alloc UUID;
    v_mr_overdue_alloc UUID;
    v_mr_cancel UUID;
    v_alloc_1 UUID;
    v_alloc_paused UUID;
    v_alloc_overdue UUID;
    v_alloc_cancel UUID;
    v_sweep1 JSONB;
    v_sweep2 JSONB;
    v_rec public.liquidity_intents%ROWTYPE;
    v_mr_status TEXT;
    v_alloc_status TEXT;
    v_evt_count INT;
    v_u2_cancel_count INT;
    v_u1_pu UUID;
    v_u2_pu UUID;
    v_disc JSONB;
BEGIN
    SET LOCAL ROLE authenticated;

    -- Provision User 1, 2, 3
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    v_u1_pu := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('LifeOne', 'Bengaluru', 'en', NULL, true, true);

    v_u1_cash_5k := (public.create_my_liquidity_intent('cash', 'upi', 500000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_u1_cash_paused := (public.create_my_liquidity_intent('cash', 'upi', 500000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_u1_cash_overdue := (public.create_my_liquidity_intent('cash', 'upi', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'eeee2222-2222-4222-8222-222222222222', true);
    v_u2_pu := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('LifeTwo', 'Bengaluru', 'en', NULL, true, true);

    v_u2_upi_3k := (public.create_my_liquidity_intent('upi', 'cash', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_u2_upi_3k_b := (public.create_my_liquidity_intent('upi', 'cash', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_u2_upi_2k := (public.create_my_liquidity_intent('upi', 'cash', 200000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'eeee3333-3333-4333-8333-333333333333', true);
    PERFORM public.provision_user();
    PERFORM public.update_my_profile('LifeThree', 'Bengaluru', 'en', NULL, true, true);
    v_u3_upi_2k := (public.create_my_liquidity_intent('upi', 'cash', 200000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    -- Setup requests & allocations:
    -- 1. Pending request to expire (u2 -> u1_cash_5k)
    PERFORM set_config('request.jwt.claim.sub', 'eeee2222-2222-4222-8222-222222222222', true);
    v_mr_pending_exp := (public.create_match_request(v_u2_upi_2k, v_u1_cash_5k, 100000)->>'id')::uuid;

    -- 2. Accepted Allocation 1 (300k between u1_cash_5k & u2_upi_3k) + Accepted Allocation 2 (200k between u1_cash_5k & u3_upi_2k)
    v_mr_accepted_1 := (public.create_match_request(v_u2_upi_3k, v_u1_cash_5k, 300000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    v_alloc_1 := ((public.respond_to_match_request(v_mr_accepted_1, 'accept') -> 'allocation') ->> 'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'eeee3333-3333-4333-8333-333333333333', true);
    v_mr_accepted_2 := (public.create_match_request(v_u3_upi_2k, v_u1_cash_5k, 200000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    PERFORM public.respond_to_match_request(v_mr_accepted_2, 'accept');

    -- Verify u1_cash_5k is now fully_allocated (500k) and u2_upi_3k is fully_allocated (300k)
    -- 3. Paused-owner test: allocate 300k on v_u1_cash_paused, then pause it
    PERFORM set_config('request.jwt.claim.sub', 'eeee2222-2222-4222-8222-222222222222', true);
    v_mr_paused_alloc := (public.create_match_request(v_u2_upi_3k_b, v_u1_cash_paused, 300000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    v_alloc_paused := ((public.respond_to_match_request(v_mr_paused_alloc, 'accept') -> 'allocation') ->> 'id')::uuid;
    PERFORM public.pause_my_liquidity_intent(v_u1_cash_paused, true);

    -- 4. Overdue-intent test: allocate 200k on v_u1_cash_overdue with v_u2_upi_2k
    PERFORM set_config('request.jwt.claim.sub', 'eeee2222-2222-4222-8222-222222222222', true);
    v_mr_overdue_alloc := (public.create_match_request(v_u2_upi_2k, v_u1_cash_overdue, 200000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    v_alloc_overdue := ((public.respond_to_match_request(v_mr_overdue_alloc, 'accept') -> 'allocation') ->> 'id')::uuid;

    RESET ROLE;

    -- Backdate expiry timestamps for pending request + allocations + v_u1_cash_overdue window
    UPDATE public.match_requests SET expires_at = now() - interval '2 minutes' WHERE id = v_mr_pending_exp;
    UPDATE public.match_allocations SET reservation_expires_at = now() - interval '5 minutes'
    WHERE id IN (v_alloc_1, v_alloc_paused, v_alloc_overdue);
    UPDATE public.liquidity_intents SET available_from = now() - interval '2 days', available_until = now() - interval '1 hour'
    WHERE id = v_u1_cash_overdue;

    -- Run expiry sweep twice -> 2nd sweep MUST be 0 (idempotent)
    v_sweep1 := public.expire_stale_lifecycle_records();
    v_sweep2 := public.expire_stale_lifecycle_records();
    IF (v_sweep1->>'expired_requests')::int <> 1 OR (v_sweep1->>'expired_allocations')::int <> 3 THEN
        RAISE EXCEPTION 'Unexpected first sweep counts: %', v_sweep1;
    END IF;
    IF (v_sweep2->>'expired_requests')::int <> 0 OR (v_sweep2->>'expired_allocations')::int <> 0 OR (v_sweep2->>'expired_intents')::int <> 0 THEN
        RAISE EXCEPTION 'Second sweep must be completely idempotent (0 changes), got %', v_sweep2;
    END IF;

    -- Accepted requests stay converted_to_allocation; pending request became expired; events single
    SELECT status INTO v_mr_status FROM public.match_requests WHERE id = v_mr_pending_exp;
    IF v_mr_status <> 'expired' THEN
        RAISE EXCEPTION 'Pending request did not expire: %', v_mr_status;
    END IF;
    SELECT status INTO v_mr_status FROM public.match_requests WHERE id = v_mr_accepted_1;
    IF v_mr_status <> 'converted_to_allocation' THEN
        RAISE EXCEPTION 'Accepted request must stay converted_to_allocation, got %', v_mr_status;
    END IF;
    SELECT count(*) INTO v_evt_count FROM public.match_events
    WHERE allocation_id = v_alloc_1 AND event_type = 'allocation.expired';
    IF v_evt_count <> 1 THEN
        RAISE EXCEPTION 'Expected exactly 1 allocation.expired event, found %', v_evt_count;
    END IF;

    -- Check restoration of intents:
    -- v_u1_cash_5k had 500k reserved (300k + 200k), released 300k -> must be partially_allocated (reserved 200k, remaining 300k)
    SELECT * INTO v_rec FROM public.liquidity_intents WHERE id = v_u1_cash_5k;
    IF v_rec.reserved_amount_paise <> 200000 OR v_rec.remaining_amount_paise <> 300000 OR v_rec.status <> 'partially_allocated' THEN
        RAISE EXCEPTION 'Unexpected v_u1_cash_5k state after partial release: %', v_rec;
    END IF;

    -- v_u2_upi_3k was fully_allocated (300k), released 300k -> must be active (reserved 0, remaining 300k)
    SELECT * INTO v_rec FROM public.liquidity_intents WHERE id = v_u2_upi_3k;
    IF v_rec.reserved_amount_paise <> 0 OR v_rec.remaining_amount_paise <> 300000 OR v_rec.status <> 'active' THEN
        RAISE EXCEPTION 'Unexpected v_u2_upi_3k state after full release: %', v_rec;
    END IF;

    -- Paused intent MUST STAY paused when its reservation expires!
    SELECT * INTO v_rec FROM public.liquidity_intents WHERE id = v_u1_cash_paused;
    IF v_rec.reserved_amount_paise <> 0 OR v_rec.status <> 'paused' THEN
        RAISE EXCEPTION 'Paused intent must stay paused after expiry release, got % (reserved=%)', v_rec.status, v_rec.reserved_amount_paise;
    END IF;

    -- Overdue intent MUST become expired (never active!) and NOT discoverable
    SELECT * INTO v_rec FROM public.liquidity_intents WHERE id = v_u1_cash_overdue;
    IF v_rec.reserved_amount_paise <> 0 OR v_rec.status <> 'expired' THEN
        RAISE EXCEPTION 'Overdue intent must become expired after final release, got %', v_rec.status;
    END IF;

    -- Expired request & expired allocation cannot be accepted or cancelled
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    BEGIN
        PERFORM public.respond_to_match_request(v_mr_pending_exp, 'accept');
        RAISE EXCEPTION 'Expired request must not be accepted';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    BEGIN
        PERFORM public.cancel_allocation(v_alloc_1, 'Late cancel');
        RAISE EXCEPTION 'Expired allocation must not be cancelled again';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- Verify discovery omits paused & expired intents for User 2
    PERFORM set_config('request.jwt.claim.sub', 'eeee2222-2222-4222-8222-222222222222', true);
    v_disc := public.discover_compatible_intents(NULL, 'upi', 12.98, 77.64, 5000);
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(v_disc->'items') AS elem
        WHERE (elem->>'intent_id')::uuid IN (v_u1_cash_paused, v_u1_cash_overdue)
    ) THEN
        RAISE EXCEPTION 'Discovery leaked paused/expired intent: %', v_disc;
    END IF;

    -- Now create a fresh request + accept on restored v_u2_upi_3k & v_u1_cash_5k, then test cancel_allocation
    v_mr_cancel := (public.create_match_request(v_u2_upi_3k, v_u1_cash_5k, 150000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    v_alloc_cancel := ((public.respond_to_match_request(v_mr_cancel, 'accept') -> 'allocation') ->> 'id')::uuid;

    -- Unauthorized User 3 cannot cancel allocation
    PERFORM set_config('request.jwt.claim.sub', 'eeee3333-3333-4333-8333-333333333333', true);
    BEGIN
        PERFORM public.cancel_allocation(v_alloc_cancel, 'Unauthorized');
        RAISE EXCEPTION 'Unauthorized third party must not cancel allocation';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;

    -- Direct write to match_allocations / reputation_events remains denied
    BEGIN
        UPDATE public.match_allocations SET status = 'expired' WHERE id = v_alloc_cancel;
        RAISE EXCEPTION 'Direct UPDATE on match_allocations must fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Authorized User 2 cancels allocation -> releases 150k, records reputation_events & cancelled_allocations_count
    PERFORM set_config('request.jwt.claim.sub', 'eeee2222-2222-4222-8222-222222222222', true);
    PERFORM public.cancel_allocation(v_alloc_cancel, 'Could not meet today');

    -- Double cancellation rejected
    BEGIN
        PERFORM public.cancel_allocation(v_alloc_cancel, 'Duplicate');
        RAISE EXCEPTION 'Double cancel_allocation must fail';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    RESET ROLE;

    SELECT status INTO v_alloc_status FROM public.match_allocations WHERE id = v_alloc_cancel;
    IF v_alloc_status <> 'cancelled_by_upi_provider' THEN
        RAISE EXCEPTION 'Expected cancelled_by_upi_provider, got %', v_alloc_status;
    END IF;

    SELECT * INTO v_rec FROM public.liquidity_intents WHERE id = v_u2_upi_3k;
    IF v_rec.reserved_amount_paise <> 0 OR v_rec.remaining_amount_paise <> 300000 OR v_rec.status <> 'active' THEN
        RAISE EXCEPTION 'Cancel release failed on v_u2_upi_3k: %', v_rec;
    END IF;

    -- Ordinary pre-confirmation reservation cancellation must NOT penalize reputation
    SELECT cancelled_allocations_count INTO v_u2_cancel_count
    FROM public.user_profiles WHERE user_id = v_u2_pu;
    IF v_u2_cancel_count <> 0 THEN
        RAISE EXCEPTION 'Expected cancelled_allocations_count = 0 for ordinary reserved cancellation, got %', v_u2_cancel_count;
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.reputation_events WHERE allocation_id = v_alloc_cancel
    ) THEN
        RAISE EXCEPTION 'Ordinary reserved cancellation must not write punitive reputation_events';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.liquidity_intents
        WHERE reserved_amount_paise < 0
           OR (reserved_amount_paise + completed_amount_paise) > requested_amount_paise
    ) THEN
        RAISE EXCEPTION 'Negative or over-allocated reserved amount detected!';
    END IF;
END;
$$;

ROLLBACK;
