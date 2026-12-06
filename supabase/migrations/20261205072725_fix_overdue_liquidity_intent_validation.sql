-- Stage 4 Forward-Only Migration: Fix Overdue Liquidity Intent Validation
-- Addresses Cloud Migration Safety Review finding on `public.update_my_liquidity_intent(...)`:
--   1. Rejects edits to any non-terminal intent whose existing `available_until <= pg_catalog.now()`
--      with `INTENT_EXPIRED: Intent availability window has expired` (never silently extending
--      an overdue intent via a new `p_available_until`).
--   2. Rejects any proposed `v_new_until <= pg_catalog.now()` (past or equal to current
--      transaction time), in addition to `<= available_from` and `> pg_catalog.now() + 30 days`,
--      with `INVALID_AVAILABILITY_WINDOW`.
--   3. Preserves terminal-state `INTENT_IMMUTABLE`, valid draft editing/activation, paused-intent
--      non-reactivation, capacity/locality locks, coordinate snapping, history/audit logging,
--      SECURITY DEFINER hardening, and least-privilege execute grants.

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
