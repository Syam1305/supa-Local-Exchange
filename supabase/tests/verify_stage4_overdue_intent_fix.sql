-- Verification Script: Overdue Liquidity Intent Validation & Lifecycle Guards
-- Run inside a rolled-back transaction against local Supabase Postgres after applying
-- `20261205072725_fix_overdue_liquidity_intent_validation.sql`.

BEGIN;

-- ============================================================================
-- 1. Verify Security Definition, Search Path & Privilege Hardening
-- ============================================================================
DO $$
DECLARE
    v_bad_fn INT;
    v_anon_exec INT;
BEGIN
    SELECT count(*) INTO v_bad_fn
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'update_my_liquidity_intent'
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );

    IF v_bad_fn <> 0 THEN
        RAISE EXCEPTION 'update_my_liquidity_intent has unsafe SECURITY DEFINER or search_path';
    END IF;

    SELECT count(*) INTO v_anon_exec
    FROM information_schema.routine_privileges
    WHERE routine_schema = 'public'
      AND routine_name = 'update_my_liquidity_intent'
      AND grantee IN ('PUBLIC', 'anon');

    IF v_anon_exec <> 0 THEN
        RAISE EXCEPTION 'update_my_liquidity_intent must not be executable by anon or PUBLIC';
    END IF;
END;
$$;

-- ============================================================================
-- 2. Seed Synthetic Test User (Rolled Back Cleanly)
-- ============================================================================
INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES (
    '99991111-1111-4111-8111-111111111111',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', '+919500000001', now(),
    '{"provider":"phone"}'::jsonb, '{}'::jsonb, now(), now()
)
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_active_id UUID;
    v_overdue_id UUID;
    v_draft_id UUID;
    v_paused_id UUID;
    v_paused_overdue_id UUID;
    v_cancelled_id UUID;
    v_completed_id UUID;
    v_expired_terminal_id UUID;
    v_alloc_id UUID;
    v_res JSONB;
    v_original_until TIMESTAMPTZ;
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', '99991111-1111-4111-8111-111111111111', true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM public.provision_user();
    PERFORM public.update_my_profile('Overdue Tester', 'Bengaluru', 'en', NULL, true, true);

    v_active_id := (public.create_my_liquidity_intent(
        'cash', 'upi', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64,
        3000, pg_catalog.now() + interval '24 hours', 'Active intent', 'active'
    )->>'id')::uuid;

    v_overdue_id := (public.create_my_liquidity_intent(
        'cash', 'upi', 200000, 'Indiranagar, Bengaluru', 12.98, 77.64,
        3000, pg_catalog.now() + interval '24 hours', 'Will become overdue', 'active'
    )->>'id')::uuid;

    v_draft_id := (public.create_my_liquidity_intent(
        'upi', 'cash', 250000, 'Koramangala, Bengaluru', 12.93, 77.63,
        3000, pg_catalog.now() + interval '24 hours', 'Draft intent', 'draft'
    )->>'id')::uuid;

    v_paused_id := (public.create_my_liquidity_intent(
        'cash', 'upi', 250000, 'Jayanagar, Bengaluru', 12.93, 77.58,
        3000, pg_catalog.now() + interval '24 hours', 'Paused valid', 'active'
    )->>'id')::uuid;
    PERFORM public.pause_my_liquidity_intent(v_paused_id, true);

    v_paused_overdue_id := (public.create_my_liquidity_intent(
        'cash', 'upi', 250000, 'Jayanagar, Bengaluru', 12.93, 77.58,
        3000, pg_catalog.now() + interval '24 hours', 'Paused overdue', 'active'
    )->>'id')::uuid;
    PERFORM public.pause_my_liquidity_intent(v_paused_overdue_id, true);

    v_cancelled_id := (public.create_my_liquidity_intent(
        'cash', 'upi', 150000, 'HSR Layout, Bengaluru', 12.91, 77.64,
        3000, pg_catalog.now() + interval '24 hours', 'Cancelled', 'active'
    )->>'id')::uuid;
    PERFORM public.cancel_my_liquidity_intent(v_cancelled_id, 'Test cancel');

    v_completed_id := (public.create_my_liquidity_intent(
        'cash', 'upi', 150000, 'HSR Layout, Bengaluru', 12.91, 77.64,
        3000, pg_catalog.now() + interval '24 hours', 'Completed', 'active'
    )->>'id')::uuid;

    v_expired_terminal_id := (public.create_my_liquidity_intent(
        'cash', 'upi', 150000, 'HSR Layout, Bengaluru', 12.91, 77.64,
        3000, pg_catalog.now() + interval '24 hours', 'Terminal expired', 'active'
    )->>'id')::uuid;

    v_alloc_id := (public.create_my_liquidity_intent(
        'upi', 'cash', 500000, 'Whitefield, Bengaluru', 12.97, 77.75,
        3000, pg_catalog.now() + interval '24 hours', 'Allocated', 'active'
    )->>'id')::uuid;

    RESET ROLE;

    -- Move overdue intents' available_until into the past without running cron sweep,
    -- set completed/expired terminal states, and simulate reserved+completed capacity.
    UPDATE public.liquidity_intents
    SET available_from = pg_catalog.now() - interval '25 hours',
        available_until = pg_catalog.now() - interval '1 minute'
    WHERE id IN (v_overdue_id, v_paused_overdue_id);

    UPDATE public.liquidity_intents
    SET status = 'completed',
        completed_amount_paise = requested_amount_paise
    WHERE id = v_completed_id;

    UPDATE public.liquidity_intents
    SET status = 'expired',
        available_from = pg_catalog.now() - interval '25 hours',
        available_until = pg_catalog.now() - interval '1 hour'
    WHERE id = v_expired_terminal_id;

    UPDATE public.liquidity_intents
    SET reserved_amount_paise = 100000,
        completed_amount_paise = 150000,
        status = 'partially_allocated'
    WHERE id = v_alloc_id;

    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', '99991111-1111-4111-8111-111111111111', true);

    -- Case 1: Updating an intent whose available_until is in the past (no p_available_until)
    BEGIN
        PERFORM public.update_my_liquidity_intent(v_overdue_id, 210000);
        RAISE EXCEPTION 'Case 1 failed: overdue intent update must fail';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%INTENT_EXPIRED%' THEN
            RAISE EXCEPTION 'Case 1 failed: expected INTENT_EXPIRED, got %', SQLERRM;
        END IF;
    END;

    -- Case 2: Extending an already-overdue intent into the future must fail
    BEGIN
        PERFORM public.update_my_liquidity_intent(
            v_overdue_id, NULL, NULL, NULL, NULL, NULL, pg_catalog.now() + interval '12 hours'
        );
        RAISE EXCEPTION 'Case 2 failed: extending overdue intent must fail';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%INTENT_EXPIRED%' THEN
            RAISE EXCEPTION 'Case 2 failed: expected INTENT_EXPIRED, got %', SQLERRM;
        END IF;
    END;

    -- Case 3: Setting a new available_until in the past
    BEGIN
        PERFORM public.update_my_liquidity_intent(
            v_active_id, NULL, NULL, NULL, NULL, NULL, pg_catalog.now() - interval '5 minutes'
        );
        RAISE EXCEPTION 'Case 3 failed: past p_available_until must fail';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%INVALID_AVAILABILITY_WINDOW%' THEN
            RAISE EXCEPTION 'Case 3 failed: expected INVALID_AVAILABILITY_WINDOW, got %', SQLERRM;
        END IF;
    END;

    -- Case 4: Setting available_until exactly equal to current transaction time
    BEGIN
        PERFORM public.update_my_liquidity_intent(
            v_active_id, NULL, NULL, NULL, NULL, NULL, pg_catalog.now()
        );
        RAISE EXCEPTION 'Case 4 failed: p_available_until == now() must fail';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%INVALID_AVAILABILITY_WINDOW%' THEN
            RAISE EXCEPTION 'Case 4 failed: expected INVALID_AVAILABILITY_WINDOW, got %', SQLERRM;
        END IF;
    END;

    -- Case 5: Setting a valid future available_until
    v_res := public.update_my_liquidity_intent(
        v_active_id, NULL, NULL, NULL, NULL, NULL, pg_catalog.now() + interval '48 hours'
    );
    v_original_until := (v_res->>'available_until')::timestamptz;
    IF v_original_until <= pg_catalog.now() THEN
        RAISE EXCEPTION 'Case 5 failed: expected future available_until, got %', v_original_until;
    END IF;

    -- Case 6: Updating a non-expired intent without supplying p_available_until
    v_res := public.update_my_liquidity_intent(
        v_active_id, 350000, NULL, NULL, NULL, NULL, NULL, 'Valid update without new window'
    );
    IF (v_res->>'requested_amount_paise')::bigint <> 350000
       OR (v_res->>'available_until')::timestamptz <> v_original_until THEN
        RAISE EXCEPTION 'Case 6 failed: unexpected payload %', v_res;
    END IF;

    -- Case 7: Editing a draft intent with a valid availability window & activating it
    v_res := public.update_my_liquidity_intent(
        v_draft_id, 275000, NULL, NULL, NULL, NULL, pg_catalog.now() + interval '36 hours', 'Updated draft', false, false
    );
    IF (v_res->>'status') <> 'draft' OR (v_res->>'requested_amount_paise')::bigint <> 275000 THEN
        RAISE EXCEPTION 'Case 7a failed: draft edit should stay draft, got %', v_res;
    END IF;

    v_res := public.update_my_liquidity_intent(
        v_draft_id, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, true
    );
    IF (v_res->>'status') <> 'active' THEN
        RAISE EXCEPTION 'Case 7b failed: draft activation should set active, got %', v_res;
    END IF;

    -- Case 8: Ensuring terminal intents remain immutable (INTENT_IMMUTABLE before INTENT_EXPIRED)
    BEGIN
        PERFORM public.update_my_liquidity_intent(v_cancelled_id, 180000);
        RAISE EXCEPTION 'Case 8a failed: cancelled intent must be immutable';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%INTENT_IMMUTABLE%' THEN
            RAISE EXCEPTION 'Case 8a failed: expected INTENT_IMMUTABLE, got %', SQLERRM;
        END IF;
    END;

    BEGIN
        PERFORM public.update_my_liquidity_intent(v_completed_id, 180000);
        RAISE EXCEPTION 'Case 8b failed: completed intent must be immutable';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%INTENT_IMMUTABLE%' THEN
            RAISE EXCEPTION 'Case 8b failed: expected INTENT_IMMUTABLE, got %', SQLERRM;
        END IF;
    END;

    BEGIN
        PERFORM public.update_my_liquidity_intent(v_expired_terminal_id, 180000);
        RAISE EXCEPTION 'Case 8c failed: expired terminal intent must return INTENT_IMMUTABLE';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%INTENT_IMMUTABLE%' THEN
            RAISE EXCEPTION 'Case 8c failed: expected INTENT_IMMUTABLE, got %', SQLERRM;
        END IF;
    END;

    -- Case 9: Ensuring paused intents are not accidentally reactivated & overdue paused fails
    v_res := public.update_my_liquidity_intent(
        v_paused_id, 280000, NULL, NULL, NULL, NULL, NULL, 'Edited while paused'
    );
    IF (v_res->>'status') <> 'paused' THEN
        RAISE EXCEPTION 'Case 9a failed: paused intent was reactivated to %', v_res->>'status';
    END IF;

    BEGIN
        PERFORM public.update_my_liquidity_intent(v_paused_overdue_id, 280000);
        RAISE EXCEPTION 'Case 9b failed: overdue paused intent must fail with INTENT_EXPIRED';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%INTENT_EXPIRED%' THEN
            RAISE EXCEPTION 'Case 9b failed: expected INTENT_EXPIRED, got %', SQLERRM;
        END IF;
    END;

    -- Case 10: Reserved + completed capacity & locality protections still enforced
    BEGIN
        PERFORM public.update_my_liquidity_intent(v_alloc_id, 240000);
        RAISE EXCEPTION 'Case 10a failed: amount < reserved + completed (250000) must fail';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%AMOUNT_BELOW_ALLOCATED%' THEN
            RAISE EXCEPTION 'Case 10a failed: expected AMOUNT_BELOW_ALLOCATED, got %', SQLERRM;
        END IF;
    END;

    BEGIN
        PERFORM public.update_my_liquidity_intent(v_alloc_id, NULL, 'Bellandur, Bengaluru');
        RAISE EXCEPTION 'Case 10b failed: locality edit while allocated must fail';
    EXCEPTION WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%LOCALITY_LOCKED%' THEN
            RAISE EXCEPTION 'Case 10b failed: expected LOCALITY_LOCKED, got %', SQLERRM;
        END IF;
    END;

    v_res := public.update_my_liquidity_intent(v_alloc_id, 250000);
    IF (v_res->>'status') <> 'fully_allocated'
       OR (v_res->>'remaining_amount_paise')::bigint <> 0 THEN
        RAISE EXCEPTION 'Case 10c failed: setting amount == reserved+completed must set fully_allocated, got %', v_res;
    END IF;

    RESET ROLE;
END;
$$;

ROLLBACK;
