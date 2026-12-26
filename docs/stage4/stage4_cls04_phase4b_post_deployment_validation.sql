-- ============================================================================
-- LocalExchange — CLS-04 Phase 4B/4C Post-Deployment Validation (READ-ONLY)
-- Target: Supabase Cloud project odfnltinkpjwsafvjbon
-- Mode: Strictly read-only SELECT assertions (zero DDL, zero DML, zero PII)
-- Expected state: All 44 migrations (#01-#44) applied
-- ============================================================================

-- 1. Schema migrations ledger completeness (expect 44 applied, max 20261226180000)
SELECT
  COUNT(*) AS total_applied_migrations,
  COUNT(DISTINCT version) AS distinct_versions,
  MIN(version) AS first_version,
  MAX(version) AS latest_version,
  BOOL_OR(version = '20261226132352') AS has_corrective_m44_provision_user,
  BOOL_OR(version = '20261226180000') AS has_latest_cls02_utc_migration
FROM supabase_migrations.schema_migrations;

-- 2. All public base/partitioned tables have Row Level Security enabled (expect 29 / 29)
SELECT
  COUNT(*) AS public_table_count,
  COUNT(*) FILTER (WHERE c.relrowsecurity) AS rls_enabled_count,
  COALESCE(
    ARRAY_AGG(c.relname ORDER BY c.relname) FILTER (WHERE NOT c.relrowsecurity),
    ARRAY[]::name[]
  ) AS tables_missing_rls
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relkind IN ('r', 'p');

-- 3. SECURITY DEFINER audit across BOTH public and private schemas
--    Verifies: (a) 0 unpinned search_path, (b) 0 PUBLIC/anon EXECUTE,
--    (c) 0 private.* SECURITY DEFINER executable by authenticated,
--    (d) private schema USAGE revoked from anon/authenticated.
SELECT
  n.nspname || '.' || p.proname || '(' || pg_catalog.pg_get_function_identity_arguments(p.oid) || ')' AS function_signature,
  p.prosecdef AS is_security_definer,
  COALESCE(
    (SELECT cfg FROM unnest(COALESCE(p.proconfig, ARRAY[]::text[])) AS cfg WHERE cfg LIKE 'search_path=%' LIMIT 1),
    '<UNPINNED>'
  ) AS pinned_search_path,
  has_function_privilege('public', p.oid, 'EXECUTE') AS public_exec,
  has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_exec,
  has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role_exec,
  (
    p.proconfig IS NULL
    OR NOT EXISTS (
      SELECT 1 FROM unnest(p.proconfig) AS cfg WHERE cfg LIKE 'search_path=%'
    )
    OR has_function_privilege('public', p.oid, 'EXECUTE')
    OR has_function_privilege('anon', p.oid, 'EXECUTE')
    OR (n.nspname = 'private' AND has_function_privilege('authenticated', p.oid, 'EXECUTE'))
  ) AS has_security_defect
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname IN ('public', 'private')
  AND p.prosecdef = true
ORDER BY n.nspname, p.proname, pg_catalog.pg_get_function_identity_arguments(p.oid);

SELECT
  COUNT(*) FILTER (
    WHERE p.proconfig IS NULL
       OR NOT EXISTS (SELECT 1 FROM unnest(p.proconfig) AS cfg WHERE cfg LIKE 'search_path=%')
  ) AS unpinned_secdef_count,
  COUNT(*) FILTER (
    WHERE has_function_privilege('public', p.oid, 'EXECUTE')
       OR has_function_privilege('anon', p.oid, 'EXECUTE')
  ) AS unexpected_public_or_anon_secdef_count,
  COUNT(*) FILTER (
    WHERE n.nspname = 'private'
      AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
  ) AS unexpected_private_auth_secdef_count,
  has_schema_privilege('anon', 'private', 'USAGE') AS anon_private_schema_usage,
  has_schema_privilege('authenticated', 'private', 'USAGE') AS auth_private_schema_usage
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname IN ('public', 'private')
  AND p.prosecdef = true;

-- 4. Direct client privilege locks on public.messages and public.user_reports
SELECT
  'public.messages' AS table_name,
  has_table_privilege('anon', 'public.messages', 'SELECT') AS anon_select,
  has_table_privilege('authenticated', 'public.messages', 'SELECT') AS auth_select,
  has_table_privilege('authenticated', 'public.messages', 'INSERT') AS auth_insert,
  has_table_privilege('authenticated', 'public.messages', 'UPDATE') AS auth_update,
  has_table_privilege('authenticated', 'public.messages', 'DELETE') AS auth_delete
UNION ALL
SELECT
  'public.user_reports' AS table_name,
  has_table_privilege('anon', 'public.user_reports', 'SELECT') AS anon_select,
  has_table_privilege('authenticated', 'public.user_reports', 'SELECT') AS auth_select,
  has_table_privilege('authenticated', 'public.user_reports', 'INSERT') AS auth_insert,
  has_table_privilege('authenticated', 'public.user_reports', 'UPDATE') AS auth_update,
  has_table_privilege('authenticated', 'public.user_reports', 'DELETE') AS auth_delete;

-- 5. Legacy submit_user_report(...) revoked from PUBLIC/anon/authenticated (#34) while service_role retains EXECUTE
SELECT
  has_function_privilege('public', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE') AS public_exec,
  has_function_privilege('anon', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE') AS anon_exec,
  has_function_privilege('authenticated', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE') AS authenticated_exec,
  has_function_privilege('service_role', 'public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)', 'EXECUTE') AS service_role_exec;

-- 6. public.provision_user() hardening (#44 / 20261226132352): SECURITY DEFINER, pinned search_path, strict AND check
SELECT
  p.prosecdef AS is_security_definer,
  EXISTS (
    SELECT 1 FROM unnest(COALESCE(p.proconfig, ARRAY[]::text[])) c WHERE c LIKE 'search_path=%'
  ) AS has_pinned_search_path,
  has_function_privilege('public', p.oid, 'EXECUTE') AS public_exec,
  has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth_can_execute,
  (pg_get_functiondef(p.oid) ILIKE '%v_phone_confirmed_at IS NOT NULL%'
   AND pg_get_functiondef(p.oid) ILIKE '%AND NULLIF%'
   AND pg_get_functiondef(p.oid) NOT ILIKE '%OR NULLIF(pg_catalog.btrim(COALESCE(v_auth_phone%'
   AND pg_get_functiondef(p.oid) NOT ILIKE '%OR NULLIF(BTRIM(COALESCE(v_auth_phone%') AS uses_strict_phone_confirmed_and,
  pg_get_functiondef(p.oid) ILIKE '%''unverified''%' AS handles_unverified_tier
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'provision_user'
  AND p.pronargs = 0;

-- 7. Existing live user/verification counts remain uncorrupted (actual column: basic_verification_status)
SELECT
  (SELECT COUNT(*) FROM auth.users) AS auth_users_count,
  (SELECT COUNT(*) FROM auth.users WHERE phone_confirmed_at IS NOT NULL) AS auth_phone_confirmed_count,
  (SELECT COUNT(*) FROM public.platform_users) AS platform_users_count,
  (SELECT COUNT(*) FROM public.verification_records WHERE status = 'verified') AS verified_records_count,
  (SELECT COUNT(*) FROM public.user_profiles WHERE basic_verification_status = 'phone_verified') AS phone_verified_profiles_count;

-- 8. Supabase Realtime publication must contain ONLY public.conversations (messages dropped in #32)
SELECT
  COALESCE(
    ARRAY_AGG(schemaname || '.' || tablename ORDER BY schemaname, tablename),
    ARRAY[]::text[]
  ) AS realtime_tables
FROM pg_publication_tables
WHERE pubname = 'supabase_realtime';

-- 9. Moderator dispute RLS & CLS-02 Part 2 AAL2 admin user-report RPCs + UTC TimeZone pinning (expect 5 UTC RPCs)
SELECT
  p.proname,
  p.prosecdef,
  has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth_exec,
  EXISTS (
    SELECT 1 FROM unnest(COALESCE(p.proconfig, ARRAY[]::text[])) c WHERE c = 'TimeZone=UTC'
  ) AS pinned_timezone_utc,
  EXISTS (
    SELECT 1 FROM unnest(COALESCE(p.proconfig, ARRAY[]::text[])) c WHERE c LIKE 'search_path=%'
  ) AS pinned_search_path
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'get_admin_user_reports_queue',
    'get_admin_user_report_detail',
    'get_admin_user_report_messages',
    'start_user_report_review',
    'resolve_user_report'
  )
ORDER BY p.proname;

SELECT
  tablename,
  policyname,
  cmd
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('disputes', 'audit_logs')
ORDER BY tablename, policyname;

-- 10. Active cron jobs preserved (expect 2 active SQL jobs)
SELECT
  jobid,
  jobname,
  schedule,
  active
FROM cron.job
ORDER BY jobid;

-- 11. Exact Edge Function, Worker/Bridge, and Client/Staff RPC Existence & Privilege Contract
--     Distinguishes:
--       - required_edge_rpc: directly invoked by expire-stale-allocations / request-account-deletion / reconcile-account-deletions
--       - optional_worker_bridge_rpc: optional pg_cron + Vault pg_net dispatch bridge
--       - client_or_staff_lifecycle_rpc: gated client/AAL2 staff RPCs
WITH expected_rpcs (
  rpc_category,
  signature_text,
  exp_public,
  exp_anon,
  exp_authenticated,
  exp_service_role
) AS (
  VALUES
    -- Functions required by deployed Edge Functions (server-only unless noted for user JWT path)
    ('required_edge_rpc', 'public.expire_stale_lifecycle_records()', false, false, false, true),
    ('required_edge_rpc', 'public.request_account_deletion(text,text,uuid)', false, false, true, true),
    ('required_edge_rpc', 'public.complete_account_deletion_auth_cleanup(uuid,boolean,text)', false, false, false, true),
    ('required_edge_rpc', 'public.acquire_account_deletion_worker_lease(text,uuid,integer)', false, false, false, true),
    ('required_edge_rpc', 'public.release_account_deletion_worker_lease(text,uuid)', false, false, false, true),
    ('required_edge_rpc', 'public.list_pending_retention_account_deletions(integer)', false, false, false, true),
    ('required_edge_rpc', 'public.process_pending_account_deletion(uuid)', false, false, false, true),
    ('required_edge_rpc', 'public.list_account_deletions_pending_auth(integer)', false, false, false, true),

    -- Optional DB-native scheduler bridge (Vault + pg_net; never client-callable)
    ('optional_worker_bridge_rpc', 'public.invoke_account_deletion_reconcile_edge_worker(text,text)', false, false, false, true),

    -- Client/Staff gated RPCs supporting Edge Function / Moderation lifecycles
    ('client_or_staff_lifecycle_rpc', 'public.start_account_deletion_reauth()', false, false, true, true),
    ('client_or_staff_lifecycle_rpc', 'public.cancel_my_account_deletion_request()', false, false, true, true),
    ('client_or_staff_lifecycle_rpc', 'public.get_my_account_deletion_status()', false, false, true, true),
    ('client_or_staff_lifecycle_rpc', 'public.grant_moderator_role(uuid,text,text,text)', false, false, true, true),
    ('client_or_staff_lifecycle_rpc', 'public.revoke_moderator_role(uuid,text,text)', false, false, true, true)
)
SELECT
  e.rpc_category,
  e.signature_text,
  (to_regprocedure(e.signature_text) IS NOT NULL) AS exists_in_catalog,
  p.prosecdef AS is_security_definer,
  EXISTS (
    SELECT 1 FROM unnest(COALESCE(p.proconfig, ARRAY[]::text[])) c WHERE c LIKE 'search_path=%'
  ) AS has_pinned_search_path,
  has_function_privilege('public', p.oid, 'EXECUTE') AS public_exec,
  has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_exec,
  has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role_exec,
  (
    p.oid IS NOT NULL
    AND p.prosecdef = true
    AND EXISTS (SELECT 1 FROM unnest(COALESCE(p.proconfig, ARRAY[]::text[])) c WHERE c LIKE 'search_path=%')
    AND has_function_privilege('public', p.oid, 'EXECUTE') = e.exp_public
    AND has_function_privilege('anon', p.oid, 'EXECUTE') = e.exp_anon
    AND has_function_privilege('authenticated', p.oid, 'EXECUTE') = e.exp_authenticated
    AND has_function_privilege('service_role', p.oid, 'EXECUTE') = e.exp_service_role
  ) AS matches_expected_contract
FROM expected_rpcs e
LEFT JOIN pg_proc p ON p.oid = to_regprocedure(e.signature_text)
ORDER BY e.rpc_category, e.signature_text;
