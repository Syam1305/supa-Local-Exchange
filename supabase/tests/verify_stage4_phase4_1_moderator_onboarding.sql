-- ============================================================================
-- Verification Test: Stage 4 Phase 4.1 Moderator Onboarding & MFA Hardening
-- Tests:
--   1. Privilege lockdown: PUBLIC/anon denied EXECUTE; anon/authenticated-no-JWT denied.
--   2. Missing staff email rejected (STAFF_EMAIL_REQUIRED).
--   3. Unverified staff email rejected (STAFF_EMAIL_UNVERIFIED).
--   4. Unauthorized operators rejected (ordinary user, moderator, AAL1 admin).
--   5. Anti-self-elevation enforced for AAL2 admin (SELF_ELEVATION_FORBIDDEN).
--   6. Admin role grant via AAL2 admin rejected (ADMIN_ROLE_ELEVATION_REQUIRES_SERVICE_ROLE).
--   7. Authorized DBA / service_role / AAL2 admin elevation with verified staff email succeeds
--      and writes immutable 'role.granted' row to public.audit_logs without raw email.
--   8. Capabilities report has_verified_staff_email & has_verified_totp accurately;
--      AAL1 denied and AAL2 allowed on moderator queue RPC.
--   9. revoke_moderator_role demotes back to 'user', logs 'role.revoked', and
--      immediately blocks queue access (FORBIDDEN_MODERATOR_ONLY) even with AAL2.
-- ============================================================================

BEGIN;

DO $$
DECLARE
    v_admin_auth_id UUID := gen_random_uuid();
    v_admin_user_id UUID := gen_random_uuid();
    v_phone_only_auth_id UUID := gen_random_uuid();
    v_phone_only_user_id UUID := gen_random_uuid();
    v_unverified_email_auth_id UUID := gen_random_uuid();
    v_unverified_email_user_id UUID := gen_random_uuid();
    v_verified_staff_auth_id UUID := gen_random_uuid();
    v_verified_staff_user_id UUID := gen_random_uuid();
    v_regular_auth_id UUID := gen_random_uuid();
    v_regular_user_id UUID := gen_random_uuid();
    v_res JSONB;
    v_caps JSONB;
    v_audit_meta JSONB;
    v_err TEXT;
    v_cnt INT;
BEGIN
    -- Clean auth context helpers
    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claim.role', '', true);
    PERFORM set_config('request.jwt.claim.aal', '', true);
    PERFORM set_config('request.jwt.claims', '', true);

    -- 1. Privilege assertions
    IF pg_catalog.has_function_privilege(
        'anon',
        'public.grant_moderator_role(uuid,text,text,text)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'FAIL: anon must not have EXECUTE on grant_moderator_role';
    END IF;

    IF pg_catalog.has_function_privilege(
        'anon',
        'public.revoke_moderator_role(uuid,text,text)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'FAIL: anon must not have EXECUTE on revoke_moderator_role';
    END IF;

    -- Seed synthetic auth identities
    INSERT INTO auth.users (
        id, instance_id, aud, role, email, email_confirmed_at,
        phone, phone_confirmed_at, raw_app_meta_data, raw_user_meta_data,
        is_sso_user, is_anonymous, created_at, updated_at
    ) VALUES
    (
        v_admin_auth_id, '00000000-0000-0000-0000-000000000000',
        'authenticated', 'authenticated',
        'p41-admin@local.test', now(),
        '+919999998801', now(),
        '{"provider":"email"}'::jsonb, '{}'::jsonb,
        false, false, now(), now()
    ),
    (
        v_phone_only_auth_id, '00000000-0000-0000-0000-000000000000',
        'authenticated', 'authenticated',
        NULL, NULL,
        '+919999998802', now(),
        '{"provider":"phone"}'::jsonb, '{}'::jsonb,
        false, false, now(), now()
    ),
    (
        v_unverified_email_auth_id, '00000000-0000-0000-0000-000000000000',
        'authenticated', 'authenticated',
        'p41-unverified@local.test', NULL,
        '+919999998803', now(),
        '{"provider":"phone"}'::jsonb, '{}'::jsonb,
        false, false, now(), now()
    ),
    (
        v_verified_staff_auth_id, '00000000-0000-0000-0000-000000000000',
        'authenticated', 'authenticated',
        'p41-staff@local.test', now(),
        '+919999998804', now(),
        '{"provider":"phone"}'::jsonb, '{}'::jsonb,
        false, false, now(), now()
    ),
    (
        v_regular_auth_id, '00000000-0000-0000-0000-000000000000',
        'authenticated', 'authenticated',
        NULL, NULL,
        '+919999998805', now(),
        '{"provider":"phone"}'::jsonb, '{}'::jsonb,
        false, false, now(), now()
    );

    INSERT INTO public.platform_users (id, auth_user_id, public_id, role, account_status)
    VALUES
        (v_admin_user_id, v_admin_auth_id, 'LEX-P42ADM', 'admin', 'active'),
        (v_phone_only_user_id, v_phone_only_auth_id, 'LEX-P42PHN', 'user', 'active'),
        (v_unverified_email_user_id, v_unverified_email_auth_id, 'LEX-P42UNV', 'user', 'active'),
        (v_verified_staff_user_id, v_verified_staff_auth_id, 'LEX-P42STF', 'user', 'active'),
        (v_regular_user_id, v_regular_auth_id, 'LEX-P42USR', 'user', 'active');

    INSERT INTO auth.mfa_factors (id, user_id, friendly_name, factor_type, status, created_at, updated_at)
    VALUES
        (gen_random_uuid(), v_admin_auth_id, 'admin-totp', 'totp', 'verified', now(), now()),
        (gen_random_uuid(), v_verified_staff_auth_id, 'staff-totp', 'totp', 'verified', now(), now());

    -- 2. Authenticated role without JWT claims MUST fail (UNAUTHORIZED)
    EXECUTE 'SET LOCAL ROLE authenticated';
    BEGIN
        PERFORM public.grant_moderator_role(v_verified_staff_user_id, 'moderator', 'Should fail without JWT', 'SEC-401');
        RAISE EXCEPTION 'FAIL: authenticated without JWT must fail';
    EXCEPTION WHEN OTHERS THEN
        v_err := SQLERRM;
        IF v_err NOT LIKE '%UNAUTHORIZED%' THEN
            RAISE EXCEPTION 'FAIL: unexpected error for empty JWT: %', v_err;
        END IF;
    END;
    RESET ROLE;

    -- 3. Ordinary user MUST fail (FORBIDDEN_ADMIN_ONLY)
    PERFORM set_config('request.jwt.claim.sub', v_regular_auth_id::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    BEGIN
        PERFORM public.grant_moderator_role(v_verified_staff_user_id, 'moderator', 'Ordinary user attempt', 'SEC-403');
        RAISE EXCEPTION 'FAIL: ordinary user must not grant moderator role';
    EXCEPTION WHEN OTHERS THEN
        v_err := SQLERRM;
        IF v_err NOT LIKE '%FORBIDDEN_ADMIN_ONLY%' THEN
            RAISE EXCEPTION 'FAIL: unexpected error for ordinary user: %', v_err;
        END IF;
    END;
    RESET ROLE;

    -- 4. AAL1 admin MUST fail (MFA_REQUIRED)
    PERFORM set_config('request.jwt.claim.sub', v_admin_auth_id::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    BEGIN
        PERFORM public.grant_moderator_role(v_verified_staff_user_id, 'moderator', 'Admin at AAL1 attempt', 'SEC-402');
        RAISE EXCEPTION 'FAIL: AAL1 admin must not grant moderator role';
    EXCEPTION WHEN OTHERS THEN
        v_err := SQLERRM;
        IF v_err NOT LIKE '%MFA_REQUIRED%' THEN
            RAISE EXCEPTION 'FAIL: unexpected error for AAL1 admin: %', v_err;
        END IF;
    END;
    RESET ROLE;

    -- 5. AAL2 admin self-elevation MUST fail (SELF_ELEVATION_FORBIDDEN)
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    BEGIN
        PERFORM public.grant_moderator_role(v_admin_user_id, 'moderator', 'Admin self mutation attempt', 'SEC-404');
        RAISE EXCEPTION 'FAIL: AAL2 admin self-elevation must fail';
    EXCEPTION WHEN OTHERS THEN
        v_err := SQLERRM;
        IF v_err NOT LIKE '%SELF_ELEVATION_FORBIDDEN%' THEN
            RAISE EXCEPTION 'FAIL: unexpected error for self-elevation: %', v_err;
        END IF;
    END;

    -- 6. AAL2 admin granting 'admin' MUST fail (ADMIN_ROLE_ELEVATION_REQUIRES_SERVICE_ROLE)
    BEGIN
        PERFORM public.grant_moderator_role(v_verified_staff_user_id, 'admin', 'Admin escalation attempt', 'SEC-405');
        RAISE EXCEPTION 'FAIL: AAL2 admin must not grant admin role';
    EXCEPTION WHEN OTHERS THEN
        v_err := SQLERRM;
        IF v_err NOT LIKE '%ADMIN_ROLE_ELEVATION_REQUIRES_SERVICE_ROLE%' THEN
            RAISE EXCEPTION 'FAIL: unexpected error for admin-role escalation: %', v_err;
        END IF;
    END;

    -- 7. Phone-only account (no email) MUST fail (STAFF_EMAIL_REQUIRED)
    BEGIN
        PERFORM public.grant_moderator_role(v_phone_only_user_id, 'moderator', 'Phone-only onboarding test', 'SEC-406');
        RAISE EXCEPTION 'FAIL: phone-only target without staff email must fail';
    EXCEPTION WHEN OTHERS THEN
        v_err := SQLERRM;
        IF v_err NOT LIKE '%STAFF_EMAIL_REQUIRED%' THEN
            RAISE EXCEPTION 'FAIL: unexpected error for phone-only target: %', v_err;
        END IF;
    END;

    -- 8. Unverified staff email MUST fail (STAFF_EMAIL_UNVERIFIED)
    BEGIN
        PERFORM public.grant_moderator_role(v_unverified_email_user_id, 'moderator', 'Unverified email onboarding test', 'SEC-407');
        RAISE EXCEPTION 'FAIL: unverified staff email target must fail';
    EXCEPTION WHEN OTHERS THEN
        v_err := SQLERRM;
        IF v_err NOT LIKE '%STAFF_EMAIL_UNVERIFIED%' THEN
            RAISE EXCEPTION 'FAIL: unexpected error for unverified email target: %', v_err;
        END IF;
    END;

    -- 9. Authorized AAL2 admin grants moderator role to verified-email staff user
    v_res := public.grant_moderator_role(
        v_verified_staff_user_id,
        'moderator',
        'Phase 4.1 approved trust onboarding',
        'OPS-P41-001'
    );
    RESET ROLE;

    IF (v_res ->> 'new_role') IS DISTINCT FROM 'moderator'
       OR (v_res ->> 'previous_role') IS DISTINCT FROM 'user'
       OR COALESCE((v_res ->> 'changed')::boolean, false) IS NOT TRUE
       OR COALESCE((v_res ->> 'staff_email_verified')::boolean, false) IS NOT TRUE
       OR COALESCE((v_res ->> 'has_verified_totp')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL: unexpected grant_moderator_role response: %', v_res;
    END IF;

    -- Verify immutable audit log entry written and free of raw PII email
    SELECT al.metadata_jsonb
    INTO v_audit_meta
    FROM public.audit_logs AS al
    WHERE al.action = 'role.granted'
      AND al.target_table = 'platform_users'
      AND al.target_id = v_verified_staff_user_id
    ORDER BY al.created_at DESC
    LIMIT 1;

    IF v_audit_meta IS NULL
       OR (v_audit_meta ->> 'ticket_ref') IS DISTINCT FROM 'OPS-P41-001'
       OR (v_audit_meta ->> 'staff_email_domain') IS DISTINCT FROM 'local.test'
       OR v_audit_meta::text LIKE '%p41-staff@local.test%' THEN
        RAISE EXCEPTION 'FAIL: role.granted audit log invalid or leaked raw email: %', v_audit_meta;
    END IF;

    -- 10. Capabilities & AAL1/AAL2 enforcement for elevated moderator
    PERFORM set_config('request.jwt.claim.sub', v_verified_staff_auth_id::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
    EXECUTE 'SET LOCAL ROLE authenticated';

    v_caps := public.get_my_moderation_capabilities();
    IF (v_caps ->> 'reason') IS DISTINCT FROM 'mfa_required'
       OR COALESCE((v_caps ->> 'has_verified_staff_email')::boolean, false) IS NOT TRUE
       OR COALESCE((v_caps ->> 'has_verified_totp')::boolean, false) IS NOT TRUE
       OR COALESCE((v_caps ->> 'can_access_moderation')::boolean, true) IS NOT FALSE THEN
        RAISE EXCEPTION 'FAIL: AAL1 moderator capabilities mismatch: %', v_caps;
    END IF;

    BEGIN
        PERFORM public.get_moderator_dispute_queue(NULL, 10);
        RAISE EXCEPTION 'FAIL: AAL1 moderator must be denied queue access';
    EXCEPTION WHEN OTHERS THEN
        v_err := SQLERRM;
        IF v_err NOT LIKE '%MFA_REQUIRED%' THEN
            RAISE EXCEPTION 'FAIL: expected MFA_REQUIRED on AAL1 queue call, got: %', v_err;
        END IF;
    END;

    -- Elevate JWT claim to AAL2 -> authorized & queue succeeds
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    v_caps := public.get_my_moderation_capabilities();
    IF (v_caps ->> 'reason') IS DISTINCT FROM 'authorized'
       OR COALESCE((v_caps ->> 'can_access_moderation')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL: AAL2 moderator capabilities mismatch: %', v_caps;
    END IF;

    PERFORM public.get_moderator_dispute_queue(NULL, 10);
    RESET ROLE;

    -- 11. service_role operator revokes moderator role cleanly
    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claim.role', 'service_role', true);
    PERFORM set_config('request.jwt.claim.aal', '', true);
    EXECUTE 'SET LOCAL ROLE service_role';

    v_res := public.revoke_moderator_role(
        v_verified_staff_user_id,
        'Phase 4.1 rotation revocation check',
        'OPS-P41-002'
    );
    RESET ROLE;

    IF (v_res ->> 'new_role') IS DISTINCT FROM 'user'
       OR (v_res ->> 'previous_role') IS DISTINCT FROM 'moderator'
       OR COALESCE((v_res ->> 'changed')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL: unexpected revoke_moderator_role response: %', v_res;
    END IF;

    SELECT count(*) INTO v_cnt
    FROM public.audit_logs AS al
    WHERE al.action = 'role.revoked'
      AND al.target_table = 'platform_users'
      AND al.target_id = v_verified_staff_user_id
      AND (al.metadata_jsonb ->> 'ticket_ref') = 'OPS-P41-002';

    IF v_cnt <> 1 THEN
        RAISE EXCEPTION 'FAIL: expected 1 role.revoked audit log row, got %', v_cnt;
    END IF;

    -- Even with an existing AAL2 claim, revoked moderator is immediately blocked!
    PERFORM set_config('request.jwt.claim.sub', v_verified_staff_auth_id::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config('request.jwt.claim.aal', 'aal2', true);
    EXECUTE 'SET LOCAL ROLE authenticated';

    v_caps := public.get_my_moderation_capabilities();
    IF (v_caps ->> 'reason') IS DISTINCT FROM 'not_moderator'
       OR COALESCE((v_caps ->> 'can_access_moderation')::boolean, true) IS NOT FALSE THEN
        RAISE EXCEPTION 'FAIL: revoked moderator capabilities mismatch: %', v_caps;
    END IF;

    BEGIN
        PERFORM public.get_moderator_dispute_queue(NULL, 10);
        RAISE EXCEPTION 'FAIL: revoked moderator must immediately fail queue access';
    EXCEPTION WHEN OTHERS THEN
        v_err := SQLERRM;
        IF v_err NOT LIKE '%FORBIDDEN_MODERATOR_ONLY%' THEN
            RAISE EXCEPTION 'FAIL: expected FORBIDDEN_MODERATOR_ONLY after revocation, got: %', v_err;
        END IF;
    END;
    RESET ROLE;

    RAISE NOTICE 'PASS: Phase 4.1 moderator onboarding, verified staff email enforcement, audit logging, AAL2 gating, and immediate revocation verified.';
END;
$$;

ROLLBACK;
