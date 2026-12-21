-- Stage 4.39 Batch 1 Forward-Only Migration:
-- Backend Lifecycle & Database Security Hardening (F-01, F-06, F-07, F-09)
--
--   F-01: Harden `public.submit_user_report(...)` (4 KB JSONB evidence cap,
--         strict flat/scalar-array evidence structure validation, interaction
--         context requirement, concurrency-safe per-reporter advisory lock for
--         rolling rate limiting, and duplicate open report prevention) and
--         enforce `public.is_active_platform_user()` in `user_blocks` INSERT RLS.
--   F-06: Idempotently schedule `lex_expire_stale_lifecycle_records` in `pg_cron`
--         when `pg_cron` is available and the job does not already exist (never
--         duplicates or disrupts an existing Cloud cron job; fixes fresh resets
--         where `20261207100919_enable_pg_cron.sql` ran after `202612020003`).
--   F-07: Fix `update_my_liquidity_intent(...)` and `pause_my_liquidity_intent(...)`
--         so an intent with zero reserved capacity and completed capacity >=
--         requested capacity transitions to `completed` rather than getting
--         stuck in `fully_allocated`.
--   F-09: Replace the global single-column UNIQUE constraint on
--         `public.match_allocations(idempotency_key)` with request-scoped
--         uniqueness `(match_request_id, idempotency_key)` while preserving all
--         existing rows and per-user `public.idempotency_keys` enforcement.

-- ============================================================================
-- 1. F-01: Harden `user_blocks` INSERT RLS & `user_reports` Open Uniqueness
-- ============================================================================
DROP POLICY IF EXISTS user_blocks_insert_blocker
    ON public.user_blocks;

CREATE POLICY user_blocks_insert_blocker
    ON public.user_blocks FOR INSERT TO authenticated
    WITH CHECK (
        blocker_user_id = public.current_platform_user_id()
        AND blocker_user_id <> blocked_user_id
        AND public.is_active_platform_user()
    );

-- Prevent duplicate open reports for the same interaction under concurrency.
CREATE UNIQUE INDEX IF NOT EXISTS uq_user_reports_open_interaction
    ON public.user_reports (
        reporter_user_id,
        reported_user_id,
        COALESCE(allocation_id, '00000000-0000-0000-0000-000000000000'::uuid),
        COALESCE(conversation_id, '00000000-0000-0000-0000-000000000000'::uuid)
    )
    WHERE status IN ('submitted', 'under_review');

-- ============================================================================
-- 2. F-01: Hardened `public.submit_user_report(...)` RPC
-- ============================================================================
CREATE OR REPLACE FUNCTION public.submit_user_report(
    p_reported_user_id UUID,
    p_category TEXT,
    p_description TEXT,
    p_allocation_id UUID DEFAULT NULL,
    p_conversation_id UUID DEFAULT NULL,
    p_evidence_refs JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_reporter_id UUID;
    v_reporter_status TEXT;
    v_reporter_role TEXT;
    v_reported_exists BOOLEAN;
    v_alloc public.match_allocations%ROWTYPE;
    v_conv public.conversations%ROWTYPE;
    v_category TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_category, '')));
    v_description TEXT := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_description, ''), '[[:cntrl:]]+', ' ', 'g')
    );
    v_evidence JSONB := COALESCE(p_evidence_refs, '{}'::jsonb);
    v_evidence_bytes INT;
    v_evidence_key_count INT;
    v_bad_evidence_reason TEXT;
    v_reports_1h INT;
    v_reports_24h INT;
    v_report public.user_reports%ROWTYPE;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_reporter_id, v_reporter_status, v_reporter_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_reporter_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: User identity not provisioned'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_reporter_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account is not active'
            USING ERRCODE = '42501';
    END IF;

    -- Serialize per-reporter report submissions for concurrency-safe rate limits
    -- and duplicate open report checks.
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('submit_user_report:' || v_reporter_id::text, 0)
    );

    IF p_reported_user_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_REPORTED_USER: Reported user is required'
            USING ERRCODE = '22023';
    END IF;

    IF p_reported_user_id = v_reporter_id THEN
        RAISE EXCEPTION 'SELF_REPORT_NOT_ALLOWED: Cannot report your own account'
            USING ERRCODE = '22023';
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM public.platform_users AS pu
        WHERE pu.id = p_reported_user_id
    ) INTO v_reported_exists;

    IF NOT v_reported_exists THEN
        RAISE EXCEPTION 'REPORTED_USER_NOT_FOUND: Reported user does not exist'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_category NOT IN (
        'no_show',
        'harassment',
        'suspected_fraud',
        'unsafe_location',
        'off_platform_solicitation',
        'other'
    ) THEN
        RAISE EXCEPTION 'INVALID_REPORT_CATEGORY: Unsupported report category'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_description) < 10
       OR pg_catalog.char_length(v_description) > 2000 THEN
        RAISE EXCEPTION 'INVALID_REPORT_DESCRIPTION: Description must be between 10 and 2000 characters'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.jsonb_typeof(v_evidence) <> 'object' THEN
        RAISE EXCEPTION 'INVALID_EVIDENCE_PAYLOAD: Evidence metadata must be a JSON object'
            USING ERRCODE = '22023';
    END IF;

    v_evidence_bytes := pg_catalog.octet_length(v_evidence::text);
    IF v_evidence_bytes > 4096 THEN
        RAISE EXCEPTION 'INVALID_EVIDENCE_PAYLOAD: Evidence metadata must not exceed 4096 bytes'
            USING ERRCODE = '22023';
    END IF;

    SELECT
        count(*),
        MIN(
            CASE
                WHEN pg_catalog.char_length(e.key) < 1 OR pg_catalog.char_length(e.key) > 64
                    THEN 'Evidence keys must be 1 to 64 characters'
                WHEN pg_catalog.jsonb_typeof(e.value) = 'object'
                    THEN 'Nested JSON objects are not allowed in evidence metadata'
                WHEN pg_catalog.jsonb_typeof(e.value) = 'string'
                     AND pg_catalog.char_length(e.value #>> '{}') > 256
                    THEN 'Evidence string values must not exceed 256 characters'
                WHEN pg_catalog.jsonb_typeof(e.value) = 'array'
                     AND (
                         pg_catalog.jsonb_array_length(e.value) > 10
                         OR EXISTS (
                             SELECT 1
                             FROM pg_catalog.jsonb_array_elements(e.value) AS arr(elem)
                             WHERE pg_catalog.jsonb_typeof(arr.elem) IN ('object', 'array')
                                OR (
                                    pg_catalog.jsonb_typeof(arr.elem) = 'string'
                                    AND pg_catalog.char_length(arr.elem #>> '{}') > 64
                                )
                         )
                     )
                    THEN 'Evidence arrays may contain at most 10 short scalar values'
                ELSE NULL
            END
        )
    INTO v_evidence_key_count, v_bad_evidence_reason
    FROM pg_catalog.jsonb_each(v_evidence) AS e(key, value);

    IF v_evidence_key_count > 16 THEN
        RAISE EXCEPTION 'INVALID_EVIDENCE_PAYLOAD: Evidence metadata may contain at most 16 keys'
            USING ERRCODE = '22023';
    END IF;

    IF v_bad_evidence_reason IS NOT NULL THEN
        RAISE EXCEPTION 'INVALID_EVIDENCE_PAYLOAD: %', v_bad_evidence_reason
            USING ERRCODE = '22023';
    END IF;

    -- Enforce docs/security/TRUST_AND_SAFETY.md §3.3: reports must be tied to a
    -- concrete allocation or conversation so users cannot spam strangers.
    IF p_allocation_id IS NULL AND p_conversation_id IS NULL THEN
        RAISE EXCEPTION 'INTERACTION_CONTEXT_REQUIRED: Reports must reference an allocation or conversation'
            USING ERRCODE = '22023';
    END IF;

    IF p_allocation_id IS NOT NULL THEN
        SELECT ma.*
        INTO v_alloc
        FROM public.match_allocations AS ma
        WHERE ma.id = p_allocation_id
          AND v_reporter_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id)
          AND p_reported_user_id IN (ma.cash_provider_user_id, ma.upi_provider_user_id);

        IF NOT FOUND THEN
            RAISE EXCEPTION 'INVALID_ALLOCATION_REF: Reporter and reported user are not participants in allocation'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    IF p_conversation_id IS NOT NULL THEN
        SELECT c.*
        INTO v_conv
        FROM public.conversations AS c
        WHERE c.id = p_conversation_id
          AND EXISTS (
              SELECT 1
              FROM public.conversation_participants AS cp_r
              WHERE cp_r.conversation_id = c.id
                AND cp_r.user_id = v_reporter_id
          )
          AND EXISTS (
              SELECT 1
              FROM public.conversation_participants AS cp_t
              WHERE cp_t.conversation_id = c.id
                AND cp_t.user_id = p_reported_user_id
          );

        IF NOT FOUND THEN
            RAISE EXCEPTION 'INVALID_CONVERSATION_REF: Reporter and reported user are not participants in conversation'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    IF p_allocation_id IS NOT NULL
       AND p_conversation_id IS NOT NULL
       AND v_conv.allocation_id <> p_allocation_id THEN
        RAISE EXCEPTION 'MISMATCHED_REPORT_REFS: Conversation does not belong to supplied allocation'
            USING ERRCODE = '22023';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.user_reports AS ur
        WHERE ur.reporter_user_id = v_reporter_id
          AND ur.reported_user_id = p_reported_user_id
          AND ur.status IN ('submitted', 'under_review')
          AND ur.allocation_id IS NOT DISTINCT FROM p_allocation_id
          AND ur.conversation_id IS NOT DISTINCT FROM p_conversation_id
    ) THEN
        RAISE EXCEPTION 'DUPLICATE_OPEN_REPORT: An active report for this interaction is already under review'
            USING ERRCODE = '23505';
    END IF;

    SELECT
        count(*) FILTER (WHERE ur.created_at >= pg_catalog.now() - interval '1 hour'),
        count(*) FILTER (WHERE ur.created_at >= pg_catalog.now() - interval '24 hours')
    INTO v_reports_1h, v_reports_24h
    FROM public.user_reports AS ur
    WHERE ur.reporter_user_id = v_reporter_id
      AND ur.created_at >= pg_catalog.now() - interval '24 hours';

    IF v_reports_1h >= 5 OR v_reports_24h >= 15 THEN
        RAISE EXCEPTION 'REPORT_RATE_LIMITED: Too many reports submitted recently. Please wait before submitting another report.'
            USING ERRCODE = '54000';
    END IF;

    BEGIN
        INSERT INTO public.user_reports (
            reporter_user_id,
            reported_user_id,
            allocation_id,
            conversation_id,
            category,
            description,
            evidence_refs_jsonb,
            status,
            reviewed_by_admin_id,
            resolution_notes
        )
        VALUES (
            v_reporter_id,
            p_reported_user_id,
            p_allocation_id,
            p_conversation_id,
            v_category,
            v_description,
            v_evidence,
            'submitted',
            NULL,
            NULL
        )
        RETURNING * INTO v_report;
    EXCEPTION
        WHEN unique_violation THEN
            RAISE EXCEPTION 'DUPLICATE_OPEN_REPORT: An active report for this interaction is already under review'
                USING ERRCODE = '23505';
    END;

    INSERT INTO public.audit_logs (
        actor_user_id,
        actor_role,
        action,
        target_table,
        target_id,
        metadata_jsonb
    )
    VALUES (
        v_reporter_id,
        v_reporter_role,
        'user_report.submitted',
        'user_reports',
        v_report.id,
        pg_catalog.jsonb_build_object(
            'category', v_report.category,
            'has_allocation', (p_allocation_id IS NOT NULL),
            'has_conversation', (p_conversation_id IS NOT NULL),
            'evidence_bytes', v_evidence_bytes
        )
    );

    RETURN pg_catalog.jsonb_build_object(
        'id', v_report.id,
        'reported_user_id', v_report.reported_user_id,
        'allocation_id', v_report.allocation_id,
        'conversation_id', v_report.conversation_id,
        'category', v_report.category,
        'status', v_report.status,
        'created_at', v_report.created_at
    );
END;
$$;

REVOKE ALL ON FUNCTION public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)
    TO authenticated;

-- ============================================================================
-- 3. F-07: Fix Completed Intent Status in `update_my_liquidity_intent` &
--          `pause_my_liquidity_intent` (and self-heal any stuck rows)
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

    RETURN public._build_my_intent_payload(v_updated, true);
END;
$$;

REVOKE ALL ON FUNCTION public.update_my_liquidity_intent(
    UUID, BIGINT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, INT, TIMESTAMPTZ, TEXT, BOOLEAN, BOOLEAN
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_my_liquidity_intent(
    UUID, BIGINT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, INT, TIMESTAMPTZ, TEXT, BOOLEAN, BOOLEAN
) TO authenticated;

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

-- Self-heal any historical intents left in `fully_allocated` despite having
-- zero open reservations and full completion.
DO $$
DECLARE
    v_fix public.liquidity_intents%ROWTYPE;
BEGIN
    FOR v_fix IN
        SELECT *
        FROM public.liquidity_intents AS li
        WHERE li.status = 'fully_allocated'
          AND li.reserved_amount_paise = 0
          AND li.completed_amount_paise >= li.requested_amount_paise
        ORDER BY li.id ASC
        FOR UPDATE
    LOOP
        UPDATE public.liquidity_intents
        SET status = 'completed',
            version = v_fix.version + 1
        WHERE id = v_fix.id;

        INSERT INTO public.intent_status_history (
            intent_id,
            previous_status,
            new_status,
            changed_by_user_id,
            reason,
            snapshot_requested_paise,
            snapshot_reserved_paise,
            snapshot_completed_paise
        ) VALUES (
            v_fix.id,
            v_fix.status,
            'completed',
            NULL,
            'Normalized completed status during Stage 4.39 Batch 1 migration',
            v_fix.requested_amount_paise,
            v_fix.reserved_amount_paise,
            v_fix.completed_amount_paise
        );
    END LOOP;
END;
$$;

-- ============================================================================
-- 4. F-09: Replace Global Single-Column UNIQUE on `match_allocations.idempotency_key`
--          With Request-Scoped `(match_request_id, idempotency_key)` Uniqueness
-- ============================================================================
DO $$
DECLARE
    v_conname TEXT;
BEGIN
    FOR v_conname IN
        SELECT c.conname
        FROM pg_catalog.pg_constraint AS c
        JOIN pg_catalog.pg_class AS t ON t.oid = c.conrelid
        JOIN pg_catalog.pg_namespace AS n ON n.oid = t.relnamespace
        WHERE n.nspname = 'public'
          AND t.relname = 'match_allocations'
          AND c.contype = 'u'
          AND pg_catalog.array_length(c.conkey, 1) = 1
          AND EXISTS (
              SELECT 1
              FROM pg_catalog.pg_attribute AS a
              WHERE a.attrelid = t.oid
                AND a.attnum = c.conkey[1]
                AND a.attname = 'idempotency_key'
          )
    LOOP
        EXECUTE pg_catalog.format(
            'ALTER TABLE public.match_allocations DROP CONSTRAINT %I',
            v_conname
        );
    END LOOP;
END;
$$;

CREATE UNIQUE INDEX IF NOT EXISTS uq_match_allocations_request_idempotency
    ON public.match_allocations (match_request_id, idempotency_key);

-- ============================================================================
-- 5. F-06: Idempotently Schedule `lex_expire_stale_lifecycle_records`
--          Never duplicates or unschedules an existing Cloud cron job.
-- ============================================================================
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'pg_cron') THEN
        IF NOT EXISTS (
            SELECT 1
            FROM cron.job
            WHERE jobname = 'lex_expire_stale_lifecycle_records'
        ) THEN
            PERFORM cron.schedule(
                'lex_expire_stale_lifecycle_records',
                '* * * * *',
                $cron$SELECT public.expire_stale_lifecycle_records();$cron$
            );
        END IF;
    END IF;
EXCEPTION
    WHEN insufficient_privilege OR undefined_table THEN
        NULL;
END;
$$;
