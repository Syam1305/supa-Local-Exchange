-- Stage 4.45 Batch M2 — Moderator Read RPCs Verification & Security Tests
-- Covers:
--   1. public.get_my_moderation_capabilities()
--   2. public.get_moderator_dispute_queue(...)
--   3. public.get_moderator_dispute_detail(...)
--   4. Anti-enumeration, PII/coordinate redaction, pagination determinism, and M1 regressions
-- Runs inside a rolled-back transaction against local PostgreSQL.

BEGIN;

-- ============================================================================
-- 1. Static Privilege, Function Security & Index Checks
-- ============================================================================
DO $$
DECLARE
    v_bad_fn_cnt INT;
    v_anon_exec_cnt INT;
    v_idx_cnt INT;
BEGIN
    SELECT count(*) INTO v_bad_fn_cnt
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
          'get_my_moderation_capabilities',
          'get_moderator_dispute_queue',
          'get_moderator_dispute_detail'
      )
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );
    IF v_bad_fn_cnt <> 0 THEN
        RAISE EXCEPTION 'M2 static check failed: % RPCs missing hardened SECURITY DEFINER/search_path', v_bad_fn_cnt;
    END IF;

    SELECT count(*) INTO v_anon_exec_cnt
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name IN (
          'get_my_moderation_capabilities',
          'get_moderator_dispute_queue',
          'get_moderator_dispute_detail'
      )
      AND grantee IN ('PUBLIC', 'anon');
    IF v_anon_exec_cnt <> 0 THEN
        RAISE EXCEPTION 'M2 static check failed: % PUBLIC/anon EXECUTE grants detected', v_anon_exec_cnt;
    END IF;

    IF NOT pg_catalog.has_function_privilege('authenticated', 'public.get_my_moderation_capabilities()', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('authenticated', 'public.get_moderator_dispute_queue(text, integer, timestamp with time zone, uuid)', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('authenticated', 'public.get_moderator_dispute_detail(uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION 'M2 static check failed: authenticated missing EXECUTE privilege on M2 RPCs';
    END IF;

    SELECT count(*) INTO v_idx_cnt
    FROM pg_catalog.pg_indexes
    WHERE schemaname = 'public'
      AND indexname IN (
          'idx_disputes_queue_order',
          'idx_disputes_assigned_created',
          'idx_match_events_alloc_created_id',
          'idx_messages_conv_created_asc'
      );
    IF v_idx_cnt <> 4 THEN
        RAISE EXCEPTION 'M2 static check failed: expected 4 queue/timeline indexes, found %', v_idx_cnt;
    END IF;
END;
$$;

-- ============================================================================
-- 2. Behavioral Capabilities, Queue, Detail, Privacy & Regression Tests
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
('f1f11111-1111-4111-8111-111111111111','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919501000001',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('f1f12222-2222-4222-8222-222222222222','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919501000002',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('f1f13333-3333-4333-8333-333333333333','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919501000003',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('f1f14444-4444-4444-8444-444444444444','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919501000004',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('f1f15555-5555-4555-8555-555555555555','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919501000005',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('f1f16666-6666-4666-8666-666666666666','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919501000006',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_u1 UUID;
    v_u2 UUID;
    v_mod_a UUID;
    v_mod_b UUID;
    v_admin UUID;
    v_mod_part UUID;

    v_i1 UUID;
    v_i2 UUID;
    v_i_part UUID;

    v_mr1 UUID;
    v_mr2 UUID;
    v_mr3 UUID;
    v_mr_unrel UUID;
    v_mr_self UUID;

    v_alloc1 UUID;
    v_alloc2 UUID;
    v_alloc3 UUID;
    v_alloc_unrel UUID;
    v_alloc_self UUID;

    v_disp1 UUID;
    v_disp2 UUID;
    v_disp3 UUID;
    v_disp_self UUID;

    v_conv1 UUID;
    v_conv_unrel UUID;
    v_prop1 UUID;
    v_meet TIMESTAMPTZ := now() + interval '2 hours';

    v_res JSONB;
    v_p1 JSONB;
    v_p2 JSONB;
    v_p3 JSONB;
    v_err_open TEXT;
    v_err_claimed TEXT;
    v_err_missing TEXT;
    v_detail_text TEXT;
    v_ids UUID[];
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    PERFORM set_config('request.jwt.claims', '', true);

    PERFORM set_config('request.jwt.claim.sub', 'f1f11111-1111-4111-8111-111111111111', true);
    v_u1 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('M2CashUser', 'Bengaluru', 'en', NULL, true, true);
    v_i1 := (public.create_my_liquidity_intent('cash', 'upi', 2000000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'f1f12222-2222-4222-8222-222222222222', true);
    v_u2 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('M2UpiUser', 'Bengaluru', 'en', NULL, true, true);
    v_i2 := (public.create_my_liquidity_intent('upi', 'cash', 2000000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'f1f13333-3333-4333-8333-333333333333', true);
    v_mod_a := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('M2ModA', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'f1f14444-4444-4444-8444-444444444444', true);
    v_mod_b := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('M2ModB', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'f1f15555-5555-4555-8555-555555555555', true);
    v_admin := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('M2Admin', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'f1f16666-6666-4666-8666-666666666666', true);
    v_mod_part := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('M2ModPart', 'Bengaluru', 'en', NULL, true, true);
    v_i_part := (public.create_my_liquidity_intent('cash', 'upi', 300000, 'Koramangala, Bengaluru', 12.93, 77.62)->>'id')::uuid;

    RESET ROLE;
    UPDATE public.platform_users SET role = 'moderator' WHERE id IN (v_mod_a, v_mod_b, v_mod_part);
    UPDATE public.platform_users SET role = 'admin' WHERE id = v_admin;

    -- Create 3 disputed U1<->U2 exchanges, 1 unrelated active exchange, 1 self-mod dispute
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);

    -- Exchange 1
    PERFORM set_config('request.jwt.claim.sub', 'f1f12222-2222-4222-8222-222222222222', true);
    v_mr1 := (public.create_match_request(v_i2, v_i1, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'f1f11111-1111-4111-8111-111111111111', true);
    v_alloc1 := ((public.respond_to_match_request(v_mr1, 'accept')->'allocation')->>'id')::uuid;
    v_prop1 := ((public.propose_meeting_point(v_alloc1, 'Indiranagar Metro Gate', '100 Feet Road, Indiranagar SECRET ADDRESS', NULL, 12.978412, 77.640812, v_meet, true)->'allocation'->'location_proposals'->0)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'f1f12222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop1, 'approve');

    -- Exchange 2
    v_mr2 := (public.create_match_request(v_i2, v_i1, 200000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'f1f11111-1111-4111-8111-111111111111', true);
    v_alloc2 := ((public.respond_to_match_request(v_mr2, 'accept')->'allocation')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc2, 'CMH Coffee Spot', 'CMH Road Hidden Address', NULL, 12.9791, 77.6415, v_meet, true);
    PERFORM set_config('request.jwt.claim.sub', 'f1f12222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid, 'approve');

    -- Exchange 3
    v_mr3 := (public.create_match_request(v_i2, v_i1, 300000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'f1f11111-1111-4111-8111-111111111111', true);
    v_alloc3 := ((public.respond_to_match_request(v_mr3, 'accept')->'allocation')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc3, 'Domlur Plaza', 'Inner Ring Road Hidden', NULL, 12.9610, 77.6380, v_meet, true);
    PERFORM set_config('request.jwt.claim.sub', 'f1f12222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid, 'approve');

    -- Unrelated non-disputed Exchange 4
    v_mr_unrel := (public.create_match_request(v_i2, v_i1, 120000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'f1f11111-1111-4111-8111-111111111111', true);
    v_alloc_unrel := ((public.respond_to_match_request(v_mr_unrel, 'accept')->'allocation')->>'id')::uuid;

    -- Self-involved Exchange 5 (ModPart <-> U2)
    PERFORM set_config('request.jwt.claim.sub', 'f1f12222-2222-4222-8222-222222222222', true);
    v_mr_self := (public.create_match_request(v_i2, v_i_part, 150000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'f1f16666-6666-4666-8666-666666666666', true);
    v_alloc_self := ((public.respond_to_match_request(v_mr_self, 'accept')->'allocation')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_self, 'Koramangala Mall', '80 Feet Road', NULL, 12.935, 77.624, v_meet, true);
    PERFORM set_config('request.jwt.claim.sub', 'f1f12222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid, 'approve');

    -- Retrieve auto-created conversations & seed messages for disputed exchange 1 and unrelated exchange 4
    RESET ROLE;
    SELECT id INTO v_conv1 FROM public.conversations WHERE allocation_id = v_alloc1 AND status = 'active';
    SELECT id INTO v_conv_unrel FROM public.conversations WHERE allocation_id = v_alloc_unrel AND status = 'active';
    IF v_conv1 IS NULL OR v_conv_unrel IS NULL THEN
        RAISE EXCEPTION 'M2 setup failed: missing auto-created conversation for disputed or unrelated allocation';
    END IF;
    IF (SELECT count(*) FROM public.conversation_participants WHERE conversation_id = v_conv1 AND user_id IN (v_u1, v_u2)) <> 2
       OR (SELECT count(*) FROM public.conversation_participants WHERE conversation_id = v_conv_unrel AND user_id IN (v_u1, v_u2)) <> 2 THEN
        RAISE EXCEPTION 'M2 setup failed: missing auto-created participants for conversations';
    END IF;
    INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id) VALUES
        (v_conv1, v_u1, 'Dispute 1 cash message visible to assigned mod.', gen_random_uuid()),
        (v_conv1, v_u2, 'Dispute 1 UPI reply visible to assigned mod.', gen_random_uuid()),
        (v_conv_unrel, v_u2, 'UNRELATED_SECRET_MESSAGE_DO_NOT_LEAK', gen_random_uuid());

    -- Open disputes as participants
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'f1f11111-1111-4111-8111-111111111111', true);
    v_disp1 := ((public.open_exchange_dispute(v_alloc1, 'counterparty_no_show', 'First dispute description for M2.', gen_random_uuid())->'allocation'->'dispute')->>'id')::uuid;
    v_disp2 := ((public.open_exchange_dispute(v_alloc2, 'amount_mismatch', 'Second dispute description for M2.', gen_random_uuid())->'allocation'->'dispute')->>'id')::uuid;
    v_disp3 := ((public.open_exchange_dispute(v_alloc3, 'other', 'Third dispute description for M2.', gen_random_uuid())->'allocation'->'dispute')->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'f1f16666-6666-4666-8666-666666666666', true);
    v_disp_self := ((public.open_exchange_dispute(v_alloc_self, 'safety_incident', 'ModPart own dispute.', gen_random_uuid())->'allocation'->'dispute')->>'id')::uuid;

    -- Distinct created_at timestamps so cursor ordering is deterministic inside one tx
    RESET ROLE;
    UPDATE public.disputes SET created_at = now() - interval '30 minutes' WHERE id = v_disp1;
    UPDATE public.disputes SET created_at = now() - interval '20 minutes' WHERE id = v_disp2;
    UPDATE public.disputes SET created_at = now() - interval '10 minutes' WHERE id = v_disp3;
    UPDATE public.disputes SET created_at = now() - interval '5 minutes'  WHERE id = v_disp_self;

    -- ========================================================================
    -- A. get_my_moderation_capabilities() Matrix
    -- ========================================================================
    SET LOCAL ROLE authenticated;

    -- A1. Unauthenticated caller denied
    PERFORM set_config('request.jwt.claim.sub', '', true);
    BEGIN
        PERFORM public.get_my_moderation_capabilities();
        RAISE EXCEPTION 'M2 Capabilities failed: unauthenticated caller allowed';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- A2. Ordinary user (even at aal2) -> no privileged capabilities
    PERFORM set_config('request.jwt.claim.sub', 'f1f11111-1111-4111-8111-111111111111', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    v_res := public.get_my_moderation_capabilities();
    IF (v_res->>'can_access_moderation')::boolean
       OR (v_res->>'role') <> 'user'
       OR (v_res->>'reason') <> 'not_moderator' THEN
        RAISE EXCEPTION 'M2 Capabilities failed for ordinary user: %', v_res;
    END IF;

    -- A3. Moderator at aal1 -> denied privileged capabilities (`mfa_required`)
    PERFORM set_config('request.jwt.claim.sub', 'f1f13333-3333-4333-8333-333333333333', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    v_res := public.get_my_moderation_capabilities();
    IF (v_res->>'can_access_moderation')::boolean
       OR (v_res->>'aal_verified')::boolean
       OR (v_res->>'role') <> 'moderator'
       OR (v_res->>'reason') <> 'mfa_required' THEN
        RAISE EXCEPTION 'M2 Capabilities failed for aal1 moderator: %', v_res;
    END IF;

    -- A4. Active aal2 moderator -> authorized (non-admin)
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    v_res := public.get_my_moderation_capabilities();
    IF NOT (v_res->>'can_access_moderation')::boolean
       OR NOT (v_res->>'can_claim_disputes')::boolean
       OR NOT (v_res->>'can_resolve_disputes')::boolean
       OR (v_res->>'is_admin')::boolean
       OR (v_res->>'reason') <> 'authorized' THEN
        RAISE EXCEPTION 'M2 Capabilities failed for aal2 moderator: %', v_res;
    END IF;

    -- A5. Active aal2 admin -> authorized + is_admin = true
    PERFORM set_config('request.jwt.claim.sub', 'f1f15555-5555-4555-8555-555555555555', true);
    v_res := public.get_my_moderation_capabilities();
    IF NOT (v_res->>'can_access_moderation')::boolean
       OR NOT (v_res->>'is_admin')::boolean
       OR NOT (v_res->>'can_view_all_assigned')::boolean
       OR (v_res->>'reason') <> 'authorized' THEN
        RAISE EXCEPTION 'M2 Capabilities failed for aal2 admin: %', v_res;
    END IF;

    -- A6. Suspended / revoked moderator at aal2 -> no active capabilities
    RESET ROLE;
    UPDATE public.platform_users SET account_status = 'suspended' WHERE id = v_mod_a;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'f1f13333-3333-4333-8333-333333333333', true);
    v_res := public.get_my_moderation_capabilities();
    IF (v_res->>'can_access_moderation')::boolean
       OR (v_res->>'is_active')::boolean
       OR (v_res->>'reason') <> 'account_inactive' THEN
        RAISE EXCEPTION 'M2 Capabilities failed for suspended moderator: %', v_res;
    END IF;

    RESET ROLE;
    UPDATE public.platform_users SET account_status = 'active', role = 'user' WHERE id = v_mod_a;
    SET LOCAL ROLE authenticated;
    v_res := public.get_my_moderation_capabilities();
    IF (v_res->>'can_access_moderation')::boolean
       OR (v_res->>'role') <> 'user'
       OR (v_res->>'reason') <> 'not_moderator' THEN
        RAISE EXCEPTION 'M2 Capabilities failed for revoked moderator: %', v_res;
    END IF;
    RESET ROLE;
    UPDATE public.platform_users SET role = 'moderator' WHERE id = v_mod_a;

    -- ========================================================================
    -- B. get_moderator_dispute_queue(...) Authorization, Visibility & Pagination
    -- ========================================================================
    SET LOCAL ROLE authenticated;

    -- B1. Ordinary user & aal1 moderator rejected
    PERFORM set_config('request.jwt.claim.sub', 'f1f11111-1111-4111-8111-111111111111', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    BEGIN
        PERFORM public.get_moderator_dispute_queue();
        RAISE EXCEPTION 'M2 Queue failed: ordinary user accessed queue';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.sub', 'f1f13333-3333-4333-8333-333333333333', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    BEGIN
        PERFORM public.get_moderator_dispute_queue();
        RAISE EXCEPTION 'M2 Queue failed: aal1 moderator accessed queue';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Invalid filter / cursor / limit rejected cleanly
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    BEGIN
        PERFORM public.get_moderator_dispute_queue('bogus_filter');
        RAISE EXCEPTION 'M2 Queue failed: bogus filter accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM public.get_moderator_dispute_queue('open', 1, now(), NULL);
        RAISE EXCEPTION 'M2 Queue failed: half-cursor accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- Claim disp1 as Mod A, leave disp2 & disp3 open for now
    PERFORM public.claim_exchange_dispute(v_disp1, gen_random_uuid());

    -- Mod B sees ONLY unclaimed `open` disputes (disp2, disp3, disp_self) and CANNOT see Mod A's claimed disp1!
    PERFORM set_config('request.jwt.claim.sub', 'f1f14444-4444-4444-8444-444444444444', true);
    v_res := public.get_moderator_dispute_queue('active', 50);
    SELECT array_agg((elem->>'dispute_id')::uuid)
    INTO v_ids
    FROM jsonb_array_elements(v_res->'items') AS elem;

    IF v_disp1 = ANY(COALESCE(v_ids, '{}')) THEN
        RAISE EXCEPTION 'M2 Queue failed: unassigned Mod B enumerated Mod A claimed dispute!';
    END IF;
    IF NOT (v_disp2 = ANY(v_ids) AND v_disp3 = ANY(v_ids) AND v_disp_self = ANY(v_ids)) THEN
        RAISE EXCEPTION 'M2 Queue failed: Mod B missing expected open disputes: %', v_ids;
    END IF;

    -- Privacy check: Queue JSON must contain zero PII / coordinate / description leaks
    v_detail_text := v_res::text;
    IF v_detail_text ~ 'auth_user_id|phone|9501000|upi_id|exact_lat|exact_lng|SECRET ADDRESS|f1f11111|f1f12222' THEN
        RAISE EXCEPTION 'M2 Queue leaked forbidden sensitive data: %', v_detail_text;
    END IF;

    -- Self-involved dispute (`v_disp_self`) excluded for ModPart
    PERFORM set_config('request.jwt.claim.sub', 'f1f16666-6666-4666-8666-666666666666', true);
    v_res := public.get_moderator_dispute_queue('active', 50);
    SELECT array_agg((elem->>'dispute_id')::uuid) INTO v_ids FROM jsonb_array_elements(v_res->'items') AS elem;
    IF v_disp_self = ANY(COALESCE(v_ids, '{}')) THEN
        RAISE EXCEPTION 'M2 Queue failed: self-involved dispute visible to participant moderator';
    END IF;

    -- Stable deterministic keyset pagination across Mod B's visible 3 active rows (page size = 1)
    PERFORM set_config('request.jwt.claim.sub', 'f1f14444-4444-4444-8444-444444444444', true);
    v_p1 := public.get_moderator_dispute_queue('active', 1);
    v_p2 := public.get_moderator_dispute_queue(
        'active', 1,
        (v_p1->>'next_cursor_created_at')::timestamptz,
        (v_p1->>'next_cursor_id')::uuid
    );
    v_p3 := public.get_moderator_dispute_queue(
        'active', 1,
        (v_p2->>'next_cursor_created_at')::timestamptz,
        (v_p2->>'next_cursor_id')::uuid
    );
    IF NOT (v_p1->>'has_more')::boolean
       OR NOT (v_p2->>'has_more')::boolean
       OR (v_p3->>'has_more')::boolean
       OR (v_p1->'items'->0->>'dispute_id')::uuid <> v_disp2
       OR (v_p2->'items'->0->>'dispute_id')::uuid <> v_disp3
       OR (v_p3->'items'->0->>'dispute_id')::uuid <> v_disp_self THEN
        RAISE EXCEPTION 'M2 Queue pagination mismatch: p1=% p2=% p3=%', v_p1, v_p2, v_p3;
    END IF;

    -- Admin oversight visibility sees all 4 active non-self disputes (including Mod A's claimed disp1)
    PERFORM set_config('request.jwt.claim.sub', 'f1f15555-5555-4555-8555-555555555555', true);
    v_res := public.get_moderator_dispute_queue('active', 50);
    IF jsonb_array_length(v_res->'items') <> 4 THEN
        RAISE EXCEPTION 'M2 Queue failed: admin oversight expected 4 items, got %', v_res;
    END IF;

    -- ========================================================================
    -- C. get_moderator_dispute_detail(...) Assignment, Privacy & Anti-Oracle
    -- ========================================================================
    -- C1. Unassigned Mod B fails identically on open dispute, Mod A's claimed dispute, and random UUID
    PERFORM set_config('request.jwt.claim.sub', 'f1f14444-4444-4444-8444-444444444444', true);
    BEGIN
        PERFORM public.get_moderator_dispute_detail(v_disp2);
        RAISE EXCEPTION 'M2 Detail failed: unassigned mod read open dispute';
    EXCEPTION WHEN insufficient_privilege THEN v_err_open := SQLERRM;
    END;
    BEGIN
        PERFORM public.get_moderator_dispute_detail(v_disp1);
        RAISE EXCEPTION 'M2 Detail failed: unassigned mod read Mod A dispute';
    EXCEPTION WHEN insufficient_privilege THEN v_err_claimed := SQLERRM;
    END;
    BEGIN
        PERFORM public.get_moderator_dispute_detail(gen_random_uuid());
        RAISE EXCEPTION 'M2 Detail failed: random UUID allowed';
    EXCEPTION WHEN insufficient_privilege THEN v_err_missing := SQLERRM;
    END;
    IF v_err_open <> v_err_claimed OR v_err_claimed <> v_err_missing THEN
        RAISE EXCEPTION 'M2 Detail enumeration oracle detected: open=% claimed=% missing=%',
            v_err_open, v_err_claimed, v_err_missing;
    END IF;

    -- C2. Ordinary user & aal1 moderator rejected
    PERFORM set_config('request.jwt.claim.sub', 'f1f11111-1111-4111-8111-111111111111', true);
    BEGIN
        PERFORM public.get_moderator_dispute_detail(v_disp1);
        RAISE EXCEPTION 'M2 Detail failed: ordinary user accessed detail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.sub', 'f1f13333-3333-4333-8333-333333333333', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    BEGIN
        PERFORM public.get_moderator_dispute_detail(v_disp1);
        RAISE EXCEPTION 'M2 Detail failed: aal1 moderator accessed detail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- C3. Assigned active aal2 Mod A reads full scoped detail safely
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    v_res := public.get_moderator_dispute_detail(v_disp1);
    IF (v_res->'dispute'->>'id')::uuid <> v_disp1
       OR (v_res->'allocation'->>'id')::uuid <> v_alloc1
       OR (v_res->'participants'->'cash_provider'->>'public_id') !~ '^LEX-'
       OR (v_res->'participants'->'upi_provider'->>'public_id') !~ '^LEX-'
       OR jsonb_array_length(v_res->'messages') <> 2
       OR jsonb_array_length(v_res->'location_proposals') <> 1
       OR jsonb_array_length(v_res->'timeline') < 4 THEN
        RAISE EXCEPTION 'M2 Detail payload incomplete: %', v_res;
    END IF;

    -- Verify zero forbidden fields/PII/unrelated messages/coordinates in detail output
    v_detail_text := v_res::text;
    IF v_detail_text ~ 'UNRELATED_SECRET_MESSAGE_DO_NOT_LEAK|SECRET ADDRESS|12\.978412|77\.640812|auth_user_id|phone|9501000|upi_id|f1f11111|f1f12222|exact_lat|exact_lng|place_address' THEN
        RAISE EXCEPTION 'M2 Detail leaked forbidden sensitive/unrelated data: %', v_detail_text;
    END IF;

    -- Verify resolving as assigned Mod A continues working cleanly
    v_res := public.resolve_exchange_dispute(v_disp1, 'resolved_cancelled', 'Reviewed scoped chat & timeline, cancelling hold.', gen_random_uuid());
    IF (v_res->>'status') <> 'resolved_cancelled' THEN
        RAISE EXCEPTION 'M2 Regression failed: resolution after detail view failed: %', v_res;
    END IF;
END;
$$;

ROLLBACK;
