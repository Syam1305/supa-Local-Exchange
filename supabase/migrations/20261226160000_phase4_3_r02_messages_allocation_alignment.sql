-- ============================================================================
-- LocalExchange Stage 4 Phase 4.3 — R-02 Pre-Runtime Hardening
-- Migration: 20261226160000_phase4_3_r02_messages_allocation_alignment.sql
--
-- Forward-only remediation addressing R-02 from
-- `docs/stage4/stage4_phase4_3_migration41_independent_security_review.md`:
--   - Aligns `public.get_admin_user_report_messages(UUID, INT, TIMESTAMPTZ, UUID)`
--     with `public.get_admin_user_report_detail(UUID)` (Migration #41) so both
--     RPCs enforce identical:
--       1. Report-to-conversation association (`conversation_id` / `allocation_id`).
--       2. Both `reporter_user_id` and `reported_user_id` participation in
--          `public.conversation_participants`.
--       3. Allocation-to-conversation alignment when an allocation exists
--          (`v_report.allocation_id IS NULL OR v_conv.allocation_id IS NULL OR
--           v_conv.allocation_id = v_report.allocation_id`).
--       4. Non-self-involvement checks (`private._is_user_report_self_involved`).
--   - Replaces ONLY `public.get_admin_user_report_messages`; leaves Migrations
--     #40, #41, and #01–#39 unmodified.
-- ============================================================================

-- ============================================================================
-- 0. Defensive Preconditions
-- ============================================================================
DO $$
BEGIN
    IF to_regprocedure('private._require_cls02_admin_caller()') IS NULL
       OR to_regprocedure('private._is_user_report_self_involved(uuid,public.user_reports)') IS NULL
       OR to_regprocedure('public.get_admin_user_report_detail(uuid)') IS NULL
       OR to_regprocedure('public.get_admin_user_report_messages(uuid,integer,timestamp with time zone,uuid)') IS NULL THEN
        RAISE EXCEPTION 'PRECONDITION_FAILED: Migrations #40 and #41 objects must exist before applying Migration #42';
    END IF;
END;
$$;

-- ============================================================================
-- 1. R-02: Allocation-Aligned `public.get_admin_user_report_messages(...)`
-- ============================================================================
CREATE OR REPLACE FUNCTION public.get_admin_user_report_messages(
    p_report_id UUID,
    p_limit INT DEFAULT 100,
    p_before_created_at TIMESTAMPTZ DEFAULT NULL,
    p_before_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, private, public, extensions
AS $function$
DECLARE
    v_caller_user_id UUID;
    v_now TIMESTAMPTZ := pg_catalog.now();
    v_limit INT;
    v_report public.user_reports%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_conv public.conversations%ROWTYPE;
    v_has_verified_conv BOOLEAN := false;
    v_reporter_pu public.platform_users%ROWTYPE;
    v_reported_pu public.platform_users%ROWTYPE;
    v_window_start TIMESTAMPTZ;
    v_window_end TIMESTAMPTZ;
    v_window_end_source TEXT;
    v_report_age_exceeds_30_days BOOLEAN := false;
    v_has_outside_lookback BOOLEAN := false;
    v_has_after_window_end BOOLEAN := false;
    v_window_disclosure TEXT := NULL;
    v_messages JSONB := '[]'::jsonb;
    v_has_more BOOLEAN := false;
    v_next_before_created_at TIMESTAMPTZ;
    v_next_before_id UUID;
    v_returned_count INT := 0;
    v_first_msg_at TIMESTAMPTZ;
    v_last_msg_at TIMESTAMPTZ;
BEGIN
    v_caller_user_id := private._require_cls02_admin_caller();

    IF p_report_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_REPORT: Report ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF (p_before_created_at IS NULL) <> (p_before_id IS NULL) THEN
        RAISE EXCEPTION 'INVALID_CURSOR: Both cursor timestamp and cursor ID are required together'
            USING ERRCODE = '22023';
    END IF;

    IF p_limit IS NOT NULL AND p_limit < 1 THEN
        RAISE EXCEPTION 'INVALID_LIMIT: Message page size must be at least 1'
            USING ERRCODE = '22023';
    END IF;
    v_limit := LEAST(COALESCE(p_limit, 100), 100);

    SELECT *
    INTO v_report
    FROM public.user_reports AS ur
    WHERE ur.id = p_report_id;

    IF NOT FOUND
       OR v_report.status = 'appealed'
       OR private._is_user_report_self_involved(v_caller_user_id, v_report) THEN
        RAISE EXCEPTION 'REPORT_ACCESS_DENIED: Report not found or not accessible'
            USING ERRCODE = '42501';
    END IF;

    SELECT * INTO v_reporter_pu FROM public.platform_users WHERE id = v_report.reporter_user_id;
    SELECT * INTO v_reported_pu FROM public.platform_users WHERE id = v_report.reported_user_id;

    -- Resolve the SINGLE conversation & optional allocation consistently with
    -- `public.get_admin_user_report_detail` (Migration #41):
    IF v_report.conversation_id IS NOT NULL THEN
        SELECT *
        INTO v_conv
        FROM public.conversations AS c
        WHERE c.id = v_report.conversation_id;
    END IF;

    IF v_report.allocation_id IS NOT NULL THEN
        SELECT *
        INTO v_alloc
        FROM public.match_allocations AS ma
        WHERE ma.id = v_report.allocation_id;
    ELSIF v_conv.allocation_id IS NOT NULL THEN
        SELECT *
        INTO v_alloc
        FROM public.match_allocations AS ma
        WHERE ma.id = v_conv.allocation_id;
    END IF;

    IF v_conv.id IS NULL AND v_alloc.id IS NOT NULL THEN
        SELECT *
        INTO v_conv
        FROM public.conversations AS c
        WHERE c.allocation_id = v_alloc.id;
    END IF;

    -- R-02: Enforce BOTH report parties participate in `v_conv` AND allocation matches
    -- when `v_report.allocation_id` is supplied (no cross-allocation leakage).
    IF v_conv.id IS NOT NULL THEN
        v_has_verified_conv := (
            EXISTS (
                SELECT 1
                FROM public.conversation_participants AS cp1
                WHERE cp1.conversation_id = v_conv.id
                  AND cp1.user_id = v_report.reporter_user_id
            )
            AND EXISTS (
                SELECT 1
                FROM public.conversation_participants AS cp2
                WHERE cp2.conversation_id = v_conv.id
                  AND cp2.user_id = v_report.reported_user_id
            )
            AND (
                v_report.allocation_id IS NULL
                OR v_conv.allocation_id IS NULL
                OR v_conv.allocation_id = v_report.allocation_id
            )
        );
    END IF;

    -- D3 + D6 UTC inclusive bounds invariant to client session time zone
    v_window_start := v_report.created_at - interval '30 days';
    v_window_end := COALESCE(v_report.resolved_at, v_now);
    v_window_end_source := CASE
        WHEN v_report.resolved_at IS NOT NULL THEN 'resolved_at'
        ELSE 'now'
    END;
    v_report_age_exceeds_30_days := (v_now > v_report.created_at + interval '30 days');

    IF v_has_verified_conv THEN
        v_has_outside_lookback := EXISTS (
            SELECT 1
            FROM public.messages AS m
            WHERE m.conversation_id = v_conv.id
              AND m.created_at < v_window_start
        );

        v_has_after_window_end := EXISTS (
            SELECT 1
            FROM public.messages AS m
            WHERE m.conversation_id = v_conv.id
              AND m.created_at > v_window_end
        );

        WITH candidate_messages AS (
            SELECT
                msg.id,
                msg.sender_user_id,
                msg.body_text,
                msg.deleted_at,
                msg.created_at
            FROM public.messages AS msg
            WHERE msg.conversation_id = v_conv.id
              AND msg.created_at >= v_window_start
              AND msg.created_at <= v_window_end
              AND (
                  p_before_created_at IS NULL
                  OR (msg.created_at, msg.id) < (p_before_created_at, p_before_id)
              )
            ORDER BY msg.created_at DESC, msg.id DESC
            LIMIT (v_limit + 1)
        ),
        numbered AS (
            SELECT
                cm.*,
                row_number() OVER (ORDER BY cm.created_at DESC, cm.id DESC) AS rn
            FROM candidate_messages AS cm
        ),
        page_messages AS (
            SELECT *
            FROM numbered
            WHERE rn <= v_limit
        )
        SELECT
            COALESCE(
                (
                    SELECT pg_catalog.jsonb_agg(
                        pg_catalog.jsonb_build_object(
                            'id', pm.id,
                            'sender_public_id', CASE
                                WHEN pm.sender_user_id = v_report.reporter_user_id THEN v_reporter_pu.public_id
                                WHEN pm.sender_user_id = v_report.reported_user_id THEN v_reported_pu.public_id
                                ELSE 'Unknown'
                            END,
                            'sender_role', CASE
                                WHEN pm.sender_user_id = v_report.reporter_user_id THEN 'reporter'
                                WHEN pm.sender_user_id = v_report.reported_user_id THEN 'reported_user'
                                ELSE 'unknown'
                            END,
                            'body_text', CASE
                                WHEN pm.deleted_at IS NULL THEN pm.body_text
                                ELSE NULL
                            END,
                            'is_deleted', (pm.deleted_at IS NOT NULL),
                            'created_at', pm.created_at
                        )
                        ORDER BY pm.created_at DESC, pm.id DESC
                    )
                    FROM page_messages AS pm
                ),
                '[]'::jsonb
            ),
            (SELECT pg_catalog.count(*)::int FROM candidate_messages) > v_limit,
            (SELECT pm.created_at FROM page_messages AS pm ORDER BY pm.rn DESC LIMIT 1),
            (SELECT pm.id FROM page_messages AS pm ORDER BY pm.rn DESC LIMIT 1),
            (SELECT pg_catalog.count(*)::int FROM page_messages),
            (SELECT pg_catalog.min(pm.created_at) FROM page_messages AS pm),
            (SELECT pg_catalog.max(pm.created_at) FROM page_messages AS pm)
        INTO
            v_messages,
            v_has_more,
            v_next_before_created_at,
            v_next_before_id,
            v_returned_count,
            v_first_msg_at,
            v_last_msg_at;
    END IF;

    IF v_report_age_exceeds_30_days OR v_has_outside_lookback OR v_has_after_window_end THEN
        v_window_disclosure := 'Message inspection is restricted to 30 days before report submission through '
            || CASE
                WHEN v_report.resolved_at IS NOT NULL THEN 'report resolution.'
                ELSE 'the current server inspection time.'
               END
            || CASE
                WHEN v_report_age_exceeds_30_days OR v_has_outside_lookback THEN ' Pre-window messages older than 30 days before submission are excluded and not expanded.'
                ELSE ''
               END
            || CASE
                WHEN v_has_after_window_end THEN ' Messages outside the post-report upper ceiling are excluded.'
                ELSE ''
               END;
    END IF;

    INSERT INTO public.audit_logs (
        actor_user_id,
        actor_role,
        action,
        target_table,
        target_id,
        metadata_jsonb
    ) VALUES (
        v_caller_user_id,
        'admin',
        'user_report.messages_inspected',
        'user_reports',
        v_report.id,
        pg_catalog.jsonb_build_object(
            'conversation_id', CASE WHEN v_has_verified_conv THEN v_conv.id ELSE NULL END,
            'allocation_id', CASE
                WHEN v_has_verified_conv THEN COALESCE(v_report.allocation_id, v_conv.allocation_id)
                ELSE v_report.allocation_id
            END,
            'lookback_days', 30,
            'window_start', v_window_start,
            'window_end', v_window_end,
            'window_end_source', v_window_end_source,
            'report_age_exceeds_30_days', v_report_age_exceeds_30_days,
            'has_messages_outside_lookback', v_has_outside_lookback,
            'has_messages_after_window_end', v_has_after_window_end,
            'returned_count', v_returned_count,
            'first_msg_at', v_first_msg_at,
            'last_msg_at', v_last_msg_at
        )
    );

    RETURN pg_catalog.jsonb_build_object(
        'report_id', v_report.id,
        'conversation_id', CASE WHEN v_has_verified_conv THEN v_conv.id ELSE NULL END,
        'conversation_status', CASE WHEN v_has_verified_conv THEN v_conv.status ELSE NULL END,
        'has_conversation', v_has_verified_conv,
        'lookback_days', 30,
        'window_start', v_window_start,
        'window_end', v_window_end,
        'window_end_source', v_window_end_source,
        'report_age_exceeds_30_days', v_report_age_exceeds_30_days,
        'has_messages_outside_lookback', v_has_outside_lookback,
        'has_messages_after_window_end', v_has_after_window_end,
        'window_disclosure', v_window_disclosure,
        'limit', v_limit,
        'has_more', v_has_more,
        'next_before_created_at', CASE WHEN v_has_more THEN v_next_before_created_at ELSE NULL END,
        'next_before_id', CASE WHEN v_has_more THEN v_next_before_id ELSE NULL END,
        'messages', v_messages
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_admin_user_report_messages(UUID, INT, TIMESTAMPTZ, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_user_report_messages(UUID, INT, TIMESTAMPTZ, UUID)
    TO authenticated;

-- ============================================================================
-- 2. Post-Condition Privilege & Search-Path Verification
-- ============================================================================
DO $$
DECLARE
    v_prosecdef BOOLEAN;
    v_proconfig TEXT[];
BEGIN
    SELECT p.prosecdef, p.proconfig
    INTO v_prosecdef, v_proconfig
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = 'public.get_admin_user_report_messages(uuid,integer,timestamp with time zone,uuid)'::regprocedure;

    IF NOT COALESCE(v_prosecdef, false) OR v_proconfig IS NULL THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: get_admin_user_report_messages must be SECURITY DEFINER with pinned search_path';
    END IF;

    IF pg_catalog.has_function_privilege('public', 'public.get_admin_user_report_messages(uuid,integer,timestamp with time zone,uuid)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('anon', 'public.get_admin_user_report_messages(uuid,integer,timestamp with time zone,uuid)', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('authenticated', 'public.get_admin_user_report_messages(uuid,integer,timestamp with time zone,uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Invalid EXECUTE grants on get_admin_user_report_messages';
    END IF;

    IF pg_catalog.has_table_privilege('authenticated', 'public.messages', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'UPDATE')
       OR pg_catalog.has_table_privilege('anon', 'public.messages', 'SELECT') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Direct client privileges must not exist on public.messages';
    END IF;
END;
$$;
