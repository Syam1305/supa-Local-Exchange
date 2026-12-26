-- Stage 4 Phase 4.3 — CLS-02 Part 2 Forward-Only Migration (#40):
-- Admin-Only User Reports Triage, Scoped Message Inspection & Notification Outbox Hardening
--
-- Implements approved owner decisions D1–D6 per:
--   docs/stage4/stage4_cls02_part2_admin_user_reports_implementation_plan.md
--
-- Decisions enforced:
--   D1: Admin-only triage (`role = 'admin'`, `account_status = 'active'`, JWT `aal2`).
--       Regular moderators and ordinary users are denied regardless of AAL2;
--       existing `public.disputes` moderator permissions remain untouched.
--   D2: Deleted messages always return `body_text = NULL` with permitted metadata only;
--       direct `public.messages` SELECT/INSERT/UPDATE privileges remain revoked;
--       no deleted-message recovery path or alternate view is introduced.
--   D3: Maximum 30-day pre-report lookback (`msg.created_at >= report.created_at - INTERVAL '30 days'`).
--   D4: Fault-isolated, deduplicated generic reporter notification (`Resolved` /
--       `Action taken` / `No action taken`) with zero internal notes/evidence/PII
--       or push-preview details; appeals (`'appealed'`) explicitly out of scope.
--   D5: Deterministic computed priority via IMMUTABLE `public._user_report_priority_rank(TEXT)`
--       with no persisted or client-editable `priority` column on `public.user_reports`.
--   D6: Post-report window upper bound `COALESCE(report.resolved_at, pg_catalog.now())`
--       combined with D3 (`[report.created_at - 30d, COALESCE(resolved_at, now())]`)
--       in UTC `TIMESTAMPTZ`, invariant to client session time zones.

-- ============================================================================
-- 0. Defensive Precondition Checks
-- ============================================================================
DO $$
BEGIN
    IF to_regclass('public.user_reports') IS NULL
       OR to_regclass('public.platform_users') IS NULL
       OR to_regclass('public.user_profiles') IS NULL
       OR to_regclass('public.conversations') IS NULL
       OR to_regclass('public.conversation_participants') IS NULL
       OR to_regclass('public.messages') IS NULL
       OR to_regclass('public.match_allocations') IS NULL
       OR to_regclass('public.exchange_sessions') IS NULL
       OR to_regclass('public.location_proposals') IS NULL
       OR to_regclass('public.match_events') IS NULL
       OR to_regclass('public.disputes') IS NULL
       OR to_regclass('public.notification_events') IS NULL
       OR to_regclass('public.audit_logs') IS NULL
       OR to_regclass('public.idempotency_keys') IS NULL THEN
        RAISE EXCEPTION 'PRECONDITION_FAILED: Required CLS-02 Part 2 prerequisite tables are missing';
    END IF;

    IF to_regprocedure('public._current_jwt_aal()') IS NULL
       OR to_regprocedure('public.is_admin_user()') IS NULL
       OR to_regprocedure('public._idempotency_request_hash(jsonb)') IS NULL
       OR to_regprocedure('public._idempotency_prepare(uuid,text,uuid,text,text,text)') IS NULL
       OR to_regprocedure('public._idempotency_store(uuid,text,uuid,text,jsonb)') IS NULL THEN
        RAISE EXCEPTION 'PRECONDITION_FAILED: Required security or idempotency helpers are missing';
    END IF;

    IF pg_catalog.has_table_privilege('public', 'public.messages', 'SELECT')
       OR pg_catalog.has_table_privilege('anon', 'public.messages', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'UPDATE') THEN
        RAISE EXCEPTION 'PRECONDITION_FAILED: Migration #32 public.messages privilege revocation must remain intact';
    END IF;
END;
$$;

-- ============================================================================
-- 1. D5: Immutable Database-Controlled Computed Priority Helper
-- ============================================================================
-- Maps `user_reports.category` deterministically without storing any client-editable
-- or persisted `priority` column on `public.user_reports`.
CREATE OR REPLACE FUNCTION public._user_report_priority_rank(
    p_category TEXT
)
RETURNS SMALLINT
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, public
AS $$
    SELECT CASE pg_catalog.lower(pg_catalog.btrim(COALESCE(p_category, '')))
        WHEN 'unsafe_location' THEN 1::smallint
        WHEN 'suspected_fraud' THEN 1::smallint
        WHEN 'harassment' THEN 2::smallint
        WHEN 'off_platform_solicitation' THEN 2::smallint
        WHEN 'no_show' THEN 3::smallint
        WHEN 'other' THEN 3::smallint
        ELSE 3::smallint
    END;
$$;

REVOKE ALL ON FUNCTION public._user_report_priority_rank(TEXT)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public._user_report_priority_rank(TEXT)
    TO authenticated, service_role;

-- ============================================================================
-- 2. Additive Schema Changes, Constraints, Indexes & Outbox Retry Columns
-- ============================================================================
ALTER TABLE public.user_reports
    ADD COLUMN IF NOT EXISTS review_started_at TIMESTAMPTZ NULL,
    ADD COLUMN IF NOT EXISTS resolved_at TIMESTAMPTZ NULL;

-- Safe non-destructive alignment before adding `resolved_at` consistency check.
DO $$
BEGIN
    UPDATE public.user_reports
    SET resolved_at = GREATEST(created_at, COALESCE(updated_at, created_at))
    WHERE status IN ('resolved_action_taken', 'resolved_dismissed')
      AND resolved_at IS NULL;

    UPDATE public.user_reports
    SET resolved_at = GREATEST(resolved_at, created_at)
    WHERE status IN ('resolved_action_taken', 'resolved_dismissed')
      AND resolved_at < created_at;

    UPDATE public.user_reports
    SET resolved_at = NULL
    WHERE status NOT IN ('resolved_action_taken', 'resolved_dismissed')
      AND resolved_at IS NOT NULL;
END;
$$;

ALTER TABLE public.user_reports
    DROP CONSTRAINT IF EXISTS chk_user_reports_resolved_at_consistency;

ALTER TABLE public.user_reports
    ADD CONSTRAINT chk_user_reports_resolved_at_consistency CHECK (
        (
            status IN ('resolved_action_taken', 'resolved_dismissed')
            AND resolved_at IS NOT NULL
            AND resolved_at >= created_at
        )
        OR (
            status NOT IN ('resolved_action_taken', 'resolved_dismissed')
            AND resolved_at IS NULL
        )
    );

CREATE INDEX IF NOT EXISTS idx_user_reports_queue_created_desc
    ON public.user_reports (status, created_at DESC, id DESC);

CREATE INDEX IF NOT EXISTS idx_user_reports_priority_queue
    ON public.user_reports (public._user_report_priority_rank(category), created_at ASC, id ASC)
    WHERE status IN ('submitted', 'under_review');

CREATE INDEX IF NOT EXISTS idx_user_reports_reviewed_by_admin
    ON public.user_reports (reviewed_by_admin_id, updated_at DESC)
    WHERE reviewed_by_admin_id IS NOT NULL;

-- D4: Minimum safe retry & outbox index additions on `public.notification_events`
ALTER TABLE public.notification_events
    ADD COLUMN IF NOT EXISTS delivery_attempts INT NOT NULL DEFAULT 0 CHECK (delivery_attempts >= 0),
    ADD COLUMN IF NOT EXISTS last_attempt_at TIMESTAMPTZ NULL,
    ADD COLUMN IF NOT EXISTS next_retry_at TIMESTAMPTZ NULL;

CREATE INDEX IF NOT EXISTS idx_notification_events_outbox_pending
    ON public.notification_events (delivery_status, next_retry_at, created_at ASC)
    WHERE delivery_status IN ('pending', 'failed');

-- Reaffirm least-privilege grants on `public.notification_events` & `public.user_reports`
REVOKE INSERT, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.notification_events
    FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
    IF pg_catalog.current_setting('server_version_num')::int >= 170000 THEN
        EXECUTE 'REVOKE MAINTAIN ON TABLE public.notification_events FROM PUBLIC, anon, authenticated';
        EXECUTE 'REVOKE MAINTAIN ON TABLE public.user_reports FROM PUBLIC, anon, authenticated';
    END IF;
END;
$$;

-- ============================================================================
-- 3. Shared Private Authorization & Self-Dealing Helpers (Non-Client-Callable)
-- ============================================================================
CREATE SCHEMA IF NOT EXISTS private;

REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA private TO postgres, service_role;

CREATE OR REPLACE FUNCTION private._require_cls02_admin_caller()
RETURNS UUID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_caller_user_id, v_caller_status, v_caller_role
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

    IF v_caller_role <> 'admin' THEN
        RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Only active administrators may triage user reports'
            USING ERRCODE = '42501';
    END IF;

    IF public._current_jwt_aal() IS DISTINCT FROM 'aal2'
       OR NOT public.is_admin_user() THEN
        RAISE EXCEPTION 'MFA_REQUIRED: Multi-factor authentication (aal2) is required for administrator access'
            USING ERRCODE = '42501';
    END IF;

    RETURN v_caller_user_id;
END;
$$;

REVOKE ALL ON FUNCTION private._require_cls02_admin_caller()
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private._require_cls02_admin_caller()
    TO postgres, service_role;

CREATE OR REPLACE FUNCTION private._is_user_report_self_involved(
    p_caller_user_id UUID,
    p_report public.user_reports
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT (
        p_caller_user_id IS NULL
        OR p_report.id IS NULL
        OR p_caller_user_id IN (p_report.reporter_user_id, p_report.reported_user_id)
        OR (
            p_report.allocation_id IS NOT NULL
            AND EXISTS (
                SELECT 1
                FROM public.match_allocations AS ma
                WHERE ma.id = p_report.allocation_id
                  AND p_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
            )
        )
        OR (
            p_report.conversation_id IS NOT NULL
            AND (
                EXISTS (
                    SELECT 1
                    FROM public.conversation_participants AS cp
                    WHERE cp.conversation_id = p_report.conversation_id
                      AND cp.user_id = p_caller_user_id
                )
                OR EXISTS (
                    SELECT 1
                    FROM public.conversations AS c
                    JOIN public.match_allocations AS ma
                      ON ma.id = c.allocation_id
                    WHERE c.id = p_report.conversation_id
                      AND p_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
                )
            )
        )
        OR (
            p_report.allocation_id IS NOT NULL
            AND EXISTS (
                SELECT 1
                FROM public.conversations AS c
                JOIN public.conversation_participants AS cp
                  ON cp.conversation_id = c.id
                WHERE c.allocation_id = p_report.allocation_id
                  AND cp.user_id = p_caller_user_id
            )
        )
    );
$$;

REVOKE ALL ON FUNCTION private._is_user_report_self_involved(UUID, public.user_reports)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private._is_user_report_self_involved(UUID, public.user_reports)
    TO postgres, service_role;

-- ============================================================================
-- 4. RPC 1: public.get_admin_user_reports_queue(...)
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
            (ur.reviewed_by_admin_id = v_caller_user_id) AS reviewed_by_me,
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
        WHERE ur.status IN ('submitted', 'under_review', 'resolved_action_taken', 'resolved_dismissed')
          AND ur.reporter_user_id <> v_caller_user_id
          AND ur.reported_user_id <> v_caller_user_id
          AND (ma.id IS NULL OR v_caller_user_id NOT IN (ma.cash_provider_user_id, ma.upi_provider_user_id))
          AND (
              direct_conv.id IS NULL
              OR NOT EXISTS (
                  SELECT 1
                  FROM public.conversation_participants AS cp
                  WHERE cp.conversation_id = direct_conv.id
                    AND cp.user_id = v_caller_user_id
              )
          )
          AND (
              alloc_conv.id IS NULL
              OR NOT EXISTS (
                  SELECT 1
                  FROM public.conversation_participants AS cp
                  WHERE cp.conversation_id = alloc_conv.id
                    AND cp.user_id = v_caller_user_id
              )
          )
          AND (
              (v_status_filter = 'active' AND ur.status IN ('submitted', 'under_review'))
              OR (v_status_filter = 'resolved' AND ur.status IN ('resolved_action_taken', 'resolved_dismissed'))
              OR (v_status_filter = 'all')
              OR (v_status_filter NOT IN ('active', 'resolved', 'all') AND ur.status = v_status_filter)
          )
          AND (v_category_filter = 'all' OR ur.category = v_category_filter)
          AND (
              (
                  v_sort_order = 'priority_desc'
                  AND (
                      p_cursor_id IS NULL
                      OR (
                          public._user_report_priority_rank(ur.category),
                          ur.created_at,
                          ur.id
                      ) > (p_cursor_priority_rank, p_cursor_created_at, p_cursor_id)
                  )
              )
              OR (
                  v_sort_order = 'newest'
                  AND (
                      p_cursor_id IS NULL
                      OR (ur.created_at, ur.id) < (p_cursor_created_at, p_cursor_id)
                  )
              )
              OR (
                  v_sort_order = 'oldest'
                  AND (
                      p_cursor_id IS NULL
                      OR (ur.created_at, ur.id) > (p_cursor_created_at, p_cursor_id)
                  )
              )
          )
        ORDER BY
            CASE WHEN v_sort_order = 'priority_desc' THEN public._user_report_priority_rank(ur.category) END ASC NULLS LAST,
            CASE WHEN v_sort_order IN ('priority_desc', 'oldest') THEN ur.created_at END ASC NULLS LAST,
            CASE WHEN v_sort_order = 'newest' THEN ur.created_at END DESC NULLS LAST,
            CASE WHEN v_sort_order IN ('priority_desc', 'oldest') THEN ur.id END ASC NULLS LAST,
            CASE WHEN v_sort_order = 'newest' THEN ur.id END DESC NULLS LAST
        LIMIT (v_limit + 1)
    ),
    numbered AS (
        SELECT
            fc.*,
            row_number() OVER (
                ORDER BY
                    CASE WHEN v_sort_order = 'priority_desc' THEN fc.priority_rank END ASC NULLS LAST,
                    CASE WHEN v_sort_order IN ('priority_desc', 'oldest') THEN fc.created_at END ASC NULLS LAST,
                    CASE WHEN v_sort_order = 'newest' THEN fc.created_at END DESC NULLS LAST,
                    CASE WHEN v_sort_order IN ('priority_desc', 'oldest') THEN fc.id END ASC NULLS LAST,
                    CASE WHEN v_sort_order = 'newest' THEN fc.id END DESC NULLS LAST
            ) AS rn
        FROM filtered_candidates AS fc
    ),
    page_rows AS (
        SELECT *
        FROM numbered
        WHERE rn <= v_limit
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
        (SELECT pg_catalog.count(*)::int FROM filtered_candidates) > v_limit,
        (SELECT pr.priority_rank FROM page_rows AS pr ORDER BY pr.rn DESC LIMIT 1),
        (SELECT pr.created_at FROM page_rows AS pr ORDER BY pr.rn DESC LIMIT 1),
        (SELECT pr.id FROM page_rows AS pr ORDER BY pr.rn DESC LIMIT 1)
    INTO v_items, v_has_more, v_next_priority_rank, v_next_created_at, v_next_id;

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
-- 5. RPC 2: public.get_admin_user_report_detail(UUID)
-- ============================================================================
-- Declared VOLATILE to append an immutable 'user_report.detail_viewed' audit event.
-- Excludes raw chat messages intentionally; admins use `get_admin_user_report_messages`
-- explicitly when inspecting conversation evidence.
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
    v_report public.user_reports%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_dispute public.disputes%ROWTYPE;
    v_conv public.conversations%ROWTYPE;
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

    -- Aggregate count only of prior reports against reported_user_id (no reporter PII or third-party report details)
    SELECT pg_catalog.count(*)::int
    INTO v_prior_reports_count
    FROM public.user_reports AS ur2
    WHERE ur2.reported_user_id = v_report.reported_user_id
      AND ur2.id <> v_report.id
      AND ur2.reporter_user_id <> v_caller_user_id;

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

    IF v_conv.id IS NOT NULL THEN
        SELECT
            pg_catalog.count(*)::int,
            pg_catalog.count(*) FILTER (WHERE m.deleted_at IS NOT NULL)::int
        INTO v_total_messages_count, v_deleted_messages_count
        FROM public.messages AS m
        WHERE m.conversation_id = v_conv.id;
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
            'has_conversation', (v_conv.id IS NOT NULL)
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
            WHEN v_conv.id IS NULL THEN NULL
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
-- 6. RPC 3: public.get_admin_user_report_messages(...)
-- ============================================================================
-- Enforces D1 + D2 + D3 + D6:
--   - Admin + AAL2 + non-self only
--   - Scoped strictly to the single verified conversation associated with `p_report_id`
--   - Hard UTC window:
--       created_at >= v_report.created_at - INTERVAL '30 days'
--       AND created_at <= COALESCE(v_report.resolved_at, v_now)
--   - Deleted messages always return `body_text = NULL` + permitted metadata only
--   - Audits every call in `public.audit_logs` without message bodies or PII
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

    -- Resolve the SINGLE verified conversation linked to `v_report`
    IF v_report.conversation_id IS NOT NULL THEN
        SELECT *
        INTO v_conv
        FROM public.conversations AS c
        WHERE c.id = v_report.conversation_id;
    ELSIF v_report.allocation_id IS NOT NULL THEN
        SELECT *
        INTO v_conv
        FROM public.conversations AS c
        WHERE c.allocation_id = v_report.allocation_id;
    END IF;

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
            'allocation_id', COALESCE(v_report.allocation_id, v_conv.allocation_id),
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
-- 7. RPC 4: public.start_user_report_review(UUID, UUID)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.start_user_report_review(
    p_report_id UUID,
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
    v_request_hash TEXT;
    v_replayed_payload JSONB;
    v_report public.user_reports%ROWTYPE;
    v_admin_pu public.platform_users%ROWTYPE;
    v_response JSONB;
BEGIN
    v_caller_user_id := private._require_cls02_admin_caller();

    IF p_report_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_REPORT: Report ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array('start_user_report_review', p_report_id)
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'start_user_report_review',
            p_idempotency_key,
            v_request_hash,
            NULL,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different review parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN v_replayed_payload;
        END IF;
    END IF;

    SELECT *
    INTO v_report
    FROM public.user_reports AS ur
    WHERE ur.id = p_report_id
    FOR UPDATE;

    IF NOT FOUND
       OR v_report.status = 'appealed'
       OR private._is_user_report_self_involved(v_caller_user_id, v_report) THEN
        RAISE EXCEPTION 'REPORT_ACCESS_DENIED: Report not found or not accessible'
            USING ERRCODE = '42501';
    END IF;

    IF v_report.status IN ('resolved_action_taken', 'resolved_dismissed') THEN
        RAISE EXCEPTION 'REPORT_ALREADY_RESOLVED: Report is already in status %', v_report.status
            USING ERRCODE = '55000';
    END IF;

    SELECT * INTO v_admin_pu FROM public.platform_users WHERE id = v_caller_user_id;

    IF v_report.status = 'under_review' THEN
        IF v_report.reviewed_by_admin_id IS DISTINCT FROM v_caller_user_id THEN
            RAISE EXCEPTION 'REPORT_ALREADY_IN_REVIEW: Report is already under review by another administrator'
                USING ERRCODE = '55000';
        END IF;

        v_response := pg_catalog.jsonb_build_object(
            'report_id', v_report.id,
            'status', v_report.status,
            'reviewed_by_admin_public_id', v_admin_pu.public_id,
            'review_started_at', COALESCE(v_report.review_started_at, v_report.updated_at)
        );

        IF p_idempotency_key IS NOT NULL THEN
            PERFORM public._idempotency_store(
                v_caller_user_id,
                'start_user_report_review',
                p_idempotency_key,
                v_request_hash,
                v_response
            );
        END IF;

        RETURN v_response;
    END IF;

    UPDATE public.user_reports
    SET status = 'under_review',
        reviewed_by_admin_id = v_caller_user_id,
        review_started_at = v_now
    WHERE id = v_report.id
      AND status = 'submitted';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'CONCURRENT_REPORT_MODIFICATION: Report status changed concurrently'
            USING ERRCODE = '55000';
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
        'user_report.review_started',
        'user_reports',
        v_report.id,
        pg_catalog.jsonb_build_object(
            'report_category', v_report.category,
            'previous_status', v_report.status,
            'new_status', 'under_review'
        )
    );

    v_response := pg_catalog.jsonb_build_object(
        'report_id', v_report.id,
        'status', 'under_review',
        'reviewed_by_admin_public_id', v_admin_pu.public_id,
        'review_started_at', v_now
    );

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'start_user_report_review',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$;

REVOKE ALL ON FUNCTION public.start_user_report_review(UUID, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.start_user_report_review(UUID, UUID)
    TO authenticated;

-- ============================================================================
-- 8. RPC 5: public.resolve_user_report(UUID, TEXT, TEXT, UUID)
-- ============================================================================
-- Enforces D1 + D4:
--   - Active admin + AAL2 + non-self only
--   - Atomic row-locked transition from 'submitted' or 'under_review' ONLY
--   - Never introduces 'appealed' transitions or automatic suspension/reputation penalties
--   - Fault-isolated, deduplicated generic reporter notification in public.notification_events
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

    -- D4: Fault-isolated generic reporter notification (never leaks notes, evidence, or PII;
    -- enqueue/delivery failures NEVER roll back the committed resolution)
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
        WHEN OTHERS THEN
            v_notification_enqueued := false;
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
            'notification_enqueued', v_notification_enqueued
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
-- 9. Post-Condition Privilege, Schema & Security Verification
-- ============================================================================
DO $$
DECLARE
    v_fn_sig TEXT;
    v_fn_sigs TEXT[] := ARRAY[
        'public.get_admin_user_reports_queue(text,text,text,integer,smallint,timestamp with time zone,uuid)',
        'public.get_admin_user_report_detail(uuid)',
        'public.get_admin_user_report_messages(uuid,integer,timestamp with time zone,uuid)',
        'public.start_user_report_review(uuid,uuid)',
        'public.resolve_user_report(uuid,text,text,uuid)'
    ];
    v_provolatile "char";
    v_prosecdef BOOLEAN;
    v_proconfig TEXT[];
BEGIN
    -- Verify public.messages remains completely inaccessible to client roles
    IF pg_catalog.has_table_privilege('public', 'public.messages', 'SELECT')
       OR pg_catalog.has_table_privilege('anon', 'public.messages', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'UPDATE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'DELETE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Direct client privileges must not exist on public.messages';
    END IF;

    -- Verify public.user_reports remains write-locked and has NO persisted priority column
    IF pg_catalog.has_table_privilege('authenticated', 'public.user_reports', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_reports', 'UPDATE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_reports', 'DELETE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Direct write privileges remain on public.user_reports';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_attribute AS a
        WHERE a.attrelid = 'public.user_reports'::regclass
          AND a.attname = 'priority'
          AND NOT a.attisdropped
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: public.user_reports must not have a persisted priority column';
    END IF;

    -- Verify _user_report_priority_rank is IMMUTABLE
    SELECT p.provolatile
    INTO v_provolatile
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = 'public._user_report_priority_rank(text)'::regprocedure;

    IF v_provolatile IS DISTINCT FROM 'i' THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: _user_report_priority_rank must be IMMUTABLE';
    END IF;

    -- Verify private helpers are revoked from authenticated
    IF pg_catalog.has_function_privilege('authenticated', 'private._require_cls02_admin_caller()', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'private._is_user_report_self_involved(uuid,public.user_reports)', 'EXECUTE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Internal private helpers must not be executable by authenticated';
    END IF;

    -- Verify all 5 RPCs are SECURITY DEFINER, search_path-pinned, and least-privilege granted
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
