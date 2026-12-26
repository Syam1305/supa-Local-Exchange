# LocalExchange — CLS-04 Phase 4A: Live Security Advisory Review

**Date:** 2026-12-26  
**Role:** Senior PostgreSQL Security Engineer & Supabase Auth Auditor  
**Workspace:** `C:\Projects\LocalExchange` (`main` @ `e4427f2e623907dcfd273b2d90879f8139680d5c`)  
**Linked Cloud Project:** `odfnltinkpjwsafvjbon` (strictly read-only — zero Cloud modifications executed)

---

## Final Verdict

**`B. REMEDIATION REQUIRED — NO CLOUD CHANGES`**

Read-only inspection of `odfnltinkpjwsafvjbon` (`90` total Supabase Advisor records: `41` `WARN`, `49` `INFO`) confirmed **one active security defect** on live Cloud (`public.provision_user()` treating unconfirmed phones as verified), **one legacy superseded RPC** already queued for revocation in pending Migration `#34` (`public.submit_user_report`), and **two non-blocking advisories** (`auth_leaked_password_protection`, `auth_rls_initplan`). All other `37` live `SECURITY DEFINER` functions executable by `authenticated` (`23` business RPCs and `14` active RLS policy helpers) are intentionally exposed and adequately protected. No Cloud changes were made; corrective migration [20261226132352_phase4_4_provision_user_phone_verification_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261226132352_phase4_4_provision_user_phone_verification_hardening.sql) was generated locally via `supabase migration new` and verified in isolated PG 17.12.

---

## 1. Step 1 — `public.provision_user()` Phone Verification Defect

### 1.1 Source & Evolution Trace
- **Original Migration (`#06`, [202611300001_identity_provisioning_and_profile_rpcs.sql:L87-90](file:///C:/Projects/LocalExchange/supabase/migrations/202611300001_identity_provisioning_and_profile_rpcs.sql#L87-L90) — LIVE ON CLOUD):**
  ```sql
  v_phone_verified := (
      v_phone_confirmed_at IS NOT NULL
      OR NULLIF(pg_catalog.btrim(COALESCE(v_auth_phone, '')), '') IS NOT NULL
  );
  ```
  The **`OR`** operator falsely classifies any `auth.users` row with a non-empty `phone` column and `phone_confirmed_at IS NULL` as `v_phone_verified = true`, assigning `user_profiles.basic_verification_status = 'phone_verified'` and inserting a `'verified'` `phone_otp` row in `public.verification_records` without OTP confirmation.
- **Pending Migration `#37` ([20261224140000_phase4_2_account_deletion_anonymization.sql:L1168-1244](file:///C:/Projects/LocalExchange/supabase/migrations/20261224140000_phase4_2_account_deletion_anonymization.sql#L1168-L1244) — NOT YET ON CLOUD):**
  Corrects `OR` to **`AND`** (`v_phone_confirmed_at IS NOT NULL AND NULLIF(...) IS NOT NULL`) and adds `ACCOUNT_DELETED` / `ACCOUNT_PENDING_DELETION` guards, **but** retains `ON CONFLICT (user_id) DO NOTHING` on `public.user_profiles`. Consequently, if an unconfirmed user provisions as `'unverified'` and later completes OTP verification (`phone_confirmed_at IS NOT NULL`), re-calling `provision_user()` inserts a `'verified'` row in `verification_records` while leaving `user_profiles.basic_verification_status` stuck at `'unverified'`.

### 1.2 Live Cloud Impact Assessment (Aggregate Counts Only — Zero PII)
Verified read-only on `odfnltinkpjwsafvjbon`:
- Total `auth.users`: **`6`**
- `phone_confirmed_at IS NOT NULL`: **`4`**
- `phone` populated with `phone_confirmed_at IS NULL`: **`2`**
- Total `public.platform_users`: **`4`**
- `public.verification_records` (`phone_otp`, `verified`): **`4`** — all **`4/4`** belong to `auth_phone_confirmed = true` rows (`0` falsified verification records currently exist on Cloud).
- **Risk:** If either of the `2` unconfirmed `auth.users` accounts calls `provision_user()` before `#06` is replaced on Cloud, `#06` would immediately falsify `'phone_verified'` status.

### 1.3 Auth Settings Alignment & Minimum Safe Correction
In [supabase/config.toml](file:///C:/Projects/LocalExchange/supabase/config.toml#L38-L41), `[auth.sms]` sets `enable_confirmations = true`, so GoTrue keeps `phone_confirmed_at IS NULL` until OTP verification completes. Therefore, PostgreSQL **must** require `v_phone_confirmed_at IS NOT NULL AND NULLIF(pg_catalog.btrim(COALESCE(v_auth_phone, '')), '') IS NOT NULL` AND safely upgrade `'unverified' -> 'phone_verified'` on conflict without ever downgrading existing `'phone_verified'` / `'id_verified'` profiles or fabricating `verification_records`.

---

## 2. Step 3 — Audit of All `39` Live `authenticated_security_definer_function_executable` Functions

Complete per-function properties are recorded in [stage4_cls04_phase4a_function_security_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4a_function_security_matrix.json). Summary across all `39` live `public` `SECURITY DEFINER` functions (`owner = postgres`, pinned `search_path`, `anon_execute = false`, `authenticated_execute = true`):

| Classification | Count | Functions & Security Rationale |
|---|---:|---|
| **A. Intentionally callable & adequately protected** | **37** | **`23` Client/Staff Business RPCs** (`admin_list_stale_exchange_disputes`, `admin_reassign_exchange_dispute`, `admin_recover_stale_exchange_dispute`, `claim_exchange_dispute`, `resolve_exchange_dispute`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail`, `get_my_moderation_capabilities`, `create_my_liquidity_intent`, `update_my_liquidity_intent`, `pause_my_liquidity_intent`, `cancel_my_liquidity_intent`, `get_my_liquidity_intents`, `discover_compatible_intents`, `create_match_request`, `respond_to_match_request`, `get_my_match_requests`, `cancel_allocation`, `propose_meeting_point`, `respond_to_meeting_proposal`, `confirm_exchange_completion`, `open_exchange_dispute`, `update_my_profile`) + **`14` Active RLS Policy Helpers** (`current_platform_user_id`, `is_active_platform_user`, `is_admin_non_self_for_dispute`, `is_admin_user`, `is_allocation_participant`, `is_assigned_dispute_moderator_for_allocation`, `is_assigned_dispute_moderator_for_conversation`, `is_assigned_dispute_moderator_for_match_request`, `is_assigned_dispute_moderator_for_session`, `is_assigned_dispute_moderator_for_user_profile`, `is_conversation_pair_unblocked`, `is_conversation_participant`, `is_exchange_session_participant`, `is_moderator_or_admin`). |
| **B. Missing security checks** | **1** | **`public.provision_user()`**: Live `#06` uses `OR` instead of `AND` on `phone_confirmed_at`; fixed in `#37` and further hardened in `20261226132352`. |
| **C. Internal/legacy function that should not be exposed** | **1** | **`public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)`**: **Current Production State (`#30`, NOT yet migrated):** `EXECUTE` IS still granted to `authenticated` (`anon_execute = false`, `authenticated_execute = true`). Its live body **enforces** `auth.uid()` (`42501`), active `platform_users` lookup, `SELF_REPORT_NOT_ALLOWED`, dual-participant `allocation_id`/`conversation_id` verification (`42501`), per-reporter rate limits, and audit logging, while accepting/returning internal `platform_users.id` UUIDs (legacy interface). **Expected State After Pending Migration `#34` (`20261222180000`, NOT yet deployed):** Migration `#34` revokes `EXECUTE` from `PUBLIC, anon, authenticated` (`service_role` only), leaving `submit_counterparty_report(TEXT, ...)` as the sole client entry point. |
| **D. Unclear** | **0** | None. |

### Key Architectural Note on the `14` RLS Helpers
Live `pg_policies` inspection verified **14/14** helper functions are referenced directly inside active PostgreSQL RLS policies (`audit_logs`, `disputes`, `dispute_assignment_history`, `messages`, `conversations`, `user_profiles`, etc.). Because PostgreSQL evaluates RLS predicates under the caller's role (`authenticated`), **bulk-revoking `EXECUTE` from `authenticated` or converting them blindly to `SECURITY INVOKER` would break RLS queries or re-introduce table RLS recursion**. Every helper fails closed (`false`) unless `auth.uid()` matches an active participant or non-self AAL2 moderator/admin.

---

## 3. Step 4 — Other Live Cloud Advisories

1. **`auth_leaked_password_protection` (`WARN`, Auth Level):**
   - *Finding:* HaveIBeenPwned password breach protection is disabled in Supabase Auth settings.
   - *Applicability & Severity:* Low/Defense-in-depth (`WARN`). Ordinary LocalExchange users sign in exclusively via Phone OTP (`0` passwords). Staff accounts use verified staff email + mandatory GoTrue TOTP `aal2`, where password sign-in (if enabled for staff) benefits from leaked-password checking.
   - *Remediation:* Enable **Leaked Password Protection** in Supabase Cloud Auth Dashboard (`odfnltinkpjwsafvjbon`). **Does NOT block SQL migrations.**
2. **`auth_rls_initplan` (`WARN`, Performance on `public.platform_users`):**
   - *Finding:* Policy `platform_users_select_own` evaluates `(auth_user_id = auth.uid())` per row instead of `(auth_user_id = (SELECT auth.uid()))`.
   - *Applicability & Severity:* Low performance warning (`4` rows currently on Cloud, unique index on `auth_user_id`). **Does NOT weaken authorization and does NOT block `#31`–`#43` deployment.** Can be wrapped cleanly in a future performance optimization (`ALTER POLICY platform_users_select_own ON public.platform_users USING (auth_user_id = (SELECT auth.uid()));`).
3. **`INFO` Advisories (`28` `unindexed_foreign_keys`, `21` `unused_index`):** Expected pre-launch telemetry; non-blocking.
