-- Stage 4.39 Batch 2 — Exchange Session Dispute Safety Regression Tests (F-08)
-- Covers Batch 2A (`open_exchange_dispute`) & Batch 2B (`resolve_exchange_dispute`),
-- reservation freeze invariants, chat read-only enforcement, location share
-- revocation, nonparticipant/suspended guards, moderator RBAC & self-resolution
-- block, single-application `resolved_completed` and `resolved_cancelled` outcomes,
-- idempotency, and audit/match_events/notification_events recording.
-- Runs inside a rolled-back transaction against local Supabase Postgres.

BEGIN;

-- ============================================================================
-- 1. Static Security, Privilege, Role & Policy Checks
-- ============================================================================
DO $$
DECLARE
    v_bad_fn_cnt INT;
    v_anon_exec_cnt INT;
    v_internal_exec_cnt INT;
    v_role_grants INT;
BEGIN
    SELECT count(*) INTO v_bad_fn_cnt
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
          '_build_my_match_request_payload',
          'open_exchange_dispute',
          'resolve_exchange_dispute',
          'is_moderator_or_admin'
      )
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );
    IF v_bad_fn_cnt <> 0 THEN
        RAISE EXCEPTION 'Found % Batch 2 functions with unsafe SECURITY DEFINER or search_path', v_bad_fn_cnt;
    END IF;

    SELECT count(*) INTO v_anon_exec_cnt
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name IN (
          '_build_my_match_request_payload',
          'open_exchange_dispute',
          'resolve_exchange_dispute'
      )
      AND grantee IN ('PUBLIC', 'anon');
    IF v_anon_exec_cnt <> 0 THEN
        RAISE EXCEPTION 'Found % unexpected PUBLIC/anon EXECUTE privileges on Batch 2 functions', v_anon_exec_cnt;
    END IF;

    SELECT count(*) INTO v_internal_exec_cnt
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name = '_build_my_match_request_payload'
      AND grantee = 'authenticated';
    IF v_internal_exec_cnt <> 0 THEN
        RAISE EXCEPTION 'Internal helper _build_my_match_request_payload must not grant EXECUTE to authenticated';
    END IF;

    -- Confirm platform_users.role cannot be mutated directly by authenticated clients
    SELECT count(*) INTO v_role_grants
    FROM information_schema.role_table_grants
    WHERE table_schema = 'public'
      AND table_name IN ('platform_users', 'disputes')
      AND grantee IN ('anon', 'authenticated', 'PUBLIC')
      AND privilege_type IN ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER');
    IF v_role_grants <> 0 THEN
        RAISE EXCEPTION 'Found % unsafe client write/DDL privileges on platform_users/disputes', v_role_grants;
    END IF;
END;
$$;

-- ============================================================================
-- 2. Seed Isolated Test Users (Participants, Outsider, Independent Mod, Self-Mod)
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
('dddd1111-1111-4111-8111-111111111111','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919392000001',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('dddd2222-2222-4222-8222-222222222222','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919392000002',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('dddd3333-3333-4333-8333-333333333333','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919392000003',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('dddd4444-4444-4444-8444-444444444444','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919392000004',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('dddd5555-5555-4555-8555-555555555555','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919392000005',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_u1 UUID; -- Cash provider (active)
    v_u2 UUID; -- UPI provider (active)
    v_u3 UUID; -- Nonparticipant outsider (active)
    v_mod UUID; -- Independent active moderator
    v_mod_part UUID; -- Moderator who also participates in a separate exchange

    v_i1_cash UUID;
    v_i2_upi UUID;
    v_i_mod_cash UUID;

    v_mr_inprog UUID;
    v_mr_cancel UUID;
    v_mr_reserved UUID;
    v_mr_expired_conf UUID;
    v_mr_self_mod UUID;

    v_alloc_inprog UUID;
    v_alloc_cancel UUID;
    v_alloc_reserved UUID;
    v_alloc_expired_conf UUID;
    v_alloc_self_mod UUID;

    v_sess_inprog UUID;
    v_conv_inprog UUID;

    v_prop_id UUID;
    v_dispute_inprog UUID;
    v_dispute_cancel UUID;
    v_dispute_self_mod UUID;

    v_idem_open UUID := gen_random_uuid();
    v_idem_resolve UUID := gen_random_uuid();
    v_meet_at TIMESTAMPTZ := now() + interval '2 hours';
    v_res JSONB;
    v_res2 JSONB;
    v_intent_cash public.liquidity_intents%ROWTYPE;
    v_intent_upi public.liquidity_intents%ROWTYPE;
    v_prof_u1 public.user_profiles%ROWTYPE;
    v_prof_u2 public.user_profiles%ROWTYPE;
    v_cnt INT;
    v_sweep JSONB;
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    -- Provision 5 users
    PERFORM set_config('request.jwt.claim.sub', 'dddd1111-1111-4111-8111-111111111111', true);
    v_u1 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('DisputeU1', 'Bengaluru', 'en', NULL, true, true);
    v_i1_cash := (public.create_my_liquidity_intent('cash', 'upi', 1000000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'dddd2222-2222-4222-8222-222222222222', true);
    v_u2 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('DisputeU2', 'Bengaluru', 'en', NULL, true, true);
    v_i2_upi := (public.create_my_liquidity_intent('upi', 'cash', 1200000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'dddd3333-3333-4333-8333-333333333333', true);
    v_u3 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('DisputeOutsider', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'dddd4444-4444-4444-8444-444444444444', true);
    v_mod := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('DisputeMod', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'dddd5555-5555-4555-8555-555555555555', true);
    v_mod_part := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('DisputeSelfMod', 'Bengaluru', 'en', NULL, true, true);
    v_i_mod_cash := (public.create_my_liquidity_intent('cash', 'upi', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    -- Promote v_mod and v_mod_part via trusted server privileges ONLY
    RESET ROLE;
    UPDATE public.platform_users SET role = 'moderator' WHERE id IN (v_mod, v_mod_part);

    -- Create allocations in various lifecycle states:
    --   1) v_alloc_inprog: 300k, confirmed meeting, U1 confirms first (in_progress) + active conversation + active live location share
    --   2) v_alloc_cancel: 200k, meeting_confirmed (will be disputed in meeting_confirmed and resolved_cancelled)
    --   3) v_alloc_reserved: 100k, reserved (must NOT allow dispute)
    --   4) v_alloc_expired_conf: 100k, meeting_confirmed with scheduled_meet_at > 4h ago (must NOT allow dispute)
    --   5) v_alloc_self_mod: 150k between v_mod_part and U2 (moderator conflict-of-interest test)
    SET LOCAL ROLE authenticated;

    -- 1) v_alloc_inprog
    PERFORM set_config('request.jwt.claim.sub', 'dddd2222-2222-4222-8222-222222222222', true);
    v_mr_inprog := (public.create_match_request(v_i2_upi, v_i1_cash, 300000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'dddd1111-1111-4111-8111-111111111111', true);
    v_res := public.respond_to_match_request(v_mr_inprog, 'accept');
    v_alloc_inprog := ((v_res->'allocation')->>'id')::uuid;
    v_sess_inprog := ((v_res->'allocation'->'exchange_session')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_inprog, 'Metro Gate 1', 'CMH Road, Indiranagar', NULL, 12.9784, 77.6387, v_meet_at, true);
    v_prop_id := ((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'dddd2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');
    -- U1 confirms alone -> status becomes 'in_progress'
    PERFORM set_config('request.jwt.claim.sub', 'dddd1111-1111-4111-8111-111111111111', true);
    PERFORM public.confirm_exchange_completion(v_alloc_inprog);

    -- 2) v_alloc_cancel (200k meeting_confirmed)
    PERFORM set_config('request.jwt.claim.sub', 'dddd2222-2222-4222-8222-222222222222', true);
    v_mr_cancel := (public.create_match_request(v_i2_upi, v_i1_cash, 200000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'dddd1111-1111-4111-8111-111111111111', true);
    v_alloc_cancel := ((public.respond_to_match_request(v_mr_cancel, 'accept')->'allocation')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_cancel, 'Park Gate', '100ft Road, Indiranagar', NULL, 12.9750, 77.6410, v_meet_at, true);
    v_prop_id := ((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'dddd2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');

    -- 3) v_alloc_reserved (100k reserved)
    v_mr_reserved := (public.create_match_request(v_i2_upi, v_i1_cash, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'dddd1111-1111-4111-8111-111111111111', true);
    v_alloc_reserved := ((public.respond_to_match_request(v_mr_reserved, 'accept')->'allocation')->>'id')::uuid;

    -- 4) v_alloc_expired_conf (100k meeting_confirmed, overdue > 4h)
    PERFORM set_config('request.jwt.claim.sub', 'dddd2222-2222-4222-8222-222222222222', true);
    v_mr_expired_conf := (public.create_match_request(v_i2_upi, v_i1_cash, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'dddd1111-1111-4111-8111-111111111111', true);
    v_alloc_expired_conf := ((public.respond_to_match_request(v_mr_expired_conf, 'accept')->'allocation')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_expired_conf, 'Mall Plaza', '12th Main, Indiranagar', NULL, 12.9760, 77.6420, v_meet_at, true);
    v_prop_id := ((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'dddd2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');

    -- 5) v_alloc_self_mod (150k between v_mod_part and U2)
    v_mr_self_mod := (public.create_match_request(v_i2_upi, v_i_mod_cash, 150000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'dddd5555-5555-4555-8555-555555555555', true);
    v_alloc_self_mod := ((public.respond_to_match_request(v_mr_self_mod, 'accept')->'allocation')->>'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_self_mod, 'Cafe Corner', 'Indiranagar, Bengaluru', NULL, 12.9770, 77.6430, v_meet_at, true);
    v_prop_id := ((v_res->'allocation'->'location_proposals'->0)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'dddd2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');

    -- Seed active conversation, participants, pre-dispute message, and live location share for v_alloc_inprog
    RESET ROLE;
    UPDATE public.exchange_sessions
    SET scheduled_meet_at = now() - interval '5 hours'
    WHERE allocation_id = v_alloc_expired_conf;

    SELECT id INTO v_conv_inprog
    FROM public.conversations
    WHERE allocation_id = v_alloc_inprog AND status = 'active';
    IF v_conv_inprog IS NULL THEN
        RAISE EXCEPTION 'F-08 setup failed: missing auto-created conversation for allocation %', v_alloc_inprog;
    END IF;
    IF (SELECT count(*) FROM public.conversation_participants WHERE conversation_id = v_conv_inprog AND user_id IN (v_u1, v_u2)) <> 2 THEN
        RAISE EXCEPTION 'F-08 setup failed: missing auto-created participants for conversation %', v_conv_inprog;
    END IF;

    INSERT INTO public.temporary_location_shares (
        exchange_session_id, sharer_user_id, recipient_user_id,
        current_point, accuracy_meters, expires_at, status
    ) VALUES (
        v_sess_inprog, v_u1, v_u2,
        extensions.ST_SetSRID(extensions.ST_MakePoint(77.6387, 12.9784), 4326)::extensions.geography,
        15, now() + interval '15 minutes', 'active'
    );

    -- Verify pre-dispute chat message send works cleanly as U1 via RPC
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'dddd1111-1111-4111-8111-111111111111', true);
    PERFORM public.send_exchange_message(v_conv_inprog, 'Arrived at Metro Gate 1', gen_random_uuid());

    -- ========================================================================
    -- 3. Negative Tests Before Opening Dispute
    -- ========================================================================
    -- 3a. Nonparticipant (outsider v_u3) cannot open dispute
    PERFORM set_config('request.jwt.claim.sub', 'dddd3333-3333-4333-8333-333333333333', true);
    BEGIN
        PERFORM public.open_exchange_dispute(
            v_alloc_inprog, 'amount_mismatch', 'Outsider trying to freeze someone else exchange.'
        );
        RAISE EXCEPTION 'F-08 failed: outsider opened dispute';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;

    -- 3b. Suspended participant cannot open dispute
    RESET ROLE;
    UPDATE public.platform_users SET account_status = 'suspended' WHERE id = v_u2;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'dddd2222-2222-4222-8222-222222222222', true);
    BEGIN
        PERFORM public.open_exchange_dispute(
            v_alloc_inprog, 'other', 'Suspended user attempting to open dispute.'
        );
        RAISE EXCEPTION 'F-08 failed: suspended user opened dispute';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RESET ROLE;
    UPDATE public.platform_users SET account_status = 'active' WHERE id = v_u2;

    -- 3c. Invalid reason code and invalid description lengths rejected
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'dddd1111-1111-4111-8111-111111111111', true);
    BEGIN
        PERFORM public.open_exchange_dispute(
            v_alloc_inprog, 'invalid_reason', 'Valid length dispute description here.'
        );
        RAISE EXCEPTION 'F-08 failed: invalid reason code allowed';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.open_exchange_dispute(
            v_alloc_inprog, 'other', 'Too short'
        );
        RAISE EXCEPTION 'F-08 failed: short description allowed';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.open_exchange_dispute(
            v_alloc_inprog, 'other', repeat('x', 2001)
        );
        RAISE EXCEPTION 'F-08 failed: >2000 char description allowed';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- 3d. Invalid lifecycle states rejected (`reserved`, expired `meeting_confirmed`)
    BEGIN
        PERFORM public.open_exchange_dispute(
            v_alloc_reserved, 'other', 'Attempting dispute while still reserved without venue agreement.'
        );
        RAISE EXCEPTION 'F-08 failed: dispute allowed on reserved allocation';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    BEGIN
        PERFORM public.open_exchange_dispute(
            v_alloc_expired_conf, 'counterparty_no_show', 'Attempting dispute after 4h meetup window expired.'
        );
        RAISE EXCEPTION 'F-08 failed: dispute allowed on expired meeting_confirmed allocation';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- ========================================================================
    -- 4. Batch 2A: Participant Opens Valid Dispute on `in_progress` Deadlock
    -- ========================================================================
    v_res := public.open_exchange_dispute(
        v_alloc_inprog,
        'counterparty_unresponsive_after_confirmation',
        'I confirmed completion 30 mins ago after handing over cash, peer stopped responding.',
        v_idem_open
    );
    v_dispute_inprog := ((v_res->'allocation'->'dispute')->>'id')::uuid;

    IF v_dispute_inprog IS NULL
       OR ((v_res->'allocation')->>'status') <> 'disputed'
       OR ((v_res->'allocation'->'exchange_session')->>'status') <> 'disputed'
       OR ((v_res->'allocation'->'dispute')->>'status') <> 'open'
       OR ((v_res->'allocation'->'dispute')->>'opened_by_me')::boolean <> true THEN
        RAISE EXCEPTION 'F-08 failed: unexpected open_exchange_dispute payload: %', v_res;
    END IF;

    -- 4a. Idempotency replay with same key & params returns existing payload without new dispute
    v_res2 := public.open_exchange_dispute(
        v_alloc_inprog,
        'counterparty_unresponsive_after_confirmation',
        'I confirmed completion 30 mins ago after handing over cash, peer stopped responding.',
        v_idem_open
    );
    IF ((v_res2->'allocation'->'dispute')->>'id')::uuid <> v_dispute_inprog THEN
        RAISE EXCEPTION 'F-08 failed: idempotency replay changed dispute id';
    END IF;

    -- 4b. Same idempotency key with DIFFERENT parameters rejected
    BEGIN
        PERFORM public.open_exchange_dispute(
            v_alloc_inprog,
            'amount_mismatch',
            'Changed dispute details reusing idempotency key.',
            v_idem_open
        );
        RAISE EXCEPTION 'F-08 failed: idempotency key collision allowed';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    -- 4c. Duplicate open dispute by either participant with new/null idempotency key rejected
    PERFORM set_config('request.jwt.claim.sub', 'dddd2222-2222-4222-8222-222222222222', true);
    BEGIN
        PERFORM public.open_exchange_dispute(
            v_alloc_inprog,
            'amount_mismatch',
            'Counterparty attempting second dispute row on already-disputed exchange.',
            gen_random_uuid()
        );
        RAISE EXCEPTION 'F-08 failed: duplicate dispute row allowed';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    -- 4d. Reservations UNCHANGED while disputed, zero reputation penalties
    RESET ROLE;
    -- Before expiry sweep: v_i1_cash has 300k + 200k + 100k + 100k = 700k reserved, 0 completed
    SELECT * INTO v_intent_cash FROM public.liquidity_intents WHERE id = v_i1_cash;
    SELECT * INTO v_intent_upi FROM public.liquidity_intents WHERE id = v_i2_upi;
    IF v_intent_cash.reserved_amount_paise <> 700000 OR v_intent_cash.completed_amount_paise <> 0 THEN
        RAISE EXCEPTION 'F-08 failed: cash intent reserved changed on dispute open: %', v_intent_cash;
    END IF;
    -- v_i2_upi has 300k + 200k + 100k + 100k + 150k = 850k reserved, 0 completed
    IF v_intent_upi.reserved_amount_paise <> 850000 OR v_intent_upi.completed_amount_paise <> 0 THEN
        RAISE EXCEPTION 'F-08 failed: upi intent reserved changed on dispute open: %', v_intent_upi;
    END IF;

    SELECT count(*) INTO v_cnt FROM public.reputation_events WHERE allocation_id = v_alloc_inprog;
    SELECT * INTO v_prof_u1 FROM public.user_profiles WHERE user_id = v_u1;
    SELECT * INTO v_prof_u2 FROM public.user_profiles WHERE user_id = v_u2;
    IF v_cnt <> 0 OR v_prof_u1.disputed_allocations_count <> 0 OR v_prof_u2.disputed_allocations_count <> 0 THEN
        RAISE EXCEPTION 'F-08 failed: automatic reputation penalty applied on dispute open';
    END IF;

    -- 4e. Conversation is read_only & message INSERT blocked, live location share revoked
    SELECT count(*) INTO v_cnt
    FROM public.conversations
    WHERE id = v_conv_inprog AND status = 'read_only';
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'F-08 failed: conversation did not become read_only on dispute';
    END IF;

    SELECT count(*) INTO v_cnt
    FROM public.temporary_location_shares
    WHERE exchange_session_id = v_sess_inprog
      AND (status <> 'revoked' OR current_point IS NOT NULL OR revoked_at IS NULL);
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'F-08 failed: active temporary_location_share not revoked/scrubbed on dispute';
    END IF;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'dddd2222-2222-4222-8222-222222222222', true);
    BEGIN
        INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
        VALUES (v_conv_inprog, v_u2, 'Trying to send after disputed', gen_random_uuid());
        RAISE EXCEPTION 'F-08 failed: direct message INSERT succeeded in read_only disputed conversation';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        PERFORM public.send_exchange_message(v_conv_inprog, 'Trying RPC send after disputed', gen_random_uuid());
        RAISE EXCEPTION 'F-08 failed: send_exchange_message succeeded in read_only disputed conversation';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.sub', 'dddd1111-1111-4111-8111-111111111111', true);
    BEGIN
        PERFORM public.delete_my_exchange_message(
            (SELECT (public.get_conversation_messages(v_conv_inprog, NULL, 10)->'messages'->0->>'id')::uuid)
        );
        RAISE EXCEPTION 'F-08 failed: delete_my_exchange_message succeeded in read_only disputed conversation';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    PERFORM set_config('request.jwt.claim.sub', 'dddd2222-2222-4222-8222-222222222222', true);

    -- 4f. Completion & cancellation BLOCKED while disputed
    BEGIN
        PERFORM public.confirm_exchange_completion(v_alloc_inprog);
        RAISE EXCEPTION 'F-08 failed: completion allowed while disputed';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    BEGIN
        PERFORM public.cancel_allocation(v_alloc_inprog, 'Trying to bypass dispute');
        RAISE EXCEPTION 'F-08 failed: cancellation allowed while disputed';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- 4g. Expiry sweep never releases `disputed` allocation (while releasing overdue `v_alloc_expired_conf`)
    RESET ROLE;
    v_sweep := public._run_lifecycle_expiry(NULL);
    SELECT count(*) INTO v_cnt
    FROM public.match_allocations
    WHERE id = v_alloc_inprog AND status = 'disputed';
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'F-08 failed: expiry sweep altered disputed allocation';
    END IF;
    SELECT count(*) INTO v_cnt
    FROM public.match_allocations
    WHERE id = v_alloc_expired_conf AND status = 'expired';
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'Expected overdue meeting_confirmed allocation to expire cleanly';
    END IF;

    -- 4h. Audit log, match_event, and counterparty notification recorded for dispute.opened
    SELECT count(*) INTO v_cnt
    FROM public.audit_logs
    WHERE action = 'dispute.opened' AND target_id = v_dispute_inprog;
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'F-08 failed: missing audit_logs entry for dispute.opened';
    END IF;
    SELECT count(*) INTO v_cnt
    FROM public.match_events
    WHERE allocation_id = v_alloc_inprog AND event_type = 'exchange.disputed';
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'F-08 failed: missing match_events entry for exchange.disputed';
    END IF;
    SELECT count(*) INTO v_cnt
    FROM public.notification_events
    WHERE recipient_user_id = v_u2
      AND event_type = 'exchange_disputed'
      AND (payload_jsonb->>'dispute_id')::uuid = v_dispute_inprog;
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'F-08 failed: missing notification_events entry for counterparty';
    END IF;

    -- ========================================================================
    -- 5. Batch 2B: Moderator Authorization & Resolution Tests
    -- ========================================================================
    -- Also open a second dispute (`v_alloc_cancel` in meeting_confirmed) and self-mod dispute (`v_alloc_self_mod`)
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'dddd1111-1111-4111-8111-111111111111', true);
    v_res := public.open_exchange_dispute(
        v_alloc_cancel,
        'counterparty_no_show',
        'Peer never arrived at Park Gate within meetup window.'
    );
    v_dispute_cancel := ((v_res->'allocation'->'dispute')->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'dddd5555-5555-4555-8555-555555555555', true);
    v_res := public.open_exchange_dispute(
        v_alloc_self_mod,
        'safety_incident',
        'Moderator who is also a participant opening their own dispute.'
    );
    v_dispute_self_mod := ((v_res->'allocation'->'dispute')->>'id')::uuid;

    -- 5a. Ordinary user (`v_u3`) CANNOT resolve dispute
    PERFORM set_config('request.jwt.claim.sub', 'dddd3333-3333-4333-8333-333333333333', true);
    BEGIN
        PERFORM public.resolve_exchange_dispute(
            v_dispute_inprog,
            'resolved_completed',
            'Unauthorized ordinary user attempting resolution.'
        );
        RAISE EXCEPTION 'F-08 failed: ordinary user resolved dispute';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- 5b. Suspended moderator CANNOT resolve dispute
    RESET ROLE;
    UPDATE public.platform_users SET account_status = 'suspended' WHERE id = v_mod;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'dddd4444-4444-4444-8444-444444444444', true);
    BEGIN
        PERFORM public.resolve_exchange_dispute(
            v_dispute_inprog,
            'resolved_completed',
            'Suspended moderator attempting dispute resolution.'
        );
        RAISE EXCEPTION 'F-08 failed: suspended moderator resolved dispute';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RESET ROLE;
    UPDATE public.platform_users SET account_status = 'active' WHERE id = v_mod;

    -- 5c. Moderator CANNOT resolve their own dispute (or allocation they participated in)
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'dddd5555-5555-4555-8555-555555555555', true);
    BEGIN
        PERFORM public.resolve_exchange_dispute(
            v_dispute_self_mod,
            'resolved_completed',
            'Participating moderator attempting self-resolution.'
        );
        RAISE EXCEPTION 'F-08 failed: moderator resolved own dispute';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- 5d. Moderator without aal2 is rejected, then valid aal2 moderator validates outcome & summary
    PERFORM set_config('request.jwt.claim.sub', 'dddd4444-4444-4444-8444-444444444444', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    BEGIN
        PERFORM public.resolve_exchange_dispute(
            v_dispute_inprog,
            'resolved_completed',
            'Insufficient MFA assurance attempt.'
        );
        RAISE EXCEPTION 'F-08 failed: aal1 moderator resolved dispute';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    BEGIN
        PERFORM public.resolve_exchange_dispute(
            v_dispute_inprog,
            'closed',
            'Invalid outcome status check.'
        );
        RAISE EXCEPTION 'F-08 failed: invalid outcome accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.resolve_exchange_dispute(
            v_dispute_inprog,
            'resolved_completed',
            'Too short'
        );
        RAISE EXCEPTION 'F-08 failed: short summary accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- 5e. Independent active moderator claims and resolves `v_dispute_inprog` -> `resolved_completed`
    PERFORM public.claim_exchange_dispute(v_dispute_inprog, gen_random_uuid());
    v_res := public.resolve_exchange_dispute(
        v_dispute_inprog,
        'resolved_completed',
        'Verified cash handover evidence in session log and completed allocation.',
        v_idem_resolve
    );
    IF (v_res->>'status') <> 'resolved_completed' THEN
        RAISE EXCEPTION 'F-08 failed: expected resolved_completed, got %', v_res;
    END IF;

    -- 5f. Repeated resolution with same key returns cached payload WITHOUT double updates;
    --     repeated resolution with new key raises DISPUTE_ALREADY_RESOLVED.
    v_res2 := public.resolve_exchange_dispute(
        v_dispute_inprog,
        'resolved_completed',
        'Verified cash handover evidence in session log and completed allocation.',
        v_idem_resolve
    );
    IF (v_res2->>'status') <> 'resolved_completed' THEN
        RAISE EXCEPTION 'F-08 failed: idempotent replay failed';
    END IF;

    BEGIN
        PERFORM public.resolve_exchange_dispute(
            v_dispute_inprog,
            'resolved_cancelled',
            'Attempting second resolution with different key and outcome.',
            gen_random_uuid()
        );
        RAISE EXCEPTION 'F-08 failed: second resolution succeeded on already resolved dispute';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- Verify financial & reputation state after `resolved_completed` (applied ONCE)
    -- Earlier `v_alloc_expired_conf` (100k) already expired in 4g:
    --   v_i1_cash: started 1000k, expired 100k, resolved_completed 300k => reserved=300k (200k cancel + 100k reserved), completed=300k!
    --   v_i2_upi: started 1200k, expired 100k, resolved_completed 300k => reserved=450k (200k cancel + 100k reserved + 150k self_mod), completed=300k!
    RESET ROLE;
    SELECT * INTO v_intent_cash FROM public.liquidity_intents WHERE id = v_i1_cash;
    SELECT * INTO v_intent_upi FROM public.liquidity_intents WHERE id = v_i2_upi;
    IF v_intent_cash.reserved_amount_paise <> 300000 OR v_intent_cash.completed_amount_paise <> 300000 THEN
        RAISE EXCEPTION 'F-08 failed on resolved_completed cash intent accounting: %', v_intent_cash;
    END IF;
    IF v_intent_upi.reserved_amount_paise <> 450000 OR v_intent_upi.completed_amount_paise <> 300000 THEN
        RAISE EXCEPTION 'F-08 failed on resolved_completed upi intent accounting: %', v_intent_upi;
    END IF;

    SELECT count(*) INTO v_cnt FROM public.reputation_events WHERE allocation_id = v_alloc_inprog AND event_type = 'exchange_completed';
    SELECT * INTO v_prof_u1 FROM public.user_profiles WHERE user_id = v_u1;
    SELECT * INTO v_prof_u2 FROM public.user_profiles WHERE user_id = v_u2;
    IF v_cnt <> 2 OR v_prof_u1.completed_exchanges_count <> 1 OR v_prof_u2.completed_exchanges_count <> 1 THEN
        RAISE EXCEPTION 'F-08 failed: expected exactly 2 reputation events & count=1 each (cnt=%, u1=%, u2=%)', v_cnt, v_prof_u1.completed_exchanges_count, v_prof_u2.completed_exchanges_count;
    END IF;

    -- Confirm unrelated dispute `v_dispute_cancel` is STILL `open` / allocation STILL `disputed`
    SELECT count(*) INTO v_cnt FROM public.disputes WHERE id = v_dispute_cancel AND status = 'open';
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'F-08 failed: resolving one dispute modified unrelated dispute';
    END IF;

    -- 5g. Claim and resolve `v_dispute_cancel` -> `resolved_cancelled`
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'dddd4444-4444-4444-8444-444444444444', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    PERFORM public.claim_exchange_dispute(v_dispute_cancel, gen_random_uuid());
    v_res := public.resolve_exchange_dispute(
        v_dispute_cancel,
        'resolved_cancelled',
        'Neither party met at venue; cancelling exchange and releasing reserved hold.',
        gen_random_uuid()
    );
    IF (v_res->>'status') <> 'resolved_cancelled' THEN
        RAISE EXCEPTION 'F-08 failed: expected resolved_cancelled, got %', v_res;
    END IF;

    RESET ROLE;
    SELECT * INTO v_intent_cash FROM public.liquidity_intents WHERE id = v_i1_cash;
    SELECT * INTO v_intent_upi FROM public.liquidity_intents WHERE id = v_i2_upi;
    -- Cash: reserved drops by 200k -> 100k (from v_alloc_reserved), completed stays 300k
    IF v_intent_cash.reserved_amount_paise <> 100000 OR v_intent_cash.completed_amount_paise <> 300000 OR v_intent_cash.status <> 'partially_allocated' THEN
        RAISE EXCEPTION 'F-08 failed on resolved_cancelled cash intent release: %', v_intent_cash;
    END IF;
    -- UPI: reserved drops by 200k -> 250k (100k reserved + 150k self_mod), completed stays 300k
    IF v_intent_upi.reserved_amount_paise <> 250000 OR v_intent_upi.completed_amount_paise <> 300000 OR v_intent_upi.status <> 'partially_allocated' THEN
        RAISE EXCEPTION 'F-08 failed on resolved_cancelled upi intent release: %', v_intent_upi;
    END IF;

    -- Verify resolved_cancelled redacts location proposal coordinates & exposes resolved dispute via public.get_my_match_requests()
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.aal', '', true);
    PERFORM set_config('request.jwt.claim.sub', 'dddd1111-1111-4111-8111-111111111111', true);
    SELECT elem INTO v_res
    FROM pg_catalog.jsonb_array_elements(public.get_my_match_requests()) AS elem
    WHERE (elem->>'id')::uuid = v_mr_cancel;
    IF v_res IS NULL
       OR ((v_res->'allocation'->'location_proposals'->0)->>'exact_lat') IS NOT NULL
       OR ((v_res->'allocation'->'location_proposals'->0)->>'place_address') IS NOT NULL
       OR ((v_res->'allocation'->'dispute')->>'status') <> 'resolved_cancelled' THEN
        RAISE EXCEPTION 'F-08 failed: resolved_cancelled payload redaction/dispute projection invalid: %', v_res;
    END IF;

    -- Verify complete resolution audit & match_events logs
    RESET ROLE;
    SELECT count(*) INTO v_cnt
    FROM public.audit_logs
    WHERE action IN ('dispute.resolved_completed', 'dispute.resolved_cancelled')
      AND target_id IN (v_dispute_inprog, v_dispute_cancel);
    IF v_cnt <> 2 THEN
        RAISE EXCEPTION 'F-08 failed: expected 2 dispute.resolved audit logs, got %', v_cnt;
    END IF;

    SELECT count(*) INTO v_cnt
    FROM public.match_events
    WHERE event_type IN ('dispute.resolved_completed', 'dispute.resolved_cancelled')
      AND allocation_id IN (v_alloc_inprog, v_alloc_cancel);
    IF v_cnt <> 2 THEN
        RAISE EXCEPTION 'F-08 failed: expected 2 dispute.resolved match_events, got %', v_cnt;
    END IF;

    SELECT count(*) INTO v_cnt
    FROM public.notification_events
    WHERE event_type IN ('dispute_resolved_completed', 'dispute_resolved_cancelled')
      AND recipient_user_id IN (v_u1, v_u2);
    IF v_cnt <> 4 THEN
        RAISE EXCEPTION 'F-08 failed: expected 4 dispute_resolved notification events (2 per dispute), got %', v_cnt;
    END IF;
END;
$$;

ROLLBACK;
