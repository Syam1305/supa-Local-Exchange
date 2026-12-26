# LocalExchange — Independent Security & Correctness Review: Migration #40 (CLS-02 Part 2)

**Review Type:** Strictly Read-Only Independent Architecture, Security & QA Audit  
**Workspace:** `C:\Projects\LocalExchange`  
**Git Baseline Verified:** Branch `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a` (`0` staged files; pre-existing Phase 4.2 & CLS-01 working-tree items preserved intact)  
**Deliverable Verdict:** **`ACCEPT WITH CONDITIONS`**  

---

## 1. Inspected Artifacts & Execution Scope

1. [20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql) (Migration `#40`, `1579` lines)
2. [verify_stage4_cls02_part2_admin_user_reports.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql) (`806` lines)
3. [stage4_cls02_part2_admin_user_reports_implementation_plan.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls02_part2_admin_user_reports_implementation_plan.md) (`629` lines)
4. Prerequisite context verified directly in existing migrations (`202611270004`, `202612020002`, `20261206102611`, `20261210160000`, `20261211120000`, `20261211130000`, `20261216150000`, `20261221120000`).

> **Verification Boundary:** Static source inspection and Git status verification only. Migration `#40` and `verify_stage4_cls02_part2_admin_user_reports.sql` have **NOT** been executed against PostgreSQL 17.12 or GoTrue yet.

---

## 2. Area-by-Area Compliance Summary (Sections A–F)

| Review Area | Verdict | Key Observed Controls |
| :--- | :--- | :--- |
| **A. Authorization** | **PASS (with 1 cross-table `audit_logs` condition — F-01)** | All 5 RPCs invoke `private._require_cls02_admin_caller()` (`L179-L229`), checking `auth.uid()`, live `public.platform_users` (`account_status = 'active'`, `role = 'admin'`), and `public._current_jwt_aal() = 'aal2' AND public.is_admin_user()`. Ordinary users, AAL2 moderators, AAL1 admins, and revoked/suspended admins are rejected. Target RPCs apply `private._is_user_report_self_involved(...)` (`L232-L290`). All 5 RPCs are `SECURITY DEFINER`, `search_path`-pinned (`pg_catalog, private, public, extensions`), and granted only to `authenticated`; `private` schema/helpers are revoked from clients. |
| **B. Message Inspection** | **PASS (with minor `detail` count scope note — F-04)** | `get_admin_user_report_messages` (`L863-L1130`) resolves one conversation from `v_report.conversation_id` or `conversations.allocation_id` and verifies both report parties exist in `conversation_participants` (`L941-L955`). Enforces UTC `[v_report.created_at - interval '30 days', COALESCE(v_report.resolved_at, v_now)]` (`L958-L964`), clamps `p_limit` `1..100` (`L916`), uses deterministic DESC keyset pagination (`L977-L1002`), redacts deleted `body_text` to `NULL` (`L1021-L1024`), leaves `public.messages` 100% revoked from clients, and introduces zero recovery functions. |
| **C. Report Lifecycle** | **PASS** | Valid transitions enforced (`submitted -> under_review` in `start_user_report_review`, `submitted | under_review -> resolved_action_taken | resolved_dismissed` in `resolve_user_report`; `'appealed'` rejected `L1182`, `L1379`). Uses `FOR UPDATE` (`L1178`, `L1360`), `WHERE status = v_report.status` (`L1231`, `L1406`), and SHA-256 caller-bound `_idempotency_prepare`/`_idempotency_store` (`L1159-L1174`, `L1338-L1356`). Zero auto-suspension or `reputation_events` mutations. `resolved_at` enforced via `chk_user_reports_resolved_at_consistency` (`L123-L134`). |
| **D. Notification Outbox** | **CONDITIONAL (see F-02)** | Sends only generic `'Report Update: Resolved'` / `'Status: Action taken.'` / `'Status: No action taken.'` to `v_report.reporter_user_id` (`L1416-L1441`) with `dedup_key = 'user_report_resolved:' || v_report.id::text` + `ON CONFLICT (dedup_key) DO NOTHING`. Direct `INSERT/DELETE/TRUNCATE/MAINTAIN` remain revoked on `notification_events` (`L157-L167`). However, `EXCEPTION WHEN OTHERS` (`L1442-L1444`) silently hides unrelated SQL failures including `query_canceled` / `serialization_failure`. |
| **E. Priority Helper** | **PASS** | `public._user_report_priority_rank(TEXT)` (`L69-L90`) is `IMMUTABLE` (`provolatile = 'i'`), pinned search path, deterministic across all 6 categories plus trimmed/lowercased fallback to `3`, uses zero persisted `priority` column (`L1546-L1552` assert absence), and queue/write RPCs accept zero client priority arguments. (Query plan / cursor range refinement noted in F-03.) |
| **F. Migration Safety** | **PASS** | Filename `20261226120000_...` orders strictly after `#39` (`20261225120000`). Forward-only additive DDL (`IF NOT EXISTS`), pre-check backfill before constraint creation (`L101-L118`), precondition/post-condition privilege assertions (`L26-L60`, `L1501-L1578`), and zero changes to `public.disputes` or `dispute_*` RPCs. |

---

## 3. Detailed Security & Quality Findings

### `MEDIUM` Findings

#### `F-01` (`MEDIUM`) — Cross-Table `audit_logs` RLS Permits AAL2 Moderators to Read CLS-02 Part 2 `user_reports` Audit Metadata
- **File & Line References:**
  - Existing RLS policy: [20261211120000_stage_4_45_m1_moderator_security_hardening.sql:L128-L139](file:///C:/Projects/LocalExchange/supabase/migrations/20261211120000_stage_4_45_m1_moderator_security_hardening.sql#L128-L139)
  - New audit writes: [20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql:L763-L776](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql#L763-L776), [L1066-L1091](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql#L1066-L1091), [L1236-L1251](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql#L1236-L1251), [L1446-L1467](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql#L1446-L1467)
- **Evidence:** Existing policy `audit_logs_select_mod_or_admin` allows `public.is_moderator_or_admin() AND target_table IN ('disputes', 'user_reports', 'appeals')`. Migration `#40` logs all detail reads, message inspections, review starts, and resolutions with `target_table = 'user_reports'`, including `report_category`, `outcome`, `conversation_id`, `allocation_id`, and `returned_count`.
- **Impact:** Although regular moderators are denied all five CLS-02 Part 2 RPCs under **D1** and denied direct `SELECT` on `public.user_reports` under `user_reports_select_reporter_or_mod`, an active AAL2 regular `moderator` can query `public.audit_logs WHERE target_table = 'user_reports'` directly via PostgREST and observe `target_id` (`report_id`), report categories, linked `allocation_id`/`conversation_id`, inspection windows, and triage outcomes.
- **Recommended Remediation:** Tighten `audit_logs_select_mod_or_admin` (without breaking dispute audits for `target_table = 'disputes'`) so `target_table = 'user_reports'` rows are readable only by `public.is_admin_user()`, OR exclude regular moderators from `user_reports` audit entries while keeping `disputes` moderator visibility unchanged.

#### `F-02` (`MEDIUM`) — `resolve_user_report` `EXCEPTION WHEN OTHERS` Swallows Cancellation/Serialization Errors & Omits Diagnostics
- **File & Line References:**
  - [20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql:L1414-L1467](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql#L1414-L1467)
- **Evidence:**
  ```sql
  EXCEPTION
      WHEN OTHERS THEN
          v_notification_enqueued := false;
  ```
- **Impact:** Catching broad `WHEN OTHERS` with no `SQLSTATE` filtering or audit diagnostic captures `query_canceled` (`57014`), `serialization_failure` (`40001`), `deadlock_detected` (`40P01`), or schema constraint regressions silently as `notification_enqueued = false`, hindering failure triage and masking transaction-abort conditions.
- **Recommended Remediation:** Re-raise critical engine/concurrency conditions (`57014`, `40001`, `40P01`, `53*`) or restrict `WHEN OTHERS` to logging non-PII `v_notification_error_sqlstate := SQLSTATE` inside `audit_logs.metadata_jsonb` plus a non-PII `RAISE WARNING`.

#### `F-03` (`MEDIUM`) — Dynamic `CASE` `ORDER BY` Prevents Index Scans in `get_admin_user_reports_queue` & Unvalidated Priority Cursor Range
- **File & Line References:**
  - [20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql:L350-L358](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql#L350-L358), [L469-L489](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql#L469-L489)
- **Evidence:** `filtered_candidates` uses a single `ORDER BY` with five `CASE WHEN v_sort_order = ...` expressions, and `p_cursor_priority_rank` only checks `IS NOT NULL` rather than `BETWEEN 1 AND 3`.
- **Impact:** Not a security bypass, but PostgreSQL cannot match the partial functional index `idx_user_reports_priority_queue` (`L139-L141`) or `idx_user_reports_queue_created_desc` (`L136-L137`) to a polymorphic `CASE` sort expression, forcing full filtered sorts as table volume grows; out-of-range `p_cursor_priority_rank` (e.g., `0` or `9`) silently restarts or skips the queue rather than failing with `22023`.
- **Recommended Remediation:** Enforce `p_cursor_priority_rank BETWEEN 1 AND 3` (`22023 INVALID_CURSOR`) and split `priority_desc` / `newest` / `oldest` into dedicated `IF/ELSIF` queries or helper branches aligned to exact index sort keys.

#### `F-04` (`MEDIUM`) — SQL Suite Verification Gap: Single-Connection Fabricated JWTs & No Live Concurrency/GoTrue Execution
- **File & Line References:**
  - [verify_stage4_cls02_part2_admin_user_reports.sql:L126-L170](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql#L126-L170), [L344-L450](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql#L344-L450), [L601-L656](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql#L601-L656)
- **Evidence:** All auth/AAL2 assertions run sequentially in a single `BEGIN; ... ROLLBACK;` transaction via `set_config('request.jwt.claims', ...)` GUCs, and have not yet been executed against PostgreSQL 17.12 or GoTrue.
- **Impact:** Real PostgreSQL lock contention (`start_user_report_review` / `resolve_user_report` race across two active connections), PostgREST schema-cache parameter rejection, and live GoTrue OTP -> AAL1 -> TOTP AAL2 -> post-revocation HTTP JWT replay remain unverified at runtime.
- **Recommended Remediation:** Run Migration `#40` + `verify_stage4_cls02_part2_admin_user_reports.sql` in isolated PG 17.12 AND pair with a two-session concurrency + live GoTrue PowerShell suite (`verify_stage4_cls02_part2_gotrue_aal2.ps1`) in the planned runtime verification phase.

---

### `LOW` Findings

#### `F-05` (`LOW`) — `get_admin_user_report_detail` `conversation_summary` Omits Participant Verification & D3/D6 Window Scoping on Counts
- **File & Line References:**
  - [20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql:L624-L645](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql#L624-L645), [L747-L754](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql#L747-L754)
- **Evidence:** Unlike `get_admin_user_report_messages` (`L941-L955`), `get_admin_user_report_detail` does not cross-check `conversation_participants` before aggregating `total_messages_count` and `deleted_messages_count`, and aggregates across all `v_conv` messages without applying `[created_at - 30d, COALESCE(resolved_at, now())]`. `prior_reports_count` (`L671-L677`) also filters `reporter_user_id <> v_caller_user_id` without excluding `appealed` or allocations where caller participated.
- **Impact:** Zero message text leaks, but integer message counts can reveal activity outside the permitted D3/D6 window or on corrupted legacy rows.
- **Recommended Remediation:** Apply the same `conversation_participants` verification and optional window-scoped count (or explicit pre-window flag) in `get_admin_user_report_detail`.

#### `F-06` (`LOW`) — Direct Table Negative Test Gaps in `verify_stage4_cls02_part2_admin_user_reports.sql`
- **File & Line References:**
  - [verify_stage4_cls02_part2_admin_user_reports.sql:L350-L360](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql#L350-L360), [L430-L462](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql#L430-L462)
- **Evidence:** Under `SET LOCAL ROLE authenticated`, the suite executes runtime `SELECT public.messages` and `UPDATE public.user_reports`, whereas `INSERT/UPDATE public.messages`, `INSERT/DELETE public.user_reports`, and `DELETE/UPDATE public.audit_logs` rely partly on catalog privilege checks (`L295-L307`). The suite also omits an explicit test for: (a) an unprovisioned `auth.uid()` caller (`P0002 NOT_PROVISIONED`), (b) a report with zero linked conversations (`has_conversation = false`), and (c) runtime `DELETE FROM public.audit_logs` / `INSERT INTO public.messages` denial.
- **Impact:** Minor blind spots inside the SQL unit test if a future migration accidentally altered a table grant or unprovisioned check.
- **Recommended Remediation:** Add direct SQL negative statements for `INSERT/UPDATE public.messages`, `INSERT/DELETE public.user_reports`, `DELETE public.audit_logs`, `NOT_PROVISIONED` caller, and `has_conversation = false`.

---

### `INFORMATIONAL` Findings

#### `F-07` (`INFORMATIONAL`) — 24h Idempotent Replay Returns Cached `under_review` Payload After Later Resolution
- **File & Line References:** [20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql:L1159-L1174](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql#L1159-L1174)
- **Evidence:** Replaying `start_user_report_review` with the same `p_idempotency_key` within 24 hours returns the cached `{ status: 'under_review' }` snapshot via `_idempotency_prepare` even if the report was later resolved (does not mutate DB state; matches existing Stage 4 dispute RPC semantics).

#### `F-08` (`INFORMATIONAL`) — `_user_report_priority_rank(TEXT)` Executable by `authenticated`
- **File & Line References:** [20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql:L88-L90](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql#L88-L90)
- **Evidence:** Pure `IMMUTABLE` scalar function with no table access or PII; granting `EXECUTE` to `authenticated` introduces zero data-access risk and simplifies SQL verification, though revoking `authenticated` (leaving `service_role`/owner internal usage) is equally viable if desired.

---

## 4. SQL Test Quality Assessment (Requirement G)

| Test Category | Observed Lines (`verify_stage4_cls02_part2_admin_user_reports.sql`) | Assessment |
| :--- | :--- | :--- |
| **Genuine Behavioral Tests** | `L344-L801` | Strong functional coverage: tests all 5 RPCs across AAL1/AAL2/Mod/User/Revoked/Suspended/Self-Involved roles, preserves `get_moderator_dispute_queue` for moderators, checks queue ordering & keyset pagination, verifies D2 `body_text IS NULL`, tests D3 `-1us` boundary & 45d aged non-expansion, verifies D6 `resolved_at` +/- `1us` & future-skew exclusion, checks `Asia/Kolkata` vs `UTC`, injects a real `BEFORE INSERT` failure trigger on `notification_events`, and scans `audit_logs` metadata for leakage. |
| **Catalog-Only Assertions** | `L295-L339` | Checks `pg_attribute` (no `priority` column), `pg_proc.provolatile = 'i'`, `pg_get_function_identity_arguments`, and `has_table_privilege` for `messages`/`user_reports`; appropriate for DDL invariants, supplemented (with minor gaps noted in F-06) by runtime SQL checks. |
| **Fabricated JWT Claims** | `L126-L170`, `L344-L450` | Uses `set_config('request.jwt.claims', ...)` + `SET LOCAL ROLE authenticated`. Valid for SQL transaction testing, insufficient alone to prove real GoTrue/PostgREST behavior (F-04). |
| **Missing GoTrue & Multi-Session Concurrency** | Deferred to Phase 2 / Runtime checkpoint | Real HTTP TOTP/AAL2, old AAL2 JWT replay post-revocation over Kong/PostgREST, and true two-session `FOR UPDATE` contention are not exercisable in single-tx SQL. |
| **Tests That Could Pass Weakly** | `L526` (`prior_reports_count >= 2` includes `'appealed'` row), missing `NOT_PROVISIONED` / no-conversation case (F-06), trigger exception masking nuance (F-02) | Low impact overall; tightening in runtime review removes residual ambiguity. |

---

## 5. Final Verdict

### **`ACCEPT WITH CONDITIONS`**

Migration `#40` correctly enforces all core **D1–D6** security and privacy requirements (`admin + aal2` gating, live DB role lookup, non-self checks, single-conversation isolation, strict `[created_at - 30d, COALESCE(resolved_at, now())]` UTC windowing, `body_text = NULL` deleted redaction with zero recovery paths, fault-isolated generic reporter notifications, no appeals workflow, immutable computed priority with zero persisted column, and unchanged `public.disputes` / `public.messages` restrictions) and exhibits zero `CRITICAL` or `HIGH` migration defects.

Before merging/promoting beyond local dev (and before isolated runtime closure), resolve or track these conditions:
1. **Address `F-01` (`audit_logs_select_mod_or_admin`):** Prevent regular `moderator`s from reading `target_table = 'user_reports'` audit metadata via direct `audit_logs` `SELECT` while keeping `target_table = 'disputes'` intact.
2. **Harden `F-02` & `F-03`:** Narrow `WHEN OTHERS` in `resolve_user_report` (do not swallow cancellation/serialization errors; record non-PII error SQLSTATE diagnostic), add `p_cursor_priority_rank BETWEEN 1 AND 3` check, and align queue branches cleanly with indexes.
3. **Execute Mandatory Runtime Verification (`F-04`):** Replay all `40/40` migrations + `verify_stage4_cls02_part2_admin_user_reports.sql` on isolated PostgreSQL 17.12, and execute live GoTrue `v2.199.0` AAL1/AAL2, post-revocation JWT replay, PostgREST schema checks, and true two-connection concurrency tests.
