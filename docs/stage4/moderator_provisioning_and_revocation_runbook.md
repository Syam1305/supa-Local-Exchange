# LocalExchange — Moderator Provisioning & Revocation Runbook

**Status:** Approved Operating Procedure Design (**NOT EXECUTED — Zero Cloud Moderator Accounts Provisioned**)
**Target Environments:** Cloud Production / Staging (`odfnltinkpjwsafvjbon`) & Controlled Local Stacks
**Security Invariants:** Never put `service_role` keys in Flutter. Never store privileged credentials in Git. Never create a public moderator sign-up or client self-promotion path.

---

## 1. Eligibility & Approval Gates

- **Dedicated Operator Accounts Only:** Moderators and administrators MUST use dedicated operational identities that **never** create liquidity intents, send match requests, or participate in peer exchanges. Reusing an active consumer trading account is prohibited.
- **Approval Gate (`OWNER APPROVAL REQUIRED`):** Every role elevation (`moderator` or `admin`) and emergency reinstatement requires written project-owner sign-off tied to a change ticket / security log before any database or Auth operation runs.
- **No Unattended Execution:** Do **not** run any provisioning script automatically in CI or app startup.

---

## 2. Out-of-Band Identity Verification

1. Verify the operator's real-world authorization and operational need outside LocalExchange.
2. Confirm two-factor hardware/authenticator availability (TOTP authenticator app supporting RFC 6238) prior to account creation.
3. Confirm the operator acknowledges LocalExchange privacy rules: zero access to participant phone numbers, UPI IDs, `auth_user_id`, or unrelated exact coordinates, and strict prohibition against resolving self-involved disputes.

---

## 3. Trusted Supabase Auth Account Creation (`OWNER APPROVAL REQUIRED`)

1. Sign in to the Supabase Dashboard (`odfnltinkpjwsafvjbon`) -> **Authentication -> Users** (or execute an offline admin operator command prompting interactively for secrets without persisting them).
2. Create the dedicated operator user (`<operator_identifier>`) via trusted admin Auth privileges.
   - **Prohibited:** Using any public client registration endpoint, `raw_user_meta_data` role claims, or `service_role` inside client builds (`EnvConfig` blocks `service_role` in Flutter).
3. Verify `auth.users.id` (`<auth_uid>`) matches the newly created operator identity and record no secrets in logs or documentation.

---

## 4. MFA Enrollment & `aal2` Verification (`MANDATORY BEFORE ROLE GRANT`)

Per M1/M2 database hardening (`is_moderator_or_admin()`, `claim_exchange_dispute()`, `resolve_exchange_dispute()`, `get_moderator_dispute_queue()`, `get_moderator_dispute_detail()`), all privileged operations fail closed (`42501 MFA_REQUIRED`) unless the JWT carries `aal = 'aal2'`:

1. Operator signs into the dedicated moderator session (`aal1`) and immediately enrolls a verified TOTP factor (`auth.mfa.enroll` + `challengeAndVerify`).
2. Verify in Supabase Auth (`auth.mfa_factors`) that `status = 'verified'` and `factor_type = 'totp'` exists for `<auth_uid>`.
3. Provision the base `public.platform_users` record with default `role = 'user'` via `provision_user()` (or controlled SQL bind) **prior** to role elevation.

---

## 5. Controlled Role Assignment (`OWNER APPROVAL REQUIRED`)

Execute inside an explicit audited SQL transaction using privileged DB access (`postgres` / Supabase SQL Editor after owner sign-off):

```sql
BEGIN;

-- Pre-check: verify TOTP MFA is verified on auth.users before elevation
DO $$
DECLARE
    v_target_auth_uid UUID := '<OPERATOR_AUTH_USER_ID>';
    v_platform_user_id UUID;
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM auth.mfa_factors
        WHERE user_id = v_target_auth_uid
          AND status = 'verified'
    ) THEN
        RAISE EXCEPTION 'MFA enrollment must be verified before moderator promotion';
    END IF;

    UPDATE public.platform_users
    SET role = 'moderator', -- or 'admin' under stricter dual-approval
        account_status = 'active',
        suspension_reason = NULL,
        suspended_until = NULL
    WHERE auth_user_id = v_target_auth_uid
      AND account_status = 'active'
    RETURNING id INTO v_platform_user_id;

    IF v_platform_user_id IS NULL THEN
        RAISE EXCEPTION 'Active provisioned platform_users row not found for %', v_target_auth_uid;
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
        NULL,
        'system_admin',
        'role.granted',
        'platform_users',
        v_platform_user_id,
        pg_catalog.jsonb_build_object(
            'granted_role', 'moderator',
            'ticket_ref', '<CHANGE_TICKET_ID>'
        )
    );
END;
$$;

COMMIT;
```

---

## 6. Moderator Activation & Access Verification (`aal2`)

1. Operator signs out and signs back in with OTP/password **and** TOTP MFA challenge so the active Supabase JWT carries `aal = 'aal2'`.
2. Verify read-only capabilities via `public.get_my_moderation_capabilities()` -> confirm:
   - `can_access_moderation = true`
   - `aal_verified = true`
   - `reason = 'authorized'`
3. Verify an `aal1` session (pre-MFA challenge) returns `can_access_moderation = false`, `reason = 'mfa_required'`, and is rejected (`42501`) by `get_moderator_dispute_queue()` and `claim_exchange_dispute()`.

---

## 7. Role Revocation (`OWNER APPROVAL REQUIRED`)

To demote a moderator cleanly while preserving immutable audit history:

```sql
BEGIN;

WITH target AS (
    UPDATE public.platform_users
    SET role = 'user'
    WHERE id = '<PLATFORM_USER_ID>'
      AND role IN ('moderator', 'admin')
    RETURNING id, role
)
INSERT INTO public.audit_logs (
    actor_user_id, actor_role, action, target_table, target_id, metadata_jsonb
)
SELECT
    NULL,
    'system_admin',
    'role.revoked',
    'platform_users',
    id,
    pg_catalog.jsonb_build_object('new_role', role, 'ticket_ref', '<CHANGE_TICKET_ID>')
FROM target;

COMMIT;
```

Because `is_moderator_or_admin()` re-evaluates `platform_users.role` on every RPC/RLS call, subsequent privileged requests immediately fail with `FORBIDDEN_MODERATOR_ONLY` (`42501`).

---

## 8. Suspension, Offboarding & Deletion Handling

- **Never hard-delete `platform_users` rows with audit history:** `audit_logs.actor_user_id` (`ON DELETE SET NULL`) conflicts with M1 `trg_audit_logs_immutable_row`, and financial/moderation accountability requires immutable retention.
- Always soft-deactivate by setting `role = 'user'` **and** `account_status = 'suspended'` (temporary) or `'banned'` / `'deleted'` (permanent), logged in `audit_logs`.
- Check for any in-flight disputes held in `status = 'under_review'` with `assigned_moderator_id = <PLATFORM_USER_ID>`; transfer via explicit admin SQL/runbook with audit entry `dispute.reassigned` rather than leaving cases stranded.

---

## 9. Session & Token Revocation

PostgreSQL immediately blocks revoked/suspended moderators on RPC calls, **and** Auth sessions MUST also be terminated immediately so refresh tokens cannot mint new JWTs:

1. Invoke Supabase Auth Admin global sign-out for `<auth_uid>` (`auth.admin.signOut(uid, 'global')` or `DELETE FROM auth.refresh_tokens` / session termination via Supabase Dashboard -> Users -> Sign out).
2. On offboarding or suspected compromise, set `auth.users.banned_until = 'infinity'` (or delete MFA factors and rotate credentials) via Supabase Dashboard / Admin API.

---

## 10. Audit Trail Requirements

- Every grant (`role.granted`), revocation (`role.revoked`), suspension (`account.suspended`), claim (`dispute.claimed`), and resolution (`dispute.resolved_completed` / `dispute.resolved_cancelled`) MUST emit an append-only row in `public.audit_logs`.
- `trg_audit_logs_immutable_row` and `trg_audit_logs_immutable_truncate` remain enabled at all times.
- Audit metadata records only non-PII IDs (`platform_users.id`, `disputes.id`, ticket ID) — never phone numbers, tokens, OTPs, or `auth_user_id` strings.

---

## 11. Emergency Moderator Access Removal (Incident Response)

If moderator credential compromise or abuse is suspected:

1. **Immediate DB Freeze (Single Transaction):** Execute `UPDATE public.platform_users SET role = 'user', account_status = 'suspended', suspension_reason = 'emergency_security_revocation' WHERE id = '<PLATFORM_USER_ID>';` + insert `audit_logs` (`action = 'role.emergency_revoked'`).
2. **Immediate Auth Termination:** Ban `<auth_uid>` in Supabase Dashboard (`Authentication -> Users -> Ban user`) and revoke all active sessions/refresh tokens.
3. **Incident Review:** Inspect `audit_logs` for actions taken by `<PLATFORM_USER_ID>` over the suspect window (`idx_audit_logs_actor_created`) and verify all resolved disputes / intent balances.

---

## 12. Separation of Duties & Self-Promotion Prevention

- **Client Lockout:** `authenticated`, `anon`, and `PUBLIC` have zero `INSERT/UPDATE/DELETE/TRUNCATE/MAINTAIN` privileges on `platform_users`. `provision_user()` hardcodes `'user'`.
- **Database Guardrails:** `claim_exchange_dispute()`, `resolve_exchange_dispute()`, `get_moderator_dispute_queue()`, and `get_moderator_dispute_detail()` all forbid any moderator from reading, claiming, or resolving disputes where they are the opener or a counterparty.
- **No Unapproved Changes:** Do not run any commands from Sections 3, 5, 7, 8, or 11 against Cloud without explicit project-owner approval.
