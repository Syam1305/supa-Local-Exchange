-- Stage 4 Phase 2 Migration: Liquidity Intent Lifecycle RPCs & Least-Privilege Hardening
-- Strictly covers owner-only intent creation, retrieval, safe updates, pause/resume,
-- cancellation, and immutable status history tracking.
-- Does NOT implement discovery, match requests, allocations, chat, or exchange sessions.

-- ============================================================================
-- 1. Revoke inherited default write/TRUNCATE grants from client roles
-- ============================================================================
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.liquidity_intents,
       public.intent_status_history,
       public.audit_logs
    FROM authenticated, anon, PUBLIC;

-- ============================================================================
-- 2. Internal projection & text-sanitization helpers (never directly callable)
-- ============================================================================
CREATE OR REPLACE FUNCTION public._build_my_intent_payload(
    p_intent public.liquidity_intents,
    p_include_history BOOLEAN DEFAULT false
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT pg_catalog.jsonb_build_object(
        'id', p_intent.id,
        'have_type', p_intent.have_type,
        'need_type', p_intent.need_type,
        'requested_amount_paise', p_intent.requested_amount_paise,
        'reserved_amount_paise', p_intent.reserved_amount_paise,
        'completed_amount_paise', p_intent.completed_amount_paise,
        'remaining_amount_paise', p_intent.remaining_amount_paise,
        'area_label', p_intent.area_label,
        'approx_geohash', p_intent.approx_geohash,
        'discovery_radius_meters', p_intent.discovery_radius_meters,
        'available_from', p_intent.available_from,
        'available_until', p_intent.available_until,
        'notes', p_intent.notes,
        'status', p_intent.status,
        'version', p_intent.version,
        'created_at', p_intent.created_at,
        'updated_at', p_intent.updated_at,
        'status_history', CASE
            WHEN p_include_history THEN COALESCE(
                (
                    SELECT pg_catalog.jsonb_agg(
                        pg_catalog.jsonb_build_object(
                            'id', h.id,
                            'previous_status', h.previous_status,
                            'new_status', h.new_status,
                            'reason', h.reason,
                            'snapshot_requested_paise', h.snapshot_requested_paise,
                            'snapshot_reserved_paise', h.snapshot_reserved_paise,
                            'snapshot_completed_paise', h.snapshot_completed_paise,
                            'created_at', h.created_at
                        )
                        ORDER BY h.created_at DESC
                    )
                    FROM public.intent_status_history AS h
                    WHERE h.intent_id = p_intent.id
                ),
                '[]'::jsonb
            )
            ELSE '[]'::jsonb
        END
    );
$$;

REVOKE ALL ON FUNCTION public._build_my_intent_payload(public.liquidity_intents, BOOLEAN)
    FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 3. Create Liquidity Intent RPC: public.create_my_liquidity_intent(...)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.create_my_liquidity_intent(
    p_have_type TEXT,
    p_need_type TEXT,
    p_requested_amount_paise BIGINT,
    p_area_label TEXT,
    p_approx_lat DOUBLE PRECISION,
    p_approx_lng DOUBLE PRECISION,
    p_discovery_radius_meters INT DEFAULT 3000,
    p_available_until TIMESTAMPTZ DEFAULT NULL,
    p_notes TEXT DEFAULT NULL,
    p_status TEXT DEFAULT 'active',
    p_idempotency_key UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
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
    v_existing_idem RECORD;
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
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(v_platform_user_id::text || ':' || p_idempotency_key::text, 0)
        );

        v_request_hash := pg_catalog.md5(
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

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_platform_user_id
          AND ik.operation_name = 'create_my_liquidity_intent'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different payload'
                    USING ERRCODE = '23505';
            END IF;
            IF v_existing_idem.status = 'completed' AND v_existing_idem.response_payload IS NOT NULL THEN
                RETURN v_existing_idem.response_payload;
            END IF;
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
        INSERT INTO public.idempotency_keys (
            user_id,
            operation_name,
            idempotency_key,
            request_hash,
            response_payload,
            status
        )
        VALUES (
            v_platform_user_id,
            'create_my_liquidity_intent',
            p_idempotency_key,
            v_request_hash,
            v_response,
            'completed'
        )
        ON CONFLICT (user_id, operation_name, idempotency_key) DO UPDATE
        SET response_payload = EXCLUDED.response_payload,
            status = 'completed';
    END IF;

    RETURN v_response;
END;
$$;

REVOKE ALL ON FUNCTION public.create_my_liquidity_intent(
    TEXT, TEXT, BIGINT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, INT, TIMESTAMPTZ, TEXT, TEXT, UUID
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_my_liquidity_intent(
    TEXT, TEXT, BIGINT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, INT, TIMESTAMPTZ, TEXT, TEXT, UUID
) TO authenticated;

-- ============================================================================
-- 4. Update Liquidity Intent RPC: public.update_my_liquidity_intent(...)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.update_my_liquidity_intent(
    p_intent_id UUID,
    p_requested_amount_paise BIGINT DEFAULT NULL,
    p_area_label TEXT DEFAULT NULL,
    p_approx_lat DOUBLE PRECISION DEFAULT NULL,
    p_approx_lng DOUBLE PRECISION DEFAULT NULL,
    p_discovery_radius_meters INT DEFAULT NULL,
    p_available_until TIMESTAMPTZ DEFAULT NULL,
    p_notes TEXT DEFAULT NULL,
    p_clear_notes BOOLEAN DEFAULT false,
    p_activate_draft BOOLEAN DEFAULT false
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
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
    IF v_new_until <= v_intent.available_from OR v_new_until > pg_catalog.now() + interval '30 days' THEN
        RAISE EXCEPTION 'INVALID_AVAILABILITY_WINDOW: Availability window invalid'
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

    -- Recalculate status safely within valid non-terminal states
    v_new_status := v_intent.status;
    IF p_activate_draft THEN
        IF v_intent.status <> 'draft' THEN
            RAISE EXCEPTION 'INVALID_STATUS_TRANSITION: Only draft intents can be activated via update'
                USING ERRCODE = '22023';
        END IF;
        v_new_status := 'active';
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

    RETURN public._build_my_intent_payload(v_updated, true);
END;
$$;

REVOKE ALL ON FUNCTION public.update_my_liquidity_intent(
    UUID, BIGINT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, INT, TIMESTAMPTZ, TEXT, BOOLEAN, BOOLEAN
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_my_liquidity_intent(
    UUID, BIGINT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, INT, TIMESTAMPTZ, TEXT, BOOLEAN, BOOLEAN
) TO authenticated;

-- ============================================================================
-- 5. Pause / Resume Liquidity Intent RPC: public.pause_my_liquidity_intent(...)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.pause_my_liquidity_intent(
    p_intent_id UUID,
    p_pause BOOLEAN DEFAULT true
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_platform_user_id UUID;
    v_account_status TEXT;
    v_role TEXT;
    v_intent public.liquidity_intents%ROWTYPE;
    v_new_status TEXT;
    v_updated public.liquidity_intents%ROWTYPE;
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

    IF COALESCE(p_pause, true) THEN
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
        IF v_intent.requested_amount_paise = (v_intent.reserved_amount_paise + v_intent.completed_amount_paise) THEN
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
        CASE WHEN COALESCE(p_pause, true) THEN 'Paused by owner' ELSE 'Resumed by owner' END,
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
        CASE WHEN COALESCE(p_pause, true) THEN 'intent.paused' ELSE 'intent.resumed' END,
        'liquidity_intents',
        v_updated.id,
        pg_catalog.jsonb_build_object(
            'previous_status', v_intent.status,
            'new_status', v_updated.status,
            'version', v_updated.version
        )
    );

    RETURN public._build_my_intent_payload(v_updated, true);
END;
$$;

REVOKE ALL ON FUNCTION public.pause_my_liquidity_intent(UUID, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pause_my_liquidity_intent(UUID, BOOLEAN) TO authenticated;

-- ============================================================================
-- 6. Cancel Liquidity Intent RPC: public.cancel_my_liquidity_intent(...)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.cancel_my_liquidity_intent(
    p_intent_id UUID,
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_platform_user_id UUID;
    v_account_status TEXT;
    v_role TEXT;
    v_intent public.liquidity_intents%ROWTYPE;
    v_reason TEXT;
    v_updated public.liquidity_intents%ROWTYPE;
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

    v_reason := COALESCE(
        NULLIF(pg_catalog.btrim(pg_catalog.regexp_replace(COALESCE(p_reason, ''), '[[:cntrl:]]+', ' ', 'g')), ''),
        'Cancelled by owner'
    );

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

    RETURN public._build_my_intent_payload(v_updated, true);
END;
$$;

REVOKE ALL ON FUNCTION public.cancel_my_liquidity_intent(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_my_liquidity_intent(UUID, TEXT) TO authenticated;

-- ============================================================================
-- 7. Fetch Caller's Own Liquidity Intents RPC: public.get_my_liquidity_intents(...)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.get_my_liquidity_intents(
    p_include_history BOOLEAN DEFAULT false
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_platform_user_id UUID;
    v_account_status TEXT;
    v_result JSONB;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status
    INTO v_platform_user_id, v_account_status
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

    SELECT COALESCE(
        pg_catalog.jsonb_agg(
            public._build_my_intent_payload(li, COALESCE(p_include_history, false))
            ORDER BY li.created_at DESC
        ),
        '[]'::jsonb
    )
    INTO v_result
    FROM public.liquidity_intents AS li
    WHERE li.owner_user_id = v_platform_user_id;

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_liquidity_intents(BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_liquidity_intents(BOOLEAN) TO authenticated;
