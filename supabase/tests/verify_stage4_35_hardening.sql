-- Stage 4.35B — Security & Lifecycle Expiry Hardening Regression Verification
-- Executes inside a rolled-back transaction against local Supabase Postgres.
-- Zero persistent state, zero real user accounts, zero real money.

BEGIN;

-- ============================================================================
-- 1. Static Privilege, Policy, Column-Grant & MAINTAIN Verification
-- ============================================================================
DO $$
DECLARE
    v_tbl TEXT;
    v_affected_tables CONSTANT TEXT[] := ARRAY[
        'audit_logs',
        'conversations',
        'exchange_sessions',
        'intent_status_history',
        'liquidity_intents',
        'match_allocations',
        'match_events',
        'match_requests',
        'notification_events',
        'platform_users',
        'reputation_events',
        'user_blocks',
        'user_profiles',
        'verification_records'
    ];
    v_policy_check TEXT;
    v_col RECORD;
    v_col_insert_cnt INT;
    v_bad_fn_cnt INT;
    v_anon_rpc_exec INT;
BEGIN
    -- MAINTAIN checks across all 14 affected tables (PG 17+ has MAINTAIN; all versions checked for SELECT + service_role + relacl `m`)
    FOREACH v_tbl IN ARRAY v_affected_tables LOOP
        IF pg_catalog.current_setting('server_version_num')::int >= 170000 THEN
            IF pg_catalog.has_table_privilege('authenticated', 'public.' || v_tbl, 'MAINTAIN') THEN
                RAISE EXCEPTION 'authenticated still holds MAINTAIN on public.%', v_tbl;
            END IF;
            IF pg_catalog.has_table_privilege('anon', 'public.' || v_tbl, 'MAINTAIN') THEN
                RAISE EXCEPTION 'anon holds MAINTAIN on public.%', v_tbl;
            END IF;
            IF pg_catalog.has_table_privilege('public', 'public.' || v_tbl, 'MAINTAIN') THEN
                RAISE EXCEPTION 'PUBLIC holds MAINTAIN on public.%', v_tbl;
            END IF;
            IF NOT pg_catalog.has_table_privilege('service_role', 'public.' || v_tbl, 'MAINTAIN') THEN
                RAISE EXCEPTION 'service_role lost MAINTAIN on public.%', v_tbl;
            END IF;
        END IF;
        IF EXISTS (
            SELECT 1
            FROM pg_catalog.pg_class c
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            CROSS JOIN LATERAL pg_catalog.unnest(c.relacl) AS acl_entry
            WHERE n.nspname = 'public'
              AND c.relname = v_tbl
              AND acl_entry::text ~ '^(authenticated|anon|)=[^/]*m'
        ) THEN
            RAISE EXCEPTION 'Found unexpected MAINTAIN (m) ACL flag on public.%', v_tbl;
        END IF;
        IF v_tbl <> 'user_blocks'
           AND NOT pg_catalog.has_table_privilege('authenticated', 'public.' || v_tbl, 'SELECT') THEN
            RAISE EXCEPTION 'authenticated lost SELECT on public.%', v_tbl;
        END IF;
        IF NOT pg_catalog.has_table_privilege('service_role', 'public.' || v_tbl, 'SELECT, INSERT, UPDATE, DELETE') THEN
            RAISE EXCEPTION 'service_role lost DML privileges on public.%', v_tbl;
        END IF;
    END LOOP;

    -- Confirm user_blocks has ZERO client privileges for PUBLIC/anon/authenticated (SEC-DB-01) while service_role retains DML
    IF pg_catalog.has_table_privilege('public', 'public.user_blocks', 'SELECT')
       OR pg_catalog.has_table_privilege('anon', 'public.user_blocks', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'UPDATE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'DELETE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'TRUNCATE') THEN
        RAISE EXCEPTION 'Direct client privileges unexpectedly remain on public.user_blocks';
    END IF;
    IF NOT pg_catalog.has_table_privilege('service_role', 'public.user_blocks', 'SELECT, INSERT, UPDATE, DELETE') THEN
        RAISE EXCEPTION 'service_role lost expected privileges on public.user_blocks';
    END IF;

    -- Confirm notification_events.read_at retains column-level UPDATE while other columns do not
    IF NOT pg_catalog.has_column_privilege('authenticated', 'public.notification_events', 'read_at', 'UPDATE') THEN
        RAISE EXCEPTION 'authenticated lost UPDATE(read_at) on public.notification_events';
    END IF;
    FOR v_col IN
        SELECT attname
        FROM pg_catalog.pg_attribute a
        JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'notification_events'
          AND a.attnum > 0
          AND NOT a.attisdropped
          AND a.attname <> 'read_at'
    LOOP
        IF pg_catalog.has_column_privilege('authenticated', 'public.notification_events', v_col.attname, 'UPDATE') THEN
            RAISE EXCEPTION 'authenticated unexpectedly holds UPDATE(%) on public.notification_events', v_col.attname;
        END IF;
    END LOOP;

    -- Confirm user_reports has zero table-level or column-level INSERT for authenticated/anon/PUBLIC
    IF pg_catalog.has_table_privilege('authenticated', 'public.user_reports', 'INSERT')
       OR pg_catalog.has_table_privilege('anon', 'public.user_reports', 'INSERT')
       OR pg_catalog.has_table_privilege('public', 'public.user_reports', 'INSERT') THEN
        RAISE EXCEPTION 'Direct table INSERT privilege still exists on public.user_reports';
    END IF;

    SELECT count(*) INTO v_col_insert_cnt
    FROM pg_catalog.pg_attribute a
    JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'user_reports'
      AND a.attnum > 0
      AND NOT a.attisdropped
      AND (
          pg_catalog.has_column_privilege('authenticated', 'public.user_reports', a.attname, 'INSERT')
          OR pg_catalog.has_column_privilege('anon', 'public.user_reports', a.attname, 'INSERT')
          OR pg_catalog.has_column_privilege('public', 'public.user_reports', a.attname, 'INSERT')
      );
    IF v_col_insert_cnt <> 0 THEN
        RAISE EXCEPTION 'Found % column-level INSERT bypass grants on public.user_reports', v_col_insert_cnt;
    END IF;

    -- Confirm hardened user_reports_insert_reporter RLS WITH CHECK expression
    SELECT with_check INTO v_policy_check
    FROM pg_catalog.pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'user_reports'
      AND policyname = 'user_reports_insert_reporter';

    IF v_policy_check IS NULL
       OR v_policy_check NOT LIKE '%submitted%'
       OR v_policy_check NOT LIKE '%reviewed_by_admin_id IS NULL%'
       OR v_policy_check NOT LIKE '%resolution_notes IS NULL%' THEN
        RAISE EXCEPTION 'user_reports_insert_reporter policy missing expected hardening checks: %', v_policy_check;
    END IF;

    -- Confirm submit_user_report & _run_lifecycle_expiry SECURITY DEFINER / search_path / grants
    SELECT count(*) INTO v_bad_fn_cnt
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN ('submit_user_report', '_run_lifecycle_expiry')
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );
    IF v_bad_fn_cnt <> 0 THEN
        RAISE EXCEPTION 'Hardened SECURITY DEFINER functions missing safe search_path';
    END IF;

    SELECT count(*) INTO v_anon_rpc_exec
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name IN ('submit_user_report', '_run_lifecycle_expiry')
      AND grantee IN ('PUBLIC', 'anon');
    IF v_anon_rpc_exec <> 0 THEN
        RAISE EXCEPTION 'Unexpected anon/PUBLIC execute privilege on Stage 4.35 functions';
    END IF;

    IF pg_catalog.has_function_privilege('authenticated', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE') THEN
        RAISE EXCEPTION 'authenticated unexpectedly retains direct EXECUTE on legacy submit_user_report';
    END IF;
    IF NOT pg_catalog.has_function_privilege('service_role', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE') THEN
        RAISE EXCEPTION 'service_role lost EXECUTE on submit_user_report';
    END IF;
END;
$$;

-- ============================================================================
-- 2. Seed Three Deterministic Synthetic Users
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
('aaaa1111-1111-4111-8111-111111111111','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919350000001',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('aaaa2222-2222-4222-8222-222222222222','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919350000002',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('aaaa3333-3333-4333-8333-333333333333','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919350000003',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
ON CONFLICT (id) DO NOTHING;

-- ============================================================================
-- 3. Run Reports, MAINTAIN, Notification, Blocks & Partial Expiry Tests
-- ============================================================================
DO $$
DECLARE
    v_u1 UUID;
    v_u2 UUID;
    v_u3 UUID;
    v_pub_u1 TEXT;
    v_pub_u2 TEXT;
    v_pub_u3 TEXT;
    v_prov JSONB;
    v_i1_partial_overdue UUID;
    v_i2_upi_5k UUID;
    v_i1_paused_future UUID;
    v_i1_cancelled UUID;
    v_i1_active_future UUID;
    v_i1_partial_with_hold UUID;
    v_i2_upi_hold UUID;
    v_i1_exp_hold UUID;
    v_i2_exp_hold UUID;
    v_mr_completed UUID;
    v_mr_hold UUID;
    v_mr_exp_hold UUID;
    v_alloc_completed UUID;
    v_alloc_hold UUID;
    v_alloc_exp_hold UUID;
    v_conv_1 UUID;
    v_conv_2 UUID;
    v_conv_exp UUID;
    v_notif_id UUID;
    v_report_res JSONB;
    v_report_id UUID;
    v_report_row public.user_reports%ROWTYPE;
    v_audit_cnt INT;
    v_other_cnt INT;
    v_sweep1 JSONB;
    v_sweep2 JSONB;
    v_intent_row public.liquidity_intents%ROWTYPE;
    v_alloc_row public.match_allocations%ROWTYPE;
    v_hist_cnt INT;
    v_exp_audit_cnt INT;
BEGIN
    -- Provision & complete profiles for U1, U2, U3
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    PERFORM set_config('request.jwt.claim.sub', 'aaaa1111-1111-4111-8111-111111111111', true);
    v_prov := public.provision_user();
    v_u1 := (v_prov->>'platform_user_id')::uuid;
    v_pub_u1 := v_prov->>'public_id';
    PERFORM public.update_my_profile('TestReporter', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'aaaa2222-2222-4222-8222-222222222222', true);
    v_prov := public.provision_user();
    v_u2 := (v_prov->>'platform_user_id')::uuid;
    v_pub_u2 := v_prov->>'public_id';
    PERFORM public.update_my_profile('TestPeerTwo', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'aaaa3333-3333-4333-8333-333333333333', true);
    v_prov := public.provision_user();
    v_u3 := (v_prov->>'platform_user_id')::uuid;
    v_pub_u3 := v_prov->>'public_id';
    PERFORM public.update_my_profile('TestPeerThree', 'Bengaluru', 'en', NULL, true, true);

    -- Create intents for U1 & U2 to back allocations + conversations
    PERFORM set_config('request.jwt.claim.sub', 'aaaa1111-1111-4111-8111-111111111111', true);
    v_i1_partial_overdue := (public.create_my_liquidity_intent('cash', 'upi', 500000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_i1_paused_future := (public.create_my_liquidity_intent('cash', 'upi', 200000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_i1_cancelled := (public.create_my_liquidity_intent('cash', 'upi', 200000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_i1_active_future := (public.create_my_liquidity_intent('cash', 'upi', 200000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_i1_partial_with_hold := (public.create_my_liquidity_intent('cash', 'upi', 400000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_i1_exp_hold := (public.create_my_liquidity_intent('cash', 'upi', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM public.pause_my_liquidity_intent(v_i1_paused_future, true);
    PERFORM public.cancel_my_liquidity_intent(v_i1_cancelled, 'Synthetic cancelled fixture');

    PERFORM set_config('request.jwt.claim.sub', 'aaaa2222-2222-4222-8222-222222222222', true);
    v_i2_upi_5k := (public.create_my_liquidity_intent('upi', 'cash', 500000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_i2_upi_hold := (public.create_my_liquidity_intent('upi', 'cash', 400000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;
    v_i2_exp_hold := (public.create_my_liquidity_intent('upi', 'cash', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    -- ------------------------------------------------------------------------
    -- Build completed allocation on v_i1_partial_overdue (300k of 500k -> partially_allocated)
    -- ------------------------------------------------------------------------
    v_mr_completed := (public.create_match_request(v_i2_upi_5k, v_i1_partial_overdue, 300000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'aaaa1111-1111-4111-8111-111111111111', true);
    v_alloc_completed := ((public.respond_to_match_request(v_mr_completed, 'accept')->'allocation')->>'id')::uuid;
    PERFORM public.propose_meeting_point(
        v_alloc_completed,
        'Indiranagar Metro Gate',
        'CMH Road, Indiranagar, Bengaluru',
        NULL, 12.9784, 77.6387,
        now() + interval '1 hour',
        true
    );
    PERFORM set_config('request.jwt.claim.sub', 'aaaa2222-2222-4222-8222-222222222222', true);
    PERFORM public.respond_to_meeting_proposal(
        (((public.get_my_match_requests(NULL)->0->'allocation'->'location_proposals'->0)->>'id'))::uuid,
        'approve'
    );
    PERFORM public.confirm_exchange_completion(v_alloc_completed);
    PERFORM set_config('request.jwt.claim.sub', 'aaaa1111-1111-4111-8111-111111111111', true);
    PERFORM public.confirm_exchange_completion(v_alloc_completed);

    -- Second allocation (active hold on v_i1_partial_with_hold)
    PERFORM set_config('request.jwt.claim.sub', 'aaaa2222-2222-4222-8222-222222222222', true);
    v_mr_hold := (public.create_match_request(v_i2_upi_hold, v_i1_partial_with_hold, 100000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'aaaa1111-1111-4111-8111-111111111111', true);
    v_alloc_hold := ((public.respond_to_match_request(v_mr_hold, 'accept')->'allocation')->>'id')::uuid;

    -- Third allocation (scheduled to expire its reservation hold via Section B)
    PERFORM set_config('request.jwt.claim.sub', 'aaaa2222-2222-4222-8222-222222222222', true);
    v_mr_exp_hold := (public.create_match_request(v_i2_exp_hold, v_i1_exp_hold, 150000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'aaaa1111-1111-4111-8111-111111111111', true);
    v_alloc_exp_hold := ((public.respond_to_match_request(v_mr_exp_hold, 'accept')->'allocation')->>'id')::uuid;

    -- Seed two conversations + participants as service/postgres for report reference tests
    RESET ROLE;
    INSERT INTO public.conversations (allocation_id, status)
    VALUES (v_alloc_completed, 'read_only')
    ON CONFLICT (allocation_id) DO UPDATE SET status = 'read_only'
    RETURNING id INTO v_conv_1;

    INSERT INTO public.conversations (allocation_id, status)
    VALUES (v_alloc_hold, 'active')
    ON CONFLICT (allocation_id) DO UPDATE SET status = 'active'
    RETURNING id INTO v_conv_2;

    INSERT INTO public.conversations (allocation_id, status)
    VALUES (v_alloc_exp_hold, 'active')
    ON CONFLICT (allocation_id) DO UPDATE SET status = 'active'
    RETURNING id INTO v_conv_exp;

    INSERT INTO public.conversation_participants (conversation_id, user_id) VALUES
    (v_conv_1, v_u1), (v_conv_1, v_u2),
    (v_conv_2, v_u1), (v_conv_2, v_u2),
    (v_conv_exp, v_u1), (v_conv_exp, v_u2)
    ON CONFLICT DO NOTHING;

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb
    ) VALUES (
        v_u1, 'system_notice', 'Hardening Test Notification', 'Check column update permissions', '{}'::jsonb
    ) RETURNING id INTO v_notif_id;

    -- ------------------------------------------------------------------------
    -- A. Report Submission & Authorization Tests
    -- ------------------------------------------------------------------------
    -- A1. Anonymous and authenticated direct execution of legacy submit_user_report must fail (SEC-DB-01)
    SET LOCAL ROLE anon;
    BEGIN
        PERFORM public.submit_user_report(v_u2, 'no_show', 'Counterparty did not arrive at metro gate.');
        RAISE EXCEPTION 'anon must not execute submit_user_report';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- A2. Authenticated direct legacy submit_user_report denied; submit_counterparty_report succeeds with forced status & NULL admin fields
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'aaaa1111-1111-4111-8111-111111111111', true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    BEGIN
        PERFORM public.submit_user_report(
            v_u2,
            'no_show',
            'Legacy direct submit_user_report call must be denied.',
            v_alloc_completed,
            v_conv_1,
            '{}'::jsonb
        );
        RAISE EXCEPTION 'authenticated must not directly execute legacy submit_user_report';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    v_report_res := public.submit_counterparty_report(
        v_pub_u2,
        'no_show',
        'Counterparty did not show up at agreed public venue.',
        v_alloc_completed,
        v_conv_1,
        '{"note":"synthetic"}'::jsonb
    );
    v_report_id := (v_report_res->>'id')::uuid;
    IF v_report_res->>'status' <> 'submitted' THEN
        RAISE EXCEPTION 'Expected submitted status, got %', v_report_res;
    END IF;

    RESET ROLE;
    SELECT * INTO v_report_row FROM public.user_reports WHERE id = v_report_id;
    IF v_report_row.status <> 'submitted'
       OR v_report_row.reviewed_by_admin_id IS NOT NULL
       OR v_report_row.resolution_notes IS NOT NULL
       OR v_report_row.reporter_user_id <> v_u1 THEN
        RAISE EXCEPTION 'Report row fields tampered or mismatched: %', v_report_row;
    END IF;

    SELECT count(*) INTO v_audit_cnt
    FROM public.audit_logs
    WHERE action = 'user_report.submitted'
      AND target_table = 'user_reports'
      AND target_id = v_report_id
      AND actor_user_id = v_u1;
    IF v_audit_cnt <> 1 THEN
        RAISE EXCEPTION 'Expected 1 user_report.submitted audit event, got %', v_audit_cnt;
    END IF;

    -- A3. Direct table INSERT fails for authenticated (cannot forge status/admin/notes)
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'aaaa1111-1111-4111-8111-111111111111', true);
    BEGIN
        INSERT INTO public.user_reports (
            reporter_user_id, reported_user_id, category, description, status, reviewed_by_admin_id, resolution_notes
        ) VALUES (
            v_u1, v_u2, 'no_show', 'Forged moderation insert attempt.', 'resolved_action_taken', v_u3, 'Forged resolution'
        );
        RAISE EXCEPTION 'Direct INSERT into user_reports must fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- A4. Self-reporting fails
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_u1, 'other', 'Self report validation test.', v_alloc_completed, NULL);
        RAISE EXCEPTION 'Self-report must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- A5. Unknown or non-participant reported user fails with identical insufficient_privilege (SEC-DB-02c)
    BEGIN
        PERFORM public.submit_counterparty_report('LEX-ZZZZZZ', 'other', 'Unknown reported user validation test.', v_alloc_completed, NULL);
        RAISE EXCEPTION 'Unknown reported user must fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_u3, 'other', 'Non-participant reported user validation test.', v_alloc_completed, NULL);
        RAISE EXCEPTION 'Non-participant reported user must fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- A6. Invalid category fails
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_u2, 'invalid_cat', 'Invalid category test payload.', v_alloc_completed, NULL);
        RAISE EXCEPTION 'Invalid category must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- A7. Invalid description length fails (<10 and >2000)
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_u2, 'other', 'Too short', v_alloc_completed, NULL);
        RAISE EXCEPTION 'Short description must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_u2, 'other', repeat('x', 2001), v_alloc_completed, NULL);
        RAISE EXCEPTION 'Oversized description must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- A8. Invalid evidence payload fails (array / null / scalar)
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_u2, 'other', 'Array evidence test description.', v_alloc_completed, NULL, '[]'::jsonb);
        RAISE EXCEPTION 'Array evidence payload must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_u2, 'other', 'Scalar evidence test description.', v_alloc_completed, NULL, '123'::jsonb);
        RAISE EXCEPTION 'Scalar evidence payload must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- A9. Forged allocation reference fails (U3 is not participant in v_alloc_completed)
    PERFORM set_config('request.jwt.claim.sub', 'aaaa3333-3333-4333-8333-333333333333', true);
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_u2, 'other', 'Unauthorized allocation reference test.', v_alloc_completed, NULL);
        RAISE EXCEPTION 'Forged allocation ref must fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- A10. Forged conversation reference fails (U3 is not participant in v_conv_1)
    BEGIN
        PERFORM public.submit_counterparty_report(v_pub_u2, 'other', 'Unauthorized conversation reference test.', NULL, v_conv_1);
        RAISE EXCEPTION 'Forged conversation ref must fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- A11. Mismatched allocation + conversation pair fails (both belong to U1/U2, different allocations)
    PERFORM set_config('request.jwt.claim.sub', 'aaaa1111-1111-4111-8111-111111111111', true);
    BEGIN
        PERFORM public.submit_counterparty_report(
            v_pub_u2,
            'other',
            'Mismatched allocation and conversation reference test.',
            v_alloc_completed,
            v_conv_2
        );
        RAISE EXCEPTION 'Mismatched allocation/conversation pair must fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- A12. Other users cannot view or modify reporter's report
    PERFORM set_config('request.jwt.claim.sub', 'aaaa2222-2222-4222-8222-222222222222', true);
    SELECT count(*) INTO v_other_cnt FROM public.user_reports WHERE id = v_report_id;
    IF v_other_cnt <> 0 THEN
        RAISE EXCEPTION 'Reported user must not be able to SELECT report';
    END IF;
    BEGIN
        UPDATE public.user_reports SET status = 'resolved_dismissed' WHERE id = v_report_id;
        RAISE EXCEPTION 'Other user must not UPDATE user_reports';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        DELETE FROM public.user_reports WHERE id = v_report_id;
        RAISE EXCEPTION 'Other user must not DELETE user_reports';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- ------------------------------------------------------------------------
    -- B. Notification & user_blocks Runtime Checks
    -- ------------------------------------------------------------------------
    PERFORM set_config('request.jwt.claim.sub', 'aaaa1111-1111-4111-8111-111111111111', true);
    UPDATE public.notification_events SET read_at = now() WHERE id = v_notif_id;
    BEGIN
        UPDATE public.notification_events SET title = 'Tampered' WHERE id = v_notif_id;
        RAISE EXCEPTION 'Updating notification_events.title must fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Direct user_blocks table DML & SELECT must fail; trust RPC block/unblock succeeds
    BEGIN
        INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id, reason)
        VALUES (v_u1, v_u3, 'Test direct insert denied');
        RAISE EXCEPTION 'Direct INSERT into user_blocks must fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM count(*) FROM public.user_blocks;
        RAISE EXCEPTION 'Direct SELECT from user_blocks must fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        DELETE FROM public.user_blocks WHERE blocker_user_id = v_u1;
        RAISE EXCEPTION 'Direct DELETE from user_blocks must fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM public.block_counterparty(v_pub_u3, 'Test block', gen_random_uuid());
    PERFORM public.unblock_counterparty(v_pub_u3);

    -- ------------------------------------------------------------------------
    -- C. Partially-Allocated Expiry Tests (and Preservation Checks)
    -- ------------------------------------------------------------------------
    RESET ROLE;
    -- Make v_i1_partial_overdue and v_i1_partial_with_hold overdue, and expire v_alloc_exp_hold
    UPDATE public.liquidity_intents
    SET available_from = now() - interval '2 days',
        available_until = now() - interval '10 minutes'
    WHERE id IN (v_i1_partial_overdue, v_i1_partial_with_hold);

    UPDATE public.match_allocations
    SET reservation_expires_at = now() - interval '5 minutes'
    WHERE id = v_alloc_exp_hold;

    v_sweep1 := public._run_lifecycle_expiry(NULL);

    -- C1. Overdue partially_allocated intent with 0 reserved becomes expired, preserving completed amount
    SELECT * INTO v_intent_row FROM public.liquidity_intents WHERE id = v_i1_partial_overdue;
    IF v_intent_row.status <> 'expired'
       OR v_intent_row.completed_amount_paise <> 300000
       OR v_intent_row.reserved_amount_paise <> 0 THEN
        RAISE EXCEPTION 'Overdue partially_allocated intent mismatch: %', v_intent_row;
    END IF;

    -- C2. Completed allocation remains completed
    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_completed;
    IF v_alloc_row.status <> 'completed' THEN
        RAISE EXCEPTION 'Completed allocation mutated on expiry: %', v_alloc_row;
    END IF;

    -- C3. History & Audit recorded once
    SELECT count(*) INTO v_hist_cnt
    FROM public.intent_status_history
    WHERE intent_id = v_i1_partial_overdue
      AND previous_status = 'partially_allocated'
      AND new_status = 'expired'
      AND snapshot_completed_paise = 300000;
    IF v_hist_cnt <> 1 THEN
        RAISE EXCEPTION 'Expected 1 partial expiry history row, got %', v_hist_cnt;
    END IF;

    SELECT count(*) INTO v_exp_audit_cnt
    FROM public.audit_logs
    WHERE action = 'intent.expired'
      AND target_table = 'liquidity_intents'
      AND target_id = v_i1_partial_overdue;
    IF v_exp_audit_cnt <> 1 THEN
        RAISE EXCEPTION 'Expected 1 intent.expired audit row for partial intent, got %', v_exp_audit_cnt;
    END IF;

    -- C4. Repeated execution is idempotent (no duplicate history or audit events)
    v_sweep2 := public._run_lifecycle_expiry(NULL);
    IF (v_sweep2->>'expired_intents')::int <> 0 THEN
        RAISE EXCEPTION 'Second expiry run should expire 0 intents, got %', v_sweep2;
    END IF;
    SELECT count(*) INTO v_hist_cnt
    FROM public.intent_status_history
    WHERE intent_id = v_i1_partial_overdue AND new_status = 'expired';
    IF v_hist_cnt <> 1 THEN
        RAISE EXCEPTION 'Duplicate history rows created on idempotent re-run: %', v_hist_cnt;
    END IF;

    -- C5. Paused (future), Cancelled, and Active (future) intents keep their statuses
    SELECT * INTO v_intent_row FROM public.liquidity_intents WHERE id = v_i1_paused_future;
    IF v_intent_row.status <> 'paused' THEN
        RAISE EXCEPTION 'Future paused intent changed status to %', v_intent_row.status;
    END IF;
    SELECT * INTO v_intent_row FROM public.liquidity_intents WHERE id = v_i1_cancelled;
    IF v_intent_row.status <> 'cancelled' THEN
        RAISE EXCEPTION 'Cancelled intent changed status to %', v_intent_row.status;
    END IF;
    SELECT * INTO v_intent_row FROM public.liquidity_intents WHERE id = v_i1_active_future;
    IF v_intent_row.status <> 'active' THEN
        RAISE EXCEPTION 'Future active intent changed status to %', v_intent_row.status;
    END IF;

    -- C6. Partially allocated intent with an open reservation hold is NOT released or expired
    SELECT * INTO v_intent_row FROM public.liquidity_intents WHERE id = v_i1_partial_with_hold;
    IF v_intent_row.status <> 'partially_allocated' OR v_intent_row.reserved_amount_paise <> 100000 THEN
        RAISE EXCEPTION 'Intent with active hold was prematurely altered: %', v_intent_row;
    END IF;
    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_hold;
    IF v_alloc_row.status <> 'reserved' THEN
        RAISE EXCEPTION 'Unexpired allocation hold was released: %', v_alloc_row;
    END IF;

    -- C7. Expired reservation hold still releases cleanly and sets conversation read_only
    SELECT * INTO v_alloc_row FROM public.match_allocations WHERE id = v_alloc_exp_hold;
    IF v_alloc_row.status <> 'expired' THEN
        RAISE EXCEPTION 'Overdue reservation hold failed to expire: %', v_alloc_row;
    END IF;
    SELECT * INTO v_intent_row FROM public.liquidity_intents WHERE id = v_i1_exp_hold;
    IF v_intent_row.reserved_amount_paise <> 0 OR v_intent_row.status <> 'active' THEN
        RAISE EXCEPTION 'Intent capacity not released cleanly after hold expiry: %', v_intent_row;
    END IF;
END;
$$;

ROLLBACK;
