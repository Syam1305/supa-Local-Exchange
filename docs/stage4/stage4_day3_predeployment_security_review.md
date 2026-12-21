# LocalExchange — Day 3 Pre-Deployment Security Review

**Review Date:** 2026-12-21  
**Mode:** Read-Only Security Review (zero Cloud writes, zero `supabase db push`, zero local code/migration/report edits other than creating this file)  
**Target Migration:** [20261220150000_day3_conversations_and_chat_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql)  
**Target Cloud Project:** `odfnltinkpjwsafvjbon` (`PostgreSQL 17.12`, `30` applied migrations)  
**Source Warnings Reviewed:** [stage4_day3_cloud_migration_readiness_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day3_cloud_migration_readiness_report.md)  
**Final Recommendation:** **`Safe only after a remediation migration.`** *(Scope A includes a concrete dispute-freeze soft-delete bypass via direct `PATCH /rest/v1/messages`; Scope B exposes soft-deleted `body_text` over direct `SELECT` and `supabase_realtime` once `public.messages` is published).*

---

## Scope A — Direct `public.messages` Table Permissions

### 1. Live Cloud Privileges & Policies Observed (`odfnltinkpjwsafvjbon`)

Inspected via read-only `aclexplode(pg_class.relacl)`, `aclexplode(pg_attribute.attacl)`, `pg_policies`, and `pg_trigger` on `public.messages` (`relrowsecurity = true`, `relforcerowsecurity = false`, `0` triggers):

| Role | `SELECT` | `INSERT` | `UPDATE` (Table) | `UPDATE (deleted_at)` | `DELETE` | `TRUNCATE` / `TRIGGER` / `MAINTAIN` |
|---|---|---|---|---|---|---|
| `PUBLIC` | No | No | No | No | No | No |
| `anon` | No | No | No | No | No | No |
| `authenticated` | **Yes** | **Yes** | No | **Yes** (column-level only) | No | No |
| `postgres` | Yes | Yes | Yes | Yes | Yes | Yes |
| `service_role` | Yes | Yes | Yes | Yes | Yes | Yes |

Active RLS policies on `public.messages` (all `PERMISSIVE`, `TO authenticated`):
- `messages_select_participant` (`SELECT`): `is_conversation_participant(conversation_id) OR is_assigned_dispute_moderator_for_conversation(conversation_id)`
- `messages_insert_active_non_blocked` (`INSERT`): `(sender_user_id = current_platform_user_id()) AND is_active_platform_user() AND is_conversation_participant(conversation_id) AND is_conversation_pair_unblocked(conversation_id)`
- `messages_update_soft_delete_own` (`UPDATE`): `USING (sender_user_id = current_platform_user_id()) WITH CHECK (sender_user_id = current_platform_user_id())`

### 2. Findings Across Questions 1–6

1. **Roles with privileges:** `PUBLIC` and `anon` have zero privileges. `authenticated` has `SELECT`, `INSERT`, and column-level `UPDATE (deleted_at)`. `postgres` and `service_role` have full table privileges.
2. **Direct `INSERT` by `anon` / `authenticated`:** `anon` cannot insert (`0` privileges, HTTP `401`). `authenticated` **can** directly `POST /rest/v1/messages` when the caller is active, a participant in an `'active'` conversation, not blocked (`F-CLD-03`), and sets `sender_user_id` to their own `platform_users.id`.
3. **Modification of ownership, sender IDs, conversation IDs, or contents:** **Blocked.** `authenticated` lacks table-level `UPDATE` and lacks `DELETE`. PostgreSQL denies `UPDATE` on `id`, `conversation_id`, `sender_user_id`, `body_text`, `client_message_id`, or `created_at` with `42501`.
4. **Adequacy of RLS policies:**
   - `INSERT` RLS (`messages_insert_active_non_blocked`) adequately prevents impersonation, non-participant writes, blocked-pair writes, and frozen-conversation writes.
   - `UPDATE (deleted_at)` RLS (`messages_update_soft_delete_own`) is **inadequate**: it checks only `sender_user_id = current_platform_user_id()`. It does **not** verify `conversations.status = 'active'`, `is_active_platform_user()`, `is_conversation_participant(conversation_id)`, or `deleted_at IS NULL` / `deleted_at IS NOT NULL`.
5. **Bypassing Day 3 RPC validation via direct table operations:** **Yes (confirmed):**
   - **Dispute-freeze & un-delete bypass (`PATCH /rest/v1/messages`):** Unlike `delete_my_exchange_message`, which rejects deletion when `conversations.status <> 'active'`, a sender can directly `PATCH` `deleted_at` after a dispute freezes the conversation to `'read_only'` (hiding their message body from `get_moderator_dispute_detail` and `get_conversation_messages`), overwrite `deleted_at`, or clear `deleted_at = NULL` to resurrect a deleted message.
   - **Direct `INSERT` (`POST /rest/v1/messages`) bypasses:**
     - `send_exchange_message` whitespace/control-character sanitization (`btrim` + `regexp_replace`), allowing whitespace-only strings (`'   '`).
     - `match_allocations.status IN ('reserved', 'meeting_proposed', 'meeting_confirmed', 'in_progress')` explicit check (relies only on `conversations.status = 'active'`).
     - Idempotent replay semantics (returns `409/23505` instead of safe replay on identical body).
     - Server side effects: `conversations.updated_at` bump, sender `conversation_participants.last_read_at` update, and `notification_events` (`new_message`) enqueueing.
6. **Application usage (`lib/`):** Verified across all `.dart` files in `C:\Projects\LocalExchange\lib` — the Flutter app uses **only RPCs** (`get_my_conversations`, `ensure_exchange_conversation`, `get_conversation_messages`, `send_exchange_message`, `delete_my_exchange_message`, `mark_conversation_read` in [chat_repository.dart](file:///C:/Projects/LocalExchange/lib/features/chat/data/chat_repository.dart)) and has **zero** `.from('messages')`, `.insert()`, `.update()`, or `.delete()` table calls. Only existing HTTP test suite [verify_stage4_13_a_http_and_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_http_and_aal2.ps1) exercises direct `POST`/`PATCH /messages`.

**Scope A Classification:** **`BLOCKER`** (specifically `messages_update_soft_delete_own` allowing post-dispute `deleted_at` tampering/un-deletion) + **`WARNING`** (direct `POST /messages` bypassing sanitization, notifications, and `updated_at`/`last_read_at` updates).

---

## Scope B — Soft-Deleted Message Content

1. **How message deletion works:** `delete_my_exchange_message(p_message_id)` updates `messages.deleted_at = COALESCE(deleted_at, now())` only for the sender and only while `conversations.status = 'active'`. Physical `DELETE` is revoked from clients.
2. **Whether `body_text` remains physically stored:** **Yes.** `public.messages.body_text` is `TEXT NOT NULL CHECK (char_length(body_text) BETWEEN 1 AND 2000)`. Soft deletion never clears or alters `body_text`.
3. **Whether normal `SELECT` queries retrieve deleted content:** **Yes.** `messages_select_participant` has no `deleted_at IS NULL` predicate and PostgreSQL RLS does not redact column values.
4. **Whether PostgREST exposes deleted content:** **Yes**, to authenticated conversation participants (and assigned `aal2` dispute moderators while `ma.status = 'disputed'` and `d.status IN ('under_review', 'appealed')`) via `GET /rest/v1/messages?select=id,body_text,deleted_at`. (`anon`, non-participants, and unassigned moderators receive `401` or `0` rows).
5. **Whether Realtime can broadcast deleted message bodies:** **Yes, once Day 3 executes `ALTER PUBLICATION supabase_realtime ADD TABLE public.messages`.** Currently `supabase_realtime` on Cloud has `0` tables (`[]`) and `messages` has `REPLICA IDENTITY DEFAULT` (`'d'`). After Day 3 adds `public.messages` to `supabase_realtime`, Realtime applies `SELECT` RLS (`messages_select_participant`) and broadcasts the full `record` on `INSERT` and `UPDATE` — including unmasked `body_text` and raw `sender_user_id` UUID when `deleted_at` is set. While Flutter's `subscribeToConversation` only triggers a refetch callback (`onChanged()`), any direct authenticated Realtime subscriber in the conversation receives the unmasked `body_text`.
6. **Participant isolation & RLS:** **Preserved** against `anon`, non-participants, and unassigned/self-involved moderators (`messages_select_participant` + `is_assigned_dispute_moderator_for_conversation`).
7. **Consistency across RPC vs. direct DB access:** **Inconsistent.** All 5 RPC projections (`_build_conversation_summary`, `get_conversation_messages`, `send_exchange_message`, `delete_my_exchange_message`, and `get_moderator_dispute_detail`) redact `deleted_at IS NOT NULL` (`'Message deleted'` or `NULL`) and hide `sender_user_id` behind `sender_public_id` / `is_mine`, whereas direct `SELECT` / PostgREST / Realtime expose raw `body_text` and `sender_user_id`.

**Scope B Classification:** **`WARNING`** *(Scoped strictly to conversation participants and assigned dispute moderators—no third-party leak—but contradicts the redaction contract enforced by all chat and moderation RPCs once `public.messages` is added to `supabase_realtime`).*

---

## Scope C — Deployment Safeguards (`20261220150000_day3_conversations_and_chat_rpcs.sql`)

| Check | Result | Findings |
|---|---|---|
| **Changes to existing grants or policies** | **PASS** | Modifies **0** table grants and **0** RLS policies. Replaces only `_build_my_match_request_payload` and `respond_to_match_request` (preserving their `REVOKE`/`GRANT` rules) and defines 8 new functions with `PUBLIC`/`anon` revoked. |
| **Partial-execution data exposure** | **PASS** | Runs atomically inside a single transaction under `supabase db push`; Cloud currently has `0` conversations and `0` messages; new functions are `SECURITY DEFINER` with `PUBLIC`/`anon` revoked. |
| **Backfill determinism & idempotency** | **PASS** | `DO $$` loops `match_allocations` without a `conversations` row and calls `_ensure_allocation_conversation` (`active` for open holds, `read_only` for terminal allocations, `ON CONFLICT DO NOTHING` on both `conversations` and `conversation_participants`). Deterministic and safe to re-run; backfills `1` `read_only` conversation + `2` participant rows on Cloud. |
| **Rollback data/orphan risk** | **WARNING** | Forward-only migration (no down file). Backup restore before live chat preserves zero-row state cleanly. Manual compensating SQL rollback before live chat traffic is orphan-free; if rolled back *after* live chat traffic exists, deleting `conversations` would cascade-delete `messages`/`conversation_participants`/`call_sessions` (`ON DELETE CASCADE`), so only function/publication rollback should be used if chats exist. |
| **Destructive operations** | **PASS** | Zero `DROP TABLE`, `DROP COLUMN`, `TRUNCATE`, `DELETE`, or destructive `UPDATE` statements. |

---

## Scope D — Summary Classifications & Recommendation

| Review Item | Classification | Summary |
|---|---|---|
| `messages` direct `UPDATE (deleted_at)` RLS (`messages_update_soft_delete_own`) | **BLOCKER** | Allows post-dispute `deleted_at` tampering/un-deletion on frozen `'read_only'` conversations, bypassing `delete_my_exchange_message` and hiding evidence from `get_moderator_dispute_detail`. |
| `messages` direct `INSERT` grant + bypasses | **WARNING** | Bypasses Day 3 control-char/whitespace trimming, idempotent replay, `updated_at`, `last_read_at`, and `notification_events` (though RLS blocks spoofing, non-participants, and blocked pairs). |
| Soft-deleted `body_text` in direct `SELECT` & Realtime | **WARNING** | `body_text` stays physically stored and is exposed to participants/assigned moderators via `GET /rest/v1/messages` and Realtime `UPDATE` events despite RPC redaction. |
| Day 3 migration atomicity, backfill, non-destructiveness | **PASS** | Transactional, idempotent backfill (`1` historical `read_only` conversation on Cloud), zero destructive DDL/DML, `10/10` pinned `search_path`. |
| Rollback feasibility | **WARNING** | Forward-only; requires fresh pre-push backup (`S4-12`) or compensating SQL. |

### Final Recommendation

**`Safe only after a remediation migration.`**

#### Recommended Minimal Pre-Deployment Remediation (Forward Migration + Test Alignment)
1. **Close direct `public.messages` write bypasses (`Scope A`):**
   - **Preferred (matches Flutter app, which is 100% RPC-driven):** `REVOKE INSERT, UPDATE ON public.messages FROM authenticated;` and drop `messages_insert_active_non_blocked` / `messages_update_soft_delete_own` (updating [verify_stage4_13_a_http_and_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_http_and_aal2.ps1) to test `send_exchange_message` & `delete_my_exchange_message` RPCs plus direct table `403` denial).
   - **Minimum alternative (if direct PostgREST `INSERT`/`PATCH` must remain enabled for Stage 4.13A):** Tighten `messages_update_soft_delete_own` to require `public.is_active_platform_user()`, `public.is_conversation_participant(conversation_id)`, `deleted_at IS NULL` in `USING`, `deleted_at IS NOT NULL` in `WITH CHECK`, and `EXISTS (SELECT 1 FROM public.conversations c WHERE c.id = messages.conversation_id AND c.status = 'active')` (or add a `BEFORE UPDATE` trigger locking `deleted_at` once set and blocking frozen-conversation edits).
2. **Resolve soft-deleted `body_text` inconsistency (`Scope B`):**
   - Either scrub `body_text = '[deleted]'` inside `delete_my_exchange_message` (consistent with `get_conversation_messages` and `get_moderator_dispute_detail` masking deleted text to `NULL`), **or** replace direct `SELECT` + `supabase_realtime` on `public.messages` with a non-body Realtime invalidation signal / `realtime.send` broadcast while keeping `messages` readable only via RPCs.

---

## Confirmation of Read-Only Execution

Zero Cloud writes, zero `supabase db push` commands, zero Auth/RLS/grant/function/trigger modifications, and zero edits to local code, migrations, scripts, or completion matrices occurred during this review.
