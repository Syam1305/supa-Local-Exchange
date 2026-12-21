-- Stage 4.42 Forward-Only Migration:
-- Idempotency Retention Enforcement, Bounded Cleanup, and SHA-256 Fingerprinting
--
-- Scope:
--   1. Internal helpers (`_idempotency_request_hash`, `_idempotency_prepare`,
--      `_idempotency_store`) using PostgreSQL built-in `pg_catalog.sha256` over
--      canonical UTF-8 `pg_catalog.jsonb_build_array(...)` serialization (no extension
--      dependencies; compatible with PostgreSQL 15 and PostgreSQL 17).
--   2. Strict 24-hour idempotency retention on lookup across all 12 idempotent RPCs:
--      - Expired records are never replayed.
--      - Expired terminal records (`completed`, `failed`) are deleted under advisory +
--        row lock (`FOR UPDATE`) so ordinary validation and safe replacement run cleanly.
--      - `in_progress` rows are never deleted.
--      - Legacy unexpired 32-char MD5 rows remain compatible during the 24h transition
--        window by comparing ONLY against the RPC's exact legacy MD5 digest (never
--        comparing MD5 to SHA-256).
--   3. Bounded batch cleanup function `public.cleanup_expired_idempotency_keys(INT DEFAULT 5000)`
--      using `FOR UPDATE OF ik SKIP LOCKED`, restricted to `service_role`/`postgres`.
--   4. Idempotent hourly `pg_cron` job `lex_cleanup_expired_idempotency_keys` (`0 * * * *`),
--      preserving `lex_expire_stale_lifecycle_records` untouched.

-- ============================================================================
-- 1. Internal Idempotency Helpers (REVOKE ALL FROM PUBLIC, anon, authenticated)
-- ============================================================================
CREATE OR REPLACE FUNCTION public._idempotency_request_hash(p_canonical jsonb)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
    SELECT pg_catalog.encode(
        pg_catalog.sha256(
            pg_catalog.convert_to(COALESCE(p_canonical, '[]'::jsonb)::text, 'UTF8')
        ),
        'hex'
    );
$function$;

CREATE OR REPLACE FUNCTION public._idempotency_prepare(
    p_user_id uuid,
    p_operation_name text,
    p_idempotency_key uuid,
    p_request_hash text,
    p_legacy_md5_hash text DEFAULT NULL::text,
    p_conflict_message text DEFAULT 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different request parameters'::text
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
    v_now TIMESTAMPTZ := pg_catalog.now();
    v_existing public.idempotency_keys%ROWTYPE;
    v_is_legacy_md5 BOOLEAN;
BEGIN
    IF p_user_id IS NULL OR p_operation_name IS NULL OR p_idempotency_key IS NULL THEN
        RETURN NULL;
    END IF;

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(
            p_user_id::text || ':' || p_operation_name || ':' || p_idempotency_key::text,
            0
        )
    );

    SELECT ik.*
    INTO v_existing
    FROM public.idempotency_keys AS ik
    WHERE ik.user_id = p_user_id
      AND ik.operation_name = p_operation_name
      AND ik.idempotency_key = p_idempotency_key
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    -- Enforce 24-hour replay retention strictly: never replay expired rows.
    -- Expired terminal rows are safely removed under advisory + row lock so
    -- ordinary lifecycle validation and replacement run cleanly.
    IF v_existing.expires_at <= v_now THEN
        IF v_existing.status IN ('completed', 'failed') THEN
            DELETE FROM public.idempotency_keys AS ik
            WHERE ik.user_id = p_user_id
              AND ik.operation_name = p_operation_name
              AND ik.idempotency_key = p_idempotency_key
              AND ik.expires_at <= v_now
              AND ik.status IN ('completed', 'failed');
        END IF;
        RETURN NULL;
    END IF;

    v_is_legacy_md5 := (
        pg_catalog.length(v_existing.request_hash) = 32
        AND v_existing.request_hash ~ '^[0-9a-f]{32}$'
    );

    IF v_is_legacy_md5 THEN
        IF p_legacy_md5_hash IS NULL OR v_existing.request_hash <> p_legacy_md5_hash THEN
            RAISE EXCEPTION '%', p_conflict_message
                USING ERRCODE = '23505';
        END IF;
    ELSIF v_existing.request_hash <> p_request_hash THEN
        RAISE EXCEPTION '%', p_conflict_message
            USING ERRCODE = '23505';
    END IF;

    IF v_existing.status = 'completed' AND v_existing.response_payload IS NOT NULL THEN
        RETURN v_existing.response_payload;
    END IF;

    RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public._idempotency_store(
    p_user_id uuid,
    p_operation_name text,
    p_idempotency_key uuid,
    p_request_hash text,
    p_response_payload jsonb
)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
    v_now TIMESTAMPTZ := pg_catalog.now();
BEGIN
    IF p_user_id IS NULL OR p_operation_name IS NULL OR p_idempotency_key IS NULL THEN
        RETURN;
    END IF;

    INSERT INTO public.idempotency_keys (
        user_id,
        operation_name,
        idempotency_key,
        request_hash,
        response_payload,
        status,
        expires_at,
        created_at
    ) VALUES (
        p_user_id,
        p_operation_name,
        p_idempotency_key,
        p_request_hash,
        p_response_payload,
        'completed',
        v_now + interval '24 hours',
        v_now
    )
    ON CONFLICT (user_id, operation_name, idempotency_key) DO UPDATE
    SET request_hash = EXCLUDED.request_hash,
        response_payload = EXCLUDED.response_payload,
        status = 'completed',
        expires_at = EXCLUDED.expires_at,
        created_at = EXCLUDED.created_at;
END;
$function$;

REVOKE ALL ON FUNCTION public._idempotency_request_hash(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._idempotency_prepare(uuid, text, uuid, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._idempotency_store(uuid, text, uuid, text, jsonb) FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 2. Updated Idempotent RPCs (SHA-256 Fingerprints + 24h Expiry Check)
-- ============================================================================
-- === create_my_liquidity_intent ===
CREATE OR REPLACE FUNCTION public.create_my_liquidity_intent(p_have_type text, p_need_type text, p_requested_amount_paise bigint, p_area_label text, p_approx_lat double precision, p_approx_lng double precision, p_discovery_radius_meters integer DEFAULT 3000, p_available_until timestamp with time zone DEFAULT NULL::timestamp with time zone, p_notes text DEFAULT NULL::text, p_status text DEFAULT 'active'::text, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_platform_user_id UUID;
    v_account_status TEXT;
    v_role TEXT;
    v_profile_completed BOOLEAN;
    v_have_type TEXT;
    v_need_type TEXT;
    v_initial_status TEXT;
    v_area_label TEXT;
    v_notes TEXT;
    v_snap_lat DOUBLE PRECISION;
    v_snap_lng DOUBLE PRECISION;
    v_geom extensions.geometry;
    v_geohash VARCHAR(12);
    v_available_from TIMESTAMPTZ := pg_catalog.now();
    v_available_until TIMESTAMPTZ;
    v_active_count INT;
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
    v_inserted public.liquidity_intents%ROWTYPE;
    v_response JSONB;
    v_phone_pattern CONSTANT TEXT := '(\+?[0-9][0-9\s\-().]{5,}[0-9])';
    v_url_pattern CONSTANT TEXT := '(https?://|www\.|\.(com|in|org|net|io|co)\M)';
    v_handle_pattern CONSTANT TEXT := '@[A-Za-z0-9._-]+';
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role, up.profile_completed
    INTO v_platform_user_id, v_account_status, v_role, v_profile_completed
    FROM public.platform_users AS pu
    JOIN public.user_profiles AS up ON up.user_id = pu.id
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_platform_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Provision user identity first'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_account_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF COALESCE(v_profile_completed, false) <> true THEN
        RAISE EXCEPTION 'PROFILE_INCOMPLETE: Complete your profile before creating an intent'
            USING ERRCODE = '42501';
    END IF;

    -- Validate have/need pair
    v_have_type := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_have_type, '')));
    v_need_type := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_need_type, '')));
    IF v_have_type NOT IN ('cash', 'upi') OR v_need_type NOT IN ('cash', 'upi') OR v_have_type = v_need_type THEN
        RAISE EXCEPTION 'INVALID_LIQUIDITY_TYPES: Must swap Cash for UPI or UPI for Cash'
            USING ERRCODE = '22023';
    END IF;

    -- Validate initial status (only draft or active permitted on creation)
    v_initial_status := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_status, 'active')));
    IF v_initial_status NOT IN ('active', 'draft') THEN
        RAISE EXCEPTION 'INVALID_STATUS: Initial status must be active or draft'
            USING ERRCODE = '22023';
    END IF;

    -- Validate integer paise amount (>= ₹100 floor from schema; upper product limit unresolved)
    IF p_requested_amount_paise IS NULL OR p_requested_amount_paise < 10000 THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Minimum liquidity intent amount is 10000 paise (INR 100)'
            USING ERRCODE = '22023';
    END IF;

    -- Validate area label (3..120 chars, no phone/URL/handle leakage)
    v_area_label := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_area_label, ''), '\s+', ' ', 'g')
    );
    IF pg_catalog.char_length(v_area_label) < 3 OR pg_catalog.char_length(v_area_label) > 120 THEN
        RAISE EXCEPTION 'INVALID_LOCALITY: Area label must be 3 to 120 characters'
            USING ERRCODE = '22023';
    END IF;
    IF v_area_label ~ v_phone_pattern OR v_area_label ~* v_url_pattern OR v_area_label ~ v_handle_pattern THEN
        RAISE EXCEPTION 'INVALID_LOCALITY: Area label cannot contain phone numbers, links, or handles'
            USING ERRCODE = '22023';
    END IF;

    -- Validate coordinates & fuzz/snap server-side onto ~1.1km grid (never persist exact GPS)
    IF p_approx_lat IS NULL OR p_approx_lng IS NULL
       OR p_approx_lat < -90 OR p_approx_lat > 90
       OR p_approx_lng < -180 OR p_approx_lng > 180 THEN
        RAISE EXCEPTION 'INVALID_LOCALITY: Approximate coordinates are out of range'
            USING ERRCODE = '22023';
    END IF;
    v_snap_lat := pg_catalog.round(p_approx_lat::numeric, 2)::double precision;
    v_snap_lng := pg_catalog.round(p_approx_lng::numeric, 2)::double precision;
    v_geom := extensions.ST_SetSRID(extensions.ST_MakePoint(v_snap_lng, v_snap_lat), 4326);
    v_geohash := pg_catalog.left(extensions.ST_GeoHash(v_geom, 6), 12);

    IF p_discovery_radius_meters IS NULL OR p_discovery_radius_meters < 500 OR p_discovery_radius_meters > 25000 THEN
        RAISE EXCEPTION 'INVALID_RADIUS: Discovery radius must be between 500 and 25000 meters'
            USING ERRCODE = '22023';
    END IF;

    v_available_until := COALESCE(p_available_until, v_available_from + interval '24 hours');
    IF v_available_until <= v_available_from OR v_available_until > v_available_from + interval '30 days' THEN
        RAISE EXCEPTION 'INVALID_AVAILABILITY_WINDOW: Availability must end after now and within 30 days'
            USING ERRCODE = '22023';
    END IF;

    v_notes := NULLIF(
        pg_catalog.btrim(pg_catalog.regexp_replace(COALESCE(p_notes, ''), '[[:cntrl:]]+', ' ', 'g')),
        ''
    );
    IF v_notes IS NOT NULL THEN
        IF pg_catalog.char_length(v_notes) > 280 THEN
            RAISE EXCEPTION 'INVALID_NOTES: Notes cannot exceed 280 characters'
                USING ERRCODE = '22023';
        END IF;
        IF v_notes ~ v_phone_pattern OR v_notes ~* v_url_pattern OR v_notes ~ v_handle_pattern THEN
            RAISE EXCEPTION 'INVALID_NOTES: Notes cannot contain phone numbers, links, or handles'
                USING ERRCODE = '22023';
        END IF;
    END IF;

    -- Idempotency check (protects against double-tap / retry duplicate creation)
    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'create_my_liquidity_intent',
                v_have_type,
                v_need_type,
                p_requested_amount_paise,
                v_area_label,
                p_approx_lat,
                p_approx_lng,
                v_geohash,
                p_discovery_radius_meters,
                CASE
                    WHEN p_available_until IS NULL THEN NULL
                    ELSE pg_catalog.to_char(p_available_until AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
                END,
                v_initial_status,
                v_notes
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws(
                '|',
                v_have_type,
                v_need_type,
                p_requested_amount_paise::text,
                v_area_label,
                v_geohash,
                p_discovery_radius_meters::text,
                v_initial_status,
                COALESCE(v_notes, '')
            )
        );
        v_replayed_payload := public._idempotency_prepare(
            v_platform_user_id,
            'create_my_liquidity_intent',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different payload'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN v_replayed_payload;
        END IF;
    END IF;

    -- Limit concurrent non-terminal intents per user to curb spam
    SELECT count(*)
    INTO v_active_count
    FROM public.liquidity_intents AS li
    WHERE li.owner_user_id = v_platform_user_id
      AND li.status IN ('draft', 'active', 'paused', 'partially_allocated', 'fully_allocated');

    IF v_active_count >= 10 THEN
        RAISE EXCEPTION 'TOO_MANY_ACTIVE_INTENTS: Maximum 10 active or paused intents allowed per user'
            USING ERRCODE = '54000';
    END IF;

    INSERT INTO public.liquidity_intents (
        owner_user_id,
        have_type,
        need_type,
        requested_amount_paise,
        approx_location,
        approx_geohash,
        area_label,
        discovery_radius_meters,
        available_from,
        available_until,
        notes,
        status
    )
    VALUES (
        v_platform_user_id,
        v_have_type,
        v_need_type,
        p_requested_amount_paise,
        v_geom::extensions.geography,
        v_geohash,
        v_area_label,
        p_discovery_radius_meters,
        v_available_from,
        v_available_until,
        v_notes,
        v_initial_status
    )
    RETURNING * INTO v_inserted;

    INSERT INTO public.intent_status_history (
        intent_id,
        previous_status,
        new_status,
        changed_by_user_id,
        reason,
        snapshot_requested_paise,
        snapshot_reserved_paise,
        snapshot_completed_paise
    )
    VALUES (
        v_inserted.id,
        NULL,
        v_inserted.status,
        v_platform_user_id,
        'Intent created by owner',
        v_inserted.requested_amount_paise,
        v_inserted.reserved_amount_paise,
        v_inserted.completed_amount_paise
    );

    INSERT INTO public.audit_logs (
        actor_user_id,
        actor_role,
        action,
        target_table,
        target_id,
        metadata_jsonb
    )
    VALUES (
        v_platform_user_id,
        v_role,
        'intent.created',
        'liquidity_intents',
        v_inserted.id,
        pg_catalog.jsonb_build_object(
            'have_type', v_inserted.have_type,
            'need_type', v_inserted.need_type,
            'requested_amount_paise', v_inserted.requested_amount_paise,
            'status', v_inserted.status
        )
    );

    v_response := public._build_my_intent_payload(v_inserted, true);

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_platform_user_id,
            'create_my_liquidity_intent',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$
;

-- === update_my_liquidity_intent ===
CREATE OR REPLACE FUNCTION public.update_my_liquidity_intent(p_intent_id uuid, p_requested_amount_paise bigint DEFAULT NULL::bigint, p_area_label text DEFAULT NULL::text, p_approx_lat double precision DEFAULT NULL::double precision, p_approx_lng double precision DEFAULT NULL::double precision, p_discovery_radius_meters integer DEFAULT NULL::integer, p_available_until timestamp with time zone DEFAULT NULL::timestamp with time zone, p_notes text DEFAULT NULL::text, p_clear_notes boolean DEFAULT false, p_activate_draft boolean DEFAULT false, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_platform_user_id UUID;
    v_account_status TEXT;
    v_role TEXT;
    v_intent public.liquidity_intents%ROWTYPE;
    v_new_requested BIGINT;
    v_new_area_label TEXT;
    v_new_geom extensions.geometry;
    v_new_geog extensions.geography;
    v_new_geohash VARCHAR(12);
    v_new_radius INT;
    v_new_until TIMESTAMPTZ;
    v_new_notes TEXT;
    v_new_status TEXT;
    v_snap_lat DOUBLE PRECISION;
    v_snap_lng DOUBLE PRECISION;
    v_updated public.liquidity_intents%ROWTYPE;
    v_norm_area_hash TEXT;
    v_norm_notes_hash TEXT;
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
    v_response JSONB;
    v_phone_pattern CONSTANT TEXT := '(\+?[0-9][0-9\s\-().]{5,}[0-9])';
    v_url_pattern CONSTANT TEXT := '(https?://|www\.|\.(com|in|org|net|io|co)\M)';
    v_handle_pattern CONSTANT TEXT := '@[A-Za-z0-9._-]+';
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_platform_user_id, v_account_status, v_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_platform_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_account_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF p_intent_id IS NULL THEN
        RAISE EXCEPTION 'INTENT_NOT_FOUND: Intent ID is required'
            USING ERRCODE = 'P0002';
    END IF;

    v_norm_area_hash := CASE
        WHEN p_area_label IS NULL THEN '<NULL>'
        ELSE pg_catalog.btrim(pg_catalog.regexp_replace(p_area_label, '\s+', ' ', 'g'))
    END;
    v_norm_notes_hash := CASE
        WHEN p_notes IS NULL THEN '<NULL>'
        ELSE COALESCE(
            NULLIF(pg_catalog.btrim(pg_catalog.regexp_replace(p_notes, '[[:cntrl:]]+', ' ', 'g')), ''),
            '<EMPTY>'
        )
    END;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'update_my_liquidity_intent',
                p_intent_id,
                p_requested_amount_paise,
                CASE
                    WHEN p_area_label IS NULL THEN NULL
                    ELSE pg_catalog.btrim(pg_catalog.regexp_replace(p_area_label, '\s+', ' ', 'g'))
                END,
                p_approx_lat,
                p_approx_lng,
                p_discovery_radius_meters,
                CASE
                    WHEN p_available_until IS NULL THEN NULL
                    ELSE pg_catalog.to_char(p_available_until AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
                END,
                CASE
                    WHEN p_notes IS NULL THEN NULL
                    ELSE pg_catalog.btrim(pg_catalog.regexp_replace(p_notes, '[[:cntrl:]]+', ' ', 'g'))
                END,
                COALESCE(p_clear_notes, false),
                COALESCE(p_activate_draft, false)
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws(
                '|',
                'update_my_liquidity_intent',
                p_intent_id::text,
                COALESCE(p_requested_amount_paise::text, '<NULL>'),
                v_norm_area_hash,
                COALESCE(p_approx_lat::text, '<NULL>'),
                COALESCE(p_approx_lng::text, '<NULL>'),
                COALESCE(p_discovery_radius_meters::text, '<NULL>'),
                COALESCE(pg_catalog.to_char(p_available_until AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'), '<NULL>'),
                v_norm_notes_hash,
                COALESCE(p_clear_notes, false)::text,
                COALESCE(p_activate_draft, false)::text
            )
        );
        v_replayed_payload := public._idempotency_prepare(
            v_platform_user_id,
            'update_my_liquidity_intent',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different update parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN v_replayed_payload;
        END IF;
    END IF;

    SELECT *
    INTO v_intent
    FROM public.liquidity_intents AS li
    WHERE li.id = p_intent_id
      AND li.owner_user_id = v_platform_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'INTENT_NOT_FOUND: Intent not found or not owned by caller'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_intent.status IN ('completed', 'cancelled', 'expired') THEN
        RAISE EXCEPTION 'INTENT_IMMUTABLE: Terminal intents (%) cannot be edited', v_intent.status
            USING ERRCODE = '22023';
    END IF;

    IF v_intent.available_until <= pg_catalog.now() THEN
        RAISE EXCEPTION 'INTENT_EXPIRED: Intent availability window has expired'
            USING ERRCODE = '22023';
    END IF;

    -- Amount check (respecting reserved + completed capacity floor)
    v_new_requested := COALESCE(p_requested_amount_paise, v_intent.requested_amount_paise);
    IF v_new_requested < 10000 THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Minimum liquidity intent amount is 10000 paise (INR 100)'
            USING ERRCODE = '22023';
    END IF;
    IF v_new_requested < (v_intent.reserved_amount_paise + v_intent.completed_amount_paise) THEN
        RAISE EXCEPTION 'AMOUNT_BELOW_ALLOCATED: Requested amount cannot be less than reserved + completed capacity'
            USING ERRCODE = '22023';
    END IF;

    -- Locality edits allowed only before any reservation/completion exists
    v_new_area_label := v_intent.area_label;
    v_new_geog := v_intent.approx_location;
    v_new_geohash := v_intent.approx_geohash;

    IF p_area_label IS NOT NULL OR p_approx_lat IS NOT NULL OR p_approx_lng IS NOT NULL THEN
        IF v_intent.reserved_amount_paise > 0 OR v_intent.completed_amount_paise > 0 THEN
            RAISE EXCEPTION 'LOCALITY_LOCKED: Locality cannot change once liquidity is allocated'
                USING ERRCODE = '22023';
        END IF;

        IF p_area_label IS NOT NULL THEN
            v_new_area_label := pg_catalog.btrim(
                pg_catalog.regexp_replace(p_area_label, '\s+', ' ', 'g')
            );
            IF pg_catalog.char_length(v_new_area_label) < 3 OR pg_catalog.char_length(v_new_area_label) > 120 THEN
                RAISE EXCEPTION 'INVALID_LOCALITY: Area label must be 3 to 120 characters'
                    USING ERRCODE = '22023';
            END IF;
            IF v_new_area_label ~ v_phone_pattern OR v_new_area_label ~* v_url_pattern OR v_new_area_label ~ v_handle_pattern THEN
                RAISE EXCEPTION 'INVALID_LOCALITY: Area label cannot contain phone numbers, links, or handles'
                    USING ERRCODE = '22023';
            END IF;
        END IF;

        IF p_approx_lat IS NOT NULL OR p_approx_lng IS NOT NULL THEN
            IF p_approx_lat IS NULL OR p_approx_lng IS NULL
               OR p_approx_lat < -90 OR p_approx_lat > 90
               OR p_approx_lng < -180 OR p_approx_lng > 180 THEN
                RAISE EXCEPTION 'INVALID_LOCALITY: Approximate coordinates must both be valid'
                    USING ERRCODE = '22023';
            END IF;
            v_snap_lat := pg_catalog.round(p_approx_lat::numeric, 2)::double precision;
            v_snap_lng := pg_catalog.round(p_approx_lng::numeric, 2)::double precision;
            v_new_geom := extensions.ST_SetSRID(extensions.ST_MakePoint(v_snap_lng, v_snap_lat), 4326);
            v_new_geog := v_new_geom::extensions.geography;
            v_new_geohash := pg_catalog.left(extensions.ST_GeoHash(v_new_geom, 6), 12);
        END IF;
    END IF;

    v_new_radius := COALESCE(p_discovery_radius_meters, v_intent.discovery_radius_meters);
    IF v_new_radius < 500 OR v_new_radius > 25000 THEN
        RAISE EXCEPTION 'INVALID_RADIUS: Discovery radius must be between 500 and 25000 meters'
            USING ERRCODE = '22023';
    END IF;

    v_new_until := COALESCE(p_available_until, v_intent.available_until);
    IF v_new_until <= v_intent.available_from
       OR v_new_until <= pg_catalog.now()
       OR v_new_until > pg_catalog.now() + interval '30 days' THEN
        RAISE EXCEPTION 'INVALID_AVAILABILITY_WINDOW: Availability window must end after start time, in the future, and within 30 days'
            USING ERRCODE = '22023';
    END IF;

    IF COALESCE(p_clear_notes, false) THEN
        v_new_notes := NULL;
    ELSIF p_notes IS NOT NULL THEN
        v_new_notes := NULLIF(
            pg_catalog.btrim(pg_catalog.regexp_replace(p_notes, '[[:cntrl:]]+', ' ', 'g')),
            ''
        );
        IF v_new_notes IS NOT NULL THEN
            IF pg_catalog.char_length(v_new_notes) > 280 THEN
                RAISE EXCEPTION 'INVALID_NOTES: Notes cannot exceed 280 characters'
                    USING ERRCODE = '22023';
            END IF;
            IF v_new_notes ~ v_phone_pattern OR v_new_notes ~* v_url_pattern OR v_new_notes ~ v_handle_pattern THEN
                RAISE EXCEPTION 'INVALID_NOTES: Notes cannot contain phone numbers, links, or handles'
                    USING ERRCODE = '22023';
            END IF;
        END IF;
    ELSE
        v_new_notes := v_intent.notes;
    END IF;

    -- Recalculate status safely within valid states; zero-reserved & fully
    -- completed capacity must transition directly to `completed`.
    v_new_status := v_intent.status;
    IF p_activate_draft THEN
        IF v_intent.status <> 'draft' THEN
            RAISE EXCEPTION 'INVALID_STATUS_TRANSITION: Only draft intents can be activated via update'
                USING ERRCODE = '22023';
        END IF;
        v_new_status := 'active';
    ELSIF v_intent.reserved_amount_paise = 0
          AND v_intent.completed_amount_paise >= v_new_requested THEN
        v_new_status := 'completed';
    ELSIF v_intent.status IN ('active', 'partially_allocated', 'fully_allocated') THEN
        IF v_new_requested = (v_intent.reserved_amount_paise + v_intent.completed_amount_paise) THEN
            v_new_status := 'fully_allocated';
        ELSIF (v_intent.reserved_amount_paise + v_intent.completed_amount_paise) > 0 THEN
            v_new_status := 'partially_allocated';
        ELSE
            v_new_status := 'active';
        END IF;
    END IF;

    UPDATE public.liquidity_intents
    SET
        requested_amount_paise = v_new_requested,
        approx_location = v_new_geog,
        approx_geohash = v_new_geohash,
        area_label = v_new_area_label,
        discovery_radius_meters = v_new_radius,
        available_until = v_new_until,
        notes = v_new_notes,
        status = v_new_status,
        version = v_intent.version + 1
    WHERE id = v_intent.id
    RETURNING * INTO v_updated;

    IF v_updated.status <> v_intent.status
       OR v_updated.requested_amount_paise <> v_intent.requested_amount_paise THEN
        INSERT INTO public.intent_status_history (
            intent_id,
            previous_status,
            new_status,
            changed_by_user_id,
            reason,
            snapshot_requested_paise,
            snapshot_reserved_paise,
            snapshot_completed_paise
        )
        VALUES (
            v_updated.id,
            v_intent.status,
            v_updated.status,
            v_platform_user_id,
            'Intent details updated by owner',
            v_updated.requested_amount_paise,
            v_updated.reserved_amount_paise,
            v_updated.completed_amount_paise
        );
    END IF;

    INSERT INTO public.audit_logs (
        actor_user_id,
        actor_role,
        action,
        target_table,
        target_id,
        metadata_jsonb
    )
    VALUES (
        v_platform_user_id,
        v_role,
        'intent.updated',
        'liquidity_intents',
        v_updated.id,
        pg_catalog.jsonb_build_object(
            'previous_status', v_intent.status,
            'new_status', v_updated.status,
            'requested_amount_paise', v_updated.requested_amount_paise,
            'version', v_updated.version
        )
    );

    v_response := public._build_my_intent_payload(v_updated, true);

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_platform_user_id,
            'update_my_liquidity_intent',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$
;

-- === pause_my_liquidity_intent ===
CREATE OR REPLACE FUNCTION public.pause_my_liquidity_intent(p_intent_id uuid, p_pause boolean DEFAULT true, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_platform_user_id UUID;
    v_account_status TEXT;
    v_role TEXT;
    v_pause BOOLEAN := COALESCE(p_pause, true);
    v_intent public.liquidity_intents%ROWTYPE;
    v_new_status TEXT;
    v_updated public.liquidity_intents%ROWTYPE;
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
    v_response JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_platform_user_id, v_account_status, v_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_platform_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_account_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF p_intent_id IS NULL THEN
        RAISE EXCEPTION 'INTENT_NOT_FOUND: Intent ID is required'
            USING ERRCODE = 'P0002';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'pause_my_liquidity_intent',
                p_intent_id,
                v_pause
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws(
                '|',
                'pause_my_liquidity_intent',
                p_intent_id::text,
                v_pause::text
            )
        );
        v_replayed_payload := public._idempotency_prepare(
            v_platform_user_id,
            'pause_my_liquidity_intent',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different pause/resume parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN v_replayed_payload;
        END IF;
    END IF;

    SELECT *
    INTO v_intent
    FROM public.liquidity_intents AS li
    WHERE li.id = p_intent_id
      AND li.owner_user_id = v_platform_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'INTENT_NOT_FOUND: Intent not found or not owned by caller'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_pause THEN
        IF v_intent.status NOT IN ('active', 'partially_allocated') THEN
            RAISE EXCEPTION 'INVALID_STATUS_TRANSITION: Cannot pause intent from status %', v_intent.status
                USING ERRCODE = '22023';
        END IF;
        v_new_status := 'paused';
    ELSE
        IF v_intent.status <> 'paused' THEN
            RAISE EXCEPTION 'INVALID_STATUS_TRANSITION: Only paused intents can be resumed (current: %)', v_intent.status
                USING ERRCODE = '22023';
        END IF;
        IF v_intent.available_until <= pg_catalog.now() THEN
            RAISE EXCEPTION 'INTENT_EXPIRED: Cannot resume an intent past its availability window'
                USING ERRCODE = '22023';
        END IF;
        IF v_intent.reserved_amount_paise = 0
           AND v_intent.completed_amount_paise >= v_intent.requested_amount_paise THEN
            v_new_status := 'completed';
        ELSIF v_intent.requested_amount_paise = (v_intent.reserved_amount_paise + v_intent.completed_amount_paise) THEN
            v_new_status := 'fully_allocated';
        ELSIF (v_intent.reserved_amount_paise + v_intent.completed_amount_paise) > 0 THEN
            v_new_status := 'partially_allocated';
        ELSE
            v_new_status := 'active';
        END IF;
    END IF;

    UPDATE public.liquidity_intents
    SET
        status = v_new_status,
        version = v_intent.version + 1
    WHERE id = v_intent.id
    RETURNING * INTO v_updated;

    INSERT INTO public.intent_status_history (
        intent_id,
        previous_status,
        new_status,
        changed_by_user_id,
        reason,
        snapshot_requested_paise,
        snapshot_reserved_paise,
        snapshot_completed_paise
    )
    VALUES (
        v_updated.id,
        v_intent.status,
        v_updated.status,
        v_platform_user_id,
        CASE WHEN v_pause THEN 'Paused by owner' ELSE 'Resumed by owner' END,
        v_updated.requested_amount_paise,
        v_updated.reserved_amount_paise,
        v_updated.completed_amount_paise
    );

    INSERT INTO public.audit_logs (
        actor_user_id,
        actor_role,
        action,
        target_table,
        target_id,
        metadata_jsonb
    )
    VALUES (
        v_platform_user_id,
        v_role,
        CASE WHEN v_pause THEN 'intent.paused' ELSE 'intent.resumed' END,
        'liquidity_intents',
        v_updated.id,
        pg_catalog.jsonb_build_object(
            'previous_status', v_intent.status,
            'new_status', v_updated.status,
            'version', v_updated.version
        )
    );

    v_response := public._build_my_intent_payload(v_updated, true);

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_platform_user_id,
            'pause_my_liquidity_intent',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$
;

-- === cancel_my_liquidity_intent ===
CREATE OR REPLACE FUNCTION public.cancel_my_liquidity_intent(p_intent_id uuid, p_reason text DEFAULT NULL::text, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_platform_user_id UUID;
    v_account_status TEXT;
    v_role TEXT;
    v_intent public.liquidity_intents%ROWTYPE;
    v_norm_reason TEXT;
    v_reason TEXT;
    v_updated public.liquidity_intents%ROWTYPE;
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
    v_response JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_platform_user_id, v_account_status, v_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_platform_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_account_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF p_intent_id IS NULL THEN
        RAISE EXCEPTION 'INTENT_NOT_FOUND: Intent ID is required'
            USING ERRCODE = 'P0002';
    END IF;

    v_norm_reason := NULLIF(
        pg_catalog.btrim(pg_catalog.regexp_replace(COALESCE(p_reason, ''), '[[:cntrl:]]+', ' ', 'g')),
        ''
    );

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'cancel_my_liquidity_intent',
                p_intent_id,
                v_norm_reason
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws(
                '|',
                'cancel_my_liquidity_intent',
                p_intent_id::text,
                COALESCE(v_norm_reason, '<NULL>')
            )
        );
        v_replayed_payload := public._idempotency_prepare(
            v_platform_user_id,
            'cancel_my_liquidity_intent',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different cancellation parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN v_replayed_payload;
        END IF;
    END IF;

    SELECT *
    INTO v_intent
    FROM public.liquidity_intents AS li
    WHERE li.id = p_intent_id
      AND li.owner_user_id = v_platform_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'INTENT_NOT_FOUND: Intent not found or not owned by caller'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_intent.status IN ('completed', 'cancelled', 'expired') THEN
        RAISE EXCEPTION 'INVALID_STATUS_TRANSITION: Intent is already terminal (%)', v_intent.status
            USING ERRCODE = '22023';
    END IF;

    IF v_intent.reserved_amount_paise > 0 THEN
        RAISE EXCEPTION 'ACTIVE_RESERVATIONS_EXIST: Cannot cancel intent while liquidity is reserved'
            USING ERRCODE = '55000';
    END IF;

    v_reason := COALESCE(v_norm_reason, 'Cancelled by owner');

    UPDATE public.liquidity_intents
    SET
        status = 'cancelled',
        version = v_intent.version + 1
    WHERE id = v_intent.id
    RETURNING * INTO v_updated;

    INSERT INTO public.intent_status_history (
        intent_id,
        previous_status,
        new_status,
        changed_by_user_id,
        reason,
        snapshot_requested_paise,
        snapshot_reserved_paise,
        snapshot_completed_paise
    )
    VALUES (
        v_updated.id,
        v_intent.status,
        'cancelled',
        v_platform_user_id,
        pg_catalog.left(v_reason, 200),
        v_updated.requested_amount_paise,
        v_updated.reserved_amount_paise,
        v_updated.completed_amount_paise
    );

    INSERT INTO public.audit_logs (
        actor_user_id,
        actor_role,
        action,
        target_table,
        target_id,
        metadata_jsonb
    )
    VALUES (
        v_platform_user_id,
        v_role,
        'intent.cancelled',
        'liquidity_intents',
        v_updated.id,
        pg_catalog.jsonb_build_object(
            'previous_status', v_intent.status,
            'version', v_updated.version
        )
    );

    v_response := public._build_my_intent_payload(v_updated, true);

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_platform_user_id,
            'cancel_my_liquidity_intent',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$
;

-- === create_match_request ===
CREATE OR REPLACE FUNCTION public.create_match_request(p_requester_intent_id uuid, p_target_intent_id uuid, p_proposed_amount_paise bigint, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_caller_profile_completed BOOLEAN;
    v_idem_key UUID := COALESCE(p_idempotency_key, gen_random_uuid());
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
    v_req_intent public.liquidity_intents%ROWTYPE;
    v_tgt_intent public.liquidity_intents%ROWTYPE;
    v_row RECORD;
    v_tgt_account_status TEXT;
    v_tgt_profile_completed BOOLEAN;
    v_expires_at TIMESTAMPTZ;
    v_request_id UUID;
    v_response JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role, up.profile_completed
    INTO v_caller_user_id, v_caller_status, v_caller_role, v_caller_profile_completed
    FROM public.platform_users AS pu
    JOIN public.user_profiles AS up ON up.user_id = pu.id
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_caller_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Provision user identity first'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF COALESCE(v_caller_profile_completed, false) <> true THEN
        RAISE EXCEPTION 'PROFILE_INCOMPLETE: Complete your profile before requesting a match'
            USING ERRCODE = '42501';
    END IF;

    IF p_requester_intent_id IS NULL OR p_target_intent_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_INTENTS: Both requester and target intent IDs are required'
            USING ERRCODE = '22023';
    END IF;

    IF p_requester_intent_id = p_target_intent_id THEN
        RAISE EXCEPTION 'SELF_MATCH_NOT_ALLOWED: Cannot match an intent with itself'
            USING ERRCODE = '22023';
    END IF;

    IF p_proposed_amount_paise IS NULL OR p_proposed_amount_paise < 10000 THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Minimum proposed match amount is 10000 paise (INR 100)'
            USING ERRCODE = '22023';
    END IF;

    -- Idempotency replay protection
    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'create_match_request',
                p_requester_intent_id,
                p_target_intent_id,
                p_proposed_amount_paise
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws(
                '|',
                p_requester_intent_id::text,
                p_target_intent_id::text,
                p_proposed_amount_paise::text
            )
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'create_match_request',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different request parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN public._build_my_match_request_payload(
                (v_replayed_payload ->> 'id')::uuid,
                v_caller_user_id
            );
        END IF;
    END IF;

    -- Deterministic ordered row lock on both intents to prevent deadlocks
    FOR v_row IN
        SELECT *
        FROM public.liquidity_intents AS li
        WHERE li.id IN (p_requester_intent_id, p_target_intent_id)
        ORDER BY li.id ASC
        FOR UPDATE
    LOOP
        IF v_row.id = p_requester_intent_id THEN
            v_req_intent := v_row;
        ELSIF v_row.id = p_target_intent_id THEN
            v_tgt_intent := v_row;
        END IF;
    END LOOP;

    IF v_req_intent.id IS NULL OR v_tgt_intent.id IS NULL THEN
        RAISE EXCEPTION 'INTENT_NOT_FOUND: One or both intents do not exist'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_req_intent.owner_user_id <> v_caller_user_id THEN
        RAISE EXCEPTION 'NOT_INTENT_OWNER: You do not own the requester intent'
            USING ERRCODE = '42501';
    END IF;

    IF v_tgt_intent.owner_user_id = v_caller_user_id THEN
        RAISE EXCEPTION 'SELF_MATCH_NOT_ALLOWED: Cannot send a match request to your own intent'
            USING ERRCODE = '22023';
    END IF;

    SELECT pu.account_status, up.profile_completed
    INTO v_tgt_account_status, v_tgt_profile_completed
    FROM public.platform_users AS pu
    JOIN public.user_profiles AS up ON up.user_id = pu.id
    WHERE pu.id = v_tgt_intent.owner_user_id;

    IF v_tgt_account_status <> 'active' OR COALESCE(v_tgt_profile_completed, false) <> true THEN
        RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Target user is unavailable'
            USING ERRCODE = '55000';
    END IF;

    IF public.is_blocked_pair(v_caller_user_id, v_tgt_intent.owner_user_id) THEN
        RAISE EXCEPTION 'USER_BLOCKED: Cannot match with a blocked user'
            USING ERRCODE = '42501';
    END IF;

    IF v_req_intent.have_type = v_tgt_intent.have_type
       OR v_req_intent.need_type <> v_tgt_intent.have_type
       OR v_tgt_intent.need_type <> v_req_intent.have_type THEN
        RAISE EXCEPTION 'INCOMPATIBLE_INTENTS: Intents must have opposite Cash <-> UPI directions'
            USING ERRCODE = '22023';
    END IF;

    IF v_req_intent.status NOT IN ('active', 'partially_allocated')
       OR v_tgt_intent.status NOT IN ('active', 'partially_allocated')
       OR v_req_intent.available_until <= pg_catalog.now()
       OR v_tgt_intent.available_until <= pg_catalog.now() THEN
        RAISE EXCEPTION 'INTENT_NOT_ELIGIBLE: Both intents must be active or partially allocated and unexpired'
            USING ERRCODE = '55000';
    END IF;

    IF p_proposed_amount_paise > LEAST(v_req_intent.remaining_amount_paise, v_tgt_intent.remaining_amount_paise) THEN
        RAISE EXCEPTION 'INSUFFICIENT_REMAINING_LIQUIDITY: Proposed amount exceeds remaining available capacity'
            USING ERRCODE = '55000';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.match_requests AS mr
        WHERE LEAST(mr.requester_intent_id, mr.target_intent_id) = LEAST(p_requester_intent_id, p_target_intent_id)
          AND GREATEST(mr.requester_intent_id, mr.target_intent_id) = GREATEST(p_requester_intent_id, p_target_intent_id)
          AND mr.status = 'pending'
    ) THEN
        RAISE EXCEPTION 'DUPLICATE_PENDING_REQUEST: A pending match request already exists for this intent pair'
            USING ERRCODE = '23505';
    END IF;

    v_expires_at := LEAST(
        pg_catalog.now() + interval '15 minutes',
        v_req_intent.available_until,
        v_tgt_intent.available_until
    );

    INSERT INTO public.match_requests (
        requester_user_id,
        requester_intent_id,
        target_user_id,
        target_intent_id,
        proposed_amount_paise,
        status,
        idempotency_key,
        expires_at
    )
    VALUES (
        v_caller_user_id,
        v_req_intent.id,
        v_tgt_intent.owner_user_id,
        v_tgt_intent.id,
        p_proposed_amount_paise,
        'pending',
        v_idem_key,
        v_expires_at
    )
    RETURNING id INTO v_request_id;

    INSERT INTO public.match_events (
        match_request_id,
        actor_user_id,
        event_type,
        payload_jsonb
    )
    VALUES (
        v_request_id,
        v_caller_user_id,
        'match_request.created',
        pg_catalog.jsonb_build_object(
            'proposed_amount_paise', p_proposed_amount_paise,
            'expires_at', v_expires_at
        )
    );

    INSERT INTO public.notification_events (
        recipient_user_id,
        event_type,
        title,
        body,
        payload_jsonb
    )
    VALUES (
        v_tgt_intent.owner_user_id,
        'match_request_received',
        'New Match Request',
        'A peer proposed a liquidity match with your intent.',
        pg_catalog.jsonb_build_object(
            'match_request_id', v_request_id,
            'proposed_amount_paise', p_proposed_amount_paise
        )
    );

    INSERT INTO public.audit_logs (
        actor_user_id,
        actor_role,
        action,
        target_table,
        target_id,
        metadata_jsonb
    )
    VALUES (
        v_caller_user_id,
        v_caller_role,
        'match_request.created',
        'match_requests',
        v_request_id,
        pg_catalog.jsonb_build_object(
            'proposed_amount_paise', p_proposed_amount_paise
        )
    );

    v_response := public._build_my_match_request_payload(v_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'create_match_request',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$
;

-- === respond_to_match_request ===
CREATE OR REPLACE FUNCTION public.respond_to_match_request(p_match_request_id uuid, p_action text, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_action TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_action, '')));
    v_idem_key UUID := COALESCE(p_idempotency_key, gen_random_uuid());
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
    v_mr public.match_requests%ROWTYPE;
    v_req_intent public.liquidity_intents%ROWTYPE;
    v_tgt_intent public.liquidity_intents%ROWTYPE;
    v_row RECORD;
    v_req_owner_status TEXT;
    v_tgt_owner_status TEXT;
    v_req_new_reserved BIGINT;
    v_tgt_new_reserved BIGINT;
    v_req_new_status TEXT;
    v_tgt_new_status TEXT;
    v_cash_intent_id UUID;
    v_upi_intent_id UUID;
    v_cash_user_id UUID;
    v_upi_user_id UUID;
    v_reservation_expires_at TIMESTAMPTZ;
    v_allocation_id UUID;
    v_notify_user_id UUID;
    v_response JSONB;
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
        RAISE EXCEPTION 'NOT_PROVISIONED: Provision user identity first'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    IF v_action NOT IN ('accept', 'decline', 'withdraw') THEN
        RAISE EXCEPTION 'INVALID_ACTION: Action must be accept, decline, or withdraw'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'respond_to_match_request',
                p_match_request_id,
                v_action
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_match_request_id::text, v_action)
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'respond_to_match_request',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different action'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN public._build_my_match_request_payload(p_match_request_id, v_caller_user_id);
        END IF;
    END IF;

    SELECT *
    INTO v_mr
    FROM public.match_requests AS mr
    WHERE mr.id = p_match_request_id
      AND v_caller_user_id IN (mr.requester_user_id, mr.target_user_id)
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'REQUEST_NOT_FOUND: Match request not found for caller'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_action IN ('accept', 'decline') AND v_mr.target_user_id <> v_caller_user_id THEN
        RAISE EXCEPTION 'UNAUTHORIZED_ACTION: Only the request recipient can accept or decline'
            USING ERRCODE = '42501';
    END IF;

    IF v_action = 'withdraw' AND v_mr.requester_user_id <> v_caller_user_id THEN
        RAISE EXCEPTION 'UNAUTHORIZED_ACTION: Only the requester can withdraw a pending request'
            USING ERRCODE = '42501';
    END IF;

    IF v_mr.status <> 'pending' THEN
        RAISE EXCEPTION 'REQUEST_NOT_PENDING: Match request is already %', v_mr.status
            USING ERRCODE = '55000';
    END IF;

    IF v_mr.expires_at <= pg_catalog.now() THEN
        RAISE EXCEPTION 'REQUEST_EXPIRED: Match request has expired'
            USING ERRCODE = '55000';
    END IF;

    IF v_action IN ('decline', 'withdraw') THEN
        UPDATE public.match_requests
        SET status = CASE WHEN v_action = 'decline' THEN 'declined' ELSE 'withdrawn' END,
            responded_at = pg_catalog.now()
        WHERE id = v_mr.id;

        INSERT INTO public.match_events (
            match_request_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_mr.id,
            v_caller_user_id,
            CASE WHEN v_action = 'decline' THEN 'match_request.declined' ELSE 'match_request.withdrawn' END,
            pg_catalog.jsonb_build_object('action', v_action)
        );

        v_notify_user_id := CASE
            WHEN v_action = 'decline' THEN v_mr.requester_user_id
            ELSE v_mr.target_user_id
        END;

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb
        ) VALUES (
            v_notify_user_id,
            CASE WHEN v_action = 'decline' THEN 'match_request_declined' ELSE 'match_request_withdrawn' END,
            CASE WHEN v_action = 'decline' THEN 'Match Request Declined' ELSE 'Match Request Withdrawn' END,
            CASE WHEN v_action = 'decline' THEN 'The peer declined your match request.' ELSE 'The peer withdrew their match request.' END,
            pg_catalog.jsonb_build_object('match_request_id', v_mr.id)
        );

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            v_caller_user_id,
            v_caller_role,
            CASE WHEN v_action = 'decline' THEN 'match_request.declined' ELSE 'match_request.withdrawn' END,
            'match_requests',
            v_mr.id,
            pg_catalog.jsonb_build_object('action', v_action)
        );
    ELSE
        FOR v_row IN
            SELECT *
            FROM public.liquidity_intents AS li
            WHERE li.id IN (v_mr.requester_intent_id, v_mr.target_intent_id)
            ORDER BY li.id ASC
            FOR UPDATE
        LOOP
            IF v_row.id = v_mr.requester_intent_id THEN
                v_req_intent := v_row;
            ELSIF v_row.id = v_mr.target_intent_id THEN
                v_tgt_intent := v_row;
            END IF;
        END LOOP;

        IF v_req_intent.id IS NULL OR v_tgt_intent.id IS NULL THEN
            RAISE EXCEPTION 'INTENT_NOT_FOUND: Underlying liquidity intent missing'
                USING ERRCODE = 'P0002';
        END IF;

        IF v_req_intent.owner_user_id = v_tgt_intent.owner_user_id THEN
            RAISE EXCEPTION 'SELF_MATCH_NOT_ALLOWED: Cannot allocate against your own intent'
                USING ERRCODE = '22023';
        END IF;

        SELECT account_status INTO v_req_owner_status
        FROM public.platform_users WHERE id = v_req_intent.owner_user_id;
        SELECT account_status INTO v_tgt_owner_status
        FROM public.platform_users WHERE id = v_tgt_intent.owner_user_id;

        IF v_req_owner_status <> 'active' OR v_tgt_owner_status <> 'active' THEN
            RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Both users must be active'
                USING ERRCODE = '55000';
        END IF;

        IF public.is_blocked_pair(v_req_intent.owner_user_id, v_tgt_intent.owner_user_id) THEN
            RAISE EXCEPTION 'USER_BLOCKED: Cannot accept request between blocked users'
                USING ERRCODE = '42501';
        END IF;

        IF v_req_intent.have_type = v_tgt_intent.have_type
           OR v_req_intent.need_type <> v_tgt_intent.have_type
           OR v_tgt_intent.need_type <> v_req_intent.have_type THEN
            RAISE EXCEPTION 'INCOMPATIBLE_INTENTS: Intents no longer have opposite Cash <-> UPI directions'
                USING ERRCODE = '22023';
        END IF;

        IF v_req_intent.status NOT IN ('active', 'partially_allocated')
           OR v_tgt_intent.status NOT IN ('active', 'partially_allocated')
           OR v_req_intent.available_until <= pg_catalog.now()
           OR v_tgt_intent.available_until <= pg_catalog.now() THEN
            RAISE EXCEPTION 'INTENT_NOT_ELIGIBLE: Both intents must remain active/partially allocated and unexpired'
                USING ERRCODE = '55000';
        END IF;

        IF v_mr.proposed_amount_paise > LEAST(v_req_intent.remaining_amount_paise, v_tgt_intent.remaining_amount_paise) THEN
            RAISE EXCEPTION 'INSUFFICIENT_REMAINING_LIQUIDITY: Remaining capacity on one or both intents is too low'
                USING ERRCODE = '55000';
        END IF;

        v_req_new_reserved := v_req_intent.reserved_amount_paise + v_mr.proposed_amount_paise;
        v_tgt_new_reserved := v_tgt_intent.reserved_amount_paise + v_mr.proposed_amount_paise;

        v_req_new_status := CASE
            WHEN (v_req_new_reserved + v_req_intent.completed_amount_paise) = v_req_intent.requested_amount_paise
                THEN 'fully_allocated'
            ELSE 'partially_allocated'
        END;
        v_tgt_new_status := CASE
            WHEN (v_tgt_new_reserved + v_tgt_intent.completed_amount_paise) = v_tgt_intent.requested_amount_paise
                THEN 'fully_allocated'
            ELSE 'partially_allocated'
        END;

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_req_new_reserved,
            status = v_req_new_status,
            version = v_req_intent.version + 1
        WHERE id = v_req_intent.id;

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_tgt_new_reserved,
            status = v_tgt_new_status,
            version = v_tgt_intent.version + 1
        WHERE id = v_tgt_intent.id;

        INSERT INTO public.intent_status_history (
            intent_id, previous_status, new_status, changed_by_user_id, reason,
            snapshot_requested_paise, snapshot_reserved_paise, snapshot_completed_paise
        ) VALUES
        (
            v_req_intent.id, v_req_intent.status, v_req_new_status, v_caller_user_id,
            'Capacity reserved via match allocation',
            v_req_intent.requested_amount_paise, v_req_new_reserved, v_req_intent.completed_amount_paise
        ),
        (
            v_tgt_intent.id, v_tgt_intent.status, v_tgt_new_status, v_caller_user_id,
            'Capacity reserved via match allocation',
            v_tgt_intent.requested_amount_paise, v_tgt_new_reserved, v_tgt_intent.completed_amount_paise
        );

        UPDATE public.match_requests
        SET status = 'converted_to_allocation',
            responded_at = pg_catalog.now()
        WHERE id = v_mr.id;

        IF v_req_intent.have_type = 'cash' THEN
            v_cash_intent_id := v_req_intent.id;
            v_cash_user_id := v_req_intent.owner_user_id;
            v_upi_intent_id := v_tgt_intent.id;
            v_upi_user_id := v_tgt_intent.owner_user_id;
        ELSE
            v_cash_intent_id := v_tgt_intent.id;
            v_cash_user_id := v_tgt_intent.owner_user_id;
            v_upi_intent_id := v_req_intent.id;
            v_upi_user_id := v_req_intent.owner_user_id;
        END IF;

        v_reservation_expires_at := LEAST(
            pg_catalog.now() + interval '2 hours',
            v_req_intent.available_until,
            v_tgt_intent.available_until
        );

        INSERT INTO public.match_allocations (
            match_request_id,
            cash_provider_intent_id,
            upi_provider_intent_id,
            cash_provider_user_id,
            upi_provider_user_id,
            allocated_amount_paise,
            status,
            reservation_expires_at,
            idempotency_key
        )
        VALUES (
            v_mr.id,
            v_cash_intent_id,
            v_upi_intent_id,
            v_cash_user_id,
            v_upi_user_id,
            v_mr.proposed_amount_paise,
            'reserved',
            v_reservation_expires_at,
            v_idem_key
        )
        RETURNING id INTO v_allocation_id;

        INSERT INTO public.exchange_sessions (allocation_id, status)
        VALUES (v_allocation_id, 'coordinating')
        ON CONFLICT (allocation_id) DO NOTHING;

        INSERT INTO public.match_events (
            match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_mr.id,
            v_allocation_id,
            v_caller_user_id,
            'allocation.reserved',
            pg_catalog.jsonb_build_object(
                'allocated_amount_paise', v_mr.proposed_amount_paise,
                'reservation_expires_at', v_reservation_expires_at
            )
        );

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb
        ) VALUES (
            v_mr.requester_user_id,
            'match_request_accepted',
            'Match Request Accepted',
            'Your match request was accepted and capacity has been reserved.',
            pg_catalog.jsonb_build_object(
                'match_request_id', v_mr.id,
                'allocation_id', v_allocation_id,
                'allocated_amount_paise', v_mr.proposed_amount_paise
            )
        );

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            v_caller_user_id,
            v_caller_role,
            'allocation.reserved',
            'match_allocations',
            v_allocation_id,
            pg_catalog.jsonb_build_object(
                'match_request_id', v_mr.id,
                'allocated_amount_paise', v_mr.proposed_amount_paise
            )
        );
    END IF;

    v_response := public._build_my_match_request_payload(v_mr.id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'respond_to_match_request',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$
;

-- === propose_meeting_point ===
CREATE OR REPLACE FUNCTION public.propose_meeting_point(p_allocation_id uuid, p_place_name text, p_place_address text, p_google_place_id text DEFAULT NULL::text, p_exact_lat double precision DEFAULT NULL::double precision, p_exact_lng double precision DEFAULT NULL::double precision, p_proposed_meet_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_is_public_place_attested boolean DEFAULT false, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_place_name TEXT;
    v_place_address TEXT;
    v_google_place_id TEXT;
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_counterparty_id UUID;
    v_counterparty_status TEXT;
    v_min_intent_until TIMESTAMPTZ;
    v_point extensions.geography;
    v_proposal_id UUID;
    v_response JSONB;
    v_phone_pattern CONSTANT TEXT := '(\+?[0-9][0-9\s\-().]{7,}[0-9])';
    v_url_pattern CONSTANT TEXT := '(https?://|www\.|\.(com|in|org|net|io|co)\M)';
    v_handle_pattern CONSTANT TEXT := '@[A-Za-z0-9._-]+';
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

    IF p_allocation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION: Allocation ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF COALESCE(p_is_public_place_attested, false) <> true THEN
        RAISE EXCEPTION 'PUBLIC_PLACE_ATTESTATION_REQUIRED: You must confirm the meeting spot is a safe public place'
            USING ERRCODE = '22023';
    END IF;

    v_place_name := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_place_name, ''), '[[:cntrl:]\s]+', ' ', 'g')
    );
    IF pg_catalog.char_length(v_place_name) < 3 OR pg_catalog.char_length(v_place_name) > 160 THEN
        RAISE EXCEPTION 'INVALID_MEETING_LOCATION: Place name must be 3 to 160 characters'
            USING ERRCODE = '22023';
    END IF;
    IF v_place_name ~ v_phone_pattern OR v_place_name ~* v_url_pattern OR v_place_name ~ v_handle_pattern THEN
        RAISE EXCEPTION 'INVALID_MEETING_LOCATION: Place name cannot contain phone numbers, links, or handles'
            USING ERRCODE = '22023';
    END IF;

    v_place_address := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_place_address, ''), '[[:cntrl:]\s]+', ' ', 'g')
    );
    IF pg_catalog.char_length(v_place_address) < 5 OR pg_catalog.char_length(v_place_address) > 300 THEN
        RAISE EXCEPTION 'INVALID_MEETING_LOCATION: Place address must be 5 to 300 characters'
            USING ERRCODE = '22023';
    END IF;
    IF v_place_address ~ v_phone_pattern OR v_place_address ~* v_url_pattern OR v_place_address ~ v_handle_pattern THEN
        RAISE EXCEPTION 'INVALID_MEETING_LOCATION: Place address cannot contain phone numbers, links, or handles'
            USING ERRCODE = '22023';
    END IF;

    v_google_place_id := NULLIF(pg_catalog.btrim(COALESCE(p_google_place_id, '')), '');
    IF v_google_place_id IS NOT NULL AND pg_catalog.char_length(v_google_place_id) > 128 THEN
        RAISE EXCEPTION 'INVALID_MEETING_LOCATION: Place ID exceeds 128 characters'
            USING ERRCODE = '22023';
    END IF;

    IF p_exact_lat IS NULL OR p_exact_lng IS NULL
       OR p_exact_lat < -90 OR p_exact_lat > 90
       OR p_exact_lng < -180 OR p_exact_lng > 180 THEN
        RAISE EXCEPTION 'INVALID_MEETING_LOCATION: Valid public venue coordinates are required'
            USING ERRCODE = '22023';
    END IF;

    IF p_proposed_meet_at IS NULL
       OR p_proposed_meet_at <= pg_catalog.now()
       OR p_proposed_meet_at > pg_catalog.now() + interval '30 days' THEN
        RAISE EXCEPTION 'INVALID_MEETING_TIME: Proposed meeting time must be in the future'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'propose_meeting_point',
                p_allocation_id,
                v_place_name,
                v_place_address,
                v_google_place_id,
                p_exact_lat,
                p_exact_lng,
                pg_catalog.to_char(p_proposed_meet_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
                COALESCE(p_is_public_place_attested, false)
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws(
                '|',
                p_allocation_id::text,
                v_place_name,
                v_place_address,
                COALESCE(v_google_place_id, ''),
                p_exact_lat::text,
                p_exact_lng::text,
                p_proposed_meet_at::text
            )
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'propose_meeting_point',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different proposal parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN public._build_my_match_request_payload(
                (v_replayed_payload ->> 'id')::uuid,
                v_caller_user_id
            );
        END IF;
    END IF;

    -- Lock allocation and verify caller is participant
    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = p_allocation_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_FOUND: Allocation not found for caller'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_alloc.status NOT IN ('reserved', 'meeting_proposed') THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION_STATUS: Cannot propose meeting point when allocation is %', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.reservation_expires_at <= pg_catalog.now() THEN
        RAISE EXCEPTION 'ALLOCATION_EXPIRED: Reservation has expired and cannot proceed to a meeting'
            USING ERRCODE = '55000';
    END IF;

    v_counterparty_id := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN v_alloc.upi_provider_user_id
        ELSE v_alloc.cash_provider_user_id
    END;

    SELECT pu.account_status INTO v_counterparty_status
    FROM public.platform_users AS pu
    WHERE pu.id = v_counterparty_id;

    IF v_counterparty_status <> 'active' THEN
        RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Peer account is not active'
            USING ERRCODE = '55000';
    END IF;

    IF public.is_blocked_pair(v_caller_user_id, v_counterparty_id) THEN
        RAISE EXCEPTION 'USER_BLOCKED: Cannot coordinate with a blocked user'
            USING ERRCODE = '42501';
    END IF;

    SELECT LEAST(li_cash.available_until, li_upi.available_until)
    INTO v_min_intent_until
    FROM public.liquidity_intents AS li_cash
    JOIN public.liquidity_intents AS li_upi ON li_upi.id = v_alloc.upi_provider_intent_id
    WHERE li_cash.id = v_alloc.cash_provider_intent_id;

    IF v_min_intent_until IS NOT NULL AND p_proposed_meet_at > v_min_intent_until THEN
        RAISE EXCEPTION 'INVALID_MEETING_TIME: Proposed meeting time cannot exceed either intent availability window'
            USING ERRCODE = '22023';
    END IF;

    -- Ensure session exists and lock it against concurrent proposals
    INSERT INTO public.exchange_sessions (allocation_id, status)
    VALUES (v_alloc.id, 'coordinating')
    ON CONFLICT (allocation_id) DO NOTHING;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.allocation_id = v_alloc.id
    FOR UPDATE;

    IF v_session.status <> 'coordinating' OR v_session.agreed_location_proposal_id IS NOT NULL THEN
        RAISE EXCEPTION 'INVALID_SESSION_STATUS: Meeting point is already agreed or session is closed'
            USING ERRCODE = '55000';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.location_proposals AS lp
        WHERE lp.exchange_session_id = v_session.id
          AND lp.status = 'proposed'
    ) THEN
        RAISE EXCEPTION 'PROPOSAL_ALREADY_PENDING: Another location proposal is already awaiting response'
            USING ERRCODE = '23505';
    END IF;

    v_point := extensions.ST_SetSRID(extensions.ST_MakePoint(p_exact_lng, p_exact_lat), 4326)::extensions.geography;

    BEGIN
        INSERT INTO public.location_proposals (
            exchange_session_id,
            proposed_by_user_id,
            place_name,
            place_address,
            google_place_id,
            exact_point,
            proposed_meet_at,
            is_public_place_attested,
            status
        ) VALUES (
            v_session.id,
            v_caller_user_id,
            v_place_name,
            v_place_address,
            v_google_place_id,
            v_point,
            p_proposed_meet_at,
            true,
            'proposed'
        )
        RETURNING id INTO v_proposal_id;
    EXCEPTION WHEN unique_violation THEN
        RAISE EXCEPTION 'PROPOSAL_ALREADY_PENDING: Another location proposal is already awaiting response'
            USING ERRCODE = '23505';
    END;

    UPDATE public.match_allocations
    SET status = 'meeting_proposed'
    WHERE id = v_alloc.id;

    INSERT INTO public.match_events (
        match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
    ) VALUES (
        v_alloc.match_request_id,
        v_alloc.id,
        v_caller_user_id,
        'meeting.proposed',
        pg_catalog.jsonb_build_object(
            'proposal_id', v_proposal_id,
            'place_name', v_place_name,
            'proposed_meet_at', p_proposed_meet_at
        )
    );

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb
    ) VALUES (
        v_counterparty_id,
        'meeting_proposed',
        'Meeting Point Proposed',
        'Your peer proposed a public meeting location. Review and approve or reject.',
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'proposal_id', v_proposal_id
        )
    );

    INSERT INTO public.audit_logs (
        actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
    ) VALUES (
        v_caller_user_id,
        v_caller_role,
        'meeting.proposed',
        'location_proposals',
        v_proposal_id,
        pg_catalog.jsonb_build_object(
            'allocation_id', v_alloc.id,
            'exchange_session_id', v_session.id,
            'proposed_meet_at', p_proposed_meet_at
        )
    );

    v_response := public._build_my_match_request_payload(v_alloc.match_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'propose_meeting_point',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$
;

-- === respond_to_meeting_proposal ===
CREATE OR REPLACE FUNCTION public.respond_to_meeting_proposal(p_proposal_id uuid, p_action text, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_action TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_action, '')));
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
    v_proposal public.location_proposals%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_counterparty_id UUID;
    v_counterparty_status TEXT;
    v_next_proposal_status TEXT;
    v_response JSONB;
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

    IF p_proposal_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_PROPOSAL: Proposal ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF v_action NOT IN ('approve', 'reject', 'withdraw') THEN
        RAISE EXCEPTION 'INVALID_ACTION: Action must be approve, reject, or withdraw'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'respond_to_meeting_proposal',
                p_proposal_id,
                v_action
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_proposal_id::text, v_action)
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'respond_to_meeting_proposal',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different action'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN public._build_my_match_request_payload(
                (v_replayed_payload ->> 'id')::uuid,
                v_caller_user_id
            );
        END IF;
    END IF;

    SELECT lp.*
    INTO v_proposal
    FROM public.location_proposals AS lp
    JOIN public.exchange_sessions AS es ON es.id = lp.exchange_session_id
    JOIN public.match_allocations AS ma ON ma.id = es.allocation_id
    WHERE lp.id = p_proposal_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
    FOR UPDATE OF lp;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'PROPOSAL_NOT_FOUND: Meeting location proposal not found for caller'
            USING ERRCODE = 'P0002';
    END IF;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.id = v_proposal.exchange_session_id
    FOR UPDATE;

    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = v_session.allocation_id
    FOR UPDATE;

    IF v_action IN ('approve', 'reject') AND v_proposal.proposed_by_user_id = v_caller_user_id THEN
        RAISE EXCEPTION 'CANNOT_APPROVE_OWN_PROPOSAL: Only the counterparty can approve or reject a proposal'
            USING ERRCODE = '42501';
    END IF;

    IF v_action = 'withdraw' AND v_proposal.proposed_by_user_id <> v_caller_user_id THEN
        RAISE EXCEPTION 'UNAUTHORIZED_ACTION: Only the original proposer can withdraw this proposal'
            USING ERRCODE = '42501';
    END IF;

    IF v_proposal.status <> 'proposed' THEN
        RAISE EXCEPTION 'PROPOSAL_NOT_PENDING: Proposal is already in status %', v_proposal.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status NOT IN ('reserved', 'meeting_proposed') THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION_STATUS: Cannot respond to proposal when allocation is %', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.reservation_expires_at <= pg_catalog.now() THEN
        RAISE EXCEPTION 'ALLOCATION_EXPIRED: Reservation has expired and cannot confirm a meeting'
            USING ERRCODE = '55000';
    END IF;

    IF v_session.status <> 'coordinating' THEN
        RAISE EXCEPTION 'INVALID_SESSION_STATUS: Session is already in status %', v_session.status
            USING ERRCODE = '55000';
    END IF;

    v_counterparty_id := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN v_alloc.upi_provider_user_id
        ELSE v_alloc.cash_provider_user_id
    END;

    SELECT pu.account_status INTO v_counterparty_status
    FROM public.platform_users AS pu
    WHERE pu.id = v_counterparty_id;

    IF v_counterparty_status <> 'active' THEN
        RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Peer account is not active'
            USING ERRCODE = '55000';
    END IF;

    IF public.is_blocked_pair(v_caller_user_id, v_counterparty_id) THEN
        RAISE EXCEPTION 'USER_BLOCKED: Cannot coordinate with a blocked user'
            USING ERRCODE = '42501';
    END IF;

    IF v_action = 'approve' THEN
        IF v_proposal.proposed_meet_at <= pg_catalog.now() THEN
            RAISE EXCEPTION 'INVALID_MEETING_TIME: Proposed meeting time has already passed'
                USING ERRCODE = '22023';
        END IF;

        IF v_session.agreed_location_proposal_id IS NOT NULL THEN
            RAISE EXCEPTION 'MEETING_ALREADY_CONFIRMED: An approved meeting location already exists'
                USING ERRCODE = '23505';
        END IF;

        UPDATE public.location_proposals
        SET status = 'approved',
            responded_by_user_id = v_caller_user_id,
            responded_at = pg_catalog.now()
        WHERE id = v_proposal.id;

        UPDATE public.exchange_sessions
        SET agreed_location_proposal_id = v_proposal.id,
            scheduled_meet_at = v_proposal.proposed_meet_at,
            status = 'meeting_agreed'
        WHERE id = v_session.id;

        UPDATE public.match_allocations
        SET status = 'meeting_confirmed'
        WHERE id = v_alloc.id;

        INSERT INTO public.match_events (
            match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_alloc.match_request_id,
            v_alloc.id,
            v_caller_user_id,
            'meeting.confirmed',
            pg_catalog.jsonb_build_object(
                'proposal_id', v_proposal.id,
                'place_name', v_proposal.place_name,
                'scheduled_meet_at', v_proposal.proposed_meet_at
            )
        );

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb
        ) VALUES (
            v_counterparty_id,
            'meeting_confirmed',
            'Meeting Confirmed',
            'Your proposed public meeting location was approved.',
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'allocation_id', v_alloc.id,
                'proposal_id', v_proposal.id,
                'scheduled_meet_at', v_proposal.proposed_meet_at
            )
        );

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            v_caller_user_id,
            v_caller_role,
            'meeting.confirmed',
            'location_proposals',
            v_proposal.id,
            pg_catalog.jsonb_build_object(
                'allocation_id', v_alloc.id,
                'exchange_session_id', v_session.id
            )
        );
    ELSE
        v_next_proposal_status := CASE WHEN v_action = 'reject' THEN 'rejected' ELSE 'withdrawn' END;

        UPDATE public.location_proposals
        SET status = v_next_proposal_status,
            responded_by_user_id = v_caller_user_id,
            responded_at = pg_catalog.now()
        WHERE id = v_proposal.id;

        IF NOT EXISTS (
            SELECT 1
            FROM public.location_proposals AS lp
            WHERE lp.exchange_session_id = v_session.id
              AND lp.status = 'proposed'
        ) THEN
            UPDATE public.match_allocations
            SET status = 'reserved'
            WHERE id = v_alloc.id
              AND status = 'meeting_proposed';
        END IF;

        INSERT INTO public.match_events (
            match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_alloc.match_request_id,
            v_alloc.id,
            v_caller_user_id,
            CASE WHEN v_action = 'reject' THEN 'meeting.rejected' ELSE 'meeting.withdrawn' END,
            pg_catalog.jsonb_build_object('proposal_id', v_proposal.id)
        );

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb
        ) VALUES (
            v_counterparty_id,
            CASE WHEN v_action = 'reject' THEN 'meeting_rejected' ELSE 'meeting_withdrawn' END,
            CASE WHEN v_action = 'reject' THEN 'Meeting Proposal Declined' ELSE 'Meeting Proposal Withdrawn' END,
            CASE WHEN v_action = 'reject' THEN 'The peer declined the proposed meeting point.' ELSE 'The peer withdrew their meeting point proposal.' END,
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'allocation_id', v_alloc.id,
                'proposal_id', v_proposal.id
            )
        );

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            v_caller_user_id,
            v_caller_role,
            CASE WHEN v_action = 'reject' THEN 'meeting.rejected' ELSE 'meeting.withdrawn' END,
            'location_proposals',
            v_proposal.id,
            pg_catalog.jsonb_build_object('allocation_id', v_alloc.id)
        );
    END IF;

    v_response := public._build_my_match_request_payload(v_alloc.match_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'respond_to_meeting_proposal',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$
;

-- === confirm_exchange_completion ===
CREATE OR REPLACE FUNCTION public.confirm_exchange_completion(p_allocation_id uuid, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := pg_catalog.now();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_counterparty_id UUID;
    v_counterparty_status TEXT;
    v_is_cash_caller BOOLEAN;
    v_other_confirmed_at TIMESTAMPTZ;
    v_row RECORD;
    v_cash_intent public.liquidity_intents%ROWTYPE;
    v_upi_intent public.liquidity_intents%ROWTYPE;
    v_cash_new_reserved BIGINT;
    v_upi_new_reserved BIGINT;
    v_cash_new_completed BIGINT;
    v_upi_new_completed BIGINT;
    v_cash_new_status TEXT;
    v_upi_new_status TEXT;
    v_prof_row RECORD;
    v_new_tier TEXT;
    v_response JSONB;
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

    IF p_allocation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION: Allocation ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'confirm_exchange_completion',
                p_allocation_id
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(p_allocation_id::text);
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'confirm_exchange_completion',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different allocation'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN public._build_my_match_request_payload(
                (v_replayed_payload ->> 'id')::uuid,
                v_caller_user_id
            );
        END IF;
    END IF;

    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = p_allocation_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_FOUND: Allocation not found for caller'
            USING ERRCODE = 'P0002';
    END IF;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.allocation_id = v_alloc.id
    FOR UPDATE;

    IF v_alloc.status IN ('reserved', 'meeting_proposed') THEN
        RAISE EXCEPTION 'MEETING_NOT_CONFIRMED: Meeting location must be mutually confirmed before confirming exchange completion'
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status NOT IN ('meeting_confirmed', 'in_progress') THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_COMPLETABLE: Allocation cannot be confirmed in status %', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status = 'meeting_confirmed'
       AND COALESCE(v_session.scheduled_meet_at, v_alloc.reservation_expires_at) + interval '4 hours' <= v_now THEN
        RAISE EXCEPTION 'ALLOCATION_EXPIRED: Scheduled meetup window has expired'
            USING ERRCODE = '55000';
    END IF;

    v_counterparty_id := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN v_alloc.upi_provider_user_id
        ELSE v_alloc.cash_provider_user_id
    END;

    SELECT pu.account_status INTO v_counterparty_status
    FROM public.platform_users AS pu
    WHERE pu.id = v_counterparty_id;

    IF v_counterparty_status <> 'active' THEN
        RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Peer account is not active'
            USING ERRCODE = '55000';
    END IF;

    IF public.is_blocked_pair(v_caller_user_id, v_counterparty_id) THEN
        RAISE EXCEPTION 'USER_BLOCKED: Cannot complete exchange with a blocked user'
            USING ERRCODE = '42501';
    END IF;

    v_is_cash_caller := (v_caller_user_id = v_alloc.cash_provider_user_id);

    IF (v_is_cash_caller AND v_alloc.cash_provider_confirmed_at IS NOT NULL)
       OR (NOT v_is_cash_caller AND v_alloc.upi_provider_confirmed_at IS NOT NULL) THEN
        RAISE EXCEPTION 'ALREADY_CONFIRMED: You have already confirmed completion of this exchange'
            USING ERRCODE = '55000';
    END IF;

    v_other_confirmed_at := CASE
        WHEN v_is_cash_caller THEN v_alloc.upi_provider_confirmed_at
        ELSE v_alloc.cash_provider_confirmed_at
    END;

    IF v_other_confirmed_at IS NULL THEN
        -- First participant independent confirmation only (amounts remain reserved)
        UPDATE public.match_allocations
        SET cash_provider_confirmed_at = CASE WHEN v_is_cash_caller THEN v_now ELSE cash_provider_confirmed_at END,
            upi_provider_confirmed_at = CASE WHEN NOT v_is_cash_caller THEN v_now ELSE upi_provider_confirmed_at END,
            status = 'in_progress'
        WHERE id = v_alloc.id;

        IF v_session.id IS NOT NULL THEN
            UPDATE public.exchange_sessions
            SET status = 'awaiting_dual_confirmation'
            WHERE id = v_session.id;
        END IF;

        INSERT INTO public.match_events (
            match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_alloc.match_request_id,
            v_alloc.id,
            v_caller_user_id,
            'exchange.first_confirmation',
            pg_catalog.jsonb_build_object(
                'confirmed_at', v_now,
                'role', CASE WHEN v_is_cash_caller THEN 'cash_provider' ELSE 'upi_provider' END
            )
        );

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb
        ) VALUES (
            v_counterparty_id,
            'exchange_confirmation_pending',
            'Peer Confirmed Exchange',
            'Your peer confirmed completing the offline exchange. Please confirm if your exchange is complete.',
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'allocation_id', v_alloc.id
            )
        );

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            v_caller_user_id,
            v_caller_role,
            'exchange.first_confirmation',
            'match_allocations',
            v_alloc.id,
            pg_catalog.jsonb_build_object('confirmed_at', v_now)
        );
    ELSE
        -- Second independent confirmation: lock both intents deterministically (ORDER BY id ASC)
        FOR v_row IN
            SELECT *
            FROM public.liquidity_intents AS li
            WHERE li.id IN (v_alloc.cash_provider_intent_id, v_alloc.upi_provider_intent_id)
            ORDER BY li.id ASC
            FOR UPDATE
        LOOP
            IF v_row.id = v_alloc.cash_provider_intent_id THEN
                v_cash_intent := v_row;
            ELSIF v_row.id = v_alloc.upi_provider_intent_id THEN
                v_upi_intent := v_row;
            END IF;
        END LOOP;

        IF v_cash_intent.id IS NULL OR v_upi_intent.id IS NULL THEN
            RAISE EXCEPTION 'INTENT_NOT_FOUND: Underlying liquidity intents missing'
                USING ERRCODE = 'P0002';
        END IF;

        IF v_cash_intent.reserved_amount_paise < v_alloc.allocated_amount_paise
           OR v_upi_intent.reserved_amount_paise < v_alloc.allocated_amount_paise THEN
            RAISE EXCEPTION 'CAPACITY_INVARIANT_VIOLATION: Reserved amount < allocation amount'
                USING ERRCODE = 'P0001';
        END IF;

        v_cash_new_reserved := v_cash_intent.reserved_amount_paise - v_alloc.allocated_amount_paise;
        v_upi_new_reserved := v_upi_intent.reserved_amount_paise - v_alloc.allocated_amount_paise;
        v_cash_new_completed := v_cash_intent.completed_amount_paise + v_alloc.allocated_amount_paise;
        v_upi_new_completed := v_upi_intent.completed_amount_paise + v_alloc.allocated_amount_paise;

        v_cash_new_status := public._compute_intent_status_after_release(
            v_cash_intent.status,
            v_cash_intent.requested_amount_paise,
            v_cash_new_reserved,
            v_cash_new_completed,
            v_cash_intent.available_until
        );
        v_upi_new_status := public._compute_intent_status_after_release(
            v_upi_intent.status,
            v_upi_intent.requested_amount_paise,
            v_upi_new_reserved,
            v_upi_new_completed,
            v_upi_intent.available_until
        );

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_cash_new_reserved,
            completed_amount_paise = v_cash_new_completed,
            status = v_cash_new_status,
            version = v_cash_intent.version + 1
        WHERE id = v_cash_intent.id;

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_upi_new_reserved,
            completed_amount_paise = v_upi_new_completed,
            status = v_upi_new_status,
            version = v_upi_intent.version + 1
        WHERE id = v_upi_intent.id;

        INSERT INTO public.intent_status_history (
            intent_id, previous_status, new_status, changed_by_user_id, reason,
            snapshot_requested_paise, snapshot_reserved_paise, snapshot_completed_paise
        ) VALUES
        (
            v_cash_intent.id, v_cash_intent.status, v_cash_new_status, v_caller_user_id,
            'Allocated capacity completed via dual confirmation',
            v_cash_intent.requested_amount_paise, v_cash_new_reserved, v_cash_new_completed
        ),
        (
            v_upi_intent.id, v_upi_intent.status, v_upi_new_status, v_caller_user_id,
            'Allocated capacity completed via dual confirmation',
            v_upi_intent.requested_amount_paise, v_upi_new_reserved, v_upi_new_completed
        );

        UPDATE public.match_allocations
        SET cash_provider_confirmed_at = CASE WHEN v_is_cash_caller THEN v_now ELSE cash_provider_confirmed_at END,
            upi_provider_confirmed_at = CASE WHEN NOT v_is_cash_caller THEN v_now ELSE upi_provider_confirmed_at END,
            status = 'completed',
            completed_at = v_now
        WHERE id = v_alloc.id;

        IF v_session.id IS NOT NULL THEN
            UPDATE public.exchange_sessions
            SET status = 'completed'
            WHERE id = v_session.id;
        END IF;

        UPDATE public.conversations
        SET status = 'read_only'
        WHERE allocation_id = v_alloc.id
          AND status = 'active';

        INSERT INTO public.reputation_events (
            user_id, allocation_id, event_type, delta_completed, notes
        ) VALUES
        (
            v_alloc.cash_provider_user_id,
            v_alloc.id,
            'exchange_completed',
            1,
            'Dual-confirmed offline exchange completed'
        ),
        (
            v_alloc.upi_provider_user_id,
            v_alloc.id,
            'exchange_completed',
            1,
            'Dual-confirmed offline exchange completed'
        );

        -- Lock both user_profiles deterministically (ORDER BY user_id ASC)
        FOR v_prof_row IN
            SELECT user_id, completed_exchanges_count, cancelled_allocations_count,
                   disputed_allocations_count, reliability_tier
            FROM public.user_profiles
            WHERE user_id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id)
            ORDER BY user_id ASC
            FOR UPDATE
        LOOP
            v_new_tier := public._recalculate_reliability_tier(
                v_prof_row.completed_exchanges_count + 1,
                v_prof_row.cancelled_allocations_count,
                v_prof_row.disputed_allocations_count,
                v_prof_row.reliability_tier
            );

            UPDATE public.user_profiles
            SET completed_exchanges_count = v_prof_row.completed_exchanges_count + 1,
                reliability_tier = v_new_tier
            WHERE user_id = v_prof_row.user_id;
        END LOOP;

        INSERT INTO public.match_events (
            match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
        ) VALUES (
            v_alloc.match_request_id,
            v_alloc.id,
            v_caller_user_id,
            'exchange.completed',
            pg_catalog.jsonb_build_object(
                'completed_at', v_now,
                'allocated_amount_paise', v_alloc.allocated_amount_paise
            )
        );

        INSERT INTO public.notification_events (
            recipient_user_id, event_type, title, body, payload_jsonb
        ) VALUES
        (
            v_alloc.cash_provider_user_id,
            'exchange_completed',
            'Exchange Completed',
            'Both parties confirmed completion of the offline exchange.',
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'allocation_id', v_alloc.id,
                'completed_amount_paise', v_alloc.allocated_amount_paise
            )
        ),
        (
            v_alloc.upi_provider_user_id,
            'exchange_completed',
            'Exchange Completed',
            'Both parties confirmed completion of the offline exchange.',
            pg_catalog.jsonb_build_object(
                'match_request_id', v_alloc.match_request_id,
                'allocation_id', v_alloc.id,
                'completed_amount_paise', v_alloc.allocated_amount_paise
            )
        );

        INSERT INTO public.audit_logs (
            actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
        ) VALUES (
            v_caller_user_id,
            v_caller_role,
            'exchange.completed',
            'match_allocations',
            v_alloc.id,
            pg_catalog.jsonb_build_object(
                'completed_at', v_now,
                'allocated_amount_paise', v_alloc.allocated_amount_paise
            )
        );
    END IF;

    v_response := public._build_my_match_request_payload(v_alloc.match_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'confirm_exchange_completion',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$
;

-- === cancel_allocation ===
CREATE OR REPLACE FUNCTION public.cancel_allocation(p_allocation_id uuid, p_reason text DEFAULT NULL::text, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_row RECORD;
    v_cash_intent public.liquidity_intents%ROWTYPE;
    v_upi_intent public.liquidity_intents%ROWTYPE;
    v_cash_new_reserved BIGINT;
    v_upi_new_reserved BIGINT;
    v_cash_new_status TEXT;
    v_upi_new_status TEXT;
    v_new_alloc_status TEXT;
    v_counterparty_id UUID;
    v_is_late_cancellation BOOLEAN;
    v_reason TEXT := COALESCE(
        NULLIF(pg_catalog.btrim(pg_catalog.regexp_replace(COALESCE(p_reason, ''), '[[:cntrl:]]+', ' ', 'g')), ''),
        'Cancelled by participant'
    );
    v_response JSONB;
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

    IF p_allocation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION: Allocation ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'cancel_allocation',
                p_allocation_id,
                NULLIF(pg_catalog.btrim(pg_catalog.regexp_replace(COALESCE(p_reason, ''), '[[:cntrl:]]+', ' ', 'g')), '')
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_allocation_id::text, pg_catalog.left(v_reason, 200))
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'cancel_allocation',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different cancellation parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN public._build_my_match_request_payload(
                (v_replayed_payload ->> 'id')::uuid,
                v_caller_user_id
            );
        END IF;
    END IF;

    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = p_allocation_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_FOUND: Allocation not found for caller'
            USING ERRCODE = 'P0002';
    END IF;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.allocation_id = v_alloc.id
    FOR UPDATE;

    IF v_alloc.status NOT IN ('reserved', 'meeting_proposed', 'meeting_confirmed') THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_CANCELLABLE: Allocation is already in status %', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status IN ('reserved', 'meeting_proposed')
       AND v_alloc.reservation_expires_at <= pg_catalog.now() THEN
        RAISE EXCEPTION 'ALLOCATION_EXPIRED: Reservation has already expired; refresh to view released capacity'
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status = 'meeting_confirmed'
       AND COALESCE(v_session.scheduled_meet_at, v_alloc.reservation_expires_at) + interval '4 hours' <= pg_catalog.now() THEN
        RAISE EXCEPTION 'ALLOCATION_EXPIRED: Scheduled meetup window has expired; refresh to view released capacity'
            USING ERRCODE = '55000';
    END IF;

    v_is_late_cancellation := (v_alloc.status = 'meeting_confirmed');

    FOR v_row IN
        SELECT *
        FROM public.liquidity_intents AS li
        WHERE li.id IN (v_alloc.cash_provider_intent_id, v_alloc.upi_provider_intent_id)
        ORDER BY li.id ASC
        FOR UPDATE
    LOOP
        IF v_row.id = v_alloc.cash_provider_intent_id THEN
            v_cash_intent := v_row;
        ELSIF v_row.id = v_alloc.upi_provider_intent_id THEN
            v_upi_intent := v_row;
        END IF;
    END LOOP;

    IF v_cash_intent.id IS NULL OR v_upi_intent.id IS NULL THEN
        RAISE EXCEPTION 'INTENT_NOT_FOUND: Underlying liquidity intents missing'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_cash_intent.reserved_amount_paise < v_alloc.allocated_amount_paise
       OR v_upi_intent.reserved_amount_paise < v_alloc.allocated_amount_paise THEN
        RAISE EXCEPTION 'CAPACITY_INVARIANT_VIOLATION: Reserved amount < allocation amount'
            USING ERRCODE = 'P0001';
    END IF;

    v_cash_new_reserved := v_cash_intent.reserved_amount_paise - v_alloc.allocated_amount_paise;
    v_upi_new_reserved := v_upi_intent.reserved_amount_paise - v_alloc.allocated_amount_paise;

    v_cash_new_status := public._compute_intent_status_after_release(
        v_cash_intent.status,
        v_cash_intent.requested_amount_paise,
        v_cash_new_reserved,
        v_cash_intent.completed_amount_paise,
        v_cash_intent.available_until
    );
    v_upi_new_status := public._compute_intent_status_after_release(
        v_upi_intent.status,
        v_upi_intent.requested_amount_paise,
        v_upi_new_reserved,
        v_upi_intent.completed_amount_paise,
        v_upi_intent.available_until
    );

    UPDATE public.liquidity_intents
    SET reserved_amount_paise = v_cash_new_reserved,
        status = v_cash_new_status,
        version = v_cash_intent.version + 1
    WHERE id = v_cash_intent.id;

    UPDATE public.liquidity_intents
    SET reserved_amount_paise = v_upi_new_reserved,
        status = v_upi_new_status,
        version = v_upi_intent.version + 1
    WHERE id = v_upi_intent.id;

    INSERT INTO public.intent_status_history (
        intent_id, previous_status, new_status, changed_by_user_id, reason,
        snapshot_requested_paise, snapshot_reserved_paise, snapshot_completed_paise
    ) VALUES
    (
        v_cash_intent.id, v_cash_intent.status, v_cash_new_status, v_caller_user_id,
        'Reserved capacity released after allocation cancellation',
        v_cash_intent.requested_amount_paise, v_cash_new_reserved, v_cash_intent.completed_amount_paise
    ),
    (
        v_upi_intent.id, v_upi_intent.status, v_upi_new_status, v_caller_user_id,
        'Reserved capacity released after allocation cancellation',
        v_upi_intent.requested_amount_paise, v_upi_new_reserved, v_upi_intent.completed_amount_paise
    );

    v_new_alloc_status := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN 'cancelled_by_cash_provider'
        ELSE 'cancelled_by_upi_provider'
    END;
    v_counterparty_id := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN v_alloc.upi_provider_user_id
        ELSE v_alloc.cash_provider_user_id
    END;

    UPDATE public.match_allocations
    SET status = v_new_alloc_status,
        cancelled_at = pg_catalog.now(),
        cancellation_reason = pg_catalog.left(v_reason, 200)
    WHERE id = v_alloc.id;

    IF v_session.id IS NOT NULL THEN
        UPDATE public.exchange_sessions
        SET status = 'cancelled'
        WHERE id = v_session.id
          AND status NOT IN ('completed', 'cancelled', 'disputed');

        UPDATE public.location_proposals
        SET status = 'withdrawn',
            responded_by_user_id = v_caller_user_id,
            responded_at = pg_catalog.now()
        WHERE exchange_session_id = v_session.id
          AND status = 'proposed';
    END IF;

    UPDATE public.conversations
    SET status = 'read_only'
    WHERE allocation_id = v_alloc.id
      AND status = 'active';

    INSERT INTO public.match_events (
        match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
    ) VALUES (
        v_alloc.match_request_id,
        v_alloc.id,
        v_caller_user_id,
        'allocation.cancelled',
        pg_catalog.jsonb_build_object(
            'status', v_new_alloc_status,
            'released_amount_paise', v_alloc.allocated_amount_paise,
            'reason', pg_catalog.left(v_reason, 200),
            'late_cancellation', v_is_late_cancellation
        )
    );

    IF v_is_late_cancellation THEN
        INSERT INTO public.reputation_events (
            user_id, allocation_id, event_type, delta_cancelled, notes
        ) VALUES (
            v_caller_user_id,
            v_alloc.id,
            'late_cancellation',
            1,
            pg_catalog.left(v_reason, 200)
        );

        UPDATE public.user_profiles
        SET cancelled_allocations_count = cancelled_allocations_count + 1
        WHERE user_id = v_caller_user_id;
    END IF;

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb
    ) VALUES (
        v_counterparty_id,
        'allocation_cancelled',
        'Reservation Cancelled',
        'Your peer cancelled the reservation and capacity was released back to your intent.',
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'released_amount_paise', v_alloc.allocated_amount_paise
        )
    );

    INSERT INTO public.audit_logs (
        actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
    ) VALUES (
        v_caller_user_id,
        v_caller_role,
        'allocation.cancelled',
        'match_allocations',
        v_alloc.id,
        pg_catalog.jsonb_build_object(
            'status', v_new_alloc_status,
            'released_amount_paise', v_alloc.allocated_amount_paise,
            'late_cancellation', v_is_late_cancellation
        )
    );

    v_response := public._build_my_match_request_payload(v_alloc.match_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'cancel_allocation',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$
;

-- === open_exchange_dispute ===
CREATE OR REPLACE FUNCTION public.open_exchange_dispute(p_allocation_id uuid, p_reason_code text, p_description text, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := pg_catalog.now();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_reason_code TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_reason_code, '')));
    v_description TEXT := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_description, ''), '[[:cntrl:]]+', ' ', 'g')
    );
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_dispute public.disputes%ROWTYPE;
    v_counterparty_id UUID;
    v_response JSONB;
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

    IF p_allocation_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION: Allocation ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF v_reason_code NOT IN (
        'counterparty_unresponsive_after_confirmation',
        'amount_mismatch',
        'counterparty_no_show',
        'safety_incident',
        'other'
    ) THEN
        RAISE EXCEPTION 'INVALID_DISPUTE_REASON: Unsupported dispute reason code'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_description) < 10
       OR pg_catalog.char_length(v_description) > 2000 THEN
        RAISE EXCEPTION 'INVALID_DISPUTE_DESCRIPTION: Description must be between 10 and 2000 characters'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'open_exchange_dispute',
                p_allocation_id,
                v_reason_code,
                v_description
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_allocation_id::text, v_reason_code, v_description)
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'open_exchange_dispute',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different dispute parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN public._build_my_match_request_payload(
                (v_replayed_payload ->> 'id')::uuid,
                v_caller_user_id
            );
        END IF;
    END IF;

    -- Serialize concurrent dispute/completion/cancellation attempts on this allocation
    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = p_allocation_id
      AND v_caller_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_FOUND: Allocation not found for caller'
            USING ERRCODE = 'P0002';
    END IF;

    -- Backfill session if legacy record lacks one, then lock the session row
    INSERT INTO public.exchange_sessions (allocation_id, status)
    VALUES (
        v_alloc.id,
        CASE
            WHEN v_alloc.status = 'meeting_confirmed' THEN 'meeting_agreed'
            WHEN v_alloc.status = 'in_progress' THEN 'awaiting_dual_confirmation'
            WHEN v_alloc.status IN ('completed', 'resolved_completed') THEN 'completed'
            WHEN v_alloc.status = 'disputed' THEN 'disputed'
            WHEN v_alloc.status IN ('expired', 'resolved_cancelled') OR v_alloc.status LIKE 'cancelled_%' THEN 'cancelled'
            ELSE 'coordinating'
        END
    )
    ON CONFLICT (allocation_id) DO NOTHING;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.allocation_id = v_alloc.id
    FOR UPDATE;

    IF v_alloc.status = 'disputed'
       OR EXISTS (SELECT 1 FROM public.disputes AS d WHERE d.allocation_id = v_alloc.id) THEN
        RAISE EXCEPTION 'DISPUTE_ALREADY_EXISTS: A dispute already exists for this exchange'
            USING ERRCODE = '23505';
    END IF;

    -- Supported transitions per docs/architecture/ARCHITECTURE_DIAGRAMS.md §7:
    -- only `meeting_confirmed` (unexpired) and `in_progress` may enter `disputed`.
    IF v_alloc.status NOT IN ('meeting_confirmed', 'in_progress') THEN
        RAISE EXCEPTION 'DISPUTE_NOT_ALLOWED: Cannot open a dispute when allocation is in status %', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    IF v_session.id IS NULL
       OR v_session.status NOT IN ('meeting_agreed', 'ready_to_meet', 'awaiting_dual_confirmation') THEN
        RAISE EXCEPTION 'INVALID_SESSION_STATUS: Exchange session is not in a disputable state'
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status = 'meeting_confirmed'
       AND COALESCE(v_session.scheduled_meet_at, v_alloc.reservation_expires_at) + interval '4 hours' <= v_now THEN
        RAISE EXCEPTION 'ALLOCATION_EXPIRED: Scheduled meetup window has expired'
            USING ERRCODE = '55000';
    END IF;

    v_counterparty_id := CASE
        WHEN v_caller_user_id = v_alloc.cash_provider_user_id THEN v_alloc.upi_provider_user_id
        ELSE v_alloc.cash_provider_user_id
    END;

    BEGIN
        INSERT INTO public.disputes (
            allocation_id,
            opened_by_user_id,
            reason_code,
            description,
            status
        )
        VALUES (
            v_alloc.id,
            v_caller_user_id,
            v_reason_code,
            v_description,
            'open'
        )
        RETURNING * INTO v_dispute;
    EXCEPTION
        WHEN unique_violation THEN
            RAISE EXCEPTION 'DISPUTE_ALREADY_EXISTS: A dispute already exists for this exchange'
                USING ERRCODE = '23505';
    END;

    -- Freeze allocation and session into disputed state without touching reserved liquidity
    -- or applying automatic reputation penalties.
    UPDATE public.match_allocations
    SET status = 'disputed'
    WHERE id = v_alloc.id;

    UPDATE public.exchange_sessions
    SET status = 'disputed'
    WHERE id = v_session.id;

    UPDATE public.conversations
    SET status = 'read_only'
    WHERE allocation_id = v_alloc.id
      AND status = 'active';

    UPDATE public.temporary_location_shares
    SET status = 'revoked',
        revoked_at = COALESCE(revoked_at, v_now),
        current_point = NULL
    WHERE exchange_session_id = v_session.id
      AND status = 'active';

    INSERT INTO public.match_events (
        match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
    )
    VALUES (
        v_alloc.match_request_id,
        v_alloc.id,
        v_caller_user_id,
        'exchange.disputed',
        pg_catalog.jsonb_build_object(
            'dispute_id', v_dispute.id,
            'reason_code', v_dispute.reason_code,
            'previous_allocation_status', v_alloc.status,
            'opened_at', v_now
        )
    );

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb, dedup_key
    )
    VALUES (
        v_counterparty_id,
        'exchange_disputed',
        'Exchange Dispute Opened',
        'A participant opened a dispute on this exchange. Reserved capacity is frozen pending moderator review.',
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'dispute_id', v_dispute.id,
            'reason_code', v_dispute.reason_code
        ),
        'exchange_disputed:' || v_dispute.id::text || ':' || v_counterparty_id::text
    )
    ON CONFLICT (dedup_key) DO NOTHING;

    INSERT INTO public.audit_logs (
        actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
    )
    VALUES (
        v_caller_user_id,
        v_caller_role,
        'dispute.opened',
        'disputes',
        v_dispute.id,
        pg_catalog.jsonb_build_object(
            'allocation_id', v_alloc.id,
            'exchange_session_id', v_session.id,
            'reason_code', v_dispute.reason_code,
            'previous_allocation_status', v_alloc.status
        )
    );

    v_response := public._build_my_match_request_payload(v_alloc.match_request_id, v_caller_user_id);

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'open_exchange_dispute',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$
;

-- === resolve_exchange_dispute ===
CREATE OR REPLACE FUNCTION public.resolve_exchange_dispute(p_dispute_id uuid, p_outcome text, p_resolution_summary text, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := pg_catalog.now();
    v_caller_user_id UUID;
    v_caller_status TEXT;
    v_caller_role TEXT;
    v_outcome TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_outcome, '')));
    v_summary TEXT := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_resolution_summary, ''), '[[:cntrl:]]+', ' ', 'g')
    );
    v_request_hash TEXT;
    v_legacy_md5_hash TEXT;
    v_replayed_payload JSONB;
    v_dispute public.disputes%ROWTYPE;
    v_alloc public.match_allocations%ROWTYPE;
    v_session public.exchange_sessions%ROWTYPE;
    v_row RECORD;
    v_cash_intent public.liquidity_intents%ROWTYPE;
    v_upi_intent public.liquidity_intents%ROWTYPE;
    v_cash_new_reserved BIGINT;
    v_upi_new_reserved BIGINT;
    v_cash_new_completed BIGINT;
    v_upi_new_completed BIGINT;
    v_cash_new_status TEXT;
    v_upi_new_status TEXT;
    v_prof_row RECORD;
    v_new_tier TEXT;
    v_response JSONB;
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

    IF v_caller_role NOT IN ('moderator', 'admin')
       OR NOT public.is_moderator_or_admin() THEN
        RAISE EXCEPTION 'FORBIDDEN_MODERATOR_ONLY: Only active moderators or admins may resolve disputes'
            USING ERRCODE = '42501';
    END IF;

    IF p_dispute_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_DISPUTE: Dispute ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF v_outcome NOT IN ('resolved_completed', 'resolved_cancelled') THEN
        RAISE EXCEPTION 'INVALID_RESOLUTION_OUTCOME: Outcome must be resolved_completed or resolved_cancelled'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_summary) < 10
       OR pg_catalog.char_length(v_summary) > 2000 THEN
        RAISE EXCEPTION 'INVALID_RESOLUTION_SUMMARY: Resolution summary must be between 10 and 2000 characters'
            USING ERRCODE = '22023';
    END IF;

    IF p_idempotency_key IS NOT NULL THEN
        v_request_hash := public._idempotency_request_hash(
            pg_catalog.jsonb_build_array(
                'resolve_exchange_dispute',
                p_dispute_id,
                v_outcome,
                v_summary
            )
        );
        v_legacy_md5_hash := pg_catalog.md5(
            pg_catalog.concat_ws('|', p_dispute_id::text, v_outcome, v_summary)
        );
        v_replayed_payload := public._idempotency_prepare(
            v_caller_user_id,
            'resolve_exchange_dispute',
            p_idempotency_key,
            v_request_hash,
            v_legacy_md5_hash,
            'IDEMPOTENCY_CONFLICT: Idempotency key reused with different resolution parameters'
        );
        IF v_replayed_payload IS NOT NULL THEN
            RETURN v_replayed_payload;
        END IF;
    END IF;

    -- Consistent locking order: dispute -> allocation -> session -> intents (id ASC)
    SELECT *
    INTO v_dispute
    FROM public.disputes AS d
    WHERE d.id = p_dispute_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'DISPUTE_NOT_FOUND: Dispute record not found'
            USING ERRCODE = 'P0002';
    END IF;

    SELECT *
    INTO v_alloc
    FROM public.match_allocations AS ma
    WHERE ma.id = v_dispute.allocation_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ALLOCATION_NOT_FOUND: Underlying allocation not found for dispute'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_caller_user_id = v_dispute.opened_by_user_id
       OR v_caller_user_id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id) THEN
        RAISE EXCEPTION 'SELF_RESOLUTION_FORBIDDEN: Moderators cannot resolve disputes they opened or participated in'
            USING ERRCODE = '42501';
    END IF;

    IF v_dispute.status NOT IN ('open', 'under_review', 'appealed') THEN
        RAISE EXCEPTION 'DISPUTE_ALREADY_RESOLVED: Dispute is already in status %', v_dispute.status
            USING ERRCODE = '55000';
    END IF;

    IF v_alloc.status <> 'disputed' THEN
        RAISE EXCEPTION 'INVALID_ALLOCATION_STATUS: Allocation is not in disputed state (current: %)', v_alloc.status
            USING ERRCODE = '55000';
    END IF;

    SELECT *
    INTO v_session
    FROM public.exchange_sessions AS es
    WHERE es.allocation_id = v_alloc.id
    FOR UPDATE;

    FOR v_row IN
        SELECT *
        FROM public.liquidity_intents AS li
        WHERE li.id IN (v_alloc.cash_provider_intent_id, v_alloc.upi_provider_intent_id)
        ORDER BY li.id ASC
        FOR UPDATE
    LOOP
        IF v_row.id = v_alloc.cash_provider_intent_id THEN
            v_cash_intent := v_row;
        ELSIF v_row.id = v_alloc.upi_provider_intent_id THEN
            v_upi_intent := v_row;
        END IF;
    END LOOP;

    IF v_cash_intent.id IS NULL OR v_upi_intent.id IS NULL THEN
        RAISE EXCEPTION 'INTENT_NOT_FOUND: Underlying liquidity intents missing'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_cash_intent.reserved_amount_paise < v_alloc.allocated_amount_paise
       OR v_upi_intent.reserved_amount_paise < v_alloc.allocated_amount_paise THEN
        RAISE EXCEPTION 'CAPACITY_INVARIANT_VIOLATION: Reserved amount < allocation amount'
            USING ERRCODE = 'P0001';
    END IF;

    v_cash_new_reserved := v_cash_intent.reserved_amount_paise - v_alloc.allocated_amount_paise;
    v_upi_new_reserved := v_upi_intent.reserved_amount_paise - v_alloc.allocated_amount_paise;

    IF v_outcome = 'resolved_completed' THEN
        v_cash_new_completed := v_cash_intent.completed_amount_paise + v_alloc.allocated_amount_paise;
        v_upi_new_completed := v_upi_intent.completed_amount_paise + v_alloc.allocated_amount_paise;

        v_cash_new_status := public._compute_intent_status_after_release(
            v_cash_intent.status,
            v_cash_intent.requested_amount_paise,
            v_cash_new_reserved,
            v_cash_new_completed,
            v_cash_intent.available_until
        );
        v_upi_new_status := public._compute_intent_status_after_release(
            v_upi_intent.status,
            v_upi_intent.requested_amount_paise,
            v_upi_new_reserved,
            v_upi_new_completed,
            v_upi_intent.available_until
        );

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_cash_new_reserved,
            completed_amount_paise = v_cash_new_completed,
            status = v_cash_new_status,
            version = v_cash_intent.version + 1
        WHERE id = v_cash_intent.id;

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_upi_new_reserved,
            completed_amount_paise = v_upi_new_completed,
            status = v_upi_new_status,
            version = v_upi_intent.version + 1
        WHERE id = v_upi_intent.id;

        INSERT INTO public.intent_status_history (
            intent_id, previous_status, new_status, changed_by_user_id, reason,
            snapshot_requested_paise, snapshot_reserved_paise, snapshot_completed_paise
        ) VALUES
        (
            v_cash_intent.id, v_cash_intent.status, v_cash_new_status, v_caller_user_id,
            'Allocated capacity completed via moderator dispute resolution',
            v_cash_intent.requested_amount_paise, v_cash_new_reserved, v_cash_new_completed
        ),
        (
            v_upi_intent.id, v_upi_intent.status, v_upi_new_status, v_caller_user_id,
            'Allocated capacity completed via moderator dispute resolution',
            v_upi_intent.requested_amount_paise, v_upi_new_reserved, v_upi_new_completed
        );

        UPDATE public.match_allocations
        SET status = 'resolved_completed',
            completed_at = COALESCE(completed_at, v_now)
        WHERE id = v_alloc.id
          AND status = 'disputed';

        IF v_session.id IS NOT NULL THEN
            UPDATE public.exchange_sessions
            SET status = 'completed'
            WHERE id = v_session.id;
        END IF;

        -- Apply objective completion reputation exactly once per user/allocation
        FOR v_prof_row IN
            SELECT user_id, completed_exchanges_count, cancelled_allocations_count,
                   disputed_allocations_count, reliability_tier
            FROM public.user_profiles
            WHERE user_id IN (v_alloc.cash_provider_user_id, v_alloc.upi_provider_user_id)
            ORDER BY user_id ASC
            FOR UPDATE
        LOOP
            IF NOT EXISTS (
                SELECT 1
                FROM public.reputation_events AS re
                WHERE re.user_id = v_prof_row.user_id
                  AND re.allocation_id = v_alloc.id
                  AND re.event_type = 'exchange_completed'
            ) THEN
                INSERT INTO public.reputation_events (
                    user_id, allocation_id, event_type, delta_completed, notes
                ) VALUES (
                    v_prof_row.user_id,
                    v_alloc.id,
                    'exchange_completed',
                    1,
                    'Dispute resolved as completed by moderator'
                );

                v_new_tier := public._recalculate_reliability_tier(
                    v_prof_row.completed_exchanges_count + 1,
                    v_prof_row.cancelled_allocations_count,
                    v_prof_row.disputed_allocations_count,
                    v_prof_row.reliability_tier
                );

                UPDATE public.user_profiles
                SET completed_exchanges_count = v_prof_row.completed_exchanges_count + 1,
                    reliability_tier = v_new_tier
                WHERE user_id = v_prof_row.user_id;
            END IF;
        END LOOP;
    ELSE
        -- v_outcome = 'resolved_cancelled': release reserved liquidity back cleanly
        v_cash_new_status := public._compute_intent_status_after_release(
            v_cash_intent.status,
            v_cash_intent.requested_amount_paise,
            v_cash_new_reserved,
            v_cash_intent.completed_amount_paise,
            v_cash_intent.available_until
        );
        v_upi_new_status := public._compute_intent_status_after_release(
            v_upi_intent.status,
            v_upi_intent.requested_amount_paise,
            v_upi_new_reserved,
            v_upi_intent.completed_amount_paise,
            v_upi_intent.available_until
        );

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_cash_new_reserved,
            status = v_cash_new_status,
            version = v_cash_intent.version + 1
        WHERE id = v_cash_intent.id;

        UPDATE public.liquidity_intents
        SET reserved_amount_paise = v_upi_new_reserved,
            status = v_upi_new_status,
            version = v_upi_intent.version + 1
        WHERE id = v_upi_intent.id;

        INSERT INTO public.intent_status_history (
            intent_id, previous_status, new_status, changed_by_user_id, reason,
            snapshot_requested_paise, snapshot_reserved_paise, snapshot_completed_paise
        ) VALUES
        (
            v_cash_intent.id, v_cash_intent.status, v_cash_new_status, v_caller_user_id,
            'Reserved capacity released via moderator dispute cancellation',
            v_cash_intent.requested_amount_paise, v_cash_new_reserved, v_cash_intent.completed_amount_paise
        ),
        (
            v_upi_intent.id, v_upi_intent.status, v_upi_new_status, v_caller_user_id,
            'Reserved capacity released via moderator dispute cancellation',
            v_upi_intent.requested_amount_paise, v_upi_new_reserved, v_upi_intent.completed_amount_paise
        );

        UPDATE public.match_allocations
        SET status = 'resolved_cancelled',
            cancelled_at = COALESCE(cancelled_at, v_now),
            cancellation_reason = pg_catalog.left(v_summary, 200)
        WHERE id = v_alloc.id
          AND status = 'disputed';

        IF v_session.id IS NOT NULL THEN
            UPDATE public.exchange_sessions
            SET status = 'cancelled'
            WHERE id = v_session.id;
        END IF;
    END IF;

    UPDATE public.conversations
    SET status = 'read_only'
    WHERE allocation_id = v_alloc.id
      AND status = 'active';

    UPDATE public.disputes
    SET status = v_outcome,
        resolution_summary = v_summary,
        resolved_by_admin_id = v_caller_user_id,
        resolved_at = v_now
    WHERE id = v_dispute.id;

    INSERT INTO public.match_events (
        match_request_id, allocation_id, actor_user_id, event_type, payload_jsonb
    ) VALUES (
        v_alloc.match_request_id,
        v_alloc.id,
        v_caller_user_id,
        CASE WHEN v_outcome = 'resolved_completed' THEN 'dispute.resolved_completed' ELSE 'dispute.resolved_cancelled' END,
        pg_catalog.jsonb_build_object(
            'dispute_id', v_dispute.id,
            'outcome', v_outcome,
            'resolved_at', v_now,
            'allocated_amount_paise', v_alloc.allocated_amount_paise
        )
    );

    INSERT INTO public.notification_events (
        recipient_user_id, event_type, title, body, payload_jsonb, dedup_key
    ) VALUES
    (
        v_alloc.cash_provider_user_id,
        CASE WHEN v_outcome = 'resolved_completed' THEN 'dispute_resolved_completed' ELSE 'dispute_resolved_cancelled' END,
        'Exchange Dispute Resolved',
        CASE
            WHEN v_outcome = 'resolved_completed' THEN 'A moderator resolved this disputed exchange as completed.'
            ELSE 'A moderator resolved this disputed exchange as cancelled and released reserved capacity.'
        END,
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'dispute_id', v_dispute.id,
            'outcome', v_outcome
        ),
        'dispute_resolved:' || v_dispute.id::text || ':' || v_outcome || ':' || v_alloc.cash_provider_user_id::text
    ),
    (
        v_alloc.upi_provider_user_id,
        CASE WHEN v_outcome = 'resolved_completed' THEN 'dispute_resolved_completed' ELSE 'dispute_resolved_cancelled' END,
        'Exchange Dispute Resolved',
        CASE
            WHEN v_outcome = 'resolved_completed' THEN 'A moderator resolved this disputed exchange as completed.'
            ELSE 'A moderator resolved this disputed exchange as cancelled and released reserved capacity.'
        END,
        pg_catalog.jsonb_build_object(
            'match_request_id', v_alloc.match_request_id,
            'allocation_id', v_alloc.id,
            'dispute_id', v_dispute.id,
            'outcome', v_outcome
        ),
        'dispute_resolved:' || v_dispute.id::text || ':' || v_outcome || ':' || v_alloc.upi_provider_user_id::text
    )
    ON CONFLICT (dedup_key) DO NOTHING;

    INSERT INTO public.audit_logs (
        actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
    ) VALUES (
        v_caller_user_id,
        v_caller_role,
        CASE WHEN v_outcome = 'resolved_completed' THEN 'dispute.resolved_completed' ELSE 'dispute.resolved_cancelled' END,
        'disputes',
        v_dispute.id,
        pg_catalog.jsonb_build_object(
            'allocation_id', v_alloc.id,
            'exchange_session_id', v_session.id,
            'outcome', v_outcome,
            'allocated_amount_paise', v_alloc.allocated_amount_paise
        )
    );

    v_response := pg_catalog.jsonb_build_object(
        'dispute_id', v_dispute.id,
        'allocation_id', v_alloc.id,
        'status', v_outcome,
        'allocation_status', v_outcome,
        'resolved_at', v_now,
        'allocated_amount_paise', v_alloc.allocated_amount_paise
    );

    IF p_idempotency_key IS NOT NULL THEN
        PERFORM public._idempotency_store(
            v_caller_user_id,
            'resolve_exchange_dispute',
            p_idempotency_key,
            v_request_hash,
            v_response
        );
    END IF;

    RETURN v_response;
END;
$function$
;


-- ============================================================================
-- 3. Explicit Function Grants (All 12 RPCs: authenticated & service_role only)
-- ============================================================================
REVOKE ALL ON FUNCTION public.create_my_liquidity_intent(text, text, bigint, text, double precision, double precision, integer, timestamp with time zone, text, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_my_liquidity_intent(text, text, bigint, text, double precision, double precision, integer, timestamp with time zone, text, text, uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.update_my_liquidity_intent(uuid, bigint, text, double precision, double precision, integer, timestamp with time zone, text, boolean, boolean, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_my_liquidity_intent(uuid, bigint, text, double precision, double precision, integer, timestamp with time zone, text, boolean, boolean, uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.pause_my_liquidity_intent(uuid, boolean, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pause_my_liquidity_intent(uuid, boolean, uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.cancel_my_liquidity_intent(uuid, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_my_liquidity_intent(uuid, text, uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.create_match_request(uuid, uuid, bigint, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_match_request(uuid, uuid, bigint, uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.respond_to_match_request(uuid, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.respond_to_match_request(uuid, text, uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.propose_meeting_point(uuid, text, text, text, double precision, double precision, timestamp with time zone, boolean, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.propose_meeting_point(uuid, text, text, text, double precision, double precision, timestamp with time zone, boolean, uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.respond_to_meeting_proposal(uuid, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.respond_to_meeting_proposal(uuid, text, uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.confirm_exchange_completion(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.confirm_exchange_completion(uuid, uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.cancel_allocation(uuid, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_allocation(uuid, text, uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.open_exchange_dispute(uuid, text, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.open_exchange_dispute(uuid, text, text, uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.resolve_exchange_dispute(uuid, text, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_exchange_dispute(uuid, text, text, uuid) TO authenticated, service_role;

-- ============================================================================
-- 4. Bounded Expired Idempotency Key Cleanup Function
-- ============================================================================
CREATE OR REPLACE FUNCTION public.cleanup_expired_idempotency_keys(
    p_batch_size integer DEFAULT 5000
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
    v_now TIMESTAMPTZ := pg_catalog.now();
    v_limit INTEGER := LEAST(GREATEST(COALESCE(p_batch_size, 5000), 1), 50000);
    v_deleted_count INTEGER := 0;
BEGIN
    WITH doomed AS (
        SELECT ik.user_id, ik.operation_name, ik.idempotency_key
        FROM public.idempotency_keys AS ik
        WHERE ik.expires_at <= v_now
          AND ik.status IN ('completed', 'failed')
        ORDER BY ik.expires_at ASC
        LIMIT v_limit
        FOR UPDATE OF ik SKIP LOCKED
    ),
    deleted AS (
        DELETE FROM public.idempotency_keys AS ik
        USING doomed AS d
        WHERE ik.user_id = d.user_id
          AND ik.operation_name = d.operation_name
          AND ik.idempotency_key = d.idempotency_key
        RETURNING 1
    )
    SELECT pg_catalog.count(*)::integer
    INTO v_deleted_count
    FROM deleted;

    RETURN pg_catalog.jsonb_build_object(
        'deleted_count', v_deleted_count,
        'batch_limit', v_limit,
        'executed_at', v_now
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.cleanup_expired_idempotency_keys(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_expired_idempotency_keys(integer) TO service_role;

-- ============================================================================
-- 5. Idempotent Hourly pg_cron Scheduling (`lex_cleanup_expired_idempotency_keys`)
-- ============================================================================
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'pg_cron') THEN
        IF NOT EXISTS (
            SELECT 1
            FROM cron.job
            WHERE jobname = 'lex_cleanup_expired_idempotency_keys'
        ) THEN
            PERFORM cron.schedule(
                'lex_cleanup_expired_idempotency_keys',
                '0 * * * *',
                $cron$SELECT public.cleanup_expired_idempotency_keys(5000);$cron$
            );
        END IF;
    ELSE
        RAISE NOTICE 'pg_cron extension not installed; lex_cleanup_expired_idempotency_keys not scheduled.';
    END IF;
EXCEPTION
    WHEN insufficient_privilege OR undefined_table THEN
        RAISE NOTICE 'Insufficient privilege or cron.job unavailable; lex_cleanup_expired_idempotency_keys not scheduled.';
END;
$$;
