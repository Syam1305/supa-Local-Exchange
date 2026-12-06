-- Stage 4.17 — Notification Events Least-Privilege UPDATE & RLS Verification
-- Run inside a rolled-back transaction against local Supabase Postgres.

BEGIN;

-- ============================================================================
-- 1. Catalog Grant & Privilege Invariant Checks
-- ============================================================================
DO $$
DECLARE
    v_table_update_cnt INT;
    v_read_at_update_cnt INT;
    v_other_col_update_cnt INT;
    v_select_cnt INT;
    v_sr_priv_cnt INT;
    v_anon_public_cnt INT;
    v_other_table_update_cnt INT;
    v_unsafe_priv_cnt INT;
BEGIN
    -- Verify authenticated does NOT have table-level UPDATE on notification_events
    SELECT count(*) INTO v_table_update_cnt
    FROM information_schema.table_privileges
    WHERE table_schema = 'public'
      AND table_name = 'notification_events'
      AND grantee = 'authenticated'
      AND privilege_type = 'UPDATE';
    IF v_table_update_cnt <> 0 THEN
        RAISE EXCEPTION 'Expected 0 table-level UPDATE grants for authenticated on notification_events, found %', v_table_update_cnt;
    END IF;

    -- Verify authenticated HAS column-level UPDATE on read_at
    SELECT count(*) INTO v_read_at_update_cnt
    FROM information_schema.column_privileges
    WHERE table_schema = 'public'
      AND table_name = 'notification_events'
      AND grantee = 'authenticated'
      AND column_name = 'read_at'
      AND privilege_type = 'UPDATE';
    IF v_read_at_update_cnt <> 1 THEN
        RAISE EXCEPTION 'Expected column-level UPDATE on notification_events.read_at for authenticated, found %', v_read_at_update_cnt;
    END IF;

    -- Verify authenticated has NO column-level UPDATE on any other column
    SELECT count(*) INTO v_other_col_update_cnt
    FROM information_schema.column_privileges
    WHERE table_schema = 'public'
      AND table_name = 'notification_events'
      AND grantee = 'authenticated'
      AND column_name <> 'read_at'
      AND privilege_type = 'UPDATE';
    IF v_other_col_update_cnt <> 0 THEN
        RAISE EXCEPTION 'Found % unexpected column-level UPDATE grants for authenticated on notification_events', v_other_col_update_cnt;
    END IF;

    -- Verify existing authenticated SELECT privilege remains intact
    SELECT count(*) INTO v_select_cnt
    FROM information_schema.table_privileges
    WHERE table_schema = 'public'
      AND table_name = 'notification_events'
      AND grantee = 'authenticated'
      AND privilege_type = 'SELECT';
    IF v_select_cnt <> 1 THEN
        RAISE EXCEPTION 'Expected authenticated SELECT grant on notification_events, found %', v_select_cnt;
    END IF;

    -- Verify service_role privileges remain intact
    SELECT count(*) INTO v_sr_priv_cnt
    FROM information_schema.table_privileges
    WHERE table_schema = 'public'
      AND table_name = 'notification_events'
      AND grantee = 'service_role'
      AND privilege_type IN ('SELECT', 'INSERT', 'UPDATE', 'DELETE');
    IF v_sr_priv_cnt <> 4 THEN
        RAISE EXCEPTION 'Expected full DML privileges for service_role on notification_events, found %/4', v_sr_priv_cnt;
    END IF;

    -- Verify zero anon/PUBLIC privileges across all public tables
    SELECT count(*) INTO v_anon_public_cnt
    FROM information_schema.table_privileges
    WHERE table_schema = 'public'
      AND grantee IN ('anon', 'PUBLIC');
    IF v_anon_public_cnt <> 0 THEN
        RAISE EXCEPTION 'Found % unexpected anon/PUBLIC table privileges in public', v_anon_public_cnt;
    END IF;

    -- Verify no other table gained table-level UPDATE or unsafe privileges for authenticated
    SELECT count(*) INTO v_other_table_update_cnt
    FROM information_schema.table_privileges
    WHERE table_schema = 'public'
      AND grantee = 'authenticated'
      AND privilege_type = 'UPDATE';
    IF v_other_table_update_cnt <> 0 THEN
        RAISE EXCEPTION 'Expected 0 table-level UPDATE privileges for authenticated in public, found %', v_other_table_update_cnt;
    END IF;

    SELECT count(*) INTO v_unsafe_priv_cnt
    FROM information_schema.table_privileges
    WHERE table_schema = 'public'
      AND grantee = 'authenticated'
      AND privilege_type IN ('TRUNCATE', 'TRIGGER', 'REFERENCES');
    IF v_unsafe_priv_cnt <> 0 THEN
        RAISE EXCEPTION 'Found % unsafe TRUNCATE/TRIGGER/REFERENCES grants on authenticated', v_unsafe_priv_cnt;
    END IF;
END;
$$;

-- ============================================================================
-- 2. Runtime Behavioral Enforcement Tests (Two Users + service_role)
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
('eeee1111-1111-4111-8111-111111111111','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919399000011',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('eeee2222-2222-4222-8222-222222222222','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919399000012',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_p1 UUID;
    v_p2 UUID;
    v_notif1_id UUID;
    v_notif2_id UUID;
    v_read_at TIMESTAMPTZ;
    v_title TEXT;
    v_delivery_status TEXT;
    v_row_count INT;
BEGIN
    -- Provision two users cleanly via RPCs
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    v_p1 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('NotifUserOne', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', 'eeee2222-2222-4222-8222-222222222222', true);
    v_p2 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('NotifUserTwo', 'Bengaluru', 'en', NULL, true, true);
    RESET ROLE;

    -- Insert notifications as service_role (backend notification processing)
    SET LOCAL ROLE service_role;
    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb, delivery_status
    ) VALUES (
        v_p1, 'match_request_received', 'New Match', 'Original body', '{"k":"v"}'::jsonb, 'pending'
    )
    RETURNING id INTO v_notif1_id;

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb, delivery_status
    ) VALUES (
        v_p2, 'match_request_received', 'Peer Match', 'Peer body', '{"p":"2"}'::jsonb, 'pending'
    )
    RETURNING id INTO v_notif2_id;

    -- Verify service_role can update backend fields like delivery_status
    UPDATE public.notification_events
    SET delivery_status = 'sent'
    WHERE id = v_notif1_id;
    RESET ROLE;

    -- Switch to User 1 (authenticated)
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'eeee1111-1111-4111-8111-111111111111', true);

    -- Test SELECT own notification works and returns expected values
    SELECT title, delivery_status
    INTO v_title, v_delivery_status
    FROM public.notification_events
    WHERE id = v_notif1_id;
    IF v_title <> 'New Match' OR v_delivery_status <> 'sent' THEN
        RAISE EXCEPTION 'Expected own notification SELECT to return New Match / sent, got % / %', v_title, v_delivery_status;
    END IF;

    -- Test UPDATE (read_at) on own notification succeeds
    UPDATE public.notification_events
    SET read_at = pg_catalog.now()
    WHERE id = v_notif1_id
    RETURNING read_at INTO v_read_at;
    IF v_read_at IS NULL THEN
        RAISE EXCEPTION 'Expected authenticated UPDATE (read_at) on own notification to succeed';
    END IF;

    -- Test authenticated CANNOT update title
    BEGIN
        UPDATE public.notification_events SET title = 'Tampered' WHERE id = v_notif1_id;
        RAISE EXCEPTION 'SECURITY FAILURE: authenticated updated notification_events.title';
    EXCEPTION WHEN insufficient_privilege THEN
        NULL;
    END;

    -- Test authenticated CANNOT update body
    BEGIN
        UPDATE public.notification_events SET body = 'Tampered body' WHERE id = v_notif1_id;
        RAISE EXCEPTION 'SECURITY FAILURE: authenticated updated notification_events.body';
    EXCEPTION WHEN insufficient_privilege THEN
        NULL;
    END;

    -- Test authenticated CANNOT update payload_jsonb
    BEGIN
        UPDATE public.notification_events SET payload_jsonb = '{"tampered":true}'::jsonb WHERE id = v_notif1_id;
        RAISE EXCEPTION 'SECURITY FAILURE: authenticated updated notification_events.payload_jsonb';
    EXCEPTION WHEN insufficient_privilege THEN
        NULL;
    END;

    -- Test authenticated CANNOT update delivery_status
    BEGIN
        UPDATE public.notification_events SET delivery_status = 'failed' WHERE id = v_notif1_id;
        RAISE EXCEPTION 'SECURITY FAILURE: authenticated updated notification_events.delivery_status';
    EXCEPTION WHEN insufficient_privilege THEN
        NULL;
    END;

    -- Test RLS prevents reading User 2's notification
    SELECT count(*) INTO v_row_count
    FROM public.notification_events
    WHERE id = v_notif2_id;
    IF v_row_count <> 0 THEN
        RAISE EXCEPTION 'RLS FAILURE: User 1 was able to SELECT User 2 notification';
    END IF;

    -- Test RLS prevents updating read_at on User 2's notification
    UPDATE public.notification_events
    SET read_at = pg_catalog.now()
    WHERE id = v_notif2_id;
    GET DIAGNOSTICS v_row_count = ROW_COUNT;
    IF v_row_count <> 0 THEN
        RAISE EXCEPTION 'RLS FAILURE: User 1 was able to UPDATE read_at on User 2 notification';
    END IF;

    RESET ROLE;
END;
$$;

ROLLBACK;
