-- Stage 4 Phase 3 Database & Privacy Verification Script
-- Run inside a rolled-back transaction against local Supabase Postgres.

BEGIN;

-- ============================================================================
-- 1. Static Security & Privilege Checks
-- ============================================================================
DO $$
DECLARE
    v_bad_fn_count INT;
    v_anon_exec_count INT;
    v_idem_privs INT;
BEGIN
    SELECT count(*) INTO v_bad_fn_count
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'discover_compatible_intents'
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );

    IF v_bad_fn_count <> 0 THEN
        RAISE EXCEPTION 'discover_compatible_intents has unsafe SECURITY DEFINER / search_path';
    END IF;

    SELECT count(*) INTO v_anon_exec_count
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name = 'discover_compatible_intents'
      AND grantee IN ('PUBLIC', 'anon');

    IF v_anon_exec_count <> 0 THEN
        RAISE EXCEPTION 'discover_compatible_intents must not be executable by anon or PUBLIC';
    END IF;

    SELECT count(*) INTO v_idem_privs
    FROM information_schema.role_table_grants
    WHERE table_schema = 'public'
      AND table_name = 'idempotency_keys'
      AND grantee IN ('authenticated', 'anon', 'PUBLIC');

    IF v_idem_privs <> 0 THEN
        RAISE EXCEPTION 'idempotency_keys must have 0 client privileges, found %', v_idem_privs;
    END IF;
END;
$$;

-- ============================================================================
-- 2. Seed Isolated Test Users & Diverse Liquidity Intents
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
(
    '55555555-5555-4555-8555-555555555555',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919600000001', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    '66666666-6666-4666-8666-666666666666',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919600000002', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    '77777777-7777-4777-8777-777777777777',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919600000003', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    '88888888-8888-4888-8888-888888888888',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919600000004', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
)
ON CONFLICT (id) DO NOTHING;

-- Verify anon cannot call discover_compatible_intents
DO $$
BEGIN
    SET LOCAL ROLE anon;
    BEGIN
        PERFORM public.discover_compatible_intents(NULL, 'cash', 12.98, 77.64, 5000);
        RAISE EXCEPTION 'anon must not call discover_compatible_intents';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RESET ROLE;
END;
$$;

DO $$
DECLARE
    v_u1_cash_id UUID;
    v_u1_upi_self_id UUID;
    v_u2_eligible_5k UUID;
    v_u2_partial_4k UUID;
    v_u2_same_dir UUID;
    v_u2_paused UUID;
    v_u2_cancelled UUID;
    v_u2_expired UUID;
    v_u2_full UUID;
    v_u2_far UUID;
    v_u3_blocked UUID;
    v_u1_pu UUID;
    v_u3_pu UUID;
    v_pub_u3 TEXT;
    v_res JSONB;
    v_page1 JSONB;
    v_page2 JSONB;
    v_c1 JSONB;
    v_item JSONB;
    v_id_list TEXT[];
BEGIN
    -- Provision User 4 WITHOUT completing profile -> must be blocked from discovery
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', '88888888-8888-4888-8888-888888888888', true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM public.provision_user();
    BEGIN
        PERFORM public.discover_compatible_intents(NULL, 'cash', 12.98, 77.64, 5000);
        RAISE EXCEPTION 'Incomplete profile user must not discover intents';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- User 1: Indiranagar (12.98, 77.64), creates Cash->UPI AND own UPI->Cash (to test self-exclusion)
    PERFORM set_config('request.jwt.claim.sub', '55555555-5555-4555-8555-555555555555', true);
    v_u1_pu := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('User One', 'Bengaluru', 'en', NULL, true, true);
    v_u1_cash_id := (
        public.create_my_liquidity_intent(
            'cash', 'upi', 500000, 'Test Zone Hub', 11.50, 76.50, 5000
        )->>'id'
    )::uuid;
    v_u1_upi_self_id := (
        public.create_my_liquidity_intent(
            'upi', 'cash', 500000, 'Test Zone Hub', 11.50, 76.50, 5000,
            now() + interval '24 hours', 'Self secret note'
        )->>'id'
    )::uuid;

    -- User 2: creates eligible, partial, same-direction, paused, cancelled, expired, full, and far intents
    PERFORM set_config('request.jwt.claim.sub', '66666666-6666-4666-8666-666666666666', true);
    PERFORM public.provision_user();
    PERFORM public.update_my_profile('User Two', 'Bengaluru', 'en', NULL, true, true);

    v_u2_eligible_5k := (
        public.create_my_liquidity_intent(
            'upi', 'cash', 500000, 'Test Zone Hub', 11.498432, 76.500812, 5000,
            now() + interval '24 hours', 'Private user2 note do not leak'
        )->>'id'
    )::uuid;
    v_u2_partial_4k := (
        public.create_my_liquidity_intent(
            'upi', 'cash', 600000, 'Test Zone South', 11.49, 76.50, 5000
        )->>'id'
    )::uuid;
    v_u2_same_dir := (
        public.create_my_liquidity_intent(
            'cash', 'upi', 500000, 'Test Zone Hub', 11.50, 76.50, 5000
        )->>'id'
    )::uuid;
    v_u2_paused := (
        public.create_my_liquidity_intent(
            'upi', 'cash', 500000, 'Test Zone Hub', 11.50, 76.50, 5000
        )->>'id'
    )::uuid;
    PERFORM public.pause_my_liquidity_intent(v_u2_paused, true);

    v_u2_cancelled := (
        public.create_my_liquidity_intent(
            'upi', 'cash', 500000, 'Test Zone Hub', 11.50, 76.50, 5000
        )->>'id'
    )::uuid;
    PERFORM public.cancel_my_liquidity_intent(v_u2_cancelled, 'Done');

    v_u2_expired := (
        public.create_my_liquidity_intent(
            'upi', 'cash', 500000, 'Test Zone Hub', 11.50, 76.50, 5000
        )->>'id'
    )::uuid;
    v_u2_full := (
        public.create_my_liquidity_intent(
            'upi', 'cash', 500000, 'Test Zone Hub', 11.50, 76.50, 5000
        )->>'id'
    )::uuid;
    -- Far zone (~12 km east of 11.50, 76.50)
    v_u2_far := (
        public.create_my_liquidity_intent(
            'upi', 'cash', 500000, 'Test Far Zone', 11.50, 76.61, 20000
        )->>'id'
    )::uuid;

    -- User 3: nearby active UPI->Cash (to test block exclusion)
    PERFORM set_config('request.jwt.claim.sub', '77777777-7777-4777-8777-777777777777', true);
    v_res := public.provision_user();
    v_u3_pu := (v_res->>'platform_user_id')::uuid;
    v_pub_u3 := v_res->>'public_id';
    PERFORM public.update_my_profile('User Three', 'Bengaluru', 'en', NULL, true, true);
    v_u3_blocked := (
        public.create_my_liquidity_intent(
            'upi', 'cash', 300000, 'Test Zone Nearby', 11.50, 76.50, 5000
        )->>'id'
    )::uuid;

    RESET ROLE;

    -- Set server-side states for partial, expired, and fully allocated test fixtures
    UPDATE public.liquidity_intents
    SET reserved_amount_paise = 200000, status = 'partially_allocated'
    WHERE id = v_u2_partial_4k;

    UPDATE public.liquidity_intents
    SET reserved_amount_paise = 500000, status = 'fully_allocated'
    WHERE id = v_u2_full;

    UPDATE public.liquidity_intents
    SET available_from = now() - interval '2 hours',
        available_until = now() - interval '1 hour'
    WHERE id = v_u2_expired;

    -- Act as User 1 for discovery checks
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', '55555555-5555-4555-8555-555555555555', true);

    -- Cannot query using User 2's intent ID
    BEGIN
        PERFORM public.discover_compatible_intents(v_u2_eligible_5k);
        RAISE EXCEPTION 'Using another user intent id must fail';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;

    -- Invalid filters rejected
    BEGIN
        PERFORM public.discover_compatible_intents(v_u1_cash_id, NULL, NULL, NULL, 100);
        RAISE EXCEPTION 'Radius < 500m must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.discover_compatible_intents(v_u1_cash_id, NULL, NULL, NULL, 5000, 50000, 20000);
        RAISE EXCEPTION 'max < min amount must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- Standard discovery at 5km: expects v_u2_eligible_5k, v_u2_partial_4k, v_u3_blocked (3 results)
    v_res := public.discover_compatible_intents(v_u1_cash_id, NULL, NULL, NULL, 5000, NULL, NULL, 20);
    IF jsonb_array_length(v_res->'items') <> 3 THEN
        RAISE EXCEPTION 'Expected 3 eligible intents at 5km, got %: %', jsonb_array_length(v_res->'items'), v_res;
    END IF;

    -- Verify self-exclusion, exclusion of non-eligible statuses, and strict privacy projection
    FOR v_item IN SELECT * FROM jsonb_array_elements(v_res->'items')
    LOOP
        IF (v_item->>'intent_id')::uuid IN (
            v_u1_cash_id, v_u1_upi_self_id, v_u2_same_dir, v_u2_paused,
            v_u2_cancelled, v_u2_expired, v_u2_full, v_u2_far
        ) THEN
            RAISE EXCEPTION 'Disallowed intent surfaced in discovery: %', v_item;
        END IF;
        IF v_item ? 'phone'
           OR v_item ? 'auth_user_id'
           OR v_item ? 'owner_user_id'
           OR v_item ? 'notes'
           OR v_item ? 'approx_location'
           OR v_item ? 'requested_amount_paise'
           OR v_item ? 'reserved_amount_paise' THEN
            RAISE EXCEPTION 'Sensitive field leaked in discovery item: %', v_item;
        END IF;
        IF (v_item->>'counterparty_public_id') !~ '^LEX-[A-Z2-9]{6}$' THEN
            RAISE EXCEPTION 'Invalid counterparty_public_id: %', v_item;
        END IF;
        IF (v_item->>'have_type') <> 'upi' OR (v_item->>'need_type') <> 'cash' THEN
            RAISE EXCEPTION 'Expected opposite have=upi need=cash, got %', v_item;
        END IF;
        IF NOT (v_item ? 'approx_zone_lat')
           OR NOT (v_item ? 'approx_zone_lng')
           OR (v_item->>'approx_zone_lat')::double precision IS NULL
           OR (v_item->>'approx_zone_lng')::double precision IS NULL THEN
            RAISE EXCEPTION 'Expected coarse approx_zone_lat/lng in discovery item: %', v_item;
        END IF;
        -- Must strictly match the 6-char geohash box centroid, never exact input coordinates
        IF abs((v_item->>'approx_zone_lat')::double precision - 11.498432) < 0.0005
           OR abs((v_item->>'approx_zone_lng')::double precision - 76.500812) < 0.0005 THEN
            RAISE EXCEPTION 'Exact coordinates must never be returned by discovery: %', v_item;
        END IF;
    END LOOP;

    -- Block User 3 via RPC (direct table INSERT denied) -> must exclude v_u3_blocked immediately
    BEGIN
        INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id, reason)
        VALUES (v_u1_pu, v_u3_pu, 'Direct table insert must fail');
        RAISE EXCEPTION 'Direct INSERT into public.user_blocks unexpectedly succeeded';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM public.block_counterparty(v_pub_u3, 'Test block', gen_random_uuid());

    v_res := public.discover_compatible_intents(v_u1_cash_id, NULL, NULL, NULL, 5000, NULL, NULL, 20);
    IF jsonb_array_length(v_res->'items') <> 2 THEN
        RAISE EXCEPTION 'Expected 2 intents after blocking User 3, got %', jsonb_array_length(v_res->'items');
    END IF;

    -- Amount filter: min 450000 -> only 5k; max 450000 -> only 4k remaining partial
    v_res := public.discover_compatible_intents(v_u1_cash_id, NULL, NULL, NULL, 5000, 450000, NULL, 20);
    IF jsonb_array_length(v_res->'items') <> 1
       OR ((v_res->'items')->0->>'intent_id')::uuid <> v_u2_eligible_5k THEN
        RAISE EXCEPTION 'Amount min filter mismatch: %', v_res;
    END IF;

    v_res := public.discover_compatible_intents(v_u1_cash_id, NULL, NULL, NULL, 5000, 10000, 450000, 20);
    IF jsonb_array_length(v_res->'items') <> 1
       OR ((v_res->'items')->0->>'intent_id')::uuid <> v_u2_partial_4k
       OR (((v_res->'items')->0->>'available_amount_paise')::bigint <> 400000) THEN
        RAISE EXCEPTION 'Amount max / partial remaining mismatch: %', v_res;
    END IF;

    -- Wide radius 20km includes Whitefield intent (v_u2_far) -> total 3 items
    v_res := public.discover_compatible_intents(v_u1_cash_id, NULL, NULL, NULL, 20000, NULL, NULL, 20);
    IF jsonb_array_length(v_res->'items') <> 3 THEN
        RAISE EXCEPTION 'Expected 3 intents at 20km radius (including Whitefield), got %', jsonb_array_length(v_res->'items');
    END IF;

    -- Keyset pagination stability: page size 2 then cursor -> 1 more item, zero duplicates
    v_page1 := public.discover_compatible_intents(v_u1_cash_id, NULL, NULL, NULL, 20000, NULL, NULL, 2);
    IF (v_page1->>'has_more')::boolean <> true OR jsonb_array_length(v_page1->'items') <> 2 THEN
        RAISE EXCEPTION 'Expected page 1 size 2 with has_more=true, got %', v_page1;
    END IF;

    v_c1 := v_page1->'next_cursor';
    v_page2 := public.discover_compatible_intents(
        v_u1_cash_id, NULL, NULL, NULL, 20000, NULL, NULL, 2,
        (v_c1->>'distance_band_rank')::int,
        (v_c1->>'created_at')::timestamptz,
        (v_c1->>'id')::uuid
    );
    IF (v_page2->>'has_more')::boolean <> false OR jsonb_array_length(v_page2->'items') <> 1 THEN
        RAISE EXCEPTION 'Expected page 2 size 1 with has_more=false, got %', v_page2;
    END IF;

    v_id_list := ARRAY[
        (v_page1->'items')->0->>'intent_id',
        (v_page1->'items')->1->>'intent_id',
        (v_page2->'items')->0->>'intent_id'
    ];
    IF (SELECT count(DISTINCT x) FROM unnest(v_id_list) AS x) <> 3 THEN
        RAISE EXCEPTION 'Duplicate items detected across keyset pages: %', v_id_list;
    END IF;

    -- Manual browse mode (without p_my_intent_id) matching opposite direction
    v_res := public.discover_compatible_intents(
        NULL, 'upi', 11.50, 76.50, 5000, NULL, NULL, 20
    );
    IF jsonb_array_length(v_res->'items') <> 1
       OR ((v_res->'items')->0->>'intent_id')::uuid <> v_u2_same_dir THEN
        RAISE EXCEPTION 'Manual callerHave=upi should find User 2 Cash->UPI intent: %', v_res;
    END IF;

    RESET ROLE;
END;
$$;

ROLLBACK;
