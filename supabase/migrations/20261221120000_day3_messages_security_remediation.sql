-- LocalExchange — Stage 4 Day 3 Chat Security Remediation (Forward-Only)
-- Addresses findings in docs/stage4/stage4_day3_predeployment_security_review.md:
--   1. Revokes direct SELECT, INSERT, UPDATE on public.messages from authenticated,
--      anon, and PUBLIC (enforcing RPC-only access while keeping RLS enabled).
--   2. Adds private._messages_before_update_guard() + BEFORE UPDATE trigger to
--      lock immutable columns, forbid undeletion, and block soft-deletion once a
--      conversation is frozen (read_only / non-active allocation).
--   3. Hardens public.delete_my_exchange_message(UUID) to lock conversations
--      FOR UPDATE (matching send_exchange_message lock order), verify allocation
--      and participant state, preserve idempotency, and bump conversations.updated_at.
--   4. Updates public.send_exchange_message(UUID, TEXT, UUID) to emit generic
--      notification_events.body ('You received a new message') with no body leak.
--   5. Removes public.messages from supabase_realtime while keeping public.conversations.

-- ============================================================================
-- 0. Defensive Schema & Prerequisite Guards
-- ============================================================================

DO $$
BEGIN
    IF to_regclass('public.messages') IS NULL
       OR to_regclass('public.conversations') IS NULL
       OR to_regclass('public.conversation_participants') IS NULL
       OR to_regclass('public.match_allocations') IS NULL
       OR to_regclass('public.notification_events') IS NULL THEN
        RAISE EXCEPTION 'MISSING_PREREQUISITE_TABLES: Required chat/notification tables do not exist'
            USING ERRCODE = 'P0002';
    END IF;

    IF to_regprocedure('public.send_exchange_message(uuid,text,uuid)') IS NULL
       OR to_regprocedure('public.delete_my_exchange_message(uuid)') IS NULL
       OR to_regprocedure('public.get_conversation_messages(uuid,timestamp with time zone,integer)') IS NULL THEN
        RAISE EXCEPTION 'MISSING_DAY3_RPCS: Apply 20261220150000_day3_conversations_and_chat_rpcs.sql first'
            USING ERRCODE = 'P0002';
    END IF;
END;
$$;

CREATE SCHEMA IF NOT EXISTS private;

REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA private TO postgres, service_role;

-- ============================================================================
-- 1. Enforce RPC-Only Access on public.messages (Keep RLS Enabled)
-- ============================================================================

ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.messages
    FROM PUBLIC, anon, authenticated;

DROP POLICY IF EXISTS messages_select_participant ON public.messages;
DROP POLICY IF EXISTS messages_insert_active_non_blocked ON public.messages;
DROP POLICY IF EXISTS messages_update_soft_delete_own ON public.messages;

-- ============================================================================
-- 2. Database-Level Immutability & Freeze Guard Trigger on public.messages
-- ============================================================================
-- Trust boundary (no session variables or custom GUCs):
--   * Client roles (PUBLIC, anon, authenticated) hold zero UPDATE privileges
--     on public.messages and cannot invoke UPDATE directly.
--   * Only postgres-owned SECURITY DEFINER RPC delete_my_exchange_message(UUID)
--     performs soft-deletion after auth.uid(), participant, and FOR UPDATE
--     conversation/allocation checks.
--   * This BEFORE UPDATE trigger enforces column immutability, deleted_at
--     monotonicity (NULL -> TIMESTAMPTZ only), and parent active state
--     unconditionally at the storage layer.

CREATE OR REPLACE FUNCTION private._messages_before_update_guard()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_conv_status TEXT;
    v_alloc_status TEXT;
BEGIN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
       OR NEW.sender_user_id IS DISTINCT FROM OLD.sender_user_id
       OR NEW.body_text IS DISTINCT FROM OLD.body_text
       OR NEW.client_message_id IS DISTINCT FROM OLD.client_message_id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
        RAISE EXCEPTION 'MESSAGE_IMMUTABLE: Message content, sender, conversation, and idempotency fields are immutable'
            USING ERRCODE = '42501';
    END IF;

    IF OLD.deleted_at IS NOT NULL
       AND NEW.deleted_at IS DISTINCT FROM OLD.deleted_at THEN
        RAISE EXCEPTION 'MESSAGE_DELETE_IMMUTABLE: Deleted messages cannot be undeleted or altered'
            USING ERRCODE = '42501';
    END IF;

    IF OLD.deleted_at IS NULL AND NEW.deleted_at IS NOT NULL THEN
        SELECT c.status, ma.status
        INTO v_conv_status, v_alloc_status
        FROM public.conversations AS c
        JOIN public.match_allocations AS ma
          ON ma.id = c.allocation_id
        WHERE c.id = NEW.conversation_id
        FOR SHARE OF c;

        IF NOT FOUND
           OR v_conv_status IS DISTINCT FROM 'active'
           OR v_alloc_status NOT IN ('reserved', 'meeting_proposed', 'meeting_confirmed', 'in_progress') THEN
            RAISE EXCEPTION 'CONVERSATION_UNAVAILABLE: Messages cannot be deleted when conversation is frozen or inactive'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private._messages_before_update_guard()
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private._messages_before_update_guard()
    TO postgres, service_role;

DROP TRIGGER IF EXISTS trg_messages_before_update_guard ON public.messages;
CREATE TRIGGER trg_messages_before_update_guard
    BEFORE UPDATE ON public.messages
    FOR EACH ROW
    EXECUTE FUNCTION private._messages_before_update_guard();

-- ============================================================================
-- 3. Harden send_exchange_message (Generic Notification Body — No Content Copy)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.send_exchange_message(
    p_conversation_id UUID,
    p_body_text TEXT,
    p_client_message_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, private, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := pg_catalog.now();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_public_id TEXT;
    v_conv public.conversations%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_counterparty_id UUID;
    v_client_msg_id UUID := COALESCE(p_client_message_id, gen_random_uuid());
    v_body TEXT := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_body_text, ''), E'[\\x00-\\x09\\x0B-\\x1F\\x7F]+', ' ', 'g')
    );
    v_existing public.messages%ROWTYPE;
    v_inserted public.messages%ROWTYPE;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.public_id
    INTO v_caller_user_id, v_caller_status, v_caller_public_id
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_caller_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF p_conversation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_CONVERSATION: Conversation ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_body) < 1 OR pg_catalog.char_length(v_body) > 2000 THEN
        RAISE EXCEPTION 'INVALID_MESSAGE_BODY: Message must be between 1 and 2000 characters'
            USING ERRCODE = '22023';
    END IF;

    SELECT c.*
    INTO v_conv
    FROM public.conversations AS c
    WHERE c.id = p_conversation_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Conversation not accessible'
            USING ERRCODE = '42501';
    END IF;

    SELECT ma.*
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = v_conv.allocation_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id);

    IF NOT FOUND OR NOT EXISTS (
        SELECT 1
        FROM public.conversation_participants AS cp
        WHERE cp.conversation_id = v_conv.id
          AND cp.user_id = v_caller_user_id
    ) THEN
        RAISE EXCEPTION 'UNAUTHORIZED: You are not a participant in this conversation'
            USING ERRCODE = '42501';
    END IF;

    IF v_conv.status <> 'active'
       OR v_alloc.status NOT IN ('reserved', 'meeting_proposed', 'meeting_confirmed', 'in_progress')
       OR private.is_blocked_pair(v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id) THEN
        RAISE EXCEPTION 'CONVERSATION_UNAVAILABLE: Messaging is unavailable because this exchange is frozen or blocked'
            USING ERRCODE = '42501';
    END IF;

    SELECT m.*
    INTO v_existing
    FROM public.messages AS m
    WHERE m.conversation_id = v_conv.id
      AND m.sender_user_id = v_caller_user_id
      AND m.client_message_id = v_client_msg_id;

    IF FOUND THEN
        IF v_existing.body_text <> v_body THEN
            RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Client message ID reused with different message text'
                USING ERRCODE = '23505';
        END IF;

        RETURN pg_catalog.jsonb_build_object(
            'id', v_existing.id,
            'conversation_id', v_existing.conversation_id,
            'sender_public_id', v_caller_public_id,
            'is_mine', true,
            'body_text', CASE WHEN v_existing.deleted_at IS NULL THEN v_existing.body_text ELSE NULL END,
            'client_message_id', v_existing.client_message_id,
            'deleted_at', v_existing.deleted_at,
            'created_at', v_existing.created_at
        );
    END IF;

    INSERT INTO public.messages (
        conversation_id,
        sender_user_id,
        body_text,
        client_message_id,
        created_at
    ) VALUES (
        v_conv.id,
        v_caller_user_id,
        v_body,
        v_client_msg_id,
        v_now
    )
    RETURNING * INTO v_inserted;

    UPDATE public.conversations
    SET updated_at = v_now
    WHERE id = v_conv.id;

    UPDATE public.conversation_participants
    SET last_read_at = GREATEST(COALESCE(last_read_at, '-infinity'::timestamptz), v_now)
    WHERE conversation_id = v_conv.id
      AND user_id = v_caller_user_id;

    v_counterparty_id := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN v_alloc.upi_provider_user_id
        ELSE v_alloc.cash_provider_user_id
    END;

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb, dedup_key
    ) VALUES (
        v_counterparty_id,
        'new_message',
        'New Exchange Message',
        'You received a new message',
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'conversation_id', v_conv.id,
            'message_id', v_inserted.id
        ),
        'new_message:' || v_inserted.id::text || ':' || v_counterparty_id::text
    )
    ON CONFLICT (dedup_key) DO NOTHING;

    RETURN pg_catalog.jsonb_build_object(
        'id', v_inserted.id,
        'conversation_id', v_inserted.conversation_id,
        'sender_public_id', v_caller_public_id,
        'is_mine', true,
        'body_text', v_inserted.body_text,
        'client_message_id', v_inserted.client_message_id,
        'deleted_at', v_inserted.deleted_at,
        'created_at', v_inserted.created_at
    );
END;
$$;

REVOKE ALL ON FUNCTION public.send_exchange_message(UUID, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.send_exchange_message(UUID, TEXT, UUID)
    TO authenticated, service_role;

-- ============================================================================
-- 4. Harden delete_my_exchange_message (Consistent Lock Order & Realtime Bump)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.delete_my_exchange_message(
    p_message_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := pg_catalog.now();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_public_id TEXT;
    v_conv_id UUID;
    v_conv public.conversations%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_msg public.messages%ROWTYPE;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.public_id
    INTO v_caller_user_id, v_caller_status, v_caller_public_id
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_caller_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF p_message_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_MESSAGE: Message ID is required'
            USING ERRCODE = '22023';
    END IF;

    -- Non-locking lookup to identify the conversation before acquiring FOR UPDATE
    -- on conversations (consistent with send_exchange_message; never locks
    -- match_allocations FOR UPDATE, avoiding lock inversion with dispute RPCs).
    SELECT m.conversation_id
    INTO v_conv_id
    FROM public.messages AS m
    WHERE m.id = p_message_id
      AND m.sender_user_id = v_caller_user_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Message not found for caller'
            USING ERRCODE = '42501';
    END IF;

    SELECT c.*
    INTO v_conv
    FROM public.conversations AS c
    WHERE c.id = v_conv_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Conversation not accessible'
            USING ERRCODE = '42501';
    END IF;

    SELECT ma.*
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = v_conv.allocation_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id);

    IF NOT FOUND OR NOT EXISTS (
        SELECT 1
        FROM public.conversation_participants AS cp
        WHERE cp.conversation_id = v_conv.id
          AND cp.user_id = v_caller_user_id
    ) THEN
        RAISE EXCEPTION 'UNAUTHORIZED: You are not a participant in this conversation'
            USING ERRCODE = '42501';
    END IF;

    IF v_conv.status <> 'active'
       OR v_alloc.status NOT IN ('reserved', 'meeting_proposed', 'meeting_confirmed', 'in_progress') THEN
        RAISE EXCEPTION 'CONVERSATION_UNAVAILABLE: Messages cannot be deleted when conversation is frozen'
            USING ERRCODE = '42501';
    END IF;

    SELECT m.*
    INTO v_msg
    FROM public.messages AS m
    WHERE m.id = p_message_id
      AND m.sender_user_id = v_caller_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Message not found for caller'
            USING ERRCODE = '42501';
    END IF;

    IF v_msg.deleted_at IS NULL THEN
        UPDATE public.messages
        SET deleted_at = v_now
        WHERE id = v_msg.id
        RETURNING * INTO v_msg;

        UPDATE public.conversations
        SET updated_at = v_now
        WHERE id = v_conv.id;
    END IF;

    RETURN pg_catalog.jsonb_build_object(
        'id', v_msg.id,
        'conversation_id', v_msg.conversation_id,
        'sender_public_id', v_caller_public_id,
        'is_mine', true,
        'body_text', NULL,
        'client_message_id', v_msg.client_message_id,
        'deleted_at', v_msg.deleted_at,
        'created_at', v_msg.created_at
    );
END;
$$;

REVOKE ALL ON FUNCTION public.delete_my_exchange_message(UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_my_exchange_message(UUID)
    TO authenticated, service_role;

-- ============================================================================
-- 5. Remove public.messages From supabase_realtime (Keep public.conversations)
-- ============================================================================

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_publication
        WHERE pubname = 'supabase_realtime'
    ) THEN
        IF EXISTS (
            SELECT 1
            FROM pg_catalog.pg_publication_tables
            WHERE pubname = 'supabase_realtime'
              AND schemaname = 'public'
              AND tablename = 'messages'
        ) THEN
            ALTER PUBLICATION supabase_realtime DROP TABLE public.messages;
        END IF;

        IF NOT EXISTS (
            SELECT 1
            FROM pg_catalog.pg_publication_tables
            WHERE pubname = 'supabase_realtime'
              AND schemaname = 'public'
              AND tablename = 'conversations'
        ) THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE public.conversations;
        END IF;
    END IF;
END;
$$;
