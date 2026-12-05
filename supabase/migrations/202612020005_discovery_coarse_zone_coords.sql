-- Stage 4 Map Discovery Migration: Coarse 6-Char Geohash Zone Coordinates
--
-- Privacy-by-design forward-only update to `public.discover_compatible_intents`:
-- Computes `approx_zone_lat` and `approx_zone_lng` strictly from the center of
-- the existing 6-character `approx_geohash` bounding box (~1.2 km x 0.6 km cell).
-- Never accesses or returns `li.approx_location` coordinates directly, never
-- exposes exact meter distances, and retains all existing filters, RLS guards,
-- self/block exclusions, and least-privilege execute grants.

CREATE OR REPLACE FUNCTION public.discover_compatible_intents(
    p_my_intent_id UUID DEFAULT NULL,
    p_caller_have_type TEXT DEFAULT NULL,
    p_approx_lat DOUBLE PRECISION DEFAULT NULL,
    p_approx_lng DOUBLE PRECISION DEFAULT NULL,
    p_radius_meters INT DEFAULT NULL,
    p_min_amount_paise BIGINT DEFAULT NULL,
    p_max_amount_paise BIGINT DEFAULT NULL,
    p_limit INT DEFAULT 20,
    p_cursor_band INT DEFAULT NULL,
    p_cursor_created_at TIMESTAMPTZ DEFAULT NULL,
    p_cursor_id UUID DEFAULT NULL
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
    v_profile_completed BOOLEAN;
    v_caller_have TEXT;
    v_target_have TEXT;
    v_target_need TEXT;
    v_my_intent public.liquidity_intents%ROWTYPE;
    v_search_geog extensions.geography;
    v_snap_lat DOUBLE PRECISION;
    v_snap_lng DOUBLE PRECISION;
    v_radius_meters INT;
    v_min_amount BIGINT;
    v_max_amount BIGINT;
    v_limit INT;
    v_count INT;
    v_has_more BOOLEAN := false;
    v_items JSONB := '[]'::jsonb;
    v_last_item JSONB;
    v_next_cursor JSONB := NULL;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, up.profile_completed
    INTO v_platform_user_id, v_account_status, v_profile_completed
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
        RAISE EXCEPTION 'PROFILE_INCOMPLETE: Complete your profile before discovering intents'
            USING ERRCODE = '42501';
    END IF;

    IF p_my_intent_id IS NOT NULL THEN
        SELECT *
        INTO v_my_intent
        FROM public.liquidity_intents AS li
        WHERE li.id = p_my_intent_id
          AND li.owner_user_id = v_platform_user_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'INTENT_NOT_FOUND: Caller intent not found or not owned by caller'
                USING ERRCODE = 'P0002';
        END IF;

        IF v_my_intent.status NOT IN ('active', 'partially_allocated')
           OR v_my_intent.available_until <= pg_catalog.now()
           OR v_my_intent.remaining_amount_paise < 10000 THEN
            RAISE EXCEPTION 'INTENT_NOT_DISCOVERABLE: Selected intent is not active or has no remaining capacity'
                USING ERRCODE = '22023';
        END IF;

        v_target_have := v_my_intent.need_type;
        v_target_need := v_my_intent.have_type;
        v_search_geog := v_my_intent.approx_location;
        v_radius_meters := COALESCE(p_radius_meters, v_my_intent.discovery_radius_meters);
    ELSE
        v_caller_have := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_caller_have_type, '')));
        IF v_caller_have NOT IN ('cash', 'upi') THEN
            RAISE EXCEPTION 'INVALID_LIQUIDITY_TYPES: Specify whether you have cash or upi'
                USING ERRCODE = '22023';
        END IF;

        v_target_have := CASE WHEN v_caller_have = 'cash' THEN 'upi' ELSE 'cash' END;
        v_target_need := v_caller_have;

        IF p_approx_lat IS NULL OR p_approx_lng IS NULL
           OR p_approx_lat < -90 OR p_approx_lat > 90
           OR p_approx_lng < -180 OR p_approx_lng > 180 THEN
            RAISE EXCEPTION 'INVALID_LOCALITY: Approximate coordinates are required and must be valid'
                USING ERRCODE = '22023';
        END IF;

        v_snap_lat := pg_catalog.round(p_approx_lat::numeric, 2)::double precision;
        v_snap_lng := pg_catalog.round(p_approx_lng::numeric, 2)::double precision;
        v_search_geog := extensions.ST_SetSRID(
            extensions.ST_MakePoint(v_snap_lng, v_snap_lat),
            4326
        )::extensions.geography;
        v_radius_meters := COALESCE(p_radius_meters, 5000);
    END IF;

    IF v_radius_meters IS NULL OR v_radius_meters < 500 OR v_radius_meters > 25000 THEN
        RAISE EXCEPTION 'INVALID_RADIUS: Search radius must be between 500 and 25000 meters'
            USING ERRCODE = '22023';
    END IF;

    v_min_amount := COALESCE(p_min_amount_paise, 10000);
    IF v_min_amount < 10000 THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Minimum amount filter must be at least 10000 paise (INR 100)'
            USING ERRCODE = '22023';
    END IF;

    v_max_amount := p_max_amount_paise;
    IF v_max_amount IS NOT NULL AND v_max_amount < v_min_amount THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Maximum amount cannot be less than minimum amount'
            USING ERRCODE = '22023';
    END IF;

    v_limit := COALESCE(p_limit, 20);
    IF v_limit < 1 OR v_limit > 30 THEN
        RAISE EXCEPTION 'INVALID_PAGINATION: Limit must be between 1 and 30'
            USING ERRCODE = '22023';
    END IF;

    IF (p_cursor_band IS NOT NULL AND (p_cursor_created_at IS NULL OR p_cursor_id IS NULL))
       OR (p_cursor_band IS NULL AND (p_cursor_created_at IS NOT NULL OR p_cursor_id IS NOT NULL)) THEN
        RAISE EXCEPTION 'INVALID_PAGINATION: Incomplete pagination cursor'
            USING ERRCODE = '22023';
    END IF;

    WITH candidates AS (
        SELECT
            li.id,
            pu.public_id,
            up.display_name,
            up.preferred_city,
            up.reliability_tier,
            up.completed_exchanges_count,
            up.basic_verification_status,
            li.have_type,
            li.need_type,
            li.remaining_amount_paise,
            li.status,
            li.area_label,
            pg_catalog.left(li.approx_geohash, 6) AS coarse_geohash,
            CASE
                WHEN pg_catalog.char_length(pg_catalog.btrim(COALESCE(li.approx_geohash, ''))) >= 6
                THEN extensions.ST_Centroid(
                    extensions.ST_GeomFromGeoHash(pg_catalog.left(li.approx_geohash, 6))
                )
                ELSE NULL
            END AS coarse_cell_centroid,
            li.available_until,
            li.created_at,
            CASE
                WHEN extensions.ST_Distance(li.approx_location, v_search_geog) < 1000 THEN 1
                WHEN extensions.ST_Distance(li.approx_location, v_search_geog) < 2000 THEN 2
                WHEN extensions.ST_Distance(li.approx_location, v_search_geog) < 5000 THEN 3
                WHEN extensions.ST_Distance(li.approx_location, v_search_geog) < 10000 THEN 4
                ELSE 5
            END AS distance_band_rank,
            CASE
                WHEN extensions.ST_Distance(li.approx_location, v_search_geog) < 1000 THEN '< 1 km'
                WHEN extensions.ST_Distance(li.approx_location, v_search_geog) < 2000 THEN '1-2 km'
                WHEN extensions.ST_Distance(li.approx_location, v_search_geog) < 5000 THEN '2-5 km'
                WHEN extensions.ST_Distance(li.approx_location, v_search_geog) < 10000 THEN '5-10 km'
                ELSE '10-25 km'
            END AS distance_band
        FROM public.liquidity_intents AS li
        JOIN public.platform_users AS pu ON pu.id = li.owner_user_id
        JOIN public.user_profiles AS up ON up.user_id = pu.id
        WHERE li.owner_user_id <> v_platform_user_id
          AND pu.account_status = 'active'
          AND up.profile_completed = true
          AND li.have_type = v_target_have
          AND li.need_type = v_target_need
          AND li.status IN ('active', 'partially_allocated')
          AND li.available_until > pg_catalog.now()
          AND li.remaining_amount_paise >= v_min_amount
          AND (v_max_amount IS NULL OR li.remaining_amount_paise <= v_max_amount)
          AND NOT public.is_blocked_pair(v_platform_user_id, li.owner_user_id)
          AND extensions.ST_DWithin(
              li.approx_location,
              v_search_geog,
              LEAST(v_radius_meters, li.discovery_radius_meters)::double precision
          )
    ),
    paged AS (
        SELECT
            c.*,
            row_number() OVER (
                ORDER BY c.distance_band_rank ASC, c.created_at DESC, c.id DESC
            ) AS rn
        FROM candidates AS c
        WHERE p_cursor_band IS NULL
           OR c.distance_band_rank > p_cursor_band
           OR (
               c.distance_band_rank = p_cursor_band
               AND c.created_at < p_cursor_created_at
           )
           OR (
               c.distance_band_rank = p_cursor_band
               AND c.created_at = p_cursor_created_at
               AND c.id < p_cursor_id
           )
        ORDER BY c.distance_band_rank ASC, c.created_at DESC, c.id DESC
        LIMIT (v_limit + 1)
    )
    SELECT
        COALESCE(
            pg_catalog.jsonb_agg(
                pg_catalog.jsonb_build_object(
                    'intent_id', p.id,
                    'counterparty_public_id', p.public_id,
                    'counterparty_display_name', p.display_name,
                    'counterparty_preferred_city', p.preferred_city,
                    'counterparty_reliability_tier', p.reliability_tier,
                    'counterparty_completed_exchanges', p.completed_exchanges_count,
                    'counterparty_verification_status', p.basic_verification_status,
                    'have_type', p.have_type,
                    'need_type', p.need_type,
                    'available_amount_paise', p.remaining_amount_paise,
                    'is_partial', (p.status = 'partially_allocated'),
                    'status', p.status,
                    'area_label', p.area_label,
                    'approx_geohash', p.coarse_geohash,
                    'approx_zone_lat', CASE
                        WHEN p.coarse_cell_centroid IS NOT NULL
                        THEN pg_catalog.round(extensions.ST_Y(p.coarse_cell_centroid)::numeric, 4)::double precision
                        ELSE NULL
                    END,
                    'approx_zone_lng', CASE
                        WHEN p.coarse_cell_centroid IS NOT NULL
                        THEN pg_catalog.round(extensions.ST_X(p.coarse_cell_centroid)::numeric, 4)::double precision
                        ELSE NULL
                    END,
                    'distance_band', p.distance_band,
                    'distance_band_rank', p.distance_band_rank,
                    'available_until', p.available_until,
                    'created_at', p.created_at
                )
                ORDER BY p.rn ASC
            ) FILTER (WHERE p.rn <= v_limit),
            '[]'::jsonb
        ),
        count(*)
    INTO v_items, v_count
    FROM paged AS p;

    v_has_more := (v_count > v_limit);
    IF v_has_more AND pg_catalog.jsonb_array_length(v_items) > 0 THEN
        v_last_item := v_items -> (pg_catalog.jsonb_array_length(v_items) - 1);
        v_next_cursor := pg_catalog.jsonb_build_object(
            'distance_band_rank', (v_last_item ->> 'distance_band_rank')::int,
            'created_at', v_last_item ->> 'created_at',
            'id', v_last_item ->> 'intent_id'
        );
    END IF;

    RETURN pg_catalog.jsonb_build_object(
        'items', v_items,
        'has_more', v_has_more,
        'next_cursor', v_next_cursor
    );
END;
$$;

REVOKE ALL ON FUNCTION public.discover_compatible_intents(
    UUID, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, INT, BIGINT, BIGINT, INT, INT, TIMESTAMPTZ, UUID
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.discover_compatible_intents(
    UUID, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, INT, BIGINT, BIGINT, INT, INT, TIMESTAMPTZ, UUID
) TO authenticated;
