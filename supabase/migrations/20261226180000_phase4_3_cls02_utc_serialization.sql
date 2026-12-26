-- ============================================================================
-- LocalExchange Stage 4 Phase 4.3 — CLS-02 Part 2 Forward-Only Remediation (#43)
-- Migration: 20261226180000_phase4_3_cls02_utc_serialization.sql
--
-- Forward-only fix for session-timezone-dependent TIMESTAMPTZ->JSONB formatting
-- observed in `verify_stage4_cls02_part2_admin_user_reports.sql` (Check 6b):
--   - Pins `TimeZone = 'UTC'` inside PostgreSQL's `proconfig` on all five
--     CLS-02 Part 2 RPCs so every serialized timestamp in JSONB outputs
--     (`created_at`, `updated_at`, `review_started_at`, `resolved_at`,
--     `window_start`, `window_end`, `next_before_created_at`, `scheduled_meet_at`,
--     `proposed_meet_at`, `responded_at`) is strictly invariant to caller
--     session TimeZone (`UTC`, `Asia/Kolkata`, `America/New_York`, etc.).
--   - Leaves caller session TimeZone untouched upon RPC return and leaves
--     Migrations #40, #41, and #42 unmodified.
-- ============================================================================

-- ============================================================================
-- 0. Defensive Preconditions
-- ============================================================================
DO $$
BEGIN
    IF to_regprocedure('public.get_admin_user_reports_queue(text,text,text,integer,smallint,timestamp with time zone,uuid)') IS NULL
       OR to_regprocedure('public.get_admin_user_report_detail(uuid)') IS NULL
       OR to_regprocedure('public.get_admin_user_report_messages(uuid,integer,timestamp with time zone,uuid)') IS NULL
       OR to_regprocedure('public.start_user_report_review(uuid,uuid)') IS NULL
       OR to_regprocedure('public.resolve_user_report(uuid,text,text,uuid)') IS NULL THEN
        RAISE EXCEPTION 'PRECONDITION_FAILED: Migrations #40-#42 CLS-02 RPCs must exist before applying Migration #43';
    END IF;
END;
$$;

-- ============================================================================
-- 1. Pin `TimeZone = 'UTC'` on All Five CLS-02 Part 2 Security-Definer RPCs
-- ============================================================================
ALTER FUNCTION public.get_admin_user_reports_queue(
    TEXT,
    TEXT,
    TEXT,
    INT,
    SMALLINT,
    TIMESTAMPTZ,
    UUID
) SET TimeZone = 'UTC';

ALTER FUNCTION public.get_admin_user_report_detail(
    UUID
) SET TimeZone = 'UTC';

ALTER FUNCTION public.get_admin_user_report_messages(
    UUID,
    INT,
    TIMESTAMPTZ,
    UUID
) SET TimeZone = 'UTC';

ALTER FUNCTION public.start_user_report_review(
    UUID,
    UUID
) SET TimeZone = 'UTC';

ALTER FUNCTION public.resolve_user_report(
    UUID,
    TEXT,
    TEXT,
    UUID
) SET TimeZone = 'UTC';

-- ============================================================================
-- 2. Post-Condition Verification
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
    v_prosecdef BOOLEAN;
    v_proconfig TEXT[];
BEGIN
    FOREACH v_fn_sig IN ARRAY v_fn_sigs LOOP
        SELECT p.prosecdef, p.proconfig
        INTO v_prosecdef, v_proconfig
        FROM pg_catalog.pg_proc AS p
        WHERE p.oid = v_fn_sig::regprocedure;

        IF NOT COALESCE(v_prosecdef, false)
           OR v_proconfig IS NULL
           OR NOT ('TimeZone=UTC' = ANY(v_proconfig))
           OR NOT EXISTS (
               SELECT 1
               FROM unnest(v_proconfig) AS cfg
               WHERE cfg LIKE 'search_path=%'
           ) THEN
            RAISE EXCEPTION 'POSTCONDITION_FAILED: % missing SECURITY DEFINER, search_path, or TimeZone=UTC', v_fn_sig;
        END IF;

        IF pg_catalog.has_function_privilege('public', v_fn_sig, 'EXECUTE')
           OR pg_catalog.has_function_privilege('anon', v_fn_sig, 'EXECUTE')
           OR NOT pg_catalog.has_function_privilege('authenticated', v_fn_sig, 'EXECUTE') THEN
            RAISE EXCEPTION 'POSTCONDITION_FAILED: Invalid EXECUTE grants on %', v_fn_sig;
        END IF;
    END LOOP;

    IF pg_catalog.has_table_privilege('authenticated', 'public.messages', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.messages', 'UPDATE')
       OR pg_catalog.has_table_privilege('anon', 'public.messages', 'SELECT') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Direct client privileges must not exist on public.messages';
    END IF;
END;
$$;
