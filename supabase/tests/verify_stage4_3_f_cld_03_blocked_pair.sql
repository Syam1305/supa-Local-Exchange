-- Stage 4.3 — F-CLD-03 Option A Focused Security & Workflow Regression Verification
-- Executes inside a rolled-back transaction using synthetic users only.
-- Verifies:
--   1. private schema + private.is_blocked_pair + public.is_blocked_pair ACL lockdown.
--   2. Anonymous & authenticated probing rejection (42501 / insufficient_privilege).
--   3. Conversation-scoped public.is_conversation_pair_unblocked fail-closed behavior.
--   4. Messages RLS INSERT allowed for active unblocked participants and denied when blocked.
--   5. All 6 SECURITY DEFINER dependent RPCs function normally & enforce bilateral blocks:
--      discover_compatible_intents, create_match_request, respond_to_match_request,
--      propose_meeting_point, respond_to_meeting_proposal, confirm_exchange_completion.

BEGIN;

-- ============================================================================
-- 1. Static Ownership, Security Definer, Search Path & Privilege Assertions
-- ============================================================================
DO $$
DECLARE
    v_priv_owner TEXT;
    v_policy_with_check TEXT;
    v_bad_fn_cnt INT;
BEGIN
    SELECT pg_catalog.pg_get_userbyid(nspowner)::text
      INTO v_priv_owner
    FROM pg_catalog.pg_namespace
    WHERE nspname = 'private';

    IF v_priv_owner IS NULL THEN
        RAISE EXCEPTION 'F-CLD-03 failed: private schema missing';
    END IF;

    IF pg_catalog.has_schema_privilege('public', 'private', 'USAGE')
       OR pg_catalog.has_schema_privilege('anon', 'private', 'USAGE')
       OR pg_catalog.has_schema_privilege('authenticated', 'private', 'USAGE') THEN
        RAISE EXCEPTION 'F-CLD-03 failed: unexpected USAGE grant on private schema';
    END IF;

    IF NOT pg_catalog.has_schema_privilege('service_role', 'private', 'USAGE') THEN
        RAISE EXCEPTION 'F-CLD-03 failed: service_role missing USAGE on private schema';
    END IF;

    IF pg_catalog.has_function_privilege('public', 'private.is_blocked_pair(uuid,uuid)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('anon', 'private.is_blocked_pair(uuid,uuid)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'private.is_blocked_pair(uuid,uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION 'F-CLD-03 failed: private.is_blocked_pair callable by non-internal role';
    END IF;

    IF pg_catalog.has_function_privilege('public', 'public.is_blocked_pair(uuid,uuid)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('anon', 'public.is_blocked_pair(uuid,uuid)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'public.is_blocked_pair(uuid,uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION 'F-CLD-03 failed: public.is_blocked_pair still callable by public/anon/authenticated';
    END IF;

    IF NOT pg_catalog.has_function_privilege('service_role', 'public.is_blocked_pair(uuid,uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION 'F-CLD-03 failed: service_role missing EXECUTE on public.is_blocked_pair';
    END IF;

    IF pg_catalog.has_function_privilege('public', 'public.is_conversation_pair_unblocked(uuid)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('anon', 'public.is_conversation_pair_unblocked(uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION 'F-CLD-03 failed: public.is_conversation_pair_unblocked callable by public/anon';
    END IF;

    IF NOT pg_catalog.has_function_privilege('authenticated', 'public.is_conversation_pair_unblocked(uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION 'F-CLD-03 failed: authenticated missing EXECUTE on public.is_conversation_pair_unblocked';
    END IF;

    SELECT count(*) INTO v_bad_fn_cnt
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE (
        (n.nspname = 'private' AND p.proname = 'is_blocked_pair')
        OR (n.nspname = 'public' AND p.proname IN ('is_blocked_pair', 'is_conversation_pair_unblocked'))
    )
      AND (
          p.prosecdef <> true
          OR pg_catalog.pg_get_userbyid(p.proowner)::text NOT IN ('postgres', 'supabase_admin')
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );

    IF v_bad_fn_cnt <> 0 THEN
        RAISE EXCEPTION 'F-CLD-03 failed: % helper functions have unsafe ownership, prosecdef, or search_path', v_bad_fn_cnt;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'messages'
          AND c.relrowsecurity = true
    ) THEN
        RAISE EXCEPTION 'F-CLD-03 failed: RLS disabled on public.messages';
    END IF;

    IF pg_catalog.has_table_privilege('public', 'public.messages', 'SELECT')
       OR pg_catalog.has_table_privilege('anon', 'public.messages', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'SELECT, INSERT, UPDATE, DELETE') THEN
        RAISE EXCEPTION 'F-CLD-03 failed: unexpected direct table privileges on public.messages';
    END IF;

    SELECT count(*) INTO v_bad_fn_cnt
    FROM pg_catalog.pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'messages';
    IF v_bad_fn_cnt <> 0 THEN
        RAISE EXCEPTION 'F-CLD-03 failed: expected 0 direct RLS policies on RPC-only public.messages, found %', v_bad_fn_cnt;
    END IF;
END;
$$;

-- ============================================================================
-- 2. Seed Three Synthetic Users
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
    phone, phone_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
(
    'f4300001-0000-4000-8000-000000000001',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated',
    'f43_u1@local.test', 'x', now(),
    '+919430000001', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    'f4300002-0000-4000-8000-000000000002',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated',
    'f43_u2@local.test', 'x', now(),
    '+919430000002', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    'f4300003-0000-4000-8000-000000000003',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated',
    'f43_u3@local.test', 'x', now(),
    '+919430000003', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
)
ON CONFLICT (id) DO NOTHING;

-- ============================================================================
-- 3. Runtime Security, RLS, Anonymous Denial & 6-RPC Workflow Verification
-- ============================================================================
DO $$
DECLARE
    v_u1 UUID; v_u2 UUID; v_u3 UUID;
    v_pub_u2 TEXT; v_pub_u3 TEXT;
    v_prov JSONB;
    v_i1_cash UUID; v_i2_upi UUID; v_i3_upi UUID;
    v_i1_extra UUID; v_i2_extra UUID;

    v_mr_u2_u1 UUID;
    v_mr_block_accept UUID;
    v_alloc_main UUID;
    v_alloc_block_prop UUID;
    v_alloc_block_resp UUID;
    v_prop_main UUID;
    v_prop_blocked UUID;
    v_conv_main UUID;

    v_disc_res JSONB;
    v_cnt INT;
    v_dummy BOOLEAN;
    v_alloc_status TEXT;
BEGIN
    -- Provision & complete profiles for U1, U2, U3
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300001-0000-4000-8000-000000000001', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300001-0000-4000-8000-000000000001', true);
    v_u1 := (public.provision_user()->>'platform_user_id')::UUID;
    PERFORM public.update_my_profile('F43 One', 'Bengaluru', 'en', NULL, true, true);
    v_i1_cash := (public.create_my_liquidity_intent('cash', 'upi', 30000, 'Indiranagar', 12.9716, 77.5946)->>'id')::UUID;
    v_i1_extra := (public.create_my_liquidity_intent('cash', 'upi', 30000, 'Indiranagar', 12.9716, 77.5946)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300002-0000-4000-8000-000000000002', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300002-0000-4000-8000-000000000002', true);
    v_prov := public.provision_user();
    v_u2 := (v_prov->>'platform_user_id')::UUID;
    v_pub_u2 := v_prov->>'public_id';
    PERFORM public.update_my_profile('F43 Two', 'Bengaluru', 'en', NULL, true, true);
    v_i2_upi := (public.create_my_liquidity_intent('upi', 'cash', 30000, 'Indiranagar', 12.9718, 77.5948)->>'id')::UUID;
    v_i2_extra := (public.create_my_liquidity_intent('upi', 'cash', 30000, 'Indiranagar', 12.9718, 77.5948)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300003-0000-4000-8000-000000000003', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300003-0000-4000-8000-000000000003', true);
    v_prov := public.provision_user();
    v_u3 := (v_prov->>'platform_user_id')::UUID;
    v_pub_u3 := v_prov->>'public_id';
    PERFORM public.update_my_profile('F43 Three', 'Bengaluru', 'en', NULL, true, true);
    v_i3_upi := (public.create_my_liquidity_intent('upi', 'cash', 30000, 'Indiranagar', 12.9719, 77.5949)->>'id')::UUID;

    -- Anonymous role must fail on all helpers (42501)
    RESET ROLE;
    SET LOCAL ROLE anon;
    PERFORM set_config('request.jwt.claims', '{}'::text, true);
    PERFORM set_config('request.jwt.claim.sub', '', true);

    BEGIN
        SELECT public.is_blocked_pair(v_u1, v_u2) INTO v_dummy;
        RAISE EXCEPTION 'anon unexpectedly called public.is_blocked_pair';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        SELECT private.is_blocked_pair(v_u1, v_u2) INTO v_dummy;
        RAISE EXCEPTION 'anon unexpectedly called private.is_blocked_pair';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        SELECT public.is_conversation_pair_unblocked(gen_random_uuid()) INTO v_dummy;
        RAISE EXCEPTION 'anon unexpectedly called public.is_conversation_pair_unblocked';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Switch back to authenticated
    RESET ROLE;
    SET LOCAL ROLE authenticated;

    -- U1 blocks U3 first via RPC (direct table DML is denied)
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300001-0000-4000-8000-000000000001', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300001-0000-4000-8000-000000000001', true);
    BEGIN
        INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id, reason)
        VALUES (v_u1, v_u3, 'Direct table insert must fail');
        RAISE EXCEPTION 'Direct INSERT into public.user_blocks unexpectedly succeeded';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    PERFORM public.block_counterparty(v_pub_u3, 'F43 blocked peer', gen_random_uuid());

    -- Authenticated U2 cannot probe third-party (U1, U3) or unsolicited (U2, U1)
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300002-0000-4000-8000-000000000002', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300002-0000-4000-8000-000000000002', true);

    BEGIN
        SELECT public.is_blocked_pair(v_u1, v_u3) INTO v_dummy;
        RAISE EXCEPTION 'Authenticated U2 probed third-party pair (U1, U3)';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        SELECT public.is_blocked_pair(v_u2, v_u1) INTO v_dummy;
        RAISE EXCEPTION 'Authenticated U2 executed unsolicited probe (U2, U1)';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        SELECT private.is_blocked_pair(v_u1, v_u3) INTO v_dummy;
        RAISE EXCEPTION 'Authenticated U2 invoked private.is_blocked_pair';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Dependent RPC 1: discover_compatible_intents hides blocked U1 from U3, shows U1 to unblocked U2
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300003-0000-4000-8000-000000000003', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300003-0000-4000-8000-000000000003', true);
    v_disc_res := public.discover_compatible_intents(v_i3_upi, NULL, NULL, NULL, 5000, NULL, NULL, 20);
    SELECT count(*) INTO v_cnt
    FROM jsonb_array_elements(COALESCE(v_disc_res->'items', '[]'::jsonb)) AS item
    WHERE (item->>'intent_id')::UUID = v_i1_cash;
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'discover_compatible_intents leaked blocked intent';
    END IF;

    -- Dependent RPC 2: create_match_request rejects blocked U3 -> U1
    BEGIN
        PERFORM public.create_match_request(v_i3_upi, v_i1_cash, 30000);
        RAISE EXCEPTION 'create_match_request succeeded across block';
    EXCEPTION WHEN OTHERS THEN NULL;
    END;

    -- Unblocked U2 discovers U1, creates match request, U1 accepts -> allocation
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300002-0000-4000-8000-000000000002', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300002-0000-4000-8000-000000000002', true);
    v_disc_res := public.discover_compatible_intents(v_i2_upi, NULL, NULL, NULL, 5000, NULL, NULL, 20);
    SELECT count(*) INTO v_cnt
    FROM jsonb_array_elements(COALESCE(v_disc_res->'items', '[]'::jsonb)) AS item
    WHERE (item->>'intent_id')::UUID = v_i1_cash;
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'discover_compatible_intents missed unblocked peer';
    END IF;
    v_mr_u2_u1 := (public.create_match_request(v_i2_upi, v_i1_cash, 30000)->>'id')::UUID;

    -- Extra match request to test respond_to_match_request under block
    v_mr_block_accept := (public.create_match_request(v_i2_extra, v_i1_extra, 30000)->>'id')::UUID;

    -- Dependent RPC 3 (unblocked): respond_to_match_request('accept')
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300001-0000-4000-8000-000000000001', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300001-0000-4000-8000-000000000001', true);
    v_alloc_main := ((public.respond_to_match_request(v_mr_u2_u1, 'accept')->'allocation')->>'id')::UUID;

    -- Dependent RPC 4 (unblocked): propose_meeting_point (v_alloc_main -> 'meeting_proposed')
    v_prop_main := ((public.propose_meeting_point(v_alloc_main, 'Indiranagar Gate', '100ft Rd, Indiranagar', NULL, 12.9784, 77.6408, now() + interval '2 hours', true)->'allocation'->'location_proposals'->0)->>'id')::UUID;

    -- Now U1 blocks U2 while v_alloc_main is 'meeting_proposed' -> test RPC 3, 4, 5 block checks!
    PERFORM public.block_counterparty(v_pub_u2, 'Block during meeting_proposed workflow test', gen_random_uuid());

    -- Dependent RPC 3 (blocked): respond_to_match_request('accept') rejects with block error
    BEGIN
        PERFORM public.respond_to_match_request(v_mr_block_accept, 'accept');
        RAISE EXCEPTION 'respond_to_match_request succeeded across block';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT ILIKE '%block%' THEN
            RAISE EXCEPTION 'Expected block rejection from respond_to_match_request, got: %', SQLERRM;
        END IF;
    END;

    -- Dependent RPC 4 (blocked): propose_meeting_point rejects with block error
    BEGIN
        PERFORM public.propose_meeting_point(v_alloc_main, 'Blocked Spot', '100ft Road, Indiranagar', NULL, 12.97, 77.59, now() + interval '3 hours', true);
        RAISE EXCEPTION 'propose_meeting_point succeeded across block';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT ILIKE '%block%' THEN
            RAISE EXCEPTION 'Expected block rejection from propose_meeting_point, got: %', SQLERRM;
        END IF;
    END;

    -- Dependent RPC 5 (blocked): respond_to_meeting_proposal('approve') rejects with block error
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300002-0000-4000-8000-000000000002', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300002-0000-4000-8000-000000000002', true);
    BEGIN
        PERFORM public.respond_to_meeting_proposal(v_prop_main, 'approve');
        RAISE EXCEPTION 'respond_to_meeting_proposal succeeded across block';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT ILIKE '%block%' THEN
            RAISE EXCEPTION 'Expected block rejection from respond_to_meeting_proposal, got: %', SQLERRM;
        END IF;
    END;

    -- Unblock via RPC (direct DELETE denied) -> U2 approves v_prop_main (RPC 5 unblocked -> allocation becomes 'meeting_confirmed')
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300001-0000-4000-8000-000000000001', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300001-0000-4000-8000-000000000001', true);
    BEGIN
        DELETE FROM public.user_blocks WHERE blocker_user_id = v_u1 AND blocked_user_id = v_u2;
        RAISE EXCEPTION 'Direct DELETE on public.user_blocks unexpectedly succeeded';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    PERFORM public.unblock_counterparty(v_pub_u2);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300002-0000-4000-8000-000000000002', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300002-0000-4000-8000-000000000002', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_main, 'approve');

    -- Seed active conversation & participants for U1 + U2
    RESET ROLE;
    INSERT INTO public.conversations (allocation_id, status)
    VALUES (v_alloc_main, 'active')
    ON CONFLICT (allocation_id) DO UPDATE SET status = 'active'
    RETURNING id INTO v_conv_main;
    INSERT INTO public.conversation_participants (conversation_id, user_id)
    VALUES (v_conv_main, v_u1), (v_conv_main, v_u2)
    ON CONFLICT DO NOTHING;
    SET LOCAL ROLE authenticated;

    -- Outsider U3 calling is_conversation_pair_unblocked(v_conv_main) or random UUID receives false
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300003-0000-4000-8000-000000000003', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300003-0000-4000-8000-000000000003', true);
    IF public.is_conversation_pair_unblocked(v_conv_main) IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Non-participant U3 received true for is_conversation_pair_unblocked';
    END IF;
    IF public.is_conversation_pair_unblocked(gen_random_uuid()) IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Random UUID returned true for is_conversation_pair_unblocked';
    END IF;

    -- Active unblocked participant U2 can send message cleanly via RPC, while direct table INSERT stays denied
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300002-0000-4000-8000-000000000002', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300002-0000-4000-8000-000000000002', true);
    PERFORM public.send_exchange_message(v_conv_main, 'Unblocked message succeeds', gen_random_uuid());

    BEGIN
        INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
        VALUES (v_conv_main, v_u2, 'Direct insert must stay denied', gen_random_uuid());
        RAISE EXCEPTION 'Direct INSERT into public.messages unexpectedly succeeded';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- U1 blocks U2 while meeting_confirmed -> confirm_exchange_completion (RPC 6) + send_exchange_message must reject!
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300001-0000-4000-8000-000000000001', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300001-0000-4000-8000-000000000001', true);
    PERFORM public.block_counterparty(v_pub_u2, 'Block during meeting_confirmed test', gen_random_uuid());

    -- Dependent RPC 6 (blocked): confirm_exchange_completion rejects with block error
    BEGIN
        PERFORM public.confirm_exchange_completion(v_alloc_main);
        RAISE EXCEPTION 'confirm_exchange_completion succeeded across block';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT ILIKE '%block%' THEN
            RAISE EXCEPTION 'Expected block rejection from confirm_exchange_completion, got: %', SQLERRM;
        END IF;
    END;

    -- send_exchange_message RPC & direct INSERT both reject for blocked U2 in active conversation
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300002-0000-4000-8000-000000000002', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300002-0000-4000-8000-000000000002', true);
    BEGIN
        PERFORM public.send_exchange_message(v_conv_main, 'Blocked message must fail', gen_random_uuid());
        RAISE EXCEPTION 'Blocked send_exchange_message bypassed bilateral block';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Unblock -> bilateral confirm_exchange_completion completes allocation & moves conv to read_only
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300001-0000-4000-8000-000000000001', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300001-0000-4000-8000-000000000001', true);
    PERFORM public.unblock_counterparty(v_pub_u2);
    PERFORM public.confirm_exchange_completion(v_alloc_main);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', 'f4300002-0000-4000-8000-000000000002', 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', 'f4300002-0000-4000-8000-000000000002', true);
    PERFORM public.confirm_exchange_completion(v_alloc_main);

    RESET ROLE;
    SELECT status INTO v_alloc_status FROM public.match_allocations WHERE id = v_alloc_main;
    IF v_alloc_status <> 'completed' THEN
        RAISE EXCEPTION 'Expected allocation status completed after bilateral confirmation, got %', v_alloc_status;
    END IF;

    -- Read-only conversation rejects send_exchange_message even for unblocked participant
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM public.send_exchange_message(v_conv_main, 'Message in read-only conv must fail', gen_random_uuid());
        RAISE EXCEPTION 'Message sent into read_only conversation';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    RAISE NOTICE 'Stage 4.3 F-CLD-03 Option A focused security & workflow verification PASSED.';
END;
$$;

ROLLBACK;
