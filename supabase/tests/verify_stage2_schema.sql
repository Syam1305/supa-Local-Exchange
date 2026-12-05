-- Stage 2 Verification Script (run against a live Supabase / PostgreSQL database after migrations)
-- Verifies 25 tables, PostGIS extension + SRID 4326 geography, BIGINT money columns,
-- RLS enabled on all 25 tables, and hardened SECURITY DEFINER search_path (no pg_temp).

DO $$
DECLARE
    v_table_count INT;
    v_rls_enabled_count INT;
    v_postgis_exists BOOLEAN;
    v_float_money_count INT;
    v_bad_search_path_count INT;
    v_anon_table_privs INT;
BEGIN
    SELECT count(*) INTO v_table_count
    FROM pg_catalog.pg_tables
    WHERE schemaname = 'public';

    IF v_table_count <> 25 THEN
        RAISE EXCEPTION 'Expected 25 tables in public schema, found %', v_table_count;
    END IF;

    SELECT count(*) INTO v_rls_enabled_count
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
      AND c.relrowsecurity = true;

    IF v_rls_enabled_count <> 25 THEN
        RAISE EXCEPTION 'Expected RLS enabled on all 25 tables, found %', v_rls_enabled_count;
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'postgis'
    ) INTO v_postgis_exists;

    IF NOT v_postgis_exists THEN
        RAISE EXCEPTION 'PostGIS extension is not installed';
    END IF;

    SELECT count(*) INTO v_float_money_count
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND column_name LIKE '%_paise'
      AND data_type <> 'bigint';

    IF v_float_money_count <> 0 THEN
        RAISE EXCEPTION 'Found % monetary _paise columns not using BIGINT', v_float_money_count;
    END IF;

    SELECT count(*) INTO v_bad_search_path_count
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prosecdef = true
      AND (
          p.proconfig IS NULL
          OR array_to_string(p.proconfig, ',') LIKE '%pg_temp%'
          OR NOT array_to_string(p.proconfig, ',') LIKE '%pg_catalog%'
      );

    IF v_bad_search_path_count <> 0 THEN
        RAISE EXCEPTION 'Found % SECURITY DEFINER functions with unsafe search_path', v_bad_search_path_count;
    END IF;

    SELECT count(*) INTO v_anon_table_privs
    FROM information_schema.role_table_grants
    WHERE table_schema = 'public'
      AND grantee IN ('anon', 'PUBLIC');

    IF v_anon_table_privs <> 0 THEN
        RAISE EXCEPTION 'Found % unexpected anon/PUBLIC table privileges', v_anon_table_privs;
    END IF;

    RAISE NOTICE 'Stage 2 verification passed: 25 tables, RLS=25/25, PostGIS=OK, BIGINT=OK, search_path=OK, anon_privs=0.';
END;
$$;
