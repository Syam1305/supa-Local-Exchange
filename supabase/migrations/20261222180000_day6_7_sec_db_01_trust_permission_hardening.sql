-- Stage 4 Day 6-7 Phase 4.2 Forward-Only Security Migration:
-- SEC-DB-01 Legacy Trust Permission Remediation
--
-- Purpose:
--   1. Enforce RPC-only access on `public.user_blocks` by revoking direct table
--      privileges (SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER)
--      from PUBLIC, anon, and authenticated so clients cannot bypass rate limits,
--      target active checks, audit logging, or public-ID-only projection.
--   2. Restrict legacy `public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)`
--      so clients cannot execute it directly with raw UUIDs, while preserving
--      internal invocation from `public.submit_counterparty_report(...)` and
--      `service_role` / owner privileges.
--   3. Preserve existing RLS policies on `public.user_blocks` as defense-in-depth
--      and preserve `authenticated` EXECUTE on all five Day 6-7 trust RPCs.

-- ============================================================================
-- 1. Precondition Checks
-- ============================================================================
DO $$
BEGIN
    IF to_regclass('public.user_blocks') IS NULL
       OR to_regprocedure('public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)') IS NULL
       OR to_regprocedure('public.block_counterparty(text,text,uuid)') IS NULL
       OR to_regprocedure('public.unblock_counterparty(text)') IS NULL
       OR to_regprocedure('public.get_my_blocked_users()') IS NULL
       OR to_regprocedure('public.submit_counterparty_report(text,text,text,uuid,uuid,jsonb)') IS NULL
       OR to_regprocedure('public.get_my_submitted_reports()') IS NULL THEN
        RAISE EXCEPTION 'PRECONDITION_FAILED: Required Day 6-7 SEC-DB-01 prerequisites are missing';
    END IF;
END;
$$;

-- ============================================================================
-- 2. Revoke Legacy Direct Privileges on public.user_blocks
-- ============================================================================
-- Preserve existing RLS policies (`user_blocks_select_blocker`,
-- `user_blocks_insert_blocker`, `user_blocks_delete_blocker`) and ensure
-- `service_role` / table owner retain full access.
REVOKE ALL ON TABLE public.user_blocks
    FROM PUBLIC, anon, authenticated;

GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.user_blocks
    TO service_role;

-- ============================================================================
-- 3. Restrict Legacy public.submit_user_report(UUID, ...) Execution
-- ============================================================================
-- `public.submit_counterparty_report(...)` runs as SECURITY DEFINER under
-- function owner privileges (`postgres` / `supabase_admin`) and retains
-- internal access; client roles must use `submit_counterparty_report(...)`.
REVOKE ALL ON FUNCTION public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)
    FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)
    TO service_role;

-- ============================================================================
-- 4. Re-Affirm Least-Privilege Grants on Day 6-7 Trust RPCs
-- ============================================================================
REVOKE ALL ON FUNCTION public.block_counterparty(TEXT, TEXT, UUID)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.block_counterparty(TEXT, TEXT, UUID)
    TO authenticated;

REVOKE ALL ON FUNCTION public.unblock_counterparty(TEXT)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.unblock_counterparty(TEXT)
    TO authenticated;

REVOKE ALL ON FUNCTION public.get_my_blocked_users()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_blocked_users()
    TO authenticated;

REVOKE ALL ON FUNCTION public.submit_counterparty_report(TEXT, TEXT, TEXT, UUID, UUID, JSONB)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_counterparty_report(TEXT, TEXT, TEXT, UUID, UUID, JSONB)
    TO authenticated;

REVOKE ALL ON FUNCTION public.get_my_submitted_reports()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_submitted_reports()
    TO authenticated;

-- ============================================================================
-- 5. Post-Condition Privilege Verification
-- ============================================================================
DO $$
BEGIN
    IF pg_catalog.has_table_privilege('public', 'public.user_blocks', 'SELECT')
       OR pg_catalog.has_table_privilege('anon', 'public.user_blocks', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'SELECT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'UPDATE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'DELETE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.user_blocks', 'TRUNCATE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Direct client privileges remain on public.user_blocks';
    END IF;

    IF NOT pg_catalog.has_table_privilege('service_role', 'public.user_blocks', 'SELECT, INSERT, UPDATE, DELETE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: service_role missing required privileges on public.user_blocks';
    END IF;

    IF pg_catalog.has_function_privilege('public', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('anon', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Legacy submit_user_report remains executable by client roles';
    END IF;

    IF NOT pg_catalog.has_function_privilege('service_role', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: service_role missing EXECUTE on public.submit_user_report';
    END IF;

    IF NOT pg_catalog.has_function_privilege('authenticated', 'public.block_counterparty(text,text,uuid)', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('authenticated', 'public.unblock_counterparty(text)', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('authenticated', 'public.get_my_blocked_users()', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('authenticated', 'public.submit_counterparty_report(text,text,text,uuid,uuid,jsonb)', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('authenticated', 'public.get_my_submitted_reports()', 'EXECUTE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: authenticated lost EXECUTE on one or more Day 6-7 trust RPCs';
    END IF;
END;
$$;
