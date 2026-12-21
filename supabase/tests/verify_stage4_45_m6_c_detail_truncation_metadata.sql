-- =============================================================================
-- Stage 4.45 M6-C Verification: Dispute Detail Message Truncation Metadata (M-03)
-- =============================================================================
-- Verifies inside a rolled-back transaction:
--   1. Zero messages -> messages_truncated = false, returned_message_count = 0
--   2. Fewer than 200 messages (5) -> messages_truncated = false, count = 5
--   3. Exactly 200 messages -> messages_truncated = false, count = 200
--   4. More than 200 messages (205) -> messages_truncated = true, count = 200,
--      preserves chronological 1..200 and excludes 201..205
--   5. Unauthorized callers (unassigned mod, AAL1, ordinary user, non-existent)
--      receive identical/fail-closed errors with zero metadata leaked
--   6. Assigned moderator access remains valid + M6-B reassignment transfers
--      truncation-aware detail access cleanly
-- =============================================================================

\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE _m6c_ctx (
  user_a UUID,
  user_b UUID,
  mod_a UUID,
  mod_b UUID,
  admin_a UUID,
  auth_a UUID,
  auth_b UUID,
  auth_mod_a UUID,
  auth_mod_b UUID,
  auth_admin_a UUID,
  alloc_1 UUID,
  conv_1 UUID,
  disp_1 UUID
);

GRANT SELECT ON _m6c_ctx TO authenticated;

DO $$
DECLARE
  v_auth_a UUID := gen_random_uuid();
  v_auth_b UUID := gen_random_uuid();
  v_auth_mod_a UUID := gen_random_uuid();
  v_auth_mod_b UUID := gen_random_uuid();
  v_auth_admin_a UUID := gen_random_uuid();

  v_user_a UUID;
  v_user_b UUID;
  v_mod_a UUID;
  v_mod_b UUID;
  v_admin_a UUID;

  v_i1 UUID; v_i2 UUID; v_r1 UUID; v_alloc UUID; v_prop UUID; v_conv UUID; v_disp UUID;
  v_j JSONB;
BEGIN
  INSERT INTO auth.users (id, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, aud, role)
  VALUES
    (v_auth_a, 'm6c_a@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_b, 'm6c_b@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_mod_a, 'm6c_ma@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_mod_b, 'm6c_mb@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
    (v_auth_admin_a, 'm6c_adm@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated');

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_a::text, true);
  v_user_a := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6C User A', 'Bengaluru', 'en', 'User A', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_b, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_b::text, true);
  v_user_b := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM public.update_my_profile('M6C User B', 'Bengaluru', 'en', 'User B', true, true);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_mod_a::text, true);
  v_mod_a := (public.provision_user()->>'platform_user_id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_mod_b::text, true);
  v_mod_b := (public.provision_user()->>'platform_user_id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_admin_a::text, true);
  v_admin_a := (public.provision_user()->>'platform_user_id')::UUID;

  UPDATE public.platform_users SET role = 'moderator', account_status = 'active' WHERE id IN (v_mod_a, v_mod_b);
  UPDATE public.platform_users SET role = 'admin', account_status = 'active' WHERE id = v_admin_a;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_a::text, true);
  v_i1 := (public.create_my_liquidity_intent('cash', 'upi', 30000, 'Indiranagar', 12.9716, 77.5946)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_b, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_b::text, true);
  v_i2 := (public.create_my_liquidity_intent('upi', 'cash', 30000, 'Indiranagar', 12.9720, 77.5950)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_a::text, true);
  v_r1 := (public.create_match_request(v_i1, v_i2, 30000)->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_b, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_b::text, true);
  v_j := public.respond_to_match_request(v_r1, 'accept');
  v_alloc := (v_j->'allocation'->>'id')::UUID;

  INSERT INTO public.conversations (allocation_id, status)
  VALUES (v_alloc, 'active')
  ON CONFLICT (allocation_id) DO UPDATE SET allocation_id = EXCLUDED.allocation_id
  RETURNING id INTO v_conv;

  INSERT INTO public.conversation_participants (conversation_id, user_id)
  VALUES (v_conv, v_user_a), (v_conv, v_user_b)
  ON CONFLICT DO NOTHING;

  v_prop := (public.propose_meeting_point(v_alloc, 'Gate B', '100ft Rd', NULL, 12.9784, 77.6408, now() + interval '2 hours', true)->'allocation'->'location_proposals'->0->>'id')::UUID;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_a::text, true);
  PERFORM public.respond_to_meeting_proposal(v_prop, 'approve');
  v_disp := (public.open_exchange_dispute(v_alloc, 'counterparty_no_show', 'Participant did not arrive.', gen_random_uuid())->'allocation'->'dispute'->>'id')::UUID;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_auth_mod_a::text, true);
  PERFORM public.claim_exchange_dispute(v_disp, gen_random_uuid());

  INSERT INTO _m6c_ctx VALUES (
    v_user_a, v_user_b, v_mod_a, v_mod_b, v_admin_a,
    v_auth_a, v_auth_b, v_auth_mod_a, v_auth_mod_b, v_auth_admin_a,
    v_alloc, v_conv, v_disp
  );
END $$;

DO $$
DECLARE
  ctx RECORD;
  v_res JSONB;
  v_i INT;
  v_base_ts TIMESTAMPTZ := TIMESTAMPTZ '2026-12-16 01:00:00+00';
  v_err_other TEXT;
  v_err_missing TEXT;
BEGIN
  SELECT * INTO ctx FROM _m6c_ctx;

  -- Case 1: Zero messages -> truncated=false, count=0, limit=200
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
  v_res := public.get_moderator_dispute_detail(ctx.disp_1);
  IF (v_res->>'messages_truncated')::boolean IS DISTINCT FROM false
     OR (v_res->>'messages_limit')::int IS DISTINCT FROM 200
     OR (v_res->>'returned_message_count')::int IS DISTINCT FROM 0
     OR jsonb_array_length(v_res->'messages') <> 0 THEN
    RAISE EXCEPTION 'M6-C FAIL (Case 1 zero messages): %', v_res;
  END IF;

  -- Case 2: Fewer than 200 messages (5) -> truncated=false, count=5
  RESET ROLE;
  FOR v_i IN 1..5 LOOP
    INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id, created_at)
    VALUES (
      ctx.conv_1,
      CASE WHEN v_i % 2 = 1 THEN ctx.user_a ELSE ctx.user_b END,
      'msg-' || lpad(v_i::text, 3, '0'),
      gen_random_uuid(),
      v_base_ts + (v_i || ' seconds')::interval
    );
  END LOOP;

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
  v_res := public.get_moderator_dispute_detail(ctx.disp_1);
  IF (v_res->>'messages_truncated')::boolean IS DISTINCT FROM false
     OR (v_res->>'returned_message_count')::int IS DISTINCT FROM 5
     OR jsonb_array_length(v_res->'messages') <> 5 THEN
    RAISE EXCEPTION 'M6-C FAIL (Case 2 <200 messages): %', v_res;
  END IF;

  -- Case 3: Exactly 200 messages (insert 6..200) -> truncated=false, count=200
  RESET ROLE;
  FOR v_i IN 6..200 LOOP
    INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id, created_at)
    VALUES (
      ctx.conv_1,
      CASE WHEN v_i % 2 = 1 THEN ctx.user_a ELSE ctx.user_b END,
      'msg-' || lpad(v_i::text, 3, '0'),
      gen_random_uuid(),
      v_base_ts + (v_i || ' seconds')::interval
    );
  END LOOP;

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
  v_res := public.get_moderator_dispute_detail(ctx.disp_1);
  IF (v_res->>'messages_truncated')::boolean IS DISTINCT FROM false
     OR (v_res->>'messages_limit')::int IS DISTINCT FROM 200
     OR (v_res->>'returned_message_count')::int IS DISTINCT FROM 200
     OR jsonb_array_length(v_res->'messages') <> 200
     OR (v_res->'messages'->0->>'body_text') IS DISTINCT FROM 'msg-001'
     OR (v_res->'messages'->199->>'body_text') IS DISTINCT FROM 'msg-200' THEN
    RAISE EXCEPTION 'M6-C FAIL (Case 3 ==200 messages): truncated=%, count=%, len=%, first=%, last=%',
      v_res->>'messages_truncated', v_res->>'returned_message_count', jsonb_array_length(v_res->'messages'),
      v_res->'messages'->0->>'body_text', v_res->'messages'->199->>'body_text';
  END IF;

  -- Case 4: More than 200 messages (insert 201..205) -> truncated=true, count=200, len=200, excludes 201..205
  RESET ROLE;
  FOR v_i IN 201..205 LOOP
    INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id, created_at)
    VALUES (
      ctx.conv_1,
      CASE WHEN v_i % 2 = 1 THEN ctx.user_a ELSE ctx.user_b END,
      'msg-' || lpad(v_i::text, 3, '0'),
      gen_random_uuid(),
      v_base_ts + (v_i || ' seconds')::interval
    );
  END LOOP;

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
  v_res := public.get_moderator_dispute_detail(ctx.disp_1);
  IF (v_res->>'messages_truncated')::boolean IS DISTINCT FROM true
     OR (v_res->>'messages_limit')::int IS DISTINCT FROM 200
     OR (v_res->>'returned_message_count')::int IS DISTINCT FROM 200
     OR jsonb_array_length(v_res->'messages') <> 200
     OR (v_res->'messages'->0->>'body_text') IS DISTINCT FROM 'msg-001'
     OR (v_res->'messages'->199->>'body_text') IS DISTINCT FROM 'msg-200'
     OR (v_res::text ~ 'msg-20[1-5]') THEN
    RAISE EXCEPTION 'M6-C FAIL (Case 4 >200 messages): truncated=%, count=%, len=%',
      v_res->>'messages_truncated', v_res->>'returned_message_count', jsonb_array_length(v_res->'messages');
  END IF;

  -- Case 5: Unauthorized callers receive zero metadata and fail identically (anti-oracle)
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_b::text, true);
  BEGIN
    PERFORM public.get_moderator_dispute_detail(ctx.disp_1);
    RAISE EXCEPTION 'M6-C FAIL (Case 5): Unassigned Mod B read detail';
  EXCEPTION WHEN insufficient_privilege THEN
    v_err_other := SQLERRM;
  END;
  BEGIN
    PERFORM public.get_moderator_dispute_detail(gen_random_uuid());
    RAISE EXCEPTION 'M6-C FAIL (Case 5): Random UUID allowed';
  EXCEPTION WHEN insufficient_privilege THEN
    v_err_missing := SQLERRM;
  END;
  IF v_err_other IS DISTINCT FROM v_err_missing THEN
    RAISE EXCEPTION 'M6-C FAIL (Case 5 oracle): % vs %', v_err_other, v_err_missing;
  END IF;

  -- AAL1 denied
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
  BEGIN
    PERFORM public.get_moderator_dispute_detail(ctx.disp_1);
    RAISE EXCEPTION 'M6-C FAIL (Case 5): AAL1 accessed detail';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  -- Case 6 & 7: M6-B admin reassignment cleanly switches truncation-aware detail access to Mod B
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_admin_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_admin_a::text, true);
  PERFORM public.admin_reassign_exchange_dispute(ctx.disp_1, ctx.mod_b, 'Reassigning for truncation check on Mod B', gen_random_uuid());

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_a::text, true);
  BEGIN
    PERFORM public.get_moderator_dispute_detail(ctx.disp_1);
    RAISE EXCEPTION 'M6-C FAIL (Case 7): Old assignee retained detail access';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', ctx.auth_mod_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', ctx.auth_mod_b::text, true);
  v_res := public.get_moderator_dispute_detail(ctx.disp_1);
  IF (v_res->>'messages_truncated')::boolean IS DISTINCT FROM true
     OR (v_res->>'returned_message_count')::int IS DISTINCT FROM 200 THEN
    RAISE EXCEPTION 'M6-C FAIL (Case 6/7): New assignee Mod B did not see expected truncated detail';
  END IF;
END $$;

DO $$
BEGIN
  RAISE NOTICE 'Stage 4.45 M6-C detail message truncation verification PASSED.';
END $$;

ROLLBACK;
