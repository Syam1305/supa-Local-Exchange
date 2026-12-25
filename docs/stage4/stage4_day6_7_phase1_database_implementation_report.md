# LocalExchange — Stage 4 Day 6–7, Phase 1: Secure Trust Database Implementation & Local Verification Report

- **Date:** 2026-12-22
- **Workspace:** `C:\Projects\LocalExchange` (`branch: main`)
- **Git `HEAD` / `origin/main`:** `d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495` (unmodified)
- **Scope:** Strictly local Phase 1 database implementation and disposable isolated PostgreSQL `17.12` verification for **User Blocking**, **Unblocking**, **Counterparty Reporting**, **Automatic Active Location-Share Revocation**, and **Caller-Only Non-Oracle Block Status**. Zero Flutter UI edits, zero edits to existing migrations, zero Git commits/pushes, zero changes to `supabase_db_local_exchange` (`29` migrations untouched), and zero Supabase Cloud (`odfnltinkpjwsafvjbon`) mutations.

---

## 1. Delivered Artifacts & SHA-256 Registry

| Artifact | Purpose | SHA-256 |
|---|---|---|
| [20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql) | Forward-only migration #33 adding indexes, RLS tightening, auto location-share revocation trigger, 5 trust RPCs, and `is_counterparty_blocked_by_me` flag | `C067794B70736EB7FCD26C6E585D79024A3242E4EA477CF4FF266CB626467D45` |
| [verify_stage4_day6_7_block_and_report.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_day6_7_block_and_report.sql) | Isolated transactional SQL security & regression suite for all Phase 1 trust requirements | `2D663A21BAB36133F94C6069D4A8F3CFB0744ED0868FD886E7417FF13CE52B1B` |
| [stage4_day6_7_phase1_database_execution_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day6_7_phase1_database_execution_matrix.json) | Machine-readable migration, catalog, SQL, HTTP, and AAL2 verification matrix | Created in Phase 1 |

---

## 2. Schema, Index, Trigger & Authorization Architecture

### 2.1 Indexes Added
- `idx_user_blocks_blocked_blocker` on `public.user_blocks (blocked_user_id, blocker_user_id)`
- `idx_user_reports_reported_created` on `public.user_reports (reported_user_id, created_at DESC)`
- `idx_user_reports_status_created` on `public.user_reports (status, created_at ASC)`
- `idx_user_reports_allocation` partial index on `public.user_reports (allocation_id) WHERE allocation_id IS NOT NULL`
- `idx_user_reports_conversation` partial index on `public.user_reports (conversation_id) WHERE conversation_id IS NOT NULL`

### 2.2 RLS Hardening & Active Location-Share Revocation
- **RLS Consistency (`public.user_blocks`):** Tightened `user_blocks_select_blocker` and `user_blocks_delete_blocker` to require `public.is_active_platform_user()` (matching `user_blocks_insert_blocker`), blocking suspended/deleted accounts from reading or removing blocks directly while preserving `GRANT SELECT, INSERT, DELETE ON public.user_blocks TO authenticated` so legacy contracts remain intact.
- **Automatic Location Privacy Trigger (`trg_user_blocks_revoke_location_shares`):** `AFTER INSERT ON public.user_blocks FOR EACH ROW` executes `private._on_user_block_inserted_revoke_location()` (`SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`, `REVOKE ALL FROM PUBLIC, anon, authenticated`), revoking any `'active'` row in `public.temporary_location_shares` in either direction between `NEW.blocker_user_id` and `NEW.blocked_user_id` (`status = 'revoked'`, `revoked_at = COALESCE(revoked_at, now())`, `current_point = NULL`) without granting `authenticated` direct `UPDATE` on `temporary_location_shares`.

### 2.3 Server-Derived RPC Signatures & Authorization Rules

All 5 client-callable RPCs use `SECURITY DEFINER`, pinned `SET search_path = pg_catalog, public, extensions`, `REVOKE ALL ... FROM PUBLIC, anon`, `GRANT EXECUTE ... TO authenticated`, server-verified `auth.uid()` + `account_status = 'active'`, and **never** expose internal user UUIDs (`platform_users.id`, `blocker_user_id`, `blocked_user_id`, `reporter_user_id`, `reported_user_id`):

| Function | Signature & Volatility | Core Authorization, Anti-Oracle & Security Rules |
|---|---|---|
| `public.block_counterparty` | `(p_counterparty_public_id TEXT, p_reason TEXT DEFAULT NULL, p_idempotency_key UUID DEFAULT NULL) RETURNS JSONB` (`VOLATILE`) | Validates `^LEX-[A-Z2-9]{6}$`; sanitizes `[[:cntrl:]]+` & enforces `<= 200` char `reason`; `_idempotency_prepare` / `_idempotency_store`; per-caller advisory lock; rejects self (`22023`), nonexistent (`P0002`), inactive target (`55000`), duplicate active block (`23505` `USER_ALREADY_BLOCKED`), & `20/1h` abuse cap (`54000`); logs `'user_block.created'` to `audit_logs`; triggers live location revocation. |
| `public.unblock_counterparty` | `(p_counterparty_public_id TEXT) RETURNS JSONB` (`VOLATILE`) | Validates `^LEX-[A-Z2-9]{6}$`; rejects self-unblock (`22023`); acquires caller advisory lock; deletes only `blocker_user_id = v_caller_id AND pu.public_id = v_public_id`; logs `'user_block.removed'` when deleted; idempotent on repeat calls and nonexistent/non-blocked `LEX-XXXXXX` (`unblocked: false, already_unblocked: true`) to eliminate existence probing. |
| `public.get_my_blocked_users` | `() RETURNS JSONB` (`STABLE`) | Returns ordered JSON array of caller's blocked peers (`block_id`, `blocked_public_id`, `blocked_display_name`, `reason`, `created_at`). Blocked peers always see `[]` for blocks targeting them. |
| `public.submit_counterparty_report` | `(p_reported_public_id TEXT, p_category TEXT, p_description TEXT, p_allocation_id UUID DEFAULT NULL, p_conversation_id UUID DEFAULT NULL, p_evidence_refs JSONB DEFAULT '{}'::jsonb) RETURNS JSONB` (`VOLATILE`) | Validates format, requires `p_allocation_id`/`p_conversation_id`, and checks caller participation in the referenced allocation/conversation **before** resolving `p_reported_public_id` (preventing arbitrary `public_id` probing); rejects self-report; delegates cleanly to existing `public.submit_user_report(...)` (preserving all 6 categories, `10..2000` chars, 4 KB evidence guard, `5/1h` & `15/24h` rate limits, duplicate open check, advisory lock, & `'user_report.submitted'` audit log); strips `reported_user_id` UUID from JSON output. |
| `public.get_my_submitted_reports` | `() RETURNS JSONB` (`STABLE`) | Returns ordered JSON array of caller's submitted reports (`id`, `reported_public_id`, `allocation_id`, `conversation_id`, `category`, `status`, `description_preview`, `created_at`, `updated_at`) without internal user UUIDs or admin review fields. |

### 2.4 Caller-Only Non-Oracle Flag (`is_counterparty_blocked_by_me`)
Updated internal helpers `public._build_conversation_summary(UUID, UUID)` and `public._build_my_match_request_payload(UUID, UUID)` (`REVOKE ALL FROM PUBLIC, anon, authenticated`) to compute:
`EXISTS (SELECT 1 FROM public.user_blocks AS ub WHERE ub.blocker_user_id = p_viewer_user_id AND ub.blocked_user_id = cp_pu.id)`
This queries **strictly** the caller's own outbound block row (`blocker_user_id = p_viewer_user_id`), never reveals whether the counterparty blocked the caller (`blocked` peers observe `false`), and preserves neutral `'USER_BLOCKED'` / `'CONVERSATION_UNAVAILABLE'` errors.

---

## 3. Isolated Disposable PostgreSQL 17.12 Verification Results

Executed in an internal-only Docker stack (`lex_d67_net`, `Internal = true`, `0` host ports) on `PostgreSQL 17.12` (`server_version_num = 170012`), `GoTrue v2.199.0`, `PostgREST v16.6`, and `Kong 2.8.1`, initialized empty (`0` public tables, `0` `auth.users`):

- **Sequential Migrations:** **`33 / 33` PASS** (`20261222120000_day6_7_trust_block_report_foundation.sql` applied in `379 ms`).
- **Catalog & Privilege Checks:** `public_tables = 26`, `rls_enabled = 26`, `cron_jobs = 2`, `unpinned_secdef_cnt = 0`, `d67_indexes = 5`, `d67_trigger = 1`, `d67_priv_public_anon = 0`, `d67_trig_priv_auth = false`, `messages_priv_auth = false`, `user_reports_insert_auth = false`.
- **Day 6–7 SQL Suite ([verify_stage4_day6_7_block_and_report.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_day6_7_block_and_report.sql)):** **`PASS`** (`exit 0`, `557 ms`).
- **All Existing Legacy Stage 2 & Stage 4 SQL Suites (`22 / 22`):** **`PASS`** (`exit 0`).
- **Day 6–7 HTTP PostgREST Probes (`http://kong:8000/rest/v1/rpc/*`):** **`PASS` (`7 / 7` checks)** — confirmed `anon` denial across all 5 RPCs, HTTP `block_counterparty` with zero UUID leak, asymmetric `is_counterparty_blocked_by_me` (`true` for blocker A, `false` for blocked B), `403 CONVERSATION_UNAVAILABLE` on blocked send, idempotent `unblock_counterparty`, and `submit_counterparty_report` + `get_my_submitted_reports` + empty direct `user_reports` visibility for B.
- **All 4 Existing PowerShell HTTP / Concurrency / GoTrue AAL2 Suites:** **`4 / 4` PASS** (`verify_stage4_13_a_http_and_aal2.ps1`, `verify_stage4_45_m6_b_concurrency.ps1`, `verify_stage4_45_m6_c_gotrue_aal2_integration.ps1`, `verify_stage4_45_m6_d_gotrue_aal2.ps1`).
- **Environment Cleanup:** All 5 disposable `lex_d67_*` containers and `lex_d67_net` removed cleanly; `supabase_db_local_exchange` verified untouched (`29` migrations); `git diff --check` exited `0`.

---

## 4. Outstanding Issues & Verification Caveat

1. **Observed Pre-Existing Test Tie-Breaker Flake (`verify_day3_conversations_and_chat.sql`, `1 / 24` SQL suites failed in sweep):**
   - `verify_day3_conversations_and_chat.sql` failed at lines `332-337` (`exit 3`, `477 ms`) with `Moderator dispute detail message evidence mismatch` because both messages (`v_msg_id` deleted & `v_msg_id_2` `'Confirming 4pm'`) were inserted inside a single `BEGIN ... ROLLBACK` transaction (identical `created_at` from transaction `now()`), and `get_moderator_dispute_detail` tie-breaks by `(m.created_at ASC, m.id ASC)`. When `gen_random_uuid()` produces `v_msg_id_2 < v_msg_id`, `'Confirming 4pm'` sorts at array index `0` instead of index `1`.
   - Every security check inside `verify_day3_conversations_and_chat.sql` (direct table denials, blocking/unblocking, post-dispute freeze, soft-delete trigger, Realtime publication check, and masked `body_text = null` in moderator detail) executed prior to that index-order assertion, and all Day 3 HTTP/SQL checks across `verify_stage4_13_a_http_and_aal2.ps1`, `verify_stage4_13_a_fixtures.sql`, and `verify_stage4_39_batch2_disputes.sql` passed. Because Phase 1 strictly forbids modifying existing Day 3 artifacts, `verify_day3_conversations_and_chat.sql` was kept untouched.
2. **Deferred Phases:** Flutter `trust` repository/providers/UI (`Phases 3–4`), optional admin `user_reports` queue/resolve RPCs (`Phase 5`), and Cloud staging deployment (`odfnltinkpjwsafvjbon`, currently at `30` migrations) remain out of scope for Phase 1 and await owner review.
