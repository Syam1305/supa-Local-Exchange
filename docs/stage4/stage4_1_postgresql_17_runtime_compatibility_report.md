# LocalExchange — Stage 4.1 PostgreSQL 17 Runtime Compatibility Verification Report

**Stage:** 4.1 (PostgreSQL 17 Runtime Compatibility Verification)  
**Workspace:** `C:\Projects\LocalExchange`  
**Date:** 2026-12-18  
**Final Verdict:** **PASS WITH CONDITIONS**

---

## 1. Executive Summary

All five pending LocalExchange security migrations (`M1`, `M2`, `M6-A`, `M6-B`, `M6-C`) were executed sequentially in an isolated, disposable **PostgreSQL 17.12** Docker container (`lex_pg17_isolated`) initialized with all 24 Cloud-parity baseline migrations. Every pending migration applied cleanly with exit code `0`, including PostgreSQL 17's stricter `MAINTAIN` privilege revocation (`REVOKE MAINTAIN`), immutability triggers, RLS policies, constraints, indexes, and RPC grants.

After aligning `auth.users` inside `lex_pg17_isolated` with the columns added at runtime by GoTrue (`v2.199.0`), **19 of 20** local SQL verification suites passed on PostgreSQL 17.12 (the single failure is the historical `verify_stage2_schema.sql` table-count assertion expecting 25 `public` tables instead of 26 after M6-B added `public.dispute_assignment_history`), and **3 of 3** genuine multi-connection concurrency races in the M6-B concurrency suite passed. Supabase Cloud (`odfnltinkpjwsafvjbon`), the local PostgreSQL 15.20 container (`supabase_db_local_exchange`), `supabase/config.toml`, and all existing migration files remained completely untouched.

---

## 2. Phase 1 — Docker & PostgreSQL 17 Image Readiness

Verified on Windows PowerShell prior to container provisioning:

| Check | Result | Observed Evidence |
| :--- | :--- | :--- |
| `docker version` | PASS (`exit 0`) | Docker Client `29.9.3`; Docker Server `Docker Desktop 4.100.1 (247138)`, `OSType=linux`, `Architecture=x86_64` |
| `docker info` | PASS (`exit 0`) | Docker Engine healthy and responsive |
| PG 17 Image Pull | PASS (`exit 0`) | `public.ecr.aws/supabase/postgres:17.12.0.002` |
| Image Digest | Verified | `sha256:0b64586fb84124b9070525a6528616594a1aa84a75d84cd4c3d43acc8de3ba92` |

---

## 3. Phase 2 — Test Environment Isolation & Version Proof

A disposable container named `lex_pg17_isolated` was created using `public.ecr.aws/supabase/postgres:17.12.0.002` with strict isolation controls:

- **Zero host port exposure:** Launched with no `-p` / `--publish` bindings.
- **Ephemeral credentials:** Initialized with an in-memory random password (never logged or saved to files).
- **Read-only migration/test mount:** `C:\Projects\LocalExchange\supabase` mounted read-only at `/lex_supabase:ro`.
- **No reuse or impact on existing containers:** `supabase_db_local_exchange` (`public.ecr.aws/supabase/postgres:15.20.0.006`) remained untouched and healthy throughout.
- **PostgreSQL 17 Version Proof inside `lex_pg17_isolated`:**
  - `version()` = `PostgreSQL 17.12 on x86_64-pc-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit`
  - `server_version_num` = `170012`
  - Core roles verified: `anon`, `authenticated`, `postgres`, `service_role`, `supabase_auth_admin`
  - Core schemas verified: `auth`, `extensions`, `public`
  - `pg_cron` preloaded via `shared_preload_libraries` (`cron.database_name = 'postgres'`)

**Container Cleanup Verification:** After completing all SQL tests, concurrency races, and catalog checks, the disposable container was forcefully removed (`docker rm -f lex_pg17_isolated`, `RM_EXIT=0`), and `docker ps -a` confirmed zero remaining `lex_pg17_isolated` or scratch containers.

---

## 4. Baseline Construction & Verification (24 Cloud-Parity Migrations)

The five pending migrations depend on the complete 24-migration Cloud baseline (`202611270001_extensions_and_helpers.sql` through `20261210160000_stage_4_42_idempotency_retention_and_sha256.sql`). Every baseline migration was executed sequentially via `psql -v ON_ERROR_STOP=1` inside `lex_pg17_isolated`:

- **Baseline Execution:** All **24/24** baseline migrations exited with code `0`.
- **Post-Baseline Catalog Parity (Matching Cloud `odfnltinkpjwsafvjbon`):**
  - `public` tables: `25` (`25` with RLS enabled)
  - `public` functions: `39`
  - Extensions: `postgis 3.3.7`, `pgcrypto 1.3`, `uuid-ossp 1.1`, `pg_cron 1.6.4`
  - Scheduled `cron.job` entries:
    1. Job `1`: `lex_expire_stale_lifecycle_records` (`* * * * *`) — `SELECT public.expire_stale_lifecycle_records();` (`active=true`)
    2. Job `2`: `lex_cleanup_expired_idempotency_keys` (`0 * * * *`) — `SELECT public.cleanup_expired_idempotency_keys(5000);` (`active=true`)

---

## 5. Phase 3 — Pending Migration Execution & Object Verification

All five pending migrations executed sequentially via `psql -v ON_ERROR_STOP=1` in exact deployment order:

| Order | Migration File | Initial Apply (`EXIT`) | Direct Re-run Idempotency (`EXIT`) | Notes |
| :---: | :--- | :---: | :---: | :--- |
| 1 | `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` | `0` (PASS) | `3` (Non-idempotent raw re-run) | Line 472 fails on raw re-run (`policy "platform_users_select_own" for table "platform_users" already exists`); normal single execution via `supabase_migrations.schema_migrations` succeeds cleanly |
| 2 | `20261211130000_stage_4_45_m2_moderator_rpcs.sql` | `0` (PASS) | `0` (Idempotent) | Re-runnable without errors |
| 3 | `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` | `0` (PASS) | `0` (Idempotent) | Re-runnable without errors |
| 4 | `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql` | `0` (PASS) | `0` (Idempotent) | Re-runnable without errors |
| 5 | `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql` | `0` (PASS) | `0` (Idempotent) | Re-runnable without errors |

### Post-Migration PostgreSQL 17 Object & Privilege Verification

- **Schema & Function Counts:** `public_tables = 26` (`26` with RLS enabled); `public_funcs = 55`.
- **PostgreSQL 17 `MAINTAIN` Privilege Behavior:**
  - Migration `DO` blocks executed `REVOKE MAINTAIN` cleanly on PG 17.
  - `has_table_privilege(role, table, 'MAINTAIN')` verified `false` across `authenticated`, `anon`, and `public` on `public.audit_logs`, `public.dispute_assignment_history`, and `public.user_reports`.
  - Exact `relacl`:
    - `public.audit_logs`: `{postgres=arwdDxtm/postgres,authenticated=r/postgres,service_role=arwdDxtm/postgres}`
    - `public.dispute_assignment_history`: `{postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres,authenticated=r/postgres}`
- **Immutability Triggers Verified (`pg_trigger`):**
  - `public.audit_logs`: `trg_audit_logs_immutable_row` (`BEFORE DELETE OR UPDATE ... FOR EACH ROW EXECUTE FUNCTION prevent_audit_log_mutation()`), `trg_audit_logs_immutable_truncate` (`BEFORE TRUNCATE ... FOR EACH STATEMENT EXECUTE FUNCTION prevent_audit_log_mutation()`)
  - `public.dispute_assignment_history`: `trg_dispute_assignment_history_immutable_row` (`BEFORE DELETE OR UPDATE ... FOR EACH ROW EXECUTE FUNCTION prevent_dispute_assignment_history_mutation()`), `trg_dispute_assignment_history_immutable_truncate` (`BEFORE TRUNCATE ... FOR EACH STATEMENT EXECUTE FUNCTION prevent_dispute_assignment_history_mutation()`)
- **Constraints Verified (`pg_constraint`):** All foreign keys (`ON DELETE RESTRICT` on `dispute_assignment_history`, participant/allocation FKs on `disputes`) and `CHECK` constraints (`chk_dispute_assignment_history_target_state`, `disputes_status_check`, `disputes_reason_code_check`, `disputes_description_check`, `dispute_assignment_history_reason_check`) present.
- **Indexes Verified (`pg_indexes`):** `dispute_assignment_history_pkey`, `idx_dispute_assignment_history_admin_created`, `idx_dispute_assignment_history_dispute_created`, `idx_disputes_assigned_created`, `idx_disputes_queue_order`, `idx_disputes_status_assigned_created`.
- **RLS Policies Verified (`pg_policies`):** `audit_logs_select_mod_or_admin`, `dispute_assignment_history_select_admin`, `disputes_select_participants_or_mod`, `location_proposals_select_participants_or_mod`, `messages_insert_active_non_blocked`, `messages_select_participant`, `messages_update_soft_delete_own`, `temp_location_shares_select_scoped`, `user_reports_insert_reporter`, `user_reports_select_reporter_or_mod`.
- **Function Grants & `SECURITY DEFINER` Verified (`pg_proc`):** All 16 moderator/dispute/assignment/admin functions verified `SECURITY DEFINER` with `authenticated=true`, `anon=false`, `public=false`; both trigger functions (`prevent_audit_log_mutation()`, `prevent_dispute_assignment_history_mutation()`) verified `SECURITY DEFINER` with `authenticated=false`, `anon=false`, `public=false`.

---

## 6. Phase 4 — SQL Regression & Concurrency Verification

### 6.1 Initial Baseline-Image Run vs. GoTrue `auth.users` Column Alignment

1. **Initial SQL Run (Uncovered Gap):** Running all 20 `.sql` suites directly against `public.ecr.aws/supabase/postgres:17.12.0.002` returned **0/20 passed**:
   - `verify_stage2_schema.sql` failed at line 77 (`Expected 25 tables in public schema, found 26`).
   - All 19 remaining suites failed on test-fixture `INSERT INTO auth.users (...)` statements referencing `phone` or `email_confirmed_at`.
   - **Root Cause:** The standalone `postgres:17.12` container only runs database `initdb` and does not run the `GoTrue` authentication service migrations (which run in `supabase_auth_local_exchange` on the local full stack and in Cloud Auth on `odfnltinkpjwsafvjbon`).
2. **Test-Fixture Schema Alignment inside `lex_pg17_isolated` Only:** Under `SET ROLE supabase_auth_admin`, the missing GoTrue columns (`email_confirmed_at`, `email_change_token_new`, `phone`, `phone_confirmed_at`, `phone_change`, `phone_change_token`, `phone_change_sent_at`, `email_change_token_current`, `email_change_confirm_status`, `banned_until`, `reauthentication_token`, `reauthentication_sent_at`, `is_sso_user`, `deleted_at`, `is_anonymous`) matching `supabase_db_local_exchange` were added to `auth.users` solely inside the disposable container (`ALTER_EXIT=0`).

### 6.2 SQL Regression Suite Results (Executed on PG 17.12)

Result after isolated `auth.users` GoTrue column alignment: **19 PASSED, 1 FAILED (20 Total)**

| Test File | Result (`exit`) | Scope / Notes |
| :--- | :---: | :--- |
| `verify_stage2_schema.sql` | **FAIL (`3`)** | Line 77: `ERROR: Expected 25 tables in public schema, found 26` — expected historical assertion failure because M6-B added `public.dispute_assignment_history` |
| `verify_stage4_35_hardening.sql` | **PASS (`0`)** | Core security hardening & RLS boundaries |
| `verify_stage4_39_batch1.sql` | **PASS (`0`)** | Report limits, allocation idempotency, cron scheduling |
| `verify_stage4_39_batch2_disputes.sql` | **PASS (`0`)** | Participant dispute opening & lifecycle safety |
| `verify_stage4_40_intent_idempotency.sql` | **PASS (`0`)** | Intent update/pause/cancel idempotency |
| `verify_stage4_42_idempotency_retention.sql` | **PASS (`0`)** | TTL expiry rejection & SHA-256 fingerprinting |
| `verify_stage4_45_m1_moderator_hardening.sql` | **PASS (`0`)** | Moderator AAL2 checks, self-moderation prevention, audit log immutability (`UPDATE`/`DELETE`/`TRUNCATE` blocked), RLS scoping |
| `verify_stage4_45_m2_moderator_rpcs.sql` | **PASS (`0`)** | `get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail` |
| `verify_stage4_45_m6_a_authorization_remediation.sql` | **PASS (`0`)** | Assignment-scoped access, unclaimed resolution rejection, self-involved moderator/admin blocking on `disputes` & detail/queue |
| `verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql` | **PASS (`0`)** | Admin reassignment, stale-claim recovery, append-only `dispute_assignment_history` immutability & RLS/grant lockdown |
| `verify_stage4_45_m6_c_detail_truncation_metadata.sql` | **PASS (`0`)** | 100-message truncation boundary & metadata fields in `get_moderator_dispute_detail` |
| `verify_stage4_notification_permissions.sql` | **PASS (`0`)** | Notification permissions & boundaries |
| `verify_stage4_overdue_intent_fix.sql` | **PASS (`0`)** | Overdue intent handling |
| `verify_stage4_phase1_identity.sql` | **PASS (`0`)** | Identity provisioning & profile RPCs |
| `verify_stage4_phase2_intents.sql` | **PASS (`0`)** | Intent CRUD & validation |
| `verify_stage4_phase3_discovery.sql` | **PASS (`0`)** | Discovery & PostGIS radius/blocking rules |
| `verify_stage4_phase4_matching.sql` | **PASS (`0`)** | Match requests & reservations |
| `verify_stage4_phase5_lifecycle.sql` | **PASS (`0`)** | Allocation completion & cancellation |
| `verify_stage4_phase6_final.sql` | **PASS (`0`)** | Final lifecycle & reputation protections |
| `verify_stage4_phase7_exchange_session.sql` | **PASS (`0`)** | Exchange session, venue proposals, chat |

### 6.3 Multi-Connection Concurrency Suite Results (Executed on PG 17.12)

Executed via an ephemeral scratch adaptation (`scratch\verify_m6b_conc_pg17.ps1`) of `supabase/tests/verify_stage4_45_m6_b_concurrency.ps1` pointing exclusively at `lex_pg17_isolated` (`CONC_EXIT=0`, scratch DB `lex_m6b_conc_verify` dropped afterward): **3/3 Races PASSED**

| Race | Connections (`pg_backend_pid`) | Verified Behavior on PostgreSQL 17.12 |
| :--- | :---: | :--- |
| **Race 1:** Two admins concurrently reassign `disp1` to the same target (`Mod B`) | `3685` vs `3692` | Serialized across connections; Connection 1 succeeded, Connection 2 rejected with `SAME_ASSIGNED_MODERATOR`; `1` history row + `1` `dispute.reassigned` audit row persisted |
| **Race 2:** Two admins concurrently reassign `disp1` to different targets (`Mod C` then `Mod B`) | `3728` vs `3742` | Both serialized cleanly; `3` continuous `dispute_assignment_history` rows persisted; `disputes.assigned_moderator_id` matched last `new_moderator_id` (`Mod B`) |
| **Race 3:** Two admins concurrently recover stale `disp2` | `3771` vs `3778` | Connection 1 recovered dispute to `open` (`assigned_moderator_id = NULL`); Connection 2 serialized and rejected with `DISPUTE_NOT_ASSIGNED`; `1` history row persisted |

### 6.4 Tests Not Executed on PostgreSQL 17 (External Service Dependency)

The following scripts in `supabase/tests/` were **NOT executed** inside `lex_pg17_isolated` because they require a live GoTrue HTTP server endpoint (`verify_stage4_45_m6_c_gotrue_aal2_integration.ps1` and `verify_stage4_45_m6_d_gotrue_aal2.ps1` test end-to-end GoTrue MFA/TOTP HTTP JWT minting against the local PG 15 stack rather than pure PostgreSQL 17 runtime execution). Database-level JWT `aal='aal2'` claim enforcement in PostgreSQL 17 was verified directly via SQL tests above.

---

## 7. Phase 5 — `F-CLD-03` (`public.is_blocked_pair`) PostgreSQL 17 Follow-Up

`F-CLD-03` remains **unimplemented** per project instructions. Live inspection of `public.is_blocked_pair(p_user_a uuid, p_user_b uuid)` inside `lex_pg17_isolated` confirmed:

- `LANGUAGE sql`, `STABLE`, `SECURITY DEFINER`, owned by `postgres`, `SET search_path TO 'pg_catalog', 'public', 'extensions'`.
- Privileges: `authenticated = true`, `anon = false`, `public = false`.
- Referenced by `1` RLS policy (`public.messages:messages_insert_active_non_blocked`) and `6` `SECURITY DEFINER` RPCs (`confirm_exchange_completion`, `create_match_request`, `discover_compatible_intents`, `propose_meeting_point`, `respond_to_match_request`, `respond_to_meeting_proposal`).

**Conclusion:** PostgreSQL 17.12 introduces **no changes** to the assumptions, caller model, or risk trade-offs documented in `docs/stage4/f_cld_03_blocked_pair_remediation_proposal.md` (`Option A` vs. `Option B`).

---

## 8. Integrity, Preservation & Non-Modification Confirmation

- **Supabase Cloud (`odfnltinkpjwsafvjbon`):** **Not modified.** Zero migrations pushed, zero SQL executed against Cloud, zero Auth/RLS/role/user/Twilio changes.
- **Local PG 15 Stack (`supabase_db_local_exchange`):** Preserved completely intact.
- **Migration & Config Preservation:** Zero edits to existing migration files. `supabase/config.toml` SHA-256 confirmed unchanged (`5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E`).
- **Git Discipline:** Zero commits, resets, pushes, stashes, or file deletions.

---

## 9. Conditions Summary & Next-Phase Recommendation

### Verdict Rationale: **PASS WITH CONDITIONS**

All five pending security migrations (`M1`, `M2`, `M6-A`, `M6-B`, `M6-C`), PostgreSQL 17 `MAINTAIN` revocations, SQL security assertions, and multi-connection concurrency locking passed runtime verification on PostgreSQL 17.12. The verdict is **PASS WITH CONDITIONS** due to four explicitly documented facts:

1. Isolated PG 17 test execution required adding the 15 runtime GoTrue `auth.users` columns inside `lex_pg17_isolated` because standalone `postgres:17.12` does not run GoTrue startup migrations (live Cloud Auth already provides these columns).
2. `verify_stage2_schema.sql` failed its outdated hardcoded 25-table count (`26` tables expected once M6-B creates `public.dispute_assignment_history`).
3. M1 (`20261211120000`) is safe for single tracked `supabase db push` application, not raw `psql` re-execution (would fail on existing `platform_users_select_own` policy).
4. Live GoTrue HTTP AAL2 scripts (`m6_c`/`m6_d` `.ps1`) require full GoTrue+Kong runtime outside a DB-only PG 17 container, and `F-CLD-03` (`is_blocked_pair`) decision (`Option A`/`Option B` or defer) remains open.

### Recommended Next Step (Pending Explicit User Approval)

1. Decide whether to include an `F-CLD-03` (`public.is_blocked_pair`) hardening migration before Cloud push or defer it to a subsequent minor patch.
2. Refresh or document the historical 25-table expectation in `verify_stage2_schema.sql` if desired for future regression runs.
3. Proceed only upon explicit authorization to controlled Cloud staging migration deployment (`M1` -> `M2` -> `M6-A` -> `M6-B` -> `M6-C`) with pre-deployment backup and post-deployment Cloud verification.
