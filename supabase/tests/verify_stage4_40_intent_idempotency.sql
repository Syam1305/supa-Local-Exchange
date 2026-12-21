-- Stage 4.40 — Intent Lifecycle Idempotency Regression Verification
-- Covers `update_my_liquidity_intent`, `pause_my_liquidity_intent`, and
-- `cancel_my_liquidity_intent`: overload cleanup, privilege hardening,
-- exact stored-response replay, zero version/audit/history duplication,
-- conflict rejection (`23505`), failed-attempt non-persistence, unauthorized
-- isolation, and reservation/completed capacity preservation.
-- Executes inside a rolled-back transaction.

BEGIN;

-- ============================================================================
-- 1. Static Signature Overload, Security Definer & Privilege Checks
-- ============================================================================
DO $$
DECLARE
    v_cnt INT;
    v_bad_fn INT;
    v_anon_exec INT;
BEGIN
    SELECT count(*) INTO v_cnt
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
          'update_my_liquidity_intent',
          'pause_my_liquidity_intent',
          'cancel_my_liquidity_intent'
      );
    IF v_cnt <> 3 THEN
        RAISE EXCEPTION 'Expected exactly 3 single-overload intent RPCs, found %', v_cnt;
    END IF;

    SELECT count(*) INTO v_bad_fn
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
          'update_my_liquidity_intent',
          'pause_my_liquidity_intent',
          'cancel_my_liquidity_intent'
      )
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );
    IF v_bad_fn <> 0 THEN
        RAISE EXCEPTION 'Found % intent RPCs without hardened SECURITY DEFINER search_path', v_bad_fn;
    END IF;

    SELECT count(*) INTO v_anon_exec
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name IN (
          'update_my_liquidity_intent',
          'pause_my_liquidity_intent',
          'cancel_my_liquidity_intent'
      )
      AND grantee IN ('PUBLIC', 'anon');
    IF v_anon_exec <> 0 THEN
        RAISE EXCEPTION 'Found % unsafe PUBLIC/anon grants on intent RPCs', v_anon_exec;
    END IF;
END;
$$;

-- ============================================================================
-- 2. Isolated Test Users & Behavioral Verification
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
('ffff1111-1111-4111-8111-111111111111','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919396000001',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('ffff2222-2222-4222-8222-222222222222','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919396000002',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('ffff3333-3333-4333-8333-333333333333','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919396000003',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_u1 UUID;
    v_u2 UUID;
    v_u_susp UUID;
    v_i1 UUID;
    v_i_res UUID;
    v_i2_upi UUID;
    v_mr UUID;

    v_k_upd UUID := gen_random_uuid();
    v_k_upd_fail UUID := gen_random_uuid();
    v_k_pause UUID := gen_random_uuid();
    v_k_resume UUID := gen_random_uuid();
    v_k_pause_fail UUID := gen_random_uuid();
    v_k_cancel UUID := gen_random_uuid();
    v_k_cancel_fail UUID := gen_random_uuid();

    v_deadline TIMESTAMPTZ := now() + interval '5 days';
    v_res1 JSONB;
    v_res2 JSONB;
    v_row public.liquidity_intents%ROWTYPE;
    v_audit_cnt INT;
    v_hist_cnt INT;
    v_idem_cnt INT;
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    -- Provision owner U1, outsider U2, and suspended user U_susp
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_u1 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('IdemOwner', 'Bengaluru', 'en', NULL, true, true);
    v_i1 := (public.create_my_liquidity_intent('cash', 'upi', 500000, 'Indiranagar, Bengaluru', 12.98, 77.64, 3000, v_deadline, 'Initial note')->>'id')::uuid;
    v_i_res := (public.create_my_liquidity_intent('cash', 'upi', 400000, 'Koramangala, Bengaluru', 12.93, 77.62, 3000, v_deadline, 'Reserved intent')->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    v_u2 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('IdemOther', 'Bengaluru', 'en', NULL, true, true);
    v_i2_upi := (public.create_my_liquidity_intent('upi', 'cash', 300000, 'Koramangala, Bengaluru', 12.93, 77.62, 3000, v_deadline, 'Counter')->>'id')::uuid;
    v_mr := (public.create_match_request(v_i2_upi, v_i_res, 200000)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    PERFORM public.respond_to_match_request(v_mr, 'accept');

    PERFORM set_config('request.jwt.claim.sub', 'ffff3333-3333-4333-8333-333333333333', true);
    v_u_susp := (public.provision_user()->>'platform_user_id')::uuid;
    RESET ROLE;
    UPDATE public.platform_users SET account_status = 'suspended' WHERE id = v_u_susp;
    SET LOCAL ROLE authenticated;

    -- ========================================================================
    -- A. UPDATE IDEMPOTENCY (`update_my_liquidity_intent`)
    -- ========================================================================
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);

    -- A1. Failed update (< 10000 floor) does NOT store an idempotency record
    BEGIN
        PERFORM public.update_my_liquidity_intent(
            v_i1, 5000, NULL, NULL, NULL, NULL, NULL, NULL, false, false, v_k_upd_fail
        );
        RAISE EXCEPTION 'Expected invalid amount failure';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    RESET ROLE;
    SELECT count(*) INTO v_idem_cnt
    FROM public.idempotency_keys
    WHERE user_id = v_u1 AND operation_name = 'update_my_liquidity_intent' AND idempotency_key = v_k_upd_fail;
    IF v_idem_cnt <> 0 THEN
        RAISE EXCEPTION 'Failed update left idempotency row behind';
    END IF;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);

    -- Retrying with SAME key after fixing payload succeeds
    v_res1 := public.update_my_liquidity_intent(
        v_i1, 600000, 'Indiranagar 100ft, Bengaluru', 12.98, 77.64, 4000, v_deadline, 'Updated cleanly', false, false, v_k_upd
    );
    IF (v_res1->>'version')::int <> 2 OR (v_res1->>'requested_amount_paise')::bigint <> 600000 THEN
        RAISE EXCEPTION 'Unexpected initial update result: %', v_res1;
    END IF;

    RESET ROLE;
    SELECT count(*) INTO v_audit_cnt FROM public.audit_logs WHERE target_id = v_i1 AND action = 'intent.updated';
    SELECT count(*) INTO v_hist_cnt FROM public.intent_status_history WHERE intent_id = v_i1;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);

    -- A2. Replay with SAME key & SAME payload returns identical result without version bump or extra audit/history
    v_res2 := public.update_my_liquidity_intent(
        v_i1, 600000, '  Indiranagar   100ft, Bengaluru ', 12.98, 77.64, 4000, v_deadline, 'Updated cleanly', false, false, v_k_upd
    );
    IF v_res2 <> v_res1 THEN
        RAISE EXCEPTION 'Update replay altered returned payload: % vs %', v_res2, v_res1;
    END IF;
    RESET ROLE;
    SELECT * INTO v_row FROM public.liquidity_intents WHERE id = v_i1;
    IF v_row.version <> 2 OR v_row.reserved_amount_paise <> 0 OR v_row.completed_amount_paise <> 0 THEN
        RAISE EXCEPTION 'Update replay altered intent row: %', v_row;
    END IF;
    IF (SELECT count(*) FROM public.audit_logs WHERE target_id = v_i1 AND action = 'intent.updated') <> v_audit_cnt THEN
        RAISE EXCEPTION 'Update replay created duplicate audit log';
    END IF;
    IF (SELECT count(*) FROM public.intent_status_history WHERE intent_id = v_i1) <> v_hist_cnt THEN
        RAISE EXCEPTION 'Update replay created duplicate history row';
    END IF;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);

    -- A3. Same key with DIFFERENT payload raises IDEMPOTENCY_CONFLICT (23505)
    BEGIN
        PERFORM public.update_my_liquidity_intent(
            v_i1, 650000, 'Indiranagar 100ft, Bengaluru', 12.98, 77.64, 4000, v_deadline, 'Updated cleanly', false, false, v_k_upd
        );
        RAISE EXCEPTION 'Expected IDEMPOTENCY_CONFLICT on update key reuse';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    -- A4. Different caller cannot access/replay U1's intent or key
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    BEGIN
        PERFORM public.update_my_liquidity_intent(
            v_i1, 600000, 'Indiranagar 100ft, Bengaluru', 12.98, 77.64, 4000, v_deadline, 'Updated cleanly', false, false, v_k_upd
        );
        RAISE EXCEPTION 'Expected unauthorized non-owner update failure';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;

    -- Suspended user blocked
    PERFORM set_config('request.jwt.claim.sub', 'ffff3333-3333-4333-8333-333333333333', true);
    BEGIN
        PERFORM public.update_my_liquidity_intent(v_i1, 600000, NULL, NULL, NULL, NULL, NULL, NULL, false, false, gen_random_uuid());
        RAISE EXCEPTION 'Expected suspended user update rejection';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- ========================================================================
    -- B. PAUSE / RESUME IDEMPOTENCY (`pause_my_liquidity_intent`)
    -- ========================================================================
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);

    -- B1. Failed resume on active intent does NOT persist idempotency key
    BEGIN
        PERFORM public.pause_my_liquidity_intent(v_i1, false, v_k_pause_fail);
        RAISE EXCEPTION 'Expected invalid resume transition rejection';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    RESET ROLE;
    IF EXISTS (
        SELECT 1 FROM public.idempotency_keys
        WHERE user_id = v_u1 AND operation_name = 'pause_my_liquidity_intent' AND idempotency_key = v_k_pause_fail
    ) THEN
        RAISE EXCEPTION 'Failed pause/resume wrote idempotency record';
    END IF;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);

    -- B2. Pause with v_k_pause -> version 3
    v_res1 := public.pause_my_liquidity_intent(v_i1, true, v_k_pause);
    IF (v_res1->>'status') <> 'paused' OR (v_res1->>'version')::int <> 3 THEN
        RAISE EXCEPTION 'Unexpected pause response: %', v_res1;
    END IF;

    -- Replay SAME key -> returns original paused response without duplicate transition error or audit/history
    RESET ROLE;
    SELECT count(*) INTO v_audit_cnt FROM public.audit_logs WHERE target_id = v_i1 AND action = 'intent.paused';
    SELECT count(*) INTO v_hist_cnt FROM public.intent_status_history WHERE intent_id = v_i1;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_res2 := public.pause_my_liquidity_intent(v_i1, true, v_k_pause);
    IF v_res2 <> v_res1 THEN
        RAISE EXCEPTION 'Pause replay altered payload: % vs %', v_res2, v_res1;
    END IF;
    RESET ROLE;
    IF (SELECT version FROM public.liquidity_intents WHERE id = v_i1) <> 3 THEN
        RAISE EXCEPTION 'Pause replay bumped version';
    END IF;
    IF (SELECT count(*) FROM public.audit_logs WHERE target_id = v_i1 AND action = 'intent.paused') <> v_audit_cnt
       OR (SELECT count(*) FROM public.intent_status_history WHERE intent_id = v_i1) <> v_hist_cnt THEN
        RAISE EXCEPTION 'Pause replay duplicated audit or history';
    END IF;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);

    -- Different key while already paused triggers normal transition error
    BEGIN
        PERFORM public.pause_my_liquidity_intent(v_i1, true, gen_random_uuid());
        RAISE EXCEPTION 'Expected INVALID_STATUS_TRANSITION for duplicate pause with new key';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- Same pause key reused with p_pause = false triggers IDEMPOTENCY_CONFLICT
    BEGIN
        PERFORM public.pause_my_liquidity_intent(v_i1, false, v_k_pause);
        RAISE EXCEPTION 'Expected IDEMPOTENCY_CONFLICT for pause->resume same key';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    -- Resume with new key -> returns active, then replay AFTER another change still returns original resume snapshot!
    v_res1 := public.pause_my_liquidity_intent(v_i1, false, v_k_resume);
    IF (v_res1->>'status') <> 'active' OR (v_res1->>'version')::int <> 4 THEN
        RAISE EXCEPTION 'Unexpected resume response: %', v_res1;
    END IF;
    v_res2 := public.pause_my_liquidity_intent(v_i1, false, v_k_resume);
    IF v_res2 <> v_res1 THEN
        RAISE EXCEPTION 'Resume replay mismatch';
    END IF;

    -- Reserved partially_allocated intent: pause & replay preserves reserved_amount_paise = 200000
    v_res1 := public.pause_my_liquidity_intent(v_i_res, true, gen_random_uuid());
    IF (v_res1->>'reserved_amount_paise')::bigint <> 200000 THEN
        RAISE EXCEPTION 'Reserved amount mutated on pause';
    END IF;

    -- ========================================================================
    -- C. CANCEL IDEMPOTENCY (`cancel_my_liquidity_intent`)
    -- ========================================================================
    -- C1. Cancel fails while active reservations exist -> NO idempotency key stored
    BEGIN
        PERFORM public.cancel_my_liquidity_intent(v_i_res, 'Try cancel with hold', v_k_cancel_fail);
        RAISE EXCEPTION 'Expected active reservation cancel rejection';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;
    RESET ROLE;
    IF EXISTS (
        SELECT 1 FROM public.idempotency_keys
        WHERE user_id = v_u1 AND operation_name = 'cancel_my_liquidity_intent' AND idempotency_key = v_k_cancel_fail
    ) THEN
        RAISE EXCEPTION 'Failed cancel wrote idempotency row';
    END IF;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);

    -- C2. Cancel unreserved v_i1 with v_k_cancel -> version 5, cancelled
    v_res1 := public.cancel_my_liquidity_intent(v_i1, 'No longer needed', v_k_cancel);
    IF (v_res1->>'status') <> 'cancelled' OR (v_res1->>'version')::int <> 5 THEN
        RAISE EXCEPTION 'Unexpected cancel response: %', v_res1;
    END IF;
    RESET ROLE;
    SELECT count(*) INTO v_audit_cnt FROM public.audit_logs WHERE target_id = v_i1 AND action = 'intent.cancelled';
    SELECT count(*) INTO v_hist_cnt FROM public.intent_status_history WHERE intent_id = v_i1;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);

    -- Replay with SAME key & SAME reason -> succeeds idempotently (returns cancelled snapshot, NOT INVALID_STATUS_TRANSITION!)
    v_res2 := public.cancel_my_liquidity_intent(v_i1, '  No longer needed ', v_k_cancel);
    IF v_res2 <> v_res1 THEN
        RAISE EXCEPTION 'Cancel replay altered payload: % vs %', v_res2, v_res1;
    END IF;
    RESET ROLE;
    IF (SELECT version FROM public.liquidity_intents WHERE id = v_i1) <> 5 THEN
        RAISE EXCEPTION 'Cancel replay altered version';
    END IF;
    IF (SELECT count(*) FROM public.audit_logs WHERE target_id = v_i1 AND action = 'intent.cancelled') <> v_audit_cnt
       OR (SELECT count(*) FROM public.intent_status_history WHERE intent_id = v_i1) <> v_hist_cnt THEN
        RAISE EXCEPTION 'Cancel replay duplicated audit/history';
    END IF;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);

    -- Same key + different reason -> IDEMPOTENCY_CONFLICT
    BEGIN
        PERFORM public.cancel_my_liquidity_intent(v_i1, 'Changed reason text', v_k_cancel);
        RAISE EXCEPTION 'Expected IDEMPOTENCY_CONFLICT on cancel reason change';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    -- Different key on cancelled intent -> INVALID_STATUS_TRANSITION
    BEGIN
        PERFORM public.cancel_my_liquidity_intent(v_i1, 'No longer needed', gen_random_uuid());
        RAISE EXCEPTION 'Expected INVALID_STATUS_TRANSITION for new cancel key';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- Unauthenticated caller rejected even with known key
    PERFORM set_config('request.jwt.claim.sub', NULL, true);
    BEGIN
        PERFORM public.cancel_my_liquidity_intent(v_i1, 'No longer needed', v_k_cancel);
        RAISE EXCEPTION 'Expected unauthenticated cancel rejection';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Previous update replay still returns exact original update snapshot even now that intent is cancelled!
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_res2 := public.update_my_liquidity_intent(
        v_i1, 600000, 'Indiranagar 100ft, Bengaluru', 12.98, 77.64, 4000, v_deadline, 'Updated cleanly', false, false, v_k_upd
    );
    IF (v_res2->>'status') <> 'active' OR (v_res2->>'version')::int <> 2 THEN
        RAISE EXCEPTION 'Update replay did not return original v2 snapshot after cancel: %', v_res2;
    END IF;
END;
$$;

ROLLBACK;
