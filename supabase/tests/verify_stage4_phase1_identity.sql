-- Stage 4 Phase 1 Database & RLS Verification Script
-- Run inside a transaction against local Supabase Postgres after applying migrations:
--   supabase db reset (or psql ... -f supabase/tests/verify_stage4_phase1_identity.sql)
-- Uses ROLLBACK at the end so test users leave no residue.

BEGIN;

-- ============================================================================
-- 1. Static Privilege & SECURITY DEFINER Verification
-- ============================================================================
DO $$
DECLARE
    v_bad_fn_count INT;
    v_anon_exec_count INT;
    v_write_grant_count INT;
BEGIN
    SELECT count(*) INTO v_bad_fn_count
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN ('provision_user', 'update_my_profile', '_build_my_identity_payload')
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );

    IF v_bad_fn_count <> 0 THEN
        RAISE EXCEPTION 'Found % Phase 1 functions with unsafe SECURITY DEFINER / search_path', v_bad_fn_count;
    END IF;

    SELECT count(*) INTO v_anon_exec_count
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name IN ('provision_user', 'update_my_profile', '_build_my_identity_payload')
      AND grantee IN ('PUBLIC', 'anon');

    IF v_anon_exec_count <> 0 THEN
        RAISE EXCEPTION 'Found % unexpected anon/PUBLIC EXECUTE privileges on Phase 1 RPCs', v_anon_exec_count;
    END IF;

    SELECT count(*) INTO v_write_grant_count
    FROM information_schema.role_table_grants
    WHERE table_schema = 'public'
      AND table_name IN ('platform_users', 'user_profiles', 'verification_records')
      AND grantee IN ('authenticated', 'anon', 'PUBLIC')
      AND privilege_type IN ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE');

    IF v_write_grant_count <> 0 THEN
        RAISE EXCEPTION 'Unexpected direct write privileges (%) on identity tables', v_write_grant_count;
    END IF;
END;
$$;

-- ============================================================================
-- 2. Functional, Idempotency, Validation & Cross-User Isolation Tests
-- ============================================================================
INSERT INTO auth.users (
    id,
    instance_id,
    aud,
    role,
    phone,
    phone_confirmed_at,
    raw_app_meta_data,
    raw_user_meta_data,
    created_at,
    updated_at
) VALUES
(
    '11111111-1111-4111-8111-111111111111',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    '+919876543210',
    now(),
    '{"provider":"phone"}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
),
(
    '22222222-2222-4222-8222-222222222222',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    '+919111111111',
    now(),
    '{"provider":"phone"}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
)
ON CONFLICT (id) DO NOTHING;

-- Verify anon cannot call provision_user()
DO $$
BEGIN
    SET LOCAL ROLE anon;
    BEGIN
        PERFORM public.provision_user();
        RAISE EXCEPTION 'anon must not execute provision_user()';
    EXCEPTION
        WHEN insufficient_privilege THEN
            NULL; -- Expected
    END;
    RESET ROLE;
END;
$$;

-- Act as User 1: test initial provisioning, update_my_profile, validation, and idempotency
DO $$
DECLARE
    v_p1 JSONB;
    v_p2 JSONB;
    v_updated JSONB;
    v_pu_count INT;
    v_vr_count INT;
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    v_p1 := public.provision_user();
    IF (v_p1->>'public_id') !~ '^LEX-[A-Z2-9]{6}$' THEN
        RAISE EXCEPTION 'Invalid generated public_id: %', v_p1->>'public_id';
    END IF;
    IF (v_p1->>'profile_completed')::boolean <> false THEN
        RAISE EXCEPTION 'Expected profile_completed=false on initial provision';
    END IF;
    IF v_p1 ? 'phone' OR v_p1 ? 'auth_user_id' THEN
        RAISE EXCEPTION 'Sensitive fields must not appear in provision_user payload';
    END IF;

    -- Invalid profile fields must fail
    BEGIN
        PERFORM public.update_my_profile('A', 'Bengaluru', 'en', NULL, true, true);
        RAISE EXCEPTION 'Short display_name should fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.update_my_profile('Call 9876543210', 'Bengaluru', 'en', NULL, true, true);
        RAISE EXCEPTION 'Phone number in display_name should fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.update_my_profile('Aarav S', 'Bengaluru', 'xx', NULL, true, true);
        RAISE EXCEPTION 'Unsupported language should fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.update_my_profile('Aarav S', 'Bengaluru', 'en', NULL, false, true);
        RAISE EXCEPTION 'Missing terms consent should fail';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- Valid profile update succeeds
    v_updated := public.update_my_profile(
        'Aarav Sharma',
        'Bengaluru',
        'en',
        'Available weekdays after 6 PM.',
        true,
        true
    );
    IF (v_updated->>'profile_completed')::boolean <> true
       OR (v_updated->>'display_name') <> 'Aarav Sharma'
       OR (v_updated->>'reliability_tier') <> 'new' THEN
        RAISE EXCEPTION 'Unexpected updated payload: %', v_updated;
    END IF;

    -- Repeated provision_user() does not create duplicates or overwrite profile
    v_p2 := public.provision_user();
    IF (v_p2->>'platform_user_id') <> (v_p1->>'platform_user_id')
       OR (v_p2->>'public_id') <> (v_p1->>'public_id')
       OR (v_p2->>'display_name') <> 'Aarav Sharma'
       OR (v_p2->>'profile_completed')::boolean <> true THEN
        RAISE EXCEPTION 'Repeated provision_user altered user or profile state: % vs %', v_p1, v_p2;
    END IF;

    -- Direct client UPDATE on server-controlled columns must be blocked by grants/RLS
    BEGIN
        UPDATE public.user_profiles
        SET reliability_tier = 'trusted', completed_exchanges_count = 999
        WHERE user_id = (v_p1->>'platform_user_id')::uuid;
        RAISE EXCEPTION 'Direct UPDATE on user_profiles should fail';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    RESET ROLE;

    SELECT count(*) INTO v_pu_count
    FROM public.platform_users
    WHERE auth_user_id = '11111111-1111-4111-8111-111111111111';

    SELECT count(*) INTO v_vr_count
    FROM public.verification_records
    WHERE user_id = (v_p1->>'platform_user_id')::uuid;

    IF v_pu_count <> 1 OR v_vr_count <> 1 THEN
        RAISE EXCEPTION 'Expected 1 platform_user and 1 verification_record, got %, %', v_pu_count, v_vr_count;
    END IF;
END;
$$;

-- Act as User 2: cannot see User 1's direct profile/platform record and has distinct public_id
DO $$
DECLARE
    v_u2 JSONB;
    v_visible_count INT;
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', '22222222-2222-4222-8222-222222222222', true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    v_u2 := public.provision_user();
    IF (v_u2->>'public_id') !~ '^LEX-[A-Z2-9]{6}$' THEN
        RAISE EXCEPTION 'Invalid User 2 public_id';
    END IF;

    SELECT count(*) INTO v_visible_count
    FROM public.user_profiles
    WHERE display_name = 'Aarav Sharma';

    IF v_visible_count <> 0 THEN
        RAISE EXCEPTION 'User 2 must not be able to read User 1 profile directly via RLS';
    END IF;

    RESET ROLE;
END;
$$;

ROLLBACK;
