-- ============================================================================
-- Verification Test: Stage 4 Phase 4.2 DEF-03 & DEF-04 Remediation
-- Covers:
--   1. DEF-03 Worker lease table/RPC lockdown, overlap prevention, TTL expiry
--      takeover, wrong-run_id release protection, and list_pending_retention
--      service-role queue access.
--   2. DEF-03 Secret-free Vault/pg_net invocation helper fail-closed behavior
--      when pg_cron/pg_net/Vault secrets are not yet configured.
--   3. DEF-04 Canonical lock-order verification across all 5 deletion RPCs
--      ('account_deletion_user:' advisory lock -> platform_users FOR UPDATE ->
--       account_deletion_requests FOR UPDATE) + irreversible cancel boundary:
--      - Cancel AFTER process_pending_account_deletion() rejects cleanly
--        with DELETION_ALREADY_FINALIZED and preserves 'deleted' state.
--      - process_pending_account_deletion() AFTER cancel rejects cleanly
--        with INVALID_DELETION_STATE and never anonymizes cancelled user.
-- ============================================================================

BEGIN;

DO $$
DECLARE
    v_user_auth UUID := gen_random_uuid();
    v_user_id UUID := gen_random_uuid();
    v_user_b_auth UUID := gen_random_uuid();
    v_user_b_id UUID := gen_random_uuid();
    v_sess1 UUID := gen_random_uuid();
    v_sess2 UUID := gen_random_uuid();
    v_sess_b1 UUID := gen_random_uuid();
    v_sess_b2 UUID := gen_random_uuid();
    v_intent_a UUID := gen_random_uuid();
    v_intent_b UUID := gen_random_uuid();
    v_mr_id UUID := gen_random_uuid();
    v_alloc_id UUID := gen_random_uuid();
    v_dispute_id UUID := gen_random_uuid();
    v_run1 UUID := gen_random_uuid();
    v_run2 UUID := gen_random_uuid();
    v_req_id UUID;
    v_res JSONB;
    v_list JSONB;
    v_ts TIMESTAMPTZ;
    v_epoch BIGINT;
    v_proc_src TEXT;
    v_fn TEXT;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claim.role', '', true);
    PERFORM set_config('request.jwt.claims', '', true);

    -- 1. Privilege assertions on DEF-03 scheduler & lease objects
    IF pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_worker_leases', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_worker_leases', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_worker_leases', 'UPDATE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_worker_leases', 'DELETE') THEN
        RAISE EXCEPTION 'FAIL(DEF-03): authenticated must not access account_deletion_worker_leases';
    END IF;

    IF pg_catalog.has_function_privilege('authenticated', 'public.acquire_account_deletion_worker_lease(text,uuid,integer)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'public.release_account_deletion_worker_lease(text,uuid)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'public.list_pending_retention_account_deletions(integer)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'public.invoke_account_deletion_reconcile_edge_worker(text,text)', 'EXECUTE') THEN
        RAISE EXCEPTION 'FAIL(DEF-03): authenticated must not execute scheduler or lease RPCs';
    END IF;

    -- 2. Static catalog check for canonical lock order across all 5 deletion mutation RPCs
    FOREACH v_fn IN ARRAY ARRAY[
        'start_account_deletion_reauth',
        'request_account_deletion',
        'cancel_my_account_deletion_request',
        'process_pending_account_deletion',
        'complete_account_deletion_auth_cleanup'
    ]
    LOOP
        SELECT pg_catalog.pg_get_functiondef(p.oid)
        INTO v_proc_src
        FROM pg_catalog.pg_proc p
        JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = v_fn
        LIMIT 1;

        IF v_proc_src IS NULL
           OR pg_catalog.strpos(v_proc_src, 'account_deletion_user:') = 0 THEN
            RAISE EXCEPTION 'FAIL(DEF-04): % missing canonical account_deletion_user advisory lock', v_fn;
        END IF;

        IF v_fn IN ('request_account_deletion', 'cancel_my_account_deletion_request', 'process_pending_account_deletion', 'complete_account_deletion_auth_cleanup') THEN
            IF pg_catalog.strpos(v_proc_src, 'FROM public.platform_users') = 0
               OR pg_catalog.strpos(v_proc_src, 'FROM public.account_deletion_requests') = 0
               OR pg_catalog.strpos(pg_catalog.substring(v_proc_src, pg_catalog.strpos(v_proc_src, 'Row Lock #1')), 'FROM public.account_deletion_requests') <
                  pg_catalog.strpos(pg_catalog.substring(v_proc_src, pg_catalog.strpos(v_proc_src, 'Row Lock #1')), 'FROM public.platform_users') THEN
                RAISE EXCEPTION 'FAIL(DEF-04): % row lock acquisition order deviates from platform_users -> account_deletion_requests', v_fn;
            END IF;
        END IF;
    END LOOP;

    -- 3. Seed synthetic pending_retention scenario
    INSERT INTO auth.users (
        id, instance_id, aud, role, phone, phone_confirmed_at,
        last_sign_in_at, raw_app_meta_data, raw_user_meta_data,
        is_sso_user, is_anonymous, created_at, updated_at
    ) VALUES
    (v_user_auth, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
     '+919999997801', clock_timestamp(), clock_timestamp(), '{"provider":"phone"}'::jsonb, '{}'::jsonb, false, false, clock_timestamp(), clock_timestamp()),
    (v_user_b_auth, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
     '+919999997802', clock_timestamp(), clock_timestamp(), '{"provider":"phone"}'::jsonb, '{}'::jsonb, false, false, clock_timestamp(), clock_timestamp());

    INSERT INTO auth.sessions (id, user_id, created_at, updated_at, aal)
    VALUES (v_sess1, v_user_auth, clock_timestamp() - interval '3 seconds', clock_timestamp() - interval '3 seconds', 'aal1');
    INSERT INTO auth.mfa_amr_claims (id, session_id, created_at, updated_at, authentication_method)
    VALUES (gen_random_uuid(), v_sess1, clock_timestamp() - interval '3 seconds', clock_timestamp() - interval '3 seconds', 'otp');

    INSERT INTO public.platform_users (id, auth_user_id, public_id, role, account_status)
    VALUES
        (v_user_id, v_user_auth, 'LEX-D34AAA', 'user', 'active'),
        (v_user_b_id, v_user_b_auth, 'LEX-D34BBB', 'user', 'active');

    INSERT INTO public.user_profiles (user_id, display_name, preferred_city, profile_completed)
    VALUES
        (v_user_id, 'Scheduler User', 'Bengaluru', true),
        (v_user_b_id, 'Scheduler Peer', 'Bengaluru', true);

    INSERT INTO public.liquidity_intents (
        id, owner_user_id, have_type, need_type, requested_amount_paise, reserved_amount_paise,
        approx_location, approx_geohash, area_label, discovery_radius_meters, available_from, available_until, status
    ) VALUES
    (v_intent_a, v_user_id, 'cash', 'upi', 100000, 100000,
     extensions.ST_GeogFromText('SRID=4326;POINT(77.5946 12.9716)'), 'tdr1y0', 'HSR', 2000, now(), now() + interval '4 hours', 'fully_allocated'),
    (v_intent_b, v_user_b_id, 'upi', 'cash', 100000, 100000,
     extensions.ST_GeogFromText('SRID=4326;POINT(77.6000 12.9700)'), 'tdr1y0', 'HSR', 2000, now(), now() + interval '4 hours', 'fully_allocated');

    INSERT INTO public.match_requests (id, requester_user_id, requester_intent_id, target_user_id, target_intent_id, proposed_amount_paise, status, idempotency_key, expires_at)
    VALUES (v_mr_id, v_user_id, v_intent_a, v_user_b_id, v_intent_b, 100000, 'converted_to_allocation', gen_random_uuid(), now() + interval '2 hours');

    INSERT INTO public.match_allocations (id, match_request_id, cash_provider_intent_id, upi_provider_intent_id, cash_provider_user_id, upi_provider_user_id, allocated_amount_paise, status, reservation_expires_at, idempotency_key)
    VALUES (v_alloc_id, v_mr_id, v_intent_a, v_intent_b, v_user_id, v_user_b_id, 100000, 'disputed', now() + interval '2 hours', gen_random_uuid());

    INSERT INTO public.disputes (id, allocation_id, opened_by_user_id, reason_code, description, status)
    VALUES (v_dispute_id, v_alloc_id, v_user_b_id, 'amount_mismatch', 'Open dispute blocking immediate deletion', 'open');

    -- Start challenge + mint S2 and request deletion -> enters pending_retention
    v_epoch := pg_catalog.floor(pg_catalog.date_part('epoch', clock_timestamp()))::bigint;
    PERFORM set_config('request.jwt.claim.sub', v_user_auth::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_auth, 'role', 'authenticated', 'session_id', v_sess1,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch))
    )::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.start_account_deletion_reauth();
    RESET ROLE;

    PERFORM pg_sleep(0.05);
    v_ts := clock_timestamp();
    v_epoch := pg_catalog.floor(pg_catalog.date_part('epoch', v_ts))::bigint;
    INSERT INTO auth.sessions (id, user_id, created_at, updated_at, aal)
    VALUES (v_sess2, v_user_auth, v_ts, v_ts, 'aal1');
    INSERT INTO auth.mfa_amr_claims (id, session_id, created_at, updated_at, authentication_method)
    VALUES (gen_random_uuid(), v_sess2, v_ts, v_ts, 'otp');
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_auth, 'role', 'authenticated', 'session_id', v_sess2,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch))
    )::text, true);

    EXECUTE 'SET LOCAL ROLE authenticated';
    v_res := public.request_account_deletion('DELETE', 'DEF-03/04 lifecycle test', NULL);
    RESET ROLE;
    v_req_id := (v_res ->> 'request_id')::uuid;

    -- 4. DEF-03 Worker lease overlap, wrong-holder release guard, and expiry takeover
    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claim.role', 'service_role', true);
    PERFORM set_config('request.jwt.claims', '{"role":"service_role"}'::text, true);
    EXECUTE 'SET LOCAL ROLE service_role';

    v_res := public.acquire_account_deletion_worker_lease('reconcile_account_deletions', v_run1, 120);
    IF COALESCE((v_res ->> 'acquired')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL(DEF-03): run1 must acquire lease: %', v_res;
    END IF;

    v_res := public.acquire_account_deletion_worker_lease('reconcile_account_deletions', v_run2, 120);
    IF COALESCE((v_res ->> 'acquired')::boolean, true) IS NOT FALSE THEN
        RAISE EXCEPTION 'FAIL(DEF-03): overlapping run2 must NOT acquire active lease: %', v_res;
    END IF;

    v_res := public.release_account_deletion_worker_lease('reconcile_account_deletions', v_run2);
    IF COALESCE((v_res ->> 'released')::boolean, true) IS NOT FALSE THEN
        RAISE EXCEPTION 'FAIL(DEF-03): wrong holder run2 must not release run1 lease: %', v_res;
    END IF;

    v_res := public.release_account_deletion_worker_lease('reconcile_account_deletions', v_run1);
    IF COALESCE((v_res ->> 'released')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL(DEF-03): holder run1 must release lease: %', v_res;
    END IF;

    v_res := public.acquire_account_deletion_worker_lease('reconcile_account_deletions', v_run2, 120);
    IF COALESCE((v_res ->> 'acquired')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL(DEF-03): run2 should acquire released lease: %', v_res;
    END IF;

    -- Simulate expired lease TTL takeover (e.g. crashed worker left stale lease row)
    RESET ROLE;
    UPDATE public.account_deletion_worker_leases
    SET expires_at = clock_timestamp() - interval '1 second'
    WHERE job_name = 'reconcile_account_deletions';
    EXECUTE 'SET LOCAL ROLE service_role';

    v_res := public.acquire_account_deletion_worker_lease('reconcile_account_deletions', v_run1, 120);
    IF COALESCE((v_res ->> 'acquired')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL(DEF-03): run1 must take over expired lease after TTL expiry: %', v_res;
    END IF;
    PERFORM public.release_account_deletion_worker_lease('reconcile_account_deletions', v_run1);

    -- Verify invoke helper returns clean non-dispatched reason when Vault/pg_net absent or unconfigured (never errors/exposes secrets)
    v_res := public.invoke_account_deletion_reconcile_edge_worker();
    IF (v_res ->> 'dispatched')::boolean IS TRUE THEN
        RAISE EXCEPTION 'FAIL(DEF-03): test harness without Vault/pg_net secrets should not dispatch HTTP: %', v_res;
    END IF;

    -- 5. Resolve blocker -> list_pending_retention_account_deletions + process_pending_account_deletion anonymizes ->
    --    subsequent cancel_my_account_deletion_request MUST fail with DELETION_ALREADY_FINALIZED!
    v_list := public.list_pending_retention_account_deletions(50);
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(v_list) e WHERE (e ->> 'request_id')::uuid = v_req_id) THEN
        RAISE EXCEPTION 'FAIL(DEF-03): pending_retention list missing %: %', v_req_id, v_list;
    END IF;
    RESET ROLE;

    UPDATE public.disputes SET status = 'resolved_completed', resolved_at = clock_timestamp() WHERE id = v_dispute_id;
    UPDATE public.match_allocations SET status = 'resolved_completed', completed_at = clock_timestamp() WHERE id = v_alloc_id;

    EXECUTE 'SET LOCAL ROLE service_role';
    v_res := public.process_pending_account_deletion(v_req_id);
    RESET ROLE;
    IF (v_res ->> 'status') <> 'anonymized_pending_auth'
       OR COALESCE((v_res ->> 'ready_for_auth_deletion')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL(DEF-03): process_pending_account_deletion should transition to anonymized_pending_auth: %', v_res;
    END IF;

    -- Attempt late cancellation AFTER anonymization started -> MUST fail with DELETION_ALREADY_FINALIZED
    PERFORM set_config('request.jwt.claim.sub', v_user_auth::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_auth, 'role', 'authenticated', 'session_id', v_sess2,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch))
    )::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    BEGIN
        PERFORM public.cancel_my_account_deletion_request();
        RAISE EXCEPTION 'FAIL(DEF-04): cancellation after anonymization MUST be rejected';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%DELETION_ALREADY_FINALIZED%' THEN RAISE; END IF;
    END;
    RESET ROLE;

    -- Confirm account remained 'deleted' with 'Deleted User' profile
    IF (SELECT account_status FROM public.platform_users WHERE id = v_user_id) <> 'deleted'
       OR (SELECT display_name FROM public.user_profiles WHERE user_id = v_user_id) <> 'Deleted User' THEN
        RAISE EXCEPTION 'FAIL(DEF-04): rejected late cancel must preserve deleted/anonymized state';
    END IF;

    -- 6. Reverse race outcome (cancel wins before worker processes retention):
    --    User B enters pending_retention while dispute was open -> User B cancels ->
    --    process_pending_account_deletion() & complete_account_deletion_auth_cleanup()
    --    MUST reject cleanly with INVALID_DELETION_STATE and preserve User B as active
    --    with intact profile.
    v_ts := clock_timestamp();
    v_epoch := pg_catalog.floor(pg_catalog.date_part('epoch', v_ts))::bigint;
    INSERT INTO auth.sessions (id, user_id, created_at, updated_at, aal)
    VALUES (v_sess_b1, v_user_b_auth, v_ts - interval '5 seconds', v_ts - interval '5 seconds', 'aal1');
    INSERT INTO auth.mfa_amr_claims (id, session_id, created_at, updated_at, authentication_method)
    VALUES (gen_random_uuid(), v_sess_b1, v_ts - interval '5 seconds', v_ts - interval '5 seconds', 'otp');

    PERFORM set_config('request.jwt.claim.sub', v_user_b_auth::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_b_auth, 'role', 'authenticated', 'session_id', v_sess_b1,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch - 5))
    )::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.start_account_deletion_reauth();
    RESET ROLE;

    -- Re-open dispute briefly so User B enters pending_retention
    UPDATE public.disputes SET status = 'open', resolved_at = NULL WHERE id = v_dispute_id;
    UPDATE public.match_allocations SET status = 'disputed', completed_at = NULL WHERE id = v_alloc_id;

    PERFORM pg_sleep(0.05);
    v_ts := clock_timestamp();
    v_epoch := pg_catalog.floor(pg_catalog.date_part('epoch', v_ts))::bigint;
    INSERT INTO auth.sessions (id, user_id, created_at, updated_at, aal)
    VALUES (v_sess_b2, v_user_b_auth, v_ts, v_ts, 'aal1');
    INSERT INTO auth.mfa_amr_claims (id, session_id, created_at, updated_at, authentication_method)
    VALUES (gen_random_uuid(), v_sess_b2, v_ts, v_ts, 'otp');
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_b_auth, 'role', 'authenticated', 'session_id', v_sess_b2,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch))
    )::text, true);

    EXECUTE 'SET LOCAL ROLE authenticated';
    v_res := public.request_account_deletion('DELETE', 'Cancel before worker race test', NULL);
    v_req_id := (v_res ->> 'request_id')::uuid;
    v_res := public.cancel_my_account_deletion_request();
    RESET ROLE;

    IF (v_res ->> 'status') <> 'cancelled'
       OR COALESCE((v_res ->> 'profile_preserved')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL(DEF-04): User B cancellation should succeed with intact profile: %', v_res;
    END IF;

    UPDATE public.disputes SET status = 'resolved_completed', resolved_at = clock_timestamp() WHERE id = v_dispute_id;
    UPDATE public.match_allocations SET status = 'resolved_completed', completed_at = clock_timestamp() WHERE id = v_alloc_id;

    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claim.role', 'service_role', true);
    PERFORM set_config('request.jwt.claims', '{"role":"service_role"}'::text, true);
    EXECUTE 'SET LOCAL ROLE service_role';
    BEGIN
        PERFORM public.process_pending_account_deletion(v_req_id);
        RAISE EXCEPTION 'FAIL(DEF-04): worker MUST reject cancelled request %', v_req_id;
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%INVALID_DELETION_STATE%' THEN RAISE; END IF;
    END;

    BEGIN
        PERFORM public.complete_account_deletion_auth_cleanup(v_req_id, true, NULL);
        RAISE EXCEPTION 'FAIL(DEF-04): auth cleanup MUST reject cancelled request %', v_req_id;
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%INVALID_DELETION_STATE%' THEN RAISE; END IF;
    END;
    RESET ROLE;

    IF (SELECT account_status FROM public.platform_users WHERE id = v_user_b_id) <> 'active'
       OR (SELECT display_name FROM public.user_profiles WHERE user_id = v_user_b_id) <> 'Scheduler Peer' THEN
        RAISE EXCEPTION 'FAIL(DEF-04): cancelled User B must remain active with intact profile';
    END IF;

    RAISE NOTICE 'PASS: Phase 4.2 DEF-03 & DEF-04 lease, canonical lock order, scheduler list/process, and irreversible cancel guard verified.';
END;
$$;

ROLLBACK;
