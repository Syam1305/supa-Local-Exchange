# LocalExchange — Stage 4.2 PostgreSQL 17 Test Closure & `F-CLD-03` Remediation Design Report

**Stage:** 4.2 (PostgreSQL 17 Test Closure & `F-CLD-03` Remediation Design)  
**Workspace:** `C:\Projects\LocalExchange`  
**Date:** 2026-12-18  
**Final Verdict:** **PASS**

---

## 1. Executive Summary

All Stage 4.1 verification gaps have been closed in an isolated, disposable **PostgreSQL 17.12 + GoTrue v2.199.0 + PostgREST v16.6** environment without touching Supabase Cloud (`odfnltinkpjwsafvjbon`), the local PG 15.20 stack (`supabase_db_local_exchange`), existing migrations, or `supabase/config.toml`:

1. **Phase A (`verify_stage2_schema.sql`):** Replaced the outdated hardcoded `= 25` table-count assertion with named checks verifying all 25 core Stage 2 tables, `>= 25` total `public` tables, RLS enabled across **all** `public` tables (`0` un-RLS tables), `PRIMARY KEY` constraints across all 25 core tables, key `liquidity_intents` `CHECK` constraints, `approx_location geography(Point,4326)`, `BIGINT` `_paise` columns, hardened `SECURITY DEFINER` `search_path`, and `0` `anon`/`PUBLIC` table grants.
2. **Phase B (GoTrue v2.199.0 + PostgREST v16.6 on PG 17.12):** Established an isolated private Docker bridge (`lex_pg17_net`) running `lex_pg17_isolated` (`postgres:17.12.0.002`), `lex_gotrue_pg17` (`gotrue:v2.199.0`), `lex_rest_pg17` (`postgrest:v16.6`), and `lex_node_pg17` (`postgres-meta:v1.1.0`) with zero exposed host ports and ephemeral credentials. GoTrue automatically applied its `auth.*` migrations onto PG 17.12 (`35` `auth.users` columns including `phone` and `email_confirmed_at`), and both `M6-C` and `M6-D` real HTTP + TOTP + AAL2 suites passed end-to-end (`exit 0`).
3. **Phase C (`F-CLD-03` Remediation Design):** Evaluated Option A vs Option B across all nine architectural dimensions, selected **Option A**, authored a standalone review-only forward migration draft at `docs/stage4/proposals/20261218000000_stage_4_2_f_cld_03_option_a_draft.sql` (not in `supabase/migrations/`), and verified it runtime + regression on PostgreSQL 17.12 (`exit 0`).
4. **Phase D (Final Verification):** Executed `20/20` SQL regression suites (`PASSED=20 FAILED=0`), `3/3` multi-connection M6-B concurrency races (`CONC_EXIT=0`), `M6-C` (`exit 0`), `M6-D` (`exit 0`), and `git --no-pager diff --check` (`exit 0`), followed by clean removal of all disposable containers and networks.

---

## 2. Phase A — `supabase/tests/verify_stage2_schema.sql` Closure

### Root Cause
`supabase/tests/verify_stage2_schema.sql` was written against the original 25-table Stage 2 schema and hardcoded `IF v_table_count <> 25` and `IF v_rls_enabled_count <> 25`. Once Stage 4.45 M6-B (`20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql`) added `public.dispute_assignment_history`, the database legitimately had `26` `public` tables (`26/26` with RLS enabled), causing false-positive failure (`exit 3`).

### Original vs. Updated Expectations

| Assertion | Original Expectation | Updated Expectation (Local-Only Change) |
| :--- | :--- | :--- |
| Public tables | Hardcoded `v_table_count = 25` | All 25 named Stage 2 core tables must exist **AND** total `public` tables `>= 25` |
| RLS coverage | Hardcoded `v_rls_enabled_count = 25` | Zero `public` tables with `relrowsecurity = false` (covers all 26+ tables automatically) |
| Constraints & types | Implicit existence; `PostGIS` extension only; `_paise` `BIGINT` | Explicit `PRIMARY KEY` on all 25 core tables; `chk_liquidity_intents_opposite_types`, `chk_liquidity_intents_capacity_invariant`, `chk_liquidity_intents_window`; `liquidity_intents.approx_location` is `geography(Point,4326)`; `PostGIS`; `_paise` `BIGINT` |
| Security helpers & anon | `SECURITY DEFINER` `search_path` (no `pg_temp`, includes `pg_catalog`); `anon`/`PUBLIC` grants = `0` | Preserved unchanged |

### Re-Run Result on PostgreSQL 17.12
- `verify_stage2_schema.sql`: **PASS (`exit 0`)** after GoTrue `auth.*` migration alignment and 29 total LocalExchange migrations (`26` total `public` tables, `26/26` RLS enabled).

---

## 3. Phase B — Isolated PostgreSQL 17.12 + GoTrue v2.199.0 + PostgREST v16.6 Integration

### Stack Architecture (Fully Isolated, Zero Host Ports)
- Network: ephemeral bridge `lex_pg17_net` (removed after test completion).
- Database: `lex_pg17_isolated` (`public.ecr.aws/supabase/postgres:17.12.0.002`, `server_version_num = 170012`), 29 active migrations applied (`24` baseline + `5` pending `M1`..`M6-C`).
- Auth: `lex_gotrue_pg17` (`public.ecr.aws/supabase/gotrue:v2.199.0`, `GOTRUE_MFA_TOTP_ENROLL_ENABLED=true`, `GOTRUE_MFA_TOTP_VERIFY_ENABLED=true`), automatically initialized all GoTrue migrations on PG 17.12 (`35` `auth.users` columns verified; `/health` HTTP `200`).
- REST API: `lex_rest_pg17` (`public.ecr.aws/supabase/postgrest:v16.6`, `PGRST_DB_SCHEMAS=public,extensions`), `/rpc/health_ping` HTTP `200`.

### Executed GoTrue Integration Results (`M6-C` & `M6-D` Scratch Runners on PG 17.12)

Using ephemeral adaptations `verify_m6c_gotrue_pg17.ps1` and `verify_m6d_gotrue_pg17.ps1` (direct container-to-container URLs inside `lex_pg17_net`, leaving repo `verify_stage4_45_m6_c_gotrue_aal2_integration.ps1` and `verify_stage4_45_m6_d_gotrue_aal2.ps1` untouched):

| Verification Capability | Observed Result on PG 17.12 Stack | Evidence Summary |
| :--- | :---: | :--- |
| GoTrue Health & Signup (`AAL1`) | **PASS** | `/health` `200 v2.199.0`; signup/password login minted `role=authenticated`, `aal=aal1` |
| Synthetic Provisioning & Profile | **PASS** | `/rpc/provision_user` `200`, `/rpc/update_my_profile` `200` |
| Participant Operations & Mod Denial (`AAL1`) | **PASS** | Participant `get_my_liquidity_intents` (`200`), `get_my_match_requests` (`200`), `get_my_moderation_capabilities` (`200`, `reason=not_moderator`), queue/detail RPCs rejected (`403`, `42501 FORBIDDEN_MODERATOR_ONLY`) |
| `AAL1` Moderator Blocking | **PASS** | Moderator at `aal1`: capabilities `can_access_moderation=false`, `reason=mfa_required`; queue & detail RPCs rejected (`403`, `42501 MFA_REQUIRED`) |
| Real TOTP Enrollment, Challenge & Verify | **PASS** | `POST /factors` `200` (`type=totp`, secret/QR/URI present in memory); challenge + TOTP verify promoted factor to `verified` (`user_status=200`, `factor_state=verified`) |
| Genuine `AAL2` Session Minting | **PASS** | Fresh password `AAL1` -> verified factor challenge + TOTP code -> `200` JWT with `aal=aal2`, `amr=password,totp` |
| `AAL2` Capabilities, Queue, Detail & Direct RLS | **PASS** | `get_my_moderation_capabilities`: `reason=authorized`, `claim=true`, `resolve=true`; queue returned only assigned dispute (`count=1`); assigned detail `200` (`msg_count=1`, `truncated=false`, `limit=200`); unassigned & self-involved details `403 DISPUTE_ACCESS_DENIED`; direct `GET /disputes` exposed assigned row at `AAL2` and denied it at `AAL1` (`aal1_has_assigned=false`) |
| Logout Invalidation & Fresh Login `AAL1` Downgrade | **PASS** | `POST /logout` `204` -> `GET /user` with revoked `AAL2` token `403`; fresh password login issued `jwt_aal=aal1`, capabilities `mfa_required`, queue & detail `403` |

Both scripts exited `0` (`M6C_EXIT=0`, `M6D_EXIT=0`).

---

## 4. Phase C — `F-CLD-03` (`public.is_blocked_pair`) Option Comparison & Design

Reference baseline: `docs/stage4/f_cld_03_blocked_pair_remediation_proposal.md` (`public.is_blocked_pair(UUID, UUID)` is `SECURITY DEFINER`, `postgres`-owned, `authenticated` currently holds `EXECUTE`, referenced by 1 RLS policy `messages_insert_active_non_blocked` and 6 `SECURITY DEFINER` RPCs, with `0` Flutter client calls and `0` SQL test direct calls).

### Option A vs. Option B Technical Comparison

| Criterion | **Option A (Private Schema Helper + Scoped `messages` RLS + Revoked `authenticated` Execute)** | Option B (In-Place `auth.uid()` Guard Inside `public.is_blocked_pair`) |
| :--- | :--- | :--- |
| **Caller authorization** | Eliminates **all** direct client RPC probing (`authenticated`/`anon`/`PUBLIC` revoked -> `42501 permission denied for function is_blocked_pair`). Stops both third-party `(B, C)` probing **and** unsolicited `(caller, victim)` probing. Conversation helper `is_conversation_pair_unblocked(conversation_id)` requires active membership in `conversation_participants`, returning `false` otherwise (no oracle). | Stops third-party `(B, C)` probing, **but** still allows any authenticated user holding another user's `platform_users.id` UUID to query `(caller, victim)` via `/rest/v1/rpc/is_blocked_pair`, creating a silent-block oracle that contradicts `"user_blocks (blocked user NEVER sees block rows)"`. |
| **`SECURITY DEFINER` behavior** | `private.is_blocked_pair(UUID, UUID)` (`LANGUAGE sql STABLE SECURITY DEFINER`, owned by `postgres`, `SET search_path = pg_catalog, public, extensions`) is accessible only to `postgres` / `service_role`. `public.is_conversation_pair_unblocked(UUID)` (`SECURITY DEFINER`) runs the block check inside `postgres` only after validating caller membership. | `public.is_blocked_pair` remains callable directly by `authenticated` with runtime `PL/pgSQL` `auth.uid()` checks branching between `auth.uid() IS NOT NULL`, `moderator/admin`, and `service_role`. |
| **Private schema access** | Creates `private` schema with `REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated; GRANT USAGE ... TO postgres, service_role`. Outside PostgREST's `PGRST_DB_SCHEMAS=public,extensions`, so `private.is_blocked_pair` is unreachable over HTTP or SQL client roles. | Keeps everything in `public` (exposed in PostgREST). |
| **RLS policy compatibility** | Replaces `messages_insert_active_non_blocked` `WITH CHECK` expression on `public.messages` cleanly to invoke `public.is_conversation_pair_unblocked(conversation_id)` instead of `is_blocked_pair(...)`. | Keeps `messages_insert_active_non_blocked` unchanged; relies on `(caller IN pair)` passing at RLS evaluation time. |
| **All 6 dependent RPCs** | Because all 6 RPCs (`discover_compatible_intents`, `create_match_request`, `respond_to_match_request`, `propose_meeting_point`, `respond_to_meeting_proposal`, `confirm_exchange_completion`) are `SECURITY DEFINER` **owned by `postgres`**, revoking `PUBLIC`/`anon`/`authenticated` from `public.is_blocked_pair` (forwarding internally to `private.is_blocked_pair`) leaves all 6 RPCs **100% intact with zero rewrites** of complex Stage 4.42 SHA-256 / idempotency / locking SQL. *(Optional later cleanup: switch the 6 call sites to `private.is_blocked_pair` directly when next modified.)* | Leaves all 6 RPCs untouched, but each call passes through the heavier `PL/pgSQL` caller check. |
| **Matching workflow compatibility** | Identical functional enforcement across discovery exclusion, match creation/acceptance, venue proposals, chat insertion, completion blocking, and post-unblock completion. | Same matching enforcement when called legitimately, except block checks remain indirectly probeable via `public.is_blocked_pair(caller, peer)`. |
| **Error handling** | Direct `public.is_blocked_pair` probe -> `42501 permission denied for function is_blocked_pair`; direct `private.is_blocked_pair` probe -> `42501 permission denied for schema private`; unauthorized `is_conversation_pair_unblocked(foreign_id)` -> returns `false`; blocked chat insert -> `42501 new row violates row-level security policy for table "messages"`. | Direct `(B, C)` probe -> `42501 FORBIDDEN`; direct `(caller, target)` probe -> returns truthful `true`/`false` instead of denying. |
| **Performance** | Retains inlineable `LANGUAGE sql STABLE` block lookup directly hitting `uq_user_blocks_pair(blocker_user_id, blocked_user_id)` with zero per-row `auth.uid()`/`platform_users` queries during `discover_compatible_intents` GIST/window scans. Chat RLS uses PKs (`conversation_participants_pkey`, `conversations_pkey`) + `uq_user_blocks_pair`. | Adds `PL/pgSQL` call overhead + `current_platform_user_id()` + potential `is_moderator_or_admin()` lookup inside `discover_compatible_intents` per candidate intent row. |
| **Migration safety** | Small (~85 lines), forward-only, **idempotent** DDL (`CREATE SCHEMA IF NOT EXISTS private`, `CREATE OR REPLACE FUNCTION`, `DROP POLICY IF EXISTS` + `CREATE POLICY`, `REVOKE ALL`). Zero rewrites of 6 transactional RPCs; zero table/index lock rebuilds. | Slightly smaller (~45 lines) single-function patch, but retains residual `(caller, victim)` oracle and adds runtime hot-path overhead. |

### Recommended Option & Draft Migration
- **Recommendation:** **Option A** (as refined in the standalone draft), because it eliminates both `(B, C)` and unsolicited `(caller, victim)` block-oracle vectors cleanly, avoids any per-row `PL/pgSQL` overhead in `discover_compatible_intents`, and requires zero risky edits to the six existing Stage 4.42 transactional RPCs.
- **Draft Artifact (Review Only — Not in `supabase/migrations/`):** `docs/stage4/proposals/20261218000000_stage_4_2_f_cld_03_option_a_draft.sql`.

### Isolated PostgreSQL 17.12 Test Results for Option A Draft
Executed inside ephemeral scratch DB `lex_f_cld_03_test` cloned from the 29-migration PG 17.12 baseline (dropped cleanly afterward):
- Draft initial apply: **PASS (`DRAFT_APPLY_EXIT=0`)**
- Draft idempotent re-execution: **PASS (`DRAFT_REAPPLY_EXIT=0`)**
- Runtime security & workflow assertions: **PASS (`RUNTIME_TEST_EXIT=0`)**
  - Verified `has_function_privilege('authenticated'|'anon'|'public', 'public.is_blocked_pair(uuid,uuid)', 'EXECUTE') = false` and `has_schema_privilege('authenticated', 'private', 'USAGE') = false`.
  - Verified third-party probe `(U1, U2)` and unsolicited self-probe `(U2, U1)` and `private.is_blocked_pair` all fail with `42501 insufficient_privilege`.
  - Verified non-participant `is_conversation_pair_unblocked(conv_u1_u3)` returns `false`.
  - Verified discovery hides blocked `U1` from `U2`, shows `U1` to `U3`, blocked match creation fails, unblocked `U1`/`U3` workflow (discovery -> match -> venue -> active `messages` INSERT) succeeds, mid-session block denies chat INSERT (`42501` RLS) and `confirm_exchange_completion`, and unblock allows clean completion.
- Downstream regression suites re-run with Option A draft applied: **6/6 PASS (`exit 0`)**:
  - `verify_stage2_schema.sql`, `verify_stage4_35_hardening.sql`, `verify_stage4_phase3_discovery.sql`, `verify_stage4_phase4_matching.sql`, `verify_stage4_phase5_lifecycle.sql`, `verify_stage4_phase7_exchange_session.sql`.

---

## 5. Phase D — Final Verification Summary

| Suite / Check | Environment | Result | Notes |
| :--- | :--- | :---: | :--- |
| Full SQL Regression Suite (20 files) | Isolated PG 17.12 + GoTrue `v2.199.0` | **20/20 PASS** | `SQL_SUMMARY: PASSED=20 FAILED=0 TOTAL=20` |
| M6-B Multi-Connection Concurrency (`verify_stage4_45_m6_b_concurrency.ps1` adapted) | Isolated PG 17.12 (`lex_m6b_conc_verify`) | **3/3 Races PASS (`CONC_EXIT=0`)** | Races 1, 2, 3 across separate `psql` connections serialized cleanly |
| M6-C GoTrue Integration (`verify_stage4_45_m6_c_gotrue_aal2_integration.ps1` adapted) | Isolated PG 17.12 + GoTrue `v2.199.0` + PostgREST `v16.6` | **PASS (`M6C_EXIT=0`)** | Health, signup, `AAL1` denial, TOTP enroll, logout invalidation |
| M6-D GoTrue TOTP + AAL2 Integration (`verify_stage4_45_m6_d_gotrue_aal2.ps1` adapted) | Isolated PG 17.12 + GoTrue `v2.199.0` + PostgREST `v16.6` | **PASS (`M6D_EXIT=0`)** | Participant flows, TOTP enroll/challenge/verify, `AAL1` vs `AAL2`, queue/detail/RLS scoping, logout & `AAL1` downgrade |
| Flutter `flutter test` / `flutter analyze` | N/A | **Not re-run** | Zero application (`lib/`) or Dart test (`test/`) files modified in Stage 4.2 |
| `git --no-pager diff --check` | Workspace | **PASS (`exit 0`)** | Clean whitespace across all modified tracked files |
| Disposable PG 17 Stack Cleanup | Docker Desktop | **PASS (`RM_EXIT=0`, `NET_RM_EXIT=0`)** | All 4 containers (`lex_pg17_isolated`, `lex_gotrue_pg17`, `lex_rest_pg17`, `lex_node_pg17`) and network `lex_pg17_net` removed; verified via `docker ps -a` |

---

## 6. Open Items & Cloud Preservation Confirmation

### Remaining Pre-Deployment / Operational Items (Not PG 17 Blockers)
1. Decide whether to promote `docs/stage4/proposals/20261218000000_stage_4_2_f_cld_03_option_a_draft.sql` into `supabase/migrations/` as the 6th pending migration before Cloud push or defer `F-CLD-03` to a follow-up migration.
2. Live Cloud project (`odfnltinkpjwsafvjbon`) still has `0` moderator accounts (to be provisioned only via `docs/stage4/moderator_provisioning_and_revocation_runbook.md` with MFA/TOTP after deployment) and `F-CLD-04` (Auth leaked-password protection setting).

### Cloud & Workspace Preservation Confirmation
- **Supabase Cloud (`odfnltinkpjwsafvjbon`):** **100% Untouched.** No Cloud migrations pushed, no SQL writes, no Auth/RLS/role/user/Twilio changes.
- **Local PG 15 Stack (`supabase_db_local_exchange`):** Preserved intact.
- **Production Migrations & Config:** Zero changes to `supabase/migrations/*.sql`; `supabase/config.toml` SHA-256 confirmed unchanged (`5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E`); zero Git commits or pushes.

---

**Next Step:** Awaiting explicit user approval to either promote the `F-CLD-03` Option A draft into `supabase/migrations/` (alongside re-verification) or proceed with controlled Cloud deployment planning.
