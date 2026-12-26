-- ============================================================================
-- LocalExchange Stage 4 Phase 4.3 — Migration #40 Security Remediation
-- Migration: 20261226140000_phase4_3_migration40_security_remediation.sql
--
-- Forward-only remediation addressing independent security review findings
-- F-01, F-02, F-03, and F-05 against Migration #40
-- (`20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql`):
--   - F-01: Scope `public.audit_logs` SELECT RLS policy so `user_reports` audit
--           rows are visible ONLY to active non-self AAL2 admins, while
--           preserving existing moderator access to assigned non-self
--           `disputes` audit rows and general admin oversight on other tables.
--   - F-02: Narrow notification outbox exception handling in
--           `public.resolve_user_report` to re-raise cancellation
--           (`57014`), serialization (`40001`), deadlock (`40P01`), and resource
--           exhaustion (`53*`) errors while logging non-PII SQLSTATE
--           diagnostics on isolated notification enqueue failures.
--   - F-03: Validate `p_cursor_priority_rank` in `1..3` and replace the
--           polymorphic `CASE` sort in `public.get_admin_user_reports_queue`
--           with dedicated non-polymorphic sort/filter query branches aligned
--           to `idx_user_reports_priority_queue` and
--           `idx_user_reports_queue_created_desc`.
--   - F-05: Tighten `public.get_admin_user_report_detail` to verify both
--           report parties on the linked conversation, bound
--           `conversation_summary` counts strictly to the D3/D6 window
--           `[created_at - 30 days, COALESCE(resolved_at, now())]`, and exclude
--           appealed and self-involved prior reports from `prior_reports_count`.
-- ============================================================================

-- ============================================================================
-- 0. Defensive Preconditions (Verify Migration #40 Objects Exist)
-- ============================================================================
DO $$
BEGIN
    IF to_regprocedure('private._require_cls02_admin_caller()') IS NULL
       OR to_regprocedure('private._is_user_report_self_involved(uuid,public.user_reports)') IS NULL
       OR to_regprocedure('public._user_report_priority_rank(text)') IS NULL
       OR to_regprocedure('public.get_admin_user_reports_queue(text,text,text,integer,smallint,timestamp with time zone,uuid)') IS NULL
       OR to_regprocedure('public.get_admin_user_report_detail(uuid)') IS NULL
       OR to_regprocedure('public.resolve_user_report(uuid,text,text,uuid)') IS NULL THEN
        RAISE EXCEPTION 'PRECONDITION_FAILED: Migration #40 objects must exist before applying Migration #41';
    END IF;
END;
$$;

-- ============================================================================
-- 1. F-01: Non-Self Admin Audit-Log Scoping for `target_table = 'user_reports'`
-- ============================================================================
CREATE OR REPLACE FUNCTION public.is_admin_non_self_for_user_report(
    p_report_id UUID
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, private, public, extensions
AS $function$
DECLARE
    v_caller_user_id UUID;
    v_report public.user_reports%ROWTYPE;
BEGIN
    IF p_report_id IS NULL OR NOT public.is_admin_user() THEN
        RETURN false;
    END IF;

    v_caller_user_id := public.current_platform_user_id();
    IF v_caller_user_id IS NULL THEN
        RETURN false;
    END IF;

    SELECT *
    INTO v_report
    FROM public.user_reports AS ur
    WHERE ur.id = p_report_id;

    IF NOT FOUND OR v_report.status = 'appealed' THEN
        RETURN false;
    END IF;

    RETURN NOT private._is_user_report_self_involved(v_caller_user_id, v_report);
END;
$function$;

REVOKE ALL ON FUNCTION public.is_admin_non_self_for_user_report(UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_admin_non_self_for_user_report(UUID)
    TO authenticated;

-- Tighten `audit_logs_select_mod_or_admin`:
--   * Active AAL2 admins may read `user_reports` audit rows ONLY when
--     non-self-involved (`is_admin_non_self_for_user_report(target_id)`), and
--     continue reading all other audit categories.
--   * Active AAL2 moderators remain strictly scoped to assigned, non-self
--     `disputes` audit rows (never `user_reports`), preserving M6-A and
--     all existing audit immutability triggers/revocations.
DROP POLICY IF EXISTS audit_logs_select_mod_or_admin ON public.audit_logs;
CREATE POLICY audit_logs_select_mod_or_admin
    ON public.audit_logs FOR SELECT TO authenticated
    USING (
        (
            public.is_admin_user()
            AND (
                target_table IS DISTINCT FROM 'user_reports'
                OR (
                    target_id IS NOT NULL
                    AND public.is_admin_non_self_for_user_report(target_id)
                )
            )
        )
        OR (
            public.is_moderator_or_admin()
            AND target_table = 'disputes'
            AND target_id IS NOT NULL
            AND EXISTS (
                SELECT 1
                FROM public.disputes AS d
                JOIN public.match_allocations AS ma ON ma.id = d.allocation_id
                WHERE d.id = audit_logs.target_id
                  AND d.status IN (
                      'under_review',
                      'appealed',
                      'resolved_completed',
                      'resolved_cancelled',
                      'closed'
                  )
                  AND d.assigned_moderator_id = public.current_platform_user_id()
                  AND d.opened_by_user_id <> public.current_platform_user_id()
                  AND public.current_platform_user_id() NOT IN (
                      ma.cash_provider_user_id,
                      ma.upi_provider_user_id
                  )
            )
        )
    );

-- ============================================================================
-- 2. F-03: Queue Cursor Priority Rank Validation & Non-Polymorphic Sort Plans
-- ============================================================================
CREATE OR REPLACE FUNCTION public.get_admin_user_reports_queue(
    p_status_filter TEXT DEFAULT 'active',
    p_category_filter TEXT DEFAULT 'all',
    p_sort_order TEXT DEFAULT 'priority_desc',
    p_limit INT DEFAULT 25,
    p_cursor_priority_rank SMALLINT DEFAULT NULL,
    p_cursor_created_at TIMESTAMPTZ DEFAULT NULL,
    p_cursor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, private, public, extensions
AS $function$
DECLARE
    v_caller_user_id UUID;
    v_status_filter TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_status_filter, 'active')));
    v_category_filter TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_category_filter, 'all')));
    v_sort_order TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_sort_order, 'priority_desc')));
    v_limit INT;
    v_status_pred TEXT;
    v_category_pred TEXT;
    v_cursor_pred TEXT;
    v_order_clause TEXT;
    v_fc_order_clause TEXT;
    v_sql TEXT;
    v_items JSONB := '[]'::jsonb;
    v_has_more BOOLEAN := false;
    v_next_priority_rank SMALLINT;
    v_next_created_at TIMESTAMPTZ;
    v_next_id UUID;
BEGIN
    v_caller_user_id := private._require_cls02_admin_caller();

    -- D4: `'appealed'` is explicitly excluded (appeals out of scope for CLS-02 Part 2)
    IF v_status_filter NOT IN (
        'active',
        'submitted',
        'under_review',
        'resolved',
        'resolved_action_taken',
        'resolved_dismissed',
        'all'
    ) THEN
        RAISE EXCEPTION 'INVALID_REPORT_FILTER: Unsupported report status filter'
            USING ERRCODE = '22023';
    END IF;

    IF v_category_filter NOT IN (
        'all',
        'no_show',
        'harassment',
        'suspected_fraud',
        'unsafe_location',
        'off_platform_solicitation',
        'other'
    ) THEN
        RAISE EXCEPTION 'INVALID_REPORT_FILTER: Unsupported report category filter'
            USING ERRCODE = '22023';
    END IF;

    IF v_sort_order NOT IN ('priority_desc', 'newest', 'oldest') THEN
        RAISE EXCEPTION 'INVALID_REPORT_FILTER: Unsupported sort order'
            USING ERRCODE = '22023';
    END IF;

    IF p_limit IS NOT NULL AND p_limit < 1 THEN
        RAISE EXCEPTION 'INVALID_LIMIT: Queue page size must be at least 1'
            USING ERRCODE = '22023';
    END IF;
    v_limit := LEAST(COALESCE(p_limit, 25), 50);

    -- F-03: Enforce valid computed priority rank range whenever supplied
    IF p_cursor_priority_rank IS NOT NULL AND p_cursor_priority_rank NOT IN (1, 2, 3) THEN
        RAISE EXCEPTION 'INVALID_CURSOR: Priority rank cursor must be between 1 and 3'
            USING ERRCODE = '22023';
    END IF;

    IF v_sort_order = 'priority_desc' THEN
        IF NOT (
            (p_cursor_priority_rank IS NULL AND p_cursor_created_at IS NULL AND p_cursor_id IS NULL)
            OR (p_cursor_priority_rank IS NOT NULL AND p_cursor_created_at IS NOT NULL AND p_cursor_id IS NOT NULL)
        ) THEN
            RAISE EXCEPTION 'INVALID_CURSOR: Priority rank, created_at, and id cursor fields must be supplied together'
                USING ERRCODE = '22023';
        END IF;
    ELSE
        IF (p_cursor_created_at IS NULL) <> (p_cursor_id IS NULL) THEN
            RAISE EXCEPTION 'INVALID_CURSOR: Both cursor timestamp and cursor ID are required together'
                USING ERRCODE = '22023';
        END IF;
    END IF;

    -- Build static non-polymorphic predicates & ORDER BY clauses using ONLY
    -- fixed literal SQL fragments; all caller-supplied values remain bound ($1..$7)
    -- so PostgreSQL can plan against `idx_user_reports_priority_queue` (active +
    -- priority_desc) and `idx_user_reports_queue_created_desc` (single status + newest).
    v_status_pred := CASE v_status_filter
        WHEN 'active' THEN
            $sql$ur.status IN ('submitted', 'under_review')$sql$
        WHEN 'resolved' THEN
            $sql$ur.status IN ('resolved_action_taken', 'resolved_dismissed')$sql$
        WHEN 'all' THEN
            $sql$ur.status IN ('submitted', 'under_review', 'resolved_action_taken', 'resolved_dismissed')$sql$
        ELSE
            $sql$ur.status = $2$sql$
    END;

    v_category_pred := CASE
        WHEN v_category_filter = 'all' THEN $sql$TRUE$sql$
        ELSE $sql$ur.category = $3$sql$
    END;

    IF v_sort_order = 'priority_desc' THEN
        v_cursor_pred := CASE
            WHEN p_cursor_id IS NULL THEN $sql$TRUE$sql$
            ELSE $sql$(public._user_report_priority_rank(ur.category), ur.created_at, ur.id) > ($4, $5, $6)$sql$
        END;
        v_order_clause := $sql$public._user_report_priority_rank(ur.category) ASC, ur.created_at ASC, ur.id ASC$sql$;
        v_fc_order_clause := $sql$fc.priority_rank ASC, fc.created_at ASC, fc.id ASC$sql$;
    ELSIF v_sort_order = 'newest' THEN
        v_cursor_pred := CASE
            WHEN p_cursor_id IS NULL THEN $sql$TRUE$sql$
            ELSE $sql$(ur.created_at, ur.id) < ($5, $6)$sql$
        END;
        v_order_clause := $sql$ur.created_at DESC, ur.id DESC$sql$;
        v_fc_order_clause := $sql$fc.created_at DESC, fc.id DESC$sql$;
    ELSE
        v_cursor_pred := CASE
            WHEN p_cursor_id IS NULL THEN $sql$TRUE$sql$
            ELSE $sql$(ur.created_at, ur.id) > ($5, $6)$sql$
        END;
        v_order_clause := $sql$ur.created_at ASC, ur.id ASC$sql$;
        v_fc_order_clause := $sql$fc.created_at ASC, fc.id ASC$sql$;
    END IF;

    v_sql := pg_catalog.format($q$
        WITH filtered_candidates AS (
            SELECT
                ur.id,
                ur.category,
                public._user_report_priority_rank(ur.category) AS priority_rank,
                CASE public._user_report_priority_rank(ur.category)
                    WHEN 1 THEN 'high'
                    WHEN 2 THEN 'medium'
                    ELSE 'standard'
                END AS priority,
                ur.status,
                pg_catalog.left(ur.description, 140) AS description_preview,
                rep_pu.public_id AS reporter_public_id,
                tgt_pu.public_id AS reported_public_id,
                ur.allocation_id,
                COALESCE(ur.conversation_id, alloc_conv.id) AS resolved_conversation_id,
                (ur.allocation_id IS NOT NULL) AS has_allocation_context,
                (ur.conversation_id IS NOT NULL OR alloc_conv.id IS NOT NULL) AS has_conversation_context,
                (d.id IS NOT NULL) AS has_linked_dispute,
                (ur.reviewed_by_admin_id = $1) AS reviewed_by_me,
                adm_pu.public_id AS reviewed_by_admin_public_id,
                ur.review_started_at,
                ur.resolved_at,
                ur.created_at,
                ur.updated_at
            FROM public.user_reports AS ur
            JOIN public.platform_users AS rep_pu
              ON rep_pu.id = ur.reporter_user_id
            JOIN public.platform_users AS tgt_pu
              ON tgt_pu.id = ur.reported_user_id
            LEFT JOIN public.platform_users AS adm_pu
              ON adm_pu.id = ur.reviewed_by_admin_id
            LEFT JOIN public.match_allocations AS ma
              ON ma.id = ur.allocation_id
            LEFT JOIN public.conversations AS alloc_conv
              ON alloc_conv.allocation_id = ur.allocation_id
            LEFT JOIN public.conversations AS direct_conv
              ON direct_conv.id = ur.conversation_id
            LEFT JOIN public.disputes AS d
              ON d.allocation_id = ur.allocation_id
            WHERE %s
              AND %s
              AND ur.reporter_user_id <> $1
              AND ur.reported_user_id <> $1
              AND (ma.id IS NULL OR $1 NOT IN (ma.cash_provider_user_id, ma.upi_provider_user_id))
              AND (
                  direct_conv.id IS NULL
                  OR NOT EXISTS (
                      SELECT 1
                      FROM public.conversation_participants AS cp
                      WHERE cp.conversation_id = direct_conv.id
                        AND cp.user_id = $1
                  )
              )
              AND (
                  alloc_conv.id IS NULL
                  OR NOT EXISTS (
                      SELECT 1
                      FROM public.conversation_participants AS cp
                      WHERE cp.conversation_id = alloc_conv.id
                        AND cp.user_id = $1
                  )
              )
              AND %s
            ORDER BY %s
            LIMIT ($7 + 1)
        ),
        numbered AS (
            SELECT
                fc.*,
                row_number() OVER (ORDER BY %s) AS rn
            FROM filtered_candidates AS fc
        ),
        page_rows AS (
            SELECT *
            FROM numbered
            WHERE rn <= $7
        )
        SELECT
            COALESCE(
                (
                    SELECT pg_catalog.jsonb_agg(
                        pg_catalog.jsonb_build_object(
                            'id', pr.id,
                            'category', pr.category,
                            'priority', pr.priority,
                            'priority_rank', pr.priority_rank,
                            'status', pr.status,
                            'description_preview', pr.description_preview,
                            'reporter_public_id', pr.reporter_public_id,
                            'reported_public_id', pr.reported_public_id,
                            'allocation_id', pr.allocation_id,
                            'conversation_id', pr.resolved_conversation_id,
                            'has_allocation_context', pr.has_allocation_context,
                            'has_conversation_context', pr.has_conversation_context,
                            'has_linked_dispute', pr.has_linked_dispute,
                            'reviewed_by_me', pr.reviewed_by_me,
                            'reviewed_by_admin_public_id', pr.reviewed_by_admin_public_id,
                            'review_started_at', pr.review_started_at,
                            'resolved_at', pr.resolved_at,
                            'created_at', pr.created_at,
                            'updated_at', pr.updated_at
                        )
                        ORDER BY pr.rn ASC
                    )
                    FROM page_rows AS pr
                ),
                '[]'::jsonb
            ),
            (SELECT pg_catalog.count(*)::int FROM filtered_candidates) > $7,
            (SELECT pr.priority_rank FROM page_rows AS pr ORDER BY pr.rn DESC LIMIT 1),
            (SELECT pr.created_at FROM page_rows AS pr ORDER BY pr.rn DESC LIMIT 1),
            (SELECT pr.id FROM page_rows AS pr ORDER BY pr.rn DESC LIMIT 1)
    $q$, v_status_pred, v_category_pred, v_cursor_pred, v_order_clause, v_fc_order_clause);

    EXECUTE v_sql
    INTO v_items, v_has_more, v_next_priority_rank, v_next_created_at, v_next_id
    USING v_caller_user_id, v_status_filter, v_category_filter, p_cursor_priority_rank, p_cursor_created_at, p_cursor_id, v_limit;

    RETURN pg_catalog.jsonb_build_object(
        'items', v_items,
        'status_filter', v_status_filter,
        'category_filter', v_category_filter,
        'sort_order', v_sort_order,
        'limit', v_limit,
        'has_more', v_has_more,
        'next_cursor', CASE
            WHEN v_has_more THEN pg_catalog.jsonb_build_object(
                'priority_rank', CASE WHEN v_sort_order = 'priority_desc' THEN v_next_priority_rank ELSE NULL END,
                'created_at', v_next_created_at,
                'id', v_next_id
            )
            ELSE NULL
        END
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_admin_user_reports_queue(TEXT, TEXT, TEXT, INT, SMALLINT, TIMESTAMPTZ, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_user_reports_queue(TEXT, TEXT, TEXT, INT, SMALLINT, TIMESTAMPTZ, UUID)
    TO authenticated;

-- ============================================================================
-- 3. F-05: Scoped Detail Conversation Summary & Prior-Reports Aggregation
-- ============================================================================
CREATE OR REPLACE FUNCTION public.get_admin_user_report_detail(
    p_report_id UUID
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
    v_report public.user_reports%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_dispute public.disputes%ROWTYPE;
    v_conv public.conversations%ROWTYPE;
    v_has_verified_conv BOOLEAN := false;
    v_reporter_pu public.platform_users%ROWTYPE;
    v_reported_pu public.platform_users%ROWTYPE;
    v_admin_pu public.platform_users%ROWTYPE;
    v_reporter_up public.user_profiles%ROWTYPE;
    v_reported_up public.user_profiles%ROWTYPE;
    v_priority_rank SMALLINT;
    v_priority_label TEXT;
    v_prior_reports_count INT := 0;
    v_proposals JSONB := '[]'::jsonb;
    v_timeline JSONB := '[]'::jsonb;
    v_timeline_truncated BOOLEAN := false;
    v_window_start TIMESTAMPTZ;
    v_window_end TIMESTAMPTZ;
    v_total_messages_count INT := 0;
    v_deleted_messages_count INT := 0;
BEGIN
    v_caller_user_id := private._require_cls02_admin_caller();

    IF p_report_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_REPORT: Report ID is required'
            USING ERRCODE = '22023';
    END IF;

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

    -- F-05: Verify BOTH report parties participate in the linked conversation (and
    -- allocation matches if present) before exposing any conversation summary.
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

    SELECT * INTO v_reporter_pu FROM public.platform_users WHERE id = v_report.reporter_user_id;
    SELECT * INTO v_reported_pu FROM public.platform_users WHERE id = v_report.reported_user_id;
    SELECT * INTO v_reporter_up FROM public.user_profiles WHERE user_id = v_report.reporter_user_id;
    SELECT * INTO v_reported_up FROM public.user_profiles WHERE user_id = v_report.reported_user_id;

    IF v_report.reviewed_by_admin_id IS NOT NULL THEN
        SELECT * INTO v_admin_pu FROM public.platform_users WHERE id = v_report.reviewed_by_admin_id;
    END IF;

    v_priority_rank := public._user_report_priority_rank(v_report.category);
    v_priority_label := CASE v_priority_rank
        WHEN 1 THEN 'high'
        WHEN 2 THEN 'medium'
        ELSE 'standard'
    END;

    -- F-05: Exclude legacy 'appealed' rows AND any prior report where caller is
    -- self-involved via reporter, allocation, or conversation participation.
    SELECT pg_catalog.count(*)::int
    INTO v_prior_reports_count
    FROM public.user_reports AS ur2
    WHERE ur2.reported_user_id = v_report.reported_user_id
      AND ur2.id <> v_report.id
      AND ur2.status <> 'appealed'
      AND NOT private._is_user_report_self_involved(v_caller_user_id, ur2);

    IF v_alloc.id IS NOT NULL THEN
        SELECT * INTO v_dispute FROM public.disputes WHERE allocation_id = v_alloc.id;
        SELECT * INTO v_session FROM public.exchange_sessions WHERE allocation_id = v_alloc.id;

        IF v_session.id IS NOT NULL THEN
            -- Public venue name & timestamps only; exact_point, street address, and google_place_id redacted
            SELECT COALESCE(
                pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object(
                        'id', lp.id,
                        'status', lp.status,
                        'place_name', lp.place_name,
                        'proposed_by_role', CASE
                            WHEN lp.proposed_by_user_id = v_report.reporter_user_id THEN 'reporter'
                            WHEN lp.proposed_by_user_id = v_report.reported_user_id THEN 'reported_user'
                            ELSE 'unknown'
                        END,
                        'proposed_meet_at', lp.proposed_meet_at,
                        'is_public_place_attested', lp.is_public_place_attested,
                        'responded_at', lp.responded_at,
                        'created_at', lp.created_at
                    )
                    ORDER BY lp.created_at ASC, lp.id ASC
                ),
                '[]'::jsonb
            )
            INTO v_proposals
            FROM public.location_proposals AS lp
            WHERE lp.exchange_session_id = v_session.id
              AND lp.status IN ('proposed', 'approved');
        END IF;

        WITH bounded_events AS (
            SELECT
                me.id,
                me.event_type,
                me.actor_user_id,
                me.payload_jsonb,
                me.created_at,
                row_number() OVER (ORDER BY me.created_at ASC, me.id ASC) AS rn
            FROM public.match_events AS me
            WHERE me.allocation_id = v_alloc.id
               OR me.match_request_id = v_alloc.match_request_id
            ORDER BY me.created_at ASC, me.id ASC
            LIMIT 101
        )
        SELECT
            COALESCE(
                (
                    SELECT pg_catalog.jsonb_agg(
                        pg_catalog.jsonb_build_object(
                            'id', be.id,
                            'event_type', be.event_type,
                            'actor_role', CASE
                                WHEN be.actor_user_id IS NULL THEN 'system'
                                WHEN be.actor_user_id = v_report.reporter_user_id THEN 'reporter'
                                WHEN be.actor_user_id = v_report.reported_user_id THEN 'reported_user'
                                ELSE 'moderator'
                            END,
                            'payload', be.payload_jsonb,
                            'created_at', be.created_at
                        )
                        ORDER BY be.created_at ASC, be.id ASC
                    )
                    FROM bounded_events AS be
                    WHERE be.rn <= 100
                ),
                '[]'::jsonb
            ),
            (SELECT pg_catalog.count(*)::int > 100 FROM bounded_events)
        INTO v_timeline, v_timeline_truncated;
    END IF;

    -- F-05: Scope conversation_summary counts strictly to the D3/D6 interval
    -- `[report.created_at - 30 days, COALESCE(report.resolved_at, now())]` so
    -- unrelated pre-lookback or post-resolution activity is not disclosed.
    IF v_has_verified_conv THEN
        v_window_start := v_report.created_at - interval '30 days';
        v_window_end := COALESCE(v_report.resolved_at, v_now);

        SELECT
            pg_catalog.count(*)::int,
            pg_catalog.count(*) FILTER (WHERE m.deleted_at IS NOT NULL)::int
        INTO v_total_messages_count, v_deleted_messages_count
        FROM public.messages AS m
        WHERE m.conversation_id = v_conv.id
          AND m.created_at >= v_window_start
          AND m.created_at <= v_window_end;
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
        'user_report.detail_viewed',
        'user_reports',
        v_report.id,
        pg_catalog.jsonb_build_object(
            'report_category', v_report.category,
            'report_status', v_report.status,
            'has_allocation', (v_alloc.id IS NOT NULL),
            'has_conversation', v_has_verified_conv
        )
    );

    RETURN pg_catalog.jsonb_build_object(
        'report', pg_catalog.jsonb_build_object(
            'id', v_report.id,
            'category', v_report.category,
            'priority', v_priority_label,
            'priority_rank', v_priority_rank,
            'status', v_report.status,
            'description', v_report.description,
            'evidence_refs', v_report.evidence_refs_jsonb,
            'resolution_notes', v_report.resolution_notes,
            'reviewed_by_admin_public_id', v_admin_pu.public_id,
            'review_started_at', v_report.review_started_at,
            'resolved_at', v_report.resolved_at,
            'created_at', v_report.created_at,
            'updated_at', v_report.updated_at
        ),
        'reporter', pg_catalog.jsonb_build_object(
            'public_id', v_reporter_pu.public_id,
            'display_name', v_reporter_up.display_name,
            'preferred_city', v_reporter_up.preferred_city,
            'account_status', v_reporter_pu.account_status,
            'reliability_tier', v_reporter_up.reliability_tier,
            'completed_exchanges_count', v_reporter_up.completed_exchanges_count,
            'cancelled_allocations_count', v_reporter_up.cancelled_allocations_count,
            'disputed_allocations_count', v_reporter_up.disputed_allocations_count
        ),
        'reported_user', pg_catalog.jsonb_build_object(
            'public_id', v_reported_pu.public_id,
            'display_name', v_reported_up.display_name,
            'preferred_city', v_reported_up.preferred_city,
            'account_status', v_reported_pu.account_status,
            'reliability_tier', v_reported_up.reliability_tier,
            'completed_exchanges_count', v_reported_up.completed_exchanges_count,
            'cancelled_allocations_count', v_reported_up.cancelled_allocations_count,
            'disputed_allocations_count', v_reported_up.disputed_allocations_count,
            'prior_reports_count', v_prior_reports_count
        ),
        'allocation', CASE
            WHEN v_alloc.id IS NULL THEN NULL
            ELSE pg_catalog.jsonb_build_object(
                'id', v_alloc.id,
                'match_request_id', v_alloc.match_request_id,
                'allocated_amount_paise', v_alloc.allocated_amount_paise,
                'status', v_alloc.status,
                'reserved_at', v_alloc.reserved_at,
                'completed_at', v_alloc.completed_at,
                'cancelled_at', v_alloc.cancelled_at,
                'cancellation_reason', v_alloc.cancellation_reason,
                'linked_dispute_id', v_dispute.id,
                'linked_dispute_status', v_dispute.status
            )
        END,
        'session', CASE
            WHEN v_session.id IS NULL THEN NULL
            ELSE pg_catalog.jsonb_build_object(
                'id', v_session.id,
                'status', v_session.status,
                'scheduled_meet_at', v_session.scheduled_meet_at,
                'agreed_location_proposal_id', v_session.agreed_location_proposal_id,
                'proposals', v_proposals
            )
        END,
        'timeline', v_timeline,
        'timeline_truncated', v_timeline_truncated,
        'conversation_summary', CASE
            WHEN NOT v_has_verified_conv THEN NULL
            ELSE pg_catalog.jsonb_build_object(
                'id', v_conv.id,
                'status', v_conv.status,
                'total_messages_count', v_total_messages_count,
                'deleted_messages_count', v_deleted_messages_count,
                'has_messages', (v_total_messages_count > 0)
            )
        END
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_admin_user_report_detail(UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_user_report_detail(UUID)
    TO authenticated;

-- ============================================================================
-- 4. F-02: Narrowed Notification Exception Handling in `resolve_user_report`
-- ============================================================================
CREATE OR REPLACE FUNCTION public.resolve_user_report(
    p_report_id UUID,
    p_outcome TEXT,
    p_resolution_notes TEXT,
    p_idempotency_key UUID DEFAULT NULL::uuid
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
    v_outcome TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_outcome, '')));
    v_notes TEXT := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_resolution_notes, ''), '[[:cntrl:]]+', ' ', 'g')
    );
    v_request_hash TEXT;
    v_replayed_payload JSONB;
    v_report public.user_reports%ROWTYPE;
    v_admin_pu public.platform_users%ROWTYPE;
    v_review_started_at TIMESTAMPTZ;
    v_resolved_at TIMESTAMPTZ;
    v_notification_enqueued BOOLEAN := false;
    v_notification_error_sqlstate TEXT := NULL;
    v_response JSONB;
BEGIN
    v_caller_user_id := private._require_cls02_admin_caller();

    IF p_report_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_REPORT: Report ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF v_outcome NOT IN ('resolved_action_taken', 'resolved_dismissed') THEN
        RAISE EXCEPTION 'INVALID_RESOLUTION_OUTCOME: Outcome must be resolved_action_taken or resolved_dismissed'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_notes) < 10
       OR pg_catalog.char_length(v_notes) > 2000 THEN
        RAISE EXCEPTION 'INVALID_RESOLUTION_NOTES: Resolution notes must be between 10 and 2000 characters'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'resolve_user_report',
                p_report_id,
                v_outcome,
                v_notes
            )
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'resolve_user_report',
            p_idempotency_key,
            v_request_hash,
            NULL,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different resolution parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN v_replayed_payload;
        END IF;
    END IF;

    -- Lock report -> optional allocation deterministically
    SELECT *
    INTO v_report
    FROM public.user_reports AS ur
    WHERE ur.id = p_report_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'REPORT_ACCESS_DENIED: Report not found or not accessible'
            USING ERRCODE = '42501';
    END IF;

    IF v_report.allocation_id IS NOT NULL THEN
        PERFORM 1
        FROM public.match_allocations AS ma
        WHERE ma.id = v_report.allocation_id
        FOR SHARE;
    END IF;

    IF private._is_user_report_self_involved(v_caller_user_id, v_report) THEN
        RAISE EXCEPTION 'REPORT_ACCESS_DENIED: Report not found or not accessible'
            USING ERRCODE = '42501';
    END IF;

    IF v_report.status = 'appealed' THEN
        RAISE EXCEPTION 'REPORT_ACCESS_DENIED: Appeals workflow is out of scope for CLS-02 Part 2'
            USING ERRCODE = '42501';
    END IF;

    IF v_report.status NOT IN ('submitted', 'under_review') THEN
        RAISE EXCEPTION 'REPORT_ALREADY_RESOLVED: Report is already in status %', v_report.status
            USING ERRCODE = '55000';
    END IF;

    v_resolved_at := GREATEST(v_now, v_report.created_at);
    v_review_started_at := COALESCE(v_report.review_started_at, v_resolved_at);

    UPDATE public.user_reports
    SET status = v_outcome,
        reviewed_by_admin_id = v_caller_user_id,
        review_started_at = v_review_started_at,
        resolution_notes = v_notes,
        resolved_at = v_resolved_at
    WHERE id = v_report.id
      AND status = v_report.status;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'CONCURRENT_REPORT_MODIFICATION: Report status changed concurrently'
            USING ERRCODE = '55000';
    END IF;

    -- D4 + F-02: Fault-isolated generic reporter notification.
    -- Cancellation (`57014`), serialization (`40001`), deadlock (`40P01`), and
    -- resource exhaustion (`53*`) errors MUST abort the transaction rather than
    -- masquerading as isolated notification failures. Other enqueue failures
    -- leave the resolution committed and log non-PII SQLSTATE diagnostics.
    BEGIN
        INSERT INTO public.notification_events (
            recipient_user_id,
            event_type,
            title,
            body,
            payload_jsonb,
            dedup_key
        ) VALUES (
            v_report.reporter_user_id,
            'user_report_resolved',
            'Report Update: Resolved',
            CASE
                WHEN v_outcome = 'resolved_action_taken' THEN 'Status: Action taken.'
                ELSE 'Status: No action taken.'
            END,
            pg_catalog.jsonb_build_object(
                'report_id', v_report.id,
                'status_label', 'Resolved',
                'outcome_label', CASE
                    WHEN v_outcome = 'resolved_action_taken' THEN 'Action taken'
                    ELSE 'No action taken'
                END
            ),
            'user_report_resolved:' || v_report.id::text
        )
        ON CONFLICT (dedup_key) DO NOTHING;

        v_notification_enqueued := true;
    EXCEPTION
        WHEN query_canceled OR serialization_failure OR deadlock_detected THEN
            RAISE;
        WHEN OTHERS THEN
            v_notification_error_sqlstate := SQLSTATE;
            IF pg_catalog.left(COALESCE(v_notification_error_sqlstate, ''), 2) = '53' THEN
                RAISE;
            END IF;
            v_notification_enqueued := false;
            RAISE WARNING 'USER_REPORT_NOTIFICATION_ENQUEUE_FAILED (report_id: %, sqlstate: %)',
                v_report.id, v_notification_error_sqlstate;
    END;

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
        CASE
            WHEN v_outcome = 'resolved_action_taken' THEN 'user_report.resolved_action_taken'
            ELSE 'user_report.resolved_dismissed'
        END,
        'user_reports',
        v_report.id,
        pg_catalog.jsonb_build_object(
            'report_category', v_report.category,
            'previous_status', v_report.status,
            'outcome', v_outcome,
            'resolution_notes_length', pg_catalog.char_length(v_notes),
            'notification_enqueued', v_notification_enqueued,
            'notification_error_sqlstate', v_notification_error_sqlstate
        )
    );

    SELECT * INTO v_admin_pu FROM public.platform_users WHERE id = v_caller_user_id;

    v_response := pg_catalog.jsonb_build_object(
        'report_id', v_report.id,
        'status', v_outcome,
        'review_started_at', v_review_started_at,
        'resolved_at', v_resolved_at,
        'reviewed_by_admin_public_id', v_admin_pu.public_id,
        'resolution_notes', v_notes,
        'notification_enqueued', v_notification_enqueued
    );

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'resolve_user_report',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$;

REVOKE ALL ON FUNCTION public.resolve_user_report(UUID, TEXT, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_user_report(UUID, TEXT, TEXT, UUID)
    TO authenticated;

-- ============================================================================
-- 5. Post-Condition Security & Policy Verification
-- ============================================================================
DO $$
DECLARE
    v_fn_sig TEXT;
    v_fn_sigs TEXT[] := ARRAY[
        'public.is_admin_non_self_for_user_report(uuid)',
        'public.get_admin_user_reports_queue(text,text,text,integer,smallint,timestamp with time zone,uuid)',
        'public.get_admin_user_report_detail(uuid)',
        'public.get_admin_user_report_messages(uuid,integer,timestamp with time zone,uuid)',
        'public.start_user_report_review(uuid,uuid)',
        'public.resolve_user_report(uuid,text,text,uuid)'
    ];
    v_prosecdef BOOLEAN;
    v_proconfig TEXT[];
    v_audit_qual TEXT;
BEGIN
    -- Verify hardened `audit_logs` policy scopes BOTH disputes (moderators) and user_reports (non-self admins)
    SELECT pg_catalog.pg_get_expr(polqual, polrelid)
    INTO v_audit_qual
    FROM pg_catalog.pg_policy
    WHERE polrelid = 'public.audit_logs'::regclass
      AND polname = 'audit_logs_select_mod_or_admin';

    IF v_audit_qual IS NULL
       OR v_audit_qual !~ 'target_table.*disputes'
       OR v_audit_qual !~ 'is_admin_non_self_for_user_report' THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: audit_logs_select_mod_or_admin missing required disputes/user_reports scoping';
    END IF;

    -- Confirm no broad audit_logs SELECT grants exist for PUBLIC or anon
    IF pg_catalog.has_table_privilege('public', 'public.audit_logs', 'SELECT')
       OR pg_catalog.has_table_privilege('anon', 'public.audit_logs', 'SELECT') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Broad audit_logs SELECT grant detected';
    END IF;

    -- Confirm public.messages remains completely locked from direct client access
    IF pg_catalog.has_table_privilege('authenticated', 'public.messages', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'UPDATE')
       OR pg_catalog.has_table_privilege('anon', 'public.messages', 'SELECT') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Direct client privileges must not exist on public.messages';
    END IF;

    -- Verify SECURITY DEFINER + pinned search_path + least-privilege EXECUTE grants
    FOREACH v_fn_sig IN ARRAY v_fn_sigs LOOP
        SELECT p.prosecdef, p.proconfig
        INTO v_prosecdef, v_proconfig
        FROM pg_catalog.pg_proc AS p
        WHERE p.oid = v_fn_sig::regprocedure;

        IF NOT COALESCE(v_prosecdef, false) OR v_proconfig IS NULL THEN
            RAISE EXCEPTION 'POSTCONDITION_FAILED: % must be SECURITY DEFINER with pinned search_path', v_fn_sig;
        END IF;

        IF pg_catalog.has_function_privilege('public', v_fn_sig, 'EXECUTE')
           OR pg_catalog.has_function_privilege('anon', v_fn_sig, 'EXECUTE')
           OR NOT pg_catalog.has_function_privilege('authenticated', v_fn_sig, 'EXECUTE') THEN
            RAISE EXCEPTION 'POSTCONDITION_FAILED: Invalid EXECUTE grants on %', v_fn_sig;
        END IF;
    END LOOP;
END;
$$;
