# LocalExchange — Stage 4 Cloud Database & RLS Acceptance Audit

**Date:** 2026-12-18  
**Auditor Role:** Principal PostgreSQL Security Engineer, Supabase Architect, Database Auditor, and Application Security Tester  
**Workspace:** `C:\Projects\LocalExchange`  
**Target Cloud Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `APP_ENV=staging`)  
**Audit Mode:** Strictly Read-Only (`--read-only` SQL transactions, read-only CLI inspection, `anon` REST probes, and static migration diffing — zero Cloud/local mutations, zero secrets printed)  
**Final Verdict:** `BLOCKED`

> **Verdict Rationale:** Live Cloud read-only SQL checks passed cleanly for **Phase A** (environment/extensions/RLS), **Phase B** (new test user `LEX-MEFAUF` database integrity), **Phase C** (all 33 Cloud RLS policies and table/column ACLs across 25 `public` tables), **Phase F** (all 39 Cloud RPC/helper functions and privileges), and **Phase G** (exact migration & security drift inventory: `24` applied on Cloud vs. `5` local M1–M6-C pending). However, per Section 6 and Section 12 rules (*"Do not impersonate users by forging JWTs... Do not claim full RLS acceptance based only on static code inspection or anonymous-role tests"*), **Phase D (live authenticated two-user cross-account isolation)** is **`BLOCKED`** because two non-impersonated authenticated participant JWT sessions are unavailable in this session, and **Phase E (live moderator runtime E2E)** is **`BLOCKED`** because Cloud has `0` moderator/admin accounts and M1–M6-C are pending deployment.

---

## 1. Executive Summary

| Audit Phase | Status | Summary Outcome |
| :--- | :--- | :--- |
| **Phase A — Cloud Environment** | **VERIFIED** | PostgreSQL `17.12` (`170012`), PostGIS `3.3.7` in `extensions`, `pg_cron` `1.6.4` (`2/2` active jobs), `25/25` `public` tables RLS enabled, `24` Cloud migrations applied (`odfnltinkpjwsafvjbon`). |
| **Phase B — New-User DB Verification (`LEX-MEFAUF`)** | **VERIFIED SECURE** | `auth.users` (`1b4842af-...`, `••••••0004`, `phone_confirmed=true`) links 1:1 to `platform_users` (`11d8d3ac-...`, `LEX-MEFAUF`, `role='user'`, `account_status='active'`) and `user_profiles` (`SwapTester`, `Pune`, `en`, `profile_completed=true`, `new`, `0/0/0`, `terms_accepted=true`, `privacy_accepted=true`); `0` duplicates. |
| **Phase C — Cloud RLS & Grant Inventory** | **VERIFIED (With Drift Noted)** | `33` policies across `25` tables; zero `USING (true)`/`WITH CHECK (true)` policies; zero `anon`/`PUBLIC` table grants; `idempotency_keys` fully locked (`authenticated` has zero grants + `deny_all`). Cloud moderator policies still use pre-M6-A blanket `OR is_moderator_or_admin()`. |
| **Phase D — Two-User Cross-Account Isolation** | **BLOCKED (Live Session) / VERIFIED (Anon)** | Live Cloud `anon` REST probes returned `401` (`user_profiles`, `platform_users`, `audit_logs`). Live authenticated User A vs. User B runtime isolation is **BLOCKED** (two non-impersonated authenticated JWT sessions unavailable). |
| **Phase E — Moderator & Admin Security** | **BLOCKED (Runtime) / DRIFT CONFIRMED (SQL)** | Cloud has `0` moderator/admin accounts. Cloud `is_moderator_or_admin()` currently lacks `aal2` enforcement, and `resolve_exchange_dispute()` lacks `assigned_moderator_id` claim checks until M1–M6-C are deployed. |
| **Phase F — RPC & Privilege Audit** | **VERIFIED (1 Low Finding)** | `39` functions in `public`: `37` `SECURITY DEFINER`, `2` `INVOKER`; pinned `search_path` on all `39`; `anon=False, public=False` on all except `health_ping()`; `authenticated=False` on all 9 internal `_`-prefixed helpers + 2 cron jobs. One **LOW** side-channel found in `is_blocked_pair(uuid, uuid)`. |
| **Phase G — Cloud vs. Local Drift** | **CONFIRMED** | Exactly `5` pending local migrations (`20261211120000` M1, `20261211130000` M2, `20261216150000` M6-A, `20261216160000` M6-B, `20261216170000` M6-C); `0` unexpected Cloud-only migrations. |

---

## 2. Environment Verification (Phase A)

Verified directly on Cloud `odfnltinkpjwsafvjbon` via `supabase db query --remote=odfnltinkpjwsafvjbon --read-only` and `env.cloud.local.json`:

- **Workspace & Env Config:** `C:\Projects\LocalExchange`, `env.cloud.local.json` -> `APP_ENV=staging`, `HOST=odfnltinkpjwsafvjbon.supabase.co`.
- **Database Engine:** `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`server_version_num = 170012`).
- **Extensions Installed:**
  - `postgis` `3.3.7` (`extensions` schema; `PostGIS_full_version`: `POSTGIS="3.3.7 a0c7967" [EXTENSION] PGSQL="170" GEOS="3.14.1-CAPI-1.20.5" PROJ="9.7.1"`)
  - `pgcrypto` `1.3` (`extensions`)
  - `uuid-ossp` `1.1` (`extensions`)
  - `pg_cron` `1.6.4` (`pg_catalog`; active jobs: `jobid=1 lex_expire_stale_lifecycle_records` `* * * * *`, `jobid=2 lex_cleanup_expired_idempotency_keys` `0 * * * *`)
- **Migration Count:** `24` remote migrations applied (`202611270001` through `20261210160000`).
- **RLS Coverage:** All `25` tables in `public` have `relrowsecurity = true` (`appeals`, `audit_logs`, `call_participants`, `call_sessions`, `conversation_participants`, `conversations`, `device_tokens`, `disputes`, `exchange_sessions`, `idempotency_keys`, `intent_status_history`, `liquidity_intents`, `location_proposals`, `match_allocations`, `match_events`, `match_requests`, `messages`, `notification_events`, `platform_users`, `reputation_events`, `temporary_location_shares`, `user_blocks`, `user_profiles`, `user_reports`, `verification_records`). Note: `dispute_assignment_history` does not exist on Cloud yet (pending M6-B); `reports` is named `user_reports`, and event/session tables are `match_events`, `intent_status_history`, `exchange_sessions`, `match_allocations`, and `match_requests`.

---

## 3. New-User Database Verification (`LEX-MEFAUF`, Phase B)

Executed read-only SQL join across `public.platform_users`, `public.user_profiles`, `public.verification_records`, and `auth.users` for `public_id = 'LEX-MEFAUF'` (identifiers redacted):

| Field / Invariant | Observed Cloud Value | Match vs. E2E Report |
| :--- | :--- | :--- |
| `auth_exists` / `auth_id_matches` | `true` / `true` (`auth_user_id_prefix = 1b4842af`, `phone_last4 = 0004`, `phone_confirmed = true`) | Matches Cloud Auth `user_signedup` event |
| `platform_users` identity | `platform_id_prefix = 11d8d3ac`, `public_id = LEX-MEFAUF`, `role = user`, `account_status = active` | Matches E2E `LEX-MEFAUF` |
| Duplicate records check | `duplicate_pu_for_auth = 1`, `duplicate_up_for_pu = 1` (`0` duplicates) | Verified 1:1 |
| `user_profiles` fields | `display_name = SwapTester`, `preferred_city = Pune`, `preferred_language = en`, `bio_is_null_or_empty = true`, `profile_completed = true` | Matches E2E `SwapTester / Pune / English` |
| Defaults & compliance | `basic_verification_status = phone_verified`, `reliability_tier = new`, `completed=0 / cancelled=0 / disputed=0`, `terms_accepted = true`, `privacy_accepted = true` | Matches E2E `Profile` tab |
| `verification_records` | `verification_records_count = 1` (phone OTP proof, zero raw phone stored) | Verified |
| Public PII check | Neither `platform_users` nor `user_profiles` stores raw phone numbers or `auth.users` secrets | Verified secure |

---

## 4. RLS Policy & Grant Inventory (Phase C)

### Table & Column Grants (`pg_class.relacl` & `pg_attribute.attacl`)
- **`anon` and `PUBLIC`:** Zero privileges on all `25` `public` tables (`SELECT`, `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `MAINTAIN` all absent).
- **`idempotency_keys` (`authenticated`):** Zero privileges (`{postgres,service_role}` only).
- **Column-Scoped Updates (`authenticated`):** Only `conversation_participants(is_muted, last_read_at)`, `messages(deleted_at)`, and `notification_events(read_at)` grant column-level `UPDATE`.
- **Direct Table Grants (`authenticated`):** `messages` (`SELECT, INSERT`), `device_tokens` (`SELECT, DELETE`), `user_blocks` (`SELECT, INSERT, DELETE`), and `SELECT`-only on the remaining `21` tables (forcing mutations through `SECURITY DEFINER` RPCs).

### Complete Live Cloud Policy Inventory (`33` Policies Across `25` Tables; All Target Role `authenticated`)

| Table | RLS | Cmd | Policy Name | Expression Summary / Helpers Used |
| :--- | :--- | :--- | :--- | :--- |
| `appeals` | ON | `SELECT` | `appeals_select_appellant_or_mod` | `user_id = current_platform_user_id() OR is_moderator_or_admin()` |
| `audit_logs` | ON | `SELECT` | `audit_logs_select_mod_or_admin` | `is_moderator_or_admin()` |
| `call_participants` | ON | `SELECT` | `call_participants_select_session_member` | `EXISTS (call_sessions cs WHERE cs.id = call_session_id AND is_allocation_participant(cs.allocation_id))` |
| `call_sessions` | ON | `SELECT` | `call_sessions_select_participant` | `is_allocation_participant(allocation_id)` |
| `conversation_participants` | ON | `SELECT` | `conversation_participants_select_members` | `is_conversation_participant(conversation_id)` |
| `conversation_participants` | ON | `UPDATE` | `conversation_participants_update_own` | `USING / CHECK (user_id = current_platform_user_id())` |
| `conversations` | ON | `SELECT` | `conversations_select_participant_or_reported_mod` | `is_conversation_participant(id) OR (is_moderator_or_admin() AND (active dispute OR active report))` |
| `device_tokens` | ON | `SELECT` / `DELETE` | `device_tokens_select_own`, `device_tokens_delete_own` | `user_id = current_platform_user_id()` |
| `disputes` | ON | `SELECT` | `disputes_select_participants_or_mod` | `is_allocation_participant(allocation_id) OR is_moderator_or_admin()` |
| `exchange_sessions` | ON | `SELECT` | `exchange_sessions_select_participants_or_mod` | `is_allocation_participant(allocation_id) OR is_moderator_or_admin()` |
| `idempotency_keys` | ON | `ALL` | `idempotency_keys_deny_all` | `USING (false) WITH CHECK (false)` |
| `intent_status_history` | ON | `SELECT` | `intent_status_history_select_owner_or_mod` | Owner via `liquidity_intents` `OR is_moderator_or_admin()` |
| `liquidity_intents` | ON | `SELECT` | `liquidity_intents_select_owner_or_mod` | `owner_user_id = current_platform_user_id() OR is_moderator_or_admin()` |
| `location_proposals` | ON | `SELECT` | `location_proposals_select_participants_or_mod` | `is_moderator_or_admin() OR (is_exchange_session_participant(...) AND status IN ('proposed','approved') AND active allocation)` |
| `match_allocations` | ON | `SELECT` | `match_allocations_select_participants_or_mod` | Participant (`cash_provider_user_id` or `upi_provider_user_id`) `OR is_moderator_or_admin()` |
| `match_events` | ON | `SELECT` | `match_events_select_participants_or_mod` | Allocation/request participant `OR is_moderator_or_admin()` |
| `match_requests` | ON | `SELECT` | `match_requests_select_participants` | `requester_user_id` or `target_user_id` `OR is_moderator_or_admin()` |
| `messages` | ON | `SELECT` / `INSERT` / `UPDATE` | `messages_select_participant`, `messages_insert_active_non_blocked`, `messages_update_soft_delete_own` | Participant check; active user + active conversation + `NOT is_blocked_pair(...)`; soft-delete own sender (`deleted_at` column grant only) |
| `notification_events` | ON | `SELECT` / `UPDATE` | `notification_events_select_recipient`, `notification_events_update_read_own` | `recipient_user_id = current_platform_user_id()` (`read_at` column grant only) |
| `platform_users` | ON | `SELECT` | `platform_users_select_own_or_mod` | `auth_user_id = auth.uid() OR is_moderator_or_admin()` |
| `reputation_events` | ON | `SELECT` | `reputation_events_select_own_or_mod` | `user_id = current_platform_user_id() OR is_moderator_or_admin()` |
| `temporary_location_shares` | ON | `SELECT` | `temp_location_shares_select_scoped` | `sharer_user_id = current_platform_user_id() OR (recipient_user_id = current_platform_user_id() AND status='active' AND expires_at > now() AND revoked_at IS NULL)` |
| `user_blocks` | ON | `SELECT` / `INSERT` / `DELETE` | `user_blocks_*_blocker` | `blocker_user_id = current_platform_user_id()` (+ `blocker <> blocked` and `is_active_platform_user()` on INSERT) |
| `user_profiles` | ON | `SELECT` | `user_profiles_select_own_or_mod` | `user_id = current_platform_user_id() OR is_moderator_or_admin()` |
| `user_reports` | ON | `SELECT` / `INSERT` | `user_reports_select_reporter_or_mod`, `user_reports_insert_reporter` | `reporter_user_id = current_platform_user_id()` (+ `OR is_moderator_or_admin()` on SELECT; note table `relacl` grants `authenticated` `SELECT` only, so direct INSERT is rejected at grant layer in favor of `submit_user_report`) |
| `verification_records` | ON | `SELECT` | `verification_records_select_own_or_admin` | `user_id = current_platform_user_id() OR is_admin_user()` |

- **Unsafe `USING (true)` / `WITH CHECK (true)` Scan:** Zero found across all `33` policies.
- **Discovery Visibility Evaluation:** Participant-to-participant profile/intent privacy relies cleanly on `user_profiles_select_own_or_mod` and `liquidity_intents_select_owner_or_mod` (ordinary users cannot read another user's private profile or intents directly via PostgREST), while intentionally public matching attributes (display name, city, reliability tier, coarse geohash `< 1 km` band, amount) are projected safely inside `discover_compatible_intents(...)` with `ST_DWithin`, `profile_completed = true`, and `NOT is_blocked_pair(...)`.

---

## 5. Two-User Cross-Account Isolation Results (Phase D)

- **Anonymous Boundary (`VERIFIED SECURE`):** Direct Cloud REST requests with publishable anon key only (`GET /rest/v1/{user_profiles,platform_users,audit_logs}?select=*`) all returned HTTP `401` (previous Cloud deployment probes in Stage 4.44 also verified `401`/`404` on RPCs).
- **Authenticated User A vs. User B Runtime Probes (`BLOCKED`):**
  - **Missing Prerequisite:** Two non-impersonated authenticated participant JWT sessions (User A and User B) are unavailable in this read-only audit environment without forging JWTs, modifying DB roles, or extracting live Android app tokens (all prohibited by Section 6).
  - **Policy-Level Assessment Only (Not Live Runtime Proof):** Under current Cloud RLS (`platform_users_select_own_or_mod`, `user_profiles_select_own_or_mod`, `liquidity_intents_select_owner_or_mod`, `match_requests_select_participants`, `match_allocations_select_participants_or_mod`, `exchange_sessions_select_participants_or_mod`, `disputes_select_participants_or_mod`, `user_reports_select_reporter_or_mod`, `audit_logs_select_mod_or_admin`), ordinary participants (`role='user'`) are scoped strictly to own/participant rows and denied `audit_logs`, pending live dual-session runtime proof.

---

## 6. Moderator & Administrator Security Audit (Phase E)

- **Live Moderator E2E:** **`BLOCKED`** (`moderator_account_count = 0` on Cloud).
- **Static Live Cloud SQL Inspection Findings (`odfnltinkpjwsafvjbon`):**
  - `is_moderator_or_admin()` and `is_admin_user()` on Cloud check `pu.auth_user_id = auth.uid() AND pu.account_status = 'active' AND pu.role ...`, **without** checking JWT `aal2` MFA.
  - `resolve_exchange_dispute()` on Cloud enforces `v_caller_role IN ('moderator', 'admin')`, `is_moderator_or_admin()`, active account, self-resolution prevention (`caller <> opened_by` and `caller NOT IN participants`), and atomic row locks, **without** `assigned_moderator_id = caller` ownership checks (`claim_exchange_dispute()` is not on Cloud).
  - Unrelated disputes/profiles/intents/venues remain readable to any active moderator/admin via blanket `OR is_moderator_or_admin()` RLS on 14 Cloud tables.
  - Admin reassignment, stale-claim recovery (`admin_reassign_exchange_dispute`, `admin_recover_stale_exchange_dispute`), and `dispute_assignment_history` do not exist on Cloud yet (pending M6-B).
  - `audit_logs` has zero DML grants to `authenticated`, `anon`, or `PUBLIC` (`relacl = {authenticated=r,...}`), though `trg_audit_logs_immutable_row` (`pg_trigger = 0`) and `REVOKE MAINTAIN` from M1-B are not yet on Cloud.

---

## 7. RPC & Privilege Audit (Phase F)

Inspected all `39` functions in `public` on live Cloud (`odfnltinkpjwsafvjbon`):

- **Search Path & Ownership:** All `39` functions are owned by `postgres` and pin `SET search_path TO 'pg_catalog', 'public', ...`.
- **`anon` / `PUBLIC` Execution:** `public_exec = false` on all `39`; `anon_exec = true` ONLY on `health_ping()` (`SECURITY INVOKER`). All `SECURITY DEFINER` functions (`37`) deny `anon` and `PUBLIC`.
- **Internal Helper Isolation:** All 9 internal helpers (`_build_my_identity_payload`, `_build_my_intent_payload`, `_build_my_match_request_payload`, `_compute_intent_status_after_release`, `_idempotency_prepare`, `_idempotency_request_hash`, `_idempotency_store`, `_recalculate_reliability_tier`, `_run_lifecycle_expiry`) + `expire_stale_lifecycle_records()` + `cleanup_expired_idempotency_keys(integer)` have `anon=False, pub=False, auth=False`.
- **Participant Core RPCs Verified on Cloud:**
  - `provision_user()`: `SECURITY DEFINER`, `auth.uid()` guard, advisory lock per `auth_user_id`, active check, `ON CONFLICT` idempotency on `user_profiles` & `verification_records`, audit logged.
  - `update_my_profile(...)`: `SECURITY DEFINER`, `auth.uid()` + `FOR UPDATE` + `account_status='active'`, strict validation (no phones/URLs/handles), immutable terms/privacy timestamps, audit logged.
  - `open_exchange_dispute(...)`: `SECURITY DEFINER`, `auth.uid()` + active + participant-only check, `FOR UPDATE` on allocation/session, `SHA-256` idempotency, revokes `temporary_location_shares`, sets chat `read_only`.
- **Helper Side-Channel Observed:** `public.is_blocked_pair(p_user_a uuid, p_user_b uuid)` is `SECURITY DEFINER`, executable by `authenticated`, and checks `user_blocks` for any `(p_user_a, p_user_b)` pair without verifying caller participation (`current_platform_user_id() IN (p_user_a, p_user_b)`).

---

## 8. Local vs. Cloud Drift (Phase G)

- **Applied on Cloud (`24`):** `202611270001` through `20261210160000` (exact parity through Stage 4.42; `0` unexpected Cloud-only migrations).
- **Pending Locally (`5` confirmed via `supabase migration list --linked`):**
  1. `20261211120000` — Stage 4.45 Batch M1 (AAL2 helper `_current_jwt_aal()`, `is_moderator_or_admin`/`is_admin_user` AAL2 enforcement, `audit_logs` immutability trigger + `REVOKE MAINTAIN`, `claim_exchange_dispute`, scoped `messages` & `location_proposals` policies).
  2. `20261211130000` — Stage 4.45 Batch M2 (`get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail`, deterministic queue/timeline indexes).
  3. `20261216150000` — Stage 4.45 Batch M6-A (Replaces blanket `OR is_moderator_or_admin()` across 13 tables with `is_assigned_dispute_moderator_for_*`, requires claimed ownership in `resolve_exchange_dispute`).
  4. `20261216160000` — Stage 4.45 Batch M6-B (`dispute_assignment_history` immutable table + `admin_list_stale_exchange_disputes`, `admin_reassign_exchange_dispute`, `admin_recover_stale_exchange_dispute`).
  5. `20261216170000` — Stage 4.45 Batch M6-C (Bounded `LIMIT 201` + `messages_truncated` metadata in `get_moderator_dispute_detail`).

---

## 9. Findings & Risk Classification (Phase H)

| Finding ID | Severity | Affected Object(s) | Status / Evidence | Security Impact & Remediation |
| :--- | :--- | :--- | :--- | :--- |
| **F-CLD-01** | **HIGH** *(Dormant until M-role created)* | Cloud `is_moderator_or_admin()`, `is_admin_user()`, `resolve_exchange_dispute()`, 14 Cloud RLS policies | **Verified on Cloud (`pg_proc` & `pg_policies`); Mitigated today by `moderator_account_count = 0`** | Cloud moderator checks do not require `aal2` MFA, 14 tables grant blanket moderator `SELECT`, and `resolve_exchange_dispute` does not require prior dispute claiming. **Remediation:** Deploy pending migrations `M1`–`M6-C` before creating any moderator/admin account (**Migration required**). |
| **F-CLD-02** | **MEDIUM** | Cloud `public.audit_logs`, missing `dispute_assignment_history` & M2/M6-B RPCs | **Verified on Cloud (`pg_trigger = 0` on `audit_logs`; 5 pending migrations)** | `audit_logs` currently relies on table grant revocations without M1-B's `BEFORE UPDATE/DELETE` immutability trigger / PG17 `REVOKE MAINTAIN`, and moderator dashboard/recovery RPCs do not exist on Cloud yet. **Remediation:** Deploy pending migrations `M1`–`M6-C` (**Migration required**). |
| **F-CLD-03** | **LOW** | `public.is_blocked_pair(p_user_a uuid, p_user_b uuid)` | **Verified on Cloud (`pg_get_functiondef` + `auth=True`) and locally** | Any `authenticated` user calling `/rest/v1/rpc/is_blocked_pair` with two known `platform_users.id` UUIDs could probe block state between third-party users. **Remediation:** Add `IF public.current_platform_user_id() IS NULL OR public.current_platform_user_id() NOT IN (p_user_a, p_user_b) THEN RETURN false; END IF;` (or restrict appropriately) in a forward migration (**Forward migration required**; applies to both Cloud and local). |
| **F-CLD-04** | **INFORMATIONAL** | Cloud Auth Password Protection | **Verified via `supabase db advisors --remote` (`WARN`)** | `auth_leaked_password_protection` is disabled on Cloud Auth; negligible impact while LocalExchange uses Phone OTP exclusively without password login (**Cloud Auth dashboard setting if passwords are ever enabled**). |

---

## 10. Evidence & Safe Read-Only SQL Used

1. **Migration Drift (`exit 0`):** `npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes migration list --linked`
2. **Phase A & B (`QUERY_AB_EXIT=0`):** Single `SELECT json_build_object(...)` query with `--read-only` checking `version()`, `server_version_num`, `pg_extension`, `extensions.PostGIS_full_version()`, `pg_class` (`relrowsecurity`), `supabase_migrations.schema_migrations`, `platform_users` joined with `user_profiles`, `verification_records`, and redacted `auth.users` (`left(id::text, 8)`, `right(phone, 4)`) for `public_id = 'LEX-MEFAUF'`.
3. **Phase C & F (`CF_EXIT=0`, `DEFS_EXIT=0`, `ACL_EXIT=0`, `COL_EXIT=0`, `HELPERS_EXIT=0`):** Read-only `pg_policies`, `pg_class.relacl`, `pg_attribute.attacl`, `pg_proc` + `has_function_privilege`, `pg_trigger`, `pg_get_functiondef(...)`.
4. **Advisors & Cron (`ADV_EXIT=0`, `CRON_EXIT=0`):** `supabase db advisors --remote=odfnltinkpjwsafvjbon --type security --level info -o json` (`26x authenticated_security_definer_function_executable`, `1x auth_leaked_password_protection`, `0` errors) and `SELECT jobid, jobname, schedule, active FROM cron.job`.

---

## 11. Blocked Checks & Missing Prerequisites

1. **Phase D Live Two-User Authenticated Cross-Account RLS Probes (`BLOCKED`):** Requires two separate non-impersonated authenticated participant JWT sessions (`User A` and `User B`) running concurrent read checks against Cloud PostgREST (`/rest/v1/user_profiles`, `/rest/v1/platform_users`, `/rest/v1/liquidity_intents`, `/rest/v1/match_requests`, `/rest/v1/match_allocations`, `/rest/v1/disputes`, `/rest/v1/user_reports`, `/rest/v1/audit_logs`).
2. **Phase E Live Moderator / Admin E2E (`BLOCKED`):** Requires authorized staging deployment of M1–M6-C migrations and explicit approval to provision a dedicated TOTP-enrolled moderator/admin account.

---

## 12. Final Recommendations (Awaiting Explicit Approval)

1. **Do NOT create any Cloud moderator or admin account until M1–M6-C (`20261211120000`–`20261216170000`) are approved and deployed to `odfnltinkpjwsafvjbon`.**
2. **Execute live Phase D two-user cross-account PostgREST/RPC isolation checks** using two consented test participant sessions once available (re-authenticating existing staging test accounts without creating production pollution or forging JWTs).
3. **Optional Hardening (`F-CLD-03`):** Approve a tiny forward migration hardening `public.is_blocked_pair(uuid, uuid)` so callers cannot query block status for third-party user pairs.
