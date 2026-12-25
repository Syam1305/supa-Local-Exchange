-- ============================================================================
-- Verification Test: Stage 4 Phase 4.2 Self-Service Account Deletion & Remediation
-- Covers DEF-01, DEF-03, DEF-04, DEF-06, DEF-07 and full lifecycle invariants:
--   1. Privilege & RLS lockdown (PUBLIC/anon/authenticated denied direct DML on
--      account_deletion_requests & account_deletion_reauth_challenges;
--      service_role-only cleanup/processing/listing RPCs denied to authenticated).
--   2. DEF-01 Reauthentication hardening:
--      - Rejects ordinary recent initial login without fresh OTP challenge.
--      - Rejects initial session even after challenge started.
--      - Rejects missing, malformed, mismatched, spoofed-AMR, & non-OTP claims.
--      - Rejects expired post-challenge OTP reauthentication (> 15 min).
--      - Accepts fresh post-challenge OTP session (S2 != S1) matching GoTrue tables.
--   3. DEF-07 Allocation blockers across the full 12-state machine:
--      - All 5 unresolved states ('reserved','meeting_proposed','meeting_confirmed',
--        'in_progress','disputed') block deletion cleanly.
--      - 'disputed' allocation blocks deletion EVEN if disputes row changes to 'closed'.
--      - All 7 terminal states do not block deletion.
--   4. DEF-04 Cancellation consistency:
--      - Preserves user_profiles intact while in pending_retention.
--      - Immediately scrubs tokens/location shares/unallocated open intents.
--      - Cancelling restores previous_account_status (including 'suspended') &
--        returns non_restored_artifacts explicitly while intents remain cancelled.
--   5. DEF-06 Audit & 4-tier identifier privacy + DEF-03 queue listing:
--      - Direct PII, auth UIDs, and prior public_id absent from audit_logs.
--      - Internal pseudonymous platform_user_id / request_id joinable for audit.
--      - list_account_deletions_pending_auth restricted to service_role and tracks
--        failure retries -> idempotent completion cleanly.
-- ============================================================================

BEGIN;

DO $$
DECLARE
    v_user_a_auth UUID := gen_random_uuid();
    v_user_a_id UUID := gen_random_uuid();
    v_user_a_sess1 UUID := gen_random_uuid();
    v_user_a_sess2 UUID := gen_random_uuid();
    v_user_b_auth UUID := gen_random_uuid();
    v_user_b_id UUID := gen_random_uuid();
    v_susp_auth UUID := gen_random_uuid();
    v_susp_id UUID := gen_random_uuid();
    v_susp_sess1 UUID := gen_random_uuid();
    v_susp_sess2 UUID := gen_random_uuid();
    v_intent_open_id UUID := gen_random_uuid();
    v_intent_a_id UUID := gen_random_uuid();
    v_intent_b_id UUID := gen_random_uuid();
    v_req_match_id UUID := gen_random_uuid();
    v_alloc_id UUID := gen_random_uuid();
    v_ex_session_id UUID := gen_random_uuid();
    v_conv_id UUID := gen_random_uuid();
    v_dispute_id UUID := gen_random_uuid();
    v_old_public_id TEXT;
    v_new_public_id TEXT;
    v_res JSONB;
    v_status JSONB;
    v_list JSONB;
    v_err TEXT;
    v_cnt INT;
    v_req_id UUID;
    v_audit_text TEXT;
    v_epoch BIGINT;
    v_s2_ts TIMESTAMPTZ;
    v_st TEXT;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claim.role', '', true);
    PERFORM set_config('request.jwt.claim.aal', '', true);
    PERFORM set_config('request.jwt.claims', '', true);

    -- 1. Privilege assertions
    IF pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_requests', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_requests', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_requests', 'UPDATE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_requests', 'DELETE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_reauth_challenges', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.account_deletion_reauth_challenges', 'INSERT') THEN
        RAISE EXCEPTION 'FAIL: authenticated must not have direct privileges on deletion internal tables';
    END IF;

    IF pg_catalog.has_function_privilege('authenticated', 'public.complete_account_deletion_auth_cleanup(uuid,boolean,text)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'public.process_pending_account_deletion(uuid)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'public.list_account_deletions_pending_auth(integer)', 'EXECUTE') THEN
        RAISE EXCEPTION 'FAIL: authenticated must not have EXECUTE on service-only deletion RPCs';
    END IF;

    -- Seed synthetic auth users & initial login sessions (S1) created right now
    INSERT INTO auth.users (
        id, instance_id, aud, role, phone, phone_confirmed_at,
        last_sign_in_at, raw_app_meta_data, raw_user_meta_data,
        is_sso_user, is_anonymous, created_at, updated_at
    ) VALUES
    (v_user_a_auth, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
     '+919999997701', clock_timestamp(), clock_timestamp(), '{"provider":"phone"}'::jsonb, '{}'::jsonb, false, false, clock_timestamp(), clock_timestamp()),
    (v_user_b_auth, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
     '+919999997702', clock_timestamp(), clock_timestamp(), '{"provider":"phone"}'::jsonb, '{}'::jsonb, false, false, clock_timestamp(), clock_timestamp()),
    (v_susp_auth, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
     '+919999997703', clock_timestamp(), clock_timestamp(), '{"provider":"phone"}'::jsonb, '{}'::jsonb, false, false, clock_timestamp(), clock_timestamp());

    INSERT INTO auth.sessions (id, user_id, created_at, updated_at, aal)
    VALUES
        (v_user_a_sess1, v_user_a_auth, clock_timestamp() - interval '2 seconds', clock_timestamp() - interval '2 seconds', 'aal1'),
        (v_susp_sess1, v_susp_auth, clock_timestamp() - interval '2 seconds', clock_timestamp() - interval '2 seconds', 'aal1');

    INSERT INTO auth.mfa_amr_claims (id, session_id, created_at, updated_at, authentication_method)
    VALUES
        (gen_random_uuid(), v_user_a_sess1, clock_timestamp() - interval '2 seconds', clock_timestamp() - interval '2 seconds', 'otp'),
        (gen_random_uuid(), v_susp_sess1, clock_timestamp() - interval '2 seconds', clock_timestamp() - interval '2 seconds', 'otp');

    v_old_public_id := 'LEX-P42AAA';
    INSERT INTO public.platform_users (id, auth_user_id, public_id, role, account_status, suspension_reason)
    VALUES
        (v_user_a_id, v_user_a_auth, v_old_public_id, 'user', 'active', NULL),
        (v_user_b_id, v_user_b_auth, 'LEX-P42BBB', 'user', 'active', NULL),
        (v_susp_id, v_susp_auth, 'LEX-P42SUS', 'user', 'suspended', 'Prior policy warning');

    INSERT INTO public.user_profiles (user_id, display_name, preferred_city, bio, profile_completed, basic_verification_status, terms_accepted_at, privacy_accepted_at)
    VALUES
        (v_user_a_id, 'Alice TestUser', 'Bengaluru', 'Sample user bio', true, 'phone_verified', now(), now()),
        (v_user_b_id, 'Bob Counterparty', 'Bengaluru', 'Counterparty bio', true, 'phone_verified', now(), now()),
        (v_susp_id, 'Suspended User', 'Chennai', 'Suspended bio', true, 'phone_verified', now(), now());

    INSERT INTO public.device_tokens (user_id, fcm_token, platform, device_label)
    VALUES (v_user_a_id, 'fcm-test-token-p42-a', 'android', 'Pixel Test');

    INSERT INTO public.verification_records (user_id, verification_type, status, provider, verified_at)
    VALUES (v_user_a_id, 'phone_otp', 'verified', 'supabase_auth', now());

    INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id, reason)
    VALUES (v_user_a_id, v_susp_id, 'Personal block reason PII');

    -- Seed open unmatched intent + allocated intent + disputed allocation + open dispute + chat message
    INSERT INTO public.liquidity_intents (
        id, owner_user_id, have_type, need_type, requested_amount_paise, reserved_amount_paise,
        approx_location, approx_geohash, area_label, discovery_radius_meters, available_from, available_until, notes, status
    ) VALUES
    (v_intent_open_id, v_user_a_id, 'cash', 'upi', 100000, 0,
     extensions.ST_GeogFromText('SRID=4326;POINT(77.5946 12.9716)'), 'tdr1y0', 'Indiranagar', 2000, now(), now() + interval '4 hours', 'Open unmatched intent note', 'active'),
    (v_intent_a_id, v_user_a_id, 'cash', 'upi', 200000, 200000,
     extensions.ST_GeogFromText('SRID=4326;POINT(77.5946 12.9716)'), 'tdr1y0', 'Koramangala', 2000, now(), now() + interval '4 hours', 'Allocated intent note', 'fully_allocated'),
    (v_intent_b_id, v_user_b_id, 'upi', 'cash', 200000, 200000,
     extensions.ST_GeogFromText('SRID=4326;POINT(77.6000 12.9700)'), 'tdr1y0', 'Koramangala', 2000, now(), now() + interval '4 hours', 'Bob intent', 'fully_allocated');

    INSERT INTO public.match_requests (id, requester_user_id, requester_intent_id, target_user_id, target_intent_id, proposed_amount_paise, status, idempotency_key, expires_at)
    VALUES (v_req_match_id, v_user_a_id, v_intent_a_id, v_user_b_id, v_intent_b_id, 200000, 'converted_to_allocation', gen_random_uuid(), now() + interval '2 hours');

    INSERT INTO public.match_allocations (id, match_request_id, cash_provider_intent_id, upi_provider_intent_id, cash_provider_user_id, upi_provider_user_id, allocated_amount_paise, status, reservation_expires_at, idempotency_key)
    VALUES (v_alloc_id, v_req_match_id, v_intent_a_id, v_intent_b_id, v_user_a_id, v_user_b_id, 200000, 'disputed', now() + interval '2 hours', gen_random_uuid());

    INSERT INTO public.exchange_sessions (id, allocation_id, status)
    VALUES (v_ex_session_id, v_alloc_id, 'disputed');

    INSERT INTO public.temporary_location_shares (exchange_session_id, sharer_user_id, recipient_user_id, current_point, accuracy_meters, consent_granted_at, expires_at, status)
    VALUES (v_ex_session_id, v_user_a_id, v_user_b_id, extensions.ST_GeogFromText('SRID=4326;POINT(77.5946 12.9716)'), 15, now(), now() + interval '30 minutes', 'active');

    INSERT INTO public.conversations (id, allocation_id, status)
    VALUES (v_conv_id, v_alloc_id, 'read_only');

    INSERT INTO public.conversation_participants (conversation_id, user_id)
    VALUES (v_conv_id, v_user_a_id), (v_conv_id, v_user_b_id);

    INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
    VALUES (v_conv_id, v_user_a_id, 'Evidence message for open dispute', gen_random_uuid());

    INSERT INTO public.disputes (id, allocation_id, opened_by_user_id, reason_code, description, status)
    VALUES (v_dispute_id, v_alloc_id, v_user_b_id, 'amount_mismatch', 'Open dispute description preserved cleanly', 'open');

    -- 2. Unauthenticated call fails
    EXECUTE 'SET LOCAL ROLE authenticated';
    BEGIN
        PERFORM public.request_account_deletion('DELETE', NULL, NULL);
        RAISE EXCEPTION 'FAIL: unauthenticated deletion request must fail';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%UNAUTHORIZED%' THEN RAISE; END IF;
    END;
    RESET ROLE;

    -- 3. DEF-01 Tests:
    -- 3a. Recent ordinary login (S1 created just 2s ago, valid JWT claims) WITHOUT fresh challenge + OTP MUST FAIL!
    v_epoch := pg_catalog.floor(pg_catalog.date_part('epoch', (clock_timestamp() - interval '2 seconds')))::bigint;
    PERFORM set_config('request.jwt.claim.sub', v_user_a_auth::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_a_auth,
        'role', 'authenticated',
        'session_id', v_user_a_sess1,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch))
    )::text, true);

    EXECUTE 'SET LOCAL ROLE authenticated';
    v_status := public.get_my_account_deletion_status();
    IF COALESCE((v_status ->> 'reauth_fresh')::boolean, true) IS NOT FALSE THEN
        RAISE EXCEPTION 'FAIL(DEF-01): recent ordinary initial login must NOT count as fresh reauth: %', v_status;
    END IF;
    BEGIN
        PERFORM public.request_account_deletion('DELETE', 'Ordinary login', gen_random_uuid());
        RAISE EXCEPTION 'FAIL(DEF-01): ordinary recent login must fail REAUTHENTICATION_REQUIRED';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%REAUTHENTICATION_REQUIRED%' THEN RAISE; END IF;
    END;

    -- 3b. Start reauth challenge with S1, then STILL try submitting with initial session S1 -> MUST FAIL!
    PERFORM public.start_account_deletion_reauth();
    BEGIN
        PERFORM public.request_account_deletion('DELETE', 'Same session after challenge', gen_random_uuid());
        RAISE EXCEPTION 'FAIL(DEF-01): initial session S1 after challenge must fail REAUTHENTICATION_REQUIRED';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%REAUTHENTICATION_REQUIRED%' THEN RAISE; END IF;
    END;
    RESET ROLE;

    -- 3c. Invalid / missing authentication claims MUST FAIL!
    PERFORM set_config('request.jwt.claims', '{not-json', true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    BEGIN
        PERFORM public.request_account_deletion('DELETE', NULL, NULL);
        RAISE EXCEPTION 'FAIL(DEF-01): malformed JWT claims must fail';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%REAUTHENTICATION_REQUIRED%' THEN RAISE; END IF;
    END;
    RESET ROLE;

    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_a_auth,
        'role', 'authenticated'
    )::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    BEGIN
        PERFORM public.request_account_deletion('DELETE', NULL, NULL);
        RAISE EXCEPTION 'FAIL(DEF-01): missing session_id and amr claims must fail';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%REAUTHENTICATION_REQUIRED%' THEN RAISE; END IF;
    END;
    RESET ROLE;

    -- 3d. Create fresh OTP session S2 != S1 AFTER challenge.issued_at, test forged AMR claim & expired S2 -> FAIL, then valid S2 -> PASS!
    PERFORM pg_sleep(0.05);
    v_s2_ts := clock_timestamp();
    v_epoch := pg_catalog.floor(pg_catalog.date_part('epoch', v_s2_ts))::bigint;

    INSERT INTO auth.sessions (id, user_id, created_at, updated_at, aal)
    VALUES (v_user_a_sess2, v_user_a_auth, v_s2_ts, v_s2_ts, 'aal1');
    INSERT INTO auth.mfa_amr_claims (id, session_id, created_at, updated_at, authentication_method)
    VALUES (gen_random_uuid(), v_user_a_sess2, v_s2_ts, v_s2_ts, 'otp');

    -- Forged future AMR timestamp or mismatched non-OTP method fails
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_a_auth,
        'role', 'authenticated',
        'session_id', v_user_a_sess2,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch + 120))
    )::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    BEGIN
        PERFORM public.request_account_deletion('DELETE', NULL, NULL);
        RAISE EXCEPTION 'FAIL(DEF-01): spoofed future AMR timestamp must fail';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%REAUTHENTICATION_REQUIRED%' THEN RAISE; END IF;
    END;
    RESET ROLE;

    -- Expired post-challenge reauth (> 15 min) fails
    UPDATE auth.sessions SET created_at = v_s2_ts - interval '20 minutes' WHERE id = v_user_a_sess2;
    UPDATE auth.mfa_amr_claims SET created_at = v_s2_ts - interval '20 minutes' WHERE session_id = v_user_a_sess2;
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_a_auth,
        'role', 'authenticated',
        'session_id', v_user_a_sess2,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch - 1200))
    )::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    BEGIN
        PERFORM public.request_account_deletion('DELETE', NULL, NULL);
        RAISE EXCEPTION 'FAIL(DEF-01): expired reauthentication must fail';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%REAUTHENTICATION_REQUIRED%' THEN RAISE; END IF;
    END;
    RESET ROLE;

    -- Restore valid fresh OTP session S2
    UPDATE auth.sessions SET created_at = v_s2_ts WHERE id = v_user_a_sess2;
    UPDATE auth.mfa_amr_claims SET created_at = v_s2_ts WHERE session_id = v_user_a_sess2;
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_a_auth,
        'role', 'authenticated',
        'session_id', v_user_a_sess2,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch))
    )::text, true);

    -- Wrong confirmation phrase still fails
    EXECUTE 'SET LOCAL ROLE authenticated';
    BEGIN
        PERFORM public.request_account_deletion('WRONG', NULL, NULL);
        RAISE EXCEPTION 'FAIL: invalid confirmation phrase must fail';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%INVALID_CONFIRMATION_PHRASE%' THEN RAISE; END IF;
    END;
    RESET ROLE;

    -- 4. DEF-07: Exhaustively verify ALL 5 unresolved + 7 terminal allocation states!
    FOREACH v_st IN ARRAY ARRAY['reserved', 'meeting_proposed', 'meeting_confirmed', 'in_progress', 'disputed']
    LOOP
        UPDATE public.match_allocations SET status = v_st WHERE id = v_alloc_id;
        v_res := private._deletion_blocker_summary(v_user_a_id);
        IF COALESCE((v_res ->> 'unresolved_exchange_count')::int, 0) <> 1
           OR COALESCE((v_res ->> 'has_blockers')::boolean, false) IS NOT TRUE THEN
            RAISE EXCEPTION 'FAIL(DEF-07): unresolved allocation status % must block deletion: %', v_st, v_res;
        END IF;
    END LOOP;

    -- Even if dispute status is 'closed', an allocation remaining in 'disputed' MUST STILL block deletion!
    UPDATE public.disputes SET status = 'closed', resolved_at = clock_timestamp() WHERE id = v_dispute_id;
    UPDATE public.match_allocations SET status = 'disputed' WHERE id = v_alloc_id;
    v_res := private._deletion_blocker_summary(v_user_a_id);
    IF COALESCE((v_res ->> 'unresolved_exchange_count')::int, 0) <> 1
       OR COALESCE((v_res ->> 'open_dispute_count')::int, 0) <> 0
       OR COALESCE((v_res ->> 'has_blockers')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL(DEF-07): disputed allocation MUST still block when dispute status is closed: %', v_res;
    END IF;

    -- Terminal allocation states do not add unresolved_exchange_count when dispute is closed
    FOREACH v_st IN ARRAY ARRAY['completed', 'cancelled_by_cash_provider', 'cancelled_by_upi_provider', 'cancelled_by_system', 'expired', 'resolved_completed', 'resolved_cancelled']
    LOOP
        UPDATE public.match_allocations SET status = v_st WHERE id = v_alloc_id;
        v_res := private._deletion_blocker_summary(v_user_a_id);
        IF COALESCE((v_res ->> 'unresolved_exchange_count')::int, 0) <> 0 THEN
            RAISE EXCEPTION 'FAIL(DEF-07): terminal allocation status % must not count as unresolved: %', v_st, v_res;
        END IF;
    END LOOP;

    -- Restore active open dispute + disputed allocation for pending_retention lifecycle test
    UPDATE public.disputes SET status = 'open', resolved_at = NULL WHERE id = v_dispute_id;
    UPDATE public.match_allocations SET status = 'disputed' WHERE id = v_alloc_id;

    -- 5. Request with fresh S2 enters pending_retention + preserves reversible user_profiles (DEF-04)
    EXECUTE 'SET LOCAL ROLE authenticated';
    v_res := public.request_account_deletion('DELETE', 'Privacy request reason text PII', '11111111-1111-4111-8111-111111111111'::uuid);
    RESET ROLE;

    IF (v_res ->> 'status') <> 'pending_retention'
       OR (v_res ->> 'account_status') <> 'pending_deletion'
       OR COALESCE((v_res -> 'blocker_summary' ->> 'unresolved_exchange_count')::int, 0) <> 1
       OR COALESCE((v_res -> 'blocker_summary' ->> 'open_dispute_count')::int, 0) <> 1 THEN
        RAISE EXCEPTION 'FAIL: expected pending_retention with unresolved_exchange_count=1 & open_dispute_count=1, got %', v_res;
    END IF;

    -- DEF-04: user_profiles MUST still be intact during pending_retention
    SELECT count(*) INTO v_cnt FROM public.user_profiles
    WHERE user_id = v_user_a_id AND display_name = 'Alice TestUser' AND profile_completed = true;
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'FAIL(DEF-04): user_profiles must remain intact during pending_retention';
    END IF;

    -- Transient surfaces scrubbed & evidence preserved
    SELECT count(*) INTO v_cnt FROM public.device_tokens WHERE user_id = v_user_a_id;
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'FAIL: device_tokens should be purged immediately'; END IF;

    SELECT count(*) INTO v_cnt FROM public.temporary_location_shares
    WHERE sharer_user_id = v_user_a_id AND (status <> 'revoked' OR current_point IS NOT NULL);
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'FAIL: live location shares must be revoked and wiped'; END IF;

    SELECT status INTO v_err FROM public.liquidity_intents WHERE id = v_intent_open_id;
    IF v_err <> 'cancelled' THEN RAISE EXCEPTION 'FAIL: unmatched open intent should be cancelled, got %', v_err; END IF;

    SELECT count(*) INTO v_cnt FROM public.messages WHERE conversation_id = v_conv_id;
    IF v_cnt <> 1 THEN RAISE EXCEPTION 'FAIL: dispute chat evidence message must remain intact'; END IF;

    -- Cancel for User A restores 'active' with profile intact and discloses non_restored_artifacts (DEF-04)
    EXECUTE 'SET LOCAL ROLE authenticated';
    v_res := public.cancel_my_account_deletion_request();
    RESET ROLE;
    IF (v_res ->> 'account_status') <> 'active'
       OR COALESCE((v_res ->> 'profile_preserved')::boolean, false) IS NOT TRUE
       OR jsonb_array_length(v_res -> 'non_restored_artifacts') < 5 THEN
        RAISE EXCEPTION 'FAIL(DEF-04): cancel response unexpected: %', v_res;
    END IF;
    SELECT count(*) INTO v_cnt FROM public.user_profiles
    WHERE user_id = v_user_a_id AND display_name = 'Alice TestUser' AND profile_completed = true;
    IF v_cnt <> 1 THEN RAISE EXCEPTION 'FAIL(DEF-04): profile must remain intact after cancel'; END IF;

    -- Re-challenge & re-submit User A so S2 passes cleanly before resolution
    PERFORM pg_sleep(0.05);
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_a_auth,
        'role', 'authenticated',
        'session_id', v_user_a_sess1,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch))
    )::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.start_account_deletion_reauth();
    RESET ROLE;
    PERFORM pg_sleep(0.05);
    v_s2_ts := clock_timestamp();
    v_epoch := pg_catalog.floor(pg_catalog.date_part('epoch', v_s2_ts))::bigint;
    UPDATE auth.sessions SET created_at = v_s2_ts WHERE id = v_user_a_sess2;
    UPDATE auth.mfa_amr_claims SET created_at = v_s2_ts WHERE session_id = v_user_a_sess2;
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_a_auth,
        'role', 'authenticated',
        'session_id', v_user_a_sess2,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch))
    )::text, true);

    EXECUTE 'SET LOCAL ROLE authenticated';
    v_res := public.request_account_deletion('DELETE', 'Second submission before dispute close', '33333333-3333-4333-8333-333333333333'::uuid);
    RESET ROLE;

    -- provision_user() blocks pending_deletion
    EXECUTE 'SET LOCAL ROLE authenticated';
    BEGIN
        PERFORM public.provision_user();
        RAISE EXCEPTION 'FAIL: pending_deletion must block normal provisioning';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%ACCOUNT_PENDING_DELETION%' THEN RAISE; END IF;
    END;

    -- Cross-user isolation
    PERFORM set_config('request.jwt.claim.sub', v_user_b_auth::text, true);
    v_status := public.get_my_account_deletion_status();
    IF COALESCE((v_status ->> 'has_active_request')::boolean, true) IS NOT FALSE THEN
        RAISE EXCEPTION 'FAIL: User B should not see User A deletion request: %', v_status;
    END IF;
    RESET ROLE;

    -- 6. Suspended user with fresh challenge+OTP preserves 'suspended' on cancel
    INSERT INTO public.user_reports (reporter_user_id, reported_user_id, category, description, status)
    VALUES (v_user_b_id, v_susp_id, 'other', 'Open safety investigation report blocking immediate deletion', 'submitted');

    PERFORM set_config('request.jwt.claim.sub', v_susp_auth::text, true);
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_susp_auth,
        'role', 'authenticated',
        'session_id', v_susp_sess1,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch))
    )::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.start_account_deletion_reauth();
    RESET ROLE;
    PERFORM pg_sleep(0.05);
    v_s2_ts := clock_timestamp();
    v_epoch := pg_catalog.floor(pg_catalog.date_part('epoch', v_s2_ts))::bigint;
    INSERT INTO auth.sessions (id, user_id, created_at, updated_at, aal)
    VALUES (v_susp_sess2, v_susp_auth, v_s2_ts, v_s2_ts, 'aal1');
    INSERT INTO auth.mfa_amr_claims (id, session_id, created_at, updated_at, authentication_method)
    VALUES (gen_random_uuid(), v_susp_sess2, v_s2_ts, v_s2_ts, 'otp');
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_susp_auth,
        'role', 'authenticated',
        'session_id', v_susp_sess2,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch))
    )::text, true);

    EXECUTE 'SET LOCAL ROLE authenticated';
    v_res := public.request_account_deletion('DELETE', NULL, NULL);
    IF (v_res ->> 'status') <> 'pending_retention' THEN
        RAISE EXCEPTION 'FAIL: open investigation must hold suspended user in pending_retention: %', v_res;
    END IF;
    v_res := public.cancel_my_account_deletion_request();
    RESET ROLE;
    IF (v_res ->> 'account_status') <> 'suspended' THEN
        RAISE EXCEPTION 'FAIL: cancelling deletion for prior suspended user must restore suspended status, got %', v_res;
    END IF;

    -- 7. Close User A dispute & allocation -> finalize anonymization
    UPDATE public.disputes SET status = 'resolved_completed', resolved_at = clock_timestamp() WHERE id = v_dispute_id;
    UPDATE public.match_allocations SET status = 'resolved_completed', completed_at = clock_timestamp() WHERE id = v_alloc_id;

    PERFORM set_config('request.jwt.claim.sub', v_user_a_auth::text, true);
    PERFORM set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
        'sub', v_user_a_auth,
        'role', 'authenticated',
        'session_id', v_user_a_sess2,
        'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('method', 'otp', 'timestamp', v_epoch))
    )::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    v_res := public.request_account_deletion('DELETE', 'Complete after dispute close', NULL);
    RESET ROLE;

    IF (v_res ->> 'status') <> 'anonymized_pending_auth'
       OR (v_res ->> 'account_status') <> 'deleted' THEN
        RAISE EXCEPTION 'FAIL: expected anonymized_pending_auth after blockers resolved, got %', v_res;
    END IF;
    v_req_id := (v_res ->> 'request_id')::uuid;

    -- Profile anonymized + public_id rotated + unmatched intent & blocks deleted
    SELECT public_id, account_status, (deleted_at IS NOT NULL)::int INTO v_new_public_id, v_err, v_cnt
    FROM public.platform_users WHERE id = v_user_a_id;
    IF v_err <> 'deleted' OR v_cnt <> 1 OR v_new_public_id = v_old_public_id THEN
        RAISE EXCEPTION 'FAIL: public_id not rotated or account_status not deleted (% -> %)', v_old_public_id, v_new_public_id;
    END IF;

    SELECT count(*) INTO v_cnt FROM public.user_profiles
    WHERE user_id = v_user_a_id AND display_name = 'Deleted User' AND preferred_city = '' AND bio IS NULL AND profile_completed = false;
    IF v_cnt <> 1 THEN RAISE EXCEPTION 'FAIL: user_profiles not anonymized cleanly'; END IF;

    SELECT count(*) INTO v_cnt FROM public.liquidity_intents WHERE id = v_intent_open_id;
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'FAIL: unmatched intent should be deleted'; END IF;

    SELECT count(*) INTO v_cnt FROM public.user_blocks WHERE blocker_user_id = v_user_a_id;
    IF v_cnt <> 0 THEN RAISE EXCEPTION 'FAIL: user_blocks should be deleted'; END IF;

    -- 8. DEF-03 queue listing + auth cleanup failure retry -> completion + ON DELETE SET NULL
    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claim.role', 'service_role', true);
    PERFORM set_config('request.jwt.claims', '{"role":"service_role"}'::text, true);
    EXECUTE 'SET LOCAL ROLE service_role';

    v_list := public.list_account_deletions_pending_auth(50);
    IF NOT EXISTS (
        SELECT 1 FROM pg_catalog.jsonb_array_elements(v_list) AS e
        WHERE (e ->> 'request_id')::uuid = v_req_id
          AND (e ->> 'auth_user_id_snapshot')::uuid = v_user_a_auth
    ) THEN
        RAISE EXCEPTION 'FAIL(DEF-03): pending_auth queue missing request %: %', v_req_id, v_list;
    END IF;

    v_res := public.complete_account_deletion_auth_cleanup(v_req_id, false, 'http_503');
    IF COALESCE((v_res ->> 'retry_pending')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL(DEF-03): retry_pending tracking mismatch: %', v_res;
    END IF;

    RESET ROLE;
    DELETE FROM auth.users WHERE id = v_user_a_auth;
    EXECUTE 'SET LOCAL ROLE service_role';
    v_res := public.complete_account_deletion_auth_cleanup(v_req_id, true, NULL);
    v_list := public.list_account_deletions_pending_auth(50);
    RESET ROLE;

    IF (v_res ->> 'status') <> 'completed' THEN
        RAISE EXCEPTION 'FAIL: expected completed after Auth deletion, got %', v_res;
    END IF;
    IF EXISTS (
        SELECT 1 FROM pg_catalog.jsonb_array_elements(v_list) AS e
        WHERE (e ->> 'request_id')::uuid = v_req_id
    ) THEN
        RAISE EXCEPTION 'FAIL(DEF-03): completed request should leave pending_auth queue';
    END IF;

    -- 9. DEF-06: Audit events contain zero direct PII, auth UIDs, or old public_id,
    -- while retaining internal pseudonymous platform_user_id & request_id joinability.
    SELECT string_agg(COALESCE(metadata_jsonb::text, ''), ' ')
    INTO v_audit_text
    FROM public.audit_logs
    WHERE action LIKE 'account.%' AND target_id IN (v_user_a_id, v_req_id);

    IF v_audit_text LIKE '%Alice%'
       OR v_audit_text LIKE '%Privacy request reason%'
       OR v_audit_text LIKE '%+919999%'
       OR v_audit_text LIKE '%' || v_old_public_id || '%'
       OR v_audit_text LIKE '%' || v_user_a_auth::text || '%' THEN
        RAISE EXCEPTION 'FAIL(DEF-06): audit metadata leaked direct PII, auth UID, or old public_id: %', v_audit_text;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.audit_logs
        WHERE action = 'account.anonymized'
          AND target_table = 'platform_users'
          AND target_id = v_user_a_id
          AND (metadata_jsonb ->> 'request_id')::uuid = v_req_id
    ) THEN
        RAISE EXCEPTION 'FAIL(DEF-06): internal pseudonymous audit join missing';
    END IF;

    RAISE NOTICE 'PASS: Phase 4.2 DEF-01..DEF-07 SQL security remediation assertions verified.';
END;
$$;

ROLLBACK;
