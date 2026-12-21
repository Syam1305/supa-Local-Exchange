-- Stage 2 Verification Script (run against a live Supabase / PostgreSQL database after migrations)
-- Verifies all 25 core Stage 2 tables, RLS enabled across all public tables,
-- core PK/CHECK constraints, PostGIS extension + SRID 4326 geography,
-- BIGINT money columns, and hardened SECURITY DEFINER search_path (no pg_temp).

DO $$
DECLARE
    v_required_tables TEXT[] := ARRAY[
        'platform_users',
        'user_profiles',
        'verification_records',
        'liquidity_intents',
        'intent_status_history',
        'match_requests',
        'match_allocations',
        'match_events',
        'exchange_sessions',
        'location_proposals',
        'temporary_location_shares',
        'conversations',
        'conversation_participants',
        'messages',
        'call_sessions',
        'call_participants',
        'reputation_events',
        'user_blocks',
        'user_reports',
        'disputes',
        'appeals',
        'device_tokens',
        'notification_events',
        'idempotency_keys',
        'audit_logs'
    ];
    v_missing_tables TEXT[];
    v_table_count INT;
    v_rls_enabled_count INT;
    v_rls_disabled_tables TEXT[];
    v_missing_pk_tables TEXT[];
    v_missing_core_constraints TEXT[];
    v_postgis_exists BOOLEAN;
    v_srid_4326_ok BOOLEAN;
    v_float_money_count INT;
    v_bad_search_path_count INT;
    v_anon_table_privs INT;
BEGIN
    SELECT array_agg(req ORDER BY req) INTO v_missing_tables
    FROM unnest(v_required_tables) AS req
    WHERE NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_tables AS pt
        WHERE pt.schemaname = 'public'
          AND pt.tablename = req
    );

    IF v_missing_tables IS NOT NULL THEN
        RAISE EXCEPTION 'Missing required Stage 2 public tables: %', array_to_string(v_missing_tables, ', ');
    END IF;

    SELECT count(*) INTO v_table_count
    FROM pg_catalog.pg_tables
    WHERE schemaname = 'public';

    IF v_table_count < array_length(v_required_tables, 1) THEN
        RAISE EXCEPTION 'Expected at least % tables in public schema, found %', array_length(v_required_tables, 1), v_table_count;
    END IF;

    SELECT count(*) FILTER (WHERE c.relrowsecurity = true),
           array_agg(c.relname ORDER BY c.relname) FILTER (WHERE c.relrowsecurity = false)
      INTO v_rls_enabled_count, v_rls_disabled_tables
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'r';

    IF v_rls_disabled_tables IS NOT NULL THEN
        RAISE EXCEPTION 'Expected RLS enabled on all public tables; missing on: %', array_to_string(v_rls_disabled_tables, ', ');
    END IF;

    SELECT array_agg(req ORDER BY req) INTO v_missing_pk_tables
    FROM unnest(v_required_tables) AS req
    WHERE NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_constraint con
        JOIN pg_catalog.pg_class cls ON cls.oid = con.conrelid
        JOIN pg_catalog.pg_namespace ns ON ns.oid = cls.relnamespace
        WHERE ns.nspname = 'public'
          AND cls.relname = req
          AND con.contype = 'p'
    );

    IF v_missing_pk_tables IS NOT NULL THEN
        RAISE EXCEPTION 'Missing PRIMARY KEY on required tables: %', array_to_string(v_missing_pk_tables, ', ');
    END IF;

    SELECT array_agg(c_name ORDER BY c_name) INTO v_missing_core_constraints
    FROM unnest(ARRAY[
        'chk_liquidity_intents_opposite_types',
        'chk_liquidity_intents_capacity_invariant',
        'chk_liquidity_intents_window'
    ]) AS c_name
    WHERE NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_constraint con
        JOIN pg_catalog.pg_namespace ns ON ns.oid = con.connamespace
        WHERE ns.nspname = 'public'
          AND con.conname = c_name
    );

    IF v_missing_core_constraints IS NOT NULL THEN
        RAISE EXCEPTION 'Missing required Stage 2 liquidity_intents CHECK constraints: %', array_to_string(v_missing_core_constraints, ', ');
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'postgis'
    ) INTO v_postgis_exists;

    IF NOT v_postgis_exists THEN
        RAISE EXCEPTION 'PostGIS extension is not installed';
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_attribute a
        JOIN pg_catalog.pg_class cls ON cls.oid = a.attrelid
        JOIN pg_catalog.pg_namespace ns ON ns.oid = cls.relnamespace
        WHERE ns.nspname = 'public'
          AND cls.relname = 'liquidity_intents'
          AND a.attname = 'approx_location'
          AND pg_catalog.format_type(a.atttypid, a.atttypmod) ILIKE '%geography(Point,4326)%'
    ) INTO v_srid_4326_ok;

    IF NOT v_srid_4326_ok THEN
        RAISE EXCEPTION 'Expected public.liquidity_intents.approx_location to be geography(Point,4326)';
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

    RAISE NOTICE 'Stage 2 verification passed: %/25 required tables present (total public=%), RLS=%/%, PK+CHECK=OK, PostGIS/SRID4326=OK, BIGINT=OK, search_path=OK, anon_privs=0.',
        array_length(v_required_tables, 1), v_table_count, v_rls_enabled_count, v_table_count;
END;
$$;
