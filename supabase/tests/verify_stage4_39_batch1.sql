-- Stage 4.39 Batch 1 — Backend Lifecycle & Database Security Regression Tests
-- Covers F-01 (report evidence cap/structure, interaction context, duplicate &
-- rate-limit protection, user_blocks active-user RLS), F-06 (idempotent pg_cron
-- scheduling), F-07 (completed intent transitions preserving reservations and
-- completed amounts), and F-09 (request-scoped match_allocations idempotency).
-- Executes inside a rolled-back transaction against local Supabase Postgres.

BEGIN;

-- ============================================================================
-- 1. Static Privilege, Constraint, Policy & Function Hardening Checks
-- ============================================================================
DO $$
DECLARE
    v_bad_fn_cnt INT;
    v_anon_exec_cnt INT;
    v_block_policy TEXT;
    v_global_idem_cnt INT;
    v_scoped_idx_cnt INT;
    v_cron_cnt INT;
BEGIN
    SELECT count(*) INTO v_bad_fn_cnt
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
          'submit_user_report',
          'update_my_liquidity_intent',
          'pause_my_liquidity_intent'
      )
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );
    IF v_bad_fn_cnt <> 0 THEN
        RAISE EXCEPTION 'Found % Batch 1 SECURITY DEFINER functions with unsafe search_path', v_bad_fn_cnt;
    END IF;

    SELECT count(*) INTO v_anon_exec_cnt
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name IN (
          'submit_user_report',
          'update_my_liquidity_intent',
          'pause_my_liquidity_intent'
      )
      AND grantee IN ('PUBLIC', 'anon');
    IF v_anon_exec_cnt <> 0 THEN
        RAISE EXCEPTION 'Found % unexpected anon/PUBLIC EXECUTE grants on Batch 1 RPCs', v_anon_exec_cnt;
    END IF;

    SELECT with_check INTO v_block_policy
    FROM pg_catalog.pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'user_blocks'
      AND policyname = 'user_blocks_insert_blocker';
    IF v_block_policy IS NULL OR v_block_policy NOT LIKE '%is_active_platform_user%' THEN
        RAISE EXCEPTION 'user_blocks_insert_blocker policy missing is_active_platform_user(): %', v_block_policy;
    END IF;

    -- Verify global single-column UNIQUE constraint on match_allocations(idempotency_key) is gone
    SELECT count(*) INTO v_global_idem_cnt
    FROM pg_catalog.pg_constraint AS c
    JOIN pg_catalog.pg_class AS t ON t.oid = c.conrelid
    JOIN pg_catalog.pg_namespace AS n ON n.oid = t.relnamespace
    WHERE n.nspname = 'public'
      AND t.relname = 'match_allocations'
      AND c.contype = 'u'
      AND pg_catalog.array_length(c.conkey, 1) = 1
      AND EXISTS (
          SELECT 1
          FROM pg_catalog.pg_attribute AS a
          WHERE a.attrelid = t.oid
            AND a.attnum = c.conkey[1]
            AND a.attname = 'idempotency_key'
      );
    IF v_global_idem_cnt <> 0 THEN
        RAISE EXCEPTION 'Global single-column UNIQUE on match_allocations(idempotency_key) still present';
    END IF;

    SELECT count(*) INTO v_scoped_idx_cnt
    FROM pg_catalog.pg_indexes
    WHERE schemaname = 'public'
      AND tablename = 'match_allocations'
      AND indexname = 'uq_match_allocations_request_idempotency';
    IF v_scoped_idx_cnt <> 1 THEN
        RAISE EXCEPTION 'Missing uq_match_allocations_request_idempotency index';
    END IF;

    -- F-06: Repeated execution of the idempotent pg_cron scheduling block
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'pg_cron') THEN
        IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'lex_expire_stale_lifecycle_records') THEN
            PERFORM cron.schedule(
                'lex_expire_stale_lifecycle_records',
                '* * * * *',
                $cron$SELECT public.expire_stale_lifecycle_records();$cron$
            );
        END IF;
        IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'lex_expire_stale_lifecycle_records') THEN
            PERFORM cron.schedule(
                'lex_expire_stale_lifecycle_records',
                '* * * * *',
                $cron$SELECT public.expire_stale_lifecycle_records();$cron$
            );
        END IF;

        SELECT count(*) INTO v_cron_cnt
        FROM cron.job
        WHERE jobname = 'lex_expire_stale_lifecycle_records'
          AND active = true;
        IF v_cron_cnt <> 1 THEN
            RAISE EXCEPTION 'Expected exactly 1 active lex_expire_stale_lifecycle_records cron job, got %', v_cron_cnt;
        END IF;
    END IF;
END;
$$;

-- ============================================================================
-- 2. Seed Synthetic Test Users & Fixtures
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
('bbbb1111-1111-4111-8111-111111111111','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919391000001',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('bbbb2222-2222-4222-8222-222222222222','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919391000002',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('bbbb3333-3333-4333-8333-333333333333','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919391000003',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('bbbb4444-4444-4444-8444-444444444444','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919391000004',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_u1 UUID;
    v_u2 UUID;
    v_u3 UUID;
    v_u4 UUID;
    v_pub_u2 TEXT;
    v_prov JSONB;
    v_i1_shrink UUID;
    v_i1_paused_shrink UUID;
    v_i1_with_reserve UUID;
    v_i2_upi UUID;
    v_i3_upi UUID;
    v_i4_cash UUID;
    v_mr_1 UUID;
    v_mr_2 UUID;
    v_mr_3 UUID;
    v_mr_4 UUID;
    v_mr_5 UUID;
    v_mr_6 UUID;
    v_mr_res UUID;
    v_mr_shared_idem_a UUID;
    v_mr_shared_idem_b UUID;
    v_alloc_1 UUID;
    v_alloc_2 UUID;
    v_alloc_3 UUID;
    v_alloc_4 UUID;
    v_alloc_5 UUID;
    v_alloc_6 UUID;
    v_alloc_res UUID;
    v_alloc_shared_a UUID;
    v_alloc_shared_b UUID;
    v_shared_idem UUID := '12345678-1234-4123-8123-123456789012';
    v_meet_at TIMESTAMPTZ := now() + interval '2 hours';
    v_prop_id UUID;
    v_res JSONB;
    v_intent_row public.liquidity_intents%ROWTYPE;
    v_alloc_row public.match_allocations%ROWTYPE;
    v_audit_bytes TEXT;
    v_idx INT;
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    -- Provision 4 users
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    v_u1 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('BatchOneU1', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    v_prov := public.provision_user();
    v_u2 := (v_prov->>'platform_user_id')::uuid;
    v_pub_u2 := v_prov->>'public_id';
    PERFORM public.update_my_profile('BatchOneU2', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'bbbb3333-3333-4333-8333-333333333333', true);
    v_u3 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('BatchOneU3', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'bbbb4444-4444-4444-8444-444444444444', true);
    v_u4 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('BatchOneU4', 'Bengaluru', 'en', NULL, true, true);

    -- ========================================================================
    -- A. F-09: Two Distinct Match Requests Accepted Using the Same Idempotency UUID
    -- ========================================================================
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    v_i1_shrink := (public.create_my_liquidity_intent('cash', 'upi', 500000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_i1_paused_shrink := (public.create_my_liquidity_intent('cash', 'upi', 400000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_i1_with_reserve := (public.create_my_liquidity_intent('cash', 'upi', 500000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    v_i2_upi := (public.create_my_liquidity_intent('upi', 'cash', 1200000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'bbbb3333-3333-4333-8333-333333333333', true);
    v_i3_upi := (public.create_my_liquidity_intent('upi', 'cash', 500000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'bbbb4444-4444-4444-8444-444444444444', true);
    v_i4_cash := (public.create_my_liquidity_intent('cash', 'upi', 500000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    -- Pair A: U1 accepts U2's request using v_shared_idem
    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    v_mr_shared_idem_a := (public.create_match_request(v_i2_upi, v_i1_with_reserve, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    v_alloc_shared_a := ((public.respond_to_match_request(v_mr_shared_idem_a, 'accept', v_shared_idem)->'allocation')->>'id')::uuid;

    -- Pair B: U4 accepts U3's request using the SAME v_shared_idem UUID (must succeed!)
    PERFORM set_config('request.jwt.claim.sub', 'bbbb3333-3333-4333-8333-333333333333', true);
    v_mr_shared_idem_b := (public.create_match_request(v_i3_upi, v_i4_cash, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb4444-4444-4444-8444-444444444444', true);
    v_alloc_shared_b := ((public.respond_to_match_request(v_mr_shared_idem_b, 'accept', v_shared_idem)->'allocation')->>'id')::uuid;

    IF v_alloc_shared_a IS NULL OR v_alloc_shared_b IS NULL OR v_alloc_shared_a = v_alloc_shared_b THEN
        RAISE EXCEPTION 'F-09 failed: expected two distinct allocations for same idempotency UUID';
    END IF;

    -- ========================================================================
    -- B. F-07: Completed Intent Status Transitions & Capacity Preservation
    -- ========================================================================
    -- 1) Complete 200k on v_i1_shrink (500k total -> 300k remaining, partially_allocated)
    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    v_mr_1 := (public.create_match_request(v_i2_upi, v_i1_shrink, 200000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    v_alloc_1 := ((public.respond_to_match_request(v_mr_1, 'accept')->'allocation')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_1, 'Metro Gate', 'CMH Road, Indiranagar', NULL, 12.9784, 77.6387, v_meet_at, true);
    v_prop_id := ((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');
    PERFORM public.confirm_exchange_completion(v_alloc_1);
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    PERFORM public.confirm_exchange_completion(v_alloc_1);

    -- Shrink requested_amount_paise down to 200000 (completed=200k, reserved=0) -> MUST become 'completed'
    v_res := public.update_my_liquidity_intent(v_i1_shrink, 200000);
    IF (v_res->>'status') <> 'completed'
       OR (v_res->>'completed_amount_paise')::bigint <> 200000
       OR (v_res->>'reserved_amount_paise')::bigint <> 0
       OR (v_res->>'remaining_amount_paise')::bigint <> 0 THEN
        RAISE EXCEPTION 'F-07 failed on update_my_liquidity_intent -> completed: %', v_res;
    END IF;

    -- 2) Complete 150k on v_i1_paused_shrink (400k total), pause it, shrink to 150k -> MUST become 'completed'
    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    v_mr_2 := (public.create_match_request(v_i2_upi, v_i1_paused_shrink, 150000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    v_alloc_2 := ((public.respond_to_match_request(v_mr_2, 'accept')->'allocation')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_2, 'Metro Gate', 'CMH Road, Indiranagar', NULL, 12.9784, 77.6387, v_meet_at, true);
    v_prop_id := ((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');
    PERFORM public.confirm_exchange_completion(v_alloc_2);
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    PERFORM public.confirm_exchange_completion(v_alloc_2);

    PERFORM public.pause_my_liquidity_intent(v_i1_paused_shrink, true);
    v_res := public.update_my_liquidity_intent(v_i1_paused_shrink, 150000);
    IF (v_res->>'status') <> 'completed'
       OR (v_res->>'completed_amount_paise')::bigint <> 150000 THEN
        RAISE EXCEPTION 'F-07 failed on paused intent update -> completed: %', v_res;
    END IF;

    -- 3) Test pause_my_liquidity_intent(..., false) directly on a paused 100%-completed intent
    RESET ROLE;
    UPDATE public.liquidity_intents
    SET status = 'paused'
    WHERE id = v_i1_paused_shrink;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    v_res := public.pause_my_liquidity_intent(v_i1_paused_shrink, false);
    IF (v_res->>'status') <> 'completed'
       OR (v_res->>'completed_amount_paise')::bigint <> 150000 THEN
        RAISE EXCEPTION 'F-07 failed on pause_my_liquidity_intent resume -> completed: %', v_res;
    END IF;

    -- 4) Active reservation (100k) + completed (100k) shrunk to 200k MUST stay 'fully_allocated' (preserve reservation!)
    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    v_mr_res := (public.create_match_request(v_i2_upi, v_i1_with_reserve, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    v_alloc_res := ((public.respond_to_match_request(v_mr_res, 'accept')->'allocation')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_res, 'Metro Gate', 'CMH Road, Indiranagar', NULL, 12.9784, 77.6387, v_meet_at, true);
    v_prop_id := ((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');
    PERFORM public.confirm_exchange_completion(v_alloc_res);
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    PERFORM public.confirm_exchange_completion(v_alloc_res);

    -- Now v_i1_with_reserve has reserved=100k (v_alloc_shared_a) and completed=100k (v_alloc_res)
    v_res := public.update_my_liquidity_intent(v_i1_with_reserve, 200000);
    IF (v_res->>'status') <> 'fully_allocated'
       OR (v_res->>'reserved_amount_paise')::bigint <> 100000
       OR (v_res->>'completed_amount_paise')::bigint <> 100000 THEN
        RAISE EXCEPTION 'F-07 failed: intent with active reservation must stay fully_allocated: %', v_res;
    END IF;

    -- ========================================================================
    -- C. F-01: Report Security, Evidence Cap/Structure, Duplicates, Rate Limit
    --          & Suspended User `user_blocks` Check
    -- ========================================================================
    -- Create a fresh intent for U1 to back 4 more allocations (total 6 distinct allocations)
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    v_i1_shrink := (public.create_my_liquidity_intent('cash', 'upi', 600000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    -- Accept 4 separate allocations for rate-limit testing (plus v_alloc_1 & v_alloc_2 = 6 total)
    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    v_mr_3 := (public.create_match_request(v_i2_upi, v_i1_shrink, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    v_alloc_3 := ((public.respond_to_match_request(v_mr_3, 'accept')->'allocation')->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    v_mr_4 := (public.create_match_request(v_i2_upi, v_i1_shrink, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    v_alloc_4 := ((public.respond_to_match_request(v_mr_4, 'accept')->'allocation')->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    v_mr_5 := (public.create_match_request(v_i2_upi, v_i1_shrink, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    v_alloc_5 := ((public.respond_to_match_request(v_mr_5, 'accept')->'allocation')->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'bbbb2222-2222-4222-8222-222222222222', true);
    v_mr_6 := (public.create_match_request(v_i2_upi, v_i1_shrink, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);
    v_alloc_6 := ((public.respond_to_match_request(v_mr_6, 'accept')->'allocation')->>'id')::uuid;

    -- C0. Direct authenticated call to legacy submit_user_report denied (SEC-DB-01)
    BEGIN
        PERFORM public.submit_user_report(
            v_u2, 'other', 'Direct legacy RPC call must fail.',
            v_alloc_1, NULL, '{}'::jsonb
        );
        RAISE EXCEPTION 'F-01 failed: authenticated directly executed legacy submit_user_report';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- C1. Missing interaction context (stranger/no allocation or conversation) rejected
    BEGIN
        PERFORM public.submit_counterparty_report(
            v_pub_u2, 'other', 'Report without allocation or conversation reference.',
            NULL, NULL, '{"note":"test"}'::jsonb
        );
        RAISE EXCEPTION 'F-01 failed: report without interaction context was allowed';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%INTERACTION_CONTEXT_REQUIRED%' THEN
            RAISE EXCEPTION 'Unexpected error for missing interaction context: %', SQLERRM;
        END IF;
    END;

    -- C2. Oversized evidence JSONB (> 4096 bytes) rejected
    BEGIN
        PERFORM public.submit_counterparty_report(
            v_pub_u2, 'no_show', 'Oversized evidence payload test.',
            v_alloc_1, NULL,
            jsonb_build_object(
                'k1', repeat('a', 250), 'k2', repeat('b', 250), 'k3', repeat('c', 250),
                'k4', repeat('d', 250), 'k5', repeat('e', 250), 'k6', repeat('f', 250),
                'k7', repeat('g', 250), 'k8', repeat('h', 250), 'k9', repeat('i', 250),
                'k10', repeat('j', 250), 'k11', repeat('k', 250), 'k12', repeat('l', 250),
                'k13', repeat('m', 250), 'k14', repeat('n', 250), 'k15', repeat('o', 250),
                'k16', repeat('p', 250)
            ) || jsonb_build_object('k17', repeat('q', 250))
        );
        RAISE EXCEPTION 'F-01 failed: >4096 byte evidence payload was allowed';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%INVALID_EVIDENCE_PAYLOAD%' THEN
            RAISE EXCEPTION 'Unexpected error for oversized evidence: %', SQLERRM;
        END IF;
    END;

    -- C3. Nested object in evidence rejected
    BEGIN
        PERFORM public.submit_counterparty_report(
            v_pub_u2, 'no_show', 'Nested object evidence test.',
            v_alloc_1, NULL, '{"nested":{"a":1}}'::jsonb
        );
        RAISE EXCEPTION 'F-01 failed: nested object evidence was allowed';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- C4. Oversized string value (> 256 chars) rejected
    BEGIN
        PERFORM public.submit_counterparty_report(
            v_pub_u2, 'no_show', 'Long string evidence test.',
            v_alloc_1, NULL, jsonb_build_object('note', repeat('x', 257))
        );
        RAISE EXCEPTION 'F-01 failed: >256 char evidence string was allowed';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- C5. Array with nested object rejected
    BEGIN
        PERFORM public.submit_counterparty_report(
            v_pub_u2, 'no_show', 'Nested object in array evidence test.',
            v_alloc_1, NULL, '{"refs":[{"id":"1"}]}'::jsonb
        );
        RAISE EXCEPTION 'F-01 failed: array with nested object was allowed';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- C6. Valid report #1 succeeds and logs evidence_bytes in audit_logs
    v_res := public.submit_counterparty_report(
        v_pub_u2, 'no_show', 'Valid report submission with bounded evidence.',
        v_alloc_1, NULL, '{"note":"no show at gate","refs":["m1"]}'::jsonb
    );
    IF (v_res->>'status') <> 'submitted' THEN
        RAISE EXCEPTION 'Valid report failed: %', v_res;
    END IF;

    RESET ROLE;
    SELECT metadata_jsonb->>'evidence_bytes' INTO v_audit_bytes
    FROM public.audit_logs
    WHERE action = 'user_report.submitted' AND target_id = (v_res->>'id')::uuid;
    IF v_audit_bytes IS NULL OR v_audit_bytes::int <= 0 OR v_audit_bytes::int > 4096 THEN
        RAISE EXCEPTION 'Expected bounded evidence_bytes in audit_logs, got %', v_audit_bytes;
    END IF;

    -- Verify per-reporter advisory lock is held in pg_locks for concurrency-safe rate limiting
    IF NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_locks AS l
        WHERE l.locktype = 'advisory'
          AND l.pid = pg_catalog.pg_backend_pid()
          AND l.granted = true
          AND ((l.classid::bigint << 32) | (l.objid::bigint & 4294967295))
              = pg_catalog.hashtextextended('submit_user_report:' || v_u1::text, 0)
    ) THEN
        RAISE EXCEPTION 'F-01 failed: per-reporter advisory lock was not acquired by submit_user_report';
    END IF;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb1111-1111-4111-8111-111111111111', true);

    -- C7. Duplicate open report on same interaction (v_alloc_1) rejected
    BEGIN
        PERFORM public.submit_counterparty_report(
            v_pub_u2, 'harassment', 'Duplicate open report on same allocation.',
            v_alloc_1, NULL, '{"note":"dup"}'::jsonb
        );
        RAISE EXCEPTION 'F-01 failed: duplicate open report was allowed';
    EXCEPTION WHEN unique_violation THEN
        IF SQLERRM NOT LIKE '%DUPLICATE_OPEN_REPORT%' THEN
            RAISE EXCEPTION 'Unexpected error for duplicate report: %', SQLERRM;
        END IF;
    END;

    -- C8. Submit 4 more reports across distinct allocations (reaching 5/hour cap), 6th MUST fail
    PERFORM public.submit_counterparty_report(v_pub_u2, 'no_show', 'Rate test report two.', v_alloc_2, NULL, '{}'::jsonb);
    PERFORM public.submit_counterparty_report(v_pub_u2, 'no_show', 'Rate test report three.', v_alloc_3, NULL, '{}'::jsonb);
    PERFORM public.submit_counterparty_report(v_pub_u2, 'no_show', 'Rate test report four.', v_alloc_4, NULL, '{}'::jsonb);
    PERFORM public.submit_counterparty_report(v_pub_u2, 'no_show', 'Rate test report five.', v_alloc_5, NULL, '{}'::jsonb);

    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_u2, 'no_show', 'Rate test report six should fail.', v_alloc_6, NULL, '{}'::jsonb);
        RAISE EXCEPTION 'F-01 failed: 6th report within 1 hour bypassed rate limit';
    EXCEPTION WHEN program_limit_exceeded THEN
        IF SQLERRM NOT LIKE '%REPORT_RATE_LIMITED%' THEN
            RAISE EXCEPTION 'Unexpected error for report rate limit: %', SQLERRM;
        END IF;
    END;

    -- C9. Suspended user cannot insert directly into public.user_blocks OR execute block_counterparty
    RESET ROLE;
    UPDATE public.platform_users SET account_status = 'suspended' WHERE id = v_u3;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'bbbb3333-3333-4333-8333-333333333333', true);
    BEGIN
        INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id, reason)
        VALUES (v_u3, v_u2, 'Suspended user attempt');
        RAISE EXCEPTION 'F-01 failed: suspended user inserted into user_blocks';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM public.block_counterparty(v_pub_u2, 'Suspended user RPC attempt', gen_random_uuid());
        RAISE EXCEPTION 'F-01 failed: suspended user blocked counterparty via RPC';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RESET ROLE;
END;
$$;

ROLLBACK;
