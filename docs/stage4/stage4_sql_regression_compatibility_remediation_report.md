# LocalExchange — Stage 4 Legacy SQL Regression Compatibility Remediation Report

**Date:** 2026-12-20  
**Workspace:** `C:\Projects\LocalExchange`  
**Disposable Verification Target:** `lex_pg17_stage4_verify` (`PostgreSQL 17.12`, `--internal` Docker network `lex_stage4_isolated_net`, `0` host ports)  
**Protected / Production Targets:** **UNTOUCHED** (`CLOUD_STAGING` `odfnltinkpjwsafvjbon`, `supabase_db_local_exchange`, `postgresql-x64-18`)  
**Outcome:** **PASS (`31 / 31` migrations PASS · `23 / 23` SQL regression suites PASS · `4 / 4` `.ps1` integration suites clearly retained as `BLOCKED`)**

---

## 1. Root Cause Summary

Day 3 migration [20261220150000_day3_conversations_and_chat_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql) updated `public.respond_to_match_request('accept')` to invoke `public._ensure_allocation_conversation(v_allocation_id)`, which automatically inserts the `public.conversations` row (`UNIQUE (allocation_id)`) and both `public.conversation_participants` rows (`PRIMARY KEY (conversation_id, user_id)`) upon match acceptance.

Four pre-Day-3 Stage 4 SQL suites created their test allocations via `public.respond_to_match_request(..., 'accept', ...)`, and then performed manual privileged `INSERT INTO public.conversations` and `INSERT INTO public.conversation_participants` setup statements:

1. [verify_stage4_13_a_fixtures.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql#L168-L190): Manual `INSERT INTO public.conversations` for `v_al1` and `v_al2` collided with `conversations_allocation_id_key` (`SQLSTATE 23505`).
2. [verify_stage4_39_batch2_disputes.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_39_batch2_disputes.sql#L228-L240): Manual `INSERT INTO public.conversations` for `v_alloc_inprog` collided with `conversations_allocation_id_key` (`SQLSTATE 23505`).
3. [verify_stage4_45_m1_moderator_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m1_moderator_hardening.sql#L219-L231): Manual `INSERT INTO public.conversations` for `v_alloc_disp` and `v_alloc_unrel` collided with `conversations_allocation_id_key` (`SQLSTATE 23505`).
4. [verify_stage4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m2_moderator_rpcs.sql#L212-L224): Manual `INSERT INTO public.conversations` for `v_alloc1` and `v_alloc_unrel` collided with `conversations_allocation_id_key` (`SQLSTATE 23505`).

None of the four failures reflected a production security defect or RLS regression; all four stemmed solely from obsolete pre-Day-3 test setup assuming `respond_to_match_request('accept')` did not create a conversation row.

---

## 2. Exact Changes Applied (Zero Assertions Weakened)

Each affected suite was updated strictly inside its fixture setup block to retrieve the conversation automatically created by `respond_to_match_request('accept')` via `WHERE allocation_id = ... AND status = 'active'`, explicitly fail if the conversation is missing, explicitly assert both participants (`count(*) = 2`) exist in `public.conversation_participants`, and reuse the retrieved conversation IDs across all downstream assertions:

| File | Exact Remediation | Security & Lifecycle Assertions Preserved | Before -> After |
|---|---|---|---|
| [verify_stage4_13_a_fixtures.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql#L168-L190) | Replaced manual `INSERT`s for `v_conv1` (`v_al1`) & `v_conv2` (`v_al2`) with `SELECT id INTO v_conv1/2 FROM public.conversations WHERE allocation_id = ... AND status = 'active'`, `IS NOT NULL` guards, and `conversation_participants` pair count checks (`= 2`). | Scenario A dispute read-only lock (`v_conv1`), share revocation, B/C/E message & block RLS, read-only `v_conv2` insert denial, cascade delete (`v_conv2`), AAL1/AAL2 moderator & immutability triggers, full `ROLLBACK` cleanup (`0|...|0`). | `FAIL (exit 3)` -> **`PASS (exit 0, 564ms solo / 477ms full)`** |
| [verify_stage4_39_batch2_disputes.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_39_batch2_disputes.sql#L228-L240) | Replaced manual `INSERT` for `v_conv_inprog` (`v_alloc_inprog`) with `SELECT id INTO v_conv_inprog`, non-null guard, and `conversation_participants` (`= 2`) assertion. | Pre-dispute chat write, outsider/suspended negative dispute tests, `open_exchange_dispute` freezing allocation/session & `v_conv_inprog` (`read_only`), `resolve_exchange_dispute`. | `FAIL (exit 3)` -> **`PASS (exit 0, 505ms solo / 434ms full)`** |
| [verify_stage4_45_m1_moderator_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m1_moderator_hardening.sql#L219-L231) | Replaced manual `INSERT`s for `v_conv_disp` (`v_alloc_disp`) & `v_conv_unrel` (`v_alloc_unrel`) with `SELECT id INTO`, non-null guards, and `conversation_participants` (`= 2`) assertions. | AAL1 denial vs AAL2 claim/resolve, self-moderation block, participant chat retention (`v_conv_disp`, `v_conv_unrel`), M1/audit immutability. | `FAIL (exit 3)` -> **`PASS (exit 0, 538ms solo / 394ms full)`** |
| [verify_stage4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m2_moderator_rpcs.sql#L212-L224) | Replaced manual `INSERT`s for `v_conv1` (`v_alloc1`) & `v_conv_unrel` (`v_alloc_unrel`) with `SELECT id INTO`, non-null guards, and `conversation_participants` (`= 2`) assertions. | Assigned-moderator detail chat hydration vs `UNRELATED_SECRET_MESSAGE_DO_NOT_LEAK` isolation, anti-enumeration `42501`, AAL1 denial. | `FAIL (exit 3)` -> **`PASS (exit 0, 495ms solo / 460ms full)`** |

---

## 3. Verification Results on Fresh Isolated PostgreSQL `17.12`

### 3.1 Environment, Migration Replay & Security Catalog
- **Target DB Version:** `PostgreSQL 17.12 on x86_64-pc-linux-gnu` (`170012`); empty pre-migration state (`public_tables=0`, `auth_users=0`); isolated network `Internal=true`, `0` host ports; `auth.*` aligned via ephemeral `gotrue:v2.199.0`.
- **Sequential Migrations:** **`31 / 31` `PASS`** (`202611270001` through `20261220150000`, `exit 0` each).
- **Security Catalog Checks:** `26/26` `public` tables RLS-enabled, `client_maintain_cnt=0`, `client_all_table_privs_anon_cnt=0`, `unpinned_secdef_cnt=0`, `anon_exec_nonhealth_cnt=0`, `cron_jobs_cnt=2`, `ensure_conv_auth_exec=false`, `priv_blocked_auth_exec=false`, `pub_blocked_auth_exec=false`, `realtime_pub_tables=conversations,messages`.
- **Git Diff Check:** `git --no-pager diff --check` exited `0` (clean whitespace/conflict markers).

### 3.2 Complete SQL Suite Regression Results (`23 / 23` PASS)
Machine-readable matrix: [stage4_sql_regression_compatibility_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_sql_regression_compatibility_matrix.json)

| # | SQL Test Suite | Pre-Fix PG17 | Post-Fix PG17 Solo | Post-Fix PG17 Full Sweep | Status |
|---:|---|---:|---:|---:|---|
| 1 | `verify_day3_conversations_and_chat.sql` | `PASS` | — | `PASS (exit 0, 404ms)` | **PASS** |
| 2 | `verify_stage2_schema.sql` | `PASS` | — | `PASS (exit 0, 267ms)` | **PASS** |
| 3 | `verify_stage4_13_a_fixtures.sql` | `FAIL (3)` | `PASS (exit 0, 564ms)` | `PASS (exit 0, 477ms)` | **PASS** |
| 4 | `verify_stage4_3_f_cld_03_blocked_pair.sql` | `PASS` | — | `PASS (exit 0, 379ms)` | **PASS** |
| 5 | `verify_stage4_35_hardening.sql` | `PASS` | — | `PASS (exit 0, 413ms)` | **PASS** |
| 6 | `verify_stage4_39_batch1.sql` | `PASS` | — | `PASS (exit 0, 485ms)` | **PASS** |
| 7 | `verify_stage4_39_batch2_disputes.sql` | `FAIL (3)` | `PASS (exit 0, 505ms)` | `PASS (exit 0, 434ms)` | **PASS** |
| 8 | `verify_stage4_40_intent_idempotency.sql` | `PASS` | — | `PASS (exit 0, 356ms)` | **PASS** |
| 9 | `verify_stage4_42_idempotency_retention.sql` | `PASS` | — | `PASS (exit 0, 568ms)` | **PASS** |
| 10 | `verify_stage4_45_m1_moderator_hardening.sql` | `FAIL (3)` | `PASS (exit 0, 538ms)` | `PASS (exit 0, 394ms)` | **PASS** |
| 11 | `verify_stage4_45_m2_moderator_rpcs.sql` | `FAIL (3)` | `PASS (exit 0, 495ms)` | `PASS (exit 0, 460ms)` | **PASS** |
| 12 | `verify_stage4_45_m6_a_authorization_remediation.sql` | `PASS` | — | `PASS (exit 0, 753ms)` | **PASS** |
| 13 | `verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql` | `PASS` | — | `PASS (exit 0, 662ms)` | **PASS** |
| 14 | `verify_stage4_45_m6_c_detail_truncation_metadata.sql` | `PASS` | — | `PASS (exit 0, 537ms)` | **PASS** |
| 15 | `verify_stage4_notification_permissions.sql` | `PASS` | — | `PASS (exit 0, 273ms)` | **PASS** |
| 16 | `verify_stage4_overdue_intent_fix.sql` | `PASS` | — | `PASS (exit 0, 332ms)` | **PASS** |
| 17 | `verify_stage4_phase1_identity.sql` | `PASS` | — | `PASS (exit 0, 236ms)` | **PASS** |
| 18 | `verify_stage4_phase2_intents.sql` | `PASS` | — | `PASS (exit 0, 307ms)` | **PASS** |
| 19 | `verify_stage4_phase3_discovery.sql` | `PASS` | — | `PASS (exit 0, 357ms)` | **PASS** |
| 20 | `verify_stage4_phase4_matching.sql` | `PASS` | — | `PASS (exit 0, 392ms)` | **PASS** |
| 21 | `verify_stage4_phase5_lifecycle.sql` | `PASS` | — | `PASS (exit 0, 454ms)` | **PASS** |
| 22 | `verify_stage4_phase6_final.sql` | `PASS` | — | `PASS (exit 0, 385ms)` | **PASS** |
| 23 | `verify_stage4_phase7_exchange_session.sql` | `PASS` | — | `PASS (exit 0, 640ms)` | **PASS** |

### 3.3 Remaining `BLOCKED` Integration Scripts (`4` `.ps1` — Distinct from SQL Suites)
- `verify_stage4_13_a_http_and_aal2.ps1`: **BLOCKED** (requires separate live PostgREST + Node + GoTrue HTTP runtime containers).
- `verify_stage4_45_m6_b_concurrency.ps1`: **BLOCKED** (hardcodes protected `supabase_db_local_exchange` container).
- `verify_stage4_45_m6_c_gotrue_aal2_integration.ps1`: **BLOCKED** (targets protected `supabase_network_local_exchange` / `http://kong:8000`).
- `verify_stage4_45_m6_d_gotrue_aal2.ps1`: **BLOCKED** (targets protected `supabase_network_local_exchange` / `http://kong:8000`).

---

## 4. Cleanup Verification

- Disposable containers `lex_pg17_gotrue` and `lex_pg17_stage4_verify`, and isolated network `lex_stage4_isolated_net` were removed (`true`).
- Post-teardown `docker ps -a` & `docker network ls` confirmed zero `lex_*` test resources remain; `supabase_db_local_exchange` confirmed intact (`29` migrations, `37` `auth.users`).
