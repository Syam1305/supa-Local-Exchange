-- =============================================================================
-- Stage 4 Phase 4.3 — CLS-02 Part 2 Verification Suite:
-- Admin-Only User Reports Triage, Scoped Message Inspection & Notifications
-- =============================================================================
-- Verifies inside a rolled-back transaction (zero persistent DB changes):
--   1. Privilege & schema invariants (`public.messages` zero client grants;
--      `public.user_reports` zero client writes and NO persisted `priority` column;
--      `_user_report_priority_rank` is IMMUTABLE; 5 RPCs are SECURITY DEFINER + pinned).
--   2. D1 Access matrix across all 5 RPCs:
--      - Admin + AAL2 (non-self): authorized
--      - Admin + AAL1: denied (MFA_REQUIRED)
--      - Moderator + AAL2: denied (FORBIDDEN_ADMIN_ONLY), while disputes RPC still works
--      - Ordinary User / Unauthenticated / Unprovisioned / Suspended: denied
--      - Revoked Admin (role downgraded in DB while JWT claims aal2): denied
--   3. D5 Computed priority:
--      - All 6 supported categories map deterministically (1 high, 2 medium, 3 standard)
--      - Unknown, empty, mixed-case/padded, and NULL categories map safely
--      - Queue filtering, sorting (`priority_desc`, `newest`, `oldest`), keyset pagination
--      - Client priority spoofing impossible (direct UPDATE denied; no RPC priority args)
--   4. Report detail isolation, anti-enumeration, self-dealing prevention, location/PII redaction
--   5. Single-conversation isolation (via `conversation_id` and `allocation_id`; unrelated excluded)
--   6. D2 Deleted-message redaction (`body_text IS NULL`, metadata only, no recovery path)
--   7. D3 + D6 Inspection window `[report.created_at - 30d, COALESCE(resolved_at, now())]`:
--      - Unresolved report (`<= now()`), resolved report (`<= resolved_at`), post-resolution excluded
--      - Exact inclusive boundaries (+/- 1 microsecond), future timestamps excluded
--      - Session timezone invariance (`Asia/Kolkata` vs `UTC`)
--      - Aged report (>30 days old): non-expansion + explicit disclosure metadata
--      - Bounded `p_limit` (500 -> 100), keyset pagination, no custom date-range bypass
--   8. D4 Resolution lifecycle, idempotency, fault-isolated generic notifications, deduplication,
--      zero automatic suspension/reputation penalties, and appeals exclusion (`'appealed'`)
--   9. Audit-log completeness, RLS scoping (`user_reports` non-self AAL2 admin
--      only; moderators denied `user_reports` while retaining assigned non-self
--      `disputes` audit access), & privacy (no bodies, notes, phones, or PII)
--
-- Scope & Simulation Boundary Note:
--   This SQL harness uses transaction-local GUC overrides (`request.jwt.claims`
--   and `request.jwt.claim.sub`) to simulate JWT `sub` and `aal` values inside
--   PostgreSQL. It does NOT replace live GoTrue HTTP OTP/TOTP authentication or
--   PostgREST integration tests, which must be executed separately against an
--   isolated Docker/GoTrue runtime stack.
-- =============================================================================

\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE _cls02_p2_ctx (
    user_rep UUID,
    user_tgt UUID,
    user_third UUID,
    mod_a UUID,
    admin_a UUID,
    admin_b UUID,
    admin_revoked UUID,
    auth_rep UUID,
    auth_tgt UUID,
    auth_third UUID,
    auth_mod_a UUID,
    auth_admin_a UUID,
    auth_admin_b UUID,
    auth_admin_revoked UUID,
    alloc_1 UUID,
    conv_1 UUID,
    conv_unrelated UUID,
    report_high UUID,
    report_med UUID,
    report_low UUID,
    report_aged UUID,
    report_self_admin UUID,
    report_legacy_appealed UUID,
    msg_active_id UUID,
    msg_deleted_id UUID
);

GRANT SELECT ON _cls02_p2_ctx TO authenticated;

DO $$
DECLARE
    v_auth_rep UUID := gen_random_uuid();
    v_auth_tgt UUID := gen_random_uuid();
    v_auth_third UUID := gen_random_uuid();
    v_auth_mod_a UUID := gen_random_uuid();
    v_auth_admin_a UUID := gen_random_uuid();
    v_auth_admin_b UUID := gen_random_uuid();
    v_auth_admin_revoked UUID := gen_random_uuid();

    v_user_rep UUID;
    v_user_tgt UUID;
    v_user_third UUID;
    v_mod_a UUID;
    v_admin_a UUID;
    v_admin_b UUID;
    v_admin_revoked UUID;

    v_i1 UUID; v_i2 UUID; v_r1 UUID; v_alloc UUID; v_prop UUID; v_conv_1 UUID;
    v_i3 UUID; v_i4 UUID; v_r2 UUID; v_alloc_2 UUID; v_conv_unrelated UUID;
    v_j JSONB;

    v_rep_high UUID;
    v_rep_med UUID;
    v_rep_low UUID;
    v_rep_aged UUID;
    v_rep_self_admin UUID;
    v_rep_legacy_appealed UUID;

    v_msg_active UUID;
    v_msg_deleted UUID;
    v_base_now TIMESTAMPTZ := pg_catalog.now();
BEGIN
    -- Seed synthetic auth identities
    INSERT INTO auth.users (
        id, instance_id, aud, role, email, email_confirmed_at,
        phone, phone_confirmed_at, raw_app_meta_data, raw_user_meta_data,
        is_sso_user, is_anonymous, created_at, updated_at
    ) VALUES
        (v_auth_rep, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', NULL, NULL, '+919900010001', v_base_now, '{"provider":"phone"}'::jsonb, '{}'::jsonb, false, false, v_base_now, v_base_now),
        (v_auth_tgt, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', NULL, NULL, '+919900010002', v_base_now, '{"provider":"phone"}'::jsonb, '{}'::jsonb, false, false, v_base_now, v_base_now),
        (v_auth_third, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', NULL, NULL, '+919900010003', v_base_now, '{"provider":"phone"}'::jsonb, '{}'::jsonb, false, false, v_base_now, v_base_now),
        (v_auth_mod_a, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cls02-mod@local.test', v_base_now, '+919900010004', v_base_now, '{"provider":"email"}'::jsonb, '{}'::jsonb, false, false, v_base_now, v_base_now),
        (v_auth_admin_a, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cls02-admin-a@local.test', v_base_now, '+919900010005', v_base_now, '{"provider":"email"}'::jsonb, '{}'::jsonb, false, false, v_base_now, v_base_now),
        (v_auth_admin_b, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cls02-admin-b@local.test', v_base_now, '+919900010006', v_base_now, '{"provider":"email"}'::jsonb, '{}'::jsonb, false, false, v_base_now, v_base_now),
        (v_auth_admin_revoked, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cls02-admin-rev@local.test', v_base_now, '+919900010007', v_base_now, '{"provider":"email"}'::jsonb, '{}'::jsonb, false, false, v_base_now, v_base_now);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_rep, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_rep::text, true);
    v_user_rep := (public.provision_user()->>'platform_user_id')::UUID;
    PERFORM public.update_my_profile('Reporter One', 'Bengaluru', 'en', 'Reporter bio', true, true);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_tgt, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_tgt::text, true);
    v_user_tgt := (public.provision_user()->>'platform_user_id')::UUID;
    PERFORM public.update_my_profile('Target Two', 'Bengaluru', 'en', 'Target bio', true, true);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_third, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_third::text, true);
    v_user_third := (public.provision_user()->>'platform_user_id')::UUID;
    PERFORM public.update_my_profile('Third Party', 'Bengaluru', 'en', 'Third bio', true, true);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_mod_a::text, true);
    v_mod_a := (public.provision_user()->>'platform_user_id')::UUID;
    PERFORM public.update_my_profile('Mod Alpha', 'Bengaluru', 'en', 'Mod bio', true, true);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_admin_a::text, true);
    v_admin_a := (public.provision_user()->>'platform_user_id')::UUID;
    PERFORM public.update_my_profile('Admin Alpha', 'Bengaluru', 'en', 'Admin A', true, true);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_admin_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_admin_b::text, true);
    v_admin_b := (public.provision_user()->>'platform_user_id')::UUID;
    PERFORM public.update_my_profile('Admin Beta', 'Bengaluru', 'en', 'Admin B', true, true);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_admin_revoked, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_admin_revoked::text, true);
    v_admin_revoked := (public.provision_user()->>'platform_user_id')::UUID;
    PERFORM public.update_my_profile('Admin Revoked', 'Bengaluru', 'en', 'Revoked', true, true);

    UPDATE public.platform_users SET role = 'moderator', account_status = 'active' WHERE id = v_mod_a;
    UPDATE public.platform_users SET role = 'admin', account_status = 'active' WHERE id IN (v_admin_a, v_admin_b, v_admin_revoked);

    -- Create shared allocation + conversation + location proposal between Reporter and Target
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_rep, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_rep::text, true);
    v_i1 := (public.create_my_liquidity_intent('cash', 'upi', 30000, 'Indiranagar', 12.9716, 77.5946)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_tgt, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_tgt::text, true);
    v_i2 := (public.create_my_liquidity_intent('upi', 'cash', 30000, 'Indiranagar', 12.9720, 77.5950)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_rep, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_rep::text, true);
    v_r1 := (public.create_match_request(v_i1, v_i2, 30000)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_tgt, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_tgt::text, true);
    v_j := public.respond_to_match_request(v_r1, 'accept');
    v_alloc := (v_j->'allocation'->>'id')::UUID;

    INSERT INTO public.conversations (allocation_id, status)
    VALUES (v_alloc, 'active')
    ON CONFLICT (allocation_id) DO UPDATE SET allocation_id = EXCLUDED.allocation_id
    RETURNING id INTO v_conv_1;

    INSERT INTO public.conversation_participants (conversation_id, user_id)
    VALUES (v_conv_1, v_user_rep), (v_conv_1, v_user_tgt)
    ON CONFLICT DO NOTHING;

    v_prop := (public.propose_meeting_point(
        v_alloc, 'Metro Gate B', '100ft Rd Private Detail', 'gplace-123', 12.9784, 77.6408, v_base_now + interval '2 hours', true
    )->'allocation'->'location_proposals'->0->>'id')::UUID;

    -- Create unrelated allocation + conversation between Target and Third Party
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_third, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_third::text, true);
    v_i3 := (public.create_my_liquidity_intent('cash', 'upi', 20000, 'Koramangala', 12.9352, 77.6245)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_tgt, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_tgt::text, true);
    v_i4 := (public.create_my_liquidity_intent('upi', 'cash', 20000, 'Koramangala', 12.9355, 77.6249)->>'id')::UUID;
    v_r2 := (public.create_match_request(v_i4, v_i3, 20000)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_third, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_third::text, true);
    v_alloc_2 := ((public.respond_to_match_request(v_r2, 'accept')->'allocation')->>'id')::UUID;

    INSERT INTO public.conversations (allocation_id, status)
    VALUES (v_alloc_2, 'active')
    ON CONFLICT (allocation_id) DO UPDATE SET allocation_id = EXCLUDED.allocation_id
    RETURNING id INTO v_conv_unrelated;

    INSERT INTO public.conversation_participants (conversation_id, user_id)
    VALUES (v_conv_unrelated, v_user_tgt), (v_conv_unrelated, v_user_third)
    ON CONFLICT DO NOTHING;

    INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id, created_at)
    VALUES (
        v_conv_unrelated,
        v_user_third,
        'SECRET_UNRELATED_CONVERSATION_TEXT',
        gen_random_uuid(),
        v_base_now - interval '1 hour'
    );

    -- Seed reports across priorities, aged window, self-dealing, and legacy appealed status
    INSERT INTO public.user_reports (
        id, reporter_user_id, reported_user_id, allocation_id, conversation_id,
        category, description, status, created_at, updated_at
    ) VALUES
        (
            gen_random_uuid(), v_user_rep, v_user_tgt, v_alloc, NULL,
            'unsafe_location', 'Counterparty insisted on meeting in a secluded alley.', 'submitted',
            v_base_now - interval '3 hours', v_base_now - interval '3 hours'
        ),
        (
            gen_random_uuid(), v_user_rep, v_user_tgt, v_alloc, v_conv_1,
            'harassment', 'Counterparty sent repeated abusive remarks in chat.', 'submitted',
            v_base_now - interval '5 hours', v_base_now - interval '5 hours'
        ),
        (
            gen_random_uuid(), v_user_rep, v_user_tgt, NULL, NULL,
            'no_show', 'Counterparty failed to arrive at scheduled window.', 'submitted',
            v_base_now - interval '7 hours', v_base_now - interval '7 hours'
        ),
        (
            gen_random_uuid(), v_user_rep, v_user_tgt, NULL, v_conv_1,
            'suspected_fraud', 'Aged report created 45 days ago for lookback test.', 'submitted',
            v_base_now - interval '45 days', v_base_now - interval '45 days'
        ),
        (
            gen_random_uuid(), v_admin_a, v_user_tgt, NULL, v_conv_unrelated,
            'other', 'Report involving Admin A as reporter for self-dealing denial.', 'submitted',
            v_base_now - interval '2 hours', v_base_now - interval '2 hours'
        ),
        (
            gen_random_uuid(), v_user_rep, v_user_tgt, NULL, v_conv_unrelated,
            'other', 'Legacy appealed status row excluded from CLS-02 Part 2.', 'appealed',
            v_base_now - interval '1 day', v_base_now - interval '1 day'
        );

    SELECT id INTO v_rep_high FROM public.user_reports WHERE category = 'unsafe_location' AND reporter_user_id = v_user_rep;
    SELECT id INTO v_rep_med FROM public.user_reports WHERE category = 'harassment' AND reporter_user_id = v_user_rep;
    SELECT id INTO v_rep_low FROM public.user_reports WHERE category = 'no_show' AND reporter_user_id = v_user_rep;
    SELECT id INTO v_rep_aged FROM public.user_reports WHERE category = 'suspected_fraud' AND reporter_user_id = v_user_rep;
    SELECT id INTO v_rep_self_admin FROM public.user_reports WHERE reporter_user_id = v_admin_a;
    SELECT id INTO v_rep_legacy_appealed FROM public.user_reports WHERE status = 'appealed' AND reporter_user_id = v_user_rep;

    -- Populate `v_conv_1` with messages testing D2, D3, D6 boundaries, and post-resolution behavior
    -- Reference report `v_rep_high` created_at = T_h = v_base_now - 3h
    -- Reference aged report `v_rep_aged` created_at = T_aged = v_base_now - 45d
    INSERT INTO public.messages (id, conversation_id, sender_user_id, body_text, client_message_id, deleted_at, created_at)
    VALUES
        -- Outside T_h 30d window AND outside T_aged 30d window (T_aged - 31d)
        (gen_random_uuid(), v_conv_1, v_user_tgt, 'MSG_TOO_OLD_FOR_AGED', gen_random_uuid(), NULL, (v_base_now - interval '45 days') - interval '31 days'),
        -- Inside T_aged 30d window (T_aged - 10d), outside T_h 30d window (45d + 10d = 55d ago)
        (gen_random_uuid(), v_conv_1, v_user_rep, 'MSG_INSIDE_AGED_WINDOW', gen_random_uuid(), NULL, (v_base_now - interval '45 days') - interval '10 days'),
        -- Just outside T_h 30d boundary (T_h - 30d - 1us)
        (gen_random_uuid(), v_conv_1, v_user_tgt, 'MSG_BEFORE_30D_1US', gen_random_uuid(), NULL, (v_base_now - interval '3 hours') - interval '30 days' - interval '1 microsecond'),
        -- Exact T_h 30d inclusive boundary (T_h - 30d)
        (gen_random_uuid(), v_conv_1, v_user_rep, 'MSG_AT_30D_BOUNDARY', gen_random_uuid(), NULL, (v_base_now - interval '3 hours') - interval '30 days'),
        -- Normal active message inside T_h window
        (gen_random_uuid(), v_conv_1, v_user_rep, 'MSG_ACTIVE_RECENT', gen_random_uuid(), NULL, v_base_now - interval '2 hours'),
        -- Deleted message inside T_h window (must always redact body_text to NULL)
        (gen_random_uuid(), v_conv_1, v_user_tgt, 'SECRET_DELETED_ABUSE_BODY', gen_random_uuid(), v_base_now - interval '90 minutes', v_base_now - interval '100 minutes'),
        -- Post-submission message before now() (included for unresolved; will be <= resolved_at once resolved)
        (gen_random_uuid(), v_conv_1, v_user_tgt, 'MSG_POST_REPORT_RECENT', gen_random_uuid(), NULL, v_base_now - interval '30 minutes'),
        -- Anomalous future message (> now()), must be excluded even for unresolved reports
        (gen_random_uuid(), v_conv_1, v_user_tgt, 'MSG_FUTURE_SKEW_EXCLUDED', gen_random_uuid(), NULL, v_base_now + interval '2 hours');

    SELECT id INTO v_msg_active FROM public.messages WHERE conversation_id = v_conv_1 AND body_text = 'MSG_ACTIVE_RECENT';
    SELECT id INTO v_msg_deleted FROM public.messages WHERE conversation_id = v_conv_1 AND body_text = 'SECRET_DELETED_ABUSE_BODY';

    INSERT INTO _cls02_p2_ctx VALUES (
        v_user_rep, v_user_tgt, v_user_third, v_mod_a, v_admin_a, v_admin_b, v_admin_revoked,
        v_auth_rep, v_auth_tgt, v_auth_third, v_auth_mod_a, v_auth_admin_a, v_auth_admin_b, v_auth_admin_revoked,
        v_alloc, v_conv_1, v_conv_unrelated,
        v_rep_high, v_rep_med, v_rep_low, v_rep_aged, v_rep_self_admin, v_rep_legacy_appealed,
        v_msg_active, v_msg_deleted
    );
END $$;

-- =============================================================================
-- Main Assertions Block
-- =============================================================================
DO $$
DECLARE
    ctx RECORD;
    v_res JSONB;
    v_res_p1 JSONB;
    v_res_p2 JSONB;
    v_res_replay JSONB;
    v_err_self TEXT;
    v_err_missing TEXT;
    v_cnt INT;
    v_notif RECORD;
    v_audit_meta_text TEXT;
    v_item JSONB;
    v_seen_ids TEXT[] := ARRAY[]::TEXT[];
    v_i INT;
    v_resolved_ts TIMESTAMPTZ;
    v_unprov_auth UUID := gen_random_uuid();
    v_rep_no_conv UUID;
    v_rep_alloc_self UUID;
    v_rep_mismatch UUID;
    v_i5 UUID;
    v_i6 UUID;
    v_r3 UUID;
    v_alloc_adm_self UUID;
    v_conv_adm_self UUID;
    v_i7 UUID;
    v_i8 UUID;
    v_r4 UUID;
    v_alloc_pair_2 UUID;
    v_conv_pair_2 UUID;
    v_j_tmp JSONB;
    v_alloc_2 UUID;
    v_dispute_2 UUID;
BEGIN
    SELECT * INTO ctx FROM _cls02_p2_ctx;

    -- -------------------------------------------------------------------------
    -- 1. Privilege, Schema & Function Metadata Checks (D1, D2, D4, D5)
    -- -------------------------------------------------------------------------
    IF pg_catalog.has_table_privilege('authenticated', 'public.messages', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'UPDATE')
       OR pg_catalog.has_table_privilege('anon', 'public.messages', 'SELECT') THEN
        RAISE EXCEPTION 'FAIL: public.messages must have zero direct client privileges';
    END IF;

    IF pg_catalog.has_table_privilege('authenticated', 'public.user_reports', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_reports', 'UPDATE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_reports', 'DELETE') THEN
        RAISE EXCEPTION 'FAIL: public.user_reports direct write privileges must remain revoked';
    END IF;

    IF EXISTS (
        SELECT 1 FROM pg_catalog.pg_attribute
        WHERE attrelid = 'public.user_reports'::regclass AND attname = 'priority' AND NOT attisdropped
    ) THEN
        RAISE EXCEPTION 'FAIL: persisted priority column must not exist on public.user_reports (D5)';
    END IF;

    IF EXISTS (
        SELECT 1 FROM pg_catalog.pg_proc p
        JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname IN ('public', 'private')
          AND p.proname ~ '(appeal|recover_deleted_message|restore_deleted_message)'
    ) THEN
        RAISE EXCEPTION 'FAIL: Prohibited appeal or deleted-message recovery function found';
    END IF;

    -- Check `_user_report_priority_rank` all 6 categories + unknown/NULL/whitespace (D5)
    IF public._user_report_priority_rank('unsafe_location') <> 1
       OR public._user_report_priority_rank('suspected_fraud') <> 1
       OR public._user_report_priority_rank('harassment') <> 2
       OR public._user_report_priority_rank('off_platform_solicitation') <> 2
       OR public._user_report_priority_rank('no_show') <> 3
       OR public._user_report_priority_rank('other') <> 3
       OR public._user_report_priority_rank(NULL) <> 3
       OR public._user_report_priority_rank('') <> 3
       OR public._user_report_priority_rank('   unexpected_cat ') <> 3
       OR public._user_report_priority_rank('  SUSPECTED_FRAUD ') <> 1 THEN
        RAISE EXCEPTION 'FAIL: _user_report_priority_rank mapping mismatch';
    END IF;

    -- Verify `get_admin_user_report_messages` signature accepts NO custom date-range params (D3/D6)
    IF pg_catalog.pg_get_function_identity_arguments('public.get_admin_user_report_messages(uuid,integer,timestamp with time zone,uuid)'::regprocedure)
       IS DISTINCT FROM 'p_report_id uuid, p_limit integer, p_before_created_at timestamp with time zone, p_before_id uuid' THEN
        RAISE EXCEPTION 'FAIL: Unexpected get_admin_user_report_messages argument list';
    END IF;

    -- -------------------------------------------------------------------------
    -- 2. Direct Authenticated Table Denial (SET LOCAL ROLE authenticated)
    -- -------------------------------------------------------------------------
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);

    BEGIN
        PERFORM count(*) FROM public.messages;
        RAISE EXCEPTION 'FAIL: AAL2 admin must not directly SELECT public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
        VALUES (ctx.conv_1, ctx.admin_a, 'Direct message bypass attempt', gen_random_uuid());
        RAISE EXCEPTION 'FAIL: AAL2 admin must not directly INSERT public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        UPDATE public.messages SET deleted_at = now() WHERE id = ctx.msg_active_id;
        RAISE EXCEPTION 'FAIL: AAL2 admin must not directly UPDATE public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        INSERT INTO public.user_reports (reporter_user_id, reported_user_id, category, description)
        VALUES (ctx.admin_a, ctx.user_tgt, 'other', 'Direct insert attempt on user_reports');
        RAISE EXCEPTION 'FAIL: AAL2 admin must not directly INSERT public.user_reports';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        UPDATE public.user_reports SET resolution_notes = 'Direct tamper attempt' WHERE id = ctx.report_high;
        RAISE EXCEPTION 'FAIL: AAL2 admin must not directly UPDATE public.user_reports';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        UPDATE public.audit_logs SET action = 'tampered.action';
        RAISE EXCEPTION 'FAIL: AAL2 admin must not directly UPDATE public.audit_logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        DELETE FROM public.audit_logs;
        RAISE EXCEPTION 'FAIL: AAL2 admin must not directly DELETE public.audit_logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Also verify ordinary authenticated user cannot directly write messages, reports, or audit logs
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_rep, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_rep::text, true);
    BEGIN
        INSERT INTO public.user_reports (reporter_user_id, reported_user_id, category, description)
        VALUES (ctx.user_rep, ctx.user_tgt, 'other', 'Direct user insert attempt on user_reports');
        RAISE EXCEPTION 'FAIL: Ordinary user must not directly INSERT public.user_reports';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
        VALUES (ctx.conv_1, ctx.user_rep, 'Direct message bypass attempt', gen_random_uuid());
        RAISE EXCEPTION 'FAIL: Ordinary user must not directly INSERT public.messages';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        UPDATE public.audit_logs SET action = 'tampered.user.action';
        RAISE EXCEPTION 'FAIL: Ordinary user must not directly UPDATE public.audit_logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        DELETE FROM public.audit_logs;
        RAISE EXCEPTION 'FAIL: Ordinary user must not directly DELETE public.audit_logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- -------------------------------------------------------------------------
    -- 3. D1 Access Control Matrix Across ALL 5 RPCs
    -- -------------------------------------------------------------------------
    -- 3a. Unauthenticated caller denied
    PERFORM set_config('request.jwt.claims', '', true);
    PERFORM set_config('request.jwt.claim.sub', '', true);
    BEGIN PERFORM public.get_admin_user_reports_queue(); RAISE EXCEPTION 'FAIL: unauth queue'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.get_admin_user_report_detail(ctx.report_high); RAISE EXCEPTION 'FAIL: unauth detail'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.get_admin_user_report_messages(ctx.report_high); RAISE EXCEPTION 'FAIL: unauth messages'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.start_user_report_review(ctx.report_high); RAISE EXCEPTION 'FAIL: unauth start'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.resolve_user_report(ctx.report_high, 'resolved_dismissed', 'Unauthenticated attempt blocked.'); RAISE EXCEPTION 'FAIL: unauth resolve'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;

    -- 3a-bis. Unprovisioned caller (valid JWT sub absent from platform_users) denied (P0002 NOT_PROVISIONED)
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_unprov_auth, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_unprov_auth::text, true);
    BEGIN PERFORM public.get_admin_user_reports_queue(); RAISE EXCEPTION 'FAIL: unprovisioned queue'; EXCEPTION WHEN no_data_found THEN IF SQLERRM NOT LIKE 'NOT_PROVISIONED%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.get_admin_user_report_detail(ctx.report_high); RAISE EXCEPTION 'FAIL: unprovisioned detail'; EXCEPTION WHEN no_data_found THEN IF SQLERRM NOT LIKE 'NOT_PROVISIONED%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.get_admin_user_report_messages(ctx.report_high); RAISE EXCEPTION 'FAIL: unprovisioned messages'; EXCEPTION WHEN no_data_found THEN IF SQLERRM NOT LIKE 'NOT_PROVISIONED%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.start_user_report_review(ctx.report_high); RAISE EXCEPTION 'FAIL: unprovisioned start'; EXCEPTION WHEN no_data_found THEN IF SQLERRM NOT LIKE 'NOT_PROVISIONED%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.resolve_user_report(ctx.report_high, 'resolved_dismissed', 'Unprovisioned attempt blocked.'); RAISE EXCEPTION 'FAIL: unprovisioned resolve'; EXCEPTION WHEN no_data_found THEN IF SQLERRM NOT LIKE 'NOT_PROVISIONED%' THEN RAISE; END IF; END;

    -- 3b. Ordinary User denied across all 5 RPCs
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_rep, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_rep::text, true);
    BEGIN PERFORM public.get_admin_user_reports_queue(); RAISE EXCEPTION 'FAIL: user queue'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.get_admin_user_report_detail(ctx.report_high); RAISE EXCEPTION 'FAIL: user detail'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.get_admin_user_report_messages(ctx.report_high); RAISE EXCEPTION 'FAIL: user messages'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.start_user_report_review(ctx.report_high); RAISE EXCEPTION 'FAIL: user start'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.resolve_user_report(ctx.report_high, 'resolved_dismissed', 'User attempt blocked cleanly.'); RAISE EXCEPTION 'FAIL: user resolve'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;

    -- 3c. Moderator + AAL2 denied across all 5 RPCs (D1), while disputes queue STILL allowed!
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
    BEGIN PERFORM public.get_admin_user_reports_queue(); RAISE EXCEPTION 'FAIL: mod+aal2 queue'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.get_admin_user_report_detail(ctx.report_high); RAISE EXCEPTION 'FAIL: mod+aal2 detail'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.get_admin_user_report_messages(ctx.report_high); RAISE EXCEPTION 'FAIL: mod+aal2 messages'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.start_user_report_review(ctx.report_high); RAISE EXCEPTION 'FAIL: mod+aal2 start'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.resolve_user_report(ctx.report_high, 'resolved_dismissed', 'Moderator attempt blocked.'); RAISE EXCEPTION 'FAIL: mod+aal2 resolve'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    -- Preserve existing disputes moderator permission:
    PERFORM public.get_moderator_dispute_queue('active', 10, NULL, NULL);

    -- 3d. Admin + AAL1 denied (MFA_REQUIRED) across all 5 RPCs
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    BEGIN PERFORM public.get_admin_user_reports_queue(); RAISE EXCEPTION 'FAIL: admin+aal1 queue'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'MFA_REQUIRED%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.get_admin_user_report_detail(ctx.report_high); RAISE EXCEPTION 'FAIL: admin+aal1 detail'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'MFA_REQUIRED%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.get_admin_user_report_messages(ctx.report_high); RAISE EXCEPTION 'FAIL: admin+aal1 messages'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'MFA_REQUIRED%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.start_user_report_review(ctx.report_high); RAISE EXCEPTION 'FAIL: admin+aal1 start'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'MFA_REQUIRED%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.resolve_user_report(ctx.report_high, 'resolved_dismissed', 'Admin AAL1 attempt blocked.'); RAISE EXCEPTION 'FAIL: admin+aal1 resolve'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'MFA_REQUIRED%' THEN RAISE; END IF; END;

    -- 3e. Revoked Admin with AAL2 claims denied immediately across all 5 RPCs
    RESET ROLE;
    UPDATE public.platform_users SET role = 'user' WHERE id = ctx.admin_revoked;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_revoked, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_revoked::text, true);
    BEGIN PERFORM public.get_admin_user_reports_queue(); RAISE EXCEPTION 'FAIL: revoked admin queue'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.get_admin_user_report_detail(ctx.report_high); RAISE EXCEPTION 'FAIL: revoked admin detail'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.get_admin_user_report_messages(ctx.report_high); RAISE EXCEPTION 'FAIL: revoked admin messages'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.start_user_report_review(ctx.report_high); RAISE EXCEPTION 'FAIL: revoked admin start'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.resolve_user_report(ctx.report_high, 'resolved_dismissed', 'Revoked admin attempt blocked.'); RAISE EXCEPTION 'FAIL: revoked admin resolve'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'FORBIDDEN_ADMIN_ONLY%' THEN RAISE; END IF; END;

    -- 3f. Suspended admin denied across all 5 RPCs
    RESET ROLE;
    UPDATE public.platform_users SET role = 'admin', account_status = 'suspended' WHERE id = ctx.admin_revoked;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_revoked, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_revoked::text, true);
    BEGIN PERFORM public.get_admin_user_reports_queue(); RAISE EXCEPTION 'FAIL: suspended admin queue'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'ACCOUNT_SUSPENDED%' THEN RAISE; END IF; END;
    BEGIN PERFORM public.resolve_user_report(ctx.report_high, 'resolved_dismissed', 'Suspended admin attempt blocked.'); RAISE EXCEPTION 'FAIL: suspended admin resolve'; EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE 'ACCOUNT_SUSPENDED%' THEN RAISE; END IF; END;

    -- -------------------------------------------------------------------------
    -- 4. Switch to Authorized Admin A + AAL2: Queue, Priority & Keyset Pagination
    -- -------------------------------------------------------------------------
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);

    -- Queue excludes Admin A's self-involved report & excludes legacy 'appealed'
    v_res := public.get_admin_user_reports_queue('all', 'all', 'priority_desc', 50);
    IF v_res::text ~ ctx.report_self_admin::text OR v_res::text ~ ctx.report_legacy_appealed::text THEN
        RAISE EXCEPTION 'FAIL: Queue exposed self-involved or appealed report';
    END IF;

    -- Priority order check: rank 1 aged (45d) -> rank 1 recent (3h) -> rank 2 -> rank 3
    IF (v_res->'items'->0->>'id')::UUID <> ctx.report_aged
       OR (v_res->'items'->1->>'id')::UUID <> ctx.report_high
       OR (v_res->'items'->2->>'id')::UUID <> ctx.report_med
       OR (v_res->'items'->3->>'id')::UUID <> ctx.report_low
       OR (v_res->'items'->0->>'priority') <> 'high'
       OR (v_res->'items'->2->>'priority') <> 'medium'
       OR (v_res->'items'->3->>'priority') <> 'standard' THEN
        RAISE EXCEPTION 'FAIL: Unexpected priority_desc ordering: %', v_res;
    END IF;

    -- Queue keyset pagination with limit = 2 (no overlap, covers all 4 items)
    v_res_p1 := public.get_admin_user_reports_queue('active', 'all', 'priority_desc', 2);
    IF NOT (v_res_p1->>'has_more')::boolean OR jsonb_array_length(v_res_p1->'items') <> 2 THEN
        RAISE EXCEPTION 'FAIL: Queue page 1 pagination error: %', v_res_p1;
    END IF;
    v_res_p2 := public.get_admin_user_reports_queue(
        'active', 'all', 'priority_desc', 2,
        (v_res_p1->'next_cursor'->>'priority_rank')::smallint,
        (v_res_p1->'next_cursor'->>'created_at')::timestamptz,
        (v_res_p1->'next_cursor'->>'id')::uuid
    );
    IF (v_res_p2->>'has_more')::boolean OR jsonb_array_length(v_res_p2->'items') <> 2 THEN
        RAISE EXCEPTION 'FAIL: Queue page 2 pagination error: %', v_res_p2;
    END IF;

    -- Status filter rejects 'appealed' (D4)
    BEGIN
        PERFORM public.get_admin_user_reports_queue('appealed', 'all', 'priority_desc', 10);
        RAISE EXCEPTION 'FAIL: queue must reject appealed filter';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- F-03: Reject invalid cursor priority rank outside 1..3
    BEGIN
        PERFORM public.get_admin_user_reports_queue('active', 'all', 'priority_desc', 10, 0::smallint, now(), ctx.report_high);
        RAISE EXCEPTION 'FAIL: queue must reject priority_rank cursor = 0';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM public.get_admin_user_reports_queue('active', 'all', 'priority_desc', 10, 4::smallint, now(), ctx.report_high);
        RAISE EXCEPTION 'FAIL: queue must reject priority_rank cursor = 4';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM public.get_admin_user_reports_queue('active', 'all', 'newest', 10, 4::smallint, now(), ctx.report_high);
        RAISE EXCEPTION 'FAIL: queue must reject priority_rank cursor = 4 even in newest sort';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- Category filter + 'newest' & 'oldest' sort order checks
    v_res := public.get_admin_user_reports_queue('active', 'harassment', 'newest', 10);
    IF jsonb_array_length(v_res->'items') <> 1 OR (v_res->'items'->0->>'id')::UUID <> ctx.report_med THEN
        RAISE EXCEPTION 'FAIL: category filter mismatch: %', v_res;
    END IF;
    v_res := public.get_admin_user_reports_queue('active', 'all', 'oldest', 10);
    IF (v_res->'items'->0->>'id')::UUID <> ctx.report_aged OR (v_res->'items'->3->>'id')::UUID <> ctx.report_high THEN
        RAISE EXCEPTION 'FAIL: oldest sort order mismatch: %', v_res;
    END IF;
    v_res := public.get_admin_user_reports_queue('active', 'all', 'newest', 10);
    IF (v_res->'items'->0->>'id')::UUID <> ctx.report_high OR (v_res->'items'->3->>'id')::UUID <> ctx.report_aged THEN
        RAISE EXCEPTION 'FAIL: newest sort order mismatch: %', v_res;
    END IF;

    -- -------------------------------------------------------------------------
    -- 5. Report Detail & Self-Dealing Isolation Across Target RPCs
    -- -------------------------------------------------------------------------
    BEGIN
        PERFORM public.get_admin_user_report_detail(ctx.report_self_admin);
        RAISE EXCEPTION 'FAIL: Admin A accessed self-involved report detail';
    EXCEPTION WHEN insufficient_privilege THEN
        v_err_self := SQLERRM;
    END;
    BEGIN
        PERFORM public.get_admin_user_report_detail(gen_random_uuid());
        RAISE EXCEPTION 'FAIL: Non-existent report allowed';
    EXCEPTION WHEN insufficient_privilege THEN
        v_err_missing := SQLERRM;
    END;
    IF v_err_self IS DISTINCT FROM v_err_missing THEN
        RAISE EXCEPTION 'FAIL: Enumeration difference between self and missing report: % vs %', v_err_self, v_err_missing;
    END IF;

    BEGIN PERFORM public.get_admin_user_report_messages(ctx.report_self_admin); RAISE EXCEPTION 'FAIL: self messages'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.start_user_report_review(ctx.report_self_admin); RAISE EXCEPTION 'FAIL: self start'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.resolve_user_report(ctx.report_self_admin, 'resolved_dismissed', 'Self resolution must fail.'); RAISE EXCEPTION 'FAIL: self resolve'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;

    v_res := public.get_admin_user_report_detail(ctx.report_high);
    IF (v_res->'report'->>'id')::UUID <> ctx.report_high
       OR (v_res->'conversation_summary'->>'total_messages_count')::int <> 4
       OR (v_res->'conversation_summary'->>'deleted_messages_count')::int <> 1
       OR (v_res ? 'messages')
       OR v_res::text ~ '100ft Rd Private Detail|gplace-123|SECRET_DELETED_ABUSE_BODY|9900010|local\.test' THEN
        RAISE EXCEPTION 'FAIL: Detail payload violated privacy/window-scoping/redaction or dumped messages: %', v_res;
    END IF;
    -- F-05: Exclude report_self_admin AND legacy 'appealed' -> exactly 3 (med, low, aged)
    IF (v_res->'reported_user'->>'prior_reports_count')::int <> 3 THEN
        RAISE EXCEPTION 'FAIL: Expected prior_reports_count = 3 (excluding self-involved and appealed), got %', v_res->'reported_user'->>'prior_reports_count';
    END IF;

    -- F-06: Report without any associated allocation or conversation handled safely
    RESET ROLE;
    INSERT INTO public.user_reports (
        reporter_user_id, reported_user_id, allocation_id, conversation_id, category, description, status
    ) VALUES (
        ctx.user_rep, ctx.user_third, NULL, NULL, 'other', 'Standalone user behavior report without conversation.', 'submitted'
    )
    RETURNING id INTO v_rep_no_conv;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    v_res := public.get_admin_user_report_detail(v_rep_no_conv);
    IF jsonb_typeof(v_res->'allocation') IS DISTINCT FROM 'null'
       OR jsonb_typeof(v_res->'conversation_summary') IS DISTINCT FROM 'null' THEN
        RAISE EXCEPTION 'FAIL: Report without conversation/allocation leaked summary context: %', v_res;
    END IF;
    v_res := public.get_admin_user_report_messages(v_rep_no_conv, 50, NULL, NULL);
    IF (v_res->>'has_conversation')::boolean
       OR (v_res->>'conversation_id') IS NOT NULL
       OR jsonb_array_length(v_res->'messages') <> 0 THEN
        RAISE EXCEPTION 'FAIL: Report without conversation returned unexpected messages payload: %', v_res;
    END IF;

    -- R-03 (#5): Allocation/conversation-level self-exclusion in prior_reports_count & detail/messages
    RESET ROLE;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    v_i5 := (public.create_my_liquidity_intent('cash', 'upi', 15000, 'Indiranagar', 12.9710, 77.5940)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_third, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_third::text, true);
    v_i6 := (public.create_my_liquidity_intent('upi', 'cash', 15000, 'Indiranagar', 12.9712, 77.5942)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    v_r3 := (public.create_match_request(v_i5, v_i6, 15000)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_third, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_third::text, true);
    v_j_tmp := public.respond_to_match_request(v_r3, 'accept');
    v_alloc_adm_self := (v_j_tmp->'allocation'->>'id')::UUID;

    INSERT INTO public.conversations (allocation_id, status)
    VALUES (v_alloc_adm_self, 'active')
    ON CONFLICT (allocation_id) DO UPDATE SET allocation_id = EXCLUDED.allocation_id
    RETURNING id INTO v_conv_adm_self;

    INSERT INTO public.conversation_participants (conversation_id, user_id)
    VALUES (v_conv_adm_self, ctx.admin_a), (v_conv_adm_self, ctx.user_third)
    ON CONFLICT DO NOTHING;

    -- Mod A reports user_third referencing v_alloc_adm_self / v_conv_adm_self (Admin A is neither reporter nor reported)
    INSERT INTO public.user_reports (
        reporter_user_id, reported_user_id, allocation_id, conversation_id, category, description, status
    ) VALUES (
        ctx.mod_a, ctx.user_third, v_alloc_adm_self, v_conv_adm_self, 'other', 'Report on allocation where Admin A participated.', 'submitted'
    )
    RETURNING id INTO v_rep_alloc_self;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    BEGIN PERFORM public.get_admin_user_report_detail(v_rep_alloc_self); RAISE EXCEPTION 'FAIL: Admin A accessed allocation-self report'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.get_admin_user_report_messages(v_rep_alloc_self); RAISE EXCEPTION 'FAIL: Admin A accessed allocation-self messages'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;

    -- Admin A sees 0 prior reports for user_third on v_rep_no_conv; Admin B (non-self) sees 1
    v_res := public.get_admin_user_report_detail(v_rep_no_conv);
    IF (v_res->'reported_user'->>'prior_reports_count')::int <> 0 THEN
        RAISE EXCEPTION 'FAIL: R-03 Admin A prior_reports_count included allocation/conversation self-involved report: %', v_res->'reported_user';
    END IF;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_b::text, true);
    v_res := public.get_admin_user_report_detail(v_rep_no_conv);
    IF (v_res->'reported_user'->>'prior_reports_count')::int <> 1 THEN
        RAISE EXCEPTION 'FAIL: R-03 Admin B expected prior_reports_count = 1 for non-self peer report: %', v_res->'reported_user';
    END IF;

    -- R-02 & R-03 (#6): Mismatched report.allocation_id vs conversation.allocation_id (same two parties)
    RESET ROLE;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_rep, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_rep::text, true);
    v_i7 := (public.create_my_liquidity_intent('cash', 'upi', 12000, 'HSR', 12.9121, 77.6446)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_tgt, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_tgt::text, true);
    v_i8 := (public.create_my_liquidity_intent('upi', 'cash', 12000, 'HSR', 12.9125, 77.6450)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_rep, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_rep::text, true);
    v_r4 := (public.create_match_request(v_i7, v_i8, 12000)->>'id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_tgt, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_tgt::text, true);
    v_j_tmp := public.respond_to_match_request(v_r4, 'accept');
    v_alloc_pair_2 := (v_j_tmp->'allocation'->>'id')::UUID;

    INSERT INTO public.conversations (allocation_id, status)
    VALUES (v_alloc_pair_2, 'active')
    ON CONFLICT (allocation_id) DO UPDATE SET allocation_id = EXCLUDED.allocation_id
    RETURNING id INTO v_conv_pair_2;

    INSERT INTO public.conversation_participants (conversation_id, user_id)
    VALUES (v_conv_pair_2, ctx.user_rep), (v_conv_pair_2, ctx.user_tgt)
    ON CONFLICT DO NOTHING;

    INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
    VALUES (v_conv_pair_2, ctx.user_tgt, 'MSG_WRONG_ALLOCATION_SHOULD_NOT_LEAK', gen_random_uuid());

    -- Mismatched report: references ctx.alloc_1 but points to v_conv_pair_2 (v_alloc_pair_2)
    INSERT INTO public.user_reports (
        reporter_user_id, reported_user_id, allocation_id, conversation_id, category, description, status
    ) VALUES (
        ctx.user_rep, ctx.user_tgt, ctx.alloc_1, v_conv_pair_2, 'other', 'Mismatched allocation_id vs conversation_id reference test.', 'submitted'
    )
    RETURNING id INTO v_rep_mismatch;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    v_res := public.get_admin_user_report_detail(v_rep_mismatch);
    IF jsonb_typeof(v_res->'conversation_summary') IS DISTINCT FROM 'null' THEN
        RAISE EXCEPTION 'FAIL: R-02/R-03 detail exposed conversation_summary on allocation/conversation mismatch: %', v_res;
    END IF;
    v_res := public.get_admin_user_report_messages(v_rep_mismatch, 50, NULL, NULL);
    IF (v_res->>'has_conversation')::boolean
       OR (v_res->>'conversation_id') IS NOT NULL
       OR jsonb_array_length(v_res->'messages') <> 0
       OR v_res::text ~ 'MSG_WRONG_ALLOCATION_SHOULD_NOT_LEAK' THEN
        RAISE EXCEPTION 'FAIL: R-02/R-03 messages exposed wrong-allocation conversation: %', v_res;
    END IF;

    RESET ROLE;
    IF NOT EXISTS (
        SELECT 1
        FROM public.audit_logs
        WHERE target_table = 'user_reports'
          AND target_id = v_rep_mismatch
          AND action = 'user_report.messages_inspected'
          AND (metadata_jsonb->>'conversation_id') IS NULL
          AND (metadata_jsonb->>'allocation_id') = ctx.alloc_1::text
    ) THEN
        RAISE EXCEPTION 'FAIL: R-02 audit log leaked mismatched conversation_id or wrong allocation_id';
    END IF;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);

    -- -------------------------------------------------------------------------
    -- 6. Narrow Message Inspection: D2 Redaction, D3 Lookback, D6 Window, Timezone
    -- -------------------------------------------------------------------------
    -- 6a. Unresolved report derived via allocation_id (`report_high` has conversation_id = NULL)
    v_res := public.get_admin_user_report_messages(ctx.report_high, 100, NULL, NULL);
    IF NOT (v_res->>'has_conversation')::boolean
       OR (v_res->>'conversation_id')::UUID <> ctx.conv_1
       OR (v_res->>'window_end_source') IS DISTINCT FROM 'now'
       OR NOT (v_res->>'has_messages_outside_lookback')::boolean THEN
        RAISE EXCEPTION 'FAIL: Unexpected report_high message metadata: %', v_res;
    END IF;

    -- Must contain active, boundary, post-report recent, deleted(NULL body), and MUST NOT contain <30d, >now(), or unrelated
    IF NOT (v_res::text ~ 'MSG_ACTIVE_RECENT')
       OR NOT (v_res::text ~ 'MSG_AT_30D_BOUNDARY')
       OR NOT (v_res::text ~ 'MSG_POST_REPORT_RECENT')
       OR (v_res::text ~ 'MSG_BEFORE_30D_1US|MSG_TOO_OLD_FOR_AGED|MSG_INSIDE_AGED_WINDOW|MSG_FUTURE_SKEW_EXCLUDED|SECRET_UNRELATED_CONVERSATION_TEXT|SECRET_DELETED_ABUSE_BODY') THEN
        RAISE EXCEPTION 'FAIL: report_high message window or redaction violated: %', v_res;
    END IF;

    -- Verify deleted message row has body_text = NULL and is_deleted = true and no sender_user_id UUID
    SELECT elem INTO v_item
    FROM jsonb_array_elements(v_res->'messages') AS elem
    WHERE (elem->>'id')::UUID = ctx.msg_deleted_id;

    IF v_item IS NULL
       OR (v_item->>'body_text') IS NOT NULL
       OR NOT (v_item->>'is_deleted')::boolean
       OR (v_item ? 'sender_user_id')
       OR NOT ((v_item->>'sender_public_id') ~ '^LEX-[A-Z2-9]{6}$') THEN
        RAISE EXCEPTION 'FAIL: Deleted message projection mismatch: %', v_item;
    END IF;

    -- 6b. Session TimeZone invariance (`UTC` vs `Asia/Kolkata` vs `America/New_York`)
    SET LOCAL TIME ZONE 'UTC';
    v_res := public.get_admin_user_report_messages(ctx.report_high, 100, NULL, NULL);
    v_res_p2 := public.get_admin_user_reports_queue('active', 'all', 'priority_desc', 10);

    SET LOCAL TIME ZONE 'Asia/Kolkata';
    v_res_p1 := public.get_admin_user_report_messages(ctx.report_high, 100, NULL, NULL);
    IF (v_res_p1->'messages') IS DISTINCT FROM (v_res->'messages')
       OR (v_res_p1->>'window_start') IS DISTINCT FROM (v_res->>'window_start')
       OR (public.get_admin_user_reports_queue('active', 'all', 'priority_desc', 10)) IS DISTINCT FROM v_res_p2 THEN
        RAISE EXCEPTION 'FAIL: Asia/Kolkata timezone setting altered CLS-02 JSON output';
    END IF;

    SET LOCAL TIME ZONE 'America/New_York';
    v_res_p1 := public.get_admin_user_report_messages(ctx.report_high, 100, NULL, NULL);
    IF (v_res_p1->'messages') IS DISTINCT FROM (v_res->'messages')
       OR (v_res_p1->>'window_start') IS DISTINCT FROM (v_res->>'window_start')
       OR (public.get_admin_user_reports_queue('active', 'all', 'priority_desc', 10)) IS DISTINCT FROM v_res_p2 THEN
        RAISE EXCEPTION 'FAIL: America/New_York timezone setting altered CLS-02 JSON output';
    END IF;
    SET LOCAL TIME ZONE 'UTC';

    -- 6c. Aged report (>30d old): window MUST NOT expand; excludes MSG_TOO_OLD_FOR_AGED and includes MSG_INSIDE_AGED_WINDOW + disclosure
    v_res := public.get_admin_user_report_messages(ctx.report_aged, 100, NULL, NULL);
    IF NOT (v_res->>'report_age_exceeds_30_days')::boolean
       OR NOT (v_res->>'has_messages_outside_lookback')::boolean
       OR (v_res->>'window_disclosure') IS NULL
       OR NOT (v_res::text ~ 'MSG_INSIDE_AGED_WINDOW')
       OR (v_res::text ~ 'MSG_TOO_OLD_FOR_AGED') THEN
        RAISE EXCEPTION 'FAIL: Aged report window/disclosure failed: %', v_res;
    END IF;

    -- 6d. Pagination & bounded `p_limit` (p_limit=500 caps at 100; p_limit=2 pages without gaps/duplicates; out-of-window cursor returns empty)
    v_res := public.get_admin_user_report_messages(ctx.report_high, 500, NULL, NULL);
    IF (v_res->>'limit')::int <> 100 THEN
        RAISE EXCEPTION 'FAIL: p_limit 500 was not clamped to 100';
    END IF;

    v_res_p1 := public.get_admin_user_report_messages(ctx.report_high, 2, NULL, NULL);
    v_res_p2 := public.get_admin_user_report_messages(
        ctx.report_high, 2,
        (v_res_p1->>'next_before_created_at')::timestamptz,
        (v_res_p1->>'next_before_id')::uuid
    );
    IF jsonb_array_length(v_res_p1->'messages') <> 2 OR jsonb_array_length(v_res_p2->'messages') <> 2 THEN
        RAISE EXCEPTION 'FAIL: Expected 2 messages per page, got % and %',
            jsonb_array_length(v_res_p1->'messages'), jsonb_array_length(v_res_p2->'messages');
    END IF;
    FOR v_i IN 0..1 LOOP
        v_seen_ids := array_append(v_seen_ids, v_res_p1->'messages'->v_i->>'id');
        IF (v_res_p2->'messages'->v_i->>'id') = ANY(v_seen_ids) THEN
            RAISE EXCEPTION 'FAIL: Duplicate message ID across keyset pages';
        END IF;
    END LOOP;

    -- Cursor older than window_start returns 0 messages
    v_res := public.get_admin_user_report_messages(ctx.report_high, 50, now() - interval '35 days', gen_random_uuid());
    IF jsonb_array_length(v_res->'messages') <> 0 OR (v_res->>'has_more')::boolean THEN
        RAISE EXCEPTION 'FAIL: Out-of-window cursor returned rows: %', v_res;
    END IF;

    -- -------------------------------------------------------------------------
    -- 7. Lifecycle Transitions, Idempotency, D4 Notifications, Resolved Upper Bound & Appeals
    -- -------------------------------------------------------------------------
    -- Start review (Admin A)
    v_res := public.start_user_report_review(ctx.report_high, gen_random_uuid());
    IF (v_res->>'status') IS DISTINCT FROM 'under_review' THEN
        RAISE EXCEPTION 'FAIL: start_user_report_review failed: %', v_res;
    END IF;

    -- Admin B cannot steal an active under_review report
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_b::text, true);
    BEGIN
        PERFORM public.start_user_report_review(ctx.report_high);
        RAISE EXCEPTION 'FAIL: Admin B started review already claimed by Admin A';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- Back to Admin A: Resolve report with idempotency key
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    DECLARE
        v_idem UUID := gen_random_uuid();
    BEGIN
        v_res := public.resolve_user_report(
            ctx.report_high,
            'resolved_action_taken',
            'Confirmed unsafe location conduct during exchange coordination.',
            v_idem
        );
        v_res_replay := public.resolve_user_report(
            ctx.report_high,
            'resolved_action_taken',
            'Confirmed unsafe location conduct during exchange coordination.',
            v_idem
        );
        IF v_res IS DISTINCT FROM v_res_replay THEN
            RAISE EXCEPTION 'FAIL: Idempotent resolve_user_report replay mismatch';
        END IF;

        -- Reuse idempotency key with different outcome -> IDEMPOTENCY_CONFLICT
        BEGIN
            PERFORM public.resolve_user_report(
                ctx.report_high,
                'resolved_dismissed',
                'Different notes and outcome.',
                v_idem
            );
            RAISE EXCEPTION 'FAIL: Idempotency conflict not raised';
        EXCEPTION WHEN unique_violation THEN NULL;
        END;
    END;

    -- Confirm second admin cannot resolve already-resolved report (different key)
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_b::text, true);
    BEGIN
        PERFORM public.resolve_user_report(ctx.report_high, 'resolved_dismissed', 'Concurrent duplicate resolution.', gen_random_uuid());
        RAISE EXCEPTION 'FAIL: Terminal report resolved twice';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
    END;

    -- Switch back to Admin A and check D6 resolved upper bound:
    -- Insert one message AT resolved_at (included) and one AFTER resolved_at (excluded)
    RESET ROLE;
    SELECT resolved_at INTO v_resolved_ts FROM public.user_reports WHERE id = ctx.report_high;
    INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id, created_at)
    VALUES
        (ctx.conv_1, ctx.user_rep, 'MSG_AT_RESOLVED_BOUNDARY', gen_random_uuid(), v_resolved_ts),
        (ctx.conv_1, ctx.user_tgt, 'MSG_AFTER_RESOLVED_EXCLUDED', gen_random_uuid(), v_resolved_ts + interval '1 microsecond');

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    v_res := public.get_admin_user_report_messages(ctx.report_high, 100, NULL, NULL);
    IF (v_res->>'window_end_source') IS DISTINCT FROM 'resolved_at'
       OR NOT (v_res->>'has_messages_after_window_end')::boolean
       OR NOT (v_res::text ~ 'MSG_AT_RESOLVED_BOUNDARY')
       OR (v_res::text ~ 'MSG_AFTER_RESOLVED_EXCLUDED') THEN
        RAISE EXCEPTION 'FAIL: D6 resolved upper bound failed: %', v_res;
    END IF;

    -- D4 Notification verification: single generic row for reporter, zero private leakage, zero auto-suspension/reputation penalty
    RESET ROLE;
    SELECT count(*) INTO v_cnt FROM public.notification_events WHERE dedup_key = 'user_report_resolved:' || ctx.report_high::text;
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'FAIL: Expected 1 deduplicated notification, found %', v_cnt;
    END IF;

    SELECT * INTO v_notif FROM public.notification_events WHERE dedup_key = 'user_report_resolved:' || ctx.report_high::text;
    IF v_notif.recipient_user_id <> ctx.user_rep
       OR v_notif.event_type <> 'user_report_resolved'
       OR v_notif.body NOT IN ('Status: Action taken.', 'Status: No action taken.')
       OR (v_notif.title || ' ' || v_notif.body || ' ' || v_notif.payload_jsonb::text) ~ 'Confirmed unsafe|secluded alley|Admin|LEX-|SECRET_|evidence' THEN
        RAISE EXCEPTION 'FAIL: Reporter notification leaked details or wrong payload: % / %', v_notif.body, v_notif.payload_jsonb;
    END IF;

    IF EXISTS (SELECT 1 FROM public.platform_users WHERE id = ctx.user_tgt AND account_status <> 'active')
       OR EXISTS (SELECT 1 FROM public.reputation_events WHERE user_id = ctx.user_tgt) THEN
        RAISE EXCEPTION 'FAIL: Report resolution must not auto-suspend target or alter reputation_events';
    END IF;

    -- D4 Fault isolation check: temporary trigger forces notification failure on report_med -> resolution STILL commits!
    CREATE OR REPLACE FUNCTION pg_temp.fail_notif_enqueue()
    RETURNS TRIGGER
    LANGUAGE plpgsql
    AS $tf$
    BEGIN
        RAISE EXCEPTION 'SIMULATED_NOTIFICATION_OUTBOX_FAILURE';
    END;
    $tf$;

    CREATE TRIGGER trg_test_fail_notif
        BEFORE INSERT ON public.notification_events
        FOR EACH ROW
        EXECUTE FUNCTION pg_temp.fail_notif_enqueue();

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    v_res := public.resolve_user_report(
        ctx.report_med,
        'resolved_dismissed',
        'Reviewed context and resolved with no action required.',
        gen_random_uuid()
    );
    IF (v_res->>'status') IS DISTINCT FROM 'resolved_dismissed'
       OR (v_res->>'notification_enqueued')::boolean IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'FAIL: Notification failure should not roll back resolution: %', v_res;
    END IF;

    RESET ROLE;
    DROP TRIGGER trg_test_fail_notif ON public.notification_events;

    -- F-02: query_canceled (57014) & serialization_failure (40001) MUST NOT be swallowed!
    CREATE OR REPLACE FUNCTION pg_temp.fail_notif_canceled()
    RETURNS TRIGGER
    LANGUAGE plpgsql
    AS $tf$
    BEGIN
        RAISE EXCEPTION 'SIMULATED_QUERY_CANCELED' USING ERRCODE = '57014';
    END;
    $tf$;

    CREATE TRIGGER trg_test_fail_notif_57014
        BEFORE INSERT ON public.notification_events
        FOR EACH ROW
        EXECUTE FUNCTION pg_temp.fail_notif_canceled();

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    BEGIN
        PERFORM public.resolve_user_report(
            ctx.report_low,
            'resolved_dismissed',
            'Should abort cleanly on query_canceled rather than committing.',
            gen_random_uuid()
        );
        RAISE EXCEPTION 'FAIL: query_canceled (57014) was swallowed by resolve_user_report';
    EXCEPTION WHEN query_canceled THEN NULL;
    END;

    RESET ROLE;
    DROP TRIGGER trg_test_fail_notif_57014 ON public.notification_events;

    CREATE OR REPLACE FUNCTION pg_temp.fail_notif_serialization()
    RETURNS TRIGGER
    LANGUAGE plpgsql
    AS $tf$
    BEGIN
        RAISE EXCEPTION 'SIMULATED_SERIALIZATION_FAILURE' USING ERRCODE = '40001';
    END;
    $tf$;

    CREATE TRIGGER trg_test_fail_notif_40001
        BEFORE INSERT ON public.notification_events
        FOR EACH ROW
        EXECUTE FUNCTION pg_temp.fail_notif_serialization();

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    BEGIN
        PERFORM public.resolve_user_report(
            ctx.report_low,
            'resolved_dismissed',
            'Should abort cleanly on serialization_failure rather than committing.',
            gen_random_uuid()
        );
        RAISE EXCEPTION 'FAIL: serialization_failure (40001) was swallowed by resolve_user_report';
    EXCEPTION WHEN serialization_failure THEN NULL;
    END;

    RESET ROLE;
    DROP TRIGGER trg_test_fail_notif_40001 ON public.notification_events;

    -- R-03 (#1): deadlock_detected (40P01) MUST NOT be swallowed!
    CREATE OR REPLACE FUNCTION pg_temp.fail_notif_deadlock()
    RETURNS TRIGGER
    LANGUAGE plpgsql
    AS $tf$
    BEGIN
        RAISE EXCEPTION 'SIMULATED_DEADLOCK_DETECTED' USING ERRCODE = '40P01';
    END;
    $tf$;

    CREATE TRIGGER trg_test_fail_notif_40P01
        BEFORE INSERT ON public.notification_events
        FOR EACH ROW
        EXECUTE FUNCTION pg_temp.fail_notif_deadlock();

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    BEGIN
        PERFORM public.resolve_user_report(
            ctx.report_low,
            'resolved_dismissed',
            'Should abort cleanly on deadlock_detected rather than committing.',
            gen_random_uuid()
        );
        RAISE EXCEPTION 'FAIL: deadlock_detected (40P01) was swallowed by resolve_user_report';
    EXCEPTION WHEN deadlock_detected THEN NULL;
    END;

    RESET ROLE;
    DROP TRIGGER trg_test_fail_notif_40P01 ON public.notification_events;

    -- R-03 (#2): Class 53 resource exhaustion (53100 disk_full) MUST NOT be swallowed!
    CREATE OR REPLACE FUNCTION pg_temp.fail_notif_disk_full()
    RETURNS TRIGGER
    LANGUAGE plpgsql
    AS $tf$
    BEGIN
        RAISE EXCEPTION 'SIMULATED_DISK_FULL' USING ERRCODE = '53100';
    END;
    $tf$;

    CREATE TRIGGER trg_test_fail_notif_53100
        BEFORE INSERT ON public.notification_events
        FOR EACH ROW
        EXECUTE FUNCTION pg_temp.fail_notif_disk_full();

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    BEGIN
        PERFORM public.resolve_user_report(
            ctx.report_low,
            'resolved_dismissed',
            'Should abort cleanly on class 53 resource exhaustion rather than committing.',
            gen_random_uuid()
        );
        RAISE EXCEPTION 'FAIL: disk_full (53100) was swallowed by resolve_user_report';
    EXCEPTION WHEN disk_full THEN NULL;
    END;

    RESET ROLE;
    DROP TRIGGER trg_test_fail_notif_53100 ON public.notification_events;

    -- Appeals rejected in resolve_user_report (both as outcome and source status)
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    BEGIN
        PERFORM public.resolve_user_report(ctx.report_low, 'appealed', 'Appeals must be rejected.', gen_random_uuid());
        RAISE EXCEPTION 'FAIL: resolve_user_report accepted appealed outcome';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM public.resolve_user_report(ctx.report_legacy_appealed, 'resolved_dismissed', 'Legacy appealed must stay out of scope.', gen_random_uuid());
        RAISE EXCEPTION 'FAIL: resolve_user_report processed legacy appealed row';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Clean resolution of report_low after clearing simulated faults confirms healthy path
    v_res := public.resolve_user_report(
        ctx.report_low,
        'resolved_action_taken',
        'Resolved cleanly after transient fault simulation cleared.',
        gen_random_uuid()
    );
    IF (v_res->>'status') IS DISTINCT FROM 'resolved_action_taken'
       OR NOT (v_res->>'notification_enqueued')::boolean THEN
        RAISE EXCEPTION 'FAIL: Clean resolve_user_report failed after fault recovery: %', v_res;
    END IF;

    -- -------------------------------------------------------------------------
    -- 8. Audit-Log Completeness, F-01 RLS Matrix & Privacy Verification
    -- -------------------------------------------------------------------------
    RESET ROLE;
    SELECT count(*)
    INTO v_cnt
    FROM public.audit_logs
    WHERE target_table = 'user_reports'
      AND target_id IN (ctx.report_high, ctx.report_med, ctx.report_low, ctx.report_aged)
      AND action IN (
          'user_report.detail_viewed',
          'user_report.messages_inspected',
          'user_report.review_started',
          'user_report.resolved_action_taken',
          'user_report.resolved_dismissed'
      );

    IF v_cnt < 6 THEN
        RAISE EXCEPTION 'FAIL: Incomplete audit_logs coverage (found %)', v_cnt;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.audit_logs
        WHERE target_table = 'user_reports'
          AND target_id = ctx.report_med
          AND action = 'user_report.resolved_dismissed'
          AND metadata_jsonb->>'notification_error_sqlstate' = 'P0001'
    ) THEN
        RAISE EXCEPTION 'FAIL: Expected non-PII notification_error_sqlstate P0001 in audit_logs for report_med';
    END IF;

    SELECT pg_catalog.string_agg(metadata_jsonb::text, ' | ')
    INTO v_audit_meta_text
    FROM public.audit_logs
    WHERE target_table = 'user_reports'
      AND target_id IN (ctx.report_high, ctx.report_med, ctx.report_low, ctx.report_aged);

    IF v_audit_meta_text ~ 'SECRET_DELETED_ABUSE_BODY|MSG_ACTIVE_RECENT|Confirmed unsafe location|Reviewed context|Resolved cleanly|9900010|local\.test'
       OR v_audit_meta_text ~ ctx.auth_admin_a::text THEN
        RAISE EXCEPTION 'FAIL: Audit log metadata leaked message body, notes, or PII: %', v_audit_meta_text;
    END IF;

    -- Seed audit row on Admin A's self-involved report + assigned non-self dispute row for Mod A
    INSERT INTO public.audit_logs (actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb)
    VALUES (ctx.admin_b, 'admin', 'user_report.detail_viewed', 'user_reports', ctx.report_self_admin, jsonb_build_object('report_category', 'other'));

    SELECT allocation_id INTO v_alloc_2 FROM public.conversations WHERE id = ctx.conv_unrelated;
    INSERT INTO public.disputes (allocation_id, opened_by_user_id, reason_code, description, status, assigned_moderator_id)
    VALUES (v_alloc_2, ctx.user_third, 'other', 'Dispute fixture verifying moderator audit access stays intact.', 'under_review', ctx.mod_a)
    RETURNING id INTO v_dispute_2;

    INSERT INTO public.audit_logs (actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb)
    VALUES (ctx.mod_a, 'moderator', 'dispute.claimed', 'disputes', v_dispute_2, jsonb_build_object('allocation_id', v_alloc_2));

    -- F-01 Matrix Check (under SET LOCAL ROLE authenticated):
    -- (a) Admin A + AAL2 sees non-self user_reports audit rows, NEVER self-involved report_self_admin
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    IF (SELECT count(*) FROM public.audit_logs WHERE target_table = 'user_reports' AND target_id IN (ctx.report_high, ctx.report_med, ctx.report_low, ctx.report_aged)) < 6
       OR (SELECT count(*) FROM public.audit_logs WHERE target_table = 'user_reports' AND target_id = ctx.report_self_admin) <> 0 THEN
        RAISE EXCEPTION 'FAIL: F-01 Admin A audit_logs scoping violated';
    END IF;

    -- (a-bis) R-03 (#3): Admin A downgraded to AAL1 sees ZERO user_reports or disputes audit rows
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
    IF (SELECT count(*) FROM public.audit_logs WHERE target_table IN ('user_reports', 'disputes')) <> 0 THEN
        RAISE EXCEPTION 'FAIL: R-03 Admin A + AAL1 read audit_logs rows without MFA';
    END IF;

    -- (b) Admin B + AAL2 CAN see report_self_admin audit row (Admin B is non-self)
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_b::text, true);
    IF (SELECT count(*) FROM public.audit_logs WHERE target_table = 'user_reports' AND target_id = ctx.report_self_admin) <> 1 THEN
        RAISE EXCEPTION 'FAIL: F-01 Admin B should view non-self user_reports audit row';
    END IF;

    -- (c) Moderator A + AAL2 sees ZERO user_reports audit rows, while retaining assigned non-self disputes audit access
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
    IF (SELECT count(*) FROM public.audit_logs WHERE target_table = 'user_reports') <> 0
       OR (SELECT count(*) FROM public.audit_logs WHERE target_table = 'disputes' AND target_id = v_dispute_2) <> 1 THEN
        RAISE EXCEPTION 'FAIL: F-01 Moderator A audit_logs isolation failed';
    END IF;

    -- (d) Ordinary User + AAL2 sees ZERO user_reports or disputes audit rows
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_rep, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_rep::text, true);
    IF (SELECT count(*) FROM public.audit_logs WHERE target_table IN ('user_reports', 'disputes')) <> 0 THEN
        RAISE EXCEPTION 'FAIL: F-01 Ordinary user read audit_logs rows';
    END IF;

    -- (e) Revoked Admin (role = 'user') + AAL2 sees ZERO user_reports audit rows
    RESET ROLE;
    UPDATE public.platform_users SET role = 'user', account_status = 'active' WHERE id = ctx.admin_revoked;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_revoked, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_revoked::text, true);
    IF (SELECT count(*) FROM public.audit_logs WHERE target_table = 'user_reports') <> 0 THEN
        RAISE EXCEPTION 'FAIL: F-01 Revoked admin read user_reports audit_logs rows';
    END IF;

    -- (f) Suspended Admin (role = 'admin', account_status = 'suspended') + AAL2 sees ZERO user_reports audit rows
    RESET ROLE;
    UPDATE public.platform_users SET role = 'admin', account_status = 'suspended' WHERE id = ctx.admin_revoked;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_revoked, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_revoked::text, true);
    IF (SELECT count(*) FROM public.audit_logs WHERE target_table = 'user_reports') <> 0 THEN
        RAISE EXCEPTION 'FAIL: F-01 Suspended admin read user_reports audit_logs rows';
    END IF;

    RAISE NOTICE 'CLS-02 Part 2 SQL Verification PASSED (all D1-D6 security & lifecycle assertions green).';
END $$;

ROLLBACK;
