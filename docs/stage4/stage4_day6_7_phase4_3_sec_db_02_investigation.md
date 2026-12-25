# LocalExchange — Stage 4 Day 6–7, Phase 4.3: SEC-DB-02 User Enumeration Protection Investigation

- **Date:** 2026-12-22
- **Workspace:** `C:\Projects\LocalExchange` (`branch: main`)
- **Finding Under Investigation:** `SEC-DB-02` from [stage4_day6_7_phase3_security_review.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day6_7_phase3_security_review.md)
- **Scope:** Read-only security, privacy, timing/response, Flutter error-mapping, and regression compatibility audit covering `public.block_counterparty(...)`, `public.submit_counterparty_report(...)`, `public.unblock_counterparty(...)`, `public.submit_user_report(...)`, Flutter Trust integration, and `SEC-DB-01` compatibility.
- **Evidence Scope:** Strictly **static code review** across migrations, SQL/HTTP suites, and Flutter source/tests (no migrations, Flutter code, SQL tests, protected DBs, Cloud resources, or Git history were modified; no disposable DB benchmark was executed during this investigation).

---

## 1. Executive Summary

Independent inspection confirms **three concrete, low-severity enumeration / status-oracle paths** (`SEC-DB-02a`, `SEC-DB-02b`, `SEC-DB-02c`) across the two mutating Day 6–7 RPCs in [20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql):

1. **`SEC-DB-02a` (`LOW` — `block_counterparty` Existence + Inactive-Status Oracle):** Any authenticated user can submit arbitrary `LEX-[A-Z2-9]{6}` strings to `block_counterparty(...)` and distinguish nonexistent IDs (`COUNTERPARTY_NOT_FOUND` / `SQLSTATE P0002`), suspended/inactive accounts (`COUNTERPARTY_UNAVAILABLE` / `SQLSTATE 55000`), and active accounts (`200 OK`) — without incrementing rate-limit counters on negative probes.
2. **`SEC-DB-02b` (`LOW` — `block_counterparty` Post-Rate-Limit Active-User Oracle):** Because the `20 blocks / 1 hour` rate-limit check executes **after** `COUNTERPARTY_NOT_FOUND` and `COUNTERPARTY_UNAVAILABLE`, a rate-limited attacker (`v_blocks_1h >= 20`) receives `54000 BLOCK_RATE_LIMITED` **only** for active existing accounts while still receiving `P0002`/`55000` for nonexistent/inactive IDs, enabling unthrottled three-state enumeration without mutating rows.
3. **`SEC-DB-02c` (`LOW` — `submit_counterparty_report` Participant-Assisted Existence & Ordering Oracle):** While non-participants are blocked early (lines 524–550), any user who holds *one* valid allocation or conversation can supply a third party's `LEX-XXXXXX` ID and distinguish nonexistent accounts (`REPORTED_USER_NOT_FOUND` / `P0002` at line 563) from existing non-participant accounts (`INVALID_ALLOCATION_REF` / `42501`, or `INVALID_REPORT_CATEGORY` / `22023` when sending an invalid category/description because target participation is validated after input formatting inside `submit_user_report`).

Meanwhile:
- Cross-user allocation/conversation **membership probing by outsiders is already blocked** (`PASS`).
- `unblock_counterparty(...)` **already prevents enumeration cleanly** (`already_unblocked: true` identically for existing and nonexistent IDs).
- **Flutter (`TrustRepository`, providers, dialogs, and report sheet) already collapses these error variants into neutral messages** and requires **zero** code changes.
- `SEC-DB-02` does **not** block Day 6–7 acceptance (zero CRITICAL/HIGH issues), and is **`SAFE TO REMEDIATE`** via a minimal forward-only migration updating `block_counterparty(...)` and `submit_counterparty_report(...)` while preserving all `SEC-DB-01` restrictions and updating two specific error assertions in `verify_stage4_day6_7_block_and_report.sql` and `verify_stage4_35_hardening.sql`.

---

## 2. Affected RPCs and Helper Functions Inspected

| Function | Source | Security Definer & Privilege Status (Post-`SEC-DB-01`) |
|---|---|---|
| `public.block_counterparty(TEXT, TEXT, UUID)` | [20261222120000](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L108-L303) | `SECURITY DEFINER`, pinned `search_path`, executable by `authenticated` only |
| `public.unblock_counterparty(TEXT)` | [20261222120000](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L305-L398) | `SECURITY DEFINER`, pinned `search_path`, executable by `authenticated` only |
| `public.submit_counterparty_report(TEXT, TEXT, TEXT, UUID, UUID, JSONB)` | [20261222120000](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L466-L597) | `SECURITY DEFINER`, pinned `search_path`, executable by `authenticated` only; delegates internally to `submit_user_report` |
| `public.submit_user_report(UUID, TEXT, TEXT, UUID, UUID, JSONB)` | [20261209154000](file:///C:/Projects/LocalExchange/supabase/migrations/20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql#L49-L346) | `SECURITY DEFINER`, pinned `search_path`; `PUBLIC`/`anon`/`authenticated` `EXECUTE` revoked in [20261222180000](file:///C:/Projects/LocalExchange/supabase/migrations/20261222180000_day6_7_sec_db_01_trust_permission_hardening.sql#L50-L54) (`service_role` & owner only) |
| Matching/Chat peer-status helpers (`create_match_request`, `respond_to_match_request`, `send_exchange_message`) | [202612020002](file:///C:/Projects/LocalExchange/supabase/migrations/202612020002_match_requests_and_allocations.sql#L260-L633), [20261220150000](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql#L566-L1100) | Checked for error conventions: consistently use `COUNTERPARTY_UNAVAILABLE` (`SQLSTATE '55000'`) and `CONVERSATION_UNAVAILABLE` (`SQLSTATE '42501'`) |

---

## 3. Existing Error-Response Matrix

### 3.1 `public.block_counterparty(...)` Error Order & Exposure
| Execution Order & Condition | Line Ref (`20261222120000`) | Code & Message | SQLSTATE | Exposed Information | Who Can Observe / Impact |
|---|---|---|---|---|---|
| 1. `v_auth_uid IS NULL` | L136–138 | `UNAUTHORIZED: Authentication required` | `42501` | Unauthenticated session | Unauthenticated caller |
| 2. `v_caller_id IS NULL` | L146–148 | `NOT_PROVISIONED: User identity not provisioned` | `P0002` | Caller's own provisioning state | Authenticated caller |
| 3. `v_caller_status <> 'active'` | L151–154 | `ACCOUNT_SUSPENDED: Account is not active` | `42501` | Caller's own status | Caller |
| 4. `v_public_id !~ '^LEX-[A-Z2-9]{6}$'` | L157–159 | `INVALID_PUBLIC_ID: Valid LocalExchange public ID is required` | `22023` | Input syntax validity | Caller |
| 5. `char_length(v_reason) > 200` | L166–168 | `INVALID_REASON: Block reason cannot exceed 200 characters` | `22023` | Input length validity | Caller |
| 6. `_idempotency_prepare` mismatch | L171–190 | `IDEMPOTENCY_CONFLICT: ...` | `23505` | Caller's own prior key mismatch | Caller |
| 7. **`v_target_id IS NULL`** | L203–205 | **`COUNTERPARTY_NOT_FOUND: Counterparty not found`** | **`P0002`** | **Whether `LEX-XXXXXX` exists** | **Any active user; unthrottled (`SEC-DB-02a`)** |
| 8. `v_target_id = v_caller_id` | L208–210 | `SELF_BLOCK_NOT_ALLOWED: You cannot block your own account` | `22023` | Matches caller's own ID (already known) | Caller |
| 9. **`v_target_status <> 'active'`** | L213–215 | **`COUNTERPARTY_UNAVAILABLE: Counterparty account is not active`** | **`55000`** | **Account exists AND is suspended/inactive (`SEC-DB-02a`)** | **Any active user; unthrottled** |
| 10. Existing row in `user_blocks` | L218–225 | `USER_ALREADY_BLOCKED: User is already blocked` | `23505` | Caller's own outbound block state | Caller |
| 11. **`v_blocks_1h >= 20`** | L228–238 | **`BLOCK_RATE_LIMITED: ...`** | **`54000`** | **Fires AFTER checks 7–10 -> active-account oracle once capped (`SEC-DB-02b`)** | **Rate-limited active user** |

### 3.2 `public.submit_counterparty_report(...)` Error Order & Exposure
| Execution Order & Condition | Line Ref (`20261222120000` / `20261209154000`) | Code & Message | SQLSTATE | Exposed Information | Who Can Observe / Impact |
|---|---|---|---|---|---|
| 1–3. Auth / provisioned / active | `120000` L491–509 | `UNAUTHORIZED` / `NOT_PROVISIONED` / `ACCOUNT_SUSPENDED` | `42501` / `P0002` | Caller state only | Caller |
| 4. Bad `public_id` format | `120000` L512–514 | `INVALID_PUBLIC_ID` | `22023` | Syntax only | Caller |
| 5. Both refs NULL | `120000` L517–519 | `INTERACTION_CONTEXT_REQUIRED` | `22023` | Validation error | Caller |
| 6. Caller not in `p_allocation_id` (or bad UUID) | `120000` L524–535 | `INVALID_ALLOCATION_REF: Reporter and reported user are not participants in allocation` | `42501` | Caller's own allocation participation (`non-participants fail identically for nonexistent/unowned alloc IDs`) | **Outsiders blocked here — safe** |
| 7. Caller not in `p_conversation_id` (or bad UUID) | `120000` L538–549 | `INVALID_CONVERSATION_REF: Reporter and reported user are not participants in conversation` | `42501` | Caller's own conversation participation | **Outsiders blocked here — safe** |
| 8. `v_public_id = v_reporter_public_id` | `120000` L552–554 | `SELF_REPORT_NOT_ALLOWED` | `22023` | Matches caller's own ID | Caller |
| 9. **`v_reported_user_id IS NULL`** | `120000` L557–564 | **`REPORTED_USER_NOT_FOUND: Reported user does not exist`** | **`P0002`** | **Target account non-existence (`SEC-DB-02c`)** | **Any user holding 1 valid alloc/conv** |
| 10. Category/desc/evidence invalid inside `submit_user_report` | `154000` L129–197 | `INVALID_REPORT_CATEGORY` / `INVALID_REPORT_DESCRIPTION` / `INVALID_EVIDENCE_PAYLOAD` | `22023` | Runs **before** target participation check (`SEC-DB-02c` pre-validation oracle) | **User with 1 valid alloc/conv** |
| 11. Target not in `p_allocation_id` or `p_conversation_id` | `154000` L206–242 | `INVALID_ALLOCATION_REF` / `INVALID_CONVERSATION_REF` | `42501` | Account **exists** globally, not in caller's allocation/conv (`SEC-DB-02c`) | **User with 1 valid alloc/conv** |
| 12. Alloc != Conv | `154000` L244–249 | `MISMATCHED_REPORT_REFS` | `22023` | Reference mismatch (caller already owns alloc/conv) | Caller |

---

## 4. Account-Enumeration Risk & Information Distinction Assessment

### 4.1 Explicit Information Boundary Classification
| Data Category | Intentionally Public? | Actually Exposed Today | Necessary for Legitimate Functionality? | Finding / Classification |
|---|---|---|---|---|
| **Public profile info** (`display_name`, `public_id` `LEX-XXXXXX`, city tier shown on discovery/match/chat) | **Yes** | Shown only to matched/discovered peers (`get_my_blocked_users` shows only caller's already-blocked peers). | Yes | **Acceptable / Intentional** |
| **Account existence of strangers** (arbitrary `LEX-XXXXXX` not shared in discovery/match/chat) | **No** | Distinguishable via `block_counterparty` (`P0002` vs `55000` vs `200`/`54000`) and via `submit_counterparty_report` when holding >=1 valid alloc/conv (`P0002` vs `42501`/`22023`). | **No** — callers do not need to know whether an unlinked `LEX-XXXXXX` exists vs is inactive/ineligible. | **`SEC-DB-02a`, `SEC-DB-02b`, `SEC-DB-02c` (`LOW`)** |
| **Internal account status** (`suspended` / `deleted` / `pending` vs nonexistent) | **No** | `block_counterparty` line 214 explicitly states `"Counterparty account is not active"` (`55000`), distinguishing suspended accounts from nonexistent IDs (`P0002`). | **No** — a neutral unavailable error suffices. | **`SEC-DB-02a` (`LOW`)** |
| **Private allocation/conversation membership** (whether Peer X is in Alloc Y / Conv Z) | **No (outsiders)** | Outsiders fail at caller participation check (`120000` L532 & L546) with identical `42501` regardless of target `public_id` or target UUID existence; existing participants already know their single counterparty in a 2-party allocation/conv. | Yes (caller's own participation check). | **Protected (`PASS`)** |
| **Authorization failures** (`42501`) | Internal signal | Caller suspended / unauthenticated / non-participant fail identically without revealing third-party data. | Yes | **Protected (`PASS`)** |

### 4.2 Detailed Findings
- **Finding ID:** `SEC-DB-02a` | **Severity:** `LOW` | **Blocks Day 6–7 Acceptance:** No
  - **File/Line:** [20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L203-L216)
  - **Impact:** Any authenticated active user can distinguish nonexistent `LEX-XXXXXX` (`COUNTERPARTY_NOT_FOUND`, `P0002`) from inactive/suspended accounts (`COUNTERPARTY_UNAVAILABLE`, `55000`) and active accounts (`200 OK`) via `block_counterparty`, with negative lookups incurring zero rate-limit penalty. Mitigated somewhat by the `32^6` (`1,073,741,824`) random ID space (`LEX-[A-Z2-9]{6}`), making blind brute-force enumeration impractical unless probing leaked/guessed public IDs.
  - **Evidence:** Static analysis + [verify_stage4_day6_7_block_and_report.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_day6_7_block_and_report.sql#L363-L375) verifying `P0002` for `'LEX-ZZZZZZ'` and `55000` for `v_pub_susp`.
  - **Remediation:** Check self-block (`22023`) BEFORE target lookup, and merge `v_target_id IS NULL OR v_target_status <> 'active'` into one neutral `COUNTERPARTY_UNAVAILABLE` (`55000`) error.

- **Finding ID:** `SEC-DB-02b` | **Severity:** `LOW` | **Blocks Day 6–7 Acceptance:** No
  - **File/Line:** [20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L196-L238)
  - **Impact:** Because `v_blocks_1h >= 20` is evaluated at line 235 *after* target lookup (line 196) and nonexistent/inactive rejections (lines 203, 213), an attacker who first exhausts their 20/hour block quota can subsequently probe unlimited `LEX-XXXXXX` IDs without touching `user_blocks`: inactive/nonexistent IDs return `55000`/`P0002`, while **active** IDs return `54000 BLOCK_RATE_LIMITED`.
  - **Evidence:** Static code trace of lines 196–238 (`audit_logs` only records successful blocks; lines 203/213 raise before line 228).
  - **Remediation:** Move the `v_blocks_1h >= 20` rate-limit check **before** the `platform_users` target lookup (right after format validation, self-check, and `_idempotency_prepare`).

- **Finding ID:** `SEC-DB-02c` | **Severity:** `LOW` | **Blocks Day 6–7 Acceptance:** No
  - **File/Line:** [20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L557-L574) and [20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql#L129-L242)
  - **Impact:** Once a caller has *any* valid `allocation_id` or `conversation_id`, calling `submit_counterparty_report` with a non-participant `p_reported_public_id` returns `P0002 REPORTED_USER_NOT_FOUND` if the `LEX-XXXXXX` ID does not exist, versus `42501 INVALID_ALLOCATION_REF` / `INVALID_CONVERSATION_REF` (or `22023 INVALID_REPORT_CATEGORY` / `INVALID_REPORT_DESCRIPTION` on malformed payloads) if that account exists elsewhere on the platform.
  - **Evidence:** Static code trace + [verify_stage4_35_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_35_hardening.sql#L407) asserting `no_data_found` (`P0002`) when passing `'LEX-ZZZZZZ'` with caller's `v_alloc_completed`.
  - **Remediation:** In `submit_counterparty_report`, resolve target participation inside `p_allocation_id` / `p_conversation_id` **before** calling `submit_user_report`, and return identical `42501 INVALID_ALLOCATION_REF` / `INVALID_CONVERSATION_REF` whenever `v_reported_user_id IS NULL` OR the target does not participate in that reference (without leaking existence via `P0002` or validation order).

---

## 5. Timing & Response Channel Analysis

- **HTTP Status / Payload Differences Observed & Inferred:**
  - Observed PostgREST v16 behavior in `verify_stage4_13_a_http_and_aal2.ps1`: `42501` -> HTTP `403`, `22023` -> HTTP `400`, `23505` -> HTTP `409`.
  - Distinct PostgreSQL SQLSTATEs (`P0002` vs `55000` vs `42501` vs `22023` vs `54000`) produce distinct JSON `code` and `message` strings (and distinct PostgREST HTTP statuses, e.g. `P0002` vs `42501` `403`).
- **Timing Analysis (Static Path Inspection):**
  - *In `block_counterparty`:* Currently, `v_target_id IS NULL` and `v_target_status <> 'active'` already execute the exact same indexed query (`WHERE pu.public_id = v_public_id`) and differ only in error message; however, an active unblocked target proceeds to `audit_logs` count + `INSERT INTO user_blocks` + location-share revocation trigger + `INSERT INTO audit_logs` (inherently distinguishable from both response `200 OK` and write latency). After remediation, nonexistent and inactive accounts exit on the exact same `IF v_target_id IS NULL OR v_target_status <> 'active'` condition, eliminating timing divergence between them; rate-limited calls (`>= 20/h`) also exit before querying targets.
  - *In `submit_counterparty_report`:* Currently, `v_reported_user_id IS NULL` fails inside `submit_counterparty_report` (line 563), whereas existing non-participants enter `submit_user_report` (acquiring an advisory xact lock, re-querying `platform_users`, validating regexes/JSONB, and checking participation), creating both an explicit error difference and extra work before failing. Moving target-participation verification directly into `submit_counterparty_report` using an indexed join before `submit_user_report` makes nonexistent and non-participant checks execute identical constant-time paths and return identical `42501`.
  - *Note:* Live microsecond timing benchmarks on PostgreSQL were **not** executed (`NOT VERIFIED`); timing invariance for unified paths is reasoned from identical SQL execution paths and single exit conditions.

---

## 6. Flutter Error-Display Assessment

Inspected [trust_repository.dart](file:///C:/Projects/LocalExchange/lib/features/trust/data/trust_repository.dart#L424-L547), [blocked_user.dart](file:///C:/Projects/LocalExchange/lib/features/trust/domain/blocked_user.dart), [user_report.dart](file:///C:/Projects/LocalExchange/lib/features/trust/domain/user_report.dart), [trust_provider.dart](file:///C:/Projects/LocalExchange/lib/features/trust/presentation/trust_provider.dart), [block_counterparty_dialog.dart](file:///C:/Projects/LocalExchange/lib/features/trust/presentation/widgets/block_counterparty_dialog.dart), and [submit_report_sheet.dart](file:///C:/Projects/LocalExchange/lib/features/trust/presentation/widgets/submit_report_sheet.dart):

- **Neutral Mapping Already Present in `SupabaseTrustRepository._mapPostgrestError`:**
  - `COUNTERPARTY_NOT_FOUND`, `COUNTERPARTY_UNAVAILABLE`, `REPORTED_USER_NOT_FOUND`, `USER_BLOCKED`, and `CONVERSATION_UNAVAILABLE` (lines 488–497) all collapse to **one identical message**: `'This user or exchange interaction is currently unavailable.'` (`code: 'counterparty_unavailable'`).
  - `INVALID_ALLOCATION_REF`, `INVALID_CONVERSATION_REF`, and `MISMATCHED_REPORT_REFS` (lines 498–506) all collapse to: `'Reports must reference a valid shared exchange allocation or conversation.'` (`code: 'invalid_interaction_context'`).
- **UI Exposure:** Both `BlockedUsersNotifier` / `ReportSubmissionNotifier` and UI widgets (`showBlockCounterpartyDialog`, `SubmitReportSheet`) render only the mapped `AppException.message`, never raw `PostgrestException.message` or `err.code`. Also, Flutter exposes **no free-text public-ID lookup box** for blocking or reporting — calls originate only from visible peer cards/chats/matches.
- **Conclusion:** **Flutter error handling is already privacy-safe and requires zero code changes.** The vulnerability lives strictly at the PostgreSQL/PostgREST RPC layer (`SEC-DB-02`), which direct authenticated callers can invoke outside the Flutter UI.

---

## 7. Regression & `SEC-DB-01` Compatibility Dependencies

| Artifact | Dependency on Current Error Codes | Impact of Proposed Remediation |
|---|---|---|
| [20261222180000_day6_7_sec_db_01_trust_permission_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222180000_day6_7_sec_db_01_trust_permission_hardening.sql) | Revokes `user_blocks` DML and `submit_user_report` `EXECUTE` from `authenticated`; requires `block_counterparty` and `submit_counterparty_report` to keep `authenticated` `EXECUTE` and `SECURITY DEFINER`. | **100% Preserved** — new migration re-applies `REVOKE ALL ... FROM PUBLIC, anon` + `GRANT EXECUTE ... TO authenticated` on the two replaced functions without altering `user_blocks` or `submit_user_report` grants. |
| [verify_stage4_day6_7_block_and_report.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_day6_7_block_and_report.sql#L363-L375) | Line 367 asserts `SQLSTATE 'P0002'` for `'LEX-ZZZZZZ'` and line 374 asserts `SQLSTATE '55000'` for `v_pub_susp`. | **Requires test update:** Line 367 updates to `SQLSTATE '55000'` (verifying nonexistent and suspended targets fail identically!). Also add non-participant `LEX-OTHER` vs `'LEX-ZZZZZZ'` parity check in Section 9. |
| [verify_stage4_35_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_35_hardening.sql#L404-L409) | Line 407 (test A5) asserts `WHEN no_data_found` (`P0002`) when calling `submit_counterparty_report('LEX-ZZZZZZ', ..., v_alloc_completed, NULL)`. | **Requires test update:** Update A5 to expect `WHEN insufficient_privilege` (`42501`), matching `INVALID_ALLOCATION_REF`. |
| Remaining 22 SQL suites, HTTP/AAL2 scripts (`verify_stage4_13_a_http_and_aal2.ps1`, `m6_b`), and all 197 Flutter tests | Use valid active targets or test `INTERACTION_CONTEXT_REQUIRED`/`CONVERSATION_UNAVAILABLE`/`USER_ALREADY_BLOCKED`. | **No impact**. |

---

## 8. Proposed Neutral Response Behavior & Exact SQL Changes

### 8.1 Proposed Neutral Response Behavior
1. **`public.block_counterparty(...)`:**
   - Caller auth + active check (`42501` / `P0002`).
   - Format (`22023 INVALID_PUBLIC_ID`), reason length (`22023 INVALID_REASON`), self-check using `v_caller_public_id` (`22023 SELF_BLOCK_NOT_ALLOWED`).
   - Idempotency prepare (`23505 IDEMPOTENCY_CONFLICT` or replay).
   - **Per-caller advisory lock + `v_blocks_1h >= 20` check BEFORE target lookup** (`54000 BLOCK_RATE_LIMITED`).
   - Target lookup: `IF v_target_id IS NULL OR v_target_status <> 'active'` -> **single neutral error `COUNTERPARTY_UNAVAILABLE: Counterparty is not available` (`ERRCODE = '55000'`)**.
2. **`public.submit_counterparty_report(...)`:**
   - Caller auth + active check, format check, `p_allocation_id IS NULL AND p_conversation_id IS NULL` (`22023`).
   - Verify caller participates in `p_allocation_id` / `p_conversation_id` (`42501`). Also verify `p_allocation_id` and `p_conversation_id` match if both are provided (`22023 MISMATCHED_REPORT_REFS` — note caller already proved membership in both).
   - Self-report check (`v_public_id = v_reporter_public_id` -> `22023 SELF_REPORT_NOT_ALLOWED`).
   - Resolve `v_reported_user_id` AND verify target participation in `p_allocation_id` / `p_conversation_id` **BEFORE** calling `submit_user_report(...)`:
     - If `p_allocation_id IS NOT NULL` and (`v_reported_user_id IS NULL` OR target not in `ma`), raise `42501 INVALID_ALLOCATION_REF`.
     - If `p_conversation_id IS NOT NULL` and (`v_reported_user_id IS NULL` OR target not in `conversation_participants`), raise `42501 INVALID_CONVERSATION_REF`.
   - Only when both caller and target are verified participants of the exact reference(s) does it delegate to `public.submit_user_report(...)`.

### 8.2 Exact Proposed SQL Change (Forward-Only Migration Outline)
- `CREATE OR REPLACE FUNCTION public.block_counterparty(p_counterparty_public_id TEXT, p_reason TEXT DEFAULT NULL, p_idempotency_key UUID DEFAULT NULL)` (`SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`):
  - Select `pu.id, pu.public_id, pu.account_status, pu.role` into `v_caller_id, v_caller_public_id, ...`.
  - Check `IF v_public_id = v_caller_public_id THEN RAISE EXCEPTION 'SELF_BLOCK_NOT_ALLOWED: ...' USING ERRCODE = '22023'; END IF;` before `_idempotency_prepare` / target query.
  - After `_idempotency_prepare`, acquire `pg_advisory_xact_lock`, run `v_blocks_1h >= 20` rate-limit check BEFORE `SELECT ... FROM platform_users WHERE public_id = v_public_id`.
  - Merge target checks:
    ```sql
    IF v_target_id IS NULL OR v_target_status <> 'active' THEN
        RAISE EXCEPTION 'COUNTERPARTY_UNAVAILABLE: Counterparty is not available'
            USING ERRCODE = '55000';
    END IF;
    ```
- `CREATE OR REPLACE FUNCTION public.submit_counterparty_report(p_reported_public_id TEXT, p_category TEXT, p_description TEXT, p_allocation_id UUID DEFAULT NULL, p_conversation_id UUID DEFAULT NULL, p_evidence_refs JSONB DEFAULT '{}'::jsonb)` (`SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`):
  - Check caller participation (and alloc/conv consistency if both non-null), check self-report (`22023`), resolve `v_reported_user_id`, then enforce target participation in `p_allocation_id` / `p_conversation_id` raising `42501 INVALID_ALLOCATION_REF` / `INVALID_CONVERSATION_REF` for `v_reported_user_id IS NULL` OR non-participant target prior to calling `public.submit_user_report(...)`.
- Preserve `REVOKE ALL ... FROM PUBLIC, anon; GRANT EXECUTE ... TO authenticated;` on both functions, and keep `SEC-DB-01` grants untouched (verify postconditions too).

---

## 9. Proposed Flutter Changes, Compatibility, Testing & Rollback

### 9.1 Exact Proposed Flutter Changes
- **None required.** [trust_repository.dart](file:///C:/Projects/LocalExchange/lib/features/trust/data/trust_repository.dart#L488-L506) already maps `COUNTERPARTY_UNAVAILABLE` and `INVALID_ALLOCATION_REF`/`INVALID_CONVERSATION_REF` identically to neutral user-facing copy. (Keeping existing `COUNTERPARTY_NOT_FOUND`/`REPORTED_USER_NOT_FOUND` fallback checks in `_mapPostgrestError` is harmless.)

### 9.2 Backward-Compatibility Risks
- **API / Client Risk:** Low. Any external caller that specifically parsed `COUNTERPARTY_NOT_FOUND` (`P0002`) or `REPORTED_USER_NOT_FOUND` (`P0002`) instead of `COUNTERPARTY_UNAVAILABLE` (`55000`) / `INVALID_ALLOCATION_REF` (`42501`) will observe the unified error code — which is the intended privacy improvement. Flutter clients are unaffected.

### 9.3 Required Regression Tests (Upon Approval)
1. **Update `verify_stage4_day6_7_block_and_report.sql`:**
   - Assert nonexistent `'LEX-ZZZZZZ'` and suspended `v_pub_susp` return identical `SQLSTATE '55000'` and identical neutral error code (`COUNTERPARTY_UNAVAILABLE`) in `block_counterparty`.
   - Assert once `v_blocks_1h >= 20` is reached, `block_counterparty` rejects `'LEX-ZZZZZZ'`, `v_pub_susp`, and active `v_pub_c` identically with `SQLSTATE '54000'` (`BLOCK_RATE_LIMITED`).
   - Assert `submit_counterparty_report` with caller's valid `v_alloc_id` / `v_conv_id` returns identical `SQLSTATE '42501'` (`INVALID_ALLOCATION_REF` / `INVALID_CONVERSATION_REF`) for `'LEX-ZZZZZZ'` (nonexistent) AND `v_pub_c` (existing non-participant), even when malformed `category` or short `description` is passed.
   - Verify all `SEC-DB-01` privilege denials remain intact.
2. **Update `verify_stage4_35_hardening.sql` (A5):** Expect `insufficient_privilege` (`42501`) instead of `no_data_found` (`P0002`).
3. **Full Disposable PG 17.12 Verification:** Clean `35/35` migration bootstrap, `24/24` SQL suites PASS, HTTP/AAL2 & PostgREST error parity verification (verifying identical HTTP status codes & payloads for nonexistent vs inactive/non-participant probes), plus full Flutter test suite.

### 9.4 Rollback Considerations
- Forward-only rollback (if ever needed): restore the Phase 1 (`20261222120000`) bodies of `block_counterparty` and `submit_counterparty_report` in a new forward-only migration with identical `SECURITY DEFINER`, `search_path`, and `GRANT EXECUTE TO authenticated` (`SEC-DB-01` grants remain untouched). Lossless and instantaneous (no table/data changes).

---

## 10. Final Recommendation

- **Recommendation:** **`SAFE TO REMEDIATE`**
- **Rationale:** `SEC-DB-02` reflects three real, low-severity error/order discrepancies in `block_counterparty` and `submit_counterparty_report`. Consolidating target errors, checking block rate limits before target lookup, and verifying target allocation/conversation membership before `submit_user_report` eliminates the probes cleanly in SQL with zero Flutter changes, zero impact on legitimate workflows, and full preservation of `SEC-DB-01` permissions.

Stopping here and awaiting explicit owner approval before making any migration, code, or test edits.
