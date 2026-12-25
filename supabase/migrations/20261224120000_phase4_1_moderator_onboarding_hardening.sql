-- ============================================================================
-- LocalExchange Migration: Phase 4.1 Moderator Onboarding & MFA Hardening (CLS-01)
-- Date: 2026-12-24
-- Purpose:
--   1. Add audited, server-side-enforced moderator provisioning and revocation RPCs:
--      - public.grant_moderator_role(UUID, TEXT, TEXT, TEXT)
--      - public.revoke_moderator_role(UUID, TEXT, TEXT)
--      requiring authorized operator identity (postgres/supabase_admin/service_role,
--      or active AAL2 platform admin for 'moderator' operations only), valid
--      reason and ticket reference, anti-self-elevation, active account status,
--      and a trusted provider-verified staff email on auth.users
--      (email IS NOT NULL AND btrim(email) <> '' AND email_confirmed_at IS NOT NULL).
--   2. Extend public.get_my_moderation_capabilities() with additive boolean
--      metadata (has_verified_staff_email, has_verified_totp) sourced strictly
--      from auth.users and auth.mfa_factors while preserving all existing keys,
--      ordinary user Phone OTP flows, and AAL2 enforcement.
--   3. Lock down EXECUTE privileges on grant_moderator_role and
--      revoke_moderator_role (REVOKE FROM PUBLIC, anon; GRANT TO authenticated,
--      service_role) and verify SECURITY DEFINER search_path pinning.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Enforce server-side moderator/admin onboarding with verified staff email
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.grant_moderator_role(
    p_target_platform_user_id UUID,
    p_role TEXT DEFAULT 'moderator',
    p_reason TEXT DEFAULT NULL,
    p_ticket_ref TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_session_role TEXT := pg_catalog.lower(
        COALESCE(NULLIF(pg_catalog.current_setting('role', true), ''), 'none')
    );
    v_jwt_role TEXT := pg_catalog.lower(
        pg_catalog.btrim(
            COALESCE(
                NULLIF(pg_catalog.current_setting('request.jwt.claim.role', true), ''),
                NULLIF(
                    (
                        COALESCE(
                            NULLIF(pg_catalog.current_setting('request.jwt.claim', true), ''),
                            NULLIF(pg_catalog.current_setting('request.jwt.claims', true), '')
                        )::jsonb ->> 'role'
                    ),
                    ''
                )
            )
        )
    );
    v_is_service_or_dba BOOLEAN := false;
    v_operator_channel TEXT;
    v_actor_user_id UUID;
    v_actor_role TEXT;
    v_actor_status TEXT;
    v_target_role TEXT := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_role, '')));
    v_reason TEXT := pg_catalog.btrim(COALESCE(p_reason, ''));
    v_ticket_ref TEXT := pg_catalog.btrim(COALESCE(p_ticket_ref, ''));
    v_target_user_id UUID;
    v_target_auth_uid UUID;
    v_target_public_id TEXT;
    v_previous_role TEXT;
    v_target_status TEXT;
    v_target_email TEXT;
    v_target_email_confirmed_at TIMESTAMPTZ;
    v_target_banned_until TIMESTAMPTZ;
    v_target_deleted_at TIMESTAMPTZ;
    v_has_verified_totp BOOLEAN := false;
    v_email_domain TEXT;
    v_changed BOOLEAN := false;
BEGIN
    v_is_service_or_dba := (
        (v_jwt_role = 'service_role' OR v_session_role = 'service_role')
        OR (
            v_auth_uid IS NULL
            AND session_user IN ('postgres', 'supabase_admin')
            AND v_session_role IN ('none', 'postgres', 'supabase_admin')
            AND (v_jwt_role IS NULL OR v_jwt_role = 'service_role')
        )
    );

    IF v_is_service_or_dba THEN
        v_actor_user_id := NULL;
        v_actor_role := CASE
            WHEN v_jwt_role = 'service_role' OR v_session_role = 'service_role' THEN 'service_role'
            ELSE session_user::TEXT
        END;
        v_operator_channel := CASE
            WHEN v_jwt_role = 'service_role' OR v_session_role = 'service_role' THEN 'service_role'
            ELSE 'dba_sql'
        END;
    ELSE
        IF v_auth_uid IS NULL THEN
            RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
                USING ERRCODE = '42501';
        END IF;

        SELECT pu.id, pu.role, pu.account_status
        INTO v_actor_user_id, v_actor_role, v_actor_status
        FROM public.platform_users AS pu
        WHERE pu.auth_user_id = v_auth_uid;

        IF v_actor_user_id IS NULL OR v_actor_status <> 'active' OR v_actor_role <> 'admin' THEN
            RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Active platform admin or authorized operator required'
                USING ERRCODE = '42501';
        END IF;

        IF public._current_jwt_aal() IS DISTINCT FROM 'aal2' OR NOT public.is_admin_user() THEN
            RAISE EXCEPTION 'MFA_REQUIRED: Verified TOTP AAL2 session required for admin role provisioning'
                USING ERRCODE = '42501';
        END IF;

        v_operator_channel := 'authenticated_admin_aal2';
    END IF;

    IF p_target_platform_user_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_TARGET_USER: Target platform user ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF v_target_role NOT IN ('moderator', 'admin') THEN
        RAISE EXCEPTION 'INVALID_TARGET_ROLE: Target role must be moderator or admin'
            USING ERRCODE = '22023';
    END IF;

    IF NOT v_is_service_or_dba AND v_target_role = 'admin' THEN
        RAISE EXCEPTION 'ADMIN_ROLE_ELEVATION_REQUIRES_SERVICE_ROLE: Granting admin role requires DBA or service_role authority'
            USING ERRCODE = '42501';
    END IF;

    IF NOT v_is_service_or_dba AND v_actor_user_id = p_target_platform_user_id THEN
        RAISE EXCEPTION 'SELF_ELEVATION_FORBIDDEN: Operators cannot grant moderator roles to their own account'
            USING ERRCODE = '42501';
    END IF;

    IF pg_catalog.char_length(v_reason) < 5 OR pg_catalog.char_length(v_reason) > 200 THEN
        RAISE EXCEPTION 'INVALID_PROVISIONING_REASON: Reason must be between 5 and 200 characters'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_ticket_ref) < 3
       OR pg_catalog.char_length(v_ticket_ref) > 80
       OR v_ticket_ref !~ '^[A-Za-z0-9._:/-]+$' THEN
        RAISE EXCEPTION 'INVALID_TICKET_REFERENCE: Approval ticket reference must be 3-80 safe characters'
            USING ERRCODE = '22023';
    END IF;

    SELECT pu.id, pu.auth_user_id, pu.public_id, pu.role, pu.account_status
    INTO v_target_user_id, v_target_auth_uid, v_target_public_id, v_previous_role, v_target_status
    FROM public.platform_users AS pu
    WHERE pu.id = p_target_platform_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'TARGET_USER_NOT_FOUND: Target platform user does not exist'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_target_status <> 'active' THEN
        RAISE EXCEPTION 'TARGET_ACCOUNT_NOT_ACTIVE: Target account must be active before role elevation'
            USING ERRCODE = '42501';
    END IF;

    SELECT au.email, au.email_confirmed_at, au.banned_until, au.deleted_at
    INTO v_target_email, v_target_email_confirmed_at, v_target_banned_until, v_target_deleted_at
    FROM auth.users AS au
    WHERE au.id = v_target_auth_uid;

    IF NOT FOUND
       OR v_target_deleted_at IS NOT NULL
       OR (v_target_banned_until IS NOT NULL AND v_target_banned_until > pg_catalog.now()) THEN
        RAISE EXCEPTION 'TARGET_AUTH_USER_INVALID: Target auth identity is missing, deleted, or banned'
            USING ERRCODE = '42501';
    END IF;

    IF v_target_email IS NULL OR pg_catalog.btrim(v_target_email) = '' THEN
        RAISE EXCEPTION 'STAFF_EMAIL_REQUIRED: Target account must have a trusted provider staff email before role elevation'
            USING ERRCODE = '42501';
    END IF;

    IF v_target_email_confirmed_at IS NULL THEN
        RAISE EXCEPTION 'STAFF_EMAIL_UNVERIFIED: Target account staff email must be verified before role elevation'
            USING ERRCODE = '42501';
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM auth.mfa_factors AS mf
        WHERE mf.user_id = v_target_auth_uid
          AND mf.factor_type = 'totp'
          AND mf.status = 'verified'
    )
    INTO v_has_verified_totp;

    v_email_domain := pg_catalog.split_part(pg_catalog.lower(pg_catalog.btrim(v_target_email)), '@', 2);
    v_changed := (v_previous_role IS DISTINCT FROM v_target_role);

    IF v_changed THEN
        UPDATE public.platform_users
        SET role = v_target_role
        WHERE id = v_target_user_id;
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
        v_actor_user_id,
        v_actor_role,
        'role.granted',
        'platform_users',
        v_target_user_id,
        pg_catalog.jsonb_build_object(
            'target_public_id', v_target_public_id,
            'previous_role', v_previous_role,
            'new_role', v_target_role,
            'changed', v_changed,
            'reason', v_reason,
            'ticket_ref', v_ticket_ref,
            'staff_email_verified', true,
            'staff_email_domain', v_email_domain,
            'has_verified_totp', v_has_verified_totp,
            'operator_channel', v_operator_channel
        )
    );

    RETURN pg_catalog.jsonb_build_object(
        'target_public_id', v_target_public_id,
        'previous_role', v_previous_role,
        'new_role', v_target_role,
        'changed', v_changed,
        'staff_email_verified', true,
        'has_verified_totp', v_has_verified_totp,
        'ticket_ref', v_ticket_ref,
        'requires_totp_aal2_for_access', true
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 2. Audited moderator/admin role revocation
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.revoke_moderator_role(
    p_target_platform_user_id UUID,
    p_reason TEXT DEFAULT NULL,
    p_ticket_ref TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_session_role TEXT := pg_catalog.lower(
        COALESCE(NULLIF(pg_catalog.current_setting('role', true), ''), 'none')
    );
    v_jwt_role TEXT := pg_catalog.lower(
        pg_catalog.btrim(
            COALESCE(
                NULLIF(pg_catalog.current_setting('request.jwt.claim.role', true), ''),
                NULLIF(
                    (
                        COALESCE(
                            NULLIF(pg_catalog.current_setting('request.jwt.claim', true), ''),
                            NULLIF(pg_catalog.current_setting('request.jwt.claims', true), '')
                        )::jsonb ->> 'role'
                    ),
                    ''
                )
            )
        )
    );
    v_is_service_or_dba BOOLEAN := false;
    v_operator_channel TEXT;
    v_actor_user_id UUID;
    v_actor_role TEXT;
    v_actor_status TEXT;
    v_reason TEXT := pg_catalog.btrim(COALESCE(p_reason, ''));
    v_ticket_ref TEXT := pg_catalog.btrim(COALESCE(p_ticket_ref, ''));
    v_target_user_id UUID;
    v_target_public_id TEXT;
    v_previous_role TEXT;
    v_changed BOOLEAN := false;
BEGIN
    v_is_service_or_dba := (
        (v_jwt_role = 'service_role' OR v_session_role = 'service_role')
        OR (
            v_auth_uid IS NULL
            AND session_user IN ('postgres', 'supabase_admin')
            AND v_session_role IN ('none', 'postgres', 'supabase_admin')
            AND (v_jwt_role IS NULL OR v_jwt_role = 'service_role')
        )
    );

    IF v_is_service_or_dba THEN
        v_actor_user_id := NULL;
        v_actor_role := CASE
            WHEN v_jwt_role = 'service_role' OR v_session_role = 'service_role' THEN 'service_role'
            ELSE session_user::TEXT
        END;
        v_operator_channel := CASE
            WHEN v_jwt_role = 'service_role' OR v_session_role = 'service_role' THEN 'service_role'
            ELSE 'dba_sql'
        END;
    ELSE
        IF v_auth_uid IS NULL THEN
            RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
                USING ERRCODE = '42501';
        END IF;

        SELECT pu.id, pu.role, pu.account_status
        INTO v_actor_user_id, v_actor_role, v_actor_status
        FROM public.platform_users AS pu
        WHERE pu.auth_user_id = v_auth_uid;

        IF v_actor_user_id IS NULL OR v_actor_status <> 'active' OR v_actor_role <> 'admin' THEN
            RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Active platform admin or authorized operator required'
                USING ERRCODE = '42501';
        END IF;

        IF public._current_jwt_aal() IS DISTINCT FROM 'aal2' OR NOT public.is_admin_user() THEN
            RAISE EXCEPTION 'MFA_REQUIRED: Verified TOTP AAL2 session required for role revocation'
                USING ERRCODE = '42501';
        END IF;

        v_operator_channel := 'authenticated_admin_aal2';
    END IF;

    IF p_target_platform_user_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_TARGET_USER: Target platform user ID is required'
            USING ERRCODE = '22023';
    END IF;

    IF NOT v_is_service_or_dba AND v_actor_user_id = p_target_platform_user_id THEN
        RAISE EXCEPTION 'SELF_REVOCATION_FORBIDDEN: Operators cannot revoke their own role via self-service RPC'
            USING ERRCODE = '42501';
    END IF;

    IF pg_catalog.char_length(v_reason) < 5 OR pg_catalog.char_length(v_reason) > 200 THEN
        RAISE EXCEPTION 'INVALID_REVOCATION_REASON: Reason must be between 5 and 200 characters'
            USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.char_length(v_ticket_ref) < 3
       OR pg_catalog.char_length(v_ticket_ref) > 80
       OR v_ticket_ref !~ '^[A-Za-z0-9._:/-]+$' THEN
        RAISE EXCEPTION 'INVALID_TICKET_REFERENCE: Approval ticket reference must be 3-80 safe characters'
            USING ERRCODE = '22023';
    END IF;

    SELECT pu.id, pu.public_id, pu.role
    INTO v_target_user_id, v_target_public_id, v_previous_role
    FROM public.platform_users AS pu
    WHERE pu.id = p_target_platform_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'TARGET_USER_NOT_FOUND: Target platform user does not exist'
            USING ERRCODE = 'P0002';
    END IF;

    IF NOT v_is_service_or_dba AND v_previous_role = 'admin' THEN
        RAISE EXCEPTION 'ADMIN_ROLE_REVOCATION_REQUIRES_SERVICE_ROLE: Revoking admin role requires DBA or service_role authority'
            USING ERRCODE = '42501';
    END IF;

    v_changed := (v_previous_role IS DISTINCT FROM 'user');

    IF v_changed THEN
        UPDATE public.platform_users
        SET role = 'user'
        WHERE id = v_target_user_id;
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
        v_actor_user_id,
        v_actor_role,
        'role.revoked',
        'platform_users',
        v_target_user_id,
        pg_catalog.jsonb_build_object(
            'target_public_id', v_target_public_id,
            'previous_role', v_previous_role,
            'new_role', 'user',
            'changed', v_changed,
            'reason', v_reason,
            'ticket_ref', v_ticket_ref,
            'operator_channel', v_operator_channel,
            'session_invalidation_recommended', true
        )
    );

    RETURN pg_catalog.jsonb_build_object(
        'target_public_id', v_target_public_id,
        'previous_role', v_previous_role,
        'new_role', 'user',
        'changed', v_changed,
        'ticket_ref', v_ticket_ref,
        'session_invalidation_recommended', true
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. Additive staff-email and TOTP enrollment status in moderation capabilities
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_my_moderation_capabilities()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_id UUID;
    v_account_status TEXT;
    v_role TEXT;
    v_aal TEXT := public._current_jwt_aal();
    v_aal_verified BOOLEAN := (v_aal = 'aal2');
    v_has_verified_staff_email BOOLEAN := false;
    v_has_verified_totp BOOLEAN := false;
    v_is_active BOOLEAN := false;
    v_is_priv_role BOOLEAN := false;
    v_can_moderate BOOLEAN := false;
    v_is_admin BOOLEAN := false;
    v_reason TEXT;
BEGIN
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    SELECT pu.id, pu.account_status, pu.role
    INTO v_caller_id, v_account_status, v_role
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = v_auth_uid;

    SELECT (
        au.email IS NOT NULL
        AND pg_catalog.btrim(au.email) <> ''
        AND au.email_confirmed_at IS NOT NULL
        AND au.deleted_at IS NULL
    )
    INTO v_has_verified_staff_email
    FROM auth.users AS au
    WHERE au.id = v_auth_uid;

    v_has_verified_staff_email := COALESCE(v_has_verified_staff_email, false);

    SELECT EXISTS (
        SELECT 1
        FROM auth.mfa_factors AS mf
        WHERE mf.user_id = v_auth_uid
          AND mf.factor_type = 'totp'
          AND mf.status = 'verified'
    )
    INTO v_has_verified_totp;

    v_is_active := (v_caller_id IS NOT NULL AND v_account_status = 'active');
    v_is_priv_role := (v_caller_id IS NOT NULL AND v_role IN ('moderator', 'admin'));
    v_can_moderate := (
        v_is_active
        AND v_is_priv_role
        AND v_aal_verified
        AND public.is_moderator_or_admin()
    );
    v_is_admin := (
        v_can_moderate
        AND v_role = 'admin'
        AND public.is_admin_user()
    );

    v_reason := CASE
        WHEN v_caller_id IS NULL THEN 'not_provisioned'
        WHEN v_account_status <> 'active' THEN 'account_inactive'
        WHEN v_role NOT IN ('moderator', 'admin') THEN 'not_moderator'
        WHEN NOT v_aal_verified THEN 'mfa_required'
        WHEN NOT v_can_moderate THEN 'denied'
        ELSE 'authorized'
    END;

    RETURN pg_catalog.jsonb_build_object(
        'is_authenticated', true,
        'is_provisioned', (v_caller_id IS NOT NULL),
        'is_active', v_is_active,
        'account_status', COALESCE(v_account_status, 'unprovisioned'),
        'role', COALESCE(v_role, 'user'),
        'is_privileged_role', v_is_priv_role,
        'is_admin', v_is_admin,
        'aal_verified', v_aal_verified,
        'has_verified_staff_email', v_has_verified_staff_email,
        'has_verified_totp', v_has_verified_totp,
        'can_access_moderation', v_can_moderate,
        'can_claim_disputes', v_can_moderate,
        'can_resolve_disputes', v_can_moderate,
        'can_view_all_assigned', v_is_admin,
        'reason', v_reason
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 4. Least-privilege EXECUTE grants
-- ----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.grant_moderator_role(UUID, TEXT, TEXT, TEXT)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.grant_moderator_role(UUID, TEXT, TEXT, TEXT)
    TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.revoke_moderator_role(UUID, TEXT, TEXT)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.revoke_moderator_role(UUID, TEXT, TEXT)
    TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_my_moderation_capabilities()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_moderation_capabilities()
    TO authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 5. Migration postcondition assertions
-- ----------------------------------------------------------------------------
DO $$
BEGIN
    IF pg_catalog.has_function_privilege(
        'anon',
        'public.grant_moderator_role(uuid,text,text,text)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: anon must not have EXECUTE on public.grant_moderator_role';
    END IF;

    IF pg_catalog.has_function_privilege(
        'anon',
        'public.revoke_moderator_role(uuid,text,text)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: anon must not have EXECUTE on public.revoke_moderator_role';
    END IF;

    IF NOT pg_catalog.has_function_privilege(
        'service_role',
        'public.grant_moderator_role(uuid,text,text,text)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: service_role missing EXECUTE on public.grant_moderator_role';
    END IF;

    IF NOT pg_catalog.has_function_privilege(
        'service_role',
        'public.revoke_moderator_role(uuid,text,text)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: service_role missing EXECUTE on public.revoke_moderator_role';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_proc AS p
        JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.proname IN (
              'grant_moderator_role',
              'revoke_moderator_role',
              'get_my_moderation_capabilities'
          )
          AND (
              NOT p.prosecdef
              OR p.proconfig IS NULL
              OR NOT ('search_path=pg_catalog, public, extensions' = ANY (p.proconfig))
          )
    ) THEN
        RAISE EXCEPTION 'POSTCONDITION_FAILED: Phase 4.1 RPC missing SECURITY DEFINER or pinned search_path';
    END IF;
END;
$$;
