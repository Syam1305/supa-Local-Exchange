-- ============================================================================
-- LocalExchange — CLS-04 Phase 4A Corrective Migration
-- Migration: 20261226132352_phase4_4_provision_user_phone_verification_hardening.sql
--
-- Purpose:
--   Harden `public.provision_user()` against treating unconfirmed auth.users
--   phone values (`phone_confirmed_at IS NULL`) as verified, while remaining
--   100% compatible with Phase 4.2 deletion lifecycle states and upgrading
--   previously `'unverified'` profiles safely if a user later confirms OTP.
--
-- Security Guarantees Preserved:
--   - `phone_confirmed_at IS NOT NULL` AND non-empty `phone` -> verified.
--   - `phone_confirmed_at IS NULL` -> remains `'unverified'`, no verification
--     record fabricated.
--   - Missing or blank phone -> `'unverified'`, no verification record fabricated.
--   - Existing `'phone_verified'` or `'id_verified'` profiles are NEVER
--     downgraded even if re-invoked when `v_phone_verified` is false.
--   - Previously `'unverified'` profiles promote to `'phone_verified'` cleanly
--     once `auth.users.phone_confirmed_at` becomes non-null.
--   - Preserves `ACCOUNT_DELETED`, `ACCOUNT_PENDING_DELETION`, and
--     `ACCOUNT_SUSPENDED` gates from Migration #37 (`20261224140000`).
-- ============================================================================

DO $$
BEGIN
    IF to_regclass('public.platform_users') IS NULL
       OR to_regclass('public.user_profiles') IS NULL
       OR to_regclass('public.verification_records') IS NULL
       OR to_regclass('public.account_deletion_requests') IS NULL
       OR to_regprocedure('public._build_my_identity_payload(uuid)') IS NULL THEN
        RAISE EXCEPTION 'PRECONDITION_FAILED: Required Phase 4.2 identity objects must exist before applying provision_user hardening';
    END IF;
END;
$$;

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

    -- Strict check: require BOTH non-null phone_confirmed_at AND non-blank phone.
    v_phone_verified := (
        v_phone_confirmed_at IS NOT NULL
        AND NULLIF(pg_catalog.btrim(COALESCE(v_auth_phone, '')), '') IS NOT NULL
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

    IF v_account_status = 'deleted' THEN
        RAISE EXCEPTION 'ACCOUNT_DELETED: This account has been deleted and anonymized'
            USING ERRCODE = '42501';
    END IF;

    IF v_account_status = 'pending_deletion' THEN
        RAISE EXCEPTION 'ACCOUNT_PENDING_DELETION: Account deletion is pending retention review'
            USING ERRCODE = '42501';
    END IF;

    IF v_account_status <> 'active' THEN
        RAISE EXCEPTION 'ACCOUNT_SUSPENDED: Account status is %', v_account_status
            USING ERRCODE = '42501';
    END IF;

    -- Idempotent profile provisioning: promote 'unverified' -> 'phone_verified'
    -- once phone_confirmed_at is present, while never downgrading existing
    -- verified profiles ('phone_verified' / 'id_verified').
    INSERT INTO public.user_profiles (user_id, basic_verification_status)
    VALUES (
        v_platform_user_id,
        CASE WHEN v_phone_verified THEN 'phone_verified' ELSE 'unverified' END
    )
    ON CONFLICT (user_id) DO UPDATE
        SET basic_verification_status = 'phone_verified'
        WHERE public.user_profiles.basic_verification_status = 'unverified'
          AND EXCLUDED.basic_verification_status = 'phone_verified';

    -- Record verified phone OTP proof ONLY when confirmed, preserving true timestamp.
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
            v_phone_confirmed_at,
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

REVOKE ALL ON FUNCTION public.provision_user()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.provision_user()
    TO authenticated;

-- Post-condition verification
DO $$
DECLARE
    v_prosecdef BOOLEAN;
    v_proconfig TEXT[];
    v_src TEXT;
BEGIN
    SELECT p.prosecdef, p.proconfig, pg_catalog.pg_get_functiondef(p.oid)
    INTO v_prosecdef, v_proconfig, v_src
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = 'public.provision_user()'::regprocedure;

    IF NOT COALESCE(v_prosecdef, false)
       OR v_proconfig IS NULL
       OR NOT EXISTS (
           SELECT 1
           FROM unnest(v_proconfig) AS cfg
           WHERE cfg LIKE 'search_path=%'
       ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: public.provision_user() must be SECURITY DEFINER with pinned search_path';
    END IF;

    IF pg_catalog.has_function_privilege('public', 'public.provision_user()', 'EXECUTE')
       OR pg_catalog.has_function_privilege('anon', 'public.provision_user()', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('authenticated', 'public.provision_user()', 'EXECUTE') THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Invalid EXECUTE grants on public.provision_user()';
    END IF;

    IF v_src !~ 'v_phone_confirmed_at IS NOT NULL\s+AND NULLIF' THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: public.provision_user() missing strict AND phone confirmation guard';
    END IF;
END;
$$;
