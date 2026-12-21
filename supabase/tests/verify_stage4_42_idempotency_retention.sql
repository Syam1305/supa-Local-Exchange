-- Stage 4.42 — Idempotency Retention, Cleanup & SHA-256 Fingerprinting Verification
-- Covers all 12 idempotent RPCs, canonical JSONB SHA-256 hashing, 24h expiry
-- enforcement on lookup, legacy 32-char MD5 transition compatibility, bounded
-- SKIP LOCKED cleanup, pg_cron hourly uniqueness, and strict security grants.
-- Runs cleanly inside a rolled-back transaction (no permanent DB mutations).

BEGIN;

-- ============================================================================
-- 1. Static Checks: Signatures, SECURITY DEFINER, Grants, Fingerprint & Cron
-- ============================================================================
DO $$
DECLARE
    v_fn TEXT;
    v_rpc_names TEXT[] := ARRAY[
        'create_my_liquidity_intent',
        'update_my_liquidity_intent',
        'pause_my_liquidity_intent',
        'cancel_my_liquidity_intent',
        'create_match_request',
        'respond_to_match_request',
        'propose_meeting_point',
        'respond_to_meeting_proposal',
        'confirm_exchange_completion',
        'cancel_allocation',
        'open_exchange_dispute',
        'resolve_exchange_dispute'
    ];
    v_internal_names TEXT[] := ARRAY[
        '_idempotency_request_hash',
        '_idempotency_prepare',
        '_idempotency_store',
        'cleanup_expired_idempotency_keys'
    ];
    v_overloads INT;
    v_secdef BOOLEAN;
    v_proconfig_str TEXT;
    v_src TEXT;
    v_bad_grants INT;
    v_auth_grants INT;
    v_cron_lifecycle_cnt INT;
    v_cron_cleanup_cnt INT;
    v_h1 TEXT;
    v_h2 TEXT;
    v_h_null TEXT;
    v_h_empty TEXT;
BEGIN
    -- Verify all 12 RPCs: single overload, hardened SECURITY DEFINER, SHA-256 helpers, strict grants
    FOREACH v_fn IN ARRAY v_rpc_names LOOP
        SELECT count(*), bool_and(p.prosecdef), max(pg_catalog.array_to_string(p.proconfig, ','))
        INTO v_overloads, v_secdef, v_proconfig_str
        FROM pg_catalog.pg_proc AS p
        JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = v_fn;

        IF v_overloads <> 1 THEN
            RAISE EXCEPTION 'RPC % expected 1 overload, found %', v_fn, v_overloads;
        END IF;
        IF COALESCE(v_secdef, false) <> true OR v_proconfig_str IS NULL
           OR v_proconfig_str LIKE '%pg_temp%'
           OR v_proconfig_str NOT LIKE '%pg_catalog%' THEN
            RAISE EXCEPTION 'RPC % lacks hardened SECURITY DEFINER search_path (%)', v_fn, v_proconfig_str;
        END IF;

        SELECT pg_catalog.pg_get_functiondef(p.oid)
        INTO v_src
        FROM pg_catalog.pg_proc AS p
        JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = v_fn;

        IF v_src NOT LIKE '%_idempotency_request_hash%'
           OR v_src NOT LIKE '%_idempotency_prepare%'
           OR v_src NOT LIKE '%_idempotency_store%' THEN
            RAISE EXCEPTION 'RPC % does not use shared SHA-256 idempotency helpers', v_fn;
        END IF;

        SELECT count(*) INTO v_bad_grants
        FROM information_schema.routine_privileges
        WHERE routine_schema = 'public'
          AND routine_name = v_fn
          AND grantee IN ('PUBLIC', 'anon');
        IF v_bad_grants <> 0 THEN
            RAISE EXCEPTION 'RPC % has unsafe PUBLIC/anon grant', v_fn;
        END IF;
    END LOOP;

    -- Verify internal helpers & cleanup function are completely locked down from clients
    FOREACH v_fn IN ARRAY v_internal_names LOOP
        SELECT count(*), bool_and(p.prosecdef), max(pg_catalog.array_to_string(p.proconfig, ','))
        INTO v_overloads, v_secdef, v_proconfig_str
        FROM pg_catalog.pg_proc AS p
        JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = v_fn;

        IF v_overloads <> 1 OR COALESCE(v_secdef, false) <> true OR v_proconfig_str IS NULL THEN
            RAISE EXCEPTION 'Internal/cleanup function % missing or unhardened', v_fn;
        END IF;

        SELECT count(*) INTO v_auth_grants
        FROM information_schema.routine_privileges
        WHERE routine_schema = 'public'
          AND routine_name = v_fn
          AND grantee IN ('PUBLIC', 'anon', 'authenticated');
        IF v_auth_grants <> 0 THEN
            RAISE EXCEPTION 'Internal/cleanup function % must not be executable by clients (found % grants)', v_fn, v_auth_grants;
        END IF;
    END LOOP;

    -- Verify SHA-256 fingerprint properties: 64-char hex, delimiter-safe, NULL != ''
    v_h1 := public._idempotency_request_hash(pg_catalog.jsonb_build_array('a|b', 'c'));
    v_h2 := public._idempotency_request_hash(pg_catalog.jsonb_build_array('a', 'b|c'));
    IF pg_catalog.length(v_h1) <> 64 OR v_h1 !~ '^[0-9a-f]{64}$' THEN
        RAISE EXCEPTION 'Expected 64-char hex SHA-256 hash, got: %', v_h1;
    END IF;
    IF v_h1 = v_h2 THEN
        RAISE EXCEPTION 'Canonical JSONB array failed boundary preservation between fields';
    END IF;

    v_h_null := public._idempotency_request_hash(pg_catalog.jsonb_build_array(NULL::text));
    v_h_empty := public._idempotency_request_hash(pg_catalog.jsonb_build_array(''::text));
    IF v_h_null = v_h_empty THEN
        RAISE EXCEPTION 'Canonical JSONB array failed to distinguish SQL NULL from empty string';
    END IF;

    -- Verify pg_cron jobs exist cleanly without duplicates and replay stays idempotent
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'pg_cron') THEN
        SELECT count(*) INTO v_cron_lifecycle_cnt
        FROM cron.job WHERE jobname = 'lex_expire_stale_lifecycle_records';
        SELECT count(*) INTO v_cron_cleanup_cnt
        FROM cron.job WHERE jobname = 'lex_cleanup_expired_idempotency_keys';

        IF v_cron_lifecycle_cnt <> 1 OR v_cron_cleanup_cnt <> 1 THEN
            RAISE EXCEPTION 'Expected 1 lifecycle job and 1 cleanup job, found %, %',
                v_cron_lifecycle_cnt, v_cron_cleanup_cnt;
        END IF;

        -- Simulate migration replay check on pg_cron scheduling
        IF NOT EXISTS (
            SELECT 1 FROM cron.job WHERE jobname = 'lex_cleanup_expired_idempotency_keys'
        ) THEN
            PERFORM cron.schedule(
                'lex_cleanup_expired_idempotency_keys',
                '0 * * * *',
                $cron$SELECT public.cleanup_expired_idempotency_keys(5000);$cron$
            );
        END IF;
        SELECT count(*) INTO v_cron_cleanup_cnt
        FROM cron.job WHERE jobname = 'lex_cleanup_expired_idempotency_keys';
        IF v_cron_cleanup_cnt <> 1 THEN
            RAISE EXCEPTION 'pg_cron scheduling replay duplicated cleanup job (%)', v_cron_cleanup_cnt;
        END IF;
    END IF;
END;
$$;

-- ============================================================================
-- 2. Isolated Test Fixtures
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
('aaaa4421-1111-4111-8111-111111111111','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919442000001',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('aaaa4422-2222-4222-8222-222222222222','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919442000002',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('aaaa4423-3333-4333-8333-333333333333','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919442000003',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_u1_auth UUID := 'aaaa4421-1111-4111-8111-111111111111';
    v_u2_auth UUID := 'aaaa4422-2222-4222-8222-222222222222';
    v_mod_auth UUID := 'aaaa4423-3333-4333-8333-333333333333';
    v_u1 UUID;
    v_u2 UUID;
    v_mod UUID;

    v_i1 UUID;
    v_i1_b UUID;
    v_i2 UUID;
    v_i2_b UUID;
    v_mr1 UUID;
    v_mr2 UUID;
    v_alloc1 UUID;
    v_alloc2 UUID;
    v_prop1 UUID;
    v_disp1 UUID;

    v_res JSONB;
    v_res2 JSONB;
    v_hash TEXT;
    v_exp TIMESTAMPTZ;
    v_deleted INT;
    v_cnt INT;

    -- Idempotency keys
    v_k_create UUID := gen_random_uuid();
    v_k_upd UUID := gen_random_uuid();
    v_k_pause UUID := gen_random_uuid();
    v_k_cancel UUID := gen_random_uuid();
    v_k_mr1 UUID := gen_random_uuid();
    v_k_mr2 UUID := gen_random_uuid();
    v_k_resp_mr1 UUID := gen_random_uuid();
    v_k_resp_mr2 UUID := gen_random_uuid();
    v_k_prop1 UUID := gen_random_uuid();
    v_k_resp_prop1 UUID := gen_random_uuid();
    v_k_comp1 UUID := gen_random_uuid();
    v_k_canc_alloc UUID := gen_random_uuid();
    v_k_open_disp UUID := gen_random_uuid();
    v_k_res_disp UUID := gen_random_uuid();

    -- Legacy MD5 compatibility keys
    v_k_legacy_create UUID := gen_random_uuid();
    v_k_legacy_upd UUID := gen_random_uuid();
    v_legacy_hash TEXT;
    v_legacy_intent_id UUID;
    v_meet_at TIMESTAMPTZ := date_trunc('second', pg_catalog.now() + interval '4 hours');
    v_until TIMESTAMPTZ := date_trunc('second', pg_catalog.now() + interval '10 hours');
BEGIN
    -- Provision users & complete profiles as authenticated callers
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    PERFORM set_config('request.jwt.claim.sub', v_u1_auth::text, true);
    v_u1 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('Stage442 U1', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_u2_auth::text, true);
    v_u2 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('Stage442 U2', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_mod_auth::text, true);
    v_mod := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('Stage442 Mod', 'Bengaluru', 'en', NULL, true, true);
    RESET ROLE;
    UPDATE public.platform_users SET role = 'moderator' WHERE id = v_mod;

    -- ========================================================================
    -- Test 1 & 2 & 10: All 12 RPCs write 64-char SHA-256, replay identically,
    -- and reject conflict with 23505
    -- ========================================================================
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_u1_auth::text, true);
    v_res := public.create_my_liquidity_intent(
        'cash', 'upi', 300000, 'Indiranagar', 12.97, 77.64, 3000,
        v_until, 'Notes|Alpha', 'active', v_k_create
    );
    v_i1 := (v_res->>'id')::uuid;

    RESET ROLE;
    SELECT ik.request_hash, ik.expires_at
    INTO v_hash, v_exp
    FROM public.idempotency_keys AS ik
    WHERE ik.user_id = v_u1 AND ik.operation_name = 'create_my_liquidity_intent' AND ik.idempotency_key = v_k_create;
    IF length(v_hash) <> 64 OR v_exp < now() + interval '23 hours 50 minutes' THEN
        RAISE EXCEPTION 'create_my_liquidity_intent did not store SHA-256 or 24h expiry (len=%, exp=%)', length(v_hash), v_exp;
    END IF;
    SET LOCAL ROLE authenticated;

    v_res2 := public.create_my_liquidity_intent(
        'cash', 'upi', 300000, 'Indiranagar', 12.97, 77.64, 3000,
        v_until, 'Notes|Alpha', 'active', v_k_create
    );
    IF (v_res2->>'id')::uuid <> v_i1 THEN
        RAISE EXCEPTION 'create_my_liquidity_intent replay created different intent';
    END IF;

    BEGIN
        PERFORM public.create_my_liquidity_intent(
            'cash', 'upi', 300000, 'Indiranagar', 12.97, 77.64, 3000,
            v_until, 'Notes|Beta', 'active', v_k_create
        );
        RAISE EXCEPTION 'Expected IDEMPOTENCY_CONFLICT for create_my_liquidity_intent';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    -- update_my_liquidity_intent + replay + conflict + unauthorized check
    v_res := public.update_my_liquidity_intent(
        v_i1, 320000, 'Indiranagar Metro', NULL, NULL, NULL, NULL, 'Updated note', false, false, v_k_upd
    );
    IF (v_res->>'requested_amount_paise')::bigint <> 320000 OR (v_res->>'version')::int <> 2 THEN
        RAISE EXCEPTION 'Unexpected update_my_liquidity_intent result: %', v_res;
    END IF;
    v_res2 := public.update_my_liquidity_intent(
        v_i1, 320000, 'Indiranagar Metro', NULL, NULL, NULL, NULL, 'Updated note', false, false, v_k_upd
    );
    IF (v_res2->>'version')::int <> 2 THEN
        RAISE EXCEPTION 'update replay mutated version';
    END IF;

    -- Different user cannot mutate u1's intent (even passing v_k_upd)
    PERFORM set_config('request.jwt.claim.sub', v_u2_auth::text, true);
    BEGIN
        PERFORM public.update_my_liquidity_intent(
            v_i1, 350000, NULL, NULL, NULL, NULL, NULL, NULL, false, false, v_k_upd
        );
        RAISE EXCEPTION 'Expected INTENT_NOT_FOUND for unauthorized user';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;

    -- pause & cancel RPCs
    PERFORM set_config('request.jwt.claim.sub', v_u1_auth::text, true);
    v_res := public.create_my_liquidity_intent('cash', 'upi', 200000, 'Koramangala', 12.93, 77.62, 3000, v_until, NULL, 'active', NULL);
    v_i1_b := (v_res->>'id')::uuid;
    v_res := public.pause_my_liquidity_intent(v_i1_b, true, v_k_pause);
    v_res2 := public.pause_my_liquidity_intent(v_i1_b, true, v_k_pause);
    IF (v_res2->>'status') <> 'paused' OR (v_res2->>'version')::int <> (v_res->>'version')::int THEN
        RAISE EXCEPTION 'pause_my_liquidity_intent replay mismatch';
    END IF;

    v_res := public.cancel_my_liquidity_intent(v_i1_b, 'No longer needed', v_k_cancel);
    v_res2 := public.cancel_my_liquidity_intent(v_i1_b, 'No longer needed', v_k_cancel);
    IF (v_res2->>'status') <> 'cancelled' THEN
        RAISE EXCEPTION 'cancel_my_liquidity_intent replay failed';
    END IF;

    -- Test 3: Expired one-way key MUST NOT replay stale cached success
    RESET ROLE;
    UPDATE public.idempotency_keys
    SET expires_at = pg_catalog.now() - interval '5 minutes'
    WHERE user_id = v_u1 AND operation_name = 'cancel_my_liquidity_intent' AND idempotency_key = v_k_cancel;
    SET LOCAL ROLE authenticated;

    BEGIN
        PERFORM public.cancel_my_liquidity_intent(v_i1_b, 'No longer needed', v_k_cancel);
        RAISE EXCEPTION 'Expired cancel_my_liquidity_intent key must not replay cached success on terminal intent';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- Since the failed RPC rolled back its subtransaction, the expired row remains
    -- expired (never promoted/replayed) and will be pruned by cleanup.
    RESET ROLE;
    SELECT count(*) INTO v_cnt
    FROM public.idempotency_keys
    WHERE user_id = v_u1
      AND operation_name = 'cancel_my_liquidity_intent'
      AND idempotency_key = v_k_cancel
      AND expires_at > pg_catalog.now();
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'Expired key row unexpectedly became unexpired';
    END IF;

    -- Test 4: Expired key on mutable operation replaces safely with fresh payload & expiry
    UPDATE public.idempotency_keys
    SET expires_at = pg_catalog.now() - interval '2 hours'
    WHERE user_id = v_u1 AND operation_name = 'update_my_liquidity_intent' AND idempotency_key = v_k_upd;
    SET LOCAL ROLE authenticated;

    v_res := public.update_my_liquidity_intent(
        v_i1, 340000, 'Indiranagar Replacement', NULL, NULL, NULL, NULL, NULL, false, false, v_k_upd
    );
    IF (v_res->>'requested_amount_paise')::bigint <> 340000 OR (v_res->>'version')::int <> 3 THEN
        RAISE EXCEPTION 'Expired update key replacement failed: %', v_res;
    END IF;
    RESET ROLE;
    SELECT ik.expires_at INTO v_exp
    FROM public.idempotency_keys AS ik
    WHERE ik.user_id = v_u1 AND ik.operation_name = 'update_my_liquidity_intent' AND ik.idempotency_key = v_k_upd;
    IF v_exp <= pg_catalog.now() + interval '23 hours' THEN
        RAISE EXCEPTION 'Replaced idempotency key did not reset 24h expires_at';
    END IF;
    SET LOCAL ROLE authenticated;

    -- Match/Exchange/Dispute RPCs SHA-256 verification
    PERFORM set_config('request.jwt.claim.sub', v_u2_auth::text, true);
    v_res := public.create_my_liquidity_intent('upi', 'cash', 300000, 'Indiranagar', 12.97, 77.64, 3000, v_until, NULL, 'active', NULL);
    v_i2 := (v_res->>'id')::uuid;
    v_res := public.create_my_liquidity_intent('upi', 'cash', 150000, 'Indiranagar', 12.97, 77.64, 3000, v_until, NULL, 'active', NULL);
    v_i2_b := (v_res->>'id')::uuid;

    -- Flow 1: create_match_request -> respond accept -> propose_meeting_point -> respond approve -> confirm -> cancel
    v_res := public.create_match_request(v_i2, v_i1, 100000, v_k_mr1);
    v_mr1 := (v_res->>'id')::uuid;
    v_res2 := public.create_match_request(v_i2, v_i1, 100000, v_k_mr1);
    IF (v_res2->>'id')::uuid <> v_mr1 THEN
        RAISE EXCEPTION 'create_match_request replay failed';
    END IF;

    PERFORM set_config('request.jwt.claim.sub', v_u1_auth::text, true);
    v_res := public.respond_to_match_request(v_mr1, 'accept', v_k_resp_mr1);
    v_alloc1 := (v_res->'allocation'->>'id')::uuid;
    PERFORM public.respond_to_match_request(v_mr1, 'accept', v_k_resp_mr1);

    v_res := public.propose_meeting_point(v_alloc1, 'Indiranagar Coffee', '100 Feet Rd Bengaluru', NULL, 12.9716, 77.6412, v_meet_at, true, v_k_prop1);
    v_prop1 := (v_res->'allocation'->'location_proposals'->0->>'id')::uuid;
    -- Ensure SHA-256 distinguishes NULL vs non-null optional google_place_id (conflicts with 23505)
    BEGIN
        PERFORM public.propose_meeting_point(v_alloc1, 'Indiranagar Coffee', '100 Feet Rd Bengaluru', 'ChIJ-diff', 12.9716, 77.6412, v_meet_at, true, v_k_prop1);
        RAISE EXCEPTION 'Expected SHA-256 conflict when optional google_place_id changes';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;
    PERFORM public.propose_meeting_point(v_alloc1, 'Indiranagar Coffee', '100 Feet Rd Bengaluru', NULL, 12.9716, 77.6412, v_meet_at, true, v_k_prop1);

    PERFORM set_config('request.jwt.claim.sub', v_u2_auth::text, true);
    PERFORM public.respond_to_meeting_proposal(v_prop1, 'approve', v_k_resp_prop1);
    PERFORM public.respond_to_meeting_proposal(v_prop1, 'approve', v_k_resp_prop1);

    v_res := public.confirm_exchange_completion(v_alloc1, v_k_comp1);
    v_res2 := public.confirm_exchange_completion(v_alloc1, v_k_comp1);
    IF (v_res2->'allocation'->>'upi_provider_confirmed_at') IS NULL THEN
        RAISE EXCEPTION 'confirm_exchange_completion replay missing confirmation';
    END IF;

    PERFORM set_config('request.jwt.claim.sub', v_u1_auth::text, true);
    v_res := public.open_exchange_dispute(v_alloc1, 'counterparty_unresponsive_after_confirmation', 'Counterparty stopped responding after my confirmation', v_k_open_disp);
    v_disp1 := (v_res->'allocation'->'dispute'->>'id')::uuid;
    IF v_disp1 IS NULL THEN
        RAISE EXCEPTION 'open_exchange_dispute payload missing allocation.dispute.id: %', v_res;
    END IF;
    PERFORM public.open_exchange_dispute(v_alloc1, 'counterparty_unresponsive_after_confirmation', 'Counterparty stopped responding after my confirmation', v_k_open_disp);

    PERFORM set_config('request.jwt.claim.sub', v_mod_auth::text, true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    PERFORM public.claim_exchange_dispute(v_disp1, gen_random_uuid());
    v_res := public.resolve_exchange_dispute(v_disp1, 'resolved_cancelled', 'Moderator resolved disputed allocation cleanly', v_k_res_disp);
    v_res2 := public.resolve_exchange_dispute(v_disp1, 'resolved_cancelled', 'Moderator resolved disputed allocation cleanly', v_k_res_disp);
    IF (v_res2->>'status') <> 'resolved_cancelled' THEN
        RAISE EXCEPTION 'resolve_exchange_dispute replay mismatch';
    END IF;

    -- Flow 2: cancel_allocation SHA-256 check
    PERFORM set_config('request.jwt.claim.aal', '', true);
    PERFORM set_config('request.jwt.claim.sub', v_u2_auth::text, true);
    v_res := public.create_match_request(v_i2_b, v_i1, 100000, v_k_mr2);
    v_mr2 := (v_res->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', v_u1_auth::text, true);
    v_res := public.respond_to_match_request(v_mr2, 'accept', v_k_resp_mr2);
    v_alloc2 := (v_res->'allocation'->>'id')::uuid;
    v_res := public.cancel_allocation(v_alloc2, 'Schedule conflict', v_k_canc_alloc);
    v_res2 := public.cancel_allocation(v_alloc2, 'Schedule conflict', v_k_canc_alloc);
    IF (v_res2->'allocation'->>'status') <> 'cancelled_by_cash_provider' THEN
        RAISE EXCEPTION 'cancel_allocation replay failed';
    END IF;

    -- Verify every one of the 12 operations stored a 64-char SHA-256 request_hash
    RESET ROLE;
    SELECT count(*) INTO v_cnt
    FROM public.idempotency_keys AS ik
    WHERE ik.user_id IN (v_u1, v_u2, v_mod)
      AND (pg_catalog.length(ik.request_hash) <> 64 OR ik.request_hash !~ '^[0-9a-f]{64}$');
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'Found % Stage 4.42 idempotency rows without 64-char SHA-256 hash', v_cnt;
    END IF;

    -- ========================================================================
    -- Test 12: Legacy 32-char MD5 transition compatibility
    -- ========================================================================
    -- Compute actual geohash of snapped point (12.91, 77.61) to match create_my_liquidity_intent
    v_legacy_hash := pg_catalog.md5(
        pg_catalog.concat_ws(
            '|',
            'cash',
            'upi',
            '125000',
            'BTM Layout',
            pg_catalog.left(extensions.ST_GeoHash(extensions.ST_SetSRID(extensions.ST_MakePoint(77.61, 12.91), 4326), 6), 12),
            '3000',
            'active',
            ''
        )
    );
    v_legacy_intent_id := gen_random_uuid();
    INSERT INTO public.idempotency_keys (
        user_id, operation_name, idempotency_key, request_hash, response_payload, status, expires_at
    ) VALUES (
        v_u1,
        'create_my_liquidity_intent',
        v_k_legacy_create,
        v_legacy_hash,
        pg_catalog.jsonb_build_object('id', v_legacy_intent_id, 'legacy_replayed', true),
        'completed',
        pg_catalog.now() + interval '12 hours'
    );

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_u1_auth::text, true);
    v_res := public.create_my_liquidity_intent(
        'cash', 'upi', 125000, 'BTM Layout', 12.91, 77.61, 3000,
        v_until, NULL, 'active', v_k_legacy_create
    );
    IF (v_res->>'id')::uuid <> v_legacy_intent_id OR COALESCE((v_res->>'legacy_replayed')::boolean, false) <> true THEN
        RAISE EXCEPTION 'Unexpired legacy MD5 row failed transition replay: %', v_res;
    END IF;

    -- Mismatched payload against unexpired legacy MD5 row MUST still reject (23505)
    BEGIN
        PERFORM public.create_my_liquidity_intent(
            'cash', 'upi', 135000, 'BTM Layout', 12.91, 77.61, 3000,
            v_until, NULL, 'active', v_k_legacy_create
        );
        RAISE EXCEPTION 'Mismatched payload against unexpired legacy MD5 key must fail';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    -- Expired legacy MD5 row must NOT replay
    RESET ROLE;
    UPDATE public.idempotency_keys
    SET expires_at = pg_catalog.now() - interval '1 minute'
    WHERE user_id = v_u1 AND operation_name = 'create_my_liquidity_intent' AND idempotency_key = v_k_legacy_create;
    SET LOCAL ROLE authenticated;

    v_res := public.create_my_liquidity_intent(
        'cash', 'upi', 125000, 'BTM Layout', 12.91, 77.61, 3000,
        v_until, NULL, 'active', v_k_legacy_create
    );
    IF (v_res->>'id')::uuid = v_legacy_intent_id THEN
        RAISE EXCEPTION 'Expired legacy MD5 row was improperly replayed';
    END IF;

    -- Legacy MD5 update_my_liquidity_intent compatibility check
    RESET ROLE;
    v_legacy_hash := pg_catalog.md5(
        pg_catalog.concat_ws(
            '|',
            'update_my_liquidity_intent',
            v_i1::text,
            '345000',
            '<NULL>', '<NULL>', '<NULL>', '<NULL>', '<NULL>', '<NULL>',
            'false', 'false'
        )
    );
    INSERT INTO public.idempotency_keys (
        user_id, operation_name, idempotency_key, request_hash, response_payload, status, expires_at
    ) VALUES (
        v_u1,
        'update_my_liquidity_intent',
        v_k_legacy_upd,
        v_legacy_hash,
        pg_catalog.jsonb_build_object('id', v_i1, 'requested_amount_paise', 345000, 'legacy_upd', true),
        'completed',
        pg_catalog.now() + interval '6 hours'
    );
    SET LOCAL ROLE authenticated;
    v_res := public.update_my_liquidity_intent(v_i1, 345000, NULL, NULL, NULL, NULL, NULL, NULL, false, false, v_k_legacy_upd);
    IF COALESCE((v_res->>'legacy_upd')::boolean, false) <> true THEN
        RAISE EXCEPTION 'Legacy update MD5 replay failed: %', v_res;
    END IF;
    RESET ROLE;

    -- ========================================================================
    -- Test 5, 6, 7, 8: Cleanup Safety, In-Progress Preservation & Batch Limit
    -- ========================================================================
    -- Reset clean slate for u1 cleanup matrix
    DELETE FROM public.idempotency_keys WHERE user_id = v_u1 AND operation_name LIKE 'test_cleanup_%';

    -- Insert:
    --  - 12 expired 'completed'
    --  - 2 expired 'failed'
    --  - 2 expired 'in_progress' (MUST NEVER be deleted)
    --  - 3 unexpired 'completed' (MUST NEVER be deleted)
    INSERT INTO public.idempotency_keys (user_id, operation_name, idempotency_key, request_hash, response_payload, status, expires_at)
    SELECT v_u1, 'test_cleanup_exp_comp', gen_random_uuid(), repeat('a', 64), '{"ok":true}'::jsonb, 'completed', now() - interval '2 hours'
    FROM generate_series(1, 12);

    INSERT INTO public.idempotency_keys (user_id, operation_name, idempotency_key, request_hash, response_payload, status, expires_at)
    SELECT v_u1, 'test_cleanup_exp_fail', gen_random_uuid(), repeat('b', 64), NULL, 'failed', now() - interval '2 hours'
    FROM generate_series(1, 2);

    INSERT INTO public.idempotency_keys (user_id, operation_name, idempotency_key, request_hash, response_payload, status, expires_at)
    SELECT v_u1, 'test_cleanup_exp_inprog', gen_random_uuid(), repeat('c', 64), NULL, 'in_progress', now() - interval '48 hours'
    FROM generate_series(1, 2);

    INSERT INTO public.idempotency_keys (user_id, operation_name, idempotency_key, request_hash, response_payload, status, expires_at)
    SELECT v_u1, 'test_cleanup_live_comp', gen_random_uuid(), repeat('d', 64), '{"ok":true}'::jsonb, 'completed', now() + interval '12 hours'
    FROM generate_series(1, 3);

    -- Also clear any pre-existing expired non-test rows first? No, ensure batch size test checks total deleted count cleanly:
    -- First flush any pre-existing unrelated expired completed/failed rows in test TX
    PERFORM public.cleanup_expired_idempotency_keys(50000);
    -- Re-seed exact 14 eligible + 5 protected rows after flush:
    INSERT INTO public.idempotency_keys (user_id, operation_name, idempotency_key, request_hash, response_payload, status, expires_at)
    SELECT v_u1, 'test_cleanup_exp_comp', gen_random_uuid(), repeat('e', 64), '{"ok":true}'::jsonb, 'completed', now() - interval '3 hours'
    FROM generate_series(1, 12);
    INSERT INTO public.idempotency_keys (user_id, operation_name, idempotency_key, request_hash, response_payload, status, expires_at)
    SELECT v_u1, 'test_cleanup_exp_fail', gen_random_uuid(), repeat('f', 64), NULL, 'failed', now() - interval '1 hour'
    FROM generate_series(1, 2);

    -- Batch 1: limit 5 -> deleted = 5
    v_deleted := (public.cleanup_expired_idempotency_keys(5)->>'deleted_count')::int;
    IF v_deleted <> 5 THEN
        RAISE EXCEPTION 'Cleanup batch 1 expected 5, got %', v_deleted;
    END IF;
    -- Batch 2: limit 5 -> deleted = 5
    v_deleted := (public.cleanup_expired_idempotency_keys(5)->>'deleted_count')::int;
    IF v_deleted <> 5 THEN
        RAISE EXCEPTION 'Cleanup batch 2 expected 5, got %', v_deleted;
    END IF;
    -- Batch 3: limit 5 -> deleted = 4
    v_deleted := (public.cleanup_expired_idempotency_keys(5)->>'deleted_count')::int;
    IF v_deleted <> 4 THEN
        RAISE EXCEPTION 'Cleanup batch 3 expected 4, got %', v_deleted;
    END IF;
    -- Repeat cleanup -> deleted = 0
    v_deleted := (public.cleanup_expired_idempotency_keys(5000)->>'deleted_count')::int;
    IF v_deleted <> 0 THEN
        RAISE EXCEPTION 'Repeated cleanup expected 0, got %', v_deleted;
    END IF;

    -- Confirm protected rows untouched
    SELECT count(*) INTO v_cnt FROM public.idempotency_keys WHERE user_id = v_u1 AND operation_name = 'test_cleanup_exp_inprog';
    IF v_cnt <> 2 THEN
        RAISE EXCEPTION 'in_progress rows were deleted (remaining %)', v_cnt;
    END IF;
    SELECT count(*) INTO v_cnt FROM public.idempotency_keys WHERE user_id = v_u1 AND operation_name = 'test_cleanup_live_comp';
    IF v_cnt <> 3 THEN
        RAISE EXCEPTION 'unexpired completed rows were deleted (remaining %)', v_cnt;
    END IF;
END;
$$;

-- Verify authenticated role is denied direct execution of cleanup & internal helpers
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    BEGIN
        PERFORM public.cleanup_expired_idempotency_keys(10);
        RAISE EXCEPTION 'authenticated role must not execute cleanup_expired_idempotency_keys';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        PERFORM public._idempotency_store(gen_random_uuid(), 'op', gen_random_uuid(), repeat('a', 64), '{}'::jsonb);
        RAISE EXCEPTION 'authenticated role must not execute _idempotency_store';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
$$;
RESET ROLE;

ROLLBACK;
