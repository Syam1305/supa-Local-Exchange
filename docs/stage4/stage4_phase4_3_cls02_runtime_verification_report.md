# LocalExchange — Milestone 1: CLS-02 Part 2 Database Runtime Acceptance Report

**Date (UTC):** 2026-12-25  
**Workspace:** `C:\Projects\LocalExchange` (`https://github.com/Syam1305/supa-Local-Exchange.git`)  
**Branch / HEAD:** `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`  
**Milestone Decision:** **`PASS — CLS-02 DATABASE RUNTIME VERIFIED`**

---

## 1. Executive Summary

All Milestone 1 remediation targets were implemented cleanly without altering migrations `#01`–`#42` or `.git/index`:
1. Forward-only **Migration `#43`** ([20261226180000_phase4_3_cls02_utc_serialization.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261226180000_phase4_3_cls02_utc_serialization.sql)) pinned `TimeZone = 'UTC'` via `ALTER FUNCTION ... SET TimeZone = 'UTC'` on all five CLS-02 Part 2 RPCs, making serialized JSONB timestamps identical across `UTC`, `Asia/Kolkata`, and `America/New_York`.
2. Corrected test-harness defects in the **unmodified** repository verification scripts ([verify_stage4_cls02_part2_admin_user_reports.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql), [verify_stage4_cls02_part2_gotrue_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_gotrue_aal2.ps1), and [verify_stage4_cls02_part2_concurrency.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_concurrency.ps1)).
3. Executed the **unmodified working-tree scripts directly** (zero scratch patches) against a freshly provisioned isolated Docker environment (`PostgreSQL 17.12`, `GoTrue v2.199.0`, `PostgREST v16.6`, `Kong 2.8.1` on loopback `127.0.0.1:54541`). Every gate passed (`EXIT=0`).

---

## 2. Acceptance Matrix

| Milestone 1 Gate | Verdict | Observed Runtime Evidence |
| :--- | :--- | :--- |
| **Migration Replay (`43 / 43`)** | **PASS** | All `43` working-tree migrations applied sequentially (`psql -v ON_ERROR_STOP=1`, `EXIT=0`). Full SHA-256 manifest written to [stage4_cls02_migration_sha256_manifest.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls02_migration_sha256_manifest.json). |
| **Original CLS-02 SQL Suite (`D1–D6`)** | **PASS** | `verify_stage4_cls02_part2_admin_user_reports.sql` -> `CLS02_SQL_EXIT=0`, `NOTICE: CLS-02 Part 2 SQL Verification PASSED (all D1-D6 security & lifecycle assertions green).`, rolled back cleanly (`ROLLBACK`). |
| **UTC Serialization Invariance** | **PASS** | Verified identical `messages`, `window_start`, and `get_admin_user_reports_queue` JSONB payloads across `UTC`, `Asia/Kolkata`, and `America/New_York`. |
| **Live GoTrue HTTP `AAL1`/`AAL2` E2E** | **PASS** | Unmodified `verify_stage4_cls02_part2_gotrue_aal2.ps1` -> `CLS02_GOTRUE_EXIT=0`, `CLS02_PART2_GOTRUE_AAL2_E2E_PASS` (real OTP, wrong-TOTP reject, RFC 6238 TOTP verify -> `aal2`, real `submit_counterparty_report`, deleted chat message redaction, moderator `AAL2` isolation + disputes preserved, self-involved `403`, moderator + admin revocation + old JWT `403`, direct table denials). |
| **Two-Session PG 17 Concurrency Suite** | **PASS** | Unmodified `verify_stage4_cls02_part2_concurrency.ps1` -> `CLS02_CONC_EXIT=0`, `CLS02_PART2_CONCURRENCY_PASS` (Session A won `r1`; Session B waited and exited `REPORT_ALREADY_RESOLVED`; `res_audits=1`, `notifs=1`, idempotency replay & `23505` conflict verified, `57014`/`40001`/`53100` fault propagation, isolated `P0001` fault preserved resolution, genuine two-session `deadlock_detected=true`). |
| **Queue `EXPLAIN (ANALYZE, BUFFERS)`** | **PASS** | Seeded `870` rows: `idx_user_reports_priority_queue` `Index Scan` on `active + priority_desc` (`0.381 ms`, no sort) and `active + category + cursor` (`0.185 ms`, no sort); `idx_user_reports_queue_created_desc` `Index Only Scan` on `submitted + newest` (`0.053 ms`, no sort); `Seq Scan` + `top-N heapsort` on multi-status `active + newest` (`0.176 ms`) and `active + oldest` (`0.439 ms`). |
| **Regression Suites (`13 / 13` Executed)** | **PASS** | All `12` SQL regression suites (`CLS-01`, `M1`, `M2`, `M6-A`, `M6-B`, `M6-C`, `Day 6–7`, `Phase 4.2`, `DEF-03/04`, `Day 3 Chat`, `Batch 2 Disputes`, `Phase 5 Lifecycle`) + `verify_stage4_phase4_1_gotrue_onboarding_mfa.ps1` passed (`EXIT=0`). |
| **Container Log & Secret Audit** | **PASS** | Audited `lex_cls02_pg17`, `lex_cls02_gotrue`, `lex_cls02_postgrest`, `lex_cls02_kong`: `has_jwt=False, has_bearer=False, has_svckey=False, has_anon=False, has_otpauth=False`. |
| **Cleanup & Protected Safety** | **PASS** | `REMAINING_CLS02_CONTAINERS=0`, `NETWORKS=0`, `VOLUMES=0`; `supabase_db_local_exchange` verified untouched at `29` migrations; Cloud `odfnltinkpjwsafvjbon`, native PG 18.4, `lex_stg_p3_*`, and `.git/index` untouched. |

---

## 3. Defects Remediated in Milestone 1 Step 2

1. **UTC Timestamp Serialization (`20261226180000_phase4_3_cls02_utc_serialization.sql`, Migration `#43`):** Added `ALTER FUNCTION ... SET TimeZone = 'UTC'` across all 5 CLS-02 Part 2 RPCs. Verified `TimeZone=UTC` + `search_path` in `pg_proc.proconfig`.
2. **`supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql`:** Fixed swapped `create_match_request(v_i4, v_i3, ...)` owner order (`L201`), set `report_low` `(allocation_id, conversation_id)` to `(NULL, NULL)` to satisfy `uq_user_reports_open_interaction` (`L242`), replaced `(v_res->'...') IS NOT NULL` with `jsonb_typeof(...) IS DISTINCT FROM 'null'` (`L666`, `L773`), changed `->` to `->>` before scalar casts (`L861`–`L862`), and expanded Check `6b` to test `UTC`, `Asia/Kolkata`, and `America/New_York` across messages and queue.
3. **`supabase/tests/verify_stage4_cls02_part2_gotrue_aal2.ps1`:** Fixed `create_my_liquidity_intent` parameter names (`p_need_type`, `p_requested_amount_paise`, `p_approx_lat`, `p_approx_lng`), seeded real allocations + active/deleted chat messages via Day 3 RPCs, switched client reports to `submit_counterparty_report`, verified HTTP deleted-message redaction, and verified `aal2` admin revoking `moderator` + `service_role` revoking `admin` with immediate `403` denial of old AAL2 JWTs.
4. **`supabase/tests/verify_stage4_cls02_part2_concurrency.ps1`:** Added distinct reporters for open test reports (`uq_user_reports_open_interaction`), wrapped `psql` calls with `Continue` + strict `$LASTEXITCODE` assertions, added `RESET ROLE;` before each `DROP TRIGGER`, and tested dual-admin contention, idempotency replay/conflict, fault propagation (`57014`, `40001`, `53100`), isolated `P0001` notification failure, and live PostgreSQL `deadlock_detected`.

---

## 4. `EXPLAIN (ANALYZE, BUFFERS)` Verbatim Highlights (`870` Rows)

- **Plan 1 (`active + priority_desc`, `LIMIT 26`):** `Index Scan using idx_user_reports_priority_queue` (`actual time=0.154..0.347 rows=26`, `Execution Time: 0.381 ms`, `Buffers: shared hit=5`).
- **Plan 2 (`active + newest`, `LIMIT 26`):** `Seq Scan on user_reports` + `Sort (top-N heapsort Memory: 26kB)` (`Execution Time: 0.176 ms`, `Buffers: shared hit=19`).
- **Plan 3 (`submitted + newest`, `LIMIT 26`):** `Index Only Scan using idx_user_reports_queue_created_desc` (`actual time=0.018..0.026 rows=26`, `Execution Time: 0.053 ms`, `Buffers: shared hit=5`).
- **Plan 4 (`active + oldest`, `LIMIT 26`):** `Seq Scan on user_reports` + `Sort (top-N heapsort Memory: 28kB)` (`Execution Time: 0.439 ms`, `Buffers: shared hit=19`).
- **Plan 5 (`active + category='unsafe_location' + priority_desc` cursor, `LIMIT 26`):** `Index Scan using idx_user_reports_priority_queue` with `Index Cond: (ROW(_user_report_priority_rank(category), created_at, id) > ...)` (`Execution Time: 0.185 ms`, `Buffers: shared hit=6`).

---

## 5. Git State & Milestone Transition

- **Workspace:** `C:\Projects\LocalExchange` on `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`; `.git/index` untouched; `#40`–`#42` untouched since pre-M1 baseline.
- **Milestone 1 Acceptance Decision:** **PASS — CLS-02 DATABASE RUNTIME VERIFIED**. Unblocked to begin **Milestone 2 — Flutter Admin Moderation**.
