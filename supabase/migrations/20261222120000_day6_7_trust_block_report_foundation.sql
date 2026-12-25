-- Stage 4 Day 6-7 Phase 1 Forward-Only Migration:
-- Secure Trust Database Foundation (Server-Derived Blocking & Reporting RPCs)
--
-- Scope:
--   1. Add missing operational indexes on `public.user_blocks` and `public.user_reports`.
--   2. Harden `public.user_blocks` SELECT/DELETE RLS policies with `is_active_platform_user()`
--      while preserving authenticated table privileges for legacy contract compatibility.
--   3. Automatically revoke active `public.temporary_location_shares` between a newly
--      blocked pair via a `private` SECURITY DEFINER trigger on `public.user_blocks`.
--   4. Add server-derived blocking RPCs (`block_counterparty`, `unblock_counterparty`,
--      `get_my_blocked_users`) resolving `LEX-XXXXXX` public IDs without exposing UUIDs.
--   5. Add server-derived reporting RPCs (`submit_counterparty_report`,
--      `get_my_submitted_reports`) delegating validation, advisory locking, evidence checks,
--      rate limits, and audit logging cleanly to `public.submit_user_report`.
--   6. Expose caller-only non-oracle `is_counterparty_blocked_by_me` boolean in
--      `_build_conversation_summary` and `_build_my_match_request_payload`.

-- ============================================================================
-- 0. Precondition Verification
-- ============================================================================
DO $$
BEGIN
    IF to_regclass('public.user_blocks') IS NULL
       OR to_regclass('public.user_reports') IS NULL
       OR to_regclass('public.temporary_location_shares') IS NULL
       OR to_regprocedure('public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)') IS NULL
       OR to_regprocedure('public._build_conversation_summary(uuid,uuid)') IS NULL
       OR to_regprocedure('public._build_my_match_request_payload(uuid,uuid)') IS NULL THEN
        RAISE EXCEPTION 'PRECONDITION_FAILED: Required Day 3 / Stage 4 trust prerequisites are missing';
    END IF;
END;
$$;

-- ============================================================================
-- 1. Operational Indexes on user_blocks & user_reports
-- ============================================================================
CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked_blocker
    ON public.user_blocks (blocked_user_id, blocker_user_id);

CREATE INDEX IF NOT EXISTS idx_user_reports_reported_created
    ON public.user_reports (reported_user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_user_reports_status_created
    ON public.user_reports (status, created_at ASC);

CREATE INDEX IF NOT EXISTS idx_user_reports_allocation
    ON public.user_reports (allocation_id)
    WHERE allocation_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_user_reports_conversation
    ON public.user_reports (conversation_id)
    WHERE conversation_id IS NOT NULL;

-- ============================================================================
-- 2. Harden user_blocks RLS Policies & Location-Share Revocation Trigger
-- ============================================================================
DROP POLICY IF EXISTS user_blocks_select_blocker ON public.user_blocks;
CREATE POLICY user_blocks_select_blocker
    ON public.user_blocks FOR SELECT TO authenticated
    USING (
        blocker_user_id = public.current_platform_user_id()
        AND public.is_active_platform_user()
    );

DROP POLICY IF EXISTS user_blocks_delete_blocker ON public.user_blocks;
CREATE POLICY user_blocks_delete_blocker
    ON public.user_blocks FOR DELETE TO authenticated
    USING (
        blocker_user_id = public.current_platform_user_id()
        AND public.is_active_platform_user()
    );

CREATE OR REPLACE FUNCTION private._on_user_block_inserted_revoke_location()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_now TIMESTAMPTZ := pg_catalog.now();
BEGIN
    UPDATE public.temporary_location_shares
    SET status = 'revoked',
        revoked_at = COALESCE(revoked_at, v_now),
        current_point = NULL
    WHERE status = 'active'
      AND (
          (sharer_user_id = NEW.blocker_user_id AND recipient_user_id = NEW.blocked_user_id)
          OR (sharer_user_id = NEW.blocked_user_id AND recipient_user_id = NEW.blocker_user_id)
      );

    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private._on_user_block_inserted_revoke_location()
    FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_user_blocks_revoke_location_shares ON public.user_blocks;
CREATE TRIGGER trg_user_blocks_revoke_location_shares
    AFTER INSERT ON public.user_blocks
    FOR EACH ROW
    EXECUTE FUNCTION private._on_user_block_inserted_revoke_location();

-- ============================================================================
-- 3. Server-Derived Blocking RPCs
-- ============================================================================
CREATE OR REPLACE FUNCTION public.block_counterparty(
    p_counterparty_public_id TEXT,
    p_reason TEXT DEFAULT NULL,
    p_idempotency_key UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_public_id TEXT;
    v_reason TEXT;
    v_request_hash TEXT;
    v_replayed JSONB;
    v_blocks_1h INT := 0;
    v_target_id UUID;
    v_target_public_id TEXT;
    v_target_status TEXT;
    v_target_display_name TEXT;
    v_block public.user_blocks%ROWTYPE;
    v_response JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_caller_id, v_caller_status, v_caller_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    v_public_id := pg_catalog.upper(pg_catalog.btrim(COALESCE(p_counterparty_public_id, '')));
    IF v_public_id !~ '^LEX-[A-Z2-9]{6}$' THEN
        RAISE EXCEPTION 'INVALID_PUBLIC_ID: Valid LocalExchange public ID is required'
            USING ERRCODE = '22023';
    END IF;

    v_reason := NULLIF(
        pg_catalog.btrim(pg_catalog.regexp_replace(COALESCE(p_reason, ''), '[[:cntrl:]]+', ' ', 'g')),
        ''
    );
    IF v_reason IS NOT NULL AND pg_catalog.char_length(v_reason) > 200 THEN
        RAISE EXCEPTION 'INVALID_REASON: Block reason cannot exceed 200 characters'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'block_counterparty',
                v_public_id,
                v_reason
            )
        );
        v_replayed := public._idempotency_prepare(
            v_caller_id,
            'block_counterparty',
            p_idempotency_key,
            v_request_hash,
            NULL,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different block parameters'
        );
        IF v_replayed IS NOT NULL THEN
            RETURN v_replayed;
        END IF;
    END IF;

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('block_counterparty:' || v_caller_id::text, 0)
    );

    SELECT pu.id, pu.public_id, pu.account_status, up.display_name
    INTO v_target_id, v_target_public_id, v_target_status, v_target_display_name
    FROM public.platform_users AS pu
    LEFT JOIN public.user_profiles AS up
      ON up.user_id = pu.id
    WHERE pu.public_id = v_public_id;

    IF v_target_id IS NULL THEN
        RAISE EXCEPTION 'COUNTERPARTY_NOT_FOUND: Counterparty not found'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_target_id = v_caller_id THEN
        RAISE EXCEPTION 'SELF_BLOCK_NOT_ALLOWED: You cannot block your own account'
            USING ERRCODE = '22023';
    END IF;

    IF v_target_status <> 'active' THEN
        RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Counterparty account is not active'
            USING ERRCODE = '55000';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.user_blocks AS ub
        WHERE ub.blocker_user_id = v_caller_id
          AND ub.blocked_user_id = v_target_id
    ) THEN
        RAISE EXCEPTION 'USER_ALREADY_BLOCKED: User is already blocked'
            USING ERRCODE = '23505';
    END IF;

    SELECT count(*)::int
    INTO v_blocks_1h
    FROM public.audit_logs AS al
    WHERE al.actor_user_id = v_caller_id
      AND al.action = 'user_block.created'
      AND al.created_at >= pg_catalog.now() - interval '1 hour';

    IF v_blocks_1h >= 20 THEN
        RAISE EXCEPTION 'BLOCK_RATE_LIMITED: Too many block requests recently. Please wait before trying again.'
            USING ERRCODE = '54000';
    END IF;

    BEGIN
        INSERT INTO public.user_blocks (
            blocker_user_id,
            blocked_user_id,
            reason
        )
        VALUES (
            v_caller_id,
            v_target_id,
            v_reason
        )
        RETURNING * INTO v_block;
    EXCEPTION
        WHEN unique_violation THEN
            RAISE EXCEPTION 'USER_ALREADY_BLOCKED: User is already blocked'
                USING ERRCODE = '23505';
    END;

    INSERT INTO public.audit_logs (
        actor_user_id,
        actor_role,
        action,
        target_table,
        target_id,
        metadata_jsonb
    )
    VALUES (
        v_caller_id,
        v_caller_role,
        'user_block.created',
        'user_blocks',
        v_block.id,
        pg_catalog.jsonb_build_object(
            'blocked_public_id', v_target_public_id,
            'has_reason', (v_block.reason IS NOT NULL)
        )
    );

    v_response := pg_catalog.jsonb_build_object(
        'block_id', v_block.id,
        'blocked_public_id', v_target_public_id,
        'blocked_display_name', COALESCE(NULLIF(pg_catalog.btrim(v_target_display_name), ''), 'LocalExchange Peer'),
        'reason', v_block.reason,
        'created_at', v_block.created_at
    );

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_id,
            'block_counterparty',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$$;

REVOKE ALL ON FUNCTION public.block_counterparty(TEXT, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.block_counterparty(TEXT, TEXT, UUID)
    TO authenticated;

CREATE OR REPLACE FUNCTION public.unblock_counterparty(
    p_counterparty_public_id TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_id UUID;
    v_caller_public_id TEXT;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_public_id TEXT;
    v_deleted_block_id UUID;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.public_id, pu.account_status, pu.role
    INTO v_caller_id, v_caller_public_id, v_caller_status, v_caller_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    v_public_id := pg_catalog.upper(pg_catalog.btrim(COALESCE(p_counterparty_public_id, '')));
    IF v_public_id !~ '^LEX-[A-Z2-9]{6}$' THEN
        RAISE EXCEPTION 'INVALID_PUBLIC_ID: Valid LocalExchange public ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF v_public_id = v_caller_public_id THEN
        RAISE EXCEPTION 'SELF_UNBLOCK_NOT_ALLOWED: Cannot unblock your own account'
            USING ERRCODE = '22023';
    END IF;

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('block_counterparty:' || v_caller_id::text, 0)
    );

    DELETE FROM public.user_blocks AS ub
    USING public.platform_users AS pu
    WHERE ub.blocker_user_id = v_caller_id
      AND ub.blocked_user_id = pu.id
      AND pu.public_id = v_public_id
    RETURNING ub.id INTO v_deleted_block_id;

    IF v_deleted_block_id IS NOT NULL THEN
        INSERT INTO public.audit_logs (
            actor_user_id,
            actor_role,
            action,
            target_table,
            target_id,
            metadata_jsonb
        )
        VALUES (
            v_caller_id,
            v_caller_role,
            'user_block.removed',
            'user_blocks',
            v_deleted_block_id,
            pg_catalog.jsonb_build_object(
                'unblocked_public_id', v_public_id
            )
        );
    END IF;

    RETURN pg_catalog.jsonb_build_object(
        'unblocked', (v_deleted_block_id IS NOT NULL),
        'already_unblocked', (v_deleted_block_id IS NULL),
        'block_id', v_deleted_block_id,
        'counterparty_public_id', v_public_id
    );
END;
$$;

REVOKE ALL ON FUNCTION public.unblock_counterparty(TEXT)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.unblock_counterparty(TEXT)
    TO authenticated;

CREATE OR REPLACE FUNCTION public.get_my_blocked_users()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_id UUID;
    v_caller_status TEXT;
    v_items JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status
    INTO v_caller_id, v_caller_status
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'block_id', ub.id,
                'blocked_public_id', pu.public_id,
                'blocked_display_name', COALESCE(NULLIF(pg_catalog.btrim(up.display_name), ''), 'LocalExchange Peer'),
                'reason', ub.reason,
                'created_at', ub.created_at
            )
            ORDER BY ub.created_at DESC, ub.id DESC
        ),
        '[]'::jsonb
    )
    INTO v_items
    FROM public.user_blocks AS ub
    JOIN public.platform_users AS pu
      ON pu.id = ub.blocked_user_id
    LEFT JOIN public.user_profiles AS up
      ON up.user_id = pu.id
    WHERE ub.blocker_user_id = v_caller_id;

    RETURN v_items;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_blocked_users()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_blocked_users()
    TO authenticated;

-- ============================================================================
-- 4. Server-Derived Reporting RPCs
-- ============================================================================
CREATE OR REPLACE FUNCTION public.submit_counterparty_report(
    p_reported_public_id TEXT,
    p_category TEXT,
    p_description TEXT,
    p_allocation_id UUID DEFAULT NULL,
    p_conversation_id UUID DEFAULT NULL,
    p_evidence_refs JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_reporter_id UUID;
    v_reporter_public_id TEXT;
    v_reporter_status TEXT;
    v_public_id TEXT;
    v_caller_in_alloc BOOLEAN;
    v_caller_in_conv BOOLEAN;
    v_reported_user_id UUID;
    v_raw JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.public_id, pu.account_status
    INTO v_reporter_id, v_reporter_public_id, v_reporter_status
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_reporter_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_reporter_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    v_public_id := pg_catalog.upper(pg_catalog.btrim(COALESCE(p_reported_public_id, '')));
    IF v_public_id !~ '^LEX-[A-Z2-9]{6}$' THEN
        RAISE EXCEPTION 'INVALID_PUBLIC_ID: Valid LocalExchange public ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF p_allocation_id IS NULL AND p_conversation_id IS NULL THEN
        RAISE EXCEPTION 'INTERACTION_CONTEXT_REQUIRED: Reports must reference a shared allocation or conversation'
            USING ERRCODE = '22023';
    END IF;

    -- Verify caller's own participation BEFORE resolving p_reported_public_id so
    -- non-participants cannot probe whether arbitrary LEX-XXXXXX IDs exist.
    IF p_allocation_id IS NOT NULL THEN
        SELECT EXISTS (
            SELECT 1
            FROM public.match_allocations AS ma
            WHERE ma.id = p_allocation_id
              AND v_reporter_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
        ) INTO v_caller_in_alloc;

        IF NOT v_caller_in_alloc THEN
            RAISE EXCEPTION 'INVALID_ALLOCATION_REF: Reporter and reported user are not participants in allocation'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    IF p_conversation_id IS NOT NULL THEN
        SELECT EXISTS (
            SELECT 1
            FROM public.conversation_participants AS cp
            WHERE cp.conversation_id = p_conversation_id
              AND cp.user_id = v_reporter_id
        ) INTO v_caller_in_conv;

        IF NOT v_caller_in_conv THEN
            RAISE EXCEPTION 'INVALID_CONVERSATION_REF: Reporter and reported user are not participants in conversation'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    IF v_public_id = v_reporter_public_id THEN
        RAISE EXCEPTION 'SELF_REPORT_NOT_ALLOWED: Cannot report your own account'
            USING ERRCODE = '22023';
    END IF;

    SELECT pu.id
    INTO v_reported_user_id
    FROM public.platform_users AS pu
    WHERE pu.public_id = v_public_id;

    IF v_reported_user_id IS NULL THEN
        RAISE EXCEPTION 'REPORTED_USER_NOT_FOUND: Reported user does not exist'
            USING ERRCODE = 'P0002';
    END IF;

    v_raw := public.submit_user_report(
        v_reported_user_id,
        p_category,
        p_description,
        p_allocation_id,
        p_conversation_id,
        p_evidence_refs
    );

    RETURN pg_catalog.jsonb_build_object(
        'id', (v_raw ->> 'id')::uuid,
        'reported_public_id', v_public_id,
        'allocation_id', CASE
            WHEN v_raw ->> 'allocation_id' IS NULL THEN NULL
            ELSE (v_raw ->> 'allocation_id')::uuid
        END,
        'conversation_id', CASE
            WHEN v_raw ->> 'conversation_id' IS NULL THEN NULL
            ELSE (v_raw ->> 'conversation_id')::uuid
        END,
        'category', v_raw ->> 'category',
        'status', v_raw ->> 'status',
        'created_at', (v_raw ->> 'created_at')::timestamptz
    );
END;
$$;

REVOKE ALL ON FUNCTION public.submit_counterparty_report(TEXT, TEXT, TEXT, UUID, UUID, JSONB)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_counterparty_report(TEXT, TEXT, TEXT, UUID, UUID, JSONB)
    TO authenticated;

CREATE OR REPLACE FUNCTION public.get_my_submitted_reports()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_reporter_id UUID;
    v_reporter_status TEXT;
    v_items JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status
    INTO v_reporter_id, v_reporter_status
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_reporter_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_reporter_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'id', ur.id,
                'reported_public_id', pu.public_id,
                'allocation_id', ur.allocation_id,
                'conversation_id', ur.conversation_id,
                'category', ur.category,
                'status', ur.status,
                'description_preview', pg_catalog.left(ur.description, 160),
                'created_at', ur.created_at,
                'updated_at', ur.updated_at
            )
            ORDER BY ur.created_at DESC, ur.id DESC
        ),
        '[]'::jsonb
    )
    INTO v_items
    FROM public.user_reports AS ur
    JOIN public.platform_users AS pu
      ON pu.id = ur.reported_user_id
    WHERE ur.reporter_user_id = v_reporter_id;

    RETURN v_items;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_submitted_reports()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_submitted_reports()
    TO authenticated;

-- ============================================================================
-- 5. Caller-Only Non-Oracle Block Indicator (`is_counterparty_blocked_by_me`)
-- ============================================================================
CREATE OR REPLACE FUNCTION public._build_conversation_summary(
    p_conversation_id UUID,
    p_viewer_user_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT pg_catalog.jsonb_build_object(
        'id', c.id,
        'allocation_id', c.allocation_id,
        'match_request_id', ma.match_request_id,
        'status', c.status,
        'allocation_status', ma.status,
        'allocated_amount_paise', ma.allocated_amount_paise,
        'viewer_is_cash_provider', (ma.cash_provider_user_id = p_viewer_user_id),
        'counterparty_public_id', cp_pu.public_id,
        'counterparty_display_name', cp_up.display_name,
        'counterparty_preferred_city', cp_up.preferred_city,
        'counterparty_reliability_tier', cp_up.reliability_tier,
        'is_counterparty_blocked_by_me', EXISTS (
            SELECT 1
            FROM public.user_blocks AS ub
            WHERE ub.blocker_user_id = p_viewer_user_id
              AND ub.blocked_user_id = cp_pu.id
        ),
        'last_read_at', viewer_cp.last_read_at,
        'is_muted', viewer_cp.is_muted,
        'unread_count', (
            SELECT pg_catalog.count(*)::int
            FROM public.messages AS m
            WHERE m.conversation_id = c.id
              AND m.sender_user_id <> p_viewer_user_id
              AND m.deleted_at IS NULL
              AND m.created_at > COALESCE(viewer_cp.last_read_at, '-infinity'::timestamptz)
        ),
        'last_message_preview', CASE
            WHEN lm.id IS NULL THEN NULL
            WHEN lm.deleted_at IS NOT NULL THEN 'Message deleted'
            ELSE pg_catalog.left(lm.body_text, 120)
        END,
        'last_message_at', lm.created_at,
        'last_message_from_me', CASE
            WHEN lm.id IS NULL THEN NULL
            ELSE (lm.sender_user_id = p_viewer_user_id)
        END,
        'created_at', c.created_at,
        'updated_at', c.updated_at
    )
    FROM public.conversations AS c
    JOIN public.conversation_participants AS viewer_cp
      ON viewer_cp.conversation_id = c.id
     AND viewer_cp.user_id = p_viewer_user_id
    JOIN public.match_allocations AS ma
      ON ma.id = c.allocation_id
    JOIN public.platform_users AS cp_pu
      ON cp_pu.id = CASE
          WHEN ma.cash_provider_user_id = p_viewer_user_id THEN ma.upi_provider_user_id
          ELSE ma.cash_provider_user_id
      END
    JOIN public.user_profiles AS cp_up
      ON cp_up.user_id = cp_pu.id
    LEFT JOIN LATERAL (
        SELECT m.id, m.sender_user_id, m.body_text, m.deleted_at, m.created_at
        FROM public.messages AS m
        WHERE m.conversation_id = c.id
        ORDER BY m.created_at DESC, m.id DESC
        LIMIT 1
    ) AS lm ON true
    WHERE c.id = p_conversation_id
      AND p_viewer_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id);
$$;

REVOKE ALL ON FUNCTION public._build_conversation_summary(UUID, UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._build_conversation_summary(UUID, UUID)
    TO postgres, service_role;

CREATE OR REPLACE FUNCTION public._build_my_match_request_payload(
    p_request_id UUID,
    p_viewer_user_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT pg_catalog.jsonb_build_object(
        'id', mr.id,
        'viewer_role', CASE
            WHEN mr.requester_user_id = p_viewer_user_id THEN 'requester'
            ELSE 'target'
        END,
        'requester_intent_id', mr.requester_intent_id,
        'target_intent_id', mr.target_intent_id,
        'proposed_amount_paise', mr.proposed_amount_paise,
        'status', mr.status,
        'expires_at', mr.expires_at,
        'responded_at', mr.responded_at,
        'created_at', mr.created_at,
        'updated_at', mr.updated_at,
        'requester_have_type', ri.have_type,
        'requester_need_type', ri.need_type,
        'requester_area_label', ri.area_label,
        'target_have_type', ti.have_type,
        'target_need_type', ti.need_type,
        'target_area_label', ti.area_label,
        'counterparty_public_id', cp_pu.public_id,
        'counterparty_display_name', cp_up.display_name,
        'counterparty_preferred_city', cp_up.preferred_city,
        'counterparty_reliability_tier', cp_up.reliability_tier,
        'counterparty_completed_exchanges', cp_up.completed_exchanges_count,
        'is_counterparty_blocked_by_me', EXISTS (
            SELECT 1
            FROM public.user_blocks AS ub
            WHERE ub.blocker_user_id = p_viewer_user_id
              AND ub.blocked_user_id = cp_pu.id
        ),
        'allocation', CASE
            WHEN ma.id IS NULL THEN NULL
            ELSE pg_catalog.jsonb_build_object(
                'id', ma.id,
                'allocated_amount_paise', ma.allocated_amount_paise,
                'status', ma.status,
                'cash_provider_intent_id', ma.cash_provider_intent_id,
                'upi_provider_intent_id', ma.upi_provider_intent_id,
                'viewer_is_cash_provider', (ma.cash_provider_user_id = p_viewer_user_id),
                'reserved_at', ma.reserved_at,
                'reservation_expires_at', ma.reservation_expires_at,
                'completed_at', ma.completed_at,
                'cancelled_at', ma.cancelled_at,
                'cancellation_reason', ma.cancellation_reason,
                'cash_provider_confirmed_at', ma.cash_provider_confirmed_at,
                'upi_provider_confirmed_at', ma.upi_provider_confirmed_at,
                'my_confirmed_at', CASE
                    WHEN ma.cash_provider_user_id = p_viewer_user_id THEN ma.cash_provider_confirmed_at
                    ELSE ma.upi_provider_confirmed_at
                END,
                'peer_confirmed_at', CASE
                    WHEN ma.cash_provider_user_id = p_viewer_user_id THEN ma.upi_provider_confirmed_at
                    ELSE ma.cash_provider_confirmed_at
                END,
                'viewer_has_confirmed', CASE
                    WHEN ma.cash_provider_user_id = p_viewer_user_id THEN (ma.cash_provider_confirmed_at IS NOT NULL)
                    ELSE (ma.upi_provider_confirmed_at IS NOT NULL)
                END,
                'peer_has_confirmed', CASE
                    WHEN ma.cash_provider_user_id = p_viewer_user_id THEN (ma.upi_provider_confirmed_at IS NOT NULL)
                    ELSE (ma.cash_provider_confirmed_at IS NOT NULL)
                END,
                'exchange_session', CASE
                    WHEN es.id IS NULL THEN NULL
                    ELSE pg_catalog.jsonb_build_object(
                        'id', es.id,
                        'status', es.status,
                        'agreed_location_proposal_id', es.agreed_location_proposal_id,
                        'scheduled_meet_at', es.scheduled_meet_at,
                        'created_at', es.created_at,
                        'updated_at', es.updated_at
                    )
                END,
                'dispute', CASE
                    WHEN d.id IS NULL THEN NULL
                    ELSE pg_catalog.jsonb_build_object(
                        'id', d.id,
                        'reason_code', d.reason_code,
                        'description', d.description,
                        'status', d.status,
                        'opened_by_me', (d.opened_by_user_id = p_viewer_user_id),
                        'resolution_summary', d.resolution_summary,
                        'resolved_at', d.resolved_at,
                        'created_at', d.created_at,
                        'updated_at', d.updated_at
                    )
                END,
                'conversation', CASE
                    WHEN c.id IS NULL THEN NULL
                    ELSE pg_catalog.jsonb_build_object(
                        'id', c.id,
                        'allocation_id', c.allocation_id,
                        'status', c.status,
                        'unread_count', (
                            SELECT pg_catalog.count(*)::int
                            FROM public.messages AS m
                            LEFT JOIN public.conversation_participants AS conv_cp
                              ON conv_cp.conversation_id = c.id
                             AND conv_cp.user_id = p_viewer_user_id
                            WHERE m.conversation_id = c.id
                              AND m.sender_user_id <> p_viewer_user_id
                              AND m.deleted_at IS NULL
                              AND m.created_at > COALESCE(conv_cp.last_read_at, '-infinity'::timestamptz)
                        ),
                        'created_at', c.created_at,
                        'updated_at', c.updated_at
                    )
                END,
                'location_proposals', CASE
                    WHEN es.id IS NULL THEN '[]'::jsonb
                    ELSE COALESCE(
                        (
                            SELECT pg_catalog.jsonb_agg(
                                pg_catalog.jsonb_build_object(
                                    'id', lp.id,
                                    'proposed_by_me', (lp.proposed_by_user_id = p_viewer_user_id),
                                    'place_name', lp.place_name,
                                    'place_address', CASE
                                        WHEN lp.status IN ('proposed', 'approved')
                                             AND ma.status IN (
                                                 'reserved', 'meeting_proposed', 'meeting_confirmed',
                                                 'in_progress', 'completed', 'resolved_completed', 'disputed'
                                             )
                                        THEN lp.place_address
                                        ELSE NULL
                                    END,
                                    'google_place_id', CASE
                                        WHEN lp.status IN ('proposed', 'approved')
                                             AND ma.status IN (
                                                 'reserved', 'meeting_proposed', 'meeting_confirmed',
                                                 'in_progress', 'completed', 'resolved_completed', 'disputed'
                                             )
                                        THEN lp.google_place_id
                                        ELSE NULL
                                    END,
                                    'exact_lat', CASE
                                        WHEN lp.status IN ('proposed', 'approved')
                                             AND ma.status IN (
                                                 'reserved', 'meeting_proposed', 'meeting_confirmed',
                                                 'in_progress', 'completed', 'resolved_completed', 'disputed'
                                             )
                                        THEN extensions.ST_Y(lp.exact_point::extensions.geometry)
                                        ELSE NULL
                                    END,
                                    'exact_lng', CASE
                                        WHEN lp.status IN ('proposed', 'approved')
                                             AND ma.status IN (
                                                 'reserved', 'meeting_proposed', 'meeting_confirmed',
                                                 'in_progress', 'completed', 'resolved_completed', 'disputed'
                                             )
                                        THEN extensions.ST_X(lp.exact_point::extensions.geometry)
                                        ELSE NULL
                                    END,
                                    'proposed_meet_at', lp.proposed_meet_at,
                                    'is_public_place_attested', lp.is_public_place_attested,
                                    'status', lp.status,
                                    'responded_by_me', CASE
                                        WHEN lp.responded_by_user_id IS NULL THEN NULL
                                        ELSE (lp.responded_by_user_id = p_viewer_user_id)
                                    END,
                                    'responded_at', lp.responded_at,
                                    'created_at', lp.created_at
                                )
                                ORDER BY
                                    CASE lp.status
                                        WHEN 'approved' THEN 0
                                        WHEN 'proposed' THEN 1
                                        WHEN 'rejected' THEN 2
                                        WHEN 'withdrawn' THEN 3
                                        WHEN 'superseded' THEN 4
                                        ELSE 5
                                    END,
                                    lp.created_at DESC,
                                    lp.id DESC
                            )
                            FROM public.location_proposals AS lp
                            WHERE lp.exchange_session_id = es.id
                        ),
                        '[]'::jsonb
                    )
                END
            )
        END,
        'events', COALESCE(
            (
                SELECT pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object(
                        'id', me.id,
                        'event_type', me.event_type,
                        'actor_is_me', (me.actor_user_id = p_viewer_user_id),
                        'payload', me.payload_jsonb,
                        'created_at', me.created_at
                    )
                    ORDER BY me.created_at DESC, me.id DESC
                )
                FROM public.match_events AS me
                WHERE me.match_request_id = mr.id
                   OR (ma.id IS NOT NULL AND me.allocation_id = ma.id)
            ),
            '[]'::jsonb
        )
    )
    FROM public.match_requests AS mr
    JOIN public.liquidity_intents AS ri ON ri.id = mr.requester_intent_id
    JOIN public.liquidity_intents AS ti ON ti.id = mr.target_intent_id
    JOIN public.platform_users AS cp_pu ON cp_pu.id = CASE
        WHEN mr.requester_user_id = p_viewer_user_id THEN mr.target_user_id
        ELSE mr.requester_user_id
    END
    JOIN public.user_profiles AS cp_up ON cp_up.user_id = cp_pu.id
    LEFT JOIN public.match_allocations AS ma ON ma.match_request_id = mr.id
    LEFT JOIN public.exchange_sessions AS es ON es.allocation_id = ma.id
    LEFT JOIN public.disputes AS d ON d.allocation_id = ma.id
    LEFT JOIN public.conversations AS c ON c.allocation_id = ma.id
    WHERE mr.id = p_request_id
      AND p_viewer_user_id IN (mr.requester_user_id, mr.target_user_id);
$$;

REVOKE ALL ON FUNCTION public._build_my_match_request_payload(UUID, UUID)
    FROM PUBLIC, anon, authenticated;
