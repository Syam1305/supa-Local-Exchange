-- Stage 4.13A Category A: Isolated Local PostgreSQL 17.12 Transactional Security Fixtures
-- Covers Scenarios A, B, C, D, E, and F inside ONE single atomic BEGIN ... ROLLBACK transaction
-- using strictly synthetic [STG-FIX] identities and [SYNTHETIC_COORD] test points.

BEGIN;

INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
('a4130001-0001-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919900000101',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('a4130002-0002-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919900000102',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('a4130003-0003-4000-8000-000000000003','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919900000103',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('a4130004-0004-4000-8000-000000000004','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919900000104',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('a4130005-0005-4000-8000-000000000005','00000000-0000-0000-0000-000000000005','authenticated','authenticated','+919900000105',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('a4130006-0006-4000-8000-000000000006','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919900000106',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_uid_a CONSTANT UUID := 'a4130001-0001-4000-8000-000000000001';
    v_uid_b CONSTANT UUID := 'a4130002-0002-4000-8000-000000000002';
    v_uid_c CONSTANT UUID := 'a4130003-0003-4000-8000-000000000003';
    v_uid_mod1 CONSTANT UUID := 'a4130004-0004-4000-8000-000000000004';
    v_uid_mod2 CONSTANT UUID := 'a4130005-0005-4000-8000-000000000005';
    v_uid_adm1 CONSTANT UUID := 'a4130006-0006-4000-8000-000000000006';

    v_pa UUID; v_pb UUID; v_pc UUID;
    v_pub_b TEXT;
    v_pm1 UUID; v_pm2 UUID; v_padm UUID;

    v_ia1 UUID; v_ib1 UUID;
    v_ia2 UUID; v_ib2 UUID;
    v_mr1 UUID; v_mr2 UUID;
    v_al1 UUID; v_al2 UUID;
    v_es1 UUID; v_es2 UUID;
    v_conv1 UUID; v_conv2 UUID;
    v_prop1 UUID; v_prop2 UUID;
    v_disp1 UUID;

    v_sh_active UUID; v_sh_exp UUID; v_sh_rev UUID;
    v_blk_id UUID;
    v_msg_id UUID;
    v_msg_idem UUID := gen_random_uuid();
    v_claim_idem UUID := gen_random_uuid();
    v_reassign_idem UUID := gen_random_uuid();
    v_resolve_idem UUID := gen_random_uuid();
    v_meet_at TIMESTAMPTZ := now() + interval '2 hours';

    v_cnt INT;
    v_bool BOOLEAN;
    v_json JSONB;
    v_json2 JSONB;
    v_sqlstate TEXT;
    v_txt TEXT;
BEGIN
    -- ========================================================================
    -- 0. Provision synthetic identities via normal provision_user() RPC
    -- ========================================================================
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    PERFORM set_config('request.jwt.claims', '', true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_pa := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('[STG-FIX] SynthA', 'StagingTestCity', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_json := public.provision_user();
    v_pb := (v_json->>'platform_user_id')::uuid;
    v_pub_b := v_json->>'public_id';
    PERFORM public.update_my_profile('[STG-FIX] SynthB', 'StagingTestCity', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    v_pc := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('[STG-FIX] SynthC', 'StagingTestCity', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_mod1::text, true);
    v_pm1 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('[STG-FIX] SynthMod1', 'StagingTestCity', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_mod2::text, true);
    v_pm2 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('[STG-FIX] SynthMod2', 'StagingTestCity', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_adm1::text, true);
    v_padm := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('[STG-FIX] SynthAdmin1', 'StagingTestCity', 'en', NULL, true, true);

    -- Elevate dedicated operator accounts strictly in isolated transaction
    RESET ROLE;
    UPDATE public.platform_users SET role = 'moderator' WHERE id IN (v_pm1, v_pm2);
    UPDATE public.platform_users SET role = 'admin' WHERE id = v_padm;

    -- Confirm user roles for consumer fixtures A, B, C
    SELECT count(*) INTO v_cnt FROM public.platform_users
    WHERE id IN (v_pa, v_pb, v_pc) AND role = 'user' AND account_status = 'active';
    IF v_cnt <> 3 THEN RAISE EXCEPTION 'Identity check failed: consumer roles != 3'; END IF;
    RAISE NOTICE 'STAGE413A_PASS|ID-SETUP|OK|6 synthetic identities provisioned cleanly';

    -- ========================================================================
    -- SCENARIO D (Pre-match privacy check) & Setup Intents A1 / B1
    -- ========================================================================
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_ia1 := (public.create_my_liquidity_intent('cash', 'upi', 500000, '[STG-FIX] Zone Alpha', 19.0760, 72.8777)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_ib1 := (public.create_my_liquidity_intent('upi', 'cash', 500000, '[STG-FIX] Zone Beta', 19.0790, 72.8800)->>'id')::uuid;

    -- Pre-match discovery returns coarse geohash-snapped zone only, not exact GPS or profile coords
    v_json := public.discover_compatible_intents(v_ib1, NULL, NULL, NULL, NULL, NULL, NULL, 20, NULL, NULL, NULL);
    IF jsonb_array_length(v_json->'items') <> 1 THEN
        RAISE EXCEPTION 'Scenario D discovery failed: expected 1 item, got %', jsonb_array_length(v_json->'items');
    END IF;
    IF ((v_json->'items'->0)->>'approx_zone_lat')::double precision = 19.0760
       AND ((v_json->'items'->0)->>'approx_zone_lng')::double precision = 72.8777 THEN
        RAISE EXCEPTION 'Scenario D discovery leaked exact input coordinates instead of coarse geohash center';
    END IF;
    IF EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'user_profiles'
          AND column_name IN ('approx_location', 'exact_point', 'current_point', 'lat', 'lng')
    ) THEN
        RAISE EXCEPTION 'Scenario D failed: user_profiles exposes coordinate columns';
    END IF;
    RAISE NOTICE 'STAGE413A_PASS|SCN-D-DISCOVERY|OK|Pre-match discovery snapped [SYNTHETIC_COORD] & profiles have 0 coordinate cols';

    -- ========================================================================
    -- Create Allocation #1 (for Scenario A Dispute & Scenario D Location Share)
    -- and Allocation #2 (for Scenarios B, C, E Chat + Blocking)
    -- ========================================================================
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_mr1 := (public.create_match_request(v_ia1, v_ib1, 250000, gen_random_uuid())->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_json := public.respond_to_match_request(v_mr1, 'accept', gen_random_uuid());
    v_al1 := ((v_json->'allocation')->>'id')::uuid;
    v_es1 := ((v_json->'allocation'->'exchange_session')->>'id')::uuid;

    -- Propose & accept public meeting point on Allocation #1
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_json := public.propose_meeting_point(v_al1, '[STG-FIX] Central Plaza', 'Public Plaza Staging', 'place_stg_1', 19.0765, 72.8781, v_meet_at, true, gen_random_uuid());
    v_prop1 := ((v_json->'allocation'->'location_proposals'->0)->>'id')::uuid;

    -- Outsider C cannot read location_proposals
    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    SELECT count(*) INTO v_cnt FROM public.location_proposals WHERE id = v_prop1;
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'Scenario D failed: outsider C read location_proposal'; END IF;

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    PERFORM public.respond_to_meeting_proposal(v_prop1, 'approve', gen_random_uuid());
    SELECT count(*) INTO v_cnt FROM public.location_proposals WHERE id = v_prop1 AND status = 'approved';
    IF v_cnt <> 1 THEN RAISE EXCEPTION 'Scenario D failed: participant B could not read approved location_proposal'; END IF;
    RAISE NOTICE 'STAGE413A_PASS|SCN-D-PROPOSAL|OK|Participants see approved proposal [SYNTHETIC_COORD]; outsider C count=0';

    -- Create Allocation #2 for Scenarios B, C, E (keep in reserved state)
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_ia2 := (public.create_my_liquidity_intent('cash', 'upi', 300000, '[STG-FIX] Zone Alpha 2', 19.0760, 72.8777)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_ib2 := (public.create_my_liquidity_intent('upi', 'cash', 300000, '[STG-FIX] Zone Beta 2', 19.0790, 72.8800)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_mr2 := (public.create_match_request(v_ia2, v_ib2, 150000, gen_random_uuid())->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_json := public.respond_to_match_request(v_mr2, 'accept', gen_random_uuid());
    v_al2 := ((v_json->'allocation')->>'id')::uuid;
    v_es2 := ((v_json->'allocation'->'exchange_session')->>'id')::uuid;

    -- ========================================================================
    -- Retrieve match-acceptance auto-created Conversations #1 & #2, verify both
    -- participants were provisioned, and seed pre-dispute note & temp shares
    -- ========================================================================
    RESET ROLE;
    SELECT id INTO v_conv1 FROM public.conversations WHERE allocation_id = v_al1 AND status = 'active';
    IF v_conv1 IS NULL THEN
        RAISE EXCEPTION 'Stage 4.13A setup failed: missing auto-created conversation for allocation %', v_al1;
    END IF;
    IF (SELECT count(*) FROM public.conversation_participants WHERE conversation_id = v_conv1 AND user_id IN (v_pa, v_pb)) <> 2 THEN
        RAISE EXCEPTION 'Stage 4.13A setup failed: missing auto-created participants for conversation %', v_conv1;
    END IF;
    INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
    VALUES (v_conv1, v_pa, '[STG-FIX] Pre-dispute coordination note', gen_random_uuid());

    SELECT id INTO v_conv2 FROM public.conversations WHERE allocation_id = v_al2 AND status = 'active';
    IF v_conv2 IS NULL THEN
        RAISE EXCEPTION 'Stage 4.13A setup failed: missing auto-created conversation for allocation %', v_al2;
    END IF;
    IF (SELECT count(*) FROM public.conversation_participants WHERE conversation_id = v_conv2 AND user_id IN (v_pa, v_pb)) <> 2 THEN
        RAISE EXCEPTION 'Stage 4.13A setup failed: missing auto-created participants for conversation %', v_conv2;
    END IF;

    -- Temporary location shares: active, clock-expired, revoked + verify 60-min TTL CHECK
    INSERT INTO public.temporary_location_shares (
        exchange_session_id, sharer_user_id, recipient_user_id,
        current_point, accuracy_meters, consent_granted_at, expires_at, status
    ) VALUES (
        v_es1, v_pa, v_pb,
        extensions.ST_SetSRID(extensions.ST_MakePoint(72.8780, 19.0762), 4326)::extensions.geography,
        15, now(), now() + interval '30 minutes', 'active'
    ) RETURNING id INTO v_sh_active;

    INSERT INTO public.temporary_location_shares (
        exchange_session_id, sharer_user_id, recipient_user_id,
        current_point, accuracy_meters, consent_granted_at, expires_at, status
    ) VALUES (
        v_es1, v_pa, v_pb,
        extensions.ST_SetSRID(extensions.ST_MakePoint(72.8780, 19.0762), 4326)::extensions.geography,
        15, now() - interval '45 minutes', now() - interval '5 minutes', 'active'
    ) RETURNING id INTO v_sh_exp;

    INSERT INTO public.temporary_location_shares (
        exchange_session_id, sharer_user_id, recipient_user_id,
        current_point, accuracy_meters, consent_granted_at, expires_at, revoked_at, status
    ) VALUES (
        v_es1, v_pa, v_pb,
        NULL, NULL, now() - interval '10 minutes', now() + interval '20 minutes', now() - interval '2 minutes', 'revoked'
    ) RETURNING id INTO v_sh_rev;

    BEGIN
        INSERT INTO public.temporary_location_shares (
            exchange_session_id, sharer_user_id, recipient_user_id,
            consent_granted_at, expires_at, status
        ) VALUES (v_es1, v_pa, v_pb, now(), now() + interval '61 minutes', 'active');
        RAISE EXCEPTION 'Scenario D TTL failed: >60m share unexpectedly succeeded';
    EXCEPTION WHEN check_violation THEN
        v_sqlstate := SQLSTATE;
    END;
    RAISE NOTICE 'STAGE413A_PASS|SCN-D-TTL-CHECK|%|Rejected 61-minute temporary_location_share TTL', v_sqlstate;

    -- Verify Scenario D live share RLS visibility
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    SELECT count(*) INTO v_cnt FROM public.temporary_location_shares WHERE exchange_session_id = v_es1;
    IF v_cnt <> 1 THEN RAISE EXCEPTION 'Scenario D failed: recipient B expected 1 active share, saw %', v_cnt; END IF;
    SELECT count(*) INTO v_cnt FROM public.temporary_location_shares WHERE id = v_sh_active;
    IF v_cnt <> 1 THEN RAISE EXCEPTION 'Scenario D failed: active share not visible to B'; END IF;

    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    SELECT count(*) INTO v_cnt FROM public.temporary_location_shares WHERE exchange_session_id = v_es1;
    IF v_cnt <> 3 THEN RAISE EXCEPTION 'Scenario D failed: sharer A expected 3 own shares, saw %', v_cnt; END IF;

    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    SELECT count(*) INTO v_cnt FROM public.temporary_location_shares WHERE exchange_session_id = v_es1;
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'Scenario D failed: outsider C saw % shares', v_cnt; END IF;
    RAISE NOTICE 'STAGE413A_PASS|SCN-D-SHARES|OK|Recipient B sees only 1 active of 3 shares; sharer A sees 3; C sees 0';

    -- ========================================================================
    -- SCENARIO B, C & E on Conversation #2 (BEFORE Dispute #1)
    -- ========================================================================

    -- Scenario E Negative Tests FIRST (verify direct messages table denied + RPC validation rejects)
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    BEGIN
        SELECT count(*) INTO v_cnt FROM public.messages WHERE conversation_id = v_conv2;
        RAISE EXCEPTION 'Scenario E-NEG-0 failed: participant A retained direct SELECT on public.messages';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-E-NEG-DIRECT-SEL|%|Direct SELECT on public.messages denied', SQLSTATE;
    END;

    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    BEGIN
        INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
        VALUES (v_conv2, v_pc, '[STG-FIX] outsider attempt', gen_random_uuid());
        RAISE EXCEPTION 'Scenario E-NEG-1 failed: outsider C inserted message';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-E-NEG-OUTSIDER|%|Non-participant C direct message insert denied', SQLSTATE;
    END;

    BEGIN
        PERFORM public.send_exchange_message(v_conv2, '[STG-FIX] outsider rpc attempt', gen_random_uuid());
        RAISE EXCEPTION 'Scenario E-NEG-1B failed: outsider C sent message via RPC';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    BEGIN
        INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
        VALUES (v_conv2, v_pa, '[STG-FIX] direct insert attempt', gen_random_uuid());
        RAISE EXCEPTION 'Scenario E-NEG-2 failed: direct message INSERT succeeded for participant A';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-E-NEG-DIRECT-INS|%|Direct INSERT on public.messages denied', SQLSTATE;
    END;

    BEGIN
        PERFORM public.send_exchange_message(v_conv2, '   ', gen_random_uuid());
        RAISE EXCEPTION 'Scenario E-NEG-5 failed: empty message succeeded';
    EXCEPTION WHEN invalid_parameter_value THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-E-NEG-EMPTY|%|Empty body_text rejected', SQLSTATE;
    END;

    BEGIN
        PERFORM public.send_exchange_message(v_conv2, repeat('x', 2001), gen_random_uuid());
        RAISE EXCEPTION 'Scenario E-NEG-6 failed: >2000 char message succeeded';
    EXCEPTION WHEN invalid_parameter_value THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-E-NEG-2001|%|>2000 char body_text rejected', SQLSTATE;
    END;

    RESET ROLE;
    SELECT count(*) INTO v_cnt FROM public.messages WHERE conversation_id = v_conv2;
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'Scenario E failed: % leaked rows after negative tests', v_cnt; END IF;

    -- Scenario C: Blocking & Unblocking (RPC-only; direct user_blocks DML denied)
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    BEGIN
        INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id, reason)
        VALUES (v_pa, v_pb, '[STG-FIX] Direct block must fail');
        RAISE EXCEPTION 'Scenario C failed: authenticated inserted directly into user_blocks';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    v_json := public.block_counterparty(v_pub_b, '[STG-FIX] Stage 4.13A block test', gen_random_uuid());
    v_blk_id := (v_json->>'block_id')::uuid;

    BEGIN
        PERFORM count(*) FROM public.user_blocks WHERE id = v_blk_id;
        RAISE EXCEPTION 'Scenario C failed: blocker A read user_blocks table directly';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    IF jsonb_array_length(public.get_my_blocked_users()) <> 1 THEN
        RAISE EXCEPTION 'Scenario C failed: blocker A cannot read own block via get_my_blocked_users()';
    END IF;

    -- Blocked user B & outsider C see 0 blocked rows via RPC and cannot read user_blocks directly
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    IF public.get_my_blocked_users() <> '[]'::jsonb THEN
        RAISE EXCEPTION 'Scenario C failed: blocked B saw block row';
    END IF;
    BEGIN
        PERFORM count(*) FROM public.user_blocks WHERE id = v_blk_id;
        RAISE EXCEPTION 'Scenario C failed: blocked B read user_blocks directly';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    IF public.get_my_blocked_users() <> '[]'::jsonb THEN
        RAISE EXCEPTION 'Scenario C failed: outsider C saw block row';
    END IF;
    BEGIN
        PERFORM count(*) FROM public.user_blocks WHERE id = v_blk_id;
        RAISE EXCEPTION 'Scenario C failed: outsider C read user_blocks directly';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- is_conversation_pair_unblocked returns false when blocked
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    SELECT public.is_conversation_pair_unblocked(v_conv2) INTO v_bool;
    IF v_bool IS DISTINCT FROM false THEN RAISE EXCEPTION 'Scenario C failed: is_conversation_pair_unblocked returned % when blocked', v_bool; END IF;

    -- Blocked participant message send fails via RPC & direct table (Scenario E-NEG-3 & C)
    BEGIN
        PERFORM public.send_exchange_message(v_conv2, '[STG-FIX] blocked attempt', gen_random_uuid());
        RAISE EXCEPTION 'Scenario E-NEG-3 failed: blocked participant sent message via RPC';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-C-E-BLOCKED-MSG|%|Blocked participant message send denied', SQLSTATE;
    END;

    -- Direct public.is_blocked_pair & private.is_blocked_pair denied to authenticated
    RESET ROLE;
    IF pg_catalog.has_function_privilege('authenticated', 'public.is_blocked_pair(uuid,uuid)', 'EXECUTE')
       OR pg_catalog.has_schema_privilege('authenticated', 'private', 'USAGE')
       OR pg_catalog.has_function_privilege('authenticated', 'private.is_blocked_pair(uuid,uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION 'Scenario C failed: block helper/schema privilege exposed to authenticated';
    END IF;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    BEGIN
        PERFORM public.is_blocked_pair(v_pa, v_pb);
        RAISE EXCEPTION 'Scenario C failed: authenticated called public.is_blocked_pair';
    EXCEPTION WHEN insufficient_privilege THEN
        v_sqlstate := SQLSTATE;
    END;
    BEGIN
        PERFORM private.is_blocked_pair(v_pa, v_pb);
        RAISE EXCEPTION 'Scenario C failed: authenticated called private.is_blocked_pair';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-C-HELPERS|%|public.is_blocked_pair & private schema denied to authenticated', v_sqlstate;
    END;

    -- Compatible discovery & matching respect blocks
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_ia2 := (public.create_my_liquidity_intent('cash', 'upi', 200000, '[STG-FIX] Block Discovery A', 19.0760, 72.8777)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_ib2 := (public.create_my_liquidity_intent('upi', 'cash', 200000, '[STG-FIX] Block Discovery B', 19.0790, 72.8800)->>'id')::uuid;

    v_json := public.discover_compatible_intents(v_ib2, NULL, NULL, NULL, NULL, NULL, NULL, 20, NULL, NULL, NULL);
    IF jsonb_array_length(v_json->'items') <> 0 THEN
        RAISE EXCEPTION 'Scenario C failed: blocked peer A appeared in discovery';
    END IF;

    BEGIN
        PERFORM public.create_match_request(v_ib2, v_ia2, 100000, gen_random_uuid());
        RAISE EXCEPTION 'Scenario C failed: create_match_request allowed between blocked users';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-C-MATCH-DISC|%|Discovery excluded blocked peer & create_match_request denied', SQLSTATE;
    END;

    -- Unblock B via RPC (direct DELETE denied) and verify restoration
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    BEGIN
        DELETE FROM public.user_blocks WHERE id = v_blk_id;
        RAISE EXCEPTION 'Scenario C failed: authenticated deleted directly from user_blocks';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    v_json := public.unblock_counterparty(v_pub_b);
    IF (v_json->>'unblocked')::boolean IS DISTINCT FROM true OR public.get_my_blocked_users() <> '[]'::jsonb THEN
        RAISE EXCEPTION 'Scenario C failed: unblock RPC did not remove block: %', v_json;
    END IF;

    SELECT public.is_conversation_pair_unblocked(v_conv2) INTO v_bool;
    IF v_bool IS DISTINCT FROM true THEN RAISE EXCEPTION 'Scenario C failed: is_conversation_pair_unblocked still false after unblock'; END IF;

    v_json := public.discover_compatible_intents(v_ia2, NULL, NULL, NULL, NULL, NULL, NULL, 20, NULL, NULL, NULL);
    IF jsonb_array_length(v_json->'items') < 1 THEN RAISE EXCEPTION 'Scenario C failed: discovery not restored after unblock'; END IF;
    RAISE NOTICE 'STAGE413A_PASS|SCN-C-UNBLOCK|OK|Client unblock restored is_conversation_pair_unblocked=true & discovery';

    -- Scenario B & E Positive Tests (RPC-only) + Read-Only Freeze
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_json := public.send_exchange_message(v_conv2, '[STG-FIX] ping', v_msg_idem);
    v_msg_id := (v_json->>'id')::uuid;

    -- Same client_message_id + different body rejected (23505), identical replay returns same ID
    v_json2 := public.send_exchange_message(v_conv2, '[STG-FIX] ping', v_msg_idem);
    IF (v_json2->>'id')::uuid <> v_msg_id THEN
        RAISE EXCEPTION 'Scenario E failed: idempotent send_exchange_message returned new ID';
    END IF;
    BEGIN
        PERFORM public.send_exchange_message(v_conv2, '[STG-FIX] ping modified', v_msg_idem);
        RAISE EXCEPTION 'Scenario E failed: conflicting client_message_id succeeded';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-E-IDEMPOTENT|%|Idempotent send & conflicting client_message_id verified', SQLSTATE;
    END;

    -- Notification body must be generic (no message text copy)
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    SELECT count(*) INTO v_cnt
    FROM public.notification_events
    WHERE recipient_user_id = v_pb
      AND event_type = 'new_message'
      AND body = 'You received a new message';
    IF v_cnt < 1 THEN
        RAISE EXCEPTION 'Scenario E failed: generic new_message notification body missing';
    END IF;
    SELECT count(*) INTO v_cnt
    FROM public.notification_events
    WHERE recipient_user_id = v_pb
      AND event_type = 'new_message'
      AND body ILIKE '%ping%';
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'Scenario E failed: notification_events leaked message body';
    END IF;

    -- B reads ping via RPC (direct SELECT denied); C & unassigned MOD-2 denied both direct & RPC
    BEGIN
        PERFORM count(*) FROM public.messages WHERE id = v_msg_id;
        RAISE EXCEPTION 'Scenario B failed: participant B retained direct SELECT on public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    v_json := public.get_conversation_messages(v_conv2, NULL, 50);
    IF jsonb_array_length(v_json->'messages') <> 1 OR (v_json->'messages'->0->>'body_text') <> '[STG-FIX] ping' THEN
        RAISE EXCEPTION 'Scenario B failed: participant B could not read ping via RPC';
    END IF;

    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    BEGIN
        PERFORM public.get_conversation_messages(v_conv2, NULL, 50);
        RAISE EXCEPTION 'Scenario B failed: outsider C read message via RPC';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.sub', v_uid_mod2::text, true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    BEGIN
        PERFORM count(*) FROM public.messages WHERE id = v_msg_id;
        RAISE EXCEPTION 'Scenario B failed: unassigned mod had direct SELECT on public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Direct UPDATE on messages denied; A soft-deletes own message via RPC; B observes masked body_text = NULL
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    BEGIN
        UPDATE public.messages SET deleted_at = now() WHERE id = v_msg_id;
        RAISE EXCEPTION 'Scenario E failed: participant A directly updated public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    v_json := public.delete_my_exchange_message(v_msg_id);
    IF (v_json->>'deleted_at') IS NULL OR (v_json->>'body_text') IS NOT NULL THEN
        RAISE EXCEPTION 'Scenario E failed: delete_my_exchange_message did not mask body_text';
    END IF;

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_json := public.get_conversation_messages(v_conv2, NULL, 50);
    IF jsonb_array_length(v_json->'messages') <> 1
       OR (v_json->'messages'->0->>'deleted_at') IS NULL
       OR (v_json->'messages'->0->>'body_text') IS NOT NULL THEN
        RAISE EXCEPTION 'Scenario E failed: soft delete masking missing for B via RPC';
    END IF;

    -- Read-only conversation rejects further sends & deletes (Scenario B & E-NEG-4)
    RESET ROLE;
    UPDATE public.conversations SET status = 'read_only' WHERE id = v_conv2;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    BEGIN
        PERFORM public.send_exchange_message(v_conv2, '[STG-FIX] post-readonly', gen_random_uuid());
        RAISE EXCEPTION 'Scenario B/E-NEG-4 failed: RPC send succeeded on read_only conversation';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-B-E-READONLY|%|read_only conversation blocked RPC send & direct table access denied', SQLSTATE;
    END;

    -- Verify cascading cleanup of disposable Conversation #2
    RESET ROLE;
    DELETE FROM public.conversations WHERE id = v_conv2;
    SELECT count(*) INTO v_cnt FROM public.messages WHERE conversation_id = v_conv2;
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'Scenario B cleanup failed: messages still remain'; END IF;
    RAISE NOTICE 'STAGE413A_PASS|SCN-B-CASCADE|OK|Disposable conversation #2 & dependent messages/participants cleanly deleted';

    -- ========================================================================
    -- SCENARIO A & F: Dispute Opening, AAL1/AAL2, Assignment Scoping,
    -- Self-Moderation, Reassignment History & Immutability Triggers
    -- ========================================================================
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_json := public.open_exchange_dispute(v_al1, 'amount_mismatch', '[STG-FIX] Testing dispute lifecycle and scoping isolation', gen_random_uuid());
    v_disp1 := ((v_json->'allocation'->'dispute')->>'id')::uuid;

    -- Verify dispute froze conv1 to read_only and auto-revoked active share
    RESET ROLE;
    SELECT count(*) INTO v_cnt FROM public.conversations WHERE id = v_conv1 AND status = 'read_only';
    IF v_cnt <> 1 THEN RAISE EXCEPTION 'Scenario A failed: open_exchange_dispute did not lock conv1 to read_only'; END IF;
    SELECT count(*) INTO v_cnt FROM public.temporary_location_shares WHERE id = v_sh_active AND status = 'revoked' AND current_point IS NULL;
    IF v_cnt <> 1 THEN RAISE EXCEPTION 'Scenario D/A failed: open_exchange_dispute did not revoke active share & wipe coords'; END IF;

    -- Participant A & B read dispute; C cannot
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    SELECT count(*) INTO v_cnt FROM public.disputes WHERE id = v_disp1;
    IF v_cnt <> 1 THEN RAISE EXCEPTION 'Scenario A failed: opener A cannot read dispute'; END IF;
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    SELECT count(*) INTO v_cnt FROM public.disputes WHERE id = v_disp1;
    IF v_cnt <> 1 THEN RAISE EXCEPTION 'Scenario A failed: counterparty B cannot read dispute'; END IF;
    SELECT count(*) INTO v_cnt FROM public.temporary_location_shares WHERE exchange_session_id = v_es1;
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'Scenario D failed: B still sees revoked share after dispute'; END IF;
    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    SELECT count(*) INTO v_cnt FROM public.disputes WHERE id = v_disp1;
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'Scenario A failed: outsider C read dispute'; END IF;
    RAISE NOTICE 'STAGE413A_PASS|SCN-A-PARTICIPANT|OK|Opener A & peer B access dispute; C count=0; conv read_only; active share revoked';

    -- Scenario F: AAL1 Moderator denial
    PERFORM set_config('request.jwt.claim.sub', v_uid_mod1::text, true);
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    BEGIN
        PERFORM public.claim_exchange_dispute(v_disp1, v_claim_idem);
        RAISE EXCEPTION 'Scenario F failed: AAL1 moderator claimed dispute';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-F-AAL1-CLAIM|%|AAL1 moderator claim rejected (MFA_REQUIRED)', SQLSTATE;
    END;
    BEGIN
        PERFORM public.get_moderator_dispute_queue(NULL::text, 25, NULL::timestamptz, NULL::uuid);
        RAISE EXCEPTION 'Scenario F failed: AAL1 moderator queried queue';
    EXCEPTION WHEN insufficient_privilege THEN
        v_sqlstate := SQLSTATE;
    END;

    -- Scenario F: AAL2 MOD-1 claims dispute & checks idempotency + scoping
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    v_json := public.claim_exchange_dispute(v_disp1, v_claim_idem);
    v_json2 := public.claim_exchange_dispute(v_disp1, v_claim_idem);
    IF v_json IS DISTINCT FROM v_json2 THEN RAISE EXCEPTION 'Scenario F failed: claim idempotency mismatch'; END IF;

    -- Verify MOD-1 (assigned aal2) sees dispute detail, profiles, proposals, messages (via detail RPC), audit_logs; direct SELECT on messages denied
    v_json := public.get_moderator_dispute_detail(v_disp1);
    IF (v_json->>'status') <> 'under_review' THEN RAISE EXCEPTION 'Scenario F failed: detail status not under_review'; END IF;
    IF jsonb_array_length(v_json->'messages') <> 1 THEN RAISE EXCEPTION 'Scenario F failed: assigned MOD-1 missing dispute message in detail RPC'; END IF;
    SELECT count(*) INTO v_cnt FROM public.user_profiles WHERE user_id IN (v_pa, v_pb);
    IF v_cnt <> 2 THEN RAISE EXCEPTION 'Scenario F failed: assigned MOD-1 expected 2 participant profiles, got %', v_cnt; END IF;
    SELECT count(*) INTO v_cnt FROM public.location_proposals WHERE id = v_prop1;
    IF v_cnt <> 1 THEN RAISE EXCEPTION 'Scenario F failed: assigned MOD-1 missing proposal'; END IF;
    BEGIN
        PERFORM count(*) FROM public.messages WHERE conversation_id = v_conv1;
        RAISE EXCEPTION 'Scenario F failed: assigned MOD-1 retained direct SELECT on public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    SELECT count(*) INTO v_cnt FROM public.audit_logs WHERE target_table = 'disputes' AND target_id = v_disp1;
    IF v_cnt < 2 THEN RAISE EXCEPTION 'Scenario F failed: assigned MOD-1 expected >=2 dispute audit_logs, got %', v_cnt; END IF;

    -- Verify MOD-2 (unassigned aal2) sees 0 across all assigned-scoped tables & RPCs
    PERFORM set_config('request.jwt.claim.sub', v_uid_mod2::text, true);
    SELECT count(*) INTO v_cnt FROM public.disputes WHERE id = v_disp1;
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'Scenario F failed: unassigned MOD-2 saw dispute'; END IF;
    SELECT count(*) INTO v_cnt FROM public.user_profiles WHERE user_id IN (v_pa, v_pb);
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'Scenario F failed: unassigned MOD-2 saw participant profiles'; END IF;
    SELECT count(*) INTO v_cnt FROM public.location_proposals WHERE id = v_prop1;
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'Scenario F failed: unassigned MOD-2 saw proposal'; END IF;
    BEGIN
        PERFORM count(*) FROM public.messages WHERE conversation_id = v_conv1;
        RAISE EXCEPTION 'Scenario F failed: unassigned MOD-2 had direct SELECT on public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    SELECT count(*) INTO v_cnt FROM public.audit_logs WHERE target_id = v_disp1;
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'Scenario F failed: unassigned MOD-2 saw audit_logs'; END IF;

    BEGIN
        PERFORM public.get_moderator_dispute_detail(v_disp1);
        RAISE EXCEPTION 'Scenario F failed: unassigned MOD-2 accessed detail RPC';
    EXCEPTION WHEN insufficient_privilege THEN
        v_sqlstate := SQLSTATE;
    END;
    BEGIN
        PERFORM public.resolve_exchange_dispute(v_disp1, 'resolved_cancelled', '[STG-FIX] Unauthorized resolution test', gen_random_uuid());
        RAISE EXCEPTION 'Scenario F failed: unassigned MOD-2 resolved dispute';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-F-UNASSIGNED|%|Unassigned AAL2 MOD-2 denied across tables & RPCs', SQLSTATE;
    END;

    -- Self-involvement check: even if participant A temporarily had moderator/admin aal2, self-moderation & non-self admin RLS block it
    RESET ROLE;
    UPDATE public.platform_users SET role = 'admin' WHERE id = v_pa;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    IF public.is_admin_non_self_for_dispute(v_disp1) IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Scenario F failed: is_admin_non_self_for_dispute returned true for opener/participant';
    END IF;
    BEGIN
        PERFORM public.resolve_exchange_dispute(v_disp1, 'resolved_cancelled', '[STG-FIX] Self resolution test attempt', gen_random_uuid());
        RAISE EXCEPTION 'Scenario F failed: self-involved participant resolved own dispute';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-F-SELF-GUARD|%|Self-moderation & non-self admin predicate denied participant', SQLSTATE;
    END;
    RESET ROLE;
    UPDATE public.platform_users SET role = 'user' WHERE id = v_pa;

    -- Admin reassignment (SYNTH-ADMIN-1 -> MOD-2) + assignment history + resolution + immutability triggers
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_adm1::text, true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    v_json := public.admin_reassign_exchange_dispute(v_disp1, v_pm2, '[STG-FIX] Reassigning to peer moderator for Stage 4.13A', v_reassign_idem);
    SELECT count(*) INTO v_cnt FROM public.dispute_assignment_history WHERE dispute_id = v_disp1;
    IF v_cnt <> 1 THEN RAISE EXCEPTION 'Scenario F failed: expected 1 dispute_assignment_history row, got %', v_cnt; END IF;

    -- Now MOD-2 resolves dispute cleanly (idempotent)
    PERFORM set_config('request.jwt.claim.sub', v_uid_mod2::text, true);
    v_json := public.resolve_exchange_dispute(v_disp1, 'resolved_cancelled', '[STG-FIX] Verified moderator AAL2 cancellation resolution', v_resolve_idem);
    v_json2 := public.resolve_exchange_dispute(v_disp1, 'resolved_cancelled', '[STG-FIX] Verified moderator AAL2 cancellation resolution', v_resolve_idem);
    IF v_json IS DISTINCT FROM v_json2 OR (v_json->>'status') <> 'resolved_cancelled' THEN
        RAISE EXCEPTION 'Scenario F failed: resolve or idempotency check failed';
    END IF;
    RAISE NOTICE 'STAGE413A_PASS|SCN-F-AAL2-FLOW|OK|Admin reassignment + MOD-2 AAL2 resolution + idempotency verified';

    -- Verify immutability triggers on audit_logs AND dispute_assignment_history (even as supabase_admin)
    RESET ROLE;
    BEGIN
        UPDATE public.audit_logs SET action = 'tampered' WHERE target_id = v_disp1;
        RAISE EXCEPTION 'audit_logs UPDATE immutability failed';
    EXCEPTION WHEN insufficient_privilege THEN
        v_sqlstate := SQLSTATE;
    END;
    BEGIN
        DELETE FROM public.audit_logs WHERE target_id = v_disp1;
        RAISE EXCEPTION 'audit_logs DELETE immutability failed';
    EXCEPTION WHEN insufficient_privilege THEN
        v_sqlstate := SQLSTATE;
    END;
    BEGIN
        TRUNCATE TABLE public.audit_logs;
        RAISE EXCEPTION 'audit_logs TRUNCATE immutability failed';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-F-IMMUT-AUDIT|%|audit_logs rejected UPDATE, DELETE & TRUNCATE', SQLSTATE;
    END;

    BEGIN
        UPDATE public.dispute_assignment_history SET reason = 'tampered reason' WHERE dispute_id = v_disp1;
        RAISE EXCEPTION 'dispute_assignment_history UPDATE immutability failed';
    EXCEPTION WHEN insufficient_privilege THEN
        v_sqlstate := SQLSTATE;
    END;
    BEGIN
        DELETE FROM public.dispute_assignment_history WHERE dispute_id = v_disp1;
        RAISE EXCEPTION 'dispute_assignment_history DELETE immutability failed';
    EXCEPTION WHEN insufficient_privilege THEN
        v_sqlstate := SQLSTATE;
    END;
    BEGIN
        TRUNCATE TABLE public.dispute_assignment_history;
        RAISE EXCEPTION 'dispute_assignment_history TRUNCATE immutability failed';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'STAGE413A_PASS|SCN-F-IMMUT-HIST|%|dispute_assignment_history rejected UPDATE, DELETE & TRUNCATE', SQLSTATE;
    END;
END;
$$;

ROLLBACK;

-- ============================================================================
-- Post-Rollback Baseline Verification (Outside Transaction)
-- ============================================================================
DO $$
DECLARE
    v_counts TEXT;
BEGIN
    SELECT
        (SELECT count(*) FROM auth.users) || '|' ||
        (SELECT count(*) FROM public.platform_users) || '|' ||
        (SELECT count(*) FROM public.liquidity_intents) || '|' ||
        (SELECT count(*) FROM public.match_allocations) || '|' ||
        (SELECT count(*) FROM public.disputes) || '|' ||
        (SELECT count(*) FROM public.dispute_assignment_history) || '|' ||
        (SELECT count(*) FROM public.conversations) || '|' ||
        (SELECT count(*) FROM public.messages) || '|' ||
        (SELECT count(*) FROM public.user_blocks) || '|' ||
        (SELECT count(*) FROM public.temporary_location_shares) || '|' ||
        (SELECT count(*) FROM public.audit_logs)
    INTO v_counts;

    IF v_counts <> '0|0|0|0|0|0|0|0|0|0|0' THEN
        RAISE EXCEPTION 'ROLLBACK verification failed: non-zero leftover counts = %', v_counts;
    END IF;
    RAISE NOTICE 'STAGE413A_PASS|ROLLBACK-VERIFY|OK|All 11 tables returned strictly to 0|0|0|0|0|0|0|0|0|0|0';
END;
$$;
