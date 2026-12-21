-- Stage 4.40 Forward-Only Migration:
-- Intent Lifecycle Idempotency Hardening (`update_my_liquidity_intent`,
-- `pause_my_liquidity_intent`, `cancel_my_liquidity_intent`)
--
-- Drops prior overload signatures inside the migration transaction before
-- recreating each RPC with `p_idempotency_key UUID DEFAULT NULL` so PostgREST
-- RPC resolution remains unambiguous and no unguarded overload survives.
-- Enforces caller authentication, active account verification, ownership +
-- row-level `FOR UPDATE` locking, transaction-scoped advisory lock serialization,
-- deterministic request-hash verification via `public.idempotency_keys`,
-- zero duplicate audit/history/version mutations on replay, and safe return
-- of the original stored response JSONB.

-- ============================================================================
-- 1. Drop Prior Function Signatures Safely (Prevent Overload Ambiguity)
-- ============================================================================
REVOKE ALL ON FUNCTION public.update_my_liquidity_intent(
    UUID, BIGINT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, INT, TIMESTAMPTZ, TEXT, BOOLEAN, BOOLEAN
) FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public.update_my_liquidity_intent(
    UUID, BIGINT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, INT, TIMESTAMPTZ, TEXT, BOOLEAN, BOOLEAN
);

REVOKE ALL ON FUNCTION public.pause_my_liquidity_intent(
    UUID, BOOLEAN
) FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public.pause_my_liquidity_intent(
    UUID, BOOLEAN
);

REVOKE ALL ON FUNCTION public.cancel_my_liquidity_intent(
    UUID, TEXT
) FROM PUBLIC, anon, authenticated, service_role;
DROP FUNCTION IF EXISTS public.cancel_my_liquidity_intent(
    UUID, TEXT
);

-- ============================================================================
-- 2. Idempotent `public.update_my_liquidity_intent(...)`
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
    p_activate_draft BOOLEAN DEFAULT false,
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
    v_existing_idem RECORD;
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
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(
                v_platform_user_id::text || ':update_my_liquidity_intent:' || p_idempotency_key::text,
                0
            )
        );

        v_request_hash := pg_catalog.md5(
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

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_platform_user_id
          AND ik.operation_name = 'update_my_liquidity_intent'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different update parameters'
                    USING ERRCODE = '23505';
            END IF;
            IF v_existing_idem.status = 'completed' AND v_existing_idem.response_payload IS NOT NULL THEN
                RETURN v_existing_idem.response_payload;
            END IF;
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
            'update_my_liquidity_intent',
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

REVOKE ALL ON FUNCTION public.update_my_liquidity_intent(
    UUID, BIGINT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, INT, TIMESTAMPTZ, TEXT, BOOLEAN, BOOLEAN, UUID
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_my_liquidity_intent(
    UUID, BIGINT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, INT, TIMESTAMPTZ, TEXT, BOOLEAN, BOOLEAN, UUID
) TO authenticated, service_role;

-- ============================================================================
-- 3. Idempotent `public.pause_my_liquidity_intent(...)`
-- ============================================================================
CREATE OR REPLACE FUNCTION public.pause_my_liquidity_intent(
    p_intent_id UUID,
    p_pause BOOLEAN DEFAULT true,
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
    v_pause BOOLEAN := COALESCE(p_pause, true);
    v_intent public.liquidity_intents%ROWTYPE;
    v_new_status TEXT;
    v_updated public.liquidity_intents%ROWTYPE;
    v_request_hash TEXT;
    v_existing_idem RECORD;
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
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(
                v_platform_user_id::text || ':pause_my_liquidity_intent:' || p_idempotency_key::text,
                0
            )
        );

        v_request_hash := pg_catalog.md5(
            pg_catalog.concat_ws(
                '|',
                'pause_my_liquidity_intent',
                p_intent_id::text,
                v_pause::text
            )
        );

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_platform_user_id
          AND ik.operation_name = 'pause_my_liquidity_intent'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different pause/resume parameters'
                    USING ERRCODE = '23505';
            END IF;
            IF v_existing_idem.status = 'completed' AND v_existing_idem.response_payload IS NOT NULL THEN
                RETURN v_existing_idem.response_payload;
            END IF;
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
            'pause_my_liquidity_intent',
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

REVOKE ALL ON FUNCTION public.pause_my_liquidity_intent(
    UUID, BOOLEAN, UUID
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pause_my_liquidity_intent(
    UUID, BOOLEAN, UUID
) TO authenticated, service_role;

-- ============================================================================
-- 4. Idempotent `public.cancel_my_liquidity_intent(...)`
-- ============================================================================
CREATE OR REPLACE FUNCTION public.cancel_my_liquidity_intent(
    p_intent_id UUID,
    p_reason TEXT DEFAULT NULL,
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
    v_intent public.liquidity_intents%ROWTYPE;
    v_norm_reason TEXT;
    v_reason TEXT;
    v_updated public.liquidity_intents%ROWTYPE;
    v_request_hash TEXT;
    v_existing_idem RECORD;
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
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(
                v_platform_user_id::text || ':cancel_my_liquidity_intent:' || p_idempotency_key::text,
                0
            )
        );

        v_request_hash := pg_catalog.md5(
            pg_catalog.concat_ws(
                '|',
                'cancel_my_liquidity_intent',
                p_intent_id::text,
                COALESCE(v_norm_reason, '<NULL>')
            )
        );

        SELECT ik.request_hash, ik.response_payload, ik.status
        INTO v_existing_idem
        FROM public.idempotency_keys AS ik
        WHERE ik.user_id = v_platform_user_id
          AND ik.operation_name = 'cancel_my_liquidity_intent'
          AND ik.idempotency_key = p_idempotency_key;

        IF FOUND THEN
            IF v_existing_idem.request_hash <> v_request_hash THEN
                RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: Idempotency key reused with different cancellation parameters'
                    USING ERRCODE = '23505';
            END IF;
            IF v_existing_idem.status = 'completed' AND v_existing_idem.response_payload IS NOT NULL THEN
                RETURN v_existing_idem.response_payload;
            END IF;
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
            'cancel_my_liquidity_intent',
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

REVOKE ALL ON FUNCTION public.cancel_my_liquidity_intent(
    UUID, TEXT, UUID
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_my_liquidity_intent(
    UUID, TEXT, UUID
) TO authenticated, service_role;
