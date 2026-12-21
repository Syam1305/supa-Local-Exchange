# LocalExchange — Stage 4 Cloud Security Remediation Readiness & Migration Compatibility Report

**Date:** 2026-12-18  
**Workspace:** `C:\Projects\LocalExchange`  
**Target Supabase Cloud Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `PostgreSQL 17.12` · `PostGIS 3.3.7`)  
**Mode:** Strictly Read-Only Audit & Compatibility Review (zero migrations pushed, zero Cloud changes, zero existing migration edits)  
**Final Verdict:** `READY WITH CONDITIONS`

> **Verdict Rationale:** All five pending local security migrations (`M1` through `M6-C`) are linearly ordered, forward-only, PostgreSQL 17 syntax/privilege-compatible by static inspection, and together remediate **`F-CLD-01`** and **`F-CLD-02`** while keeping participant workflows intact. Controlled deployment is **ready subject to operational conditions**: (1) deploying all five migrations atomically in sequence (`M1 -> M2 -> M6-A -> M6-B -> M6-C`), (2) taking a fresh Cloud PostgreSQL 17 `pg_dump -Fc` backup first, (3) executing `REVOKE MAINTAIN` (`>= 170000`) branches via an actual PG 17 dry-run / local PG 17 smoke test once Docker Desktop is running (prior local runs executed on PG `15.20`), and (4) deciding whether to include/follow up with the proposed `F-CLD-03` forward migration ([f_cld_03_blocked_pair_remediation_proposal.md](file:///C:/Projects/LocalExchange/docs/stage4/f_cld_03_blocked_pair_remediation_proposal.md)). Note: this readiness verdict is **not** deployment authorization.

---

## 1. Executive Summary

- **Migration Parity Status:** `24` baseline migrations applied on Cloud (`202611270001`–`20261210160000`); `5` local security migrations pending (`20261211120000`–`20261216170000`); `0` unexpected Cloud-only migrations.
- **Remediation Coverage (`M1`–`M6-C`):** Closes `F-CLD-01` (adds `aal2` MFA enforcement, assignment-scoped moderator RLS across 15 domain/ops tables, dispute claiming ownership, and self-moderation blocks) and `F-CLD-02` (adds `audit_logs` immutability triggers, PG 17 `REVOKE MAINTAIN`, immutable `dispute_assignment_history`, moderator dashboard read RPCs, and admin reassignment/stale-claim recovery RPCs).
- **`F-CLD-03` Investigation:** Confirmed `public.is_blocked_pair(uuid, uuid)` is `SECURITY DEFINER`, executable by `authenticated`, and has 1 RLS policy dependency (`messages_insert_active_non_blocked`) plus 6 `SECURITY DEFINER` RPC callers. None require querying arbitrary third-party pairs. Safe forward remediation proposed separately.
- **`supabase/config.toml` Integrity:** Preserved untouched (`SHA-256: 5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E`).

---

## 2. Current Migration Drift (`supabase migration list --linked`)

| # | Version & File | Cloud Status | Byte Size | SHA-256 Checksum |
|---|---|---|---|---|
| 1–24 | `202611270001` – `20261210160000` | Applied (`24/24`) | — | Baseline parity confirmed |
| 25 | `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` | Pending | `35,737` | `64117266B4B08939477A2E471AA3D172F3B2AFFEE1FD426990BF439AB86FD7DD` |
| 26 | `20261211130000_stage_4_45_m2_moderator_rpcs.sql` | Pending | `24,770` | `667E1F3F7DE952F09B442E896D51124140D83BB81CB36551E47569ABF6AA2CDB` |
| 27 | `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` | Pending | `31,344` | `F09844B4133B3DF1521BFD73CDC3EBAD006F9AA3E4131270B4E291879C63D537` |
| 28 | `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql` | Pending | `33,421` | `C922B69DFF98DBD7C5EEADAA555CD2A182937E942F20EF0CFDB47FF677A6CFB0` |
| 29 | `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql` | Pending | `13,488` | `AF91A6B2703296BE299C20A7FFA1AC93871F71AFC4D45D1C531BFBC738DF842A` |

---

## 3. PostgreSQL 17 Compatibility Findings (Static vs. Executed Evidence)

- **Important Evidence Distinction:**
  - **Executed Previously (Local Docker PG `15.20`):** M1 through M6-C were previously executed and verified on local Docker `PostgreSQL 15.20` (`docs/stage4/stage4_45_m6_a_database_authorization_remediation_report.md` and `stage4_45_m7_production_readiness_and_cloud_deployment_audit.md`), where `>= 170000` conditional `REVOKE MAINTAIN` blocks were bypassed by version check.
  - **Not Executed Live on PG 17 Yet:** Docker Desktop daemon is not running (`DOCKER_EXIT=1`) and `psql` is not on PATH (`PostgreSQL 18` directory present locally, no isolated PG 17 container started). Therefore, PG `17.12` compatibility below is established by **static inspection of every SQL statement** against live Cloud `170012` catalog state.

| Compatibility Area | Assessment | Verified Details across M1–M6-C |
|---|---|---|
| `REVOKE MAINTAIN` (PG 17+) | **Compatible (Static)** | Guarded in M1 (`audit_logs`) & M6-B (`dispute_assignment_history`) with `IF pg_catalog.current_setting('server_version_num')::int >= 170000 THEN EXECUTE 'REVOKE MAINTAIN ON TABLE ... FROM PUBLIC, anon, authenticated';`. Cloud runs `170012`. Note: `REVOKE ALL ON TABLE public.dispute_assignment_history FROM PUBLIC, anon, authenticated` in M6-B also covers table-level PG 17 default grants cleanly prior to `GRANT SELECT`. |
| Roles & Function Privileges | **Compatible (Static)** | Explicit `REVOKE ALL ON FUNCTION ... FROM PUBLIC, anon` + narrow `GRANT EXECUTE ... TO authenticated [, service_role]`. Internal helpers (`_current_jwt_aal`, `prevent_*_mutation`) revoke from `PUBLIC, anon, authenticated`. |
| `SECURITY DEFINER` & `search_path` | **Compatible (Static)** | Every function pins `SET search_path = pg_catalog, public [, extensions]`; all object/operator/built-in calls are qualified or in pinned schemas. Owner stays migration executor (`postgres`). |
| RLS Policy Syntax & Recursion | **Compatible (Static)** | Drop/create idempotent pattern (`DROP POLICY IF EXISTS ...; CREATE POLICY ...`). Predicates delegate cross-table lookups to `STABLE SECURITY DEFINER` helpers (`is_assigned_dispute_moderator_for_*`, `is_admin_non_self_for_dispute`) preventing infinite RLS recursion. |
| Triggers & Append-Only Tables | **Compatible (Static)** | `BEFORE UPDATE OR DELETE ... FOR EACH ROW` + `BEFORE TRUNCATE ... FOR EACH STATEMENT` triggers on `audit_logs` and `dispute_assignment_history` use valid PG 17 PL/pgSQL trigger syntax. |
| Concurrency & Locking | **Compatible (Static)** | Consistent global lock order: `disputes` (`FOR UPDATE`) -> `match_allocations` (`FOR UPDATE`) -> `exchange_sessions` (`FOR UPDATE`) -> `liquidity_intents` (`ORDER BY li.id ASC FOR UPDATE`) -> `user_profiles` (`ORDER BY user_id ASC FOR UPDATE`), preventing AB-BA deadlocks across claim, resolve, reassign, and recover RPCs. |
| Idempotency & Constraints | **Compatible (Static)** | `claim_exchange_dispute`, `resolve_exchange_dispute`, `admin_reassign_exchange_dispute`, `admin_recover_stale_exchange_dispute` use `_idempotency_request_hash` (SHA-256) + `_idempotency_prepare` / `_idempotency_store`. `dispute_assignment_history` enforces state/length `CHECK` constraints and `ON DELETE RESTRICT` FKs. |
| Indexes & Query Bounds | **Compatible (Static)** | All `CREATE INDEX IF NOT EXISTS`; `idx_disputes_status_assigned_created` (M1) + `idx_disputes_queue_order` (M2, adds `id ASC` tiebreaker) + `idx_messages_conv_created_asc` + `LIMIT 201` scan in M6-C keep detail/queue latency bounded. Minor overlap between M1 (`idx_disputes_status_assigned_created`) and M2 (`idx_disputes_queue_order`) is functionally benign on PG 17. |

---

## 4. M1–M6-C Migration Review & Security Invariant Verification

Together, M1 through M6-C satisfy every required moderator & participant security invariant:
- **AAL2 MFA Enforcement:** `_current_jwt_aal()` extracts `aal` exclusively from server-verified JWT settings; `is_moderator_or_admin()`, `is_admin_user()`, `get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail`, `claim_exchange_dispute`, `resolve_exchange_dispute`, and M6-B admin RPCs all reject non-`aal2` sessions (`42501 MFA_REQUIRED`).
- **Assignment-Scoped Dispute Access:** `get_moderator_dispute_detail` and M1/M6-A RLS (`is_assigned_dispute_moderator_for_*`) deny unclaimed `open` disputes and disputes claimed by other moderators using non-enumerating `42501 DISPUTE_ACCESS_DENIED`.
- **Self-Involvement Exclusion:** Enforced in `claim_exchange_dispute`, `resolve_exchange_dispute`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail`, M6-A RLS helpers, and `admin_*` recovery/reassignment RPCs (cannot claim, read, reassign, or resolve any dispute opened by or involving oneself).
- **Participant Workflows Preserved:** Existing participant policies on `platform_users`, `user_profiles`, `liquidity_intents`, `match_requests`, `match_allocations`, `exchange_sessions`, `location_proposals`, `messages`, `disputes`, `user_reports`, `appeals`, `notification_events` retain identical caller/participant predicates.

---

## 5. `F-CLD-01` Remediation Assessment (Before vs. After)

| Object / Control | Before (Live Cloud `odfnltinkpjwsafvjbon`) | After (With `M1`–`M6-C` Applied) | Status |
|---|---|---|---|
| `is_moderator_or_admin()` / `is_admin_user()` | Checks `active` + `role` only (allows `aal1` SMS-only JWT) | Requires `public._current_jwt_aal() = 'aal2'` | **Closed by M1** |
| Direct RLS across 15 domain/ops tables | Blanket `OR is_moderator_or_admin()` on 14 tables; `conversations` open-dispute broad access | `platform_users` own-row only; `liquidity_intents` & `intent_status_history` owner-only; `messages`, `location_proposals`, `disputes`, `user_profiles`, `match_*`, `exchange_sessions`, `reputation_events`, `audit_logs` scoped to `assigned_moderator_id = caller` or non-self `aal2` admin | **Closed by M1 + M6-A** |
| `claim_exchange_dispute` | Missing on Cloud (`disputes` lacks `assigned_moderator_id`, `claimed_at`) | Row-locked claiming (`open` -> `under_review`), self-exclusion, SHA-256 idempotency, audit/timeline log | **Closed by M1** |
| `resolve_exchange_dispute` | Resolves unclaimed `open` disputes directly; lacks `aal2` check; `42501`/`55000`/`P0002` oracle differences | Requires `aal2`, prior claim (`assigned_moderator_id = caller`), non-enumerating `42501 DISPUTE_ACCESS_DENIED`, scrubs `temporary_location_shares` | **Closed by M1 + M6-A** |

---

## 6. `F-CLD-02` Remediation Assessment (Before vs. After)

| Object / Control | Before (Live Cloud `odfnltinkpjwsafvjbon`) | After (With `M1`–`M6-C` Applied) | Status |
|---|---|---|---|
| `public.audit_logs` immutability | Zero DML grants to `authenticated`, but `0` immutability triggers (`pg_trigger = 0`) and no `REVOKE MAINTAIN` | `BEFORE UPDATE OR DELETE` & `BEFORE TRUNCATE` triggers (`prevent_audit_log_mutation()`) + PG 17 `REVOKE MAINTAIN` + dispute-scoped moderator `SELECT` | **Closed by M1 + M6-A** |
| `public.dispute_assignment_history` | Does not exist on Cloud | Append-only table with `UPDATE`/`DELETE`/`TRUNCATE` triggers, `REVOKE MAINTAIN`, non-self `is_admin_user()` SELECT | **Closed by M6-B** |
| Moderator read & admin recovery RPCs | None of `get_my_moderation_capabilities`, `get_moderator_dispute_*`, `admin_*` exist on Cloud | Full M2 + M6-B + bounded `LIMIT 201` (`messages_truncated`) M6-C RPC suite deployed | **Closed by M2 + M6-B + M6-C** |

---

## 7. `F-CLD-03` Detailed Investigation & Proposed Fix

See standalone proposal: [f_cld_03_blocked_pair_remediation_proposal.md](file:///C:/Projects/LocalExchange/docs/stage4/f_cld_03_blocked_pair_remediation_proposal.md).

- **Verified Cloud Facts:** `public.is_blocked_pair(p_user_a uuid, p_user_b uuid)` (`SECURITY DEFINER`, `postgres`-owned, `authenticated` executable) queries `user_blocks` for arbitrary `(p_user_a, p_user_b)`. Used by 1 RLS policy (`messages_insert_active_non_blocked`) and 6 `SECURITY DEFINER` matching/session RPCs; zero Flutter client calls; zero legitimate arbitrary-pair needs.
- **Proposed Remediation:** Do **not** edit applied migration `202611270005`. When approved, apply a forward migration restricting direct `authenticated` calls cleanly (Option A moves helper logic to private `_is_blocked_pair` + `is_conversation_pair_unblocked(conversation_id)`; Option B adds caller-pair guard `current_platform_user_id() IN (p_user_a, p_user_b)` in-place with zero policy edits).

---

## 8. Migration Dependencies & Safe Ordering

Deployment MUST occur sequentially in one controlled window without splitting M1 from M6-A:

1. **`20261211120000` (M1):** Foundation (`_current_jwt_aal`, `aal2` role checks, `audit_logs` triggers, `disputes.assigned_moderator_id` / `claimed_at`, `claim_exchange_dispute`, scoped `messages`/`location_proposals`/`platform_users`). *Warning: Do NOT deploy M1 alone in production without M6-A, because M1 leaves blanket `OR is_moderator_or_admin()` on 13 other tables and `open` resolution unlocked.*
2. **`20261211130000` (M2):** Depends on M1 columns (`assigned_moderator_id`, `claimed_at`) and M1 `_current_jwt_aal()`.
3. **`20261216150000` (M6-A):** Depends on M1 (`assigned_moderator_id`, `is_assigned_dispute_moderator_for_conversation`, `is_moderator_or_admin`, `is_admin_user`); closes M1's remaining 13 blanket policies and enforces claim ownership in `resolve_exchange_dispute`.
4. **`20261216160000` (M6-B):** Depends on M1/M6-A (`disputes.assigned_moderator_id`, `_current_jwt_aal`, `is_admin_user`, SHA-256 idempotency helpers).
5. **`20261216170000` (M6-C):** Depends on M2 (`get_moderator_dispute_detail` + `idx_messages_conv_created_asc`).
6. *(Optional when approved)* Forward `F-CLD-03` migration (`is_blocked_pair` hardening) — independent of M1–M6-C and safe anytime after baseline `20261210160000`.

---

## 9. Rollback Considerations (Critical Safety Warnings)

- **Supabase CLI Has No Safe Automated Down-Migration for M1–M6-C:**
  - Rolling back **M1** or **M6-A** to pre-deployment definitions would **reintroduce broad non-`aal2` moderator access and 14 blanket RLS bypasses** and is **unsafe** if any Cloud moderator account exists.
  - Rolling back **M6-B** (`DROP TABLE dispute_assignment_history`) destroys assignment audit records.
  - Dropping `disputes.assigned_moderator_id` / `claimed_at` causes M2/M6-A/Flutter moderation screens to fail.
- **Safe Recovery Strategy:**
  1. Take a fresh `pg_dump -Fc` PG 17 backup of `odfnltinkpjwsafvjbon` immediately before `db push`.
  2. Verify `moderator_account_count = 0` before and during deployment so no moderator actions depend on intermediate state.
  3. On deployment failure, fail forward with a corrective migration (while keeping `moderator_account_count = 0`), or restore from the pre-deployment PG 17 snapshot during a maintenance freeze.

---

## 10. Deployment Readiness Checklist (For Future Authorized Window)

- [ ] **Backup:** Capture fresh `pg_dump -Fc` Cloud PG 17 backup (`C:\LocalExchangeBackups\...`) + verify `pg_restore --list` exit `0` + verify free disk space. *(Note: existing `20261211` dump predates Stage 4.44 + `LEX-MEFAUF`.)*
- [ ] **Project Ref Lock:** Confirm `odfnltinkpjwsafvjbon` (`praasad1305's Project`) and `supabase/config.toml` untouched (`5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E`).
- [x] **Checksum Verification:** Verify SHA-256 of all 5 pending files matches §2 above.
- [ ] **PG 17 Smoke Execution:** Start Docker Desktop and execute an isolated local PG 17 `REVOKE MAINTAIN` + M1–M6-C dry-run (`supabase db push --remote=odfnltinkpjwsafvjbon --dry-run` before actual push).
- [ ] **Atomic Deployment:** Run `supabase db push --remote=odfnltinkpjwsafvjbon --skip-vault --yes` applying M1 -> M2 -> M6-A -> M6-B -> M6-C together (`moderator_account_count = 0`).
- [ ] **Post-Deploy Cloud Schema & RLS Checks (`--read-only`):**
  - Confirm `29` applied migrations, `26/26` `public` tables with RLS enabled, `0` blanket `OR is_moderator_or_admin()` policies in `pg_policies`, `_current_jwt_aal()` in `is_moderator_or_admin()`, `trg_audit_logs_immutable_row` + `trg_dispute_assignment_history_immutable_row` present, `MAINTAIN` revoked on `audit_logs` & `dispute_assignment_history`.
- [ ] **Post-Deploy Privilege Checks:** Confirm `anon=False, public=False` on all RPCs except `health_ping()`, `authenticated=False` on `_current_jwt_aal()`, `prevent_*`, and `_idempotency_*`, and `authenticated=True` on M2/M6-B/M6-C read/admin RPCs (fail closed on role/AAL2).
- [ ] **Participant Regression Verification:** Verify existing participants (`LEX-XKMTU3`, `LEX-MEFAUF`) can restore session, load Home/Profile, and run matching without errors.
- [ ] **Post-Deploy Live Auth/Isolation Gates (Requires Separate Credentials/Accounts):**
  - **Two-User Authenticated Cross-Account RLS:** Requires two non-impersonated authenticated participant JWT sessions (`User A` vs. `User B`).
  - **Cloud Moderator Auth/MFA & AAL2 E2E:** Requires verifying Supabase Dashboard -> Auth -> MFA (`TOTP` enroll/verify enabled) AND explicit approval to provision a dedicated TOTP-enrolled Cloud moderator account (`runbook` in `docs/stage4/moderator_provisioning_and_revocation_runbook.md`).

---

## 11. Remaining Blockers

1. **Docker Desktop Offline During Audit:** Prevented running an isolated local PG 17 container test for the `>= 170000` `REVOKE MAINTAIN` branches (verified statically; prior local suite ran on PG `15.20`).
2. **Dual Non-Impersonated Participant Sessions Unavailable:** Required for live two-user cross-account PostgREST/RPC isolation acceptance.
3. **Zero Cloud Moderator Accounts & Unverified Cloud TOTP MFA Setting:** Deliberately preserved; required only when authorizing post-deploy moderator activation.
4. **Fresh Pre-Deploy Cloud Backup Needed:** Existing `20261211_072755` dump is stale relative to Stage 4.44 and `LEX-MEFAUF`.

---

## 12. Exact Verification Commands & Results Executed in This Audit

| Command / Check | Outcome | Details |
|---|---|---|
| `npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes migration list --linked` | **PASS (`exit 0`)** | Confirmed `24` applied Cloud migrations (`202611270001`–`20261210160000`) and `5` local pending (`20261211120000`–`20261216170000`); `0` Cloud-only migrations. |
| File hash verification (`20261211*`, `20261216*`, `supabase/config.toml`) | **PASS (`exit 0`)** | Recorded exact byte sizes and SHA-256 digests (§2); `config.toml` preserved (`5D05C952...`). |
| `docker images` | **FAIL (`exit 1`)** | Docker Desktop daemon not running (`dockerDesktopLinuxEngine` pipe absent). |
| `supabase db query --remote=odfnltinkpjwsafvjbon --read-only` (`is_blocked_pair` callers & policies) | **PASS (`exit 0`)** | Confirmed 1 RLS policy (`messages_insert_active_non_blocked`) and 6 `SECURITY DEFINER` RPC callers on Cloud. |
| `Select-String ... is_blocked_pair` across `supabase/migrations/*.sql` & `lib/**/*.dart` | **PASS (`exit 0`)** | Confirmed `0` Flutter calls and exact SQL caller list matching live Cloud. |
| `git status --short` | **PASS (`exit 0`)** | Confirmed all pre-existing uncommitted work preserved; `C:\LocalExchangeBackups` dumps intact. |
