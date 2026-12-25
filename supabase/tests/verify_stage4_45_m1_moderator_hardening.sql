-- Stage 4.45 Batch M1 — Moderator Database Security Hardening Verification
-- Covers M1-A (MFA aal2), M1-B (audit_logs immutability), M1-C (dispute claim +
-- scoped message access), and M1-D (location_proposals / auth_user_id / temp share
-- defense-in-depth revocation) inside a rolled-back transaction.

BEGIN;

-- ============================================================================
-- 1. Static Privilege, Trigger, Policy & Search-Path Checks
-- ============================================================================
DO $$
DECLARE
    v_bad_fn_cnt INT;
    v_anon_exec_cnt INT;
    v_trg_cnt INT;
    v_audit_priv_cnt INT;
BEGIN
    SELECT count(*) INTO v_bad_fn_cnt
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
          '_current_jwt_aal',
          'is_moderator_or_admin',
          'is_admin_user',
          'prevent_audit_log_mutation',
          'claim_exchange_dispute',
          'resolve_exchange_dispute',
          'is_assigned_dispute_moderator_for_conversation',
          'is_assigned_dispute_moderator_for_session'
      )
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );
    IF v_bad_fn_cnt <> 0 THEN
        RAISE EXCEPTION 'M1 static check failed: % functions missing hardened SECURITY DEFINER/search_path', v_bad_fn_cnt;
    END IF;

    SELECT count(*) INTO v_anon_exec_cnt
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name IN (
          '_current_jwt_aal',
          'is_moderator_or_admin',
          'is_admin_user',
          'prevent_audit_log_mutation',
          'claim_exchange_dispute',
          'resolve_exchange_dispute',
          'is_assigned_dispute_moderator_for_conversation',
          'is_assigned_dispute_moderator_for_session'
      )
      AND grantee IN ('PUBLIC', 'anon');
    IF v_anon_exec_cnt <> 0 THEN
        RAISE EXCEPTION 'M1 static check failed: % PUBLIC/anon grants found', v_anon_exec_cnt;
    END IF;

    IF pg_catalog.has_function_privilege('authenticated', 'public._current_jwt_aal()', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'public.prevent_audit_log_mutation()', 'EXECUTE') THEN
        RAISE EXCEPTION 'M1 static check failed: internal M1 helper exposed to authenticated';
    END IF;

    SELECT count(*) INTO v_trg_cnt
    FROM pg_catalog.pg_trigger t
    JOIN pg_catalog.pg_class c ON c.oid = t.tgrelid
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'audit_logs'
      AND t.tgname IN ('trg_audit_logs_immutable_row', 'trg_audit_logs_immutable_truncate')
      AND NOT t.tgisinternal;
    IF v_trg_cnt <> 2 THEN
        RAISE EXCEPTION 'M1 static check failed: expected 2 audit_logs immutability triggers, found %', v_trg_cnt;
    END IF;

    SELECT count(*) INTO v_audit_priv_cnt
    FROM information_schema.role_table_grants
    WHERE table_schema = 'public'
      AND table_name = 'audit_logs'
      AND grantee IN ('PUBLIC', 'anon', 'authenticated')
      AND privilege_type IN ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER');
    IF v_audit_priv_cnt <> 0 THEN
        RAISE EXCEPTION 'M1 static check failed: unsafe write privileges on audit_logs (% rows)', v_audit_priv_cnt;
    END IF;
END;
$$;

-- ============================================================================
-- 2. End-to-End Security Behavioral Tests (M1-A, M1-B, M1-C, M1-D)
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
('eeee1111-1111-4111-8111-111111111111','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919401000001',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('eeee2222-2222-4222-8222-222222222222','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919401000002',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('eeee3333-3333-4333-8333-333333333333','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919401000003',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('eeee4444-4444-4444-8444-444444444444','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919401000004',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('eeee5555-5555-4555-8555-555555555555','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919401000005',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('eeee6666-6666-4666-8666-666666666666','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919401000006',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_u1 UUID;
    v_u2 UUID;
    v_mod_a UUID;
    v_mod_b UUID;
    v_admin UUID;
    v_mod_part UUID;

    v_i1_cash UUID;
    v_i2_upi UUID;
    v_i_part_cash UUID;

    v_mr_disp UUID;
    v_mr_unrel UUID;
    v_mr_self UUID;

    v_alloc_disp UUID;
    v_alloc_unrel UUID;
    v_alloc_self UUID;

    v_sess_disp UUID;
    v_sess_unrel UUID;
    v_conv_disp UUID;
    v_conv_unrel UUID;

    v_prop_disp UUID;
    v_prop_unrel UUID;
    v_dispute_id UUID;
    v_dispute_self UUID;

    v_res JSONB;
    v_res2 JSONB;
    v_cnt INT;
    v_claim_idem UUID := gen_random_uuid();
    v_resolve_idem UUID := gen_random_uuid();
    v_audit_sample_id UUID;
    v_audit_before_cnt BIGINT;
    v_meet_at TIMESTAMPTZ := now() + interval '2 hours';
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.aal', '', true);
    PERFORM set_config('request.jwt.claims', '', true);

    -- Provision ordinary users (`aal1`/empty preserved cleanly) + dedicated moderators/admin
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    v_u1 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('M1U1', 'Bengaluru', 'en', NULL, true, true);
    v_i1_cash := (public.create_my_liquidity_intent('cash', 'upi', 1000000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'eeee2222-2222-4222-8222-222222222222', true);
    v_u2 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('M1U2', 'Bengaluru', 'en', NULL, true, true);
    v_i2_upi := (public.create_my_liquidity_intent('upi', 'cash', 1200000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'eeee3333-3333-4333-8333-333333333333', true);
    v_mod_a := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('M1ModA', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'eeee4444-4444-4444-8444-444444444444', true);
    v_mod_b := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('M1ModB', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'eeee5555-5555-4555-8555-555555555555', true);
    v_admin := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('M1Admin', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'eeee6666-6666-4666-8666-666666666666', true);
    v_mod_part := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('M1ModPart', 'Bengaluru', 'en', NULL, true, true);
    v_i_part_cash := (public.create_my_liquidity_intent('cash', 'upi', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    RESET ROLE;
    UPDATE public.platform_users SET role = 'moderator' WHERE id IN (v_mod_a, v_mod_b, v_mod_part);
    UPDATE public.platform_users SET role = 'admin' WHERE id = v_admin;

    -- Build 3 exchanges as ordinary users (`aal1`):
    --   1) Disputed exchange between U1 & U2 (meeting_confirmed -> disputed) + active chat + residual temp share
    --   2) Unrelated active exchange between U1 & U2 (meeting_confirmed) + active chat
    --   3) Exchange involving ModPart & U2 (conflict-of-interest check)
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);

    -- 1) Disputed exchange
    PERFORM set_config('request.jwt.claim.sub', 'eeee2222-2222-4222-8222-222222222222', true);
    v_mr_disp := (public.create_match_request(v_i2_upi, v_i1_cash, 250000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    v_res := public.respond_to_match_request(v_mr_disp, 'accept');
    v_alloc_disp := ((v_res->'allocation')->>'id')::uuid;
    v_sess_disp := ((v_res->'allocation'->'exchange_session')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_disp, 'Metro Exit B', 'Indiranagar 100ft Rd', NULL, 12.9781, 77.6401, v_meet_at, true);
    v_prop_disp := ((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'eeee2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_disp, 'approve');

    -- 2) Unrelated non-disputed exchange
    v_mr_unrel := (public.create_match_request(v_i2_upi, v_i1_cash, 150000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    v_res := public.respond_to_match_request(v_mr_unrel, 'accept');
    v_alloc_unrel := ((v_res->'allocation')->>'id')::uuid;
    v_sess_unrel := ((v_res->'allocation'->'exchange_session')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_unrel, 'Private Unrelated Cafe', 'MG Road Secret Spot', NULL, 12.9755, 77.6066, v_meet_at, true);
    v_prop_unrel := ((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'eeee2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_unrel, 'approve');

    -- 3) ModPart self exchange
    v_mr_self := (public.create_match_request(v_i2_upi, v_i_part_cash, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'eeee6666-6666-4666-8666-666666666666', true);
    v_alloc_self := ((public.respond_to_match_request(v_mr_self, 'accept')->'allocation')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_self, 'Self Mod Park', 'Ulsoor, Bengaluru', NULL, 12.9810, 77.6280, v_meet_at, true);
    PERFORM set_config('request.jwt.claim.sub', 'eeee2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid, 'approve');

    -- Retrieve auto-created conversations & seed messages for both disputed and unrelated exchanges
    RESET ROLE;
    SELECT id INTO v_conv_disp FROM public.conversations WHERE allocation_id = v_alloc_disp AND status = 'active';
    SELECT id INTO v_conv_unrel FROM public.conversations WHERE allocation_id = v_alloc_unrel AND status = 'active';
    IF v_conv_disp IS NULL OR v_conv_unrel IS NULL THEN
        RAISE EXCEPTION 'M1 setup failed: missing auto-created conversation for disputed or unrelated allocation';
    END IF;
    IF (SELECT count(*) FROM public.conversation_participants WHERE conversation_id = v_conv_disp AND user_id IN (v_u1, v_u2)) <> 2
       OR (SELECT count(*) FROM public.conversation_participants WHERE conversation_id = v_conv_unrel AND user_id IN (v_u1, v_u2)) <> 2 THEN
        RAISE EXCEPTION 'M1 setup failed: missing auto-created participants for conversations';
    END IF;
    INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id) VALUES
        (v_conv_disp, v_u1, 'At Metro Exit B waiting with cash.', gen_random_uuid()),
        (v_conv_unrel, v_u2, 'Unrelated private exchange chat.', gen_random_uuid());

    -- Open disputes as participants (verifies ordinary participant workflow unaffected by aal1)
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    v_res := public.open_exchange_dispute(v_alloc_disp, 'counterparty_no_show', 'Peer did not show at Metro Exit B.', gen_random_uuid());
    v_dispute_id := ((v_res->'allocation'->'dispute')->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'eeee6666-6666-4666-8666-666666666666', true);
    v_res := public.open_exchange_dispute(v_alloc_self, 'other', 'Participant moderator opening self dispute.', gen_random_uuid());
    v_dispute_self := ((v_res->'allocation'->'dispute')->>'id')::uuid;

    -- Inject a stale/residual non-revoked temp location share on disputed session to verify resolution defense-in-depth scrub
    RESET ROLE;
    INSERT INTO public.temporary_location_shares (
        exchange_session_id, sharer_user_id, recipient_user_id,
        current_point, accuracy_meters, expires_at, status
    ) VALUES (
        v_sess_disp, v_u1, v_u2,
        extensions.ST_SetSRID(extensions.ST_MakePoint(77.6401, 12.9781), 4326)::extensions.geography,
        8, now() + interval '20 minutes', 'active'
    );

    -- ========================================================================
    -- M1-A: MFA `aal2` Enforcement Matrix
    -- ========================================================================
    SET LOCAL ROLE authenticated;

    -- 1. Unauthenticated caller denied
    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    BEGIN
        PERFORM public.claim_exchange_dispute(v_dispute_id, gen_random_uuid());
        RAISE EXCEPTION 'M1-A failed: unauthenticated caller allowed to claim';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- 2. Ordinary user even with aal2 denied
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    IF public.is_moderator_or_admin() THEN
        RAISE EXCEPTION 'M1-A failed: ordinary user treated as moderator';
    END IF;
    BEGIN
        PERFORM public.claim_exchange_dispute(v_dispute_id, gen_random_uuid());
        RAISE EXCEPTION 'M1-A failed: ordinary user claimed dispute';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM public.resolve_exchange_dispute(v_dispute_id, 'resolved_cancelled', 'Ordinary user illegal resolve');
        RAISE EXCEPTION 'M1-A failed: ordinary user resolved dispute';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- 3. Moderator with missing / aal1 / invalid aal denied
    PERFORM set_config('request.jwt.claim.sub', 'eeee3333-3333-4333-8333-333333333333', true);
    FOREACH v_res IN ARRAY ARRAY[to_jsonb(''::text), to_jsonb('aal1'::text), to_jsonb('aal3'::text)] LOOP
        PERFORM set_config('request.jwt.claim.aal', v_res #>> '{}', true);
        IF public.is_moderator_or_admin() THEN
            RAISE EXCEPTION 'M1-A failed: moderator with aal=% passed helper', v_res;
        END IF;
        BEGIN
            PERFORM public.claim_exchange_dispute(v_dispute_id, gen_random_uuid());
            RAISE EXCEPTION 'M1-A failed: moderator with aal=% claimed dispute', v_res;
        EXCEPTION WHEN insufficient_privilege THEN NULL;
        END;
        BEGIN
            PERFORM public.resolve_exchange_dispute(v_dispute_id, 'resolved_cancelled', 'Low aal resolve attempt');
            RAISE EXCEPTION 'M1-A failed: moderator with aal=% resolved dispute', v_res;
        EXCEPTION WHEN insufficient_privilege THEN NULL;
        END;
    END LOOP;

    -- 4. Admin with aal1 denied; with aal2 via full `request.jwt.claims` JSON succeeds on helper
    PERFORM set_config('request.jwt.claim.sub', 'eeee5555-5555-4555-8555-555555555555', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    IF public.is_admin_user() OR public.is_moderator_or_admin() THEN
        RAISE EXCEPTION 'M1-A failed: admin with aal1 passed checks';
    END IF;
    BEGIN
        PERFORM public.resolve_exchange_dispute(v_dispute_id, 'resolved_cancelled', 'Admin aal1 resolve attempt');
        RAISE EXCEPTION 'M1-A failed: admin with aal1 resolved dispute';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.aal', '', true);
    PERFORM set_config('request.jwt.claims', '{"sub":"eeee5555-5555-4555-8555-555555555555","role":"authenticated","aal":"aal2"}', true);
    IF NOT public.is_admin_user() OR NOT public.is_moderator_or_admin() THEN
        RAISE EXCEPTION 'M1-A failed: admin with JSON claims aal2 failed checks';
    END IF;
    PERFORM set_config('request.jwt.claims', '', true);

    -- 5. Suspended moderator even with aal2 denied
    RESET ROLE;
    UPDATE public.platform_users SET account_status = 'suspended' WHERE id = v_mod_a;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'eeee3333-3333-4333-8333-333333333333', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    IF public.is_moderator_or_admin() THEN
        RAISE EXCEPTION 'M1-A failed: suspended moderator passed helper';
    END IF;
    BEGIN
        PERFORM public.claim_exchange_dispute(v_dispute_id, gen_random_uuid());
        RAISE EXCEPTION 'M1-A failed: suspended moderator claimed dispute';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RESET ROLE;
    UPDATE public.platform_users SET account_status = 'active' WHERE id = v_mod_a;

    -- ========================================================================
    -- M1-C Part 1: Self-Moderation Block & Concurrency-Safe Dispute Claim
    -- ========================================================================
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);

    -- ModPart cannot claim dispute they participated in / opened
    PERFORM set_config('request.jwt.claim.sub', 'eeee6666-6666-4666-8666-666666666666', true);
    BEGIN
        PERFORM public.claim_exchange_dispute(v_dispute_self, gen_random_uuid());
        RAISE EXCEPTION 'M1-C failed: participant moderator claimed own dispute';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Before claim, Mod A cannot read disputed conversation messages via direct SELECT or RPC (nor location_proposals)!
    PERFORM set_config('request.jwt.claim.sub', 'eeee3333-3333-4333-8333-333333333333', true);
    BEGIN
        PERFORM count(*) FROM public.messages WHERE conversation_id = v_conv_disp;
        RAISE EXCEPTION 'M1-C failed: unclaimed moderator had direct SELECT on public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM public.get_moderator_dispute_detail(v_dispute_id);
        RAISE EXCEPTION 'M1-C failed: unclaimed moderator accessed get_moderator_dispute_detail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    SELECT count(*) INTO v_cnt FROM public.location_proposals WHERE exchange_session_id = v_sess_disp;
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'M1-D failed: unclaimed moderator saw % location_proposals', v_cnt;
    END IF;

    -- Mod A claims `v_dispute_id`
    v_res := public.claim_exchange_dispute(v_dispute_id, v_claim_idem);
    IF (v_res->>'status') <> 'under_review'
       OR (v_res->>'assigned_moderator_id')::uuid <> v_mod_a
       OR COALESCE(v_res->>'cash_provider_public_id', '') !~ '^LEX-' THEN
        RAISE EXCEPTION 'M1-C failed: invalid claim response %', v_res;
    END IF;

    -- Same key replay succeeds idempotently without duplicating audit_logs
    v_res2 := public.claim_exchange_dispute(v_dispute_id, v_claim_idem);
    IF v_res2 <> v_res THEN
        RAISE EXCEPTION 'M1-C failed: claim idempotent replay mismatch';
    END IF;
    SELECT count(*) INTO v_cnt FROM public.audit_logs WHERE target_id = v_dispute_id AND action = 'dispute.claimed';
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'M1-C failed: expected 1 dispute.claimed audit row, got %', v_cnt;
    END IF;

    -- Different key repeat by Mod A or claim attempt by Mod B fails cleanly
    BEGIN
        PERFORM public.claim_exchange_dispute(v_dispute_id, gen_random_uuid());
        RAISE EXCEPTION 'M1-C failed: duplicate claim without replay key succeeded';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.sub', 'eeee4444-4444-4444-8444-444444444444', true);
    BEGIN
        PERFORM public.claim_exchange_dispute(v_dispute_id, gen_random_uuid());
        RAISE EXCEPTION 'M1-C failed: Mod B claimed already-claimed dispute';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;
    BEGIN
        PERFORM public.resolve_exchange_dispute(v_dispute_id, 'resolved_cancelled', 'Mod B trying to hijack Mod A claimed dispute');
        RAISE EXCEPTION 'M1-C failed: Mod B resolved Mod A claimed dispute';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- ========================================================================
    -- M1-C Part 2 & M1-D: Scoped Message (RPC-Only), Location, and Auth UID Isolation
    -- ========================================================================
    -- Unassigned Mod B (active, aal2) is denied direct SELECT on messages, denied detail RPC, and sees 0 location proposals
    BEGIN
        PERFORM count(*) FROM public.messages WHERE conversation_id IN (v_conv_disp, v_conv_unrel);
        RAISE EXCEPTION 'M1-C failed: unassigned Mod B had direct SELECT on public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM public.get_moderator_dispute_detail(v_dispute_id);
        RAISE EXCEPTION 'M1-C failed: unassigned Mod B accessed detail RPC';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    SELECT count(*) INTO v_cnt FROM public.location_proposals WHERE id IN (v_prop_disp, v_prop_unrel);
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'M1-D failed: unassigned Mod B saw % location proposals', v_cnt;
    END IF;

    -- Assigned Mod A (active, aal2) is denied direct SELECT on messages (RPC-only), reads ONLY disputed messages via detail RPC & ONLY disputed location proposal (1)
    PERFORM set_config('request.jwt.claim.sub', 'eeee3333-3333-4333-8333-333333333333', true);
    BEGIN
        PERFORM count(*) FROM public.messages WHERE conversation_id = v_conv_disp;
        RAISE EXCEPTION 'M1-C failed: assigned Mod A retained direct SELECT on public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    v_res := public.get_moderator_dispute_detail(v_dispute_id);
    IF jsonb_array_length(v_res->'messages') <> 1
       OR (v_res->'messages'->0->>'body_text') <> 'At Metro Exit B waiting with cash.' THEN
        RAISE EXCEPTION 'M1-C failed: assigned Mod A detail RPC message mismatch %', v_res->'messages';
    END IF;
    BEGIN
        PERFORM public.get_conversation_messages(v_conv_unrel, NULL, 50);
        RAISE EXCEPTION 'M1-C failed: Mod A accessed unrelated conversation RPC';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    SELECT count(*) INTO v_cnt FROM public.location_proposals WHERE id = v_prop_disp;
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'M1-D failed: assigned Mod A expected 1 disputed proposal, saw %', v_cnt;
    END IF;
    SELECT count(*) INTO v_cnt FROM public.location_proposals WHERE id = v_prop_unrel;
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'M1-D failed: assigned Mod A enumerated % unrelated location proposals', v_cnt;
    END IF;

    -- Assigned Mod A with aal1 loses access to disputed detail RPC immediately
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    BEGIN
        PERFORM public.get_moderator_dispute_detail(v_dispute_id);
        RAISE EXCEPTION 'M1-C failed: aal1 Mod A retained disputed detail access';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);

    -- Mod A cannot insert into disputed messages (direct or via send_exchange_message RPC)
    BEGIN
        INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
        VALUES (v_conv_disp, v_mod_a, 'Moderator trying to write message', gen_random_uuid());
        RAISE EXCEPTION 'M1-C failed: moderator inserted message into disputed chat';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM public.send_exchange_message(v_conv_disp, 'Moderator trying RPC write', gen_random_uuid());
        RAISE EXCEPTION 'M1-C failed: moderator wrote message via RPC into disputed chat';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- M1-D: Mod A and Admin CANNOT read other users' platform_users / auth_user_id via table RLS
    SELECT count(*) INTO v_cnt FROM public.platform_users WHERE id <> v_mod_a;
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'M1-D failed: moderator read % other platform_users/auth_user_id rows', v_cnt;
    END IF;
    SELECT count(*) INTO v_cnt FROM public.platform_users WHERE id = v_mod_a;
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'M1-D failed: user lost own platform_users SELECT access';
    END IF;
    PERFORM set_config('request.jwt.claim.sub', 'eeee5555-5555-4555-8555-555555555555', true);
    SELECT count(*) INTO v_cnt FROM public.platform_users WHERE id <> v_admin;
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'M1-D failed: admin read % other platform_users/auth_user_id rows via RLS', v_cnt;
    END IF;

    -- Participants U1 retain access to both their conversations via get_conversation_messages RPC (direct SELECT stays denied)
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    BEGIN
        PERFORM count(*) FROM public.messages WHERE conversation_id IN (v_conv_disp, v_conv_unrel);
        RAISE EXCEPTION 'M1-C failed: participant retained direct SELECT on public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    IF jsonb_array_length(public.get_conversation_messages(v_conv_disp, NULL, 50)->'messages') <> 1
       OR jsonb_array_length(public.get_conversation_messages(v_conv_unrel, NULL, 50)->'messages') <> 1 THEN
        RAISE EXCEPTION 'M1-C failed: participant lost normal message visibility via RPC';
    END IF;

    -- ========================================================================
    -- M1-B & M1-D Resolution: Immutability, Residual Share Revocation & Replay
    -- ========================================================================
    PERFORM set_config('request.jwt.claim.sub', 'eeee3333-3333-4333-8333-333333333333', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    v_res := public.resolve_exchange_dispute(
        v_dispute_id,
        'resolved_cancelled',
        'Claimed and resolved cleanly by aal2 Mod A.',
        v_resolve_idem
    );
    IF (v_res->>'status') <> 'resolved_cancelled' THEN
        RAISE EXCEPTION 'M1 failed: expected resolved_cancelled, got %', v_res;
    END IF;

    -- Verify repeated idempotent resolve and scrubbed temporary_location_shares
    v_res2 := public.resolve_exchange_dispute(
        v_dispute_id,
        'resolved_cancelled',
        'Claimed and resolved cleanly by aal2 Mod A.',
        v_resolve_idem
    );
    IF v_res2 <> v_res THEN
        RAISE EXCEPTION 'M1 failed: idempotent resolve replay mismatch';
    END IF;

    RESET ROLE;
    SELECT count(*) INTO v_cnt
    FROM public.temporary_location_shares
    WHERE exchange_session_id = v_sess_disp
      AND status = 'revoked'
      AND current_point IS NULL
      AND revoked_at IS NOT NULL;
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'M1-D failed: residual temporary_location_share not scrubbed on resolution';
    END IF;

    -- Audit immutability checks under both `authenticated` AND table-owner (`RESET ROLE`)
    SELECT count(*) INTO v_audit_before_cnt FROM public.audit_logs;
    SELECT id INTO v_audit_sample_id FROM public.audit_logs ORDER BY created_at DESC LIMIT 1;
    SET LOCAL ROLE authenticated;
    BEGIN
        UPDATE public.audit_logs SET action = 'tampered' WHERE id = v_audit_sample_id;
        RAISE EXCEPTION 'M1-B failed: authenticated UPDATE succeeded on audit_logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        DELETE FROM public.audit_logs WHERE id = v_audit_sample_id;
        RAISE EXCEPTION 'M1-B failed: authenticated DELETE succeeded on audit_logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        TRUNCATE public.audit_logs;
        RAISE EXCEPTION 'M1-B failed: authenticated TRUNCATE succeeded on audit_logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    RESET ROLE;
    BEGIN
        UPDATE public.audit_logs SET action = 'tampered' WHERE id = v_audit_sample_id;
        RAISE EXCEPTION 'M1-B failed: row trigger failed to block UPDATE on audit_logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        DELETE FROM public.audit_logs WHERE id = v_audit_sample_id;
        RAISE EXCEPTION 'M1-B failed: row trigger failed to block DELETE on audit_logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        TRUNCATE public.audit_logs;
        RAISE EXCEPTION 'M1-B failed: statement trigger failed to block TRUNCATE on audit_logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    IF (SELECT count(*) FROM public.audit_logs) <> v_audit_before_cnt THEN
        RAISE EXCEPTION 'M1-B failed: audit_logs count mutated unexpectedly';
    END IF;
END;
$$;

ROLLBACK;
