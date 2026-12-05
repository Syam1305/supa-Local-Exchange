-- Stage 4 Phase 4 Database, Concurrency & RLS Verification Script
-- Run inside a rolled-back transaction against local Supabase Postgres.

BEGIN;

-- ============================================================================
-- 1. Static Privilege & Constraint Checks
-- ============================================================================
DO $$
DECLARE
    v_bad_fn_count INT;
    v_anon_exec_count INT;
    v_write_grant_count INT;
    v_idx_exists BOOLEAN;
BEGIN
    SELECT count(*) INTO v_bad_fn_count
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
          '_build_my_match_request_payload',
          'create_match_request',
          'respond_to_match_request',
          'get_my_match_requests'
      )
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );

    IF v_bad_fn_count <> 0 THEN
        RAISE EXCEPTION 'Found % Phase 4 functions with unsafe SECURITY DEFINER / search_path', v_bad_fn_count;
    END IF;

    SELECT count(*) INTO v_anon_exec_count
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name IN (
          '_build_my_match_request_payload',
          'create_match_request',
          'respond_to_match_request',
          'get_my_match_requests'
      )
      AND grantee IN ('PUBLIC', 'anon');

    IF v_anon_exec_count <> 0 THEN
        RAISE EXCEPTION 'Found % unexpected anon/PUBLIC privileges on Phase 4 RPCs', v_anon_exec_count;
    END IF;

    SELECT count(*) INTO v_write_grant_count
    FROM information_schema.role_table_grants
    WHERE table_schema = 'public'
      AND table_name IN ('match_requests', 'match_allocations', 'match_events', 'exchange_sessions')
      AND grantee IN ('authenticated', 'anon', 'PUBLIC')
      AND privilege_type IN ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE');

    IF v_write_grant_count <> 0 THEN
        RAISE EXCEPTION 'Unexpected direct write privileges (%) on matching tables', v_write_grant_count;
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM pg_catalog.pg_indexes
        WHERE schemaname = 'public' AND indexname = 'uq_match_requests_pending_unordered_pair'
    ) INTO v_idx_exists;

    IF NOT v_idx_exists THEN
        RAISE EXCEPTION 'Missing uq_match_requests_pending_unordered_pair unique index';
    END IF;
END;
$$;

-- ============================================================================
-- 2. Seed Three Authenticated Test Users
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
(
    'aaaaaaaa-1111-4111-8111-111111111111',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919500000001', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    'bbbbbbbb-2222-4222-8222-222222222222',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919500000002', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    'cccccccc-3333-4333-8333-333333333333',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919500000003', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
)
ON CONFLICT (id) DO NOTHING;

-- Verify anon cannot invoke Phase 4 RPCs
DO $$
BEGIN
    SET LOCAL ROLE anon;
    BEGIN
        PERFORM public.get_my_match_requests();
        RAISE EXCEPTION 'anon must not execute get_my_match_requests';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RESET ROLE;
END;
$$;

-- ============================================================================
-- 3. End-to-End Request Lifecycle, Authorization, Stale State & Over-Reservation Tests
-- ============================================================================
DO $$
DECLARE
    v_u1_cash_5k UUID;
    v_u1_cash_other UUID;
    v_u2_upi_3k UUID;
    v_u2_upi_5k UUID;
    v_u2_cash_dir UUID;
    v_u2_paused UUID;
    v_u3_upi_2k UUID;
    v_u3_upi_3k UUID;
    v_idem1 UUID := '10000000-0000-4000-8000-000000000001';
    v_idem_acc UUID := '20000000-0000-4000-8000-000000000002';
    v_mr JSONB;
    v_mr_replay JSONB;
    v_mr_id UUID;
    v_mr_stale_id UUID;
    v_mr_exp_id UUID;
    v_mr_race1 UUID;
    v_mr_race2 UUID;
    v_res JSONB;
    v_u1_intent_rec public.liquidity_intents%ROWTYPE;
    v_u2_intent_rec public.liquidity_intents%ROWTYPE;
    v_u3_list JSONB;
    v_u3_rls_count INT;
BEGIN
    SET LOCAL ROLE authenticated;

    -- User 1 creates Cash->UPI 500000 & another Cash->UPI 200000
    PERFORM set_config('request.jwt.claim.sub', 'aaaaaaaa-1111-4111-8111-111111111111', true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM public.provision_user();
    PERFORM public.update_my_profile('Alice', 'Bengaluru', 'en', NULL, true, true);
    v_u1_cash_5k := (
        public.create_my_liquidity_intent('cash', 'upi', 500000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id'
    )::uuid;
    v_u1_cash_other := (
        public.create_my_liquidity_intent('cash', 'upi', 200000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id'
    )::uuid;

    -- User 2 creates UPI->Cash 300000, UPI->Cash 500000, same-dir Cash->UPI, and paused UPI->Cash
    PERFORM set_config('request.jwt.claim.sub', 'bbbbbbbb-2222-4222-8222-222222222222', true);
    PERFORM public.provision_user();
    PERFORM public.update_my_profile('Bob', 'Bengaluru', 'en', NULL, true, true);
    v_u2_upi_3k := (
        public.create_my_liquidity_intent('upi', 'cash', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id'
    )::uuid;
    v_u2_upi_5k := (
        public.create_my_liquidity_intent('upi', 'cash', 500000, 'Koramangala, Bengaluru', 12.93, 77.63)->>'id'
    )::uuid;
    v_u2_cash_dir := (
        public.create_my_liquidity_intent('cash', 'upi', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id'
    )::uuid;
    v_u2_paused := (
        public.create_my_liquidity_intent('upi', 'cash', 200000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id'
    )::uuid;

    -- User 3 creates UPI->Cash 200000 and UPI->Cash 300000
    PERFORM set_config('request.jwt.claim.sub', 'cccccccc-3333-4333-8333-333333333333', true);
    PERFORM public.provision_user();
    PERFORM public.update_my_profile('Charlie', 'Bengaluru', 'en', NULL, true, true);
    v_u3_upi_2k := (
        public.create_my_liquidity_intent('upi', 'cash', 200000, 'Domlur, Bengaluru', 12.97, 77.64)->>'id'
    )::uuid;
    v_u3_upi_3k := (
        public.create_my_liquidity_intent('upi', 'cash', 300000, 'Koramangala, Bengaluru', 12.93, 77.63)->>'id'
    )::uuid;

    -- Switch to User 1
    PERFORM set_config('request.jwt.claim.sub', 'aaaaaaaa-1111-4111-8111-111111111111', true);

    -- Direct SQL INSERT/UPDATE on match_requests & match_allocations blocked
    BEGIN
        INSERT INTO public.match_requests (
            requester_user_id, requester_intent_id, target_user_id, target_intent_id,
            proposed_amount_paise, idempotency_key, expires_at
        ) VALUES (gen_random_uuid(), v_u1_cash_5k, gen_random_uuid(), v_u2_upi_3k, 10000, gen_random_uuid(), now() + interval '1 hour');
        RAISE EXCEPTION 'Direct INSERT on match_requests must fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Self-match, incompatible direction, invalid amount, and over-capacity rejected
    BEGIN
        PERFORM public.create_match_request(v_u1_cash_5k, v_u1_cash_other, 100000);
        RAISE EXCEPTION 'Self-match must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.create_match_request(v_u1_cash_5k, v_u2_cash_dir, 100000);
        RAISE EXCEPTION 'Same direction Cash->Cash must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.create_match_request(v_u1_cash_5k, v_u2_upi_3k, 9999);
        RAISE EXCEPTION 'Amount < 10000 must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.create_match_request(v_u1_cash_5k, v_u2_upi_3k, 400000);
        RAISE EXCEPTION 'Amount > target remaining must fail';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- Idempotent match request creation
    v_mr := public.create_match_request(v_u1_cash_5k, v_u2_upi_3k, 300000, v_idem1);
    v_mr_replay := public.create_match_request(v_u1_cash_5k, v_u2_upi_3k, 300000, v_idem1);
    IF (v_mr->>'id') <> (v_mr_replay->>'id') THEN
        RAISE EXCEPTION 'Idempotent replay must return identical match request id';
    END IF;
    v_mr_id := (v_mr->>'id')::uuid;

    -- Privacy leakage check on match request payload
    IF v_mr ? 'phone' OR v_mr ? 'auth_user_id' OR v_mr ? 'requester_user_id' OR v_mr ? 'target_user_id' OR v_mr ? 'notes' THEN
        RAISE EXCEPTION 'Sensitive PII/internal IDs leaked in match request JSONB: %', v_mr;
    END IF;

    -- Duplicate pending request with NEW key (same direction) must fail
    BEGIN
        PERFORM public.create_match_request(v_u1_cash_5k, v_u2_upi_3k, 200000, gen_random_uuid());
        RAISE EXCEPTION 'Duplicate pending request same direction must fail';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    -- Requester cannot accept their own request
    BEGIN
        PERFORM public.respond_to_match_request(v_mr_id, 'accept');
        RAISE EXCEPTION 'Requester must not be allowed to accept own request';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Reverse pending request (User 2 -> User 1 on same intent pair) MUST also fail!
    PERFORM set_config('request.jwt.claim.sub', 'bbbbbbbb-2222-4222-8222-222222222222', true);
    BEGIN
        PERFORM public.create_match_request(v_u2_upi_3k, v_u1_cash_5k, 250000, gen_random_uuid());
        RAISE EXCEPTION 'Reverse direction duplicate pending request must fail';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    -- Recipient cannot withdraw requester's request
    BEGIN
        PERFORM public.respond_to_match_request(v_mr_id, 'withdraw');
        RAISE EXCEPTION 'Target must not withdraw requester request';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- User 3 isolation: cannot read User 1<->User 2 request via RPC or RLS
    PERFORM set_config('request.jwt.claim.sub', 'cccccccc-3333-4333-8333-333333333333', true);
    v_u3_list := public.get_my_match_requests();
    IF jsonb_array_length(v_u3_list) <> 0 THEN
        RAISE EXCEPTION 'User 3 must see 0 requests, got %', v_u3_list;
    END IF;
    SELECT count(*) INTO v_u3_rls_count FROM public.match_requests WHERE id = v_mr_id;
    IF v_u3_rls_count <> 0 THEN
        RAISE EXCEPTION 'User 3 must see 0 rows via direct RLS SELECT';
    END IF;

    -- Test withdraw & decline cleanly
    PERFORM set_config('request.jwt.claim.sub', 'aaaaaaaa-1111-4111-8111-111111111111', true);
    PERFORM public.respond_to_match_request(v_mr_id, 'withdraw');
    v_mr := public.create_match_request(v_u1_cash_5k, v_u2_upi_3k, 300000, gen_random_uuid());
    v_mr_id := (v_mr->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'bbbbbbbb-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_match_request(v_mr_id, 'decline');

    -- Test stale intent rejection (User 2 pauses v_u2_paused after request created)
    PERFORM set_config('request.jwt.claim.sub', 'aaaaaaaa-1111-4111-8111-111111111111', true);
    v_mr_stale_id := (public.create_match_request(v_u1_cash_other, v_u2_paused, 100000)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'bbbbbbbb-2222-4222-8222-222222222222', true);
    PERFORM public.pause_my_liquidity_intent(v_u2_paused, true);
    BEGIN
        PERFORM public.respond_to_match_request(v_mr_stale_id, 'accept');
        RAISE EXCEPTION 'Accepting request on paused/stale intent must fail';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- Recreate active request User 1 -> User 2 for 300000 and ACCEPT atomically
    PERFORM set_config('request.jwt.claim.sub', 'aaaaaaaa-1111-4111-8111-111111111111', true);
    v_mr := public.create_match_request(v_u1_cash_5k, v_u2_upi_3k, 300000, gen_random_uuid());
    v_mr_id := (v_mr->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'bbbbbbbb-2222-4222-8222-222222222222', true);
    v_res := public.respond_to_match_request(v_mr_id, 'accept', v_idem_acc);
    IF (v_res->>'status') <> 'converted_to_allocation'
       OR ((v_res->'allocation'->>'allocated_amount_paise')::bigint <> 300000)
       OR (v_res->'allocation'->>'status') <> 'reserved' THEN
        RAISE EXCEPTION 'Unexpected accepted allocation payload: %', v_res;
    END IF;

    -- Acceptance idempotency replay must succeed identically without double-reserving
    v_res := public.respond_to_match_request(v_mr_id, 'accept', v_idem_acc);
    IF (v_res->>'status') <> 'converted_to_allocation' THEN
        RAISE EXCEPTION 'Idempotent accept replay failed: %', v_res;
    END IF;

    RESET ROLE;

    SELECT * INTO v_u1_intent_rec FROM public.liquidity_intents WHERE id = v_u1_cash_5k;
    SELECT * INTO v_u2_intent_rec FROM public.liquidity_intents WHERE id = v_u2_upi_3k;
    IF v_u1_intent_rec.reserved_amount_paise <> 300000
       OR v_u1_intent_rec.remaining_amount_paise <> 200000
       OR v_u1_intent_rec.status <> 'partially_allocated' THEN
        RAISE EXCEPTION 'User 1 partial reservation mismatch: reserved=%, remaining=%, status=%',
            v_u1_intent_rec.reserved_amount_paise, v_u1_intent_rec.remaining_amount_paise, v_u1_intent_rec.status;
    END IF;
    IF v_u2_intent_rec.reserved_amount_paise <> 300000
       OR v_u2_intent_rec.remaining_amount_paise <> 0
       OR v_u2_intent_rec.status <> 'fully_allocated' THEN
        RAISE EXCEPTION 'User 2 full reservation mismatch: reserved=%, remaining=%, status=%',
            v_u2_intent_rec.reserved_amount_paise, v_u2_intent_rec.remaining_amount_paise, v_u2_intent_rec.status;
    END IF;

    -- Reverse-direction allocation: User 3 (UPI->Cash 200000) requests remaining 200000 of User 1
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'cccccccc-3333-4333-8333-333333333333', true);
    v_mr := public.create_match_request(v_u3_upi_2k, v_u1_cash_5k, 200000, gen_random_uuid());
    PERFORM set_config('request.jwt.claim.sub', 'aaaaaaaa-1111-4111-8111-111111111111', true);
    PERFORM public.respond_to_match_request((v_mr->>'id')::uuid, 'accept', gen_random_uuid());

    -- Over-reservation guard: Bob (v_u2_upi_5k) gets 300k from Alice AND 300k from Charlie
    PERFORM set_config('request.jwt.claim.sub', 'aaaaaaaa-1111-4111-8111-111111111111', true);
    -- Make fresh Alice intent for 300k
    v_u1_cash_other := (
        public.create_my_liquidity_intent('cash', 'upi', 300000, 'Koramangala, Bengaluru', 12.93, 77.63)->>'id'
    )::uuid;
    v_mr_race1 := (public.create_match_request(v_u1_cash_other, v_u2_upi_5k, 300000)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'cccccccc-3333-4333-8333-333333333333', true);
    v_mr_race2 := (public.create_match_request(v_u3_upi_3k, v_u1_cash_other, 300000)->>'id')::uuid;

    -- Switch to Bob: accept 300k from Alice -> leaves 200k on v_u2_upi_5k; Alice's v_u1_cash_other becomes 0 left
    PERFORM set_config('request.jwt.claim.sub', 'bbbbbbbb-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_match_request(v_mr_race1, 'accept');

    -- Charlie's pending request on v_u1_cash_other must fail cleanly when Alice accepts
    PERFORM set_config('request.jwt.claim.sub', 'aaaaaaaa-1111-4111-8111-111111111111', true);
    BEGIN
        PERFORM public.respond_to_match_request(v_mr_race2, 'accept');
        RAISE EXCEPTION 'Over-reserving intent past remaining_amount_paise must fail';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- Expired match request check
    v_mr_exp_id := (public.create_match_request(
        (public.create_my_liquidity_intent('cash', 'upi', 100000, 'Koramangala, Bengaluru', 12.93, 77.63)->>'id')::uuid,
        v_u2_upi_5k,
        100000
    )->>'id')::uuid;

    RESET ROLE;

    UPDATE public.match_requests SET expires_at = now() - interval '1 minute' WHERE id = v_mr_exp_id;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'bbbbbbbb-2222-4222-8222-222222222222', true);
    BEGIN
        PERFORM public.respond_to_match_request(v_mr_exp_id, 'accept');
        RAISE EXCEPTION 'Expired match request must not be accepted';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    RESET ROLE;

    -- Confirm capacity invariant holds strictly across all test intents
    IF EXISTS (
        SELECT 1 FROM public.liquidity_intents
        WHERE reserved_amount_paise + completed_amount_paise > requested_amount_paise
    ) THEN
        RAISE EXCEPTION 'Capacity invariant violated!';
    END IF;
END;
$$;

ROLLBACK;
