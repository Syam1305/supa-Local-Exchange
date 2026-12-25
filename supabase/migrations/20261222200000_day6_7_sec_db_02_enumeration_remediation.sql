-- Stage 4 Day 6-7 Phase 4.4 Forward-Only Security Migration:
-- SEC-DB-02 User Enumeration Protection Remediation (02a, 02b, 02c)
--
-- Scope:
--   1. SEC-DB-02a: Unify nonexistent and inactive/suspended target errors in
--      `public.block_counterparty(...)` under neutral `COUNTERPARTY_UNAVAILABLE`
--      (`SQLSTATE 55000`), removing `COUNTERPARTY_NOT_FOUND` existence disclosure.
--   2. SEC-DB-02b: Check self-block attempts and enforce the existing 20/hour
--      block rate limit under the caller advisory lock BEFORE resolving the
--      target `public_id` in `public.platform_users`.
--   3. SEC-DB-02c: Validate reported target participation in the caller's
--      supplied allocation/conversation inside `public.submit_counterparty_report(...)`
--      BEFORE delegating to `public.submit_user_report(...)`, returning
--      identical `42501` (`INVALID_ALLOCATION_REF` / `INVALID_CONVERSATION_REF`)
--      for nonexistent and non-participant targets.
--   4. Preserve all `SEC-DB-01` direct-table and legacy-RPC restrictions.

-- ============================================================================
-- 1. Precondition Checks
-- ============================================================================
DO $$
BEGIN
    IF to_regclass('public.user_blocks') IS NULL
       OR to_regclass('public.user_reports') IS NULL
       OR to_regclass('public.audit_logs') IS NULL
       OR to_regclass('public.match_allocations') IS NULL
       OR to_regclass('public.conversations') IS NULL
       OR to_regclass('public.conversation_participants') IS NULL
       OR to_regprocedure('public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)') IS NULL
       OR to_regprocedure('public._idempotency_request_hash(jsonb)') IS NULL
       OR to_regprocedure('public._idempotency_prepare(uuid,text,uuid,text,text,text)') IS NULL
       OR to_regprocedure('public._idempotency_store(uuid,text,uuid,text,jsonb)') IS NULL THEN
        RAISE EXCEPTION 'PRECONDITION_FAILED: Required Day 6-7 SEC-DB-02 prerequisites are missing';
    END IF;
END;
$$;

-- ============================================================================
-- 2. Harden public.block_counterparty(...) (SEC-DB-02a & SEC-DB-02b)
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
    v_caller_public_id TEXT;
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

    v_reason := NULLIF(
        pg_catalog.btrim(pg_catalog.regexp_replace(COALESCE(p_reason, ''), '[[:cntrl:]]+', ' ', 'g')),
        ''
    );
    IF v_reason IS NOT NULL AND pg_catalog.char_length(v_reason) > 200 THEN
        RAISE EXCEPTION 'INVALID_REASON: Block reason cannot exceed 200 characters'
            USING ERRCODE = '22023';
    END IF;

    -- Self-block prevention runs BEFORE target lookup or rate-limit consumption.
    IF v_public_id = v_caller_public_id THEN
        RAISE EXCEPTION 'SELF_BLOCK_NOT_ALLOWED: You cannot block your own account'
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

    -- Lock per caller and enforce 20/hour block limit BEFORE looking up target
    -- accounts so rate-limited callers cannot probe active vs inactive/missing IDs.
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('block_counterparty:' || v_caller_id::text, 0)
    );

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

    SELECT pu.id, pu.public_id, pu.account_status, up.display_name
    INTO v_target_id, v_target_public_id, v_target_status, v_target_display_name
    FROM public.platform_users AS pu
    LEFT JOIN public.user_profiles AS up
      ON up.user_id = pu.id
    WHERE pu.public_id = v_public_id;

    -- Neutral error for nonexistent and non-active targets (SEC-DB-02a).
    IF v_target_id IS NULL OR v_target_status <> 'active' THEN
        RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Counterparty is not available'
            USING ERRCODE = '55000';
    END IF;

    IF v_target_id = v_caller_id THEN
        RAISE EXCEPTION 'SELF_BLOCK_NOT_ALLOWED: You cannot block your own account'
            USING ERRCODE = '22023';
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

-- ============================================================================
-- 3. Harden public.submit_counterparty_report(...) (SEC-DB-02c)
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
    v_alloc public.match_allocations%ROWTYPE;
    v_conv public.conversations%ROWTYPE;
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

    -- Verify caller participation (and ref consistency) BEFORE looking up target.
    IF p_allocation_id IS NOT NULL THEN
        SELECT ma.*
        INTO v_alloc
        FROM public.match_allocations AS ma
        WHERE ma.id = p_allocation_id
          AND v_reporter_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id);

        IF NOT FOUND THEN
            RAISE EXCEPTION 'INVALID_ALLOCATION_REF: Reporter and reported user are not participants in allocation'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    IF p_conversation_id IS NOT NULL THEN
        SELECT c.*
        INTO v_conv
        FROM public.conversations AS c
        WHERE c.id = p_conversation_id
          AND EXISTS (
              SELECT 1
              FROM public.conversation_participants AS cp
              WHERE cp.conversation_id = c.id
                AND cp.user_id = v_reporter_id
          );

        IF NOT FOUND THEN
            RAISE EXCEPTION 'INVALID_CONVERSATION_REF: Reporter and reported user are not participants in conversation'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    IF p_allocation_id IS NOT NULL
       AND p_conversation_id IS NOT NULL
       AND v_conv.allocation_id <> p_allocation_id THEN
        RAISE EXCEPTION 'MISMATCHED_REPORT_REFS: Conversation does not belong to supplied allocation'
            USING ERRCODE = '22023';
    END IF;

    IF v_public_id = v_reporter_public_id THEN
        RAISE EXCEPTION 'SELF_REPORT_NOT_ALLOWED: Cannot report your own account'
            USING ERRCODE = '22023';
    END IF;

    SELECT pu.id
    INTO v_reported_user_id
    FROM public.platform_users AS pu
    WHERE pu.public_id = v_public_id;

    -- Verify reported target participates in the caller's reference BEFORE
    -- delegating to submit_user_report, returning identical neutral 42501 for
    -- nonexistent and non-participant public IDs (SEC-DB-02c).
    IF p_allocation_id IS NOT NULL THEN
        IF v_reported_user_id IS NULL
           OR v_reported_user_id NOT IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id) THEN
            RAISE EXCEPTION 'INVALID_ALLOCATION_REF: Reporter and reported user are not participants in allocation'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    IF p_conversation_id IS NOT NULL THEN
        IF v_reported_user_id IS NULL
           OR NOT EXISTS (
               SELECT 1
               FROM public.conversation_participants AS cp_t
               WHERE cp_t.conversation_id = p_conversation_id
                 AND cp_t.user_id = v_reported_user_id
           ) THEN
            RAISE EXCEPTION 'INVALID_CONVERSATION_REF: Reporter and reported user are not participants in conversation'
                USING ERRCODE = '42501';
        END IF;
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

-- ============================================================================
-- 4. Post-Condition Security & SEC-DB-01 Preservation Checks
-- ============================================================================
DO $$
DECLARE
    v_bad_fn_cnt INT;
BEGIN
    SELECT count(*) INTO v_bad_fn_cnt
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN ('block_counterparty', 'submit_counterparty_report')
      AND (
          p.prosecdef <> true
          OR p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR array_to_string(p.proconfig, ',') NOT LIKE '%pg_catalog%'
      );
    IF v_bad_fn_cnt <> 0 THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Updated functions missing pinned SECURITY DEFINER search_path';
    END IF;

    IF pg_catalog.has_table_privilege('public', 'public.user_blocks', 'SELECT')
       OR pg_catalog.has_table_privilege('anon', 'public.user_blocks', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'DELETE')
       OR NOT pg_catalog.has_table_privilege('service_role', 'public.user_blocks', 'SELECT, INSERT, UPDATE, DELETE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: SEC-DB-01 user_blocks privilege invariant broken';
    END IF;

    IF pg_catalog.has_function_privilege('public', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('anon', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('service_role', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: SEC-DB-01 submit_user_report privilege invariant broken';
    END IF;

    IF NOT pg_catalog.has_function_privilege('authenticated', 'public.block_counterparty(text,text,uuid)', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('authenticated', 'public.submit_counterparty_report(text,text,text,uuid,uuid,jsonb)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('anon', 'public.block_counterparty(text,text,uuid)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('anon', 'public.submit_counterparty_report(text,text,text,uuid,uuid,jsonb)', 'EXECUTE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Day 6-7 RPC execute grants invalid';
    END IF;
END;
$$;
