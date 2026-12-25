# LocalExchange — Moderator Provisioning, TOTP MFA & Revocation Runbook

**Document Owner:** LocalExchange Security & Platform Engineering  
**Last Updated:** 2026-12-24 (Phase 4.1 Hardening — `CLS-01` Closed)  
**Authoritative Enforcement:** Database migration `20261224120000_phase4_1_moderator_onboarding_hardening.sql`

---

## 1. Security Model & Identity Policy

1. **Ordinary Users Stay Phone-OTP Only:** Normal peer-to-peer participants authenticate via Supabase Phone OTP and never require an email address or TOTP factor. Direct client writes to `public.platform_users` remain revoked.
2. **Staff Email Prerequisite Before Elevation:** No account may be elevated to `moderator` or `admin` unless `auth.users` already contains a trusted, provider-verified staff email (`email IS NOT NULL AND btrim(email) <> '' AND email_confirmed_at IS NOT NULL`) and the account is active (not banned or deleted). Client-supplied email strings are never trusted.
3. **GoTrue v2.199.0 TOTP Compatibility:** GoTrue v2.199.0 derives TOTP `AccountName` from `auth.users.email` (failing with `HTTP 500: Error generating QR Code` / `AccountName must be set` for phone-only accounts). Binding a provider-verified staff email satisfies both the server-side security policy (`STAFF_EMAIL_REQUIRED` / `STAFF_EMAIL_UNVERIFIED`) and GoTrue TOTP enrollment while preserving Phone OTP sign-in for mobile app sessions when a verified phone number is attached.
4. **Strict Separation of Authority:**
   - Elevating `moderator`: Requires `service_role`, DBA (`postgres` / `supabase_admin`), OR an active AAL2 platform `admin` (targeting another user only — self-elevation is blocked by `SELF_ELEVATION_FORBIDDEN`).
   - Elevating `admin`: Requires `service_role` or DBA authority only (`ADMIN_ROLE_ELEVATION_REQUIRES_SERVICE_ROLE`).
5. **Mandatory AAL2 Before Queue Access:** Being granted `role = 'moderator'` alone does not unlock moderation RPCs or dispute queues. At `aal1`, `get_my_moderation_capabilities()` returns `reason = 'mfa_required'`, Flutter renders `ModeratorMfaGateView`, and backend RPCs reject with `MFA_REQUIRED` (`42501`).

---

## 2. Pre-Onboarding Checklist

Confirm all prerequisites before calling `public.grant_moderator_role`:

- [ ] Target staff identity exists in `auth.users` with a verified organizational staff email (`email IS NOT NULL` and `email_confirmed_at IS NOT NULL`, verified via the trusted auth provider — never unverified or arbitrary personal aliases).
- [ ] For Flutter mobile sign-in alongside verified staff email, target staff account also has a verified phone factor enabled via Supabase Auth.
- [ ] Target row exists in `public.platform_users` with `account_status = 'active'` and is identified by its internal `platform_users.id` UUID resolved server-side (and public `LEX-XXXXXX` ID verified against the ticket).
- [ ] Approved change/access ticket (`p_ticket_ref`, 3–80 safe characters `[A-Za-z0-9._:/-]+`) and business justification (`p_reason`, 5–200 characters) are recorded.
- [ ] Operating engineer is executing from an authorized channel (`service_role`, DBA console, or AAL2-verified `admin` for `'moderator'` grants).

---

## 3. Procedure: Onboard & Elevate a Moderator

### Step 1 — Bind & Verify Staff Email via Trusted Auth Admin Channel
Provision or confirm the staff member's institutional email via the Supabase Auth Admin API or Dashboard Admin UI so `auth.users.email_confirmed_at` is populated by GoTrue (never insert arbitrary unverified emails via client input).

### Step 2 — Invoke `public.grant_moderator_role`
Never execute raw `UPDATE public.platform_users SET role = ...` SQL in operations. Call the audited RPC instead:

```sql
SELECT public.grant_moderator_role(
  p_target_platform_user_id := '<target-platform-user-uuid>'::uuid,
  p_role                    := 'moderator',
  p_reason                  := 'Approved Trust & Safety shift onboarding',
  p_ticket_ref              := 'SEC-OPS-1042'
);
```

Or via `service_role` / AAL2-`admin` PostgREST RPC (`POST /rest/v1/rpc/grant_moderator_role`):
- Enforced errors on precondition failure:
  - `STAFF_EMAIL_REQUIRED` (`42501`) — target `auth.users.email` is missing/blank.
  - `STAFF_EMAIL_UNVERIFIED` (`42501`) — target `auth.users.email_confirmed_at` is `NULL`.
  - `SELF_ELEVATION_FORBIDDEN` (`42501`) — authenticated admin targeted own `platform_users.id`.
  - `TARGET_ACCOUNT_NOT_ACTIVE` (`42501`) — account suspended/banned/deleted.
- On success, `public.audit_logs` records an immutable `'role.granted'` row containing `target_public_id`, `previous_role`, `new_role`, `reason`, `ticket_ref`, `staff_email_verified`, `staff_email_domain`, `has_verified_totp`, and `operator_channel` (no raw PII email address is stored in metadata).

### Step 3 — Mandatory TOTP Factor Enrollment & AAL2 Step-Up
1. Staff member signs in -> calls GoTrue TOTP enrollment (`POST /auth/v1/factors`, `factor_type: 'totp'`), scans the QR / configures authenticator app, and completes initial challenge/verify to activate the `verified` factor (`auth.mfa_factors`).
2. Whenever launching **Moderator Workspace** in LocalExchange Flutter:
   - Session starts at `aal1` -> Settings shows `Moderator Workspace (MFA Required)`.
   - Navigating to `/moderation` opens `ModeratorMfaGateView`.
   - Staff member enters a valid 6-digit TOTP code -> GoTrue elevates JWT to `aal2` -> `get_my_moderation_capabilities()` returns `reason = 'authorized'`, `can_access_moderation = true`, `has_verified_staff_email = true`, `has_verified_totp = true`.

---

## 4. Procedure: Revoke Moderator / Admin Privileges

Privileges must be revoked immediately upon role change, offboarding, device compromise, or incident response:

### Step 1 — Invoke `public.revoke_moderator_role`
```sql
SELECT public.revoke_moderator_role(
  p_target_platform_user_id := '<target-platform-user-uuid>'::uuid,
  p_reason                  := 'Moderator offboarding / access rotation',
  p_ticket_ref              := 'SEC-OPS-1099'
);
```

- **Immediate Effect:** Every privileged SQL RPC (`get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail`, `claim_exchange_dispute`, `resolve_exchange_dispute`, admin recovery RPCs) evaluates `public.platform_users.role` live on each request. Even an unexpired `aal2` JWT fails immediately with `403 / 42501: FORBIDDEN_MODERATOR_ONLY`.
- **Audit Trail:** Inserts an immutable `'role.revoked'` row in `public.audit_logs` referencing `actor_user_id` (for AAL2 admin) or `service_role`/DBA operator, `reason`, and `ticket_ref`.

### Step 2 — Terminate Active Sessions & Remove Privileged TOTP Factors (GoTrue v2.199.0)
Note: GoTrue v2.199.0 does not expose `POST /auth/v1/admin/users/<id>/logout` (returns `404`). Perform session and factor cleanup via the supported GoTrue v2.199.0 endpoints:
1. Terminate active user sessions/refresh tokens via GoTrue global logout (`POST /auth/v1/logout?scope=global` when terminating with an active session token) or, for emergency account lockout, `PUT /auth/v1/admin/users/<auth_user_id>` with `ban_duration` / incident suspension workflow.
2. Delete stale staff MFA factors via GoTrue Admin API (`DELETE /auth/v1/admin/users/<auth_user_id>/factors/<factor_id>` with `service_role` authorization).

---

## 5. Verification Checklist After Provisioning or Revocation

- Verify `public.audit_logs` contains the expected `'role.granted'` or `'role.revoked'` event matching `ticket_ref` and `target_public_id` (with zero raw PII email leaked in `metadata_jsonb`).
- Verify `get_my_moderation_capabilities()` reports `has_verified_staff_email = true` and `aal_verified` accurate to the caller's session assurance level.
- After revocation, verify queue/detail calls fail closed with `FORBIDDEN_MODERATOR_ONLY` and Flutter clears cached moderation state and exits to Access Denied / Home.
