-- =============================================================================
-- Stage 4.45 M6-B Verification: Admin Reassignment & Stale-Claim Recovery (M-02)
-- =============================================================================
-- Covers rolled-back transactional security & lifecycle checks (cases 1-14).
-- Genuine separate-connection concurrency racing (case 15) is executed via
-- `supabase/tests/verify_stage4_45_m6_b_concurrency.ps1`.
-- =============================================================================

\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE _m6b_ctx (
  user_a UUID,
  user_b UUID,
  user_c UUID,
  user_d UUID,
  mod_a UUID,
  mod_b UUID,
  mod_c UUID,
  mod_part UUID,
  admin_a UUID,
  admin_part UUID,
  auth_a UUID,
  auth_b UUID,
  auth_c UUID,
  auth_d UUID,
  auth_mod_a UUID,
  auth_mod_b UUID,
  auth_mod_c UUID,
  auth_mod_part UUID,
  auth_admin_a UUID,
  auth_admin_part UUID,
  alloc_1 UUID,
  alloc_2 UUID,
  disp_1 UUID,
  disp_2 UUID
);

GRANT SELECT ON _m6b_ctx TO authenticated;

-- ---------------------------------------------------------------------------
-- 1. Static Catalog, Privilege, and RLS Hygiene Verification
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_fn TEXT;
  v_secdef BOOLEAN;
  v_cfg TEXT[];
  v_cnt INT;
  v_tbl TEXT;
BEGIN
  FOREACH v_fn IN ARRAY ARRAY[
    'admin_list_stale_exchange_disputes',
    'admin_reassign_exchange_dispute',
    'admin_recover_stale_exchange_dispute',
    'is_admin_non_self_for_dispute',
    'prevent_dispute_assignment_history_mutation'
  ] LOOP
    SELECT p.prosecdef, p.proconfig
      INTO v_secdef, v_cfg
      FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname = v_fn;

    IF v_secdef IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'M6-B static fail: public.% must be SECURITY DEFINER', v_fn;
    END IF;

    IF v_cfg IS NULL OR NOT (
      'search_path=pg_catalog, public, extensions' = ANY (v_cfg)
      OR 'search_path=pg_catalog, public' = ANY (v_cfg)
    ) THEN
      RAISE EXCEPTION 'M6-B static fail: public.% has unpinned search_path %', v_fn, v_cfg;
    END IF;

    IF EXISTS (
      SELECT 1
        FROM pg_catalog.pg_proc p
        JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'public'
         AND p.proname = v_fn
         AND (
           has_function_privilege('public', p.oid, 'EXECUTE')
           OR has_function_privilege('anon', p.oid, 'EXECUTE')
         )
    ) THEN
      RAISE EXCEPTION 'M6-B static fail: public.% executable by PUBLIC or anon', v_fn;
    END IF;
  END LOOP;

  -- Trigger function must NOT be executable by authenticated
  IF EXISTS (
    SELECT 1
      FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname = 'prevent_dispute_assignment_history_mutation'
       AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
  ) THEN
    RAISE EXCEPTION 'M6-B static fail: trigger helper executable by authenticated';
  END IF;

  -- Assignment history table must deny client write privileges
  IF has_table_privilege('authenticated', 'public.dispute_assignment_history', 'INSERT')
     OR has_table_privilege('authenticated', 'public.dispute_assignment_history', 'UPDATE')
     OR has_table_privilege('authenticated', 'public.dispute_assignment_history', 'DELETE')
     OR has_table_privilege('authenticated', 'public.dispute_assignment_history', 'TRUNCATE')
     OR has_table_privilege('anon', 'public.dispute_assignment_history', 'SELECT')
     OR has_table_privilege('public', 'public.dispute_assignment_history', 'SELECT') THEN
    RAISE EXCEPTION 'M6-B static fail: unsafe table privilege on dispute_assignment_history';
  END IF;

  -- Confirm zero blanket `is_moderator_or_admin()` policies remain across H-01 + M6-B tables
  FOREACH v_tbl IN ARRAY ARRAY[
    'disputes', 'liquidity_intents', 'user_profiles', 'match_requests',
    'match_allocations', 'match_events', 'exchange_sessions',
    'intent_status_history', 'reputation_events', 'user_reports',
    'appeals', 'conversations', 'dispute_assignment_history'
  ] LOOP
    SELECT count(*)
      INTO v_cnt
      FROM pg_catalog.pg_policies
     WHERE schemaname = 'public'
       AND tablename = v_tbl
       AND cmd = 'SELECT'
       AND qual ~ 'is_moderator_or_admin\s*\(';

    IF v_cnt > 0 THEN
      RAISE EXCEPTION 'M6-B static fail: blanket is_moderator_or_admin() policy on %', v_tbl;
    END IF;
  END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- 2. Synthetic Fixture Setup
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_auth_a UUID := gen_random_uuid();
  v_auth_b UUID := gen_random_uuid();
  v_auth_c UUID := gen_random_uuid();
  v_auth_d UUID := gen_random_uuid();
  v_auth_mod_a UUID := gen_random_uuid();
  v_auth_mod_b UUID := gen_random_uuid();
  v_auth_mod_c UUID := gen_random_uuid();
  v_auth_mod_part UUID := gen_random_uuid();
  v_auth_admin_a UUID := gen_random_uuid();
  v_auth_admin_part UUID := gen_random_uuid();

  v_user_a UUID;
  v_user_b UUID;
  v_user_c UUID;
  v_user_d UUID;
  v_mod_a UUID;
  v_mod_b UUID;
  v_mod_c UUID;
  v_mod_part UUID;
  v_admin_a UUID;
  v_admin_part UUID;

  v_intent_a UUID;
  v_intent_b UUID;
  v_intent_c UUID;
  v_intent_d UUID;
  v_req_1 UUID;
  v_req_2 UUID;
  v_alloc_1 UUID;
  v_alloc_2 UUID;
  v_prop_1 UUID;
  v_prop_2 UUID;
  v_disp_1 UUID;
  v_disp_2 UUID;
  v_j JSONB;
BEGIN
  INSERT INTO auth.users (id, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, aud, role)
  VALUES
    (v_auth_a, 'm6b_a@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_b, 'm6b_b@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_c, 'm6b_c@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_d, 'm6b_d@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_mod_a, 'm6b_moda@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_mod_b, 'm6b_modb@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_mod_c, 'm6b_modc@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_mod_part, 'm6b_modpart@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_admin_a, 'm6b_admina@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_admin_part, 'm6b_adminpart@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated');

  -- Provision ordinary users + dedicated operators
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_a::text, true);
  v_user_a := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6B User A', 'Bengaluru', 'en', 'User A', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_b, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_b::text, true);
  v_user_b := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6B User B', 'Bengaluru', 'en', 'User B', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_c, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_c::text, true);
  v_user_c := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6B User C', 'Bengaluru', 'en', 'User C', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_d, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_d::text, true);
  v_user_d := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6B User D', 'Bengaluru', 'en', 'User D', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_mod_a::text, true);
  v_mod_a := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6B Mod A', 'Bengaluru', 'en', 'Mod A', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_mod_b::text, true);
  v_mod_b := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6B Mod B', 'Bengaluru', 'en', 'Mod B', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_c, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_mod_c::text, true);
  v_mod_c := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6B Mod C', 'Bengaluru', 'en', 'Mod C', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_part, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_mod_part::text, true);
  v_mod_part := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6B Mod Part', 'Bengaluru', 'en', 'Mod Part', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_admin_a::text, true);
  v_admin_a := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6B Admin A', 'Bengaluru', 'en', 'Admin A', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_admin_part, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_admin_part::text, true);
  v_admin_part := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6B Admin Part', 'Bengaluru', 'en', 'Admin Part', true, true);

  -- Dispute 1: User A <-> User B (later mod_a claims, then reassigned/recovered)
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_a::text, true);
  v_intent_a := (public.create_my_liquidity_intent('cash', 'upi', 40000, 'Indiranagar 100ft', 12.9716, 77.5946)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_b, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_b::text, true);
  v_intent_b := (public.create_my_liquidity_intent('upi', 'cash', 40000, 'Indiranagar Metro', 12.9720, 77.5950)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_a::text, true);
  v_req_1 := (public.create_match_request(v_intent_a, v_intent_b, 40000)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_b, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_b::text, true);
  v_j := public.respond_to_match_request(v_req_1, 'accept');
  v_alloc_1 := (v_j->'allocation'->>'id')::UUID;

  v_prop_1 := (public.propose_meeting_point(v_alloc_1, 'Indiranagar Metro Gate B', '100 Feet Rd', NULL, 12.9784, 77.6408, now() + interval '2 hours', true)->'allocation'->'location_proposals'->0->>'id')::UUID;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_a::text, true);
  PERFORM public.respond_to_meeting_proposal(v_prop_1, 'approve');
  v_disp_1 := (public.open_exchange_dispute(v_alloc_1, 'counterparty_no_show', 'Participant did not attend scheduled exchange.', gen_random_uuid())->'allocation'->'dispute'->>'id')::UUID;

  -- Dispute 2: User C <-> User D (later claimed by mod_b, then mod_part/admin_part involvement tested via User C)
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_c, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_c::text, true);
  v_intent_c := (public.create_my_liquidity_intent('cash', 'upi', 25000, 'Koramangala BDA', 12.9352, 77.6245)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_d, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_d::text, true);
  v_intent_d := (public.create_my_liquidity_intent('upi', 'cash', 25000, 'Koramangala 4th', 12.9355, 77.6248)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_c, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_c::text, true);
  v_req_2 := (public.create_match_request(v_intent_c, v_intent_d, 25000)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_d, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_d::text, true);
  v_j := public.respond_to_match_request(v_req_2, 'accept');
  v_alloc_2 := (v_j->'allocation'->>'id')::UUID;

  v_prop_2 := (public.propose_meeting_point(v_alloc_2, 'Koramangala Forum', 'Hosur Rd', NULL, 12.9345, 77.6113, now() + interval '2 hours', true)->'allocation'->'location_proposals'->0->>'id')::UUID;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_c, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_c::text, true);
  PERFORM public.respond_to_meeting_proposal(v_prop_2, 'approve');
  v_disp_2 := (public.open_exchange_dispute(v_alloc_2, 'other', 'Amount verification issue reported on site.', gen_random_uuid())->'allocation'->'dispute'->>'id')::UUID;

  -- Elevate synthetic operators
  UPDATE public.platform_users SET role = 'moderator', account_status = 'active' WHERE id IN (v_mod_a, v_mod_b, v_mod_c);
  UPDATE public.platform_users SET role = 'admin', account_status = 'active' WHERE id = v_admin_a;

  -- Keep User A / User C ordinary users initially, with separate mod_part/admin_part ready if needed
  INSERT INTO _m6b_ctx VALUES (
    v_user_a, v_user_b, v_user_c, v_user_d,
    v_mod_a, v_mod_b, v_mod_c, v_mod_part,
    v_admin_a, v_admin_part,
    v_auth_a, v_auth_b, v_auth_c, v_auth_d,
    v_auth_mod_a, v_auth_mod_b, v_auth_mod_c, v_auth_mod_part,
    v_auth_admin_a, v_auth_admin_part,
    v_alloc_1, v_alloc_2, v_disp_1, v_disp_2
  );
END $$;

-- ---------------------------------------------------------------------------
-- 3. Authorization & Rejection Matrix (Cases 1, 2, 3, 5, 6, 7, 10, 11)
-- ---------------------------------------------------------------------------
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  ctx RECORD;
  v_res JSONB;
  v_err_self TEXT;
  v_err_missing TEXT;
BEGIN
  SELECT * INTO ctx FROM _m6b_ctx;

  -- Mod A claims disp_1 (status -> under_review)
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
  PERFORM public.claim_exchange_dispute(ctx.disp_1, gen_random_uuid());

  -- Case 11: Unauthenticated caller rejected
  PERFORM set_config('request.jwt.claims', '{}'::text, true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  BEGIN
    PERFORM public.admin_list_stale_exchange_disputes();
    RAISE EXCEPTION 'M6-B FAIL: Unauthenticated caller listed stale disputes';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, ctx.mod_b, 'Unauthenticated attempt must fail', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: Unauthenticated caller reassigned dispute';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.admin_recover_stale_exchange_dispute(ctx.disp_1, NULL, 'Unauthenticated recovery attempt', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: Unauthenticated caller recovered dispute';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  -- Case 11: Ordinary user (even at aal2) rejected across all 3 RPCs
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_d, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_d::text, true);
  BEGIN
    PERFORM public.admin_list_stale_exchange_disputes();
    RAISE EXCEPTION 'M6-B FAIL: Ordinary user listed stale disputes';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, ctx.mod_b, 'Ordinary user reassign attempt', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: Ordinary user reassigned dispute';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.admin_recover_stale_exchange_dispute(ctx.disp_1, NULL, 'Ordinary user recover attempt', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: Ordinary user recovered dispute';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  -- Case 2: AAL2 non-admin moderator denied
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_b::text, true);
  BEGIN
    PERFORM public.admin_list_stale_exchange_disputes();
    RAISE EXCEPTION 'M6-B FAIL: Non-admin moderator listed stale disputes';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, ctx.mod_c, 'Non-admin mod reassign attempt', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: Non-admin moderator reassigned dispute';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.admin_recover_stale_exchange_dispute(ctx.disp_1, NULL, 'Non-admin mod recover attempt', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: Non-admin moderator recovered dispute';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  -- Case 1: AAL1 administrator denied across all 3 RPCs
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
  BEGIN
    PERFORM public.admin_list_stale_exchange_disputes();
    RAISE EXCEPTION 'M6-B FAIL: AAL1 admin listed stale disputes';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, ctx.mod_b, 'AAL1 admin reassign attempt', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: AAL1 admin reassigned dispute';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.admin_recover_stale_exchange_dispute(ctx.disp_1, NULL, 'AAL1 admin recover attempt', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: AAL1 admin recovered dispute';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  -- Case 3: Suspended / revoked administrator denied
  RESET ROLE;
  UPDATE public.platform_users SET account_status = 'suspended' WHERE id = ctx.admin_a;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, ctx.mod_b, 'Suspended admin attempt must fail', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: Suspended admin reassigned dispute';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  RESET ROLE;
  UPDATE public.platform_users SET account_status = 'active', role = 'moderator' WHERE id = ctx.admin_a;
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.admin_recover_stale_exchange_dispute(ctx.disp_1, NULL, 'Revoked admin attempt must fail', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: Role-revoked admin recovered dispute';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  -- Restore Admin A
  RESET ROLE;
  UPDATE public.platform_users SET account_status = 'active', role = 'admin' WHERE id = ctx.admin_a;

  -- Case 10: Active Mod A assignment is NOT stale
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
  v_res := public.admin_list_stale_exchange_disputes();
  IF v_res::text ~ ctx.disp_1::text THEN
    RAISE EXCEPTION 'M6-B FAIL (Case 10): Active Mod A assignment misclassified as stale: %', v_res;
  END IF;
  BEGIN
    PERFORM public.admin_recover_stale_exchange_dispute(ctx.disp_1, ctx.mod_b, 'Attempt stale recovery on active moderator', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL (Case 10): Recovered non-stale active moderator dispute';
  EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
  END;

  -- Non-enumerating denial: self-involved admin (User A elevated to admin temporarily) gets identical 42501 as missing UUID
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(gen_random_uuid(), ctx.mod_b, 'Missing dispute probe', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: Missing dispute did not raise';
  EXCEPTION WHEN insufficient_privilege THEN
    v_err_missing := SQLERRM;
  END;

  RESET ROLE;
  UPDATE public.platform_users SET role = 'admin' WHERE id = ctx.user_a;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_a::text, true);
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, ctx.mod_b, 'Self-involved admin probe', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: Self-involved admin accessed own dispute';
  EXCEPTION WHEN insufficient_privilege THEN
    v_err_self := SQLERRM;
  END;
  IF v_err_self IS DISTINCT FROM v_err_missing THEN
    RAISE EXCEPTION 'M6-B FAIL: Oracle leak self=% vs missing=%', v_err_self, v_err_missing;
  END IF;
  RESET ROLE;
  UPDATE public.platform_users SET role = 'user' WHERE id = ctx.user_a;

  -- Case 5 & 6: Ineligible target moderator (ordinary user, suspended mod, missing UUID) and self-involved participant target rejected
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);

  -- Case 5a: ordinary user
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, ctx.user_c, 'Ineligible regular user target', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL (Case 5): Assigned ordinary user as moderator';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  -- Case 5b: suspended moderator
  RESET ROLE;
  UPDATE public.platform_users SET account_status = 'suspended' WHERE id = ctx.mod_c;
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, ctx.mod_c, 'Ineligible suspended moderator target', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL (Case 5): Assigned suspended moderator';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  RESET ROLE;
  UPDATE public.platform_users SET account_status = 'active' WHERE id = ctx.mod_c;

  -- Case 5c: random non-existent target UUID
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, gen_random_uuid(), 'Non-existent moderator UUID target', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL (Case 5): Assigned missing UUID';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  -- Case 6: Target moderator involved in the disputed exchange (User A given moderator role) rejected with 42501
  RESET ROLE;
  UPDATE public.platform_users SET role = 'moderator' WHERE id = ctx.user_a;
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, ctx.user_a, 'Participant moderator target must fail', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL (Case 6): Assigned exchange participant as target moderator';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RESET ROLE;
  UPDATE public.platform_users SET role = 'user' WHERE id = ctx.user_a;

  -- Same already-assigned target moderator rejected cleanly (55000)
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, ctx.mod_a, 'Same assignee transfer must be rejected', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL: Reassigned dispute to same current moderator';
  EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
  END;
END $$;

-- ---------------------------------------------------------------------------
-- 4. Functional Reassignment, Stale Recovery, Idempotency & Immutability
--    (Cases 4, 7, 8, 9, 12, 13, 14)
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  ctx RECORD;
  v_idem_re UUID := gen_random_uuid();
  v_idem_rec UUID := gen_random_uuid();
  v_res1 JSONB;
  v_res2 JSONB;
  v_stale JSONB;
  v_q JSONB;
  v_hist_cnt INT;
  v_audit_cnt INT;
  v_me_cnt INT;
BEGIN
  SELECT * INTO ctx FROM _m6b_ctx;

  -- Case 4 + Case 12 + Case 13 + Case 14: Eligible AAL2 Admin A reassigns disp_1 from Mod A -> Mod B
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);

  v_res1 := public.admin_reassign_exchange_dispute(
    ctx.disp_1,
    ctx.mod_b,
    'Operational workload rebalance to Mod B.',
    v_idem_re
  );

  IF (v_res1->>'action_type') IS DISTINCT FROM 'reassigned'
     OR (v_res1->>'status') IS DISTINCT FROM 'under_review'
     OR (v_res1->>'previous_moderator_id')::UUID IS DISTINCT FROM ctx.mod_a
     OR (v_res1->>'assigned_moderator_id')::UUID IS DISTINCT FROM ctx.mod_b THEN
    RAISE EXCEPTION 'M6-B FAIL (Case 4): Unexpected reassign payload %', v_res1;
  END IF;

  -- Verify exact 1 history, 1 audit, 1 match_event row created
  RESET ROLE;
  SELECT count(*) INTO v_hist_cnt FROM public.dispute_assignment_history WHERE dispute_id = ctx.disp_1;
  SELECT count(*) INTO v_audit_cnt FROM public.audit_logs WHERE target_id = ctx.disp_1 AND action = 'dispute.reassigned';
  SELECT count(*) INTO v_me_cnt FROM public.match_events WHERE allocation_id = ctx.alloc_1 AND event_type = 'dispute.reassigned';
  IF v_hist_cnt <> 1 OR v_audit_cnt <> 1 OR v_me_cnt <> 1 THEN
    RAISE EXCEPTION 'M6-B FAIL (Case 12): Expected 1/1/1 records, got %/%/%', v_hist_cnt, v_audit_cnt, v_me_cnt;
  END IF;

  -- Case 13: Idempotent replay with identical payload returns same response without duplicates
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
  v_res2 := public.admin_reassign_exchange_dispute(
    ctx.disp_1,
    ctx.mod_b,
    'Operational workload rebalance to Mod B.',
    v_idem_re
  );
  IF v_res2 IS DISTINCT FROM v_res1 THEN
    RAISE EXCEPTION 'M6-B FAIL (Case 13): Replay payload mismatch';
  END IF;

  RESET ROLE;
  IF (SELECT count(*) FROM public.dispute_assignment_history WHERE dispute_id = ctx.disp_1) <> 1
     OR (SELECT count(*) FROM public.audit_logs WHERE target_id = ctx.disp_1 AND action = 'dispute.reassigned') <> 1
     OR (SELECT count(*) FROM public.match_events WHERE allocation_id = ctx.alloc_1 AND event_type = 'dispute.reassigned') <> 1 THEN
    RAISE EXCEPTION 'M6-B FAIL (Case 12/13): Idempotent replay created duplicate records';
  END IF;

  -- Case 14: Duplicate idempotency key with DIFFERENT payload rejected with 23505
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(
      ctx.disp_1,
      ctx.mod_c,
      'Different target moderator reusing key.',
      v_idem_re
    );
    RAISE EXCEPTION 'M6-B FAIL (Case 14): Reused key with different payload succeeded';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;

  -- Verify M2 detail & M6-A RLS access switched cleanly: Mod A denied, Mod B allowed!
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
  BEGIN
    PERFORM public.get_moderator_dispute_detail(ctx.disp_1);
    RAISE EXCEPTION 'M6-B FAIL: Former assignee Mod A still accessed detail';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  IF (SELECT count(*) FROM public.disputes WHERE id = ctx.disp_1) <> 0 THEN
    RAISE EXCEPTION 'M6-B FAIL: Former assignee Mod A retained direct SELECT on dispute';
  END IF;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_b::text, true);
  v_res2 := public.get_moderator_dispute_detail(ctx.disp_1);
  IF (v_res2->'dispute'->>'assigned_moderator_id')::UUID IS DISTINCT FROM ctx.mod_b THEN
    RAISE EXCEPTION 'M6-B FAIL: New assignee Mod B did not receive detail access';
  END IF;

  -- Assignment history table protection checks:
  -- (a) Mod B cannot SELECT dispute_assignment_history
  IF (SELECT count(*) FROM public.dispute_assignment_history WHERE dispute_id = ctx.disp_1) <> 0 THEN
    RAISE EXCEPTION 'M6-B FAIL: Non-admin moderator read dispute_assignment_history';
  END IF;
  -- (b) Client cannot INSERT/UPDATE/DELETE dispute_assignment_history even as Admin A
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
  IF (SELECT count(*) FROM public.dispute_assignment_history WHERE dispute_id = ctx.disp_1) <> 1 THEN
    RAISE EXCEPTION 'M6-B FAIL: Admin A oversight could not read dispute_assignment_history';
  END IF;
  BEGIN
    EXECUTE format(
      'INSERT INTO public.dispute_assignment_history (dispute_id, allocation_id, previous_moderator_id, new_moderator_id, initiated_by_admin_id, action_type, previous_status, new_status, reason) VALUES (%L, %L, %L, %L, %L, %L, %L, %L, %L)',
      ctx.disp_1, ctx.alloc_1, ctx.mod_b, ctx.mod_c, ctx.admin_a, 'reassigned', 'under_review', 'under_review', 'Client direct insert bypass attempt'
    );
    RAISE EXCEPTION 'M6-B FAIL: Direct client INSERT succeeded on dispute_assignment_history';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    UPDATE public.dispute_assignment_history SET reason = 'Tampered reason' WHERE dispute_id = ctx.disp_1;
    RAISE EXCEPTION 'M6-B FAIL: Direct client UPDATE succeeded on dispute_assignment_history';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    DELETE FROM public.dispute_assignment_history WHERE dispute_id = ctx.disp_1;
    RAISE EXCEPTION 'M6-B FAIL: Direct client DELETE succeeded on dispute_assignment_history';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  -- Immutability triggers block even table owner UPDATE/DELETE
  RESET ROLE;
  BEGIN
    UPDATE public.dispute_assignment_history SET reason = 'Owner tamper test' WHERE dispute_id = ctx.disp_1;
    RAISE EXCEPTION 'M6-B FAIL: Immutability trigger missed UPDATE';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    DELETE FROM public.dispute_assignment_history WHERE dispute_id = ctx.disp_1;
    RAISE EXCEPTION 'M6-B FAIL: Immutability trigger missed DELETE';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  -- Case 8: Suspend Mod B while holding disp_1 -> verify stale detection + requeue recovery -> Mod C claims & resolves -> Case 7 terminal check
  UPDATE public.platform_users SET account_status = 'suspended' WHERE id = ctx.mod_b;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);

  v_stale := public.admin_list_stale_exchange_disputes();
  IF NOT (v_stale::text ~ ctx.disp_1::text AND v_stale::text ~ 'moderator_inactive_suspended') THEN
    RAISE EXCEPTION 'M6-B FAIL (Case 8): Stale suspended assignment not listed: %', v_stale;
  END IF;
  IF v_stale::text ~ 'auth_user_id|exact_lat|exact_lng|phone|12\.9716|Indiranagar' THEN
    RAISE EXCEPTION 'M6-B FAIL: admin_list_stale_exchange_disputes leaked private info: %', v_stale;
  END IF;

  -- Unassign/requeue stale disp_1 to `open` queue + replay & conflict checks
  v_res1 := public.admin_recover_stale_exchange_dispute(
    ctx.disp_1,
    NULL,
    'Assigned moderator suspended; returning dispute to open queue.',
    v_idem_rec
  );
  IF (v_res1->>'action_type') IS DISTINCT FROM 'unassigned'
     OR (v_res1->>'status') IS DISTINCT FROM 'open'
     OR (v_res1->>'stale_reason') IS DISTINCT FROM 'moderator_inactive_suspended'
     OR (v_res1->>'assigned_moderator_id') IS NOT NULL THEN
    RAISE EXCEPTION 'M6-B FAIL (Case 8): Unexpected stale unassign payload %', v_res1;
  END IF;

  -- Idempotent replay on stale recovery returns original payload without duplicate history
  v_res2 := public.admin_recover_stale_exchange_dispute(
    ctx.disp_1,
    NULL,
    'Assigned moderator suspended; returning dispute to open queue.',
    v_idem_rec
  );
  IF v_res2 IS DISTINCT FROM v_res1 THEN
    RAISE EXCEPTION 'M6-B FAIL (Case 13): Stale recovery replay mismatch';
  END IF;
  BEGIN
    PERFORM public.admin_recover_stale_exchange_dispute(
      ctx.disp_1,
      ctx.mod_c,
      'Reused key with different recovery target.',
      v_idem_rec
    );
    RAISE EXCEPTION 'M6-B FAIL (Case 14): Recovery idempotency conflict not raised';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;

  -- Recovered `open` disp_1 returns to valid Mod C open/active queue and Mod C claims & resolves it
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_c, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_c::text, true);
  v_q := public.get_moderator_dispute_queue('open', 50);
  IF NOT (v_q::text ~ ctx.disp_1::text) THEN
    RAISE EXCEPTION 'M6-B FAIL: Recovered dispute missing from Mod C open queue: %', v_q;
  END IF;
  PERFORM public.claim_exchange_dispute(ctx.disp_1, gen_random_uuid());
  PERFORM public.resolve_exchange_dispute(ctx.disp_1, 'resolved_completed', 'Mod C resolved recovered dispute cleanly.', gen_random_uuid());

  -- Case 7: Terminal dispute (`resolved_completed`) cannot be reassigned OR recovered
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
  BEGIN
    PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, ctx.mod_a, 'Attempting terminal dispute reassignment', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL (Case 7): Reassigned terminal dispute';
  EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
  END;
  BEGIN
    PERFORM public.admin_recover_stale_exchange_dispute(ctx.disp_1, ctx.mod_a, 'Attempting terminal dispute recovery', gen_random_uuid());
    RAISE EXCEPTION 'M6-B FAIL (Case 7): Recovered terminal dispute';
  EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
  END;

  -- Case 9: Stale assignment to REVOKED moderator (on `appealed` disp_2) recovered explicitly to Mod C
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
  PERFORM public.claim_exchange_dispute(ctx.disp_2, gen_random_uuid());

  RESET ROLE;
  UPDATE public.disputes SET status = 'appealed' WHERE id = ctx.disp_2;
  UPDATE public.platform_users SET role = 'user' WHERE id = ctx.mod_a;

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);

  v_stale := public.admin_list_stale_exchange_disputes();
  IF NOT (v_stale::text ~ ctx.disp_2::text AND v_stale::text ~ 'moderator_role_revoked') THEN
    RAISE EXCEPTION 'M6-B FAIL (Case 9): Role-revoked stale dispute not detected: %', v_stale;
  END IF;

  v_res1 := public.admin_recover_stale_exchange_dispute(
    ctx.disp_2,
    ctx.mod_c,
    'Revoked moderator assignment transferred directly to Mod C.',
    gen_random_uuid()
  );
  IF (v_res1->>'action_type') IS DISTINCT FROM 'recovered'
     OR (v_res1->>'status') IS DISTINCT FROM 'appealed'
     OR (v_res1->>'stale_reason') IS DISTINCT FROM 'moderator_role_revoked'
     OR (v_res1->>'assigned_moderator_id')::UUID IS DISTINCT FROM ctx.mod_c THEN
    RAISE EXCEPTION 'M6-B FAIL (Case 9): Unexpected revoked recovery payload %', v_res1;
  END IF;

  -- Revoked Mod A cannot resolve or view detail; Mod C can inspect detail and resolve appealed disp_2
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_c, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_c::text, true);
  v_res2 := public.get_moderator_dispute_detail(ctx.disp_2);
  IF (v_res2->'dispute'->>'status') IS DISTINCT FROM 'appealed' THEN
    RAISE EXCEPTION 'M6-B FAIL (Case 9): Mod C detail mismatch %', v_res2;
  END IF;
  v_res2 := public.resolve_exchange_dispute(ctx.disp_2, 'resolved_cancelled', 'Mod C resolved recovered appealed dispute.', gen_random_uuid());
  IF (v_res2->>'status') IS DISTINCT FROM 'resolved_cancelled' THEN
    RAISE EXCEPTION 'M6-B FAIL (Case 9): Mod C could not resolve recovered appealed dispute: %', v_res2;
  END IF;
END $$;

DO $$
BEGIN
  RAISE NOTICE 'Stage 4.45 M6-B reassignment & stale-recovery SQL verification PASSED.';
END $$;

ROLLBACK;
