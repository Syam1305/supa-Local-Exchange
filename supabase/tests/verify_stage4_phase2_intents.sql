-- Stage 4 Phase 2 Database & RLS Verification Script
-- Run inside a rolled-back transaction against local Supabase Postgres.

BEGIN;

-- ============================================================================
-- 1. Static Security & Privilege Checks
-- ============================================================================
DO $$
DECLARE
    v_bad_fn_count INT;
    v_anon_exec_count INT;
    v_write_grant_count INT;
BEGIN
    SELECT count(*) INTO v_bad_fn_count
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
          '_build_my_intent_payload',
          'create_my_liquidity_intent',
          'update_my_liquidity_intent',
          'pause_my_liquidity_intent',
          'cancel_my_liquidity_intent',
          'get_my_liquidity_intents'
      )
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );

    IF v_bad_fn_count <> 0 THEN
        RAISE EXCEPTION 'Found % Phase 2 functions with unsafe SECURITY DEFINER / search_path', v_bad_fn_count;
    END IF;

    SELECT count(*) INTO v_anon_exec_count
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name IN (
          '_build_my_intent_payload',
          'create_my_liquidity_intent',
          'update_my_liquidity_intent',
          'pause_my_liquidity_intent',
          'cancel_my_liquidity_intent',
          'get_my_liquidity_intents'
      )
      AND grantee IN ('PUBLIC', 'anon');

    IF v_anon_exec_count <> 0 THEN
        RAISE EXCEPTION 'Found % unexpected anon/PUBLIC EXECUTE privileges on Phase 2 RPCs', v_anon_exec_count;
    END IF;

    SELECT count(*) INTO v_write_grant_count
    FROM information_schema.role_table_grants
    WHERE table_schema = 'public'
      AND table_name IN ('liquidity_intents', 'intent_status_history', 'audit_logs')
      AND grantee IN ('authenticated', 'anon', 'PUBLIC')
      AND privilege_type IN ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE');

    IF v_write_grant_count <> 0 THEN
        RAISE EXCEPTION 'Unexpected direct write privileges (%) on intent tables', v_write_grant_count;
    END IF;
END;
$$;

-- ============================================================================
-- 2. Seed Two Isolated Authenticated Test Users
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
(
    '33333333-3333-4333-8333-333333333333',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919700000001', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    '44444444-4444-4444-8444-444444444444',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919700000002', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
)
ON CONFLICT (id) DO NOTHING;

-- Provision User 1 (complete profile) and User 2 (complete profile)
DO $$
BEGIN
    SET LOCAL ROLE authenticated;

    PERFORM set_config('request.jwt.claim.sub', '33333333-3333-4333-8333-333333333333', true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM public.provision_user();
    PERFORM public.update_my_profile('User One', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', '44444444-4444-4444-8444-444444444444', true);
    PERFORM public.provision_user();
    PERFORM public.update_my_profile('User Two', 'Bengaluru', 'en', NULL, true, true);

    RESET ROLE;
END;
$$;

-- ============================================================================
-- 3. Lifecycle, Validation, Idempotency, Allocation Guards & RLS Tests
-- ============================================================================
DO $$
DECLARE
    v_idem UUID := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    v_c1 JSONB;
    v_c1_replay JSONB;
    v_intent_id UUID;
    v_paused JSONB;
    v_resumed JSONB;
    v_updated JSONB;
    v_cancelled JSONB;
    v_alloc_intent_id UUID;
    v_history_count INT;
    v_u2_list JSONB;
    v_u2_direct_count INT;
    v_exact_paise BIGINT;
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', '33333333-3333-4333-8333-333333333333', true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    -- Invalid have/need pairs rejected
    BEGIN
        PERFORM public.create_my_liquidity_intent(
            'cash', 'cash', 500000, 'Indiranagar, Bengaluru', 12.98, 77.64
        );
        RAISE EXCEPTION 'cash -> cash must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- Invalid amounts rejected
    BEGIN
        PERFORM public.create_my_liquidity_intent(
            'cash', 'upi', 9999, 'Indiranagar, Bengaluru', 12.98, 77.64
        );
        RAISE EXCEPTION 'Amount below 10000 paise must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- Valid creation stored with exact integer paise + idempotency replay safety
    v_c1 := public.create_my_liquidity_intent(
        'cash', 'upi', 500050, 'Indiranagar, Bengaluru', 12.9784, 77.6408,
        3000, now() + interval '24 hours', 'Evening meetup', 'active', v_idem
    );
    v_c1_replay := public.create_my_liquidity_intent(
        'cash', 'upi', 500050, 'Indiranagar, Bengaluru', 12.9784, 77.6408,
        3000, now() + interval '24 hours', 'Evening meetup', 'active', v_idem
    );

    IF (v_c1->>'id') <> (v_c1_replay->>'id') THEN
        RAISE EXCEPTION 'Idempotency replay must return identical intent id';
    END IF;
    v_intent_id := (v_c1->>'id')::uuid;

    IF (v_c1->>'requested_amount_paise')::bigint <> 500050
       OR (v_c1->>'remaining_amount_paise')::bigint <> 500050
       OR (v_c1->>'status') <> 'active' THEN
        RAISE EXCEPTION 'Unexpected created intent payload: %', v_c1;
    END IF;

    -- Direct SQL UPDATE by client must be rejected (prevents tampering capacity/status)
    BEGIN
        UPDATE public.liquidity_intents
        SET reserved_amount_paise = 100000, completed_amount_paise = 100000
        WHERE id = v_intent_id;
        RAISE EXCEPTION 'Direct UPDATE on liquidity_intents must fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Pause -> double-pause blocked -> Resume -> Edit -> Cancel -> reactivate blocked
    v_paused := public.pause_my_liquidity_intent(v_intent_id, true);
    IF (v_paused->>'status') <> 'paused' THEN
        RAISE EXCEPTION 'Expected paused status, got %', v_paused->>'status';
    END IF;

    BEGIN
        PERFORM public.pause_my_liquidity_intent(v_intent_id, true);
        RAISE EXCEPTION 'Pausing an already paused intent must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    v_resumed := public.pause_my_liquidity_intent(v_intent_id, false);
    IF (v_resumed->>'status') <> 'active' THEN
        RAISE EXCEPTION 'Expected active status after resume, got %', v_resumed->>'status';
    END IF;

    v_updated := public.update_my_liquidity_intent(
        v_intent_id, 750000, 'Koramangala, Bengaluru', 12.93, 77.63, 5000, NULL, 'Updated note'
    );
    IF (v_updated->>'requested_amount_paise')::bigint <> 750000
       OR (v_updated->>'area_label') <> 'Koramangala, Bengaluru' THEN
        RAISE EXCEPTION 'Unexpected updated payload: %', v_updated;
    END IF;

    v_cancelled := public.cancel_my_liquidity_intent(v_intent_id, 'Plans changed');
    IF (v_cancelled->>'status') <> 'cancelled' THEN
        RAISE EXCEPTION 'Expected cancelled status, got %', v_cancelled->>'status';
    END IF;

    -- Cancelled intent cannot be edited, resumed, or re-cancelled
    BEGIN
        PERFORM public.update_my_liquidity_intent(v_intent_id, 800000);
        RAISE EXCEPTION 'Editing cancelled intent must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM public.pause_my_liquidity_intent(v_intent_id, false);
        RAISE EXCEPTION 'Resuming cancelled intent must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- Create second intent to verify partial allocation capacity/locality locks
    v_alloc_intent_id := (
        public.create_my_liquidity_intent(
            'upi', 'cash', 500000, 'Jayanagar, Bengaluru', 12.93, 77.58
        )->>'id'
    )::uuid;

    -- Switch to User 2: verify isolation (cannot read or mutate User 1 intents)
    PERFORM set_config('request.jwt.claim.sub', '44444444-4444-4444-8444-444444444444', true);

    v_u2_list := public.get_my_liquidity_intents(true);
    IF jsonb_array_length(v_u2_list) <> 0 THEN
        RAISE EXCEPTION 'User 2 must see 0 of User 1 intents via RPC';
    END IF;

    SELECT count(*) INTO v_u2_direct_count
    FROM public.liquidity_intents
    WHERE id IN (v_intent_id, v_alloc_intent_id);
    IF v_u2_direct_count <> 0 THEN
        RAISE EXCEPTION 'User 2 must see 0 of User 1 intents directly via RLS';
    END IF;

    BEGIN
        PERFORM public.cancel_my_liquidity_intent(v_alloc_intent_id, 'Hijack');
        RAISE EXCEPTION 'User 2 must not cancel User 1 intent';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;

    RESET ROLE;

    -- Verify exact integer paise storage & history count as superuser/owner
    SELECT requested_amount_paise INTO v_exact_paise
    FROM public.liquidity_intents
    WHERE id = v_intent_id;
    IF v_exact_paise <> 750000 THEN
        RAISE EXCEPTION 'Expected 750000 paise, found %', v_exact_paise;
    END IF;

    SELECT count(*) INTO v_history_count
    FROM public.intent_status_history
    WHERE intent_id = v_intent_id;
    IF v_history_count < 5 THEN
        RAISE EXCEPTION 'Expected >= 5 status history entries (create/pause/resume/update/cancel), found %', v_history_count;
    END IF;

    -- Simulate partial allocation lock on second intent and enforce invariants for User 1
    UPDATE public.liquidity_intents
    SET reserved_amount_paise = 200000,
        status = 'partially_allocated'
    WHERE id = v_alloc_intent_id;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', '33333333-3333-4333-8333-333333333333', true);

    BEGIN
        PERFORM public.update_my_liquidity_intent(v_alloc_intent_id, 150000);
        RAISE EXCEPTION 'Cannot reduce requested amount below reserved capacity';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.update_my_liquidity_intent(v_alloc_intent_id, NULL, 'Whitefield, Bengaluru');
        RAISE EXCEPTION 'Cannot change locality while allocated';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.cancel_my_liquidity_intent(v_alloc_intent_id, 'Blocked');
        RAISE EXCEPTION 'Cannot cancel intent while reserved_amount_paise > 0';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    RESET ROLE;
END;
$$;

ROLLBACK;
