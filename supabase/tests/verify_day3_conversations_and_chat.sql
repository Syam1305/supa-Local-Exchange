-- LocalExchange — January 10 Sprint Day 3 SQL Regression Suite
-- Verifies GAP-01 conversation creation, participant isolation, idempotency,
-- sender-spoofing prevention, blocking, dispute read-only lock, and cleanup.
-- Runs cleanly inside ONE atomic BEGIN ... ROLLBACK transaction.

BEGIN;

INSERT INTO auth.users (
    id, instance_id, aud, role, phone, phone_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) VALUES
('d3000001-0001-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919910000101',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('d3000002-0002-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919910000102',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('d3000003-0003-4000-8000-000000000003','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919910000103',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
('d3000004-0004-4000-8000-000000000004','00000000-0000-0000-0000-000000000000','authenticated','authenticated','+919910000104',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
ON CONFLICT (id) DO NOTHING;

DO $$
DECLARE
    v_uid_a CONSTANT UUID := 'd3000001-0001-4000-8000-000000000001';
    v_uid_b CONSTANT UUID := 'd3000002-0002-4000-8000-000000000002';
    v_uid_c CONSTANT UUID := 'd3000003-0003-4000-8000-000000000003';
    v_uid_mod CONSTANT UUID := 'd3000004-0004-4000-8000-000000000004';

    v_pa UUID;
    v_pb UUID;
    v_pc UUID;
    v_pmod UUID;
    v_pub_b TEXT;
    v_ia UUID;
    v_ib UUID;
    v_mr_id UUID;
    v_alloc_id UUID;
    v_conv_id UUID;
    v_conv_id_2 UUID;
    v_msg_id UUID;
    v_msg_id_2 UUID;
    v_blk_id UUID;
    v_disp_id UUID;

    v_accept_idem UUID := gen_random_uuid();
    v_msg_idem UUID := gen_random_uuid();
    v_payload JSONB;
    v_payload_2 JSONB;
    v_sqlstate TEXT;
    v_cnt INT;
    v_meet_at TIMESTAMPTZ := now() + interval '1 hour';
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    PERFORM set_config('request.jwt.claims', '', true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_pa := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('[DAY3-TEST] UserA', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_payload := public.provision_user();
    v_pb := (v_payload->>'platform_user_id')::uuid;
    v_pub_b := v_payload->>'public_id';
    PERFORM public.update_my_profile('[DAY3-TEST] UserB', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    v_pc := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('[DAY3-TEST] OutsiderC', 'Bengaluru', 'en', NULL, true, true);

    PERFORM set_config('request.jwt.claim.sub', v_uid_mod::text, true);
    v_pmod := (public.provision_user()->>'platform_user_id')::uuid;
    PERFORM public.update_my_profile('[DAY3-TEST] Mod', 'Bengaluru', 'en', NULL, true, true);

    RESET ROLE;
    UPDATE public.platform_users SET role = 'moderator' WHERE id = v_pmod;

    -- 1. Create intents & match request A -> B, then accept as B
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_ia := (public.create_my_liquidity_intent('cash', 'upi', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64, 5000, now() + interval '12 hours', NULL, 'active', gen_random_uuid())->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_ib := (public.create_my_liquidity_intent('upi', 'cash', 300000, 'Indiranagar, Bengaluru', 12.98, 77.64, 5000, now() + interval '12 hours', NULL, 'active', gen_random_uuid())->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_mr_id := (public.create_match_request(v_ia, v_ib, 200000, gen_random_uuid())->>'id')::uuid;

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    v_payload := public.respond_to_match_request(v_mr_id, 'accept', v_accept_idem);
    v_alloc_id := (v_payload #>> '{allocation,id}')::uuid;
    v_conv_id := (v_payload #>> '{allocation,conversation,id}')::uuid;

    IF v_conv_id IS NULL OR (v_payload #>> '{allocation,conversation,status}') <> 'active' THEN
        RAISE EXCEPTION 'Expected active conversation in respond_to_match_request accept payload';
    END IF;

    -- Idempotent replay must return identical conversation without duplicate
    v_payload_2 := public.respond_to_match_request(v_mr_id, 'accept', v_accept_idem);
    IF (v_payload_2 #>> '{allocation,conversation,id}')::uuid <> v_conv_id THEN
        RAISE EXCEPTION 'Idempotent replay did not return same conversation ID';
    END IF;

    RESET ROLE;
    SELECT count(*) INTO v_cnt FROM public.conversations WHERE allocation_id = v_alloc_id;
    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'Expected 1 conversation for allocation %, found %', v_alloc_id, v_cnt;
    END IF;

    SELECT count(*) INTO v_cnt FROM public.conversation_participants WHERE conversation_id = v_conv_id;
    IF v_cnt <> 2 THEN
        RAISE EXCEPTION 'Expected 2 conversation participants, found %', v_cnt;
    END IF;

    -- 2. Direct client table write to conversations & participants must stay denied
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    BEGIN
        INSERT INTO public.conversations (allocation_id, status) VALUES (v_alloc_id, 'active');
        RAISE EXCEPTION 'Outsider C unexpectedly inserted into conversations';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    BEGIN
        INSERT INTO public.conversation_participants (conversation_id, user_id) VALUES (v_conv_id, v_pc);
        RAISE EXCEPTION 'Outsider C unexpectedly inserted into conversation_participants';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    -- 3. ensure_exchange_conversation is idempotent for A and denied for C
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_conv_id_2 := (public.ensure_exchange_conversation(v_alloc_id)->>'id')::uuid;
    IF v_conv_id_2 <> v_conv_id THEN
        RAISE EXCEPTION 'ensure_exchange_conversation returned unexpected ID';
    END IF;

    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    BEGIN
        PERFORM public.ensure_exchange_conversation(v_alloc_id);
        RAISE EXCEPTION 'Outsider C unexpectedly accessed ensure_exchange_conversation';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL;
    END;

    IF jsonb_array_length(public.get_my_conversations()) <> 0 THEN
        RAISE EXCEPTION 'Outsider C saw non-zero conversations';
    END IF;

    -- 4. Validation, idempotency, spoofing guard, read isolation, unread tracking & soft delete
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    BEGIN
        PERFORM public.send_exchange_message(v_conv_id, '   ', gen_random_uuid());
        RAISE EXCEPTION 'Empty message unexpectedly succeeded';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    BEGIN
        PERFORM public.send_exchange_message(v_conv_id, repeat('x', 2001), gen_random_uuid());
        RAISE EXCEPTION '2001-char message unexpectedly succeeded';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    -- Direct table SELECT/INSERT/UPDATE on messages must be denied for all authenticated callers
    BEGIN
        PERFORM count(*) FROM public.messages WHERE conversation_id = v_conv_id;
        RAISE EXCEPTION 'Direct SELECT on public.messages unexpectedly succeeded';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        INSERT INTO public.messages (conversation_id, sender_user_id, body_text, client_message_id)
        VALUES (v_conv_id, v_pb, 'spoof attempt', gen_random_uuid());
        RAISE EXCEPTION 'Direct INSERT on public.messages succeeded';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    v_payload := public.send_exchange_message(v_conv_id, 'Meet at Metro Gate?', v_msg_idem);
    v_msg_id := (v_payload->>'id')::uuid;
    IF (v_payload->>'is_mine')::boolean IS NOT TRUE THEN
        RAISE EXCEPTION 'Expected is_mine=true for caller A';
    END IF;

    -- Notification body must be generic (never leak message text)
    RESET ROLE;
    IF EXISTS (
        SELECT 1
        FROM public.notification_events
        WHERE recipient_user_id = v_pb
          AND event_type = 'new_message'
          AND (body <> 'You received a new message' OR body ILIKE '%Metro Gate%')
    ) THEN
        RAISE EXCEPTION 'Notification privacy failed: new_message leaked body or was not generic';
    END IF;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);

    v_payload_2 := public.send_exchange_message(v_conv_id, 'Meet at Metro Gate?', v_msg_idem);
    IF (v_payload_2->>'id')::uuid <> v_msg_id THEN
        RAISE EXCEPTION 'Idempotent message replay returned new ID';
    END IF;

    BEGIN
        PERFORM public.send_exchange_message(v_conv_id, 'Different body', v_msg_idem);
        RAISE EXCEPTION 'Reusing client_message_id with different body succeeded';
    EXCEPTION WHEN SQLSTATE '23505' THEN NULL;
    END;

    -- Unread count for B = 1, cleared by mark_conversation_read
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    IF ((public.get_my_conversations()->0->>'unread_count')::int) <> 1 THEN
        RAISE EXCEPTION 'Expected unread_count=1 for peer B';
    END IF;
    PERFORM public.mark_conversation_read(v_conv_id);
    IF ((public.get_my_conversations()->0->>'unread_count')::int) <> 0 THEN
        RAISE EXCEPTION 'Expected unread_count=0 after mark_conversation_read';
    END IF;

    -- Outsider C cannot read or send
    PERFORM set_config('request.jwt.claim.sub', v_uid_c::text, true);
    BEGIN
        PERFORM public.get_conversation_messages(v_conv_id, NULL, 50);
        RAISE EXCEPTION 'Outsider C read conversation messages';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;
    BEGIN
        PERFORM public.send_exchange_message(v_conv_id, 'Sneak in', gen_random_uuid());
        RAISE EXCEPTION 'Outsider C sent message';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    -- B cannot soft-delete A's message; A can soft-delete A's own message
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    BEGIN
        PERFORM public.delete_my_exchange_message(v_msg_id);
        RAISE EXCEPTION 'Peer B deleted user A message';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    BEGIN
        UPDATE public.messages SET deleted_at = now() WHERE id = v_msg_id;
        RAISE EXCEPTION 'Direct UPDATE on public.messages succeeded for sender A';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    v_payload := public.delete_my_exchange_message(v_msg_id);
    IF (v_payload->>'deleted_at') IS NULL OR (v_payload->>'body_text') IS NOT NULL THEN
        RAISE EXCEPTION 'Soft delete did not mask deleted message';
    END IF;

    -- Trigger must block undeleting or mutating body_text even as privileged postgres
    RESET ROLE;
    BEGIN
        UPDATE public.messages SET deleted_at = NULL WHERE id = v_msg_id;
        RAISE EXCEPTION 'Trigger failed: allowed clearing deleted_at';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        UPDATE public.messages SET body_text = 'tampered' WHERE id = v_msg_id;
        RAISE EXCEPTION 'Trigger failed: allowed altering body_text';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);

    -- 5. Blocking pair via RPC blocks send_exchange_message; direct user_blocks DML denied; unblocking restores sending
    BEGIN
        INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id, reason)
        VALUES (v_pa, v_pb, 'Direct table insert must fail');
        RAISE EXCEPTION 'Direct INSERT into public.user_blocks unexpectedly succeeded';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        PERFORM count(*) FROM public.user_blocks;
        RAISE EXCEPTION 'Direct SELECT on public.user_blocks unexpectedly succeeded';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM public.block_counterparty(v_pub_b, 'Test block', gen_random_uuid());

    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    BEGIN
        PERFORM public.send_exchange_message(v_conv_id, 'Blocked ping', gen_random_uuid());
        RAISE EXCEPTION 'Blocked user B sent message';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    BEGIN
        DELETE FROM public.user_blocks WHERE blocker_user_id = v_pa AND blocked_user_id = v_pb;
        RAISE EXCEPTION 'Direct DELETE on public.user_blocks unexpectedly succeeded';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM public.unblock_counterparty(v_pub_b);

    v_msg_id_2 := (public.send_exchange_message(v_conv_id, 'Confirming 4pm', gen_random_uuid())->>'id')::uuid;

    -- 6. Propose/approve meeting -> open dispute locks conversation read_only
    v_payload := public.propose_meeting_point(
        v_alloc_id, 'Indiranagar Metro Gate', 'CMH Road, Indiranagar', NULL,
        12.9784, 77.6387, v_meet_at, true, gen_random_uuid()
    );
    PERFORM set_config('request.jwt.claim.sub', v_uid_b::text, true);
    PERFORM public.respond_to_meeting_proposal(
        (v_payload #>> '{allocation,location_proposals,0,id}')::uuid,
        'approve',
        gen_random_uuid()
    );

    PERFORM set_config('request.jwt.claim.sub', v_uid_a::text, true);
    v_payload := public.open_exchange_dispute(
        v_alloc_id, 'counterparty_no_show', 'Counterparty did not arrive at agreed gate', gen_random_uuid()
    );
    v_disp_id := (v_payload #>> '{allocation,dispute,id}')::uuid;
    IF (v_payload #>> '{allocation,conversation,status}') <> 'read_only' THEN
        RAISE EXCEPTION 'Dispute did not freeze conversation to read_only';
    END IF;

    BEGIN
        PERFORM public.send_exchange_message(v_conv_id, 'Post-dispute edit attempt', gen_random_uuid());
        RAISE EXCEPTION 'Post-dispute message send succeeded';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    BEGIN
        PERFORM public.delete_my_exchange_message(v_msg_id_2);
        RAISE EXCEPTION 'Post-dispute message soft-delete succeeded';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;

    -- Trigger also blocks frozen-conversation delete at storage layer & Realtime excludes public.messages
    RESET ROLE;
    BEGIN
        UPDATE public.messages SET deleted_at = now() WHERE id = v_msg_id_2;
        RAISE EXCEPTION 'Trigger failed: allowed deleting message in read_only conversation';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    IF EXISTS (
        SELECT 1 FROM pg_catalog.pg_publication_tables
        WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'messages'
    ) OR NOT EXISTS (
        SELECT 1 FROM pg_catalog.pg_publication_tables
        WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'conversations'
    ) THEN
        RAISE EXCEPTION 'Realtime publication check failed: expected conversations only (no messages)';
    END IF;

    -- Assigned AAL2 moderator accesses evidence via get_moderator_dispute_detail (deleted message stays masked)
    SET LOCAL ROLE authenticated;
    PERFORM set_config('request.jwt.claim.sub', v_uid_mod::text, true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    PERFORM public.claim_exchange_dispute(v_disp_id, gen_random_uuid());
    v_payload := public.get_moderator_dispute_detail(v_disp_id);
    IF jsonb_array_length(v_payload->'messages') <> 2
       OR NOT EXISTS (
           SELECT 1
           FROM jsonb_array_elements(v_payload->'messages') AS elem
           WHERE (elem->>'id')::uuid = v_msg_id
             AND (elem->>'body_text') IS NULL
             AND (elem->>'is_deleted')::boolean IS TRUE
       )
       OR NOT EXISTS (
           SELECT 1
           FROM jsonb_array_elements(v_payload->'messages') AS elem
           WHERE (elem->>'id')::uuid = v_msg_id_2
             AND (elem->>'body_text') = 'Confirming 4pm'
             AND (elem->>'is_deleted')::boolean IS FALSE
       )
       OR (v_payload->'messages'->0->>'created_at') IS NULL
       OR (v_payload->'messages'->1->>'created_at') IS NULL
       OR (
           ((v_payload->'messages'->0->>'created_at')::timestamptz, (v_payload->'messages'->0->>'id')::uuid)
           < ((v_payload->'messages'->1->>'created_at')::timestamptz, (v_payload->'messages'->1->>'id')::uuid)
       ) IS NOT TRUE THEN
        RAISE EXCEPTION 'Moderator dispute detail message evidence mismatch: %', v_payload->'messages';
    END IF;

    RAISE NOTICE 'DAY3_CHAT_SQL_PASS|alloc=%|conv=%|dispute=%', v_alloc_id, v_conv_id, v_disp_id;
END;
$$;

ROLLBACK;
