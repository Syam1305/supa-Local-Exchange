# LocalExchange — Stage 4.45 Batch M1 Report
## Moderator Database Security Hardening (Local Verification)

**Date (UTC):** 2026-12-11
**Stage:** 4.45 — Batch M1 (Local Database Hardening Only)
**Workspace:** `C:\Projects\LocalExchange`
**Local Database:** PostgreSQL `15.20` (`supabase_db_local_exchange` · `127.0.0.1:54322`)
**Local Migrations Applied:** `25` (`202611270001` through `20261211120000`)
**Cloud Deployment Status:** **NOT DEPLOYED** (Zero Cloud queries, zero Cloud writes, zero `db push`, zero moderator accounts created)
**Git HEAD:** `4874f3c4e004257d938a66eba182c94e96ad567a` (unchanged)

---

## 1. Executive Summary

All four Batch M1 database security hardening tracks (**M1-A** MFA `aal2` enforcement, **M1-B** `audit_logs` immutability, **M1-C** concurrency-safe dispute claiming + scoped disputed-message visibility, and **M1-D** location/identity privacy + defense-in-depth share scrubbing) have been implemented in one forward-only local migration ([20261211120000_stage_4_45_m1_moderator_security_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql)) and verified locally against PostgreSQL `15.20`:

- **16 / 16** local SQL regression and security verification suites passed (`exit code 0`), including [verify_stage4_45_m1_moderator_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m1_moderator_hardening.sql).
- **2 / 2** genuine two-connection concurrent race tests (`claim_exchange_dispute` PIDs `4084`/`4091` and `resolve_exchange_dispute` PIDs `4105`/`4112`) passed (`exit code 0`).
- Zero Flutter source/test files were modified (`lib/` and `test/` untouched).
- Cloud database (`odfnltinkpjwsafvjbon`) remains **NOT DEPLOYED** (`24` migrations, `0` moderator accounts).

---

## 2. Pre-Implementation Schema Findings

Inspection prior to authoring M1 established four compatibility constraints in the existing codebase:

1. **PostgreSQL `15.20` Local vs `17.12` Cloud (`MAINTAIN` portability):** `REVOKE MAINTAIN` must be wrapped in `IF current_setting('server_version_num')::int >= 170000` (matching [20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql)) so M1 runs cleanly both locally and on future PG 17 Cloud deploys.
2. **`verify_stage4_35_hardening.sql:62` Privilege Assertion:** Existing hardening tests assert `has_table_privilege('authenticated', 'public.platform_users', 'SELECT') = true`. Removing broad moderator access to `platform_users.auth_user_id` via row-level restriction (`auth_user_id = auth.uid()` only) preserves table-level `SELECT` while denying cross-user row/`auth_user_id` access completely.
3. **`disputes` Claim Metadata Absence:** `public.disputes` previously held only `resolved_by_admin_id` (`resolved_at`), lacking pre-resolution assignment columns for `'open'` -> `'under_review'`, requiring `assigned_moderator_id` and `claimed_at`.
4. **JWT Claim Style Compatibility:** Existing local SQL tests use `request.jwt.claim.*` GUCs (`request.jwt.claim.sub`), while modern PostgREST populates JSON `request.jwt.claims` (read by `auth.jwt()`), and Stage 4.39/4.42 SQL fixtures resolved disputes without setting `aal = 'aal2'`.

---

## 3. Migration Filenames & Exact Database Objects Changed

- **Migration Created & Applied Locally:** [20261211120000_stage_4_45_m1_moderator_security_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql)
- **Database Objects Created / Updated:**
  - **Table columns & index:** `public.disputes.assigned_moderator_id`, `public.disputes.claimed_at`, `idx_disputes_status_assigned_created`.
  - **Functions:**
    - `public._current_jwt_aal()` (`SECURITY DEFINER`, pinned `search_path`, revoked from `PUBLIC, anon, authenticated`).
    - `public.is_moderator_or_admin()` & `public.is_admin_user()` (now require `account_status = 'active'`, privileged role, **and** `_current_jwt_aal() = 'aal2'`).
    - `public.prevent_audit_log_mutation()` (`SECURITY DEFINER`, revoked from clients).
    - `public.claim_exchange_dispute(UUID, UUID)` (`SECURITY DEFINER`, pinned `search_path`, granted to `authenticated, service_role`).
    - `public.is_assigned_dispute_moderator_for_conversation(UUID)` & `public.is_assigned_dispute_moderator_for_session(UUID)` (internal helpers).
    - `public.resolve_exchange_dispute(UUID, TEXT, TEXT, UUID)` (exact signature preserved; adds `MFA_REQUIRED`, claim-ownership guard `DISPUTE_CLAIMED_BY_OTHER_MODERATOR`, and `temporary_location_shares` defense-in-depth scrub).
  - **Triggers:** `trg_audit_logs_immutable_row` (`BEFORE UPDATE OR DELETE`) and `trg_audit_logs_immutable_truncate` (`BEFORE TRUNCATE`) on `public.audit_logs`.
  - **RLS Policies:** Updated `audit_logs_select_mod_or_admin`, `messages_select_participant`, `location_proposals_select_participants_or_mod`, and replaced `platform_users_select_own_or_mod` with `platform_users_select_own`.
- **Test Files Created / Updated:**
  - Created [verify_stage4_45_m1_moderator_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m1_moderator_hardening.sql).
  - Updated [verify_stage4_39_batch2_disputes.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_39_batch2_disputes.sql) (added `aal1` negative test + `aal2` on valid moderator calls) and [verify_stage4_42_idempotency_retention.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_42_idempotency_retention.sql) (set `aal2` on valid moderator replay call).

---

## 4. M1-A: MFA `aal2` Enforcement Design

- **Server-Verified Claim Inspection:** `public._current_jwt_aal()` reads `COALESCE(NULLIF(current_setting('request.jwt.claim.aal', true), ''), auth.jwt() ->> 'aal')` inside `SECURITY DEFINER` with zero client parameters accepted.
- **Fail-Closed Privileged Enforcement:** `is_moderator_or_admin()`, `is_admin_user()`, `claim_exchange_dispute()`, and `resolve_exchange_dispute()` all reject `NULL`, `''`, `'aal1'`, `'aal3'`, or malformed assurance claims (`MFA_REQUIRED`, SQLSTATE `42501`).
- **Ordinary Participant Isolation:** Consumer workflows (`provision_user`, intents, discovery, matching, meetings, completion, `open_exchange_dispute`, participant RLS) rely on `auth.uid()`, `current_platform_user_id()`, and `is_allocation_participant()`, remaining fully functional under phone-OTP `aal1`.
- **Assurance vs. Enrollment Distinction:** PostgreSQL `aal2` verification rejects weak JWT sessions **only if** GoTrue issues `aal1` vs `aal2`; it does **not** configure or guarantee TOTP MFA enrollment policy inside Supabase Auth. Enrollment must still be provisioned and verified operationally before granting moderator roles in production/Cloud.
- **Verified Results (`PASS`):** Rejected unauthenticated callers, ordinary users (`aal2`), missing/`aal1`/`aal3` moderators, `aal1` admins, and suspended `aal2` moderators; accepted `aal2` moderators via both GUC and full JSON `request.jwt.claims`; ordinary `aal1` participants completed disputes normally.

---

## 5. M1-B: Audit-Log Immutability & Bypass Limitations

- **Defense-in-Depth Protections:**
  1. Revoked `INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER` (and guarded PG 17+ `MAINTAIN`) on `public.audit_logs` from `PUBLIC, anon, authenticated`.
  2. Added `trg_audit_logs_immutable_row` (`BEFORE UPDATE OR DELETE FOR EACH ROW`) and `trg_audit_logs_immutable_truncate` (`BEFORE TRUNCATE FOR EACH STATEMENT`) calling `prevent_audit_log_mutation()` (`AUDIT_LOG_IMMUTABLE`, `42501`).
  3. Restricted direct `audit_logs` `SELECT` via `audit_logs_select_mod_or_admin` to `is_admin_user() OR (is_moderator_or_admin() AND target_table IN ('disputes', 'user_reports', 'appeals'))`.
- **Important FK Finding & Trigger Bypass Limitations:**
  - *Observed during testing:* Deleting a `platform_users` row referenced by `audit_logs.actor_user_id` (`ON DELETE SET NULL`) triggers an engine `UPDATE` on `audit_logs`, which `trg_audit_logs_immutable_row` blocks with `AUDIT_LOG_IMMUTABLE`. Physical user rows with audit history cannot be hard-deleted while triggers are enabled (aligned with soft-delete `account_status = 'deleted'`).
  - *Bypass Limitations:* Trigger-level protections do **not** defend against a PostgreSQL **superuser** (`postgres`), unrestricted **table owner** executing `ALTER TABLE ... DISABLE TRIGGER` / `DROP TRIGGER`, or sessions running with `session_replication_role = 'replica'`. Immutability stops client roles, `SECURITY DEFINER` RPC bugs, and normal `service_role` DML while triggers remain enabled.
- **Verified Results (`PASS`):** `authenticated` and `postgres` (`RESET ROLE`) `UPDATE`, `DELETE`, and `TRUNCATE` were all rejected; legitimate inserts via `open_exchange_dispute`, `claim_exchange_dispute`, and `resolve_exchange_dispute` succeeded cleanly; pre-existing audit rows stayed unchanged.

---

## 6. M1-C: Dispute Claim Workflow, Scoped Messaging & Two-Connection Concurrency

- **Dispute Claim Semantics (`public.claim_exchange_dispute`):**
  - Requires active `aal2` moderator/admin, locks `disputes -> match_allocations FOR UPDATE`, blocks self-moderation (`opened_by_user_id`, `cash_provider_user_id`, `upi_provider_user_id`), transitions only `'open'` -> `'under_review'` (`assigned_moderator_id = caller`, `claimed_at = now()`), logs `match_events` & `audit_logs` (`dispute.claimed`), supports SHA-256 idempotent replay on identical `(p_dispute_id, p_idempotency_key)`, and returns `LEX-XXXXXX` counterparty public IDs.
  - `resolve_exchange_dispute` enforces that if `status = 'under_review'` with non-null `assigned_moderator_id`, only the assigned moderator may resolve (`DISPUTE_CLAIMED_BY_OTHER_MODERATOR`, `42501`).
  - **Claim Expiry / Disabled Moderator Handling:** Claims do not auto-expire or silently reassign in M1. If an assigned moderator becomes suspended/disabled, their `'under_review'` claim blocks them via `ACCOUNT_SUSPENDED` / `is_moderator_or_admin()` until an explicit future admin reassignment/release path runs.
- **Two-Connection Concurrency Results (`PASS`):**
  - Executed via two independent Docker `psql` OS processes synchronized to shared server clock barrier `t_go`:
    1. **Claim Race:** `CONN1` (`pg_backend_pid = 4084`) committed `under_review` (`exit = 0`); `CONN2` (`pg_backend_pid = 4091`) failed with `ERROR: DISPUTE_ALREADY_CLAIMED: Dispute has already been claimed for moderation review` (`exit = 3`). `audit_logs` recorded `1` `'dispute.claimed'` row.
    2. **Resolve Race:** `CONN1` (`pg_backend_pid = 4105`) committed `resolved_completed` (`exit = 0`); `CONN2` (`pg_backend_pid = 4112`) failed with `ERROR: DISPUTE_ALREADY_RESOLVED: Dispute is already in status resolved_completed` (`exit = 3`). `audit_logs` recorded `1` resolve row; reserved/completed amounts updated once (`200000` / `200000`).
- **Scoped Disputed-Message Results (`PASS`):**
  - Before claiming: Mod A read `0` messages on disputed chat.
  - After Mod A claims: active `aal2` Mod A read `1` message on claimed dispute and `0` on unrelated active conversation; unassigned `aal2` Mod B read `0` on Mod A's dispute; suspended / `aal1` Mod A read `0`; Mod A message `INSERT` rejected (`42501`); participants retained normal access (`2/2` conversations).

---

## 7. M1-D: Location & Identity Privacy and Location-Share Revocation

- **`location_proposals` (`PASS`):** Blanket moderator access removed (`location_proposals_select_participants_or_mod`). Unassigned `aal2` Mod B reads `0` proposals across all exchanges; assigned `aal2` Mod A reads only `proposed`/`approved` proposals for their actively claimed disputed session (`1`) and `0` on unrelated exchanges. Participants retain existing active/completed visibility.
- **`platform_users.auth_user_id` (`PASS`):** Policy `platform_users_select_own_or_mod` replaced by `platform_users_select_own` (`auth_user_id = auth.uid()`). Both active `aal2` moderators and `aal2` admins querying `WHERE id <> current_platform_user_id()` receive `0` rows (zero `auth_user_id` leakage), while self-lookup returns `1` row and `claim_exchange_dispute` surfaces public `LEX-XXXXXX` IDs only.
- **`temporary_location_shares` Defense-in-Depth (`PASS`):** `resolve_exchange_dispute` now executes `UPDATE public.temporary_location_shares SET status = 'revoked', revoked_at = COALESCE(revoked_at, v_now), current_point = NULL WHERE exchange_session_id = v_session.id AND (status <> 'revoked' OR current_point IS NOT NULL)`. Tested with an injected active share holding non-null `current_point`: resolution scrubbed `current_point` to `NULL`, set `status = 'revoked'`, and preserved `revoked_at` identically across idempotent replay.

---

## 8. SQL Test & Regression Results (16 / 16 Suites + 2 / 2 Concurrency Scenarios)

| Suite / Check | Database Version | Exit Code | Outcome |
|---|---|---|---|
| `verify_stage4_45_m1_moderator_hardening.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| Two-connection concurrency (`claim` + `resolve` races) | PostgreSQL `15.20` | `0` | **PASS** (PIDs `4084`/`4091`, `4105`/`4112`) |
| `verify_stage4_39_batch2_disputes.sql` (updated for `aal2` + `aal1` check) | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_42_idempotency_retention.sql` (updated for `aal2`) | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_35_hardening.sql` | PostgreSQL `15.20` | `0` | **PASS** (`MAINTAIN` block PG17-guarded; PG17 `MAINTAIN` tested previously on Cloud) |
| `verify_stage4_39_batch1.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_40_intent_idempotency.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage2_schema.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_notification_permissions.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_overdue_intent_fix.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_phase1_identity.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_phase2_intents.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_phase3_discovery.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_phase4_matching.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_phase5_lifecycle.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_phase6_final.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_phase7_exchange_session.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `git diff --check` | Workspace | `0` | **PASS** |
| Flutter tests / `flutter analyze` | — | — | **NOT RUN in M1** (zero Flutter `lib/`/`test/` modifications in M1; baseline remains `125/125` from Batch 3A.1) |

---

## 9. Known Limitations, Risks & Rollback Considerations

1. **PG 17 `MAINTAIN` ACL on Local PG 15:** Local Docker runs PostgreSQL `15.20`, so `REVOKE MAINTAIN ON TABLE public.audit_logs` inside the PG >= 17 guard will execute for the first time during an approved PG `17.12` Cloud deployment (`verify_stage4_35_hardening.sql` verifies this automatically post-deploy).
2. **Auth MFA Policy Coupling:** Database `aal2` enforcement fails closed on non-`aal2` JWTs, **assuming** Supabase Auth MFA (TOTP) is configured and enforced for operator accounts prior to provisioning.
3. **Hard-Delete vs Audit FK:** Physical `DELETE FROM public.platform_users` fails whenever historical `audit_logs` rows reference that user via `ON DELETE SET NULL`. Soft deletion (`account_status = 'deleted'`) must remain the sole user-deletion mechanism.
4. **Claim Handoff:** Unclaiming or reassigning a `'under_review'` dispute locked by a suspended/absent moderator is intentionally omitted until M2's explicit admin/moderation workflow.
5. **Rollback Considerations (Forward-Only Strategy):** M1 is additive cleanly (`assigned_moderator_id`, `claimed_at`, helpers, triggers, policies). If rollback were ever required in an emergency before M2 UI launch, a forward-only counter-migration would drop `trg_audit_logs_immutable_*`, drop `claim_exchange_dispute`, and restore prior definitions — **never** delete applied history rows on Cloud. Note rolling back `is_moderator_or_admin()` without MFA enrollment must NOT be done while untrusted/single-factor moderator accounts exist.

---

## 10. Workspace Preservation & Cloud Status

- **Git HEAD:** `4874f3c4e004257d938a66eba182c94e96ad567a` (verified after final edits)
- **`supabase/config.toml` SHA-256:** `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A` (unchanged)
- **Local migration count:** `25` `.sql` files matching `25` local `supabase_migrations.schema_migrations` entries (`open_or_any_disputes = 0`, `active_mod_or_admin = 0`)
- **Cloud Deployment Status:** **NOT DEPLOYED** (`odfnltinkpjwsafvjbon` remains at `24` migrations, `0` moderator accounts, zero remote changes).

---

## 11. Final Audit & Local Readiness Classification

| Item | Classification | Notes |
|---|---|---|
| **M1-A (`aal2` MFA enforcement)** | **PASS** | Local SQL verified across all positive/negative/suspended/ordinary cases. |
| **M1-B (`audit_logs` immutability)** | **PASS** | Row + truncate triggers + privilege revocations verified locally; superuser/owner bypass limitations documented. |
| **M1-C (`claim_exchange_dispute` & scoped `messages` RLS)** | **PASS** | Sequential SQL + two-connection concurrent claim/resolve races passed (`exit 0`). |
| **M1-D (`location_proposals`, `auth_user_id`, `temporary_location_shares`)** | **PASS** | Scoped proposals, self-only `platform_users`, and resolution share scrubbing verified. |
| **PG 17 `MAINTAIN` on `audit_logs`** | **NOT VERIFIED** | Guarded cleanly (`server_version_num >= 170000`); awaiting PG 17 Cloud verification after future authorized deployment. |
| **Cloud Runtime & Moderator E2E** | **BLOCKED** | M1 is local-only and `0` Cloud moderator accounts exist; Cloud migration push & M2 queue/detail RPCs await explicit approval. |

**Recommendation:** **READY FOR BATCH M2** (Moderator Provisioning, Queue & Detail RPCs) locally once approved. Do not deploy M1 to Cloud or create moderator accounts until authorized.
