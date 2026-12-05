-- Stage 4 Phase 6 — Final Security, Grant, Cron & Reputation Verification
-- Run inside a rolled-back transaction against local Supabase Postgres.

BEGIN;

-- 1. Verify RLS enabled across all 25 public tables, zero anon privileges,
--    and zero TRUNCATE/TRIGGER/REFERENCES grants for authenticated/anon/PUBLIC.
DO $$
DECLARE
    v_no_rls INT;
    v_anon_privs INT;
    v_unsafe_privs INT;
    v_bad_secdef INT;
    v_cron_cnt INT;
BEGIN
    SELECT count(*) INTO v_no_rls
    FROM pg_catalog.pg_tables
    WHERE schemaname = 'public'
      AND rowsecurity <> true;
    IF v_no_rls <> 0 THEN
        RAISE EXCEPTION 'Found % public tables with RLS disabled', v_no_rls;
    END IF;

    SELECT count(*) INTO v_anon_privs
    FROM information_schema.table_privileges
    WHERE table_schema = 'public'
      AND grantee IN ('anon', 'PUBLIC');
    IF v_anon_privs <> 0 THEN
        RAISE EXCEPTION 'Found % unexpected table privileges for anon/PUBLIC', v_anon_privs;
    END IF;

    SELECT count(*) INTO v_unsafe_privs
    FROM information_schema.table_privileges
    WHERE table_schema = 'public'
      AND grantee = 'authenticated'
      AND privilege_type IN ('TRUNCATE', 'TRIGGER', 'REFERENCES');
    IF v_unsafe_privs <> 0 THEN
        RAISE EXCEPTION 'Found % unsafe TRUNCATE/TRIGGER/REFERENCES privileges on authenticated', v_unsafe_privs;
    END IF;

    SELECT count(*) INTO v_bad_secdef
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prosecdef = true
      AND (
          p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );
    IF v_bad_secdef <> 0 THEN
        RAISE EXCEPTION 'Found % SECURITY DEFINER functions missing safe search_path', v_bad_secdef;
    END IF;

    SELECT count(*) INTO v_cron_cnt
    FROM cron.job
    WHERE jobname = 'lex_expire_stale_lifecycle_records'
      AND schedule = '* * * * *'
      AND active = true;
    IF v_cron_cnt <> 1 THEN
        RAISE EXCEPTION 'Expected active pg_cron job lex_expire_stale_lifecycle_records, found %', v_cron_cnt;
    END IF;
END;
$$;

-- 2. Verify ordinary cancellation is reputation-neutral while late (`meeting_confirmed`)
--    cancellation records `late_cancellation` + increments `cancelled_allocations_count`.
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
('ffff1111-1111-4111-8111-111111111111','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919300000011',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('ffff2222-2222-4222-8222-222222222222','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919300000012',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_p1 UUID;
    v_p2 UUID;
    v_i1 UUID;
    v_i2 UUID;
    v_mr1 UUID;
    v_mr2 UUID;
    v_a_ordinary UUID;
    v_a_late UUID;
    v_cnt INT;
    v_ev_type TEXT;
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    v_p1 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('P6One', 'Bengaluru', 'en', NULL, true, true);
    v_i1 := (public.create_my_liquidity_intent('cash', 'upi', 400000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    v_p2 := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('P6Two', 'Bengaluru', 'en', NULL, true, true);
    v_i2 := (public.create_my_liquidity_intent('upi', 'cash', 400000, 'Indiranagar, Bengaluru', 12.98, 77.64)->>'id')::uuid;

    -- Ordinary reserved cancellation by P6Two
    v_mr1 := (public.create_match_request(v_i2, v_i1, 150000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_a_ordinary := ((public.respond_to_match_request(v_mr1, 'accept')->'allocation')->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    PERFORM public.cancel_allocation(v_a_ordinary, 'Ordinary change of plan');

    -- Second allocation simulated as `meeting_confirmed` (late cancellation by P6Two)
    v_mr2 := (public.create_match_request(v_i2, v_i1, 150000)->>'id')::uuid;
    PERFORM set_config('request.jwt.claim.sub', 'ffff1111-1111-4111-8111-111111111111', true);
    v_a_late := ((public.respond_to_match_request(v_mr2, 'accept')->'allocation')->>'id')::uuid;

    RESET ROLE;

    SELECT cancelled_allocations_count INTO v_cnt FROM public.user_profiles WHERE user_id = v_p2;
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION 'Expected cancelled_allocations_count = 0 after ordinary cancel, got %', v_cnt;
    END IF;

    UPDATE public.match_allocations SET status = 'meeting_confirmed' WHERE id = v_a_late;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', 'ffff2222-2222-4222-8222-222222222222', true);
    PERFORM public.cancel_allocation(v_a_late, 'Cancelled after meeting confirmed');
    RESET ROLE;

    SELECT cancelled_allocations_count INTO v_cnt FROM public.user_profiles WHERE user_id = v_p2;
    SELECT event_type INTO v_ev_type FROM public.reputation_events WHERE allocation_id = v_a_late;
    IF v_cnt <> 1 OR v_ev_type <> 'late_cancellation' THEN
        RAISE EXCEPTION 'Expected count=1 & late_cancellation, got count=%, type=%', v_cnt, v_ev_type;
    END IF;
END;
$$;

ROLLBACK;
