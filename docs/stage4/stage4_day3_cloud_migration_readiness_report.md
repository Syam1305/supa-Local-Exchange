# LocalExchange — Day 3 Cloud Migration Readiness Audit

**Audit Date:** 2026-12-21  
**Target Migration:** [20261220150000_day3_conversations_and_chat_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql)  
**Target Cloud Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project`; `env.cloud.local.json`: `APP_ENV=staging`, Supabase CLI metadata `environment: production`)  
**Cloud PostgreSQL Version:** `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`server_version_num = 170012`)  
**Migration Baseline:** `30` applied on Cloud (`202611270001`–`20261218000000`), `31` local (`20261220150000` pending)  
**Authorization Boundary:** **READ-ONLY AUDIT** — Zero Cloud writes, zero `supabase db push`, zero Auth/RLS/grant/function/trigger edits, zero local code/migration/matrix edits.  
**Overall Readiness Verdict:** **`READY WITH CONDITIONS`** *(Technical compatibility and security design pass with non-blocking warnings; deployment requires explicit owner authorization, a fresh pre-push backup, and post-push verification — this verdict is NOT deployment authorization).*

---

## 1. Migration Overview (`20261220150000_day3_conversations_and_chat_rpcs.sql`)

| Category | Objects in Day 3 Migration | Details |
|---|---|---|
| **Tables Created / Altered** | **None (`0`)** | Reuses existing Stage 2/4 tables: `conversations`, `conversation_participants`, `messages`, `match_requests`, `match_allocations`, `exchange_sessions`, `disputes`, `platform_users`, `user_profiles`, `notification_events`, `audit_logs`, `match_events`, `idempotency_keys`, `user_blocks`. |
| **Columns / Keys / Constraints / Indexes / Triggers** | **None (`0`)** | No DDL changes to columns, PKs, FKs, unique constraints, indexes, or triggers (`trg_conversations_updated_at` already exists). |
| **New Internal Helpers (`SECURITY DEFINER`)** | `2` functions | `_ensure_allocation_conversation(UUID) -> UUID`, `_build_conversation_summary(UUID, UUID) -> JSONB`. Both pin `SET search_path = pg_catalog, public, extensions`, revoke `PUBLIC`/`anon`/`authenticated`, and grant `EXECUTE` only to `postgres, service_role`. |
| **Replaced Match Functions (`SECURITY DEFINER`)** | `2` functions | `_build_my_match_request_payload(UUID, UUID)` (adds `allocation.conversation` JSON object + `LEFT JOIN public.conversations`) and `respond_to_match_request(uuid, text, uuid)` (adds `PERFORM public._ensure_allocation_conversation(v_allocation_id);` inside the `'accept'` branch). |
| **New Client Chat RPCs (`SECURITY DEFINER`)** | `6` functions | `ensure_exchange_conversation(UUID)`, `get_my_conversations()`, `get_conversation_messages(UUID, TIMESTAMPTZ, INT)`, `send_exchange_message(UUID, TEXT, UUID)`, `delete_my_exchange_message(UUID)`, `mark_conversation_read(UUID)`. All revoke `PUBLIC`/`anon` and grant `EXECUTE` to `authenticated, service_role`. |
| **`search_path` Configuration** | `10 / 10` pinned | `9` functions pin `pg_catalog, public, extensions`; `send_exchange_message` pins `pg_catalog, private, public, extensions` (to invoke `private.is_blocked_pair`). |
| **RLS Policies / Table Grants** | **None (`0`)** | Existing RLS policies and table/column grants remain unchanged. |
| **Data Backfill (`DO $$`)** | Conditional backfill | Iterates `match_allocations` without a `conversations` row and calls `_ensure_allocation_conversation(v_alloc_id)` (`active` for open holds, `read_only` for terminal allocations). |
| **Realtime Publication (`DO $$`)** | `supabase_realtime` | Guardedly executes `ALTER PUBLICATION supabase_realtime ADD TABLE public.conversations;` and `public.messages;` if not already present. |
| **Prerequisite Migrations** | `202611270004`, `202611270005`, `202612020002`, `20261206033449`, `20261209162000`, `20261210160000`, `20261216150000`, `20261218000000` | All `30` prerequisite migrations are already applied on Cloud. |

---

## 2. Cloud Staging vs. Local Comparison (`--read-only` Inspection)

Executed read-only catalog and aggregate queries against Cloud project `odfnltinkpjwsafvjbon`:

| Area | Live Cloud State (`odfnltinkpjwsafvjbon`) | Local / Day 3 Expectation | Compatibility |
|---|---|---|---|
| **PostgreSQL Engine** | `PostgreSQL 17.12` (`170012`) | Tested on isolated PG `17.12` | **PASS** |
| **Migration History** | `30` applied (`202611270001`–`20261218000000`), `20261220150000` absent | `30` prerequisites + `1` pending (`20261220150000`) | **PASS** |
| **Target Tables & RLS** | All `14` referenced tables exist, owned by `postgres`, `14/14` RLS enabled (`relrowsecurity = true`) | Identical | **PASS** |
| **Columns & Constraints** | `conversations` (`id`, `allocation_id` UNIQUE FK CASCADE, `status` CHECK `active\|read_only\|closed\|blocked`), `conversation_participants` (PK `(conversation_id, user_id)`, `last_read_at`, `is_muted`), `messages` (`body_text` `1..2000`, `client_message_id`, `uq_messages_idempotent`, `deleted_at`), `notification_events` (`dedup_key` UNIQUE, `title` `varchar(120)`, `body` `varchar(240)`) | Identical | **PASS** |
| **Indexes & Triggers** | `idx_conversation_participants_user`, `idx_messages_conv_created_asc`, `idx_messages_conversation_created`, `trg_conversations_updated_at` (`set_updated_at()`) present | Identical | **PASS** |
| **Day 3 Functions on Cloud** | `0 / 8` new Day 3 functions exist (`_ensure_allocation_conversation`, `_build_conversation_summary`, and `6` client chat RPCs absent) | No conflicting signatures or objects | **PASS** |
| **Live Match Functions Diff** | Cloud `_build_my_match_request_payload` (`md5: 413af932dfdab1e2401c05b6c6062a8b`) and `respond_to_match_request` (`md5: 959715e4fcadb7a9359f7b9564f1e2ec`) match local pre-Day-3 definitions verbatim | Day 3 adds **only** `allocation.conversation` projection and `PERFORM public._ensure_allocation_conversation(v_allocation_id);` | **PASS** |
| **Lifecycle Freeze Compatibility** | `_run_lifecycle_expiry`, `cancel_allocation`, `confirm_exchange_completion`, `open_exchange_dispute`, `resolve_exchange_dispute` all already reference `public.conversations` and transition to `'read_only'` | Matches Day 3 lifecycle | **PASS** |
| **Realtime Publication** | `supabase_realtime` exists (`puballtables = false`, `insert/update/delete = true`), currently `0` tables (`[]`); `relreplident = 'd'` on `conversations`, `conversation_participants`, `messages` | Guarded `ADD TABLE` adds `conversations` & `messages` cleanly | **PASS** |
| **Existing Cloud Domain Data** | `match_requests = 1` (`converted_to_allocation: 1`), `match_allocations = 1` (`completed: 1`, `exchange_session = 1`), `conversations = 0`, `conversation_participants = 0`, `messages = 0`, `user_blocks = 0`, `disputes = 0`, `notification_events = 7`, `mods = 0` | `0` missing `platform_users` / `user_profiles` on existing allocation; backfill inserts `1` `read_only` conversation + `2` participant rows | **PASS** |
| **Backup Freshness Timestamps** | `platform_users` max `2026-12-18T13:20:08Z` (`4`), `user_profiles` max `2026-12-18T13:21:40Z` (`4`), `audit_logs` max `2026-12-18T13:21:40Z` (`21`), `match_allocations` max `2026-12-11T11:10:10Z` (`1`), `auth.users` max `2026-12-20T06:23:51Z` (`6`) | Zero domain/auth user writes since `2026-12-20T07:33:01Z` Gate 1 backup; fresh pre-push backup still required as policy gate | **CONDITION** |

---

## 3. Compatibility & Match-Acceptance Lifecycle Analysis

1. **Zero Missing Prerequisites or Duplicate Object Conflicts:** All 30 baseline migrations are present on Cloud. None of the 8 new Day 3 functions exist on Cloud, and the Realtime block checks `pg_publication` and `pg_publication_tables` before executing `ALTER PUBLICATION`.
2. **Match Acceptance Compatibility:**
   - Cloud's `respond_to_match_request(uuid, text, uuid)` already implements `SELECT ... FOR UPDATE`, ordered `liquidity_intents` locking, `is_blocked_pair`, `_idempotency_prepare` / `_idempotency_store`, and `exchange_sessions` creation (`ON CONFLICT DO NOTHING`).
   - Day 3 adds only `PERFORM public._ensure_allocation_conversation(v_allocation_id);`, which inserts `conversations` (`status = 'active'` for `'reserved'`) and both `conversation_participants` with `ON CONFLICT DO NOTHING`.
   - Cloud currently has `0` `'pending'` `match_requests` and `1` `'completed'` `match_allocation`. Replaying `respond_to_match_request` with an existing idempotency key calls `_build_my_match_request_payload`, which will safely surface `allocation.conversation` via `LEFT JOIN public.conversations`.
3. **Existing Cloud Data Effect:**
   - The `DO $$` backfill will create **`1` `read_only` conversation** and **`2` `conversation_participants` rows** for the single existing `completed` `match_allocation` on Cloud (`allocations_would_backfill_active = 0`, `allocations_would_backfill_read_only = 1`).
   - Because that conversation's status will be `'read_only'`, neither participant can send or delete messages (`CONVERSATION_UNAVAILABLE`).

---

## 4. Security Review

| Security Control | Assessment | Risk | Evidence / Rationale |
|---|---|---|---|
| **Participant-only conversation access** | **PASS** | — | `ensure_exchange_conversation`, `get_my_conversations`, `get_conversation_messages`, `send_exchange_message`, `mark_conversation_read` all verify `auth.uid()` → active `platform_users.id` AND membership in both `conversation_participants` and `match_allocations`. |
| **Server-derived sender identity** | **PASS** | — | `send_exchange_message` derives `sender_user_id` strictly from `auth.uid()` → `platform_users.id`; accepts no sender parameter. Direct `messages` `INSERT` RLS also enforces `sender_user_id = current_platform_user_id()`. |
| **Message & conversation idempotency** | **PASS** | — | `_ensure_allocation_conversation` uses `ON CONFLICT (allocation_id) DO NOTHING` & `ON CONFLICT (conversation_id, user_id) DO NOTHING`. `send_exchange_message` locks `conversations FOR UPDATE` (preventing concurrent insert race) and checks `(conversation_id, sender_user_id, client_message_id)` — replaying identical normalized body and raising `23505 IDEMPOTENCY_CONFLICT` on mismatch. |
| **Blocked-user restrictions (`F-CLD-03`)** | **PASS** | — | `send_exchange_message` checks `private.is_blocked_pair(ma.cash_provider_user_id, ma.upi_provider_user_id)` and emits uniform `42501 CONVERSATION_UNAVAILABLE`, preserving `F-CLD-03` revocation of `public.is_blocked_pair`. |
| **Frozen conversation behavior** | **PASS** | — | Both `send_exchange_message` and `delete_my_exchange_message` reject non-`'active'` conversations (`42501 CONVERSATION_UNAVAILABLE`). `send_exchange_message` also verifies `match_allocations.status` is open. |
| **Message read/delete authorization** | **PASS / WARNING** | **WARNING** | RPCs enforce participant/owner checks and mask `deleted_at IS NOT NULL` bodies (`NULL` / `'Message deleted'`). **Pre-existing non-blocking warning:** `202611270005` grants `authenticated` direct table `INSERT`, `UPDATE (deleted_at)` on `messages` and `UPDATE (last_read_at, is_muted)` on `conversation_participants`; `messages_update_soft_delete_own` does not check `conversations.status = 'active'` or prevent clearing `deleted_at` via direct PostgREST `PATCH`. |
| **Realtime participant isolation & soft-delete payload** | **PASS / WARNING** | **WARNING** | Adding `conversations` & `messages` to `supabase_realtime` enforces `SELECT` RLS (`conversations_select_participant_or_reported_mod`, `messages_select_participant`). Flutter client uses Realtime solely as a refetch trigger (`onChanged()`). **Warning:** Because `delete_my_exchange_message` preserves `body_text` in `public.messages` (`NOT NULL`), raw Realtime `UPDATE` events or direct `GET /rest/v1/messages` to participants/assigned moderators still include `body_text` and raw `sender_user_id` UUID (unlike the RPC projection). Also `send_exchange_message` stores `left(v_body, 100)` in `notification_events.body`. |
| **`SECURITY DEFINER` & `search_path` safety** | **PASS** | — | All `10` functions in Day 3 use `SECURITY DEFINER` with explicit `SET search_path` (`pg_catalog` first, no `pg_temp`). |
| **`PUBLIC` / `anon` / `authenticated` privileges** | **PASS** | — | `PUBLIC` and `anon` are revoked on all `10` functions; internal helpers (`_ensure_allocation_conversation`, `_build_conversation_summary`, `_build_my_match_request_payload`) are also revoked from `authenticated`. |

---

## 5. Deployment Risk Assessment

| Domain | Classification | Assessment |
|---|---|---|
| **Schema Compatibility** | **PASS** | Zero table/column/constraint/index conflicts; all 30 prerequisite migrations exist on Cloud PG `17.12`. |
| **Data Safety** | **PASS** | Non-destructive; backfills `1` historical `completed` allocation into `1` `read_only` conversation + `2` participant rows; `0` missing `platform_users`/`user_profiles`. |
| **RLS Safety** | **PASS (with WARNING)** | Existing `M6-A` and `F-CLD-03` policies remain intact. Pre-existing direct `messages`/`conversation_participants` table write grants (`202611270005`) are slightly broader than the Day 3 RPCs. |
| **Function Safety** | **PASS** | All `10` `SECURITY DEFINER` functions pin `search_path`, enforce `auth.uid()` + `account_status = 'active'`, and restrict `PUBLIC`/`anon`/internal-helper grants. |
| **Realtime Safety** | **WARNING** | Guarded `ALTER PUBLICATION` is clean and RLS-filtered, but `supabase_realtime` currently has `0` tables on Cloud (untested live on Cloud), and raw `messages` payloads retain `body_text` after soft delete. |
| **Migration Idempotency** | **WARNING** | Statements use `CREATE OR REPLACE`, `ON CONFLICT DO NOTHING`, and `IF NOT EXISTS` publication guards, though schema history relies on `supabase_migrations.schema_migrations` (`20261220150000`). |
| **Rollback Feasibility** | **WARNING** | Forward-only migration (no down file). Rollback requires pre-push `pg_dump` restore or a manual compensating SQL script (dropping the 8 new functions, restoring prior `_build_my_match_request_payload` & `respond_to_match_request`, and removing tables from `supabase_realtime`). |
| **Backup & Recovery Readiness** | **BLOCKED (Pre-Push Gate)** | Last backup (`2026-12-20T07:33:01Z`) predates no domain writes, but Gate policy requires a **fresh pre-push Cloud backup** immediately prior to deployment. |
| **Live Cloud Runtime Verification** | **BLOCKED (Post-Push Gate)** | Authenticated Cloud `RLS-07` / Day 3 chat / Realtime runtime tests cannot run until staging push is authorized and two legitimate OTP sessions exist. |

---

## 6. Deployment Prerequisites & Rollback Plan

### Required Before Any Authorized Deployment
1. **Explicit Owner Authorization:** Confirm deployment target `odfnltinkpjwsafvjbon` (noting Supabase CLI reports `environment: production` while `env.cloud.local.json` sets `APP_ENV=staging`).
2. **Fresh Cloud Backup:** Capture and verify a fresh `pg_dump` custom-format archive immediately before running `supabase db push` (`S4-12`).
3. **Controlled Push & Immediate Post-Push Read-Only Check:** Deploy `20261220150000` via `supabase db push --remote --dry-run` followed by `supabase db push`, then verify `31/31` migrations, `1` backfilled `read_only` conversation, `2` `supabase_realtime` tables, `0` unsafe `SECURITY DEFINER` functions, and `anon` `401`/`404` probes.
4. **Live Authenticated Smoke Test (if authorized):** Verify `respond_to_match_request('accept')`, `send_exchange_message`, `delete_my_exchange_message`, Realtime invalidation, and `F-CLD-03` block denial with two real OTP sessions.

### Rollback Considerations
- **Preferred:** Point-in-time / `pg_restore` from the fresh pre-push backup if schema/data corruption occurs (note `cron` and `supabase_realtime_admin` restore caveats documented in Stage 4.7/4.13B).
- **Compensating SQL (if zero live chat data needs retention):** Restore pre-Day-3 `respond_to_match_request` & `_build_my_match_request_payload`, `DROP FUNCTION` for the 8 new functions, `ALTER PUBLICATION supabase_realtime DROP TABLE public.conversations, public.messages;`, and delete the migration record from `supabase_migrations.schema_migrations`.

---

## 7. Overall Readiness Verdict

**`READY WITH CONDITIONS`**

Migration `20261220150000_day3_conversations_and_chat_rpcs.sql` is **technically compatible** with Supabase Cloud project `odfnltinkpjwsafvjbon` (PostgreSQL `17.12`, `30` prerequisites present, zero conflicting objects, exact match-function diff parity, safe backfill of `1` existing `completed` allocation) and its `SECURITY DEFINER` / `search_path` / `F-CLD-03` design is sound. Deployment must remain paused until: (1) explicit owner approval is granted for `odfnltinkpjwsafvjbon`, (2) a fresh pre-push Cloud backup is captured, and (3) post-push verification (plus owner-approved authenticated Cloud `RLS-07`/Realtime validation) is planned.
