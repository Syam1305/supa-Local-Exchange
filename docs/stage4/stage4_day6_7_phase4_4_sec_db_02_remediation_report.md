# LocalExchange — Stage 4 Day 6–7, Phase 4.4: SEC-DB-02 User Enumeration Remediation & Verification Report

- **Date:** 2026-12-22
- **Workspace:** `C:\Projects\LocalExchange` (`branch: main`)
- **Remediation Scope:** Implementation and isolated disposable PostgreSQL `17.12` + GoTrue + PostgREST verification of `SEC-DB-02a`, `SEC-DB-02b`, and `SEC-DB-02c` per [stage4_day6_7_phase4_3_sec_db_02_investigation.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day6_7_phase4_3_sec_db_02_investigation.md), while preserving all `SEC-DB-01` restrictions.
- **Final Verdict:** **`PASS`**

---

## 1. Delivered Forward-Only Migration & SHA-256

- **Migration File:** [20261222200000_day6_7_sec_db_02_enumeration_remediation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222200000_day6_7_sec_db_02_enumeration_remediation.sql)
- **SHA-256:** `FDFA15644B614B05A9A844A67AF7E70CD49AF90EBDF33A2B1FBB464A1C9BED97`

---

## 2. Exact Changes Implemented

### 2.1 `SEC-DB-02a` — Block Account Existence & Status Oracle (`public.block_counterparty`)
- Merged `v_target_id IS NULL` and `v_target_status <> 'active'` into a single neutral check returning `'COUNTERPARTY_UNAVAILABLE: Counterparty is not available'` (`SQLSTATE '55000'`), removing `COUNTERPARTY_NOT_FOUND` (`P0002`) and `"Counterparty account is not active"` disclosure.

### 2.2 `SEC-DB-02b` — Rate-Limit & Self-Check Ordering (`public.block_counterparty`)
- Added `pu.public_id` to caller lookup (`v_caller_public_id`) and checked `IF v_public_id = v_caller_public_id` (`22023 SELF_BLOCK_NOT_ALLOWED`) **before** `_idempotency_prepare`, advisory lock, and target lookup.
- Acquired `pg_catalog.pg_advisory_xact_lock('block_counterparty:' || v_caller_id::text)` and checked the unchanged `v_blocks_1h >= 20` limit (`54000 BLOCK_RATE_LIMITED`) **before** querying `public.platform_users` by `p_counterparty_public_id`.
- Preserved legitimate idempotency preparation/storage, duplicate checks (`23505 USER_ALREADY_BLOCKED`), bidirectional `temporary_location_shares` revocation trigger firing, and `user_block.created` audit logging.

### 2.3 `SEC-DB-02c` — Report Target Membership Pre-Validation (`public.submit_counterparty_report`)
- Verified caller participation in `p_allocation_id` / `p_conversation_id` and `MISMATCHED_REPORT_REFS` (`22023` when both IDs are provided) prior to resolving `p_reported_public_id`.
- Verified self-report prohibition (`22023 SELF_REPORT_NOT_ALLOWED`) before target lookup.
- Resolved `v_reported_user_id` and validated target participation in `p_allocation_id` / `p_conversation_id` **before** calling `public.submit_user_report(...)`:
  - Returns identical `42501 INVALID_ALLOCATION_REF` if `v_reported_user_id IS NULL` OR the target is not a participant in `p_allocation_id`.
  - Returns identical `42501 INVALID_CONVERSATION_REF` if `v_reported_user_id IS NULL` OR the target is not a participant in `p_conversation_id`.
- Preserved delegation to `public.submit_user_report(...)` for categories, `10..2000` description validation, 4 KB evidence validation, advisory locking, `5/1h` & `15/24h` rate limits, `DUPLICATE_OPEN_REPORT`, `audit_logs`, and `reported_user_id` redaction.
- Preserved all `SEC-DB-01` direct-table and legacy-RPC restrictions (re-verified in inline postconditions).

---

## 3. Before / After Error-Response Matrix

| Function & Probe Case | Before (`20261222120000`) | After (`20261222200000`) | Observable Parity |
|---|---|---|---|
| `block_counterparty('LEX-ZZZZZZ')` (nonexistent) | `P0002` `COUNTERPARTY_NOT_FOUND` | `55000` / HTTP `500` `COUNTERPARTY_UNAVAILABLE: Counterparty is not available` | **Identical** to inactive |
| `block_counterparty(suspended)` (inactive) | `55000` `COUNTERPARTY_UNAVAILABLE: Counterparty account is not active` | `55000` / HTTP `500` `COUNTERPARTY_UNAVAILABLE: Counterparty is not available` | **Identical** to nonexistent |
| `block_counterparty(self)` | `22023` `SELF_BLOCK_NOT_ALLOWED` (after target query) | `22023` `SELF_BLOCK_NOT_ALLOWED` (before rate limit & target query) | Self-check preserved |
| `block_counterparty(...)` when `v_blocks_1h >= 20` (active vs suspended vs missing) | `54000` vs `55000` vs `P0002` | **All return `54000` / HTTP `500` `BLOCK_RATE_LIMITED`** | **3-way indistinguishable** |
| `submit_counterparty_report('LEX-ZZZZZZ', ..., own_alloc)` (even invalid category/desc) | `P0002` `REPORTED_USER_NOT_FOUND` | `42501` / HTTP `403` `INVALID_ALLOCATION_REF: Reporter and reported user are not participants in allocation` | **Identical** to non-participant |
| `submit_counterparty_report(non_participant, ..., own_alloc)` | `22023` invalid cat/desc OR `42501` `INVALID_ALLOCATION_REF` | `42501` / HTTP `403` `INVALID_ALLOCATION_REF: Reporter and reported user are not participants in allocation` | **Identical** to nonexistent |
| `submit_counterparty_report('LEX-ZZZZZZ' / non_part, ..., own_conv)` | `P0002` vs `22023`/`42501` | `42501` / HTTP `403` `INVALID_CONVERSATION_REF: Reporter and reported user are not participants in conversation` | **Identical** |

---

## 4. Test Files Modified

Only the two suites identified in the Phase 4.3 investigation were modified:

1. [verify_stage4_day6_7_block_and_report.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_day6_7_block_and_report.sql)
   - Updated target error check to assert that nonexistent `'LEX-ZZZZZZ'` and suspended `v_pub_susp` return identical `SQLSTATE '55000'` and identical `SQLERRM` (`COUNTERPARTY_UNAVAILABLE`).
   - Added `SEC-DB-02c` parity assertions verifying participant A gets identical `42501` (`SQLSTATE` and `SQLERRM`) for `'LEX-ZZZZZZ'` and non-participant `v_pub_c` across both `allocation_id` and `conversation_id` (including with invalid category/short description).
   - Added Section 10 verifying `SEC-DB-02b` rate-limit ordering (`v_blocks_1h >= 20`): self-block still returns `22023`, while active `v_pub_b`, suspended `v_pub_susp`, and `'LEX-ZZZZZZ'` all return identical `54000` (`BLOCK_RATE_LIMITED`).
2. [verify_stage4_35_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_35_hardening.sql)
   - Updated A5 (`submit_counterparty_report('LEX-ZZZZZZ', ..., v_alloc_completed)`) from `no_data_found` (`P0002`) to `insufficient_privilege` (`42501`) and added non-participant peer parity assertion.

---

## 5. Disposable PostgreSQL 17.12 & HTTP/AAL2 Verification Results

Executed inside an internal-only Docker network (`lex_s2_net`, 0 host ports) running `PostgreSQL 17.12` (`public.ecr.aws/supabase/postgres:17.12.0.002`), `GoTrue v2.199.0` (`stage413a_gotrue`), `PostgREST v16.6` (`stage413a_postgrest`), and Node `v26.13.1` (`lex_s2_node`):

- **Sequential Clean Bootstrap Migrations:** **`35 / 35` PASS** (`AUTH_READY_PHONE_COL=1`, `COLD_MIGRATIONS_APPLIED=35`).
- **Complete SQL Regression Sweep (`24 / 24 PASS`, `0` failures):**
  - `verify_day3_conversations_and_chat.sql`: **PASS** (`491 ms`)
  - `verify_stage4_day6_7_block_and_report.sql`: **PASS** (`536 ms`)
  - `verify_stage4_35_hardening.sql`: **PASS** (`452 ms`)
  - All remaining 21 Stage 2 & Stage 4 SQL suites (`verify_stage2_schema`, `verify_stage4_13_a_fixtures`, `verify_stage4_3_f_cld_03_blocked_pair`, `verify_stage4_39_batch1/2`, `40`, `42`, `m1/m2/m6_a/b/c`, `notification_permissions`, `overdue_intent_fix`, `phase1..7`): **21 / 21 PASS**.
- **HTTP / AAL2 Integration & Multi-Connection Concurrency:**
  - `verify_stage4_13_a_http_and_aal2.ps1`: **PASS** (`HTTP_AAL2_EXIT=0`).
  - `verify_stage4_45_m6_b_concurrency.ps1`: **PASS** (`M6B_CONC_EXIT=0`, zero deadlocks across 3 multi-connection races).
- **Dedicated HTTP PostgREST Rate-Limit, Enumeration & `SEC-DB-01` Verification:**
  - `HTTP_SEC_DB_02A_PASS`: `block_counterparty('LEX-ZZZZZZ')` and `block_counterparty(suspended)` both returned HTTP `500`, `code=55000`, and identical `message`.
  - `HTTP_SEC_DB_02C_PASS`: `submit_counterparty_report('LEX-ZZZZZZ', 'fake_cat', 'short', allocId)` and `submit_counterparty_report(nonParticipant, 'fake_cat', 'short', allocId)` both returned HTTP `403`, `code=42501`, and identical `message`.
  - `HTTP_SEC_DB_02B_PASS`: After exhausting 20 `block_counterparty` calls over HTTP, active, suspended, and nonexistent targets all returned HTTP `500`, `code=54000`, and identical `BLOCK_RATE_LIMITED` message, while self-block returned `22023`.
  - `HTTP_SEC_DB_01_AND_VALID_REPORT_PASS`: Valid `submit_counterparty_report` succeeded (`200`), while `GET /user_blocks` (`403`) and `POST /rpc/submit_user_report` (`403`) stayed denied.

---

## 6. Environment Protection, Cleanup & Git Hygiene

- **Docker Cleanup:** `lex_s2_pg17`, `stage413a_gotrue`, `stage413a_postgrest`, `lex_s2_node`, and `lex_s2_net` removed cleanly (`CLEANUP_LEFTOVER=containers:|networks:`).
- **Protected Databases & Cloud:** `supabase_db_local_exchange` remained untouched (`PROTECTED_LOCAL_DB_MIGRATIONS=29`); Supabase Cloud and native Windows PostgreSQL were untouched.
- **Git & Application Hygiene:** Zero Flutter files (`lib/`, `test/`), zero prior migrations (including `SEC-DB-01`), zero unrelated SQL tests, and zero Git commits/pushes/stashes modified. `git --no-pager diff --check` exited `0` (`DIFF_CHECK_EXIT=0`).

---

## 7. Remaining Risks (Out of Phase 4.4 Scope)

- Blocking an active counterparty (`200 OK`) remains distinguishable from blocking an unavailable counterparty (`55000`), bounded by the 20/hour `audit_logs` block rate limit; this is inherent to allowing blocking of visible Discovery candidates prior to match creation.
- Out-of-scope Phase 3 items (`SEC-DB-03` post-unblock idempotency replay window, `SEC-APP-01` report sheet swipe-dismiss, and live Flutter staging smoke check) remain tracked separately.

**Phase 4.4 Final Verdict:** **`PASS`** — `SEC-DB-02` is remediated and all acceptance criteria pass.
