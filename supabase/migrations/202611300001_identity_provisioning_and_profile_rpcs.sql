-- Stage 4 Phase 1 Migration: Identity Provisioning & Profile Update RPCs
-- Enforces server-derived auth.uid() identity, idempotent platform_users +
-- user_profiles + verification_records creation, and validated profile updates.

-- ============================================================================
-- 1. Concurrency-safe unique verified phone record constraint
-- ============================================================================
CREATE UNIQUE INDEX IF NOT EXISTS uq_verification_records_user_type_verified
    ON public.verification_records (user_id, verification_type)
    WHERE status = 'verified';

-- ============================================================================
-- 2. Shared internal projection helper (never granted to client roles directly)
-- ============================================================================
CREATE OR REPLACE FUNCTION public._build_my_identity_payload(p_platform_user_id UUID)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT pg_catalog.jsonb_build_object(
        'platform_user_id', pu.id,
        'public_id', pu.public_id,
        'account_status', pu.account_status,
        'display_name', up.display_name,
        'preferred_city', up.preferred_city,
        'preferred_language', up.preferred_language,
        'bio', up.bio,
        'profile_completed', up.profile_completed,
        'basic_verification_status', up.basic_verification_status,
        'completed_exchanges_count', up.completed_exchanges_count,
        'reliability_tier', up.reliability_tier,
        'terms_accepted_at', up.terms_accepted_at,
        'privacy_accepted_at', up.privacy_accepted_at
    )
    FROM public.platform_users AS pu
    JOIN public.user_profiles AS up ON up.user_id = pu.id
    WHERE pu.id = p_platform_user_id;
$$;

REVOKE ALL ON FUNCTION public._build_my_identity_payload(UUID) FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 3. Idempotent User Identity Provisioning RPC: public.provision_user()
-- ============================================================================
CREATE OR REPLACE FUNCTION public.provision_user()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_auth_phone TEXT;
    v_phone_confirmed_at TIMESTAMPTZ;
    v_phone_verified BOOLEAN := false;
    v_platform_user_id UUID;
    v_public_id VARCHAR(12);
    v_account_status TEXT;
    v_created_new BOOLEAN := false;
    v_alphabet CONSTANT TEXT := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    v_bytes BYTEA;
    v_candidate TEXT;
    v_attempt INT;
    v_idx INT;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    -- Serialize provisioning per auth_user_id to prevent concurrent race conditions.
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(v_auth_uid::text, 0)
    );

    SELECT au.phone, au.phone_confirmed_at
    INTO v_auth_phone, v_phone_confirmed_at
    FROM auth.users AS au
    WHERE au.id = v_auth_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authenticated user record not found'
            USING ERRCODE = '42501';
    END IF;

    v_phone_verified := (
        v_phone_confirmed_at IS NOT NULL
        OR NULLIF(pg_catalog.btrim(COALESCE(v_auth_phone, '')), '') IS NOT NULL
    );

    SELECT pu.id, pu.public_id, pu.account_status
    INTO v_platform_user_id, v_public_id, v_account_status
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    IF v_platform_user_id IS NULL THEN
        FOR v_attempt IN 1..16 LOOP
            v_bytes := extensions.gen_random_bytes(6);
            v_candidate := 'LEX-';
            FOR v_idx IN 0..5 LOOP
                v_candidate := v_candidate || pg_catalog.substr(
                    v_alphabet,
                    (pg_catalog.get_byte(v_bytes, v_idx) % 32) + 1,
                    1
                );
            END LOOP;

            INSERT INTO public.platform_users (auth_user_id, public_id)
            VALUES (v_auth_uid, v_candidate)
            ON CONFLICT (public_id) DO NOTHING
            RETURNING id, public_id, account_status
            INTO v_platform_user_id, v_public_id, v_account_status;

            IF v_platform_user_id IS NOT NULL THEN
                v_created_new := true;
                EXIT;
            END IF;
        END LOOP;

        IF v_platform_user_id IS NULL THEN
            RAISE EXCEPTION 'PROVISIONING_FAILED: Could not allocate unique public_id'
                USING ERRCODE = 'P0001';
        END IF;
    END IF;

    IF v_account_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account status is %', v_account_status
            USING ERRCODE = '42501';
    END IF;

    -- Create profile row idempotently without touching existing user profile data.
    INSERT INTO public.user_profiles (user_id, basic_verification_status)
    VALUES (
        v_platform_user_id,
        CASE WHEN v_phone_verified THEN 'phone_verified' ELSE 'unverified' END
    )
    ON CONFLICT (user_id) DO NOTHING;

    -- Record verified phone OTP proof idempotently without storing raw phone number.
    IF v_phone_verified THEN
        INSERT INTO public.verification_records (
            user_id,
            verification_type,
            status,
            provider,
            verified_at,
            metadata_jsonb
        )
        VALUES (
            v_platform_user_id,
            'phone_otp',
            'verified',
            'supabase_auth',
            COALESCE(v_phone_confirmed_at, pg_catalog.now()),
            pg_catalog.jsonb_build_object('source', 'auth.users')
        )
        ON CONFLICT (user_id, verification_type) WHERE status = 'verified' DO NOTHING;
    END IF;

    IF v_created_new THEN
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
            'user',
            'user.provisioned',
            'platform_users',
            v_platform_user_id,
            pg_catalog.jsonb_build_object(
                'phone_verified', v_phone_verified
            )
        );
    END IF;

    RETURN public._build_my_identity_payload(v_platform_user_id);
END;
$$;

REVOKE ALL ON FUNCTION public.provision_user() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.provision_user() TO authenticated;

-- ============================================================================
-- 4. Authenticated Profile Update RPC: public.update_my_profile(...)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.update_my_profile(
    p_display_name TEXT,
    p_preferred_city TEXT,
    p_preferred_language TEXT DEFAULT 'en',
    p_bio TEXT DEFAULT NULL,
    p_accept_terms BOOLEAN DEFAULT false,
    p_accept_privacy BOOLEAN DEFAULT false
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
    v_existing_terms_at TIMESTAMPTZ;
    v_existing_privacy_at TIMESTAMPTZ;
    v_terms_at TIMESTAMPTZ;
    v_privacy_at TIMESTAMPTZ;
    v_display_name TEXT;
    v_preferred_city TEXT;
    v_preferred_language TEXT;
    v_bio TEXT;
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
    WHERE pu.auth_user_id = v_auth_uid
    FOR UPDATE;

    IF v_platform_user_id IS NULL THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Call provision_user before updating profile'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_account_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account status is %', v_account_status
            USING ERRCODE = '42501';
    END IF;

    SELECT up.terms_accepted_at, up.privacy_accepted_at
    INTO v_existing_terms_at, v_existing_privacy_at
    FROM public.user_profiles AS up
    WHERE up.user_id = v_platform_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_PROVISIONED: Profile row missing for user'
            USING ERRCODE = 'P0002';
    END IF;

    -- Normalize & validate display_name (2..40 chars, no contact/URL leakage)
    v_display_name := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_display_name, ''), '\s+', ' ', 'g')
    );
    IF pg_catalog.char_length(v_display_name) < 2 OR pg_catalog.char_length(v_display_name) > 40 THEN
        RAISE EXCEPTION 'INVALID_DISPLAY_NAME: Display name must be between 2 and 40 characters'
            USING ERRCODE = '22023';
    END IF;
    IF v_display_name ~ v_phone_pattern
       OR v_display_name ~* v_url_pattern
       OR v_display_name ~ v_handle_pattern THEN
        RAISE EXCEPTION 'INVALID_DISPLAY_NAME: Display name cannot contain phone numbers, links, or handles'
            USING ERRCODE = '22023';
    END IF;

    -- Normalize & validate preferred_city (2..80 chars)
    v_preferred_city := pg_catalog.btrim(
        pg_catalog.regexp_replace(COALESCE(p_preferred_city, ''), '\s+', ' ', 'g')
    );
    IF pg_catalog.char_length(v_preferred_city) < 2 OR pg_catalog.char_length(v_preferred_city) > 80 THEN
        RAISE EXCEPTION 'INVALID_PREFERRED_CITY: Preferred city must be between 2 and 80 characters'
            USING ERRCODE = '22023';
    END IF;
    IF v_preferred_city ~ v_phone_pattern
       OR v_preferred_city ~* v_url_pattern
       OR v_preferred_city ~ v_handle_pattern THEN
        RAISE EXCEPTION 'INVALID_PREFERRED_CITY: Preferred city cannot contain phone numbers, links, or handles'
            USING ERRCODE = '22023';
    END IF;

    -- Validate allowlisted ISO-639-1 preferred_language
    v_preferred_language := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_preferred_language, 'en')));
    IF v_preferred_language NOT IN ('en', 'hi', 'ta', 'te', 'kn', 'ml', 'mr', 'bn', 'gu', 'pa') THEN
        RAISE EXCEPTION 'INVALID_PREFERRED_LANGUAGE: Unsupported language code'
            USING ERRCODE = '22023';
    END IF;

    -- Normalize & validate optional bio (<= 200 chars, no contact/URL leakage)
    v_bio := NULLIF(
        pg_catalog.btrim(pg_catalog.regexp_replace(COALESCE(p_bio, ''), '[[:cntrl:]]+', ' ', 'g')),
        ''
    );
    IF v_bio IS NOT NULL THEN
        IF pg_catalog.char_length(v_bio) > 200 THEN
            RAISE EXCEPTION 'INVALID_BIO: Bio cannot exceed 200 characters'
                USING ERRCODE = '22023';
        END IF;
        IF v_bio ~ v_phone_pattern
           OR v_bio ~* v_url_pattern
           OR v_bio ~ v_handle_pattern THEN
            RAISE EXCEPTION 'INVALID_BIO: Bio cannot contain phone numbers, links, or handles'
                USING ERRCODE = '22023';
        END IF;
    END IF;

    -- Terms and Privacy acceptance (immutable once recorded; required for completion)
    v_terms_at := COALESCE(
        v_existing_terms_at,
        CASE WHEN COALESCE(p_accept_terms, false) THEN pg_catalog.now() ELSE NULL END
    );
    v_privacy_at := COALESCE(
        v_existing_privacy_at,
        CASE WHEN COALESCE(p_accept_privacy, false) THEN pg_catalog.now() ELSE NULL END
    );

    IF v_terms_at IS NULL OR v_privacy_at IS NULL THEN
        RAISE EXCEPTION 'TERMS_ACCEPTANCE_REQUIRED: Both Terms of Use and Privacy Policy acceptance are required'
            USING ERRCODE = '22023';
    END IF;

    UPDATE public.user_profiles
    SET
        display_name = v_display_name,
        preferred_city = v_preferred_city,
        preferred_language = v_preferred_language,
        bio = v_bio,
        terms_accepted_at = v_terms_at,
        privacy_accepted_at = v_privacy_at,
        profile_completed = true
    WHERE user_id = v_platform_user_id;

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
        'profile.updated',
        'user_profiles',
        v_platform_user_id,
        pg_catalog.jsonb_build_object(
            'profile_completed', true,
            'preferred_language', v_preferred_language
        )
    );

    RETURN public._build_my_identity_payload(v_platform_user_id);
END;
$$;

REVOKE ALL ON FUNCTION public.update_my_profile(TEXT, TEXT, TEXT, TEXT, BOOLEAN, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_my_profile(TEXT, TEXT, TEXT, TEXT, BOOLEAN, BOOLEAN) TO authenticated;
