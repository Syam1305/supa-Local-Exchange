-- LocalExchange — Stage 4 Day 6-7 Phase 1 SQL Security & Regression Suite
-- Verifies server-derived blocking, unblocking, location-share revocation,
-- caller-only non-oracle flag, counterparty reporting, rate limits, evidence checks,
-- RLS parity, and anti-enumeration guarantees.
-- Runs cleanly inside ONE atomic BEGIN ... ROLLBACK transaction.

BEGIN;

INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
('67000001-0001-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919967000101',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('67000002-0002-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919967000102',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('67000003-0003-4000-8000-000000000003','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919967000103',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('67000004-0004-4000-8000-000000000004','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919967000104',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('67000005-0005-4000-8000-000000000005','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919967000105',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_uid_a CONSTANT UUID := '67000001-0001-4000-8000-000000000001';
    v_uid_b CONSTANT UUID := '67000002-0002-4000-8000-000000000002';
    v_uid_c CONSTANT UUID := '67000003-0003-4000-8000-000000000003';
    v_uid_susp CONSTANT UUID := '67000004-0004-4000-8000-000000000004';
    v_uid_mod CONSTANT UUID := '67000005-0005-4000-8000-000000000005';

    v_pa UUID;
    v_pb UUID;
    v_pc UUID;
    v_psusp UUID;
    v_pmod UUID;

    v_pub_a TEXT;
    v_pub_b TEXT;
    v_pub_c TEXT;
    v_pub_susp TEXT;

    v_ia UUID;
    v_ib UUID;
    v_ia_2 UUID;
    v_ib_2 UUID;
    v_mr_id UUID;
    v_alloc_id UUID;
    v_session_id UUID;
    v_conv_id UUID;
    v_loc_share_id UUID;

    v_blk_idem UUID := gen_random_uuid();
    v_res JSONB;
    v_res_2 JSONB;
    v_cnt INT;
    v_sqlstate TEXT;
    v_sqlstate_2 TEXT;
    v_err_1 TEXT;
    v_err_2 TEXT;
    v_status TEXT;
    v_point_is_null BOOLEAN;
    v_idx_cnt INT;
    v_bad_fn_cnt INT;
    v_anon_cnt INT;
    v_policy_cnt INT;
    v_alloc_extra UUID;
    v_ia_loop UUID;
    v_ib_loop UUID;
    v_mr_loop UUID;
BEGIN
    -- ========================================================================
    -- 1. Catalog, Index, Privilege & Trigger Verification
    -- ========================================================================
    SELECT count(*) INTO v_idx_cnt
    FROM pg_catalog.pg_indexes
    WHERE schemaname = 'public'
      AND indexname IN (
          'idx_user_blocks_blocked_blocker',
          'idx_user_reports_reported_created',
          'idx_user_reports_status_created',
          'idx_user_reports_allocation',
          'idx_user_reports_conversation'
      );
    IF v_idx_cnt <> 5 THEN
        RAISE EXCEPTION 'Expected 5 Day 6-7 indexes, found %', v_idx_cnt;
    END IF;

    SELECT count(*) INTO v_bad_fn_cnt
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
    WHERE (
        (n.nspname = 'public' AND p.proname IN (
            'block_counterparty',
            'unblock_counterparty',
            'get_my_blocked_users',
            'submit_counterparty_report',
            'get_my_submitted_reports',
            '_build_conversation_summary',
            '_build_my_match_request_payload'
        ))
        OR (n.nspname = 'private' AND p.proname = '_on_user_block_inserted_revoke_location')
    )
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );
    IF v_bad_fn_cnt <> 0 THEN
        RAISE EXCEPTION 'Found % Day 6-7 functions without pinned SECURITY DEFINER search_path', v_bad_fn_cnt;
    END IF;

    SELECT count(*) INTO v_anon_cnt
    FROM information_schema.routine_privileges
    WHERE routine_schema IN ('public', 'private')
      AND routine_name IN (
          'block_counterparty',
          'unblock_counterparty',
          'get_my_blocked_users',
          'submit_counterparty_report',
          'get_my_submitted_reports',
          '_on_user_block_inserted_revoke_location'
      )
      AND grantee IN ('PUBLIC', 'anon');
    IF v_anon_cnt <> 0 THEN
        RAISE EXCEPTION 'Found % unexpected PUBLIC/anon grants on Day 6-7 functions', v_anon_cnt;
    END IF;

    IF pg_catalog.has_function_privilege(
        'authenticated',
        'private._on_user_block_inserted_revoke_location()',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'authenticated must not have EXECUTE on private trigger function';
    END IF;

    -- SEC-DB-01 privilege checks: zero client table access on user_blocks & zero direct submit_user_report EXECUTE
    IF pg_catalog.has_table_privilege('public', 'public.user_blocks', 'SELECT')
       OR pg_catalog.has_table_privilege('anon', 'public.user_blocks', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'UPDATE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'DELETE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'TRUNCATE') THEN
        RAISE EXCEPTION 'SEC-DB-01 check failed: direct client privileges remain on public.user_blocks';
    END IF;

    IF NOT pg_catalog.has_table_privilege('service_role', 'public.user_blocks', 'SELECT, INSERT, UPDATE, DELETE') THEN
        RAISE EXCEPTION 'service_role missing expected DML privileges on public.user_blocks';
    END IF;

    IF pg_catalog.has_function_privilege('public', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('anon', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE') THEN
        RAISE EXCEPTION 'SEC-DB-01 check failed: legacy submit_user_report remains executable by client roles';
    END IF;

    IF NOT pg_catalog.has_function_privilege('service_role', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE') THEN
        RAISE EXCEPTION 'service_role missing EXECUTE on public.submit_user_report';
    END IF;

    SELECT count(*) INTO v_policy_cnt
    FROM pg_catalog.pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'user_blocks'
      AND policyname IN ('user_blocks_select_blocker', 'user_blocks_delete_blocker')
      AND qual LIKE '%is_active_platform_user%';
    IF v_policy_cnt <> 2 THEN
        RAISE EXCEPTION 'Expected both user_blocks SELECT and DELETE policies to require is_active_platform_user(), got %', v_policy_cnt;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_trigger AS t
        JOIN pg_catalog.pg_class AS c ON c.oid = t.tgrelid
        JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'user_blocks'
          AND t.tgname = 'trg_user_blocks_revoke_location_shares'
          AND NOT t.tgisinternal
    ) THEN
        RAISE EXCEPTION 'Missing trigger trg_user_blocks_revoke_location_shares on public.user_blocks';
    END IF;

    -- ========================================================================
    -- 2. Unauthorized Anon Execution Denial (42501)
    -- ========================================================================
    SET LOCAL ROLE anon;
    PERFORM set_config('request.jwt.claim.role', 'anon', true);
    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claims', '', true);

    BEGIN
        PERFORM public.block_counterparty('LEX-234567', NULL, NULL);
        RAISE EXCEPTION 'anon unexpectedly called block_counterparty';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    BEGIN
        PERFORM public.unblock_counterparty('LEX-234567');
        RAISE EXCEPTION 'anon unexpectedly called unblock_counterparty';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    BEGIN
        PERFORM public.get_my_blocked_users();
        RAISE EXCEPTION 'anon unexpectedly called get_my_blocked_users';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    BEGIN
        PERFORM public.submit_counterparty_report('LEX-234567', 'other', 'Unauthorized report attempt.', gen_random_uuid(), NULL, '{}'::jsonb);
        RAISE EXCEPTION 'anon unexpectedly called submit_counterparty_report';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    BEGIN
        PERFORM public.get_my_submitted_reports();
        RAISE EXCEPTION 'anon unexpectedly called get_my_submitted_reports';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    -- ========================================================================
    -- 3. Provision Synthetic Users & Interaction Fixtures
    -- ========================================================================
    RESET ROLE;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_res := public.provision_user();
    v_pa := (v_res ->> 'platform_user_id')::uuid;
    v_pub_a := v_res ->> 'public_id';
    PERFORM public.update_my_profile('[D67-TEST] UserA', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_res := public.provision_user();
    v_pb := (v_res ->> 'platform_user_id')::uuid;
    v_pub_b := v_res ->> 'public_id';
    PERFORM public.update_my_profile('[D67-TEST] UserB', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    v_res := public.provision_user();
    v_pc := (v_res ->> 'platform_user_id')::uuid;
    v_pub_c := v_res ->> 'public_id';
    PERFORM public.update_my_profile('[D67-TEST] OutsiderC', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_susp::text, true);
    v_res := public.provision_user();
    v_psusp := (v_res ->> 'platform_user_id')::uuid;
    v_pub_susp := v_res ->> 'public_id';
    PERFORM public.update_my_profile('[D67-TEST] SuspendedD', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_mod::text, true);
    v_pmod := (public.provision_user() ->> 'platform_user_id')::uuid;
    PERFORM public.update_my_profile('[D67-TEST] ModeratorE', 'Bengaluru', 'en', NULL, true, true);

    RESET ROLE;
    UPDATE public.platform_users SET account_status = 'suspended' WHERE id = v_psusp;
    UPDATE public.platform_users SET role = 'moderator' WHERE id = v_pmod;

    -- Create intents & shared allocation + conversation between A and B
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_ia := (public.create_my_liquidity_intent('cash', 'upi', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64, 5000, now() + interval '12 hours', NULL, 'active', gen_random_uuid()) ->> 'id')::uuid;
    v_ia_2 := (public.create_my_liquidity_intent('cash', 'upi', 200000, 'Indiranagar, Bengaluru', 12.98, 77.64, 5000, now() + interval '12 hours', NULL, 'active', gen_random_uuid()) ->> 'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_ib := (public.create_my_liquidity_intent('upi', 'cash', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64, 5000, now() + interval '12 hours', NULL, 'active', gen_random_uuid()) ->> 'id')::uuid;
    v_ib_2 := (public.create_my_liquidity_intent('upi', 'cash', 200000, 'Indiranagar, Bengaluru', 12.98, 77.64, 5000, now() + interval '12 hours', NULL, 'active', gen_random_uuid()) ->> 'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_mr_id := (public.create_match_request(v_ia, v_ib, 200000, gen_random_uuid()) ->> 'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_res := public.respond_to_match_request(v_mr_id, 'accept', gen_random_uuid());
    v_alloc_id := (v_res #>> '{allocation,id}')::uuid;
    v_session_id := (v_res #>> '{allocation,exchange_session,id}')::uuid;
    v_conv_id := (v_res #>> '{allocation,conversation,id}')::uuid;

    -- Seed an active temporary_location_shares row from B to A
    RESET ROLE;
    INSERT INTO public.temporary_location_shares (
        exchange_session_id, sharer_user_id, recipient_user_id,
        current_point, accuracy_meters, consent_granted_at, expires_at, status
    ) VALUES (
        v_session_id, v_pb, v_pa,
        extensions.ST_SetSRID(extensions.ST_MakePoint(77.6401, 12.9781), 4326)::extensions.geography,
        15, now(), now() + interval '30 minutes', 'active'
    )
    RETURNING id INTO v_loc_share_id;

    -- ========================================================================
    -- 4. Suspended Caller & Invalid Input Denials
    -- ========================================================================
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_susp::text, true);

    BEGIN
        PERFORM public.block_counterparty(v_pub_b, NULL, NULL);
        RAISE EXCEPTION 'Suspended user executed block_counterparty';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    BEGIN
        PERFORM public.unblock_counterparty(v_pub_b);
        RAISE EXCEPTION 'Suspended user executed unblock_counterparty';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    BEGIN
        PERFORM public.get_my_blocked_users();
        RAISE EXCEPTION 'Suspended user executed get_my_blocked_users';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_b, 'other', 'Suspended caller test.', v_alloc_id, NULL, '{}'::jsonb);
        RAISE EXCEPTION 'Suspended user executed submit_counterparty_report';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    -- Suspended caller and active authenticated callers cannot read/write user_blocks or call legacy submit_user_report directly (SEC-DB-01)
    BEGIN
        PERFORM 1 FROM public.user_blocks;
        RAISE EXCEPTION 'Suspended user unexpectedly read user_blocks';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);

    BEGIN
        PERFORM 1 FROM public.user_blocks;
        RAISE EXCEPTION 'Active authenticated user unexpectedly read user_blocks directly';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id, reason)
        VALUES (v_pa, v_pb, 'Direct table insert must fail');
        RAISE EXCEPTION 'Active authenticated user inserted directly into user_blocks';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        DELETE FROM public.user_blocks WHERE blocker_user_id = v_pa;
        RAISE EXCEPTION 'Active authenticated user deleted directly from user_blocks';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM public.submit_user_report(v_pb, 'other', 'Direct legacy RPC call must fail.', v_alloc_id, NULL, '{}'::jsonb);
        RAISE EXCEPTION 'Active authenticated user directly executed legacy submit_user_report';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Self-block denial
    BEGIN
        PERFORM public.block_counterparty(v_pub_a, 'Self test', NULL);
        RAISE EXCEPTION 'Self-block unexpectedly succeeded';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    -- Invalid public ID format
    BEGIN
        PERFORM public.block_counterparty('BAD-ID', NULL, NULL);
        RAISE EXCEPTION 'Invalid public_id format succeeded';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    -- Nonexistent and inactive/suspended public IDs MUST produce indistinguishable COUNTERPARTY_UNAVAILABLE (55000, SEC-DB-02a)
    BEGIN
        PERFORM public.block_counterparty('LEX-ZZZZZZ', NULL, NULL);
        RAISE EXCEPTION 'Nonexistent public_id succeeded';
    EXCEPTION WHEN OTHERS THEN
        v_sqlstate := SQLSTATE;
        v_err_1 := SQLERRM;
    END;

    BEGIN
        PERFORM public.block_counterparty(v_pub_susp, NULL, NULL);
        RAISE EXCEPTION 'Blocking suspended user unexpectedly succeeded';
    EXCEPTION WHEN OTHERS THEN
        v_sqlstate_2 := SQLSTATE;
        v_err_2 := SQLERRM;
    END;

    IF v_sqlstate <> '55000'
       OR v_sqlstate_2 <> '55000'
       OR v_err_1 IS DISTINCT FROM v_err_2
       OR v_err_1 NOT LIKE 'COUNTERPARTY_UNAVAILABLE:%' THEN
        RAISE EXCEPTION 'SEC-DB-02a fail: nonexistent (%/%) vs inactive (%/%) differed', v_sqlstate, v_err_1, v_sqlstate_2, v_err_2;
    END IF;

    -- Overlong reason rejected
    BEGIN
        PERFORM public.block_counterparty(v_pub_b, repeat('r', 201), NULL);
        RAISE EXCEPTION 'Overlong block reason accepted';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    -- ========================================================================
    -- 5. Server-Derived Blocking, UUID Non-Exposure, Idempotency & Location Revocation
    -- ========================================================================
    v_res := public.block_counterparty(
        lower(v_pub_b),
        E'  Harassment \t\n off-platform  ',
        v_blk_idem
    );

    IF (v_res ->> 'blocked_public_id') <> v_pub_b
       OR (v_res ->> 'reason') <> 'Harassment   off-platform'
       OR (v_res ? 'blocked_user_id')
       OR (v_res ? 'blocker_user_id')
       OR (v_res ? 'user_id') THEN
        RAISE EXCEPTION 'Unexpected block_counterparty payload (check UUID leakage / normalization): %', v_res;
    END IF;

    -- Idempotent replay returns same result
    v_res_2 := public.block_counterparty(v_pub_b, E'  Harassment \t\n off-platform  ', v_blk_idem);
    IF (v_res_2 ->> 'block_id') <> (v_res ->> 'block_id') THEN
        RAISE EXCEPTION 'Idempotent block replay did not return identical block_id';
    END IF;

    -- Conflicting parameters with same idempotency key fail
    BEGIN
        PERFORM public.block_counterparty(v_pub_c, 'Different target', v_blk_idem);
        RAISE EXCEPTION 'Idempotency conflict accepted for block_counterparty';
    EXCEPTION WHEN SQLSTATE '23505' THEN NULL;
    END;

    -- Duplicate block without matching idempotency key fails cleanly
    BEGIN
        PERFORM public.block_counterparty(v_pub_b, 'Duplicate attempt', gen_random_uuid());
        RAISE EXCEPTION 'Duplicate block unexpectedly succeeded';
    EXCEPTION WHEN SQLSTATE '23505' THEN NULL;
    END;

    -- Verify active temporary_location_shares was revoked and current_point cleared
    RESET ROLE;
    SELECT tls.status, (tls.current_point IS NULL)
    INTO v_status, v_point_is_null
    FROM public.temporary_location_shares AS tls
    WHERE tls.id = v_loc_share_id;
    IF v_status <> 'revoked' OR v_point_is_null IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Block did not revoke temporary_location_shares cleanly (status=%, point_null=%)', v_status, v_point_is_null;
    END IF;

    -- Verify audit_logs entry written
    IF NOT EXISTS (
        SELECT 1
        FROM public.audit_logs AS al
        WHERE al.actor_user_id = v_pa
          AND al.action = 'user_block.created'
          AND al.target_table = 'user_blocks'
          AND al.target_id = (v_res ->> 'block_id')::uuid
    ) THEN
        RAISE EXCEPTION 'Missing user_block.created audit_logs entry';
    END IF;

    -- ========================================================================
    -- 6. Blocked-List Privacy & Caller-Only Non-Oracle Flag
    -- ========================================================================
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_res := public.get_my_blocked_users();
    IF jsonb_array_length(v_res) <> 1
       OR (v_res -> 0 ->> 'blocked_public_id') <> v_pub_b
       OR (v_res -> 0 ? 'blocked_user_id') THEN
        RAISE EXCEPTION 'Caller A blocked list invalid: %', v_res;
    END IF;

    -- Caller A sees is_counterparty_blocked_by_me = true in chat & match summaries
    IF NOT EXISTS (
        SELECT 1
        FROM jsonb_array_elements(public.get_my_conversations()) AS c
        WHERE (c ->> 'id')::uuid = v_conv_id
          AND (c ->> 'is_counterparty_blocked_by_me')::boolean = true
    ) THEN
        RAISE EXCEPTION 'Caller A conversation summary missing is_counterparty_blocked_by_me=true';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM jsonb_array_elements(public.get_my_match_requests()) AS mr
        WHERE (mr ->> 'id')::uuid = v_mr_id
          AND (mr ->> 'is_counterparty_blocked_by_me')::boolean = true
    ) THEN
        RAISE EXCEPTION 'Caller A match summary missing is_counterparty_blocked_by_me=true';
    END IF;

    -- Blocked User B sees empty blocked list and is_counterparty_blocked_by_me = false (anti-oracle!)
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    IF public.get_my_blocked_users() <> '[]'::jsonb THEN
        RAISE EXCEPTION 'Blocked User B unexpectedly saw A->B block in get_my_blocked_users';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(public.get_my_conversations()) AS c
        WHERE (c ->> 'id')::uuid = v_conv_id
          AND (c ->> 'is_counterparty_blocked_by_me')::boolean = true
    ) THEN
        RAISE EXCEPTION 'Oracle leak: User B saw is_counterparty_blocked_by_me=true';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(public.get_my_match_requests()) AS mr
        WHERE (mr ->> 'id')::uuid = v_mr_id
          AND (mr ->> 'is_counterparty_blocked_by_me')::boolean = true
    ) THEN
        RAISE EXCEPTION 'Oracle leak: User B match summary exposed A->B block';
    END IF;

    -- ========================================================================
    -- 7. Blocked Matching, Discovery & Messaging Restrictions + Escape Hatches
    -- ========================================================================
    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(
            public.discover_compatible_intents(v_ib_2, NULL, NULL, NULL, 10000, NULL, NULL, 20, NULL, NULL, NULL) -> 'items'
        ) AS item
        WHERE (item ->> 'counterparty_public_id') = v_pub_a
    ) THEN
        RAISE EXCEPTION 'Discovery failed to exclude blocker User A from User B search';
    END IF;

    BEGIN
        PERFORM public.create_match_request(v_ib_2, v_ia_2, 100000, gen_random_uuid());
        RAISE EXCEPTION 'Blocked User B created match request with User A';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    BEGIN
        PERFORM public.send_exchange_message(v_conv_id, 'Should fail while blocked', gen_random_uuid());
        RAISE EXCEPTION 'Blocked User B sent message in blocked conversation';
    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            IF SQLERRM NOT LIKE 'CONVERSATION_UNAVAILABLE:%' THEN
                RAISE EXCEPTION 'Expected neutral CONVERSATION_UNAVAILABLE error, got: %', SQLERRM;
            END IF;
    END;

    -- Read-only message history remains accessible for escape hatches/evidence
    PERFORM public.get_conversation_messages(v_conv_id, NULL, 20);

    -- ========================================================================
    -- 8. Unblock Operations (Idempotent, Audit-Logged, Zero Enumeration)
    -- ========================================================================
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);

    BEGIN
        PERFORM public.unblock_counterparty(v_pub_a);
        RAISE EXCEPTION 'Self-unblock unexpectedly succeeded';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    v_res := public.unblock_counterparty(v_pub_b);
    IF (v_res ->> 'unblocked')::boolean IS DISTINCT FROM true
       OR (v_res ->> 'already_unblocked')::boolean IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Expected first unblock to report unblocked=true: %', v_res;
    END IF;

    -- Second unblock call is idempotent; nonexistent LEX-ZZZZZZ also does not leak existence
    v_res := public.unblock_counterparty(v_pub_b);
    IF (v_res ->> 'unblocked')::boolean IS DISTINCT FROM false
       OR (v_res ->> 'already_unblocked')::boolean IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Expected idempotent repeat unblock to succeed cleanly: %', v_res;
    END IF;

    v_res_2 := public.unblock_counterparty('LEX-ZZZZZZ');
    IF (v_res_2 ->> 'already_unblocked')::boolean IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Expected unknown LEX-ZZZZZZ unblock to return already_unblocked without enumeration: %', v_res_2;
    END IF;

    RESET ROLE;
    IF NOT EXISTS (
        SELECT 1
        FROM public.audit_logs AS al
        WHERE al.actor_user_id = v_pa
          AND al.action = 'user_block.removed'
          AND al.target_table = 'user_blocks'
    ) THEN
        RAISE EXCEPTION 'Missing user_block.removed audit_logs entry';
    END IF;

    -- Unblocking restores discovery & messaging
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    IF NOT EXISTS (
        SELECT 1
        FROM jsonb_array_elements(
            public.discover_compatible_intents(v_ib_2, NULL, NULL, NULL, 10000, NULL, NULL, 20, NULL, NULL, NULL) -> 'items'
        ) AS item
        WHERE (item ->> 'counterparty_public_id') = v_pub_a
    ) THEN
        RAISE EXCEPTION 'Discovery was not restored after unblock';
    END IF;

    PERFORM public.send_exchange_message(v_conv_id, 'Messaging restored after unblock', gen_random_uuid());

    -- ========================================================================
    -- 9. Counterparty Reporting RPCs, Privacy, Evidence, Duplicate & Rate Limits
    -- ========================================================================
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);

    -- Missing context must fail before probing public IDs
    BEGIN
        PERFORM public.submit_counterparty_report('LEX-ZZZZZZ', 'other', 'No context should fail first.', NULL, NULL, '{}'::jsonb);
        RAISE EXCEPTION 'Report without context succeeded';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    -- Outsider C cannot use A-B allocation to report/probe
    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    BEGIN
        PERFORM public.submit_counterparty_report('LEX-ZZZZZZ', 'other', 'Outsider context probe test.', v_alloc_id, NULL, '{}'::jsonb);
        RAISE EXCEPTION 'Outsider bypassed interaction check';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);

    -- SEC-DB-02c: Participant A cannot use valid allocation/conversation to probe nonexistent vs non-participant public IDs
    -- (even with invalid category/short description, both return identical 42501 INVALID_ALLOCATION_REF / INVALID_CONVERSATION_REF)
    BEGIN
        PERFORM public.submit_counterparty_report('LEX-ZZZZZZ', 'fake_category', 'short', v_alloc_id, NULL, '{}'::jsonb);
        RAISE EXCEPTION 'Nonexistent target accepted in report';
    EXCEPTION WHEN OTHERS THEN
        v_sqlstate := SQLSTATE;
        v_err_1 := SQLERRM;
    END;
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_c, 'fake_category', 'short', v_alloc_id, NULL, '{}'::jsonb);
        RAISE EXCEPTION 'Non-participant target C accepted in report';
    EXCEPTION WHEN OTHERS THEN
        v_sqlstate_2 := SQLSTATE;
        v_err_2 := SQLERRM;
    END;
    IF v_sqlstate <> '42501' OR v_sqlstate_2 <> '42501' OR v_err_1 IS DISTINCT FROM v_err_2 THEN
        RAISE EXCEPTION 'SEC-DB-02c allocation probe discrepancy: missing (%/%) vs non-part (%/%)', v_sqlstate, v_err_1, v_sqlstate_2, v_err_2;
    END IF;

    BEGIN
        PERFORM public.submit_counterparty_report('LEX-ZZZZZZ', 'fake_category', 'short', NULL, v_conv_id, '{}'::jsonb);
        RAISE EXCEPTION 'Nonexistent target accepted in conv report';
    EXCEPTION WHEN OTHERS THEN
        v_sqlstate := SQLSTATE;
        v_err_1 := SQLERRM;
    END;
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_c, 'fake_category', 'short', NULL, v_conv_id, '{}'::jsonb);
        RAISE EXCEPTION 'Non-participant target C accepted in conv report';
    EXCEPTION WHEN OTHERS THEN
        v_sqlstate_2 := SQLSTATE;
        v_err_2 := SQLERRM;
    END;
    IF v_sqlstate <> '42501' OR v_sqlstate_2 <> '42501' OR v_err_1 IS DISTINCT FROM v_err_2 THEN
        RAISE EXCEPTION 'SEC-DB-02c conversation probe discrepancy: missing (%/%) vs non-part (%/%)', v_sqlstate, v_err_1, v_sqlstate_2, v_err_2;
    END IF;

    -- Self-report denial
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_a, 'other', 'Self report validation test.', v_alloc_id, NULL, '{}'::jsonb);
        RAISE EXCEPTION 'Self-report unexpectedly succeeded';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    -- Invalid category
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_b, 'fake_category', 'Invalid category test payload.', v_alloc_id, NULL, '{}'::jsonb);
        RAISE EXCEPTION 'Invalid report category accepted';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    -- Invalid description bounds
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_b, 'other', 'Too short', v_alloc_id, NULL, '{}'::jsonb);
        RAISE EXCEPTION 'Short description accepted';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    -- Invalid nested evidence rejected
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_b, 'harassment', 'Nested evidence payload test.', v_alloc_id, NULL, '{"nested":{"a":1}}'::jsonb);
        RAISE EXCEPTION 'Nested evidence payload accepted';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    -- Valid counterparty report succeeds cleanly without exposing reported_user_id UUID
    v_res := public.submit_counterparty_report(
        lower(v_pub_b),
        'harassment',
        'Counterparty sent abusive messages during coordination.',
        v_alloc_id,
        v_conv_id,
        '{"source":"exchange_chat","tags":["verbal"]}'::jsonb
    );
    IF (v_res ->> 'reported_public_id') <> v_pub_b
       OR (v_res ->> 'status') <> 'submitted'
       OR (v_res ? 'reported_user_id')
       OR (v_res ? 'reporter_user_id') THEN
        RAISE EXCEPTION 'Unexpected submit_counterparty_report payload: %', v_res;
    END IF;

    -- Duplicate open report on same interaction fails (23505)
    BEGIN
        PERFORM public.submit_counterparty_report(
            v_pub_b,
            'harassment',
            'Second report for identical interaction should reject.',
            v_alloc_id,
            v_conv_id,
            '{}'::jsonb
        );
        RAISE EXCEPTION 'Duplicate open report succeeded';
    EXCEPTION WHEN SQLSTATE '23505' THEN NULL;
    END;

    -- Reporter sees sanitized report list; reported user & moderator see 0 reports
    v_res_2 := public.get_my_submitted_reports();
    IF jsonb_array_length(v_res_2) <> 1
       OR (v_res_2 -> 0 ->> 'reported_public_id') <> v_pub_b
       OR (v_res_2 -> 0 ? 'reported_user_id')
       OR (v_res_2 -> 0 ? 'reporter_user_id') THEN
        RAISE EXCEPTION 'get_my_submitted_reports returned unexpected payload: %', v_res_2;
    END IF;

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    IF public.get_my_submitted_reports() <> '[]'::jsonb THEN
        RAISE EXCEPTION 'Reported user B unexpectedly saw reports against self in get_my_submitted_reports';
    END IF;
    IF EXISTS (SELECT 1 FROM public.user_reports WHERE id = (v_res ->> 'id')::uuid) THEN
        RAISE EXCEPTION 'Reported user B read user_reports row via direct SELECT';
    END IF;

    PERFORM set_config('request.jwt.claim.sub', v_uid_mod::text, true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    IF EXISTS (SELECT 1 FROM public.user_reports WHERE id = (v_res ->> 'id')::uuid) THEN
        RAISE EXCEPTION 'Moderator unexpectedly read user_reports row via direct SELECT';
    END IF;
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);

    -- Rate limit verification (5/1h cap; User B submits 5 distinct allocation reports then 6th fails)
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_ia_loop := (public.create_my_liquidity_intent('cash', 'upi', 600000, 'Indiranagar, Bengaluru', 12.98, 77.64, 5000, now() + interval '12 hours', NULL, 'active', gen_random_uuid()) ->> 'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_ib_loop := (public.create_my_liquidity_intent('upi', 'cash', 600000, 'Indiranagar, Bengaluru', 12.98, 77.64, 5000, now() + interval '12 hours', NULL, 'active', gen_random_uuid()) ->> 'id')::uuid;

    FOR i IN 1..6 LOOP
        PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
        v_mr_loop := (public.create_match_request(v_ia_loop, v_ib_loop, 50000, gen_random_uuid()) ->> 'id')::uuid;
        PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
        v_alloc_extra := ((public.respond_to_match_request(v_mr_loop, 'accept', gen_random_uuid())) #>> '{allocation,id}')::uuid;

        IF i <= 5 THEN
            PERFORM public.submit_counterparty_report(
                v_pub_a,
                'other',
                'Hourly rate limit validation report #' || i::text,
                v_alloc_extra,
                NULL,
                '{}'::jsonb
            );
        ELSE
            BEGIN
                PERFORM public.submit_counterparty_report(
                    v_pub_a,
                    'other',
                    'Sixth hourly report should trigger 5/1h limit.',
                    v_alloc_extra,
                    NULL,
                    '{}'::jsonb
                );
                RAISE EXCEPTION '6th report in 1h bypassed REPORT_RATE_LIMITED';
            EXCEPTION WHEN SQLSTATE '54000' THEN NULL;
            END;
        END IF;
    END LOOP;

    -- ========================================================================
    -- 10. SEC-DB-02b: Rate-Limit Ordering Prevents Target Probing When Capped
    -- ========================================================================
    RESET ROLE;
    INSERT INTO public.audit_logs (actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb)
    SELECT v_pc, 'user', 'user_block.created', 'user_blocks', gen_random_uuid(), jsonb_build_object('synthetic', g)
    FROM generate_series(1, 20) AS g;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);

    -- Self-block still checks before rate limit
    BEGIN
        PERFORM public.block_counterparty(v_pub_c, NULL, NULL);
        RAISE EXCEPTION 'Rate-limited self-block unexpectedly succeeded';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    -- Rate-limited caller receives identical 54000 BLOCK_RATE_LIMITED across active, inactive, and nonexistent IDs
    BEGIN
        PERFORM public.block_counterparty(v_pub_b, NULL, NULL);
        RAISE EXCEPTION 'Rate-limited block on active B succeeded';
    EXCEPTION WHEN OTHERS THEN
        v_sqlstate := SQLSTATE;
        v_err_1 := SQLERRM;
    END;
    IF v_sqlstate <> '54000' OR v_err_1 NOT LIKE 'BLOCK_RATE_LIMITED:%' THEN
        RAISE EXCEPTION 'Expected BLOCK_RATE_LIMITED for active B, got %/%', v_sqlstate, v_err_1;
    END IF;

    BEGIN
        PERFORM public.block_counterparty(v_pub_susp, NULL, NULL);
        RAISE EXCEPTION 'Rate-limited block on suspended user succeeded';
    EXCEPTION WHEN OTHERS THEN
        v_sqlstate_2 := SQLSTATE;
        v_err_2 := SQLERRM;
    END;
    IF v_sqlstate_2 <> '54000' OR v_err_2 IS DISTINCT FROM v_err_1 THEN
        RAISE EXCEPTION 'SEC-DB-02b fail: rate-limited suspended target differed: %/%', v_sqlstate_2, v_err_2;
    END IF;

    BEGIN
        PERFORM public.block_counterparty('LEX-ZZZZZZ', NULL, NULL);
        RAISE EXCEPTION 'Rate-limited block on nonexistent user succeeded';
    EXCEPTION WHEN OTHERS THEN
        v_sqlstate_2 := SQLSTATE;
        v_err_2 := SQLERRM;
    END;
    IF v_sqlstate_2 <> '54000' OR v_err_2 IS DISTINCT FROM v_err_1 THEN
        RAISE EXCEPTION 'SEC-DB-02b fail: rate-limited nonexistent target differed: %/%', v_sqlstate_2, v_err_2;
    END IF;

    RAISE NOTICE 'STAGE4_DAY6_7_TRUST_SUITE_PASS: All blocking, reporting, privacy, trigger, rate-limit & SEC-DB-02 assertions passed';
END;
$$;

ROLLBACK;
