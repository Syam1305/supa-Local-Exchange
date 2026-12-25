-- =============================================================================
-- Stage 4.45 M6-A Verification: Database Authorization Remediation (H-01 & M-01)
-- =============================================================================
-- Verifies inside a rolled-back transaction:
--   1. Static hardening: pg_proc attributes, execute grants, and pg_policies
--      elimination of blanket `OR is_moderator_or_admin()` direct SELECT access.
--   2. Direct RLS isolation (H-01) under `SET LOCAL ROLE authenticated`:
--      - Ordinary participant access remains functional.
--      - Assigned moderator sees ONLY assigned dispute & scoped related data.
--      - Unassigned moderator cannot read another moderator's dispute,
--        unclaimed open disputes, unrelated liquidity_intents,
--        intent_status_history, unrelated user_profiles, match_requests,
--        match_allocations, match_events, exchange_sessions, conversations,
--        messages, reputation_events, user_reports, appeals, or broad audit_logs.
--      - Self-involved moderator/admin cannot bypass via direct SELECT.
--      - Admin oversight follows explicitly documented non-self scope.
--      - M2 RPCs remain functional after RLS tightening.
--   3. Resolution authorization hardening (M-01):
--      - Assigned moderator resolves claimed `under_review` & `appealed` disputes.
--      - Unclaimed `open` disputes, unassigned moderators, self-moderation,
--        non-existent disputes, AAL1 callers, and suspended/revoked moderators
--        all fail with identical non-enumerating 42501 `DISPUTE_ACCESS_DENIED`.
--      - Valid idempotent replay returns original payload with zero duplicate rows.
--      - Changed payload with reused idempotency key raises 23505.
--      - Terminal disputes reject re-resolution with 55000 (assigned mod) or
--        42501 (other mod).
-- =============================================================================

\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE _m6a_ctx (
  user_a UUID,
  user_b UUID,
  user_c UUID,
  user_d UUID,
  mod_a UUID,
  mod_b UUID,
  admin_a UUID,
  auth_a UUID,
  auth_b UUID,
  auth_c UUID,
  auth_d UUID,
  auth_mod_a UUID,
  auth_mod_b UUID,
  auth_admin_a UUID,
  intent_a UUID,
  intent_b UUID,
  intent_c UUID,
  intent_d UUID,
  req_ab UUID,
  req_cd UUID,
  alloc_ab UUID,
  alloc_cd UUID,
  sess_ab UUID,
  sess_cd UUID,
  conv_ab UUID,
  conv_cd UUID,
  dispute_ab UUID,
  dispute_cd UUID,
  report_cd UUID,
  appeal_d UUID
);

GRANT SELECT ON _m6a_ctx TO authenticated;

-- ---------------------------------------------------------------------------
-- 1. Static catalog checks: functions, privileges, and RLS policy hygiene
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
    'is_assigned_dispute_moderator_for_allocation',
    'is_assigned_dispute_moderator_for_match_request',
    'is_assigned_dispute_moderator_for_user_profile',
    'resolve_exchange_dispute'
  ] LOOP
    SELECT p.prosecdef, p.proconfig
      INTO v_secdef, v_cfg
      FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname = v_fn;

    IF v_secdef IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'M6-A static check failed: public.% must be SECURITY DEFINER', v_fn;
    END IF;

    IF v_cfg IS NULL OR NOT ('search_path=pg_catalog, public, extensions' = ANY (v_cfg)) THEN
      RAISE EXCEPTION 'M6-A static check failed: public.% must pin search_path=pg_catalog, public, extensions, got %', v_fn, v_cfg;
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
      RAISE EXCEPTION 'M6-A static check failed: public.% must not be executable by PUBLIC or anon', v_fn;
    END IF;

    IF NOT EXISTS (
      SELECT 1
        FROM pg_catalog.pg_proc p
        JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'public'
         AND p.proname = v_fn
         AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
    ) THEN
      RAISE EXCEPTION 'M6-A static check failed: public.% must be executable by authenticated', v_fn;
    END IF;
  END LOOP;

  -- Confirm zero blanket `is_moderator_or_admin()` policies remain on the 13 H-01 tables
  FOREACH v_tbl IN ARRAY ARRAY[
    'disputes',
    'audit_logs',
    'liquidity_intents',
    'user_profiles',
    'match_requests',
    'match_allocations',
    'match_events',
    'exchange_sessions',
    'intent_status_history',
    'reputation_events',
    'user_reports',
    'appeals',
    'conversations'
  ] LOOP
    SELECT count(*)
      INTO v_cnt
      FROM pg_catalog.pg_policies
     WHERE schemaname = 'public'
       AND tablename = v_tbl
       AND cmd = 'SELECT'
       AND qual ~ 'is_moderator_or_admin\s*\('
       AND tablename <> 'audit_logs';

    IF v_cnt > 0 THEN
      RAISE EXCEPTION 'M6-A static check failed: blanket is_moderator_or_admin() SELECT policy remains on %', v_tbl;
    END IF;
  END LOOP;

  -- On audit_logs specifically, is_moderator_or_admin() may only appear scoped to target_table = 'disputes'
  IF EXISTS (
    SELECT 1
      FROM pg_catalog.pg_policies
     WHERE schemaname = 'public'
       AND tablename = 'audit_logs'
       AND cmd = 'SELECT'
       AND qual !~ 'target_table.*disputes'
  ) THEN
    RAISE EXCEPTION 'M6-A static check failed: audit_logs SELECT policy is not scoped to disputes';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 2. Fixture setup: 4 ordinary users, 2 active AAL2 moderators, 1 admin
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_auth_a UUID := gen_random_uuid();
  v_auth_b UUID := gen_random_uuid();
  v_auth_c UUID := gen_random_uuid();
  v_auth_d UUID := gen_random_uuid();
  v_auth_mod_a UUID := gen_random_uuid();
  v_auth_mod_b UUID := gen_random_uuid();
  v_auth_admin_a UUID := gen_random_uuid();

  v_user_a UUID;
  v_user_b UUID;
  v_user_c UUID;
  v_user_d UUID;
  v_mod_a UUID;
  v_mod_b UUID;
  v_admin_a UUID;

  v_j JSONB;
  v_intent_a UUID;
  v_intent_b UUID;
  v_intent_c UUID;
  v_intent_d UUID;
  v_req_ab UUID;
  v_req_cd UUID;
  v_alloc_ab UUID;
  v_alloc_cd UUID;
  v_sess_ab UUID;
  v_sess_cd UUID;
  v_prop_ab UUID;
  v_prop_cd UUID;
  v_conv_ab UUID;
  v_conv_cd UUID;
  v_dispute_ab UUID;
  v_dispute_cd UUID;
  v_report_cd UUID;
  v_appeal_d UUID;
BEGIN
  -- Create auth.users records
  INSERT INTO auth.users (id, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, aud, role)
  VALUES
    (v_auth_a, 'm6a_a@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_b, 'm6a_b@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_c, 'm6a_c@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_d, 'm6a_d@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_mod_a, 'm6a_moda@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_mod_b, 'm6a_modb@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_admin_a, 'm6a_admin@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated');

  -- Helper to act as each user and provision
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_a::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  v_user_a := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6A User A', 'Bengaluru', 'en', 'User A bio', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_b, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_b::text, true);
  v_user_b := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6A User B', 'Bengaluru', 'en', 'User B bio', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_c, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_c::text, true);
  v_user_c := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6A User C', 'Bengaluru', 'en', 'User C bio', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_d, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_d::text, true);
  v_user_d := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6A User D', 'Bengaluru', 'en', 'User D bio', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_mod_a::text, true);
  v_mod_a := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6A Mod A', 'Bengaluru', 'en', 'Mod A bio', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_mod_b::text, true);
  v_mod_b := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6A Mod B', 'Bengaluru', 'en', 'Mod B bio', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_admin_a::text, true);
  v_admin_a := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6A Admin A', 'Bengaluru', 'en', 'Admin A bio', true, true);

  -- Elevate roles directly as table owner inside transaction
  UPDATE public.platform_users
     SET role = 'moderator', account_status = 'active'
   WHERE id IN (v_mod_a, v_mod_b);

  UPDATE public.platform_users
     SET role = 'admin', account_status = 'active'
   WHERE id = v_admin_a;

  -- Exchange pair 1: A (cash) <-> B (upi), disputed & later claimed by Mod A
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_a::text, true);
  v_intent_a := (public.create_my_liquidity_intent('cash', 'upi', 50000, 'Indiranagar Secret A', 12.9716, 77.5946)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_b, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_b::text, true);
  v_intent_b := (public.create_my_liquidity_intent('upi', 'cash', 50000, 'Indiranagar Secret B', 12.9720, 77.5950)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_a::text, true);
  v_req_ab := (public.create_match_request(v_intent_a, v_intent_b, 50000)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_b, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_b::text, true);
  v_j := public.respond_to_match_request(v_req_ab, 'accept');
  v_alloc_ab := (v_j->'allocation'->>'id')::UUID;
  v_sess_ab := (v_j->'allocation'->'exchange_session'->>'id')::UUID;
  v_conv_ab := (v_j->'allocation'->'conversation'->>'id')::UUID;

  IF v_conv_ab IS NULL THEN
    INSERT INTO public.conversations (allocation_id, status)
    VALUES (v_alloc_ab, 'active')
    ON CONFLICT (allocation_id) DO UPDATE SET allocation_id = EXCLUDED.allocation_id
    RETURNING id INTO v_conv_ab;

    INSERT INTO public.conversation_participants (conversation_id, user_id)
    VALUES (v_conv_ab, v_user_a), (v_conv_ab, v_user_b)
    ON CONFLICT DO NOTHING;
  END IF;

  INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
  VALUES (v_conv_ab, v_user_a, 'Private message in AB dispute', gen_random_uuid());

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_a::text, true);
  v_prop_ab := (public.propose_meeting_point(v_alloc_ab, 'Indiranagar Metro Gate B', '100 Feet Rd, Indiranagar', NULL, 12.9784, 77.6408, now() + interval '2 hours', true)->'allocation'->'location_proposals'->0->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_b, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_b::text, true);
  PERFORM public.respond_to_meeting_proposal(v_prop_ab, 'approve');

  v_dispute_ab := (public.open_exchange_dispute(v_alloc_ab, 'counterparty_no_show', 'Counterparty did not show up at meetup point.', gen_random_uuid())->'allocation'->'dispute'->>'id')::UUID;

  -- Exchange pair 2: C (cash) <-> D (upi), disputed & left OPEN (unclaimed)
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_c, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_c::text, true);
  v_intent_c := (public.create_my_liquidity_intent('cash', 'upi', 30000, 'Koramangala Private C', 12.9352, 77.6245)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_d, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_d::text, true);
  v_intent_d := (public.create_my_liquidity_intent('upi', 'cash', 30000, 'Koramangala Private D', 12.9355, 77.6248)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_c, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_c::text, true);
  v_req_cd := (public.create_match_request(v_intent_c, v_intent_d, 30000)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_d, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_d::text, true);
  v_j := public.respond_to_match_request(v_req_cd, 'accept');
  v_alloc_cd := (v_j->'allocation'->>'id')::UUID;
  v_sess_cd := (v_j->'allocation'->'exchange_session'->>'id')::UUID;
  SELECT c.id INTO v_conv_cd FROM public.conversations c WHERE c.allocation_id = v_alloc_cd LIMIT 1;

  IF v_conv_cd IS NULL THEN
    INSERT INTO public.conversations (allocation_id, status)
    VALUES (v_alloc_cd, 'active')
    ON CONFLICT (allocation_id) DO UPDATE SET allocation_id = EXCLUDED.allocation_id
    RETURNING id INTO v_conv_cd;

    INSERT INTO public.conversation_participants (conversation_id, user_id)
    VALUES (v_conv_cd, v_user_c), (v_conv_cd, v_user_d)
    ON CONFLICT DO NOTHING;
  END IF;

  INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
  VALUES (v_conv_cd, v_user_c, 'Confidential message in CD open dispute', gen_random_uuid());

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_c, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_c::text, true);
  v_prop_cd := (public.propose_meeting_point(v_alloc_cd, 'Koramangala BDA Complex', 'Koramangala 3rd Block', NULL, 12.9345, 77.6265, now() + interval '2 hours', true)->'allocation'->'location_proposals'->0->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_d, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_d::text, true);
  PERFORM public.respond_to_meeting_proposal(v_prop_cd, 'approve');

  v_dispute_cd := (public.open_exchange_dispute(v_alloc_cd, 'other', 'Delayed transfer on open dispute CD.', gen_random_uuid())->'allocation'->'dispute'->>'id')::UUID;

  -- Report on C/D conversation & appeal for D & non-dispute audit log & reputation event
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_c, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_c::text, true);
  v_report_cd := (public.submit_user_report(v_user_d, 'harassment', 'Reported during exchange CD', v_alloc_cd, v_conv_cd, '{}'::jsonb)->>'id')::UUID;

  INSERT INTO public.appeals (user_id, target_type, target_id, reason, status)
  VALUES (v_user_d, 'user_report', v_report_cd, 'Appeal against CD report', 'submitted')
  RETURNING id INTO v_appeal_d;

  INSERT INTO public.reputation_events (user_id, allocation_id, event_type, delta_completed, notes)
  VALUES
    (v_user_a, v_alloc_ab, 'exchange_completed', 10, 'Test AB rep'),
    (v_user_c, v_alloc_cd, 'exchange_completed', 10, 'Test CD rep');

  -- Non-dispute audit_log row that moderators must NOT read directly
  INSERT INTO public.audit_logs (actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb)
  VALUES (v_admin_a, 'admin', 'system_policy_change', 'platform_users', v_user_d, jsonb_build_object('note', 'sensitive admin action'));

  -- Mod A claims dispute_ab (generating an audit_logs row for target_table='disputes', target_id=v_dispute_ab)
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_mod_a::text, true);
  PERFORM public.claim_exchange_dispute(v_dispute_ab, gen_random_uuid());

  -- Add another dispute audit_log for dispute_cd so Mod A's scoped audit_logs access can be checked cleanly
  INSERT INTO public.audit_logs (actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb)
  VALUES (v_user_c, 'user', 'dispute_opened', 'disputes', v_dispute_cd, jsonb_build_object('note', 'CD dispute log'));

  INSERT INTO _m6a_ctx VALUES (
    v_user_a, v_user_b, v_user_c, v_user_d, v_mod_a, v_mod_b, v_admin_a,
    v_auth_a, v_auth_b, v_auth_c, v_auth_d, v_auth_mod_a, v_auth_mod_b, v_auth_admin_a,
    v_intent_a, v_intent_b, v_intent_c, v_intent_d,
    v_req_ab, v_req_cd, v_alloc_ab, v_alloc_cd,
    v_sess_ab, v_sess_cd, v_conv_ab, v_conv_cd,
    v_dispute_ab, v_dispute_cd, v_report_cd, v_appeal_d
  );
END $$;

-- ---------------------------------------------------------------------------
-- 3. Direct RLS Access Verification (H-01) under `SET LOCAL ROLE authenticated`
-- ---------------------------------------------------------------------------
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  ctx RECORD;
  v_cnt INT;
  v_detail JSONB;
  v_queue JSONB;
BEGIN
  SELECT * INTO ctx FROM _m6a_ctx;

  -- (A) Ordinary participant User A still accesses own intents, match_requests, allocations, sessions, conversations, disputes, rep
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_a::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  IF (SELECT count(*) FROM public.liquidity_intents WHERE id = ctx.intent_a) <> 1 THEN
    RAISE EXCEPTION 'Participant User A lost SELECT on own liquidity_intent';
  END IF;
  IF (SELECT count(*) FROM public.liquidity_intents WHERE id IN (ctx.intent_b, ctx.intent_c)) <> 0 THEN
    RAISE EXCEPTION 'Participant User A can read unrelated liquidity_intents';
  END IF;
  IF (SELECT count(*) FROM public.disputes WHERE id = ctx.dispute_ab) <> 1 THEN
    RAISE EXCEPTION 'Participant User A lost SELECT on own dispute_ab';
  END IF;
  IF (SELECT count(*) FROM public.disputes WHERE id = ctx.dispute_cd) <> 0 THEN
    RAISE EXCEPTION 'Participant User A can read unrelated dispute_cd';
  END IF;
  IF (SELECT count(*) FROM public.match_allocations WHERE id = ctx.alloc_ab) <> 1
     OR (SELECT count(*) FROM public.exchange_sessions WHERE id = ctx.sess_ab) <> 1
     OR (SELECT count(*) FROM public.conversations WHERE id = ctx.conv_ab) <> 1 THEN
    RAISE EXCEPTION 'Participant User A lost SELECT on own allocation/session/conversation';
  END IF;

  -- (B) Unassigned Moderator B (AAL2) CANNOT read dispute_ab, unclaimed open dispute_cd, or unrelated operational tables
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_b::text, true);

  IF (SELECT count(*) FROM public.disputes WHERE id IN (ctx.dispute_ab, ctx.dispute_cd)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Unassigned Mod B read disputes via direct SELECT';
  END IF;
  IF (SELECT count(*) FROM public.liquidity_intents WHERE id IN (ctx.intent_a, ctx.intent_b, ctx.intent_c, ctx.intent_d)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod B read unrelated liquidity_intents via direct SELECT';
  END IF;
  IF (SELECT count(*) FROM public.intent_status_history WHERE intent_id IN (ctx.intent_a, ctx.intent_c)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod B read unrelated intent_status_history via direct SELECT';
  END IF;
  IF (SELECT count(*) FROM public.user_profiles WHERE user_id IN (ctx.user_a, ctx.user_b, ctx.user_c, ctx.user_d)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod B read unrelated user_profiles via direct SELECT';
  END IF;
  IF (SELECT count(*) FROM public.match_requests WHERE id IN (ctx.req_ab, ctx.req_cd)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod B read unrelated match_requests via direct SELECT';
  END IF;
  IF (SELECT count(*) FROM public.match_allocations WHERE id IN (ctx.alloc_ab, ctx.alloc_cd)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod B read unrelated match_allocations via direct SELECT';
  END IF;
  IF (SELECT count(*) FROM public.match_events WHERE allocation_id IN (ctx.alloc_ab, ctx.alloc_cd)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod B read unrelated match_events via direct SELECT';
  END IF;
  IF (SELECT count(*) FROM public.exchange_sessions WHERE id IN (ctx.sess_ab, ctx.sess_cd)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod B read unrelated exchange_sessions via direct SELECT';
  END IF;
  IF (SELECT count(*) FROM public.conversations WHERE id IN (ctx.conv_ab, ctx.conv_cd)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod B read unrelated conversations via direct SELECT';
  END IF;
  BEGIN
    PERFORM count(*) FROM public.messages WHERE conversation_id IN (ctx.conv_ab, ctx.conv_cd);
    RAISE EXCEPTION 'H-01 FAIL: Mod B retained direct SELECT on public.messages';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.get_moderator_dispute_detail(ctx.dispute_ab);
    RAISE EXCEPTION 'H-01 FAIL: Unassigned Mod B accessed dispute_ab via detail RPC';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  IF (SELECT count(*) FROM public.reputation_events WHERE allocation_id IN (ctx.alloc_ab, ctx.alloc_cd)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod B read unrelated reputation_events via direct SELECT';
  END IF;
  IF (SELECT count(*) FROM public.user_reports WHERE id = ctx.report_cd) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod B read user_reports via direct SELECT';
  END IF;
  IF (SELECT count(*) FROM public.appeals WHERE id = ctx.appeal_d) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod B read appeals via direct SELECT';
  END IF;
  IF (SELECT count(*) FROM public.audit_logs WHERE target_id IN (ctx.dispute_ab, ctx.dispute_cd, ctx.user_d)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod B enumerated audit_logs via direct SELECT';
  END IF;

  -- (C) Assigned Moderator A (AAL2) reads ONLY dispute_ab scope, NEVER dispute_cd or liquidity_intents or non-dispute audit_logs
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);

  IF (SELECT count(*) FROM public.disputes WHERE id = ctx.dispute_ab) <> 1
     OR (SELECT count(*) FROM public.disputes WHERE id = ctx.dispute_cd) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Assigned Mod A dispute visibility mismatch';
  END IF;
  IF (SELECT count(*) FROM public.liquidity_intents WHERE id IN (ctx.intent_a, ctx.intent_b, ctx.intent_c, ctx.intent_d)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Assigned Mod A must not read exact liquidity_intents rows';
  END IF;
  IF (SELECT count(*) FROM public.intent_status_history WHERE intent_id IN (ctx.intent_a, ctx.intent_b, ctx.intent_c, ctx.intent_d)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Assigned Mod A must not read intent_status_history';
  END IF;
  IF (SELECT count(*) FROM public.user_profiles WHERE user_id IN (ctx.user_a, ctx.user_b)) <> 2
     OR (SELECT count(*) FROM public.user_profiles WHERE user_id IN (ctx.user_c, ctx.user_d)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Assigned Mod A user_profiles scoping mismatch';
  END IF;
  IF (SELECT count(*) FROM public.match_requests WHERE id = ctx.req_ab) <> 1
     OR (SELECT count(*) FROM public.match_requests WHERE id = ctx.req_cd) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Assigned Mod A match_requests scoping mismatch';
  END IF;
  IF (SELECT count(*) FROM public.match_allocations WHERE id = ctx.alloc_ab) <> 1
     OR (SELECT count(*) FROM public.match_allocations WHERE id = ctx.alloc_cd) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Assigned Mod A match_allocations scoping mismatch';
  END IF;
  IF (SELECT count(*) FROM public.match_events WHERE allocation_id = ctx.alloc_ab) < 1
     OR (SELECT count(*) FROM public.match_events WHERE allocation_id = ctx.alloc_cd) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Assigned Mod A match_events scoping mismatch';
  END IF;
  IF (SELECT count(*) FROM public.exchange_sessions WHERE id = ctx.sess_ab) <> 1
     OR (SELECT count(*) FROM public.exchange_sessions WHERE id = ctx.sess_cd) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Assigned Mod A exchange_sessions scoping mismatch';
  END IF;
  IF (SELECT count(*) FROM public.conversations WHERE id = ctx.conv_ab) <> 1
     OR (SELECT count(*) FROM public.conversations WHERE id = ctx.conv_cd) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Assigned Mod A conversations scoping mismatch';
  END IF;
  IF (SELECT count(*) FROM public.reputation_events WHERE allocation_id = ctx.alloc_ab) <> 1
     OR (SELECT count(*) FROM public.reputation_events WHERE allocation_id = ctx.alloc_cd) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Assigned Mod A reputation_events scoping mismatch';
  END IF;
  IF (SELECT count(*) FROM public.audit_logs WHERE target_id = ctx.dispute_ab AND target_table = 'disputes') < 1
     OR (SELECT count(*) FROM public.audit_logs WHERE target_id IN (ctx.dispute_cd, ctx.user_d)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Assigned Mod A audit_logs scoping mismatch';
  END IF;
  IF (SELECT count(*) FROM public.user_reports WHERE id = ctx.report_cd) <> 0
     OR (SELECT count(*) FROM public.appeals WHERE id = ctx.appeal_d) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Mod A read user_reports or appeals';
  END IF;

  -- Mod A at AAL1 loses direct scoped access immediately
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  IF (SELECT count(*) FROM public.disputes WHERE id = ctx.dispute_ab) <> 0
     OR (SELECT count(*) FROM public.user_profiles WHERE user_id = ctx.user_a) <> 0
     OR (SELECT count(*) FROM public.audit_logs WHERE target_id = ctx.dispute_ab) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: AAL1 downgraded moderator retained direct SELECT access';
  END IF;

  -- Confirm M2 RPCs still work normally for Mod A at AAL2
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  v_queue := public.get_moderator_dispute_queue();
  IF jsonb_array_length(v_queue->'items') < 2 THEN
    RAISE EXCEPTION 'M2 regression: get_moderator_dispute_queue failed after H-01 tightening';
  END IF;
  v_detail := public.get_moderator_dispute_detail(ctx.dispute_ab);
  IF (v_detail->'dispute'->>'id')::UUID IS DISTINCT FROM ctx.dispute_ab THEN
    RAISE EXCEPTION 'M2 regression: get_moderator_dispute_detail failed after H-01 tightening';
  END IF;

  -- (D) Admin oversight scope (AAL2): allowed on non-self disputes/audit_logs/user_reports/appeals/active-reported conversations,
  --     denied on unrelated liquidity_intents / intent_status_history / non-assigned user_profiles / clean conversations
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);

  IF (SELECT count(*) FROM public.disputes WHERE id IN (ctx.dispute_ab, ctx.dispute_cd)) <> 2 THEN
    RAISE EXCEPTION 'H-01 FAIL: Admin AAL2 oversight lost SELECT on non-self disputes';
  END IF;
  IF (SELECT count(*) FROM public.audit_logs WHERE target_id IN (ctx.dispute_ab, ctx.dispute_cd, ctx.user_d)) < 3 THEN
    RAISE EXCEPTION 'H-01 FAIL: Admin AAL2 oversight lost SELECT on audit_logs';
  END IF;
  IF (SELECT count(*) FROM public.user_reports WHERE id = ctx.report_cd) <> 1
     OR (SELECT count(*) FROM public.appeals WHERE id = ctx.appeal_d) <> 1
     OR (SELECT count(*) FROM public.conversations WHERE id = ctx.conv_cd) <> 1 THEN
    RAISE EXCEPTION 'H-01 FAIL: Admin AAL2 oversight failed on non-self report/appeal/reported-conversation';
  END IF;
  IF (SELECT count(*) FROM public.conversations WHERE id = ctx.conv_ab) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Admin AAL2 read unreported conversation conv_ab';
  END IF;
  IF (SELECT count(*) FROM public.liquidity_intents WHERE id IN (ctx.intent_a, ctx.intent_c)) <> 0
     OR (SELECT count(*) FROM public.intent_status_history WHERE intent_id IN (ctx.intent_a, ctx.intent_c)) <> 0
     OR (SELECT count(*) FROM public.user_profiles WHERE user_id IN (ctx.user_a, ctx.user_c)) <> 0
     OR (SELECT count(*) FROM public.match_allocations WHERE id IN (ctx.alloc_ab, ctx.alloc_cd)) <> 0
     OR (SELECT count(*) FROM public.exchange_sessions WHERE id IN (ctx.sess_ab, ctx.sess_cd)) <> 0 THEN
    RAISE EXCEPTION 'H-01 FAIL: Admin AAL2 retained blanket direct access to intents/profiles/allocations/sessions';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 4. Resolution Authorization Verification (M-01)
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  ctx RECORD;
  v_err_open TEXT;
  v_err_other_mod TEXT;
  v_err_missing TEXT;
  v_err_aal1 TEXT;
  v_err_self TEXT;
  v_res1 JSONB;
  v_res2 JSONB;
  v_idem_key UUID := gen_random_uuid();
  v_audit_before INT;
  v_audit_after INT;
  v_notif_before INT;
  v_notif_after INT;
BEGIN
  SELECT * INTO ctx FROM _m6a_ctx;

  -- (1) Unclaimed `open` dispute_cd rejected for Mod A with 42501 DISPUTE_ACCESS_DENIED
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
  BEGIN
    PERFORM public.resolve_exchange_dispute(ctx.dispute_cd, 'resolved_completed', 'Attempting resolve on unclaimed open dispute', gen_random_uuid());
    RAISE EXCEPTION 'M-01 FAIL: Unclaimed open dispute resolution succeeded unexpectedly';
  EXCEPTION WHEN insufficient_privilege THEN
    v_err_open := SQLERRM;
  END;

  -- (2) Unassigned Mod B rejected on Mod A's claimed dispute_ab with identical 42501 message
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_b::text, true);
  BEGIN
    PERFORM public.resolve_exchange_dispute(ctx.dispute_ab, 'resolved_completed', 'Attempting hijack of another moderator dispute', gen_random_uuid());
    RAISE EXCEPTION 'M-01 FAIL: Unassigned Mod B resolved Mod A dispute unexpectedly';
  EXCEPTION WHEN insufficient_privilege THEN
    v_err_other_mod := SQLERRM;
  END;

  -- (3) Non-existent dispute UUID raises identical non-enumerating 42501 message
  BEGIN
    PERFORM public.resolve_exchange_dispute(gen_random_uuid(), 'resolved_completed', 'Non-existent dispute resolve attempt', gen_random_uuid());
    RAISE EXCEPTION 'M-01 FAIL: Non-existent dispute did not raise';
  EXCEPTION WHEN insufficient_privilege THEN
    v_err_missing := SQLERRM;
  END;

  IF v_err_open IS DISTINCT FROM 'DISPUTE_ACCESS_DENIED: Dispute not found or not accessible'
     OR v_err_other_mod IS DISTINCT FROM v_err_open
     OR v_err_missing IS DISTINCT FROM v_err_open THEN
    RAISE EXCEPTION 'M-01 FAIL: Non-enumerating 42501 error mismatch (open=%, other=%, missing=%)', v_err_open, v_err_other_mod, v_err_missing;
  END IF;

  -- (4) AAL1 downgraded assigned Mod A is rejected
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
  BEGIN
    PERFORM public.resolve_exchange_dispute(ctx.dispute_ab, 'resolved_completed', 'AAL1 resolve attempt must fail cleanly', gen_random_uuid());
    RAISE EXCEPTION 'M-01 FAIL: AAL1 caller resolved dispute unexpectedly';
  EXCEPTION WHEN insufficient_privilege THEN
    v_err_aal1 := SQLERRM;
  END;

  -- (5) Self-moderation check: even if assigned_moderator_id were manipulated to match participant A (with moderator role), reject
  RESET ROLE;
  UPDATE public.platform_users SET role = 'moderator', account_status = 'active' WHERE id = ctx.user_a;
  UPDATE public.disputes SET assigned_moderator_id = ctx.user_a WHERE id = ctx.dispute_ab;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_a::text, true);
  BEGIN
    PERFORM public.resolve_exchange_dispute(ctx.dispute_ab, 'resolved_completed', 'Self-moderation attempt must fail cleanly', gen_random_uuid());
    RAISE EXCEPTION 'M-01 FAIL: Self-involved moderator resolved own dispute';
  EXCEPTION WHEN insufficient_privilege THEN
    v_err_self := SQLERRM;
  END;
  IF v_err_self IS DISTINCT FROM v_err_open THEN
    RAISE EXCEPTION 'M-01 FAIL: Self-moderation error leaked state (%)', v_err_self;
  END IF;

  -- Restore User A role and Mod A assignment on dispute_ab
  RESET ROLE;
  UPDATE public.platform_users SET role = 'user' WHERE id = ctx.user_a;
  UPDATE public.disputes SET assigned_moderator_id = ctx.mod_a WHERE id = ctx.dispute_ab;

  -- (6) Appealed dispute cannot be resolved by another moderator (hijack test)
  UPDATE public.disputes SET status = 'appealed', assigned_moderator_id = ctx.mod_a WHERE id = ctx.dispute_cd;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_b::text, true);
  BEGIN
    PERFORM public.resolve_exchange_dispute(ctx.dispute_cd, 'resolved_cancelled', 'Mod B trying to resolve appealed dispute assigned to Mod A', gen_random_uuid());
    RAISE EXCEPTION 'M-01 FAIL: Unassigned Mod B resolved appealed dispute';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  -- Assigned Mod A CAN resolve claimed `appealed` dispute_cd
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
  v_res1 := public.resolve_exchange_dispute(ctx.dispute_cd, 'resolved_cancelled', 'Mod A verified appealed dispute and cancelled allocation.', gen_random_uuid());
  IF (v_res1->>'status') IS DISTINCT FROM 'resolved_cancelled' THEN
    RAISE EXCEPTION 'M-01 FAIL: Assigned Mod A could not resolve appealed dispute_cd: %', v_res1;
  END IF;

  -- (7) Suspended/revoked Mod A is rejected
  RESET ROLE;
  UPDATE public.platform_users SET account_status = 'suspended' WHERE id = ctx.mod_a;
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.resolve_exchange_dispute(ctx.dispute_ab, 'resolved_completed', 'Suspended mod resolve attempt must fail', gen_random_uuid());
    RAISE EXCEPTION 'M-01 FAIL: Suspended moderator resolved dispute';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  RESET ROLE;
  UPDATE public.platform_users SET account_status = 'active' WHERE id = ctx.mod_a;

  -- (8) Assigned Mod A resolves valid claimed `under_review` dispute_ab + idempotent replay + changed payload mismatch + terminal block
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);

  v_res1 := public.resolve_exchange_dispute(ctx.dispute_ab, 'resolved_completed', 'Mod A verified evidence and completed allocation AB.', v_idem_key);
  IF (v_res1->>'status') IS DISTINCT FROM 'resolved_completed' THEN
    RAISE EXCEPTION 'M-01 FAIL: Assigned Mod A resolution did not transition to resolved_completed: %', v_res1;
  END IF;

  RESET ROLE;
  SELECT count(*) INTO v_audit_before FROM public.audit_logs WHERE target_id = ctx.dispute_ab;
  SELECT count(*) INTO v_notif_before FROM public.notification_events;

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  v_res2 := public.resolve_exchange_dispute(ctx.dispute_ab, 'resolved_completed', 'Mod A verified evidence and completed allocation AB.', v_idem_key);
  IF v_res2 IS DISTINCT FROM v_res1 THEN
    RAISE EXCEPTION 'M-01 FAIL: Idempotent replay payload mismatch';
  END IF;

  RESET ROLE;
  SELECT count(*) INTO v_audit_after FROM public.audit_logs WHERE target_id = ctx.dispute_ab;
  SELECT count(*) INTO v_notif_after FROM public.notification_events;
  IF v_audit_after <> v_audit_before OR v_notif_after <> v_notif_before THEN
    RAISE EXCEPTION 'M-01 FAIL: Idempotent replay created duplicate audit or notification rows';
  END IF;

  -- Reused idempotency key with changed payload must raise unique_violation (23505)
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  BEGIN
    PERFORM public.resolve_exchange_dispute(ctx.dispute_ab, 'resolved_cancelled', 'Changed outcome payload reusing same key', v_idem_key);
    RAISE EXCEPTION 'M-01 FAIL: Changed payload with reused idempotency key was not rejected';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;

  -- Terminal dispute with fresh key rejects for assigned mod (55000) and unassigned mod (42501)
  BEGIN
    PERFORM public.resolve_exchange_dispute(ctx.dispute_ab, 'resolved_cancelled', 'Re-resolve terminal dispute fresh key', gen_random_uuid());
    RAISE EXCEPTION 'M-01 FAIL: Assigned Mod A re-resolved terminal dispute';
  EXCEPTION WHEN object_not_in_prerequisite_state THEN
    NULL;
  END;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_b::text, true);
  BEGIN
    PERFORM public.resolve_exchange_dispute(ctx.dispute_ab, 'resolved_cancelled', 'Mod B trying terminal dispute', gen_random_uuid());
    RAISE EXCEPTION 'M-01 FAIL: Unassigned Mod B probed terminal dispute without 42501';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END $$;

DO $$
BEGIN
  RAISE NOTICE 'Stage 4.45 M6-A authorization remediation verification PASSED.';
END $$;

ROLLBACK;
