-- Stage 4.7 Backend Exchange Session Lifecycle Verification Script
-- Covers exchange_sessions provisioning/backfill, location_proposals concurrency & RLS,
-- propose_meeting_point, respond_to_meeting_proposal, confirm_exchange_completion,
-- intent completion accounting, reliability_tier progression, synchronized cancellation,
-- 4-hour post-meetup abandonment expiry, and idempotency semantics.
-- Run inside a rolled-back transaction against local Supabase Postgres.

BEGIN;

-- ============================================================================
-- 1. Static Security, Index, Policy & Privilege Checks
-- ============================================================================
DO $$
DECLARE
    v_bad_fn_count INT;
    v_anon_or_public_exec INT;
    v_internal_auth_exec INT;
    v_rls_disabled INT;
    v_unsafe_table_grants INT;
    v_idx_count INT;
    v_policy_count INT;
BEGIN
    SELECT count(*) INTO v_bad_fn_count
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
          '_recalculate_reliability_tier',
          '_compute_intent_status_after_release',
          '_build_my_match_request_payload',
          'respond_to_match_request',
          'propose_meeting_point',
          'respond_to_meeting_proposal',
          'confirm_exchange_completion',
          'cancel_allocation',
          '_run_lifecycle_expiry'
      )
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );

    IF v_bad_fn_count <> 0 THEN
        RAISE EXCEPTION 'Found % Stage 4.7 functions with unsafe SECURITY DEFINER or search_path', v_bad_fn_count;
    END IF;

    SELECT count(*) INTO v_anon_or_public_exec
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name IN (
          '_recalculate_reliability_tier',
          '_compute_intent_status_after_release',
          '_build_my_match_request_payload',
          'respond_to_match_request',
          'propose_meeting_point',
          'respond_to_meeting_proposal',
          'confirm_exchange_completion',
          'cancel_allocation',
          '_run_lifecycle_expiry',
          'expire_stale_lifecycle_records'
      )
      AND grantee IN ('PUBLIC', 'anon');

    IF v_anon_or_public_exec <> 0 THEN
        RAISE EXCEPTION 'Found % unexpected PUBLIC/anon EXECUTE privileges on Stage 4.7 functions', v_anon_or_public_exec;
    END IF;

    SELECT count(*) INTO v_internal_auth_exec
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name IN (
          '_recalculate_reliability_tier',
          '_compute_intent_status_after_release',
          '_build_my_match_request_payload',
          '_run_lifecycle_expiry',
          'expire_stale_lifecycle_records'
      )
      AND grantee = 'authenticated';

    IF v_internal_auth_exec <> 0 THEN
        RAISE EXCEPTION 'Internal Stage 4.7 helpers must not grant EXECUTE to authenticated (%)', v_internal_auth_exec;
    END IF;

    SELECT count(*) INTO v_idx_count
    FROM pg_indexes
    WHERE schemaname = 'public'
      AND tablename = 'location_proposals'
      AND indexname = 'uq_location_proposals_one_open_per_session';

    IF v_idx_count <> 1 THEN
        RAISE EXCEPTION 'Missing partial unique index uq_location_proposals_one_open_per_session';
    END IF;

    SELECT count(*) INTO v_policy_count
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'location_proposals'
      AND policyname = 'location_proposals_select_participants_or_mod';

    IF v_policy_count <> 1 THEN
        RAISE EXCEPTION 'Missing RLS policy location_proposals_select_participants_or_mod';
    END IF;

    SELECT count(*) INTO v_rls_disabled
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
      AND c.relrowsecurity = false;

    IF v_rls_disabled <> 0 THEN
        RAISE EXCEPTION 'Found % public tables with RLS disabled', v_rls_disabled;
    END IF;

    SELECT count(*) INTO v_unsafe_table_grants
    FROM information_schema.role_table_grants
    WHERE table_schema = 'public'
      AND table_name IN (
          'exchange_sessions',
          'location_proposals',
          'match_allocations',
          'reputation_events',
          'conversations',
          'user_profiles',
          'liquidity_intents'
      )
      AND grantee IN ('anon', 'authenticated', 'PUBLIC')
      AND privilege_type IN ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE');

    IF v_unsafe_table_grants <> 0 THEN
        RAISE EXCEPTION 'Found % unsafe direct write privileges on protected tables', v_unsafe_table_grants;
    END IF;
END;
$$;

-- ============================================================================
-- 2. Seed Isolated Test Users & Run End-to-End Stage 4.7 Scenarios
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
(
    'ffff1111-1111-4111-8111-111111111111',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919400000001', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    'ffff2222-2222-4222-8222-222222222222',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919400000002', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    'ffff3333-3333-4333-8333-333333333333',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919400000003', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
)
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_u1_pu UUID;
    v_u2_pu UUID;
    v_u3_pu UUID;

    v_u1_cash_5k UUID;
    v_u2_upi_5k UUID;
    v_u1_cash_paused UUID;
    v_u2_upi_paused UUID;
    v_u1_cash_rep UUID;
    v_u2_upi_rep UUID;
    v_u1_cash_cancel UUID;
    v_u2_upi_cancel UUID;
    v_u1_cash_exp UUID;
    v_u2_upi_exp UUID;

    v_mr_main UUID;
    v_mr_partial_a UUID;
    v_mr_partial_b UUID;
    v_mr_paused UUID;
    v_mr_rep2 UUID;
    v_mr_rep3 UUID;
    v_mr_cancel_prop UUID;
    v_mr_cancel_conf UUID;
    v_mr_aband UUID;
    v_mr_inprog UUID;

    v_alloc_main UUID;
    v_session_main UUID;
    v_alloc_partial_a UUID;
    v_alloc_partial_b UUID;
    v_alloc_paused UUID;
    v_alloc_rep2 UUID;
    v_alloc_rep3 UUID;
    v_alloc_cancel_prop UUID;
    v_alloc_cancel_conf UUID;
    v_alloc_aband UUID;
    v_alloc_inprog UUID;

    v_prop_1 UUID;
    v_prop_2 UUID;
    v_prop_3 UUID;
    v_prop_cancel UUID;
    v_prop_aband UUID;
    v_prop_inprog UUID;
    v_prop_rep2 UUID;
    v_prop_rep3 UUID;

    v_res JSONB;
    v_res2 JSONB;
    v_reqs JSONB;
    v_idem_prop UUID := gen_random_uuid();
    v_idem_resp UUID := gen_random_uuid();
    v_idem_conf UUID := gen_random_uuid();

    v_meet_at TIMESTAMPTZ := now() + interval '2 hours';
    v_session_row public.exchange_sessions%ROWTYPE;
    v_alloc_row public.match_allocations%ROWTYPE;
    v_intent_row public.liquidity_intents%ROWTYPE;
    v_prof_u1 public.user_profiles%ROWTYPE;
    v_prof_u2 public.user_profiles%ROWTYPE;
    v_conv_status TEXT;
    v_cnt INT;
    v_sweep JSONB;
    v_dup_caught BOOLEAN;
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    -- Provision User 1 (cash), User 2 (upi), User 3 (outsider)
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_u1_pu := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('SessionOne', 'Bengaluru', 'en', NULL, true, true);
    v_u1_cash_5k := (public.create_my_liquidity_intent('cash', 'upi', 500000, 'Indiranagar, Bengaluru', 12.9784, 77.6408)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    v_u2_pu := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('SessionTwo', 'Bengaluru', 'en', NULL, true, true);
    v_u2_upi_5k := (public.create_my_liquidity_intent('upi', 'cash', 500000, 'Indiranagar, Bengaluru', 12.9784, 77.6408)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'ffff3333-3333-4333-8333-333333333333', true);
    v_u3_pu := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('SessionOutsider', 'Bengaluru', 'en', NULL, true, true);

    -- ------------------------------------------------------------------------
    -- Scenario 1: Session provisioning on respond_to_match_request('accept')
    -- ------------------------------------------------------------------------
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    v_mr_main := (public.create_match_request(v_u2_upi_5k, v_u1_cash_5k, 300000)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_res := public.respond_to_match_request(v_mr_main, 'accept');
    v_alloc_main := ((v_res -> 'allocation') ->> 'id')::uuid;
    v_session_main := ((v_res -> 'allocation' -> 'exchange_session') ->> 'id')::uuid;

    IF v_alloc_main IS NULL OR v_session_main IS NULL THEN
        RAISE EXCEPTION 'Scenario 1 failed: missing allocation or exchange_session on accept: %', v_res;
    END IF;
    IF ((v_res -> 'allocation' -> 'exchange_session') ->> 'status') <> 'coordinating' THEN
        RAISE EXCEPTION 'Scenario 1 failed: expected coordinating session, got %', v_res;
    END IF;
    IF pg_catalog.jsonb_array_length(v_res -> 'allocation' -> 'location_proposals') <> 0 THEN
        RAISE EXCEPTION 'Scenario 1 failed: expected empty location_proposals initially';
    END IF;

    -- ------------------------------------------------------------------------
    -- Scenario 2: Idempotent backfill & duplicate-session protection
    -- ------------------------------------------------------------------------
    RESET ROLE;
    DELETE FROM public.exchange_sessions WHERE allocation_id = v_alloc_main;

    -- Run idempotent backfill SQL (same pattern as migration)
    INSERT INTO public.exchange_sessions (allocation_id, status)
    SELECT ma.id,
           CASE
               WHEN ma.status = 'reserved' THEN 'coordinating'
               WHEN ma.status = 'meeting_proposed' THEN 'coordinating'
               WHEN ma.status = 'meeting_confirmed' THEN 'meeting_agreed'
               WHEN ma.status = 'in_progress' THEN 'awaiting_dual_confirmation'
               WHEN ma.status IN ('completed', 'resolved_completed') THEN 'completed'
               WHEN ma.status IN ('cancelled_by_cash_provider', 'cancelled_by_upi_provider', 'expired', 'resolved_cancelled') THEN 'cancelled'
               WHEN ma.status = 'disputed' THEN 'disputed'
               ELSE 'coordinating'
           END
    FROM public.match_allocations AS ma
    WHERE ma.id = v_alloc_main
    ON CONFLICT (allocation_id) DO NOTHING;

    -- Repeat backfill to prove idempotency
    INSERT INTO public.exchange_sessions (allocation_id, status)
    SELECT ma.id, 'coordinating'
    FROM public.match_allocations AS ma
    WHERE ma.id = v_alloc_main
    ON CONFLICT (allocation_id) DO NOTHING;

    SELECT * INTO v_session_row FROM public.exchange_sessions WHERE allocation_id = v_alloc_main;
    v_session_main := v_session_row.id;
    IF v_session_row.id IS NULL OR v_session_row.status <> 'coordinating' THEN
        RAISE EXCEPTION 'Scenario 2 failed: backfill did not restore coordinating session';
    END IF;

    v_dup_caught := false;
    BEGIN
        INSERT INTO public.exchange_sessions (allocation_id, status) VALUES (v_alloc_main, 'coordinating');
    EXCEPTION WHEN unique_violation THEN
        v_dup_caught := true;
    END;
    IF NOT v_dup_caught THEN
        RAISE EXCEPTION 'Scenario 2 failed: duplicate exchange_session for same allocation was permitted';
    END IF;

    -- ------------------------------------------------------------------------
    -- Scenario 3, 4, 5: Participant guard, public-place attestation, meet time
    -- ------------------------------------------------------------------------
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff3333-3333-4333-8333-333333333333', true);
    BEGIN
        PERFORM public.propose_meeting_point(
            v_alloc_main, 'Third Wave Coffee', '100 Feet Road, Indiranagar', NULL,
            12.9784, 77.6408, v_meet_at, true
        );
        RAISE EXCEPTION 'Scenario 3 failed: non-participant proposed meeting point';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    BEGIN
        PERFORM public.propose_meeting_point(
            v_alloc_main, 'Third Wave Coffee', '100 Feet Road, Indiranagar', NULL,
            12.9784, 77.6408, v_meet_at, false
        );
        RAISE EXCEPTION 'Scenario 4 failed: unattested private place allowed';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%PUBLIC_PLACE_ATTESTATION_REQUIRED%' THEN
            RAISE EXCEPTION 'Scenario 4 unexpected error: %', SQLERRM;
        END IF;
    END;

    -- Past meet time
    BEGIN
        PERFORM public.propose_meeting_point(
            v_alloc_main, 'Third Wave Coffee', '100 Feet Road, Indiranagar', NULL,
            12.9784, 77.6408, now() - interval '10 minutes', true
        );
        RAISE EXCEPTION 'Scenario 5a failed: past proposed_meet_at allowed';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%INVALID_MEETING_TIME%' THEN
            RAISE EXCEPTION 'Scenario 5a unexpected error: %', SQLERRM;
        END IF;
    END;

    -- Outside intent availability window (> 24h default / > 48h cap)
    BEGIN
        PERFORM public.propose_meeting_point(
            v_alloc_main, 'Third Wave Coffee', '100 Feet Road, Indiranagar', NULL,
            12.9784, 77.6408, now() + interval '72 hours', true
        );
        RAISE EXCEPTION 'Scenario 5b failed: over-window proposed_meet_at allowed';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%INVALID_MEETING_TIME%' THEN
            RAISE EXCEPTION 'Scenario 5b unexpected error: %', SQLERRM;
        END IF;
    END;

    -- ------------------------------------------------------------------------
    -- Scenario 6 & 7: Valid proposal + duplicate pending proposal guard
    -- ------------------------------------------------------------------------
    v_res := public.propose_meeting_point(
        v_alloc_main, 'Third Wave Coffee', '100 Feet Road, Indiranagar, Bengaluru 560038',
        'ChIJtestplace001', 12.9784, 77.6408, v_meet_at, true, v_idem_prop
    );
    SELECT (elem ->> 'id')::uuid
    INTO v_prop_1
    FROM jsonb_array_elements(v_res -> 'allocation' -> 'location_proposals') AS elem
    WHERE (elem ->> 'status') = 'proposed';
    IF v_prop_1 IS NULL THEN
        RAISE EXCEPTION 'Scenario 6 failed: missing proposed location_proposal in %', v_res;
    END IF;

    IF ((v_res -> 'allocation') ->> 'status') <> 'meeting_proposed' THEN
        RAISE EXCEPTION 'Scenario 6 failed: allocation not in meeting_proposed: %', v_res;
    END IF;
    IF ((v_res -> 'allocation' -> 'exchange_session') ->> 'status') <> 'coordinating' THEN
        RAISE EXCEPTION 'Scenario 6 failed: session should stay coordinating until approved';
    END IF;

    -- Replay with same idempotency key succeeds idempotently
    v_res2 := public.propose_meeting_point(
        v_alloc_main, 'Third Wave Coffee', '100 Feet Road, Indiranagar, Bengaluru 560038',
        'ChIJtestplace001', 12.9784, 77.6408, v_meet_at, true, v_idem_prop
    );
    IF (((v_res2 -> 'allocation' -> 'location_proposals' -> 0) ->> 'id')::uuid) <> v_prop_1 THEN
        RAISE EXCEPTION 'Scenario 20 failed: idempotent propose replay returned different proposal';
    END IF;

    -- Replay idempotency key with conflicting arguments raises IDEMPOTENCY_CONFLICT (23505)
    BEGIN
        PERFORM public.propose_meeting_point(
            v_alloc_main, 'Different Place', 'Different Road',
            NULL, 12.9784, 77.6408, v_meet_at, true, v_idem_prop
        );
        RAISE EXCEPTION 'Scenario 20 failed: idempotency conflict not detected on propose_meeting_point';
    EXCEPTION WHEN unique_violation THEN
        IF SQLERRM NOT LIKE '%IDEMPOTENCY_CONFLICT%' THEN
            RAISE EXCEPTION 'Scenario 20 unexpected error: %', SQLERRM;
        END IF;
    END;

    -- Concurrent / second open proposal rejected (PROPOSAL_ALREADY_PENDING)
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    BEGIN
        PERFORM public.propose_meeting_point(
            v_alloc_main, 'Indiranagar Metro', 'CMH Road, Indiranagar',
            NULL, 12.9783, 77.6387, v_meet_at, true
        );
        RAISE EXCEPTION 'Scenario 7 failed: simultaneous open proposal allowed';
    EXCEPTION WHEN unique_violation THEN
        IF SQLERRM NOT LIKE '%PROPOSAL_ALREADY_PENDING%' THEN
            RAISE EXCEPTION 'Scenario 7 unexpected error: %', SQLERRM;
        END IF;
    END;

    -- ------------------------------------------------------------------------
    -- Scenario 8 & 9: Self-approval blocked, withdraw & reject return to reserved
    -- ------------------------------------------------------------------------
    -- Proposer cannot approve own proposal
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    BEGIN
        PERFORM public.respond_to_meeting_proposal(v_prop_1, 'approve');
        RAISE EXCEPTION 'Scenario 8 failed: proposer approved own proposal';
    EXCEPTION WHEN insufficient_privilege THEN
        IF SQLERRM NOT LIKE '%CANNOT_APPROVE_OWN_PROPOSAL%' THEN
            RAISE EXCEPTION 'Scenario 8 unexpected error: %', SQLERRM;
        END IF;
    END;

    -- Counterparty cannot withdraw proposer's proposal
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    BEGIN
        PERFORM public.respond_to_meeting_proposal(v_prop_1, 'withdraw');
        RAISE EXCEPTION 'Scenario 8b failed: counterparty withdrew someone elses proposal';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Proposer withdraws own proposal -> returns to reserved & coordinates hidden in payload
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_res := public.respond_to_meeting_proposal(v_prop_1, 'withdraw');
    IF ((v_res -> 'allocation') ->> 'status') <> 'reserved' THEN
        RAISE EXCEPTION 'Scenario 9a failed: withdraw did not revert allocation to reserved: %', v_res;
    END IF;
    IF ((v_res -> 'allocation' -> 'location_proposals' -> 0) ->> 'exact_lat') IS NOT NULL THEN
        RAISE EXCEPTION 'Scenario 9a failed: withdrawn proposal leaked exact_lat in payload';
    END IF;

    -- User 2 proposes, User 1 rejects -> reverts to reserved & hides rejected coordinates
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    v_res := public.propose_meeting_point(
        v_alloc_main, 'Indiranagar Metro Gate 1', 'CMH Road, Indiranagar',
        NULL, 12.9783, 77.6387, v_meet_at, true
    );
    SELECT (elem ->> 'id')::uuid
    INTO v_prop_2
    FROM jsonb_array_elements(v_res -> 'allocation' -> 'location_proposals') AS elem
    WHERE (elem ->> 'status') = 'proposed';
    IF v_prop_2 IS NULL OR (((v_res -> 'allocation' -> 'location_proposals' -> 0) ->> 'id')::uuid) <> v_prop_2 THEN
        RAISE EXCEPTION 'Scenario 9b failed: open proposed proposal not deterministically ordered first: %', v_res;
    END IF;

    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_res := public.respond_to_meeting_proposal(v_prop_2, 'reject');
    IF ((v_res -> 'allocation') ->> 'status') <> 'reserved' THEN
        RAISE EXCEPTION 'Scenario 9b failed: reject did not revert allocation to reserved: %', v_res;
    END IF;
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(v_res -> 'allocation' -> 'location_proposals') elem
        WHERE (elem ->> 'exact_lat') IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'Scenario 9b failed: rejected proposal leaked exact_lat';
    END IF;

    -- ------------------------------------------------------------------------
    -- Scenario 11 (Pre-confirmation guard): Cannot confirm before meeting_confirmed
    -- ------------------------------------------------------------------------
    BEGIN
        PERFORM public.confirm_exchange_completion(v_alloc_main);
        RAISE EXCEPTION 'Scenario 11 failed: confirm_exchange_completion succeeded before meeting_confirmed';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- ------------------------------------------------------------------------
    -- Scenario 10: Fresh proposal + counterparty approval -> meeting_confirmed
    -- ------------------------------------------------------------------------
    v_res := public.propose_meeting_point(
        v_alloc_main, 'Indiranagar BDA Complex', '12th Main, Indiranagar, Bengaluru',
        'ChIJapproved001', 12.9756, 77.6395, v_meet_at, true
    );
    SELECT (elem ->> 'id')::uuid
    INTO v_prop_3
    FROM jsonb_array_elements(v_res -> 'allocation' -> 'location_proposals') AS elem
    WHERE (elem ->> 'status') = 'proposed';
    IF v_prop_3 IS NULL OR (((v_res -> 'allocation' -> 'location_proposals' -> 0) ->> 'id')::uuid) <> v_prop_3 THEN
        RAISE EXCEPTION 'Scenario 10 failed: new open proposal should precede rejected/withdrawn rows: %', v_res;
    END IF;

    -- Outsider cannot respond
    PERFORM set_config('request.jwt.claim.sub', 'ffff3333-3333-4333-8333-333333333333', true);
    BEGIN
        PERFORM public.respond_to_meeting_proposal(v_prop_3, 'approve');
        RAISE EXCEPTION 'Scenario 3b failed: outsider responded to proposal';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;

    -- Counterparty approves
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    v_res := public.respond_to_meeting_proposal(v_prop_3, 'approve', v_idem_resp);
    IF ((v_res -> 'allocation') ->> 'status') <> 'meeting_confirmed'
       OR ((v_res -> 'allocation' -> 'exchange_session') ->> 'status') <> 'meeting_agreed'
       OR (((v_res -> 'allocation' -> 'exchange_session') ->> 'agreed_location_proposal_id')::uuid) <> v_prop_3
       OR (((v_res -> 'allocation' -> 'location_proposals' -> 0) ->> 'id')::uuid) <> v_prop_3
       OR (((v_res -> 'allocation' -> 'location_proposals' -> 1) ->> 'id')::uuid) <> v_prop_2
       OR (((v_res -> 'allocation' -> 'location_proposals' -> 2) ->> 'id')::uuid) <> v_prop_1 THEN
        RAISE EXCEPTION 'Scenario 10 failed: unexpected approval state or proposal ordering: %', v_res;
    END IF;

    -- Idempotent replay on respond_to_meeting_proposal
    v_res2 := public.respond_to_meeting_proposal(v_prop_3, 'approve', v_idem_resp);
    IF ((v_res2 -> 'allocation') ->> 'status') <> 'meeting_confirmed' THEN
        RAISE EXCEPTION 'Scenario 20 failed: idempotent respond replay failed';
    END IF;

    -- Proposing after meeting_confirmed is rejected
    BEGIN
        PERFORM public.propose_meeting_point(
            v_alloc_main, 'Another Place', 'Indiranagar',
            NULL, 12.9756, 77.6395, v_meet_at, true
        );
        RAISE EXCEPTION 'Scenario 11b failed: proposal allowed after meeting_confirmed';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- Non-participant cannot confirm exchange completion
    PERFORM set_config('request.jwt.claim.sub', 'ffff3333-3333-4333-8333-333333333333', true);
    BEGIN
        PERFORM public.confirm_exchange_completion(v_alloc_main);
        RAISE EXCEPTION 'Scenario 3c failed: outsider confirmed exchange completion';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;

    -- ------------------------------------------------------------------------
    -- Scenario 12 & 13: Dual confirmation Step 1 (in_progress) + duplicate guard
    -- ------------------------------------------------------------------------
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_res := public.confirm_exchange_completion(v_alloc_main, v_idem_conf);

    IF ((v_res -> 'allocation') ->> 'status') <> 'in_progress'
       OR ((v_res -> 'allocation' -> 'exchange_session') ->> 'status') <> 'awaiting_dual_confirmation'
       OR COALESCE(((v_res -> 'allocation') ->> 'viewer_has_confirmed')::boolean, false) <> true
       OR COALESCE(((v_res -> 'allocation') ->> 'peer_has_confirmed')::boolean, true) <> false THEN
        RAISE EXCEPTION 'Scenario 12 failed: unexpected 1st confirmation state: %', v_res;
    END IF;

    -- Same party replay with SAME idempotency key succeeds idempotently
    v_res2 := public.confirm_exchange_completion(v_alloc_main, v_idem_conf);
    IF ((v_res2 -> 'allocation') ->> 'status') <> 'in_progress' THEN
        RAISE EXCEPTION 'Scenario 20 failed: idempotent confirm replay failed';
    END IF;

    -- Same party duplicate confirmation with DIFFERENT idempotency key rejected
    BEGIN
        PERFORM public.confirm_exchange_completion(v_alloc_main, gen_random_uuid());
        RAISE EXCEPTION 'Scenario 13 failed: duplicate confirmation by cash provider succeeded';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN
        IF SQLERRM NOT LIKE '%ALREADY_CONFIRMED%' THEN
            RAISE EXCEPTION 'Scenario 13 unexpected error: %', SQLERRM;
        END IF;
    END;

    -- Capacity still reserved, 0 completed so far
    RESET ROLE;
    SELECT * INTO v_intent_row FROM public.liquidity_intents WHERE id = v_u1_cash_5k;
    IF v_intent_row.reserved_amount_paise <> 300000 OR v_intent_row.completed_amount_paise <> 0 THEN
        RAISE EXCEPTION 'Scenario 12 failed: capacity changed before dual confirmation: %', v_intent_row;
    END IF;

    -- ------------------------------------------------------------------------
    -- Scenario 14 & 15a: Second confirmation -> completed & partial/full intent update
    -- ------------------------------------------------------------------------
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    v_res := public.confirm_exchange_completion(v_alloc_main);

    IF ((v_res -> 'allocation') ->> 'status') <> 'completed'
       OR ((v_res -> 'allocation' -> 'exchange_session') ->> 'status') <> 'completed'
       OR ((v_res -> 'allocation') ->> 'completed_at') IS NULL THEN
        RAISE EXCEPTION 'Scenario 14 failed: unexpected 2nd confirmation state: %', v_res;
    END IF;

    RESET ROLE;
    -- Conversation moved to read_only
    SELECT status INTO v_conv_status FROM public.conversations WHERE allocation_id = v_alloc_main;
    IF v_conv_status <> 'read_only' THEN
        RAISE EXCEPTION 'Scenario 14 failed: conversation did not transition to read_only, got %', v_conv_status;
    END IF;

    -- Both intents: 300k moved from reserved -> completed; remaining 200k => partially_allocated
    SELECT * INTO v_intent_row FROM public.liquidity_intents WHERE id = v_u1_cash_5k;
    IF v_intent_row.reserved_amount_paise <> 0 OR v_intent_row.completed_amount_paise <> 300000 OR v_intent_row.status <> 'partially_allocated' THEN
        RAISE EXCEPTION 'Scenario 15a failed on v_u1_cash_5k: %', v_intent_row;
    END IF;

    SELECT * INTO v_intent_row FROM public.liquidity_intents WHERE id = v_u2_upi_5k;
    IF v_intent_row.reserved_amount_paise <> 0 OR v_intent_row.completed_amount_paise <> 300000 OR v_intent_row.status <> 'partially_allocated' THEN
        RAISE EXCEPTION 'Scenario 15a failed on v_u2_upi_5k: %', v_intent_row;
    END IF;

    -- Complete remaining 200k -> intents transition to 'completed'
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    v_mr_partial_a := (public.create_match_request(v_u2_upi_5k, v_u1_cash_5k, 200000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_alloc_partial_a := ((public.respond_to_match_request(v_mr_partial_a, 'accept') -> 'allocation') ->> 'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_partial_a, 'Metro Coffee', 'Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true);
    SELECT (elem ->> 'id')::uuid INTO v_prop_rep2 FROM jsonb_array_elements(v_res -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_rep2, 'approve');
    PERFORM public.confirm_exchange_completion(v_alloc_partial_a);
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    PERFORM public.confirm_exchange_completion(v_alloc_partial_a);

    RESET ROLE;
    SELECT * INTO v_intent_row FROM public.liquidity_intents WHERE id = v_u1_cash_5k;
    IF v_intent_row.completed_amount_paise <> 500000 OR v_intent_row.remaining_amount_paise <> 0 OR v_intent_row.status <> 'completed' THEN
        RAISE EXCEPTION 'Scenario 15b failed: v_u1_cash_5k should be completed, got %', v_intent_row;
    END IF;
    SELECT * INTO v_intent_row FROM public.liquidity_intents WHERE id = v_u2_upi_5k;
    IF v_intent_row.completed_amount_paise <> 500000 OR v_intent_row.status <> 'completed' THEN
        RAISE EXCEPTION 'Scenario 15b failed: v_u2_upi_5k should be completed, got %', v_intent_row;
    END IF;

    -- Scenario 15c: Paused intent stays paused when partial allocation completes
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_u1_cash_paused := (public.create_my_liquidity_intent('cash', 'upi', 400000, 'Indiranagar, Bengaluru', 12.9784, 77.6408)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    v_u2_upi_paused := (public.create_my_liquidity_intent('upi', 'cash', 200000, 'Indiranagar, Bengaluru', 12.9784, 77.6408)->>'id')::uuid;
    v_mr_paused := (public.create_match_request(v_u2_upi_paused, v_u1_cash_paused, 200000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_alloc_paused := ((public.respond_to_match_request(v_mr_paused, 'accept') -> 'allocation') ->> 'id')::uuid;
    PERFORM public.pause_my_liquidity_intent(v_u1_cash_paused, true);
    v_res := public.propose_meeting_point(v_alloc_paused, 'Pause Venue', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true);
    SELECT (elem ->> 'id')::uuid INTO v_prop_rep3 FROM jsonb_array_elements(v_res -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_rep3, 'approve');
    PERFORM public.confirm_exchange_completion(v_alloc_paused);
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    PERFORM public.confirm_exchange_completion(v_alloc_paused);

    RESET ROLE;
    SELECT * INTO v_intent_row FROM public.liquidity_intents WHERE id = v_u1_cash_paused;
    IF v_intent_row.completed_amount_paise <> 200000 OR v_intent_row.status <> 'paused' THEN
        RAISE EXCEPTION 'Scenario 15c failed: paused intent with remaining capacity should stay paused, got %', v_intent_row;
    END IF;

    -- ------------------------------------------------------------------------
    -- Scenario 16: Reputation events, completed_exchanges_count, tier transition
    -- Users 1 & 2 now have 3 completed exchanges and 0 cancelled -> 'established'!
    -- ------------------------------------------------------------------------
    SELECT count(*) INTO v_cnt FROM public.reputation_events
    WHERE user_id IN (v_u1_pu, v_u2_pu) AND event_type = 'exchange_completed' AND delta_completed = 1;
    IF v_cnt <> 6 THEN
        RAISE EXCEPTION 'Scenario 16 failed: expected 6 exchange_completed reputation_events across U1/U2, got %', v_cnt;
    END IF;

    SELECT * INTO v_prof_u1 FROM public.user_profiles WHERE user_id = v_u1_pu;
    SELECT * INTO v_prof_u2 FROM public.user_profiles WHERE user_id = v_u2_pu;
    IF v_prof_u1.completed_exchanges_count <> 3 OR v_prof_u1.reliability_tier <> 'established'
       OR v_prof_u2.completed_exchanges_count <> 3 OR v_prof_u2.reliability_tier <> 'established' THEN
        RAISE EXCEPTION 'Scenario 16 failed: expected 3 completed & tier established, got U1=(%, %) U2=(%, %)',
            v_prof_u1.completed_exchanges_count, v_prof_u1.reliability_tier,
            v_prof_u2.completed_exchanges_count, v_prof_u2.reliability_tier;
    END IF;

    -- ------------------------------------------------------------------------
    -- Scenario 17 & 11c: Synchronized cancel_allocation (meeting_proposed vs meeting_confirmed)
    -- ------------------------------------------------------------------------
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_u1_cash_cancel := (public.create_my_liquidity_intent('cash', 'upi', 400000, 'Indiranagar, Bengaluru', 12.9784, 77.6408)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    v_u2_upi_cancel := (public.create_my_liquidity_intent('upi', 'cash', 400000, 'Indiranagar, Bengaluru', 12.9784, 77.6408)->>'id')::uuid;

    -- 17a: Cancel while meeting_proposed (neutral, closes session & withdraws open proposal)
    v_mr_cancel_prop := (public.create_match_request(v_u2_upi_cancel, v_u1_cash_cancel, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_alloc_cancel_prop := ((public.respond_to_match_request(v_mr_cancel_prop, 'accept') -> 'allocation') ->> 'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_cancel_prop, 'Cancel Cafe', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true);
    SELECT (elem ->> 'id')::uuid INTO v_prop_cancel FROM jsonb_array_elements(v_res -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM public.cancel_allocation(v_alloc_cancel_prop, 'Plan changed');

    -- Verify cancelled allocation cannot accept confirm/respond/propose
    BEGIN
        PERFORM public.confirm_exchange_completion(v_alloc_cancel_prop);
        RAISE EXCEPTION 'Scenario 11c failed: confirm allowed on cancelled allocation';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    BEGIN
        PERFORM public.respond_to_meeting_proposal(v_prop_cancel, 'approve');
        RAISE EXCEPTION 'Scenario 11d failed: respond allowed on withdrawn/cancelled proposal';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;
    BEGIN
        PERFORM public.propose_meeting_point(
            v_alloc_cancel_prop, 'Late Cafe', '100 Feet Road, Indiranagar',
            NULL, 12.9784, 77.6408, v_meet_at, true
        );
        RAISE EXCEPTION 'Scenario 11e failed: propose allowed on cancelled allocation';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    RESET ROLE;
    SELECT * INTO v_session_row FROM public.exchange_sessions WHERE allocation_id = v_alloc_cancel_prop;
    IF v_session_row.status <> 'cancelled' THEN
        RAISE EXCEPTION 'Scenario 17a failed: session not cancelled (%)', v_session_row.status;
    END IF;
    SELECT count(*) INTO v_cnt FROM public.location_proposals
    WHERE id = v_prop_cancel AND status = 'withdrawn';
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'Scenario 17a failed: open location proposal was not withdrawn';
    END IF;
    SELECT * INTO v_prof_u1 FROM public.user_profiles WHERE user_id = v_u1_pu;
    IF v_prof_u1.cancelled_allocations_count <> 0 THEN
        RAISE EXCEPTION 'Scenario 17a failed: pre-confirmation cancel should be reputation-neutral, got %', v_prof_u1.cancelled_allocations_count;
    END IF;

    -- 17b: Cancel while meeting_confirmed -> triggers late_cancellation penalty & closes session
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    v_mr_cancel_conf := (public.create_match_request(v_u2_upi_cancel, v_u1_cash_cancel, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_alloc_cancel_conf := ((public.respond_to_match_request(v_mr_cancel_conf, 'accept') -> 'allocation') ->> 'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_cancel_conf, 'Confirmed Cafe', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true);
    SELECT (elem ->> 'id')::uuid INTO v_prop_1 FROM jsonb_array_elements(v_res -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_1, 'approve');
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    PERFORM public.cancel_allocation(v_alloc_cancel_conf, 'Cannot reach venue');

    RESET ROLE;
    SELECT * INTO v_session_row FROM public.exchange_sessions WHERE allocation_id = v_alloc_cancel_conf;
    IF v_session_row.status <> 'cancelled' THEN
        RAISE EXCEPTION 'Scenario 17b failed: session not cancelled';
    END IF;
    SELECT * INTO v_prof_u1 FROM public.user_profiles WHERE user_id = v_u1_pu;
    IF v_prof_u1.cancelled_allocations_count <> 1 THEN
        RAISE EXCEPTION 'Scenario 17b failed: expected cancelled_allocations_count = 1 for late cancel, got %', v_prof_u1.cancelled_allocations_count;
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM public.reputation_events
        WHERE allocation_id = v_alloc_cancel_conf AND user_id = v_u1_pu AND event_type = 'late_cancellation'
    ) THEN
        RAISE EXCEPTION 'Scenario 17b failed: missing late_cancellation reputation_event';
    END IF;

    -- ------------------------------------------------------------------------
    -- Scenario 18: 4-hour post-meetup abandonment expiry & in_progress protection
    -- ------------------------------------------------------------------------
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_u1_cash_exp := (public.create_my_liquidity_intent('cash', 'upi', 400000, 'Indiranagar, Bengaluru', 12.9784, 77.6408)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    v_u2_upi_exp := (public.create_my_liquidity_intent('upi', 'cash', 400000, 'Indiranagar, Bengaluru', 12.9784, 77.6408)->>'id')::uuid;

    -- Allocation A: meeting_confirmed (will test past reservation_expires_at first, then >4h past scheduled_meet_at)
    v_mr_aband := (public.create_match_request(v_u2_upi_exp, v_u1_cash_exp, 150000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_alloc_aband := ((public.respond_to_match_request(v_mr_aband, 'accept') -> 'allocation') ->> 'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_aband, 'Aband Cafe', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true);
    SELECT (elem ->> 'id')::uuid INTO v_prop_aband FROM jsonb_array_elements(v_res -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_aband, 'approve');

    -- Allocation B: in_progress (must NEVER expire automatically)
    v_mr_inprog := (public.create_match_request(v_u2_upi_exp, v_u1_cash_exp, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_alloc_inprog := ((public.respond_to_match_request(v_mr_inprog, 'accept') -> 'allocation') ->> 'id')::uuid;
    v_res := public.propose_meeting_point(v_alloc_inprog, 'Active Cafe', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true);
    SELECT (elem ->> 'id')::uuid INTO v_prop_inprog FROM jsonb_array_elements(v_res -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_inprog, 'approve');
    PERFORM public.confirm_exchange_completion(v_alloc_inprog);

    RESET ROLE;
    -- Case 18a: Backdate reservation_expires_at on BOTH, scheduled_meet_at still upcoming -> NEITHER should expire
    UPDATE public.match_allocations
    SET reservation_expires_at = now() - interval '1 hour'
    WHERE id IN (v_alloc_aband, v_alloc_inprog);

    v_sweep := public._run_lifecycle_expiry(v_u1_pu);
    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_aband;
    IF v_alloc_row.status <> 'meeting_confirmed' THEN
        RAISE EXCEPTION 'Scenario 18a failed: meeting_confirmed expired prematurely at reservation_expires_at: %', v_alloc_row.status;
    END IF;

    -- Case 18b: Backdate scheduled_meet_at to 5 hours ago on both -> ONLY meeting_confirmed expires, in_progress stays in_progress
    UPDATE public.exchange_sessions
    SET scheduled_meet_at = now() - interval '5 hours'
    WHERE allocation_id IN (v_alloc_aband, v_alloc_inprog);

    v_sweep := public._run_lifecycle_expiry(v_u1_pu);

    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_aband;
    IF v_alloc_row.status <> 'expired' THEN
        RAISE EXCEPTION 'Scenario 18b failed: abandoned meeting_confirmed did not expire after 4h: %', v_alloc_row.status;
    END IF;
    SELECT * INTO v_session_row FROM public.exchange_sessions WHERE allocation_id = v_alloc_aband;
    IF v_session_row.status <> 'cancelled' THEN
        RAISE EXCEPTION 'Scenario 18b failed: abandoned exchange_session not cancelled: %', v_session_row.status;
    END IF;

    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_inprog;
    IF v_alloc_row.status <> 'in_progress' THEN
        RAISE EXCEPTION 'Scenario 18c failed: in_progress allocation must NEVER auto-expire, got %', v_alloc_row.status;
    END IF;

    -- ------------------------------------------------------------------------
    -- Scenario 19: RLS privacy verification on exchange_sessions & location_proposals
    -- ------------------------------------------------------------------------
    -- Outsider (User 3) sees 0 exchange_sessions and 0 location_proposals
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff3333-3333-4333-8333-333333333333', true);
    SELECT count(*) INTO v_cnt FROM public.exchange_sessions
    WHERE allocation_id IN (v_alloc_main, v_alloc_inprog, v_alloc_cancel_conf, v_alloc_aband);
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'Scenario 19a failed: User 3 saw % exchange_sessions', v_cnt;
    END IF;

    SELECT count(*) INTO v_cnt FROM public.location_proposals
    WHERE id IN (v_prop_1, v_prop_2, v_prop_3, v_prop_inprog, v_prop_aband, v_prop_cancel);
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'Scenario 19a failed: User 3 saw % location_proposals', v_cnt;
    END IF;

    -- Participant (User 1) sees ONLY open/approved proposals on active/completed/disputed allocations,
    -- NEVER rejected/withdrawn proposals (v_prop_1, v_prop_2, v_prop_cancel) and NEVER proposals on cancelled/expired allocations (v_prop_aband)
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    SELECT count(*) INTO v_cnt FROM public.location_proposals
    WHERE id IN (v_prop_1, v_prop_2, v_prop_cancel, v_prop_aband);
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'Scenario 19b failed: participant saw % hidden/cancelled/rejected location_proposals via RLS', v_cnt;
    END IF;

    SELECT count(*) INTO v_cnt FROM public.location_proposals
    WHERE id IN (v_prop_3, v_prop_inprog);
    IF v_cnt <> 2 THEN
        RAISE EXCEPTION 'Scenario 19b failed: participant should see approved active/completed proposals (expected 2, got %)', v_cnt;
    END IF;

    -- anon cannot read exchange_sessions or location_proposals
    RESET ROLE;
    SET LOCAL ROLE anon;
    BEGIN
        SELECT count(*) INTO v_cnt FROM public.exchange_sessions;
        IF v_cnt <> 0 THEN
            RAISE EXCEPTION 'Scenario 19c failed: anon saw % exchange_sessions', v_cnt;
        END IF;
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        SELECT count(*) INTO v_cnt FROM public.location_proposals;
        IF v_cnt <> 0 THEN
            RAISE EXCEPTION 'Scenario 19c failed: anon saw % location_proposals', v_cnt;
        END IF;
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    RESET ROLE;
END;
$$;

-- ============================================================================
-- 4. Stage 4.7 Edge-Case Expiry, Boundary, Grace & meeting_proposed Tests
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
(
    'ffff4444-4444-4444-8444-444444444444',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919400000004', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
),
(
    'ffff5555-5555-4555-8555-555555555555',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919400000005', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
)
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_u4_pu UUID;
    v_u5_pu UUID;

    v_u4_cash_a UUID;
    v_u5_upi_a UUID;
    v_u4_cash_b UUID;
    v_u5_upi_b UUID;

    v_mr_id UUID;
    v_alloc_null UUID;
    v_alloc_boundary UUID;
    v_alloc_after UUID;
    v_alloc_comp_grace UUID;
    v_alloc_comp_late UUID;
    v_alloc_cancel_ok UUID;
    v_alloc_cancel_late UUID;
    v_alloc_mp UUID;

    v_prop_id UUID;
    v_prop_mp UUID;
    v_sess_null UUID;
    v_sess_boundary UUID;
    v_sess_after UUID;
    v_sess_mp UUID;

    v_meet_at TIMESTAMPTZ := now() + interval '2 hours';
    v_res JSONB;
    v_sweep JSONB;
    v_alloc_row public.match_allocations%ROWTYPE;
    v_session_row public.exchange_sessions%ROWTYPE;
    v_cash_intent public.liquidity_intents%ROWTYPE;
    v_upi_intent public.liquidity_intents%ROWTYPE;
    v_prof_u4 public.user_profiles%ROWTYPE;
    v_prof_u5 public.user_profiles%ROWTYPE;
    v_cnt INT;
    v_prop_status TEXT;
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    -- Provision isolated EdgeCash (U4) & EdgeUpi (U5) users
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    v_u4_pu := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('EdgeCash', 'Bengaluru', 'en', NULL, true, true);
    v_u4_cash_a := (public.create_my_liquidity_intent('cash', 'upi', 1000000, 'Indiranagar, Bengaluru', 12.9784, 77.6408)->>'id')::uuid;
    v_u4_cash_b := (public.create_my_liquidity_intent('cash', 'upi', 2000000, 'Indiranagar, Bengaluru', 12.9784, 77.6408)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    v_u5_pu := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('EdgeUpi', 'Bengaluru', 'en', NULL, true, true);
    v_u5_upi_a := (public.create_my_liquidity_intent('upi', 'cash', 1000000, 'Indiranagar, Bengaluru', 12.9784, 77.6408)->>'id')::uuid;
    v_u5_upi_b := (public.create_my_liquidity_intent('upi', 'cash', 2000000, 'Indiranagar, Bengaluru', 12.9784, 77.6408)->>'id')::uuid;

    -- ------------------------------------------------------------------------
    -- Part 1: meeting_confirmed fallback when scheduled_meet_at IS NULL
    -- Expect COALESCE(NULL, reservation_expires_at) + interval '4 hours'
    -- ------------------------------------------------------------------------
    v_mr_id := (public.create_match_request(v_u5_upi_a, v_u4_cash_a, 200000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    v_alloc_null := ((public.respond_to_match_request(v_mr_id, 'accept') -> 'allocation') ->> 'id')::uuid;
    SELECT (elem ->> 'id')::uuid INTO v_prop_id FROM jsonb_array_elements(public.propose_meeting_point(v_alloc_null, 'Null Meet Cafe', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true) -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');

    RESET ROLE;
    SELECT id INTO v_sess_null FROM public.exchange_sessions WHERE allocation_id = v_alloc_null;

    -- Case 1a: scheduled_meet_at IS NULL, reservation_expires_at = now() - 2h (fallback deadline = now() + 2h -> protected)
    UPDATE public.exchange_sessions SET scheduled_meet_at = NULL WHERE id = v_sess_null;
    UPDATE public.match_allocations SET reservation_expires_at = now() - interval '2 hours' WHERE id = v_alloc_null;

    v_sweep := public._run_lifecycle_expiry(v_u4_pu);
    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_null;
    SELECT * INTO v_session_row FROM public.exchange_sessions WHERE id = v_sess_null;
    SELECT * INTO v_cash_intent FROM public.liquidity_intents WHERE id = v_u4_cash_a;
    IF (v_sweep->>'expired_allocations')::int <> 0
       OR v_alloc_row.status <> 'meeting_confirmed'
       OR v_session_row.status <> 'meeting_agreed'
       OR v_cash_intent.reserved_amount_paise <> 200000 THEN
        RAISE EXCEPTION 'Part 1a failed: NULL scheduled_meet_at expired early: sweep=%, alloc=%, session=%',
            v_sweep, v_alloc_row.status, v_session_row.status;
    END IF;

    -- Case 1b: reservation_expires_at = now() - 4h 1m -> fallback expires allocation & cancels session;
    -- also verify any open 'proposed' row would be withdrawn & approved row hidden via RLS
    UPDATE public.match_allocations SET reservation_expires_at = now() - interval '4 hours 1 minute' WHERE id = v_alloc_null;
    v_sweep := public._run_lifecycle_expiry(v_u4_pu);

    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_null;
    SELECT * INTO v_session_row FROM public.exchange_sessions WHERE id = v_sess_null;
    SELECT * INTO v_cash_intent FROM public.liquidity_intents WHERE id = v_u4_cash_a;
    SELECT * INTO v_upi_intent FROM public.liquidity_intents WHERE id = v_u5_upi_a;
    SELECT count(*) INTO v_cnt FROM public.location_proposals WHERE exchange_session_id = v_sess_null AND status = 'proposed';

    IF (v_sweep->>'expired_allocations')::int <> 1
       OR v_alloc_row.status <> 'expired'
       OR v_session_row.status <> 'cancelled'
       OR v_cnt <> 0
       OR v_cash_intent.reserved_amount_paise <> 0
       OR v_upi_intent.reserved_amount_paise <> 0 THEN
        RAISE EXCEPTION 'Part 1b failed: NULL fallback did not expire/sync cleanly: sweep=%, alloc=%, session=%',
            v_sweep, v_alloc_row.status, v_session_row.status;
    END IF;

    -- Participant sees 0 location_proposals for expired fallback allocation via RLS
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    SELECT count(*) INTO v_cnt FROM public.location_proposals WHERE exchange_session_id = v_sess_null;
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'Part 1b failed: expired session leaked % location_proposals via RLS', v_cnt;
    END IF;

    -- ------------------------------------------------------------------------
    -- Part 2: Four-hour expiry boundary (3h59m before, 4h00m exact, 4h01m after)
    -- Existing predicate uses `<= v_now`, so exact 4h00m boundary is inclusive.
    -- ------------------------------------------------------------------------
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    v_mr_id := (public.create_match_request(v_u5_upi_a, v_u4_cash_a, 200000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    v_alloc_boundary := ((public.respond_to_match_request(v_mr_id, 'accept') -> 'allocation') ->> 'id')::uuid;
    SELECT (elem ->> 'id')::uuid INTO v_prop_id FROM jsonb_array_elements(public.propose_meeting_point(v_alloc_boundary, 'Boundary Cafe', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true) -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');

    v_mr_id := (public.create_match_request(v_u5_upi_a, v_u4_cash_a, 200000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    v_alloc_after := ((public.respond_to_match_request(v_mr_id, 'accept') -> 'allocation') ->> 'id')::uuid;
    SELECT (elem ->> 'id')::uuid INTO v_prop_id FROM jsonb_array_elements(public.propose_meeting_point(v_alloc_after, 'After Cafe', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true) -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');

    RESET ROLE;
    SELECT id INTO v_sess_boundary FROM public.exchange_sessions WHERE allocation_id = v_alloc_boundary;
    SELECT id INTO v_sess_after FROM public.exchange_sessions WHERE allocation_id = v_alloc_after;

    -- Case 2.1: Before deadline -> 3 hours 59 minutes after scheduled_meet_at (and reservation_expires_at > scheduled_meet_at)
    UPDATE public.match_allocations
    SET reservation_expires_at = now() - interval '2 hours'
    WHERE id = v_alloc_boundary;
    UPDATE public.exchange_sessions
    SET scheduled_meet_at = now() - interval '3 hours 59 minutes'
    WHERE id = v_sess_boundary;

    v_sweep := public._run_lifecycle_expiry(v_u4_pu);
    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_boundary;
    SELECT * INTO v_session_row FROM public.exchange_sessions WHERE id = v_sess_boundary;
    SELECT * INTO v_cash_intent FROM public.liquidity_intents WHERE id = v_u4_cash_a;
    SELECT count(*) INTO v_cnt FROM public.match_events WHERE allocation_id = v_alloc_boundary AND event_type = 'allocation.expired';

    IF (v_sweep->>'expired_allocations')::int <> 0
       OR v_alloc_row.status <> 'meeting_confirmed'
       OR v_session_row.status <> 'meeting_agreed'
       OR v_cash_intent.reserved_amount_paise <> 400000
       OR v_cnt <> 0 THEN
        RAISE EXCEPTION 'Part 2.1 failed: 3h59m allocation expired or mutated prematurely (alloc=%, session=%, res=%, evts=%)',
            v_alloc_row.status, v_session_row.status, v_cash_intent.reserved_amount_paise, v_cnt;
    END IF;

    -- Case 2.3: Exact deadline (inclusive `<=`): scheduled_meet_at = now() - 4 hours
    UPDATE public.exchange_sessions
    SET scheduled_meet_at = now() - interval '4 hours'
    WHERE id = v_sess_boundary;

    -- Confirm and cancel RPCs must reject at exact 4h00m boundary before sweep
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    BEGIN
        PERFORM public.confirm_exchange_completion(v_alloc_boundary);
        RAISE EXCEPTION 'Part 2.3 failed: confirm allowed at exact 4h00m boundary';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN
        IF SQLERRM NOT LIKE '%ALLOCATION_EXPIRED%' THEN
            RAISE EXCEPTION 'Part 2.3 confirm unexpected error: %', SQLERRM;
        END IF;
    END;
    BEGIN
        PERFORM public.cancel_allocation(v_alloc_boundary, 'At exact boundary');
        RAISE EXCEPTION 'Part 2.3 failed: cancel allowed at exact 4h00m boundary';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN
        IF SQLERRM NOT LIKE '%ALLOCATION_EXPIRED%' THEN
            RAISE EXCEPTION 'Part 2.3 cancel unexpected error: %', SQLERRM;
        END IF;
    END;
    RESET ROLE;

    v_sweep := public._run_lifecycle_expiry(v_u4_pu);
    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_boundary;
    SELECT * INTO v_session_row FROM public.exchange_sessions WHERE id = v_sess_boundary;
    SELECT * INTO v_cash_intent FROM public.liquidity_intents WHERE id = v_u4_cash_a;
    SELECT count(*) INTO v_cnt FROM public.reputation_events WHERE allocation_id = v_alloc_boundary;

    IF (v_sweep->>'expired_allocations')::int <> 1
       OR v_alloc_row.status <> 'expired'
       OR v_session_row.status <> 'cancelled'
       OR v_cash_intent.reserved_amount_paise <> 200000
       OR v_cnt <> 0 THEN
        RAISE EXCEPTION 'Part 2.3 failed: exact 4h inclusive boundary did not expire cleanly (sweep=%, alloc=%, session=%, res=%)',
            v_sweep, v_alloc_row.status, v_session_row.status, v_cash_intent.reserved_amount_paise;
    END IF;

    -- Case 2.2: After deadline -> 4 hours 1 minute after scheduled_meet_at
    UPDATE public.exchange_sessions
    SET scheduled_meet_at = now() - interval '4 hours 1 minute'
    WHERE id = v_sess_after;

    v_sweep := public._run_lifecycle_expiry(v_u4_pu);
    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_after;
    SELECT * INTO v_session_row FROM public.exchange_sessions WHERE id = v_sess_after;
    SELECT * INTO v_cash_intent FROM public.liquidity_intents WHERE id = v_u4_cash_a;
    SELECT * INTO v_upi_intent FROM public.liquidity_intents WHERE id = v_u5_upi_a;
    SELECT count(*) INTO v_cnt FROM public.reputation_events WHERE allocation_id = v_alloc_after;

    IF (v_sweep->>'expired_allocations')::int <> 1
       OR v_alloc_row.status <> 'expired'
       OR v_session_row.status <> 'cancelled'
       OR v_cash_intent.reserved_amount_paise <> 0
       OR v_upi_intent.reserved_amount_paise <> 0
       OR v_cnt <> 0 THEN
        RAISE EXCEPTION 'Part 2.2 failed: 4h01m expiry did not cleanly release/cancel once: sweep=%, alloc=%, res=(%,%), rep=%',
            v_sweep, v_alloc_row.status, v_cash_intent.reserved_amount_paise, v_upi_intent.reserved_amount_paise, v_cnt;
    END IF;

    -- Verify zero open proposals remain and repeated expiry sweep releases nothing twice
    SELECT count(*) INTO v_cnt FROM public.location_proposals WHERE exchange_session_id = v_sess_after AND status = 'proposed';
    v_sweep := public._run_lifecycle_expiry(v_u4_pu);
    IF v_cnt <> 0 OR (v_sweep->>'expired_allocations')::int <> 0 THEN
        RAISE EXCEPTION 'Part 2.2 idempotency/proposal cleanup failed: open_props=%, sweep2=%', v_cnt, v_sweep;
    END IF;

    -- ------------------------------------------------------------------------
    -- Part 3A: confirm_exchange_completion around 4-hour grace deadline
    -- ------------------------------------------------------------------------
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    v_mr_id := (public.create_match_request(v_u5_upi_b, v_u4_cash_b, 200000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    v_alloc_comp_grace := ((public.respond_to_match_request(v_mr_id, 'accept') -> 'allocation') ->> 'id')::uuid;
    SELECT (elem ->> 'id')::uuid INTO v_prop_id FROM jsonb_array_elements(public.propose_meeting_point(v_alloc_comp_grace, 'Grace Confirm Cafe', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true) -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');

    v_mr_id := (public.create_match_request(v_u5_upi_b, v_u4_cash_b, 200000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    v_alloc_comp_late := ((public.respond_to_match_request(v_mr_id, 'accept') -> 'allocation') ->> 'id')::uuid;
    SELECT (elem ->> 'id')::uuid INTO v_prop_id FROM jsonb_array_elements(public.propose_meeting_point(v_alloc_comp_late, 'Late Confirm Cafe', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true) -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');

    RESET ROLE;
    -- Set grace confirmation allocation to 3h59m past meetup (reservation_expires_at = now() - 5h)
    UPDATE public.match_allocations SET reservation_expires_at = now() - interval '5 hours' WHERE id = v_alloc_comp_grace;
    UPDATE public.exchange_sessions SET scheduled_meet_at = now() - interval '3 hours 59 minutes' WHERE allocation_id = v_alloc_comp_grace;
    -- Set late confirmation allocation to 4h01m past meetup (unswept!)
    UPDATE public.exchange_sessions SET scheduled_meet_at = now() - interval '4 hours 1 minute' WHERE allocation_id = v_alloc_comp_late;

    -- Outsider U3 still blocked from confirming grace allocation
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff3333-3333-4333-8333-333333333333', true);
    BEGIN
        PERFORM public.confirm_exchange_completion(v_alloc_comp_grace);
        RAISE EXCEPTION 'Part 3A failed: outsider U3 confirmed allocation';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;

    -- U4 submits first confirmation within 4h grace period -> in_progress / awaiting_dual_confirmation
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    v_res := public.confirm_exchange_completion(v_alloc_comp_grace);
    IF ((v_res -> 'allocation') ->> 'status') <> 'in_progress'
       OR ((v_res -> 'allocation' -> 'exchange_session') ->> 'status') <> 'awaiting_dual_confirmation' THEN
        RAISE EXCEPTION 'Part 3A failed: first confirmation in grace period returned %', v_res;
    END IF;

    -- Duplicate first confirmation by U4 fails cleanly with ALREADY_CONFIRMED
    BEGIN
        PERFORM public.confirm_exchange_completion(v_alloc_comp_grace);
        RAISE EXCEPTION 'Part 3A failed: duplicate first confirmation allowed';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN
        IF SQLERRM NOT LIKE '%ALREADY_CONFIRMED%' THEN
            RAISE EXCEPTION 'Part 3A unexpected error on duplicate confirm: %', SQLERRM;
        END IF;
    END;

    -- U5 submits second confirmation -> completed cleanly once
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    v_res := public.confirm_exchange_completion(v_alloc_comp_grace);
    IF ((v_res -> 'allocation') ->> 'status') <> 'completed' THEN
        RAISE EXCEPTION 'Part 3A failed: second confirmation did not complete: %', v_res;
    END IF;

    -- Duplicate confirmation after completion fails with ALLOCATION_NOT_COMPLETABLE
    BEGIN
        PERFORM public.confirm_exchange_completion(v_alloc_comp_grace);
        RAISE EXCEPTION 'Part 3A failed: post-completion confirm allowed';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- Past 4h01m deadline on unswept meeting_confirmed -> rejected with ALLOCATION_EXPIRED
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    BEGIN
        PERFORM public.confirm_exchange_completion(v_alloc_comp_late);
        RAISE EXCEPTION 'Part 3A failed: late confirm after 4h01m succeeded';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN
        IF SQLERRM NOT LIKE '%ALLOCATION_EXPIRED%' THEN
            RAISE EXCEPTION 'Part 3A unexpected error after deadline: %', SQLERRM;
        END IF;
    END;

    RESET ROLE;
    SELECT * INTO v_cash_intent FROM public.liquidity_intents WHERE id = v_u4_cash_b;
    SELECT count(*) INTO v_cnt FROM public.reputation_events WHERE allocation_id = v_alloc_comp_grace;
    IF v_cash_intent.completed_amount_paise <> 200000 OR v_cnt <> 2 THEN
        RAISE EXCEPTION 'Part 3A accounting/reputation failed: completed=%, rep_count=%', v_cash_intent.completed_amount_paise, v_cnt;
    END IF;
    SELECT count(*) INTO v_cnt FROM public.match_events WHERE allocation_id = v_alloc_comp_grace AND event_type = 'exchange.completed';
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'Part 3A duplicate completion event detected: %', v_cnt;
    END IF;

    -- Clean up unswept late allocation via expiry sweep
    PERFORM public._run_lifecycle_expiry(v_u4_pu);
    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_comp_late;
    IF v_alloc_row.status <> 'expired' THEN
        RAISE EXCEPTION 'Part 3A cleanup failed: late allocation did not expire cleanly: %', v_alloc_row.status;
    END IF;

    -- ------------------------------------------------------------------------
    -- Part 3B: cancel_allocation around 4-hour grace deadline
    -- ------------------------------------------------------------------------
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    v_mr_id := (public.create_match_request(v_u5_upi_b, v_u4_cash_b, 150000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    v_alloc_cancel_ok := ((public.respond_to_match_request(v_mr_id, 'accept') -> 'allocation') ->> 'id')::uuid;
    SELECT (elem ->> 'id')::uuid INTO v_prop_id FROM jsonb_array_elements(public.propose_meeting_point(v_alloc_cancel_ok, 'Cancel Grace Cafe', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true) -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');

    v_mr_id := (public.create_match_request(v_u5_upi_b, v_u4_cash_b, 150000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    v_alloc_cancel_late := ((public.respond_to_match_request(v_mr_id, 'accept') -> 'allocation') ->> 'id')::uuid;
    SELECT (elem ->> 'id')::uuid INTO v_prop_id FROM jsonb_array_elements(public.propose_meeting_point(v_alloc_cancel_late, 'Cancel Late Cafe', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true) -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    PERFORM public.respond_to_meeting_proposal(v_prop_id, 'approve');

    RESET ROLE;
    UPDATE public.exchange_sessions SET scheduled_meet_at = now() - interval '3 hours 59 minutes' WHERE allocation_id = v_alloc_cancel_ok;
    UPDATE public.exchange_sessions SET scheduled_meet_at = now() - interval '4 hours 1 minute' WHERE allocation_id = v_alloc_cancel_late;

    -- Within grace (3h59m): U4 cancels confirmed allocation -> cancelled_by_cash_provider, late_cancellation recorded, capacity released once
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    v_res := public.cancel_allocation(v_alloc_cancel_ok, 'Cancelled during grace');
    IF ((v_res -> 'allocation') ->> 'status') <> 'cancelled_by_cash_provider'
       OR ((v_res -> 'allocation' -> 'exchange_session') ->> 'status') <> 'cancelled' THEN
        RAISE EXCEPTION 'Part 3B.1 failed: cancel inside grace returned %', v_res;
    END IF;

    -- Duplicate cancel rejected
    BEGIN
        PERFORM public.cancel_allocation(v_alloc_cancel_ok, 'Retry cancel');
        RAISE EXCEPTION 'Part 3B.1 failed: duplicate cancel allowed';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- After 4h01m deadline on unswept meeting_confirmed -> rejected with ALLOCATION_EXPIRED (no false late_cancellation!)
    BEGIN
        PERFORM public.cancel_allocation(v_alloc_cancel_late, 'Too late to cancel');
        RAISE EXCEPTION 'Part 3B.2 failed: cancel allowed past 4h01m deadline';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN
        IF SQLERRM NOT LIKE '%ALLOCATION_EXPIRED%' THEN
            RAISE EXCEPTION 'Part 3B.2 unexpected error: %', SQLERRM;
        END IF;
    END;

    RESET ROLE;
    SELECT * INTO v_prof_u4 FROM public.user_profiles WHERE user_id = v_u4_pu;
    SELECT * INTO v_prof_u5 FROM public.user_profiles WHERE user_id = v_u5_pu;
    SELECT count(*) INTO v_cnt FROM public.reputation_events WHERE allocation_id = v_alloc_cancel_late;
    IF v_prof_u4.cancelled_allocations_count <> 1 OR v_prof_u5.cancelled_allocations_count <> 0 OR v_cnt <> 0 THEN
        RAISE EXCEPTION 'Part 3B reputation mismatch: u4_cancel=%, u5_cancel=%, late_rep=%',
            v_prof_u4.cancelled_allocations_count, v_prof_u5.cancelled_allocations_count, v_cnt;
    END IF;

    -- Sweep overdue allocation -> expired, session cancelled, capacity released to 0 reserved
    PERFORM public._run_lifecycle_expiry(v_u4_pu);
    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_cancel_late;
    SELECT * INTO v_session_row FROM public.exchange_sessions WHERE allocation_id = v_alloc_cancel_late;
    SELECT * INTO v_cash_intent FROM public.liquidity_intents WHERE id = v_u4_cash_b;
    IF v_alloc_row.status <> 'expired' OR v_session_row.status <> 'cancelled' OR v_cash_intent.reserved_amount_paise <> 0 THEN
        RAISE EXCEPTION 'Part 3B.2 cleanup failed: alloc=%, session=%, reserved=%',
            v_alloc_row.status, v_session_row.status, v_cash_intent.reserved_amount_paise;
    END IF;

    -- ------------------------------------------------------------------------
    -- Part 4: meeting_proposed expiry past reservation_expires_at
    -- ------------------------------------------------------------------------
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    v_mr_id := (public.create_match_request(v_u5_upi_b, v_u4_cash_b, 150000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff4444-4444-4444-8444-444444444444', true);
    v_alloc_mp := ((public.respond_to_match_request(v_mr_id, 'accept') -> 'allocation') ->> 'id')::uuid;
    SELECT (elem ->> 'id')::uuid INTO v_prop_mp FROM jsonb_array_elements(public.propose_meeting_point(v_alloc_mp, 'Proposed Only Cafe', '100 Feet Road, Indiranagar', NULL, 12.9784, 77.6408, v_meet_at, true) -> 'allocation' -> 'location_proposals') AS elem WHERE (elem ->> 'status') = 'proposed';

    RESET ROLE;
    SELECT id INTO v_sess_mp FROM public.exchange_sessions WHERE allocation_id = v_alloc_mp;

    -- Before deadline (1m remaining): reservation does NOT expire prematurely
    UPDATE public.match_allocations SET reservation_expires_at = now() + interval '1 minute' WHERE id = v_alloc_mp;
    v_sweep := public._run_lifecycle_expiry(v_u4_pu);
    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_mp;
    IF (v_sweep->>'expired_allocations')::int <> 0 OR v_alloc_row.status <> 'meeting_proposed' THEN
        RAISE EXCEPTION 'Part 4 before-deadline failed: sweep=%, alloc=%', v_sweep, v_alloc_row.status;
    END IF;

    -- Exact reservation_expires_at (= now()): proposal respond rejected & sweep expires
    UPDATE public.match_allocations SET reservation_expires_at = now() WHERE id = v_alloc_mp;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff5555-5555-4555-8555-555555555555', true);
    BEGIN
        PERFORM public.respond_to_meeting_proposal(v_prop_mp, 'approve');
        RAISE EXCEPTION 'Part 4 exact-deadline failed: respond allowed at exact reservation_expires_at';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN
        IF SQLERRM NOT LIKE '%ALLOCATION_EXPIRED%' THEN
            RAISE EXCEPTION 'Part 4 exact-deadline unexpected error: %', SQLERRM;
        END IF;
    END;
    RESET ROLE;

    -- After deadline (-1m): sweep expires allocation, closes session, withdraws proposal
    UPDATE public.match_allocations SET reservation_expires_at = now() - interval '1 minute' WHERE id = v_alloc_mp;

    v_sweep := public._run_lifecycle_expiry(v_u4_pu);

    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_mp;
    SELECT * INTO v_session_row FROM public.exchange_sessions WHERE id = v_sess_mp;
    SELECT status INTO v_prop_status FROM public.location_proposals WHERE id = v_prop_mp;
    SELECT * INTO v_cash_intent FROM public.liquidity_intents WHERE id = v_u4_cash_b;
    SELECT * INTO v_upi_intent FROM public.liquidity_intents WHERE id = v_u5_upi_b;
    SELECT count(*) INTO v_cnt FROM public.reputation_events WHERE allocation_id = v_alloc_mp;

    IF (v_sweep->>'expired_allocations')::int <> 1
       OR v_alloc_row.status <> 'expired'
       OR v_session_row.status <> 'cancelled'
       OR v_prop_status <> 'withdrawn'
       OR v_cash_intent.reserved_amount_paise <> 0
       OR v_upi_intent.reserved_amount_paise <> 0
       OR v_cnt <> 0 THEN
        RAISE EXCEPTION 'Part 4 failed: sweep=%, alloc=%, session=%, prop=%, res=(%,%), rep=%',
            v_sweep, v_alloc_row.status, v_session_row.status, v_prop_status,
            v_cash_intent.reserved_amount_paise, v_upi_intent.reserved_amount_paise, v_cnt;
    END IF;

    -- Repeated expiry run causes 0 side effects and 0 duplicate events
    v_sweep := public._run_lifecycle_expiry(v_u4_pu);
    SELECT count(*) INTO v_cnt FROM public.match_events WHERE allocation_id = v_alloc_mp AND event_type = 'allocation.expired';
    IF (v_sweep->>'expired_allocations')::int <> 0 OR v_cnt <> 1 THEN
        RAISE EXCEPTION 'Part 4 idempotency failed: sweep2=%, expired_events=%', v_sweep, v_cnt;
    END IF;
END;
$$;

ROLLBACK;
