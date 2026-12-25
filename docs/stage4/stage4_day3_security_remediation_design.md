# LocalExchange — Day 3 Chat Security Remediation Design

**Design Date:** 2026-12-21  
**Workspace:** `C:\Projects\LocalExchange`  
**Repository:** `https://github.com/Syam1305/supa-Local-Exchange.git` (`main`)  
**Authoritative Baseline:** [20261220150000_day3_conversations_and_chat_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql)  
**Source Security Review:** [stage4_day3_predeployment_security_review.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day3_predeployment_security_review.md)  
**Cloud Readiness Baseline:** [stage4_day3_cloud_migration_readiness_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day3_cloud_migration_readiness_report.md)  
**Mode:** Design & Read-Only Inspection Only (zero migrations created/deployed, zero Cloud/DB/Flutter/test edits)  
**Overall Readiness Classification:** **`READY WITH DESIGN CONDITIONS`** *(Design complete and compatible with Day 3; implementation and Cloud deployment remain `BLOCKED` pending owner approval of architectural decisions, remediation migration creation, and test updates.)*

---

## 1. Executive Summary

[stage4_day3_predeployment_security_review.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day3_predeployment_security_review.md) identified a **`BLOCKER`** and **`WARNING`** findings on `public.messages` before Cloud deployment of `20261220150000_day3_conversations_and_chat_rpcs.sql`:

1. **Direct table write bypasses (`WARNING` / `BLOCKER`):** Legacy Stage 2/Phase 6 grants (`202611270005`, `202612020004`) leave `INSERT` and column-level `UPDATE (deleted_at)` granted to `authenticated` on `public.messages`.
2. **Frozen-conversation soft-delete & un-delete bypass (`BLOCKER`):** RLS policy `messages_update_soft_delete_own` checks only `sender_user_id = current_platform_user_id()`, allowing a sender to soft-delete evidence *after* a dispute freezes `conversations.status = 'read_only'` or to clear `deleted_at = NULL` to resurrect a deleted message.
3. **Deleted-message privacy & Realtime payload exposure (`WARNING`):** `public.messages.body_text` remains physically stored (`NOT NULL`) after soft delete, and direct `SELECT` plus `ALTER PUBLICATION supabase_realtime ADD TABLE public.messages` expose raw `body_text` and raw internal `sender_user_id` UUIDs to authenticated conversation participants and assigned AAL2 dispute moderators—contradicting the redaction contract enforced by all chat and moderation RPCs. Additionally, `send_exchange_message` stores `left(v_body, 100)` in `public.notification_events.body`.

**Recommended Minimal Secure Architecture:**
- **RPC-only `public.messages` model:** Revoke `SELECT, INSERT, UPDATE` on `public.messages` from `authenticated` (retaining `ENABLE ROW LEVEL SECURITY` with zero `authenticated` policies, fail-closed) and drop `messages_select_participant`, `messages_insert_active_non_blocked`, and `messages_update_soft_delete_own`. All client and moderator reads/writes continue seamlessly through existing `postgres`-owned `SECURITY DEFINER` RPCs.
- **Database immutability & freeze-guard trigger:** Add a `BEFORE UPDATE` trigger on `public.messages` enforcing unconditionally that core columns (`id`, `conversation_id`, `sender_user_id`, `body_text`, `client_message_id`, `created_at`) are immutable, `deleted_at` cannot be cleared or altered once set, and `deleted_at` cannot be set unless `conversations.status = 'active'`.
- **Harden `delete_my_exchange_message(UUID)`:** Lock `public.conversations` `FOR UPDATE` before checking `status = 'active'` and validating `match_allocations.status`, bump `conversations.updated_at = v_now` when `deleted_at` transitions from `NULL` to non-`NULL`, and redact the paired `notification_events` row (`dedup_key = 'new_message:' || v_msg.id || ':' || v_counterparty_id`).
- **Safe Realtime invalidation without `public.messages` in `supabase_realtime`:** Remove `public.messages` from `supabase_realtime` and keep **only `public.conversations`** in `supabase_realtime`. Because `send_exchange_message` already updates `conversations.updated_at`, `delete_my_exchange_message` will now also update `conversations.updated_at`, and dispute/completion/expiry RPCs already update `conversations.status`, Flutter's existing `conversations` `UPDATE` subscription triggers safe refetch (`get_conversation_messages`) with **zero message bodies and zero sender UUIDs in Realtime payloads**.

---

## 2. Detailed Findings, Root Causes & Proposed Fixes

### Finding A — Direct `public.messages` Writes (`WARNING`)

- **Current State & Root Cause:**
  - [202611270005_security_helpers_and_rls.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270005_security_helpers_and_rls.sql#L228-L229) and [202612020004_phase6_security_and_reputation_fixes.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202612020004_phase6_security_and_reputation_fixes.sql#L42-L43) grant `SELECT, INSERT` and `UPDATE (deleted_at)` on `public.messages` to `authenticated`.
  - Those grants pre-dated Day 3 RPCs (`send_exchange_message`, `delete_my_exchange_message`).
  - Direct `POST /rest/v1/messages` bypasses control-char/whitespace trimming (`btrim` + `regexp_replace`), explicit `match_allocations.status IN ('reserved', 'meeting_proposed', 'meeting_confirmed', 'in_progress')` check, idempotent replay (`409` instead of safe replay), `conversations.updated_at` bump, sender `conversation_participants.last_read_at` advancement, and `notification_events` insertion.
- **Proposed Fix:**
  - `REVOKE SELECT, INSERT, UPDATE ON public.messages FROM authenticated;` (confirming `PUBLIC` and `anon` remain revoked).
  - `DROP POLICY IF EXISTS messages_insert_active_non_blocked ON public.messages;`
  - `DROP POLICY IF EXISTS messages_update_soft_delete_own ON public.messages;`
  - Keep `public.is_conversation_pair_unblocked(UUID)` intact so `F-CLD-03` tests remain valid without breaking `20261218000000_stage_4_2_f_cld_03_option_a.sql` helpers.
- **RPC & Role Impact:**
  - All chat RPCs (`ensure_exchange_conversation`, `get_my_conversations`, `get_conversation_messages`, `send_exchange_message`, `delete_my_exchange_message`, `mark_conversation_read`) and `get_moderator_dispute_detail` are `postgres`-owned `SECURITY DEFINER` functions with pinned `search_path`. They execute as `postgres` and continue functioning unchanged.
  - Server-derived identity (`auth.uid()` -> `platform_users.id`), participant checks, `private.is_blocked_pair` (`F-CLD-03`), frozen conversation restrictions, idempotency (`uq_messages_idempotent`), and `notification_events` behavior are all preserved exclusively through the RPCs.
- **Adjacent Observation (`conversation_participants`):** `202612020004` also grants `UPDATE (last_read_at, is_muted)` on `public.conversation_participants` to `authenticated`, whereas Day 3 provides `mark_conversation_read(UUID)`. `conversation_participants_update_own` scopes updates strictly to `user_id = current_platform_user_id()`. Leaving `is_muted` / `last_read_at` untouched avoids breaking future mute support, though it can be moved to an RPC later if desired.

### Finding B — Frozen Conversation Deletion & Un-Deletion Bypass (`BLOCKER`)

- **Current State & Root Cause:**
  - [202611270005_security_helpers_and_rls.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270005_security_helpers_and_rls.sql#L386-L389) defines:
    ```sql
    CREATE POLICY messages_update_soft_delete_own
        ON public.messages FOR UPDATE TO authenticated
        USING (sender_user_id = public.current_platform_user_id())
        WITH CHECK (sender_user_id = public.current_platform_user_id());
    ```
  - This checks neither `conversations.status = 'active'`, `is_active_platform_user()`, `is_conversation_participant(conversation_id)`, nor `deleted_at` monotonicity (`NULL -> non-NULL` only).
  - A sender can call `PATCH /rest/v1/messages?id=eq.<id>` after `open_exchange_dispute` sets `conversations.status = 'read_only'`, hiding evidence from `get_moderator_dispute_detail` (which returns `NULL` when `deleted_at IS NOT NULL`), or set `deleted_at = NULL` to resurrect a deleted message.
  - Additionally, inside [20261220150000_day3_conversations_and_chat_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql#L1237-L1261), `delete_my_exchange_message` selects `conversations` *without* `FOR UPDATE` (allowing a narrow concurrency race with `open_exchange_dispute` / `confirm_exchange_completion` / `cancel_allocation`) and does not check `match_allocations.status` or `conversation_participants`.
- **Proposed Fix (Defense-in-Depth):**
  1. **Privilege Removal:** Revoke `UPDATE` on `public.messages` from `authenticated` and drop `messages_update_soft_delete_own`.
  2. **Immutability & Freeze-Guard Trigger (`trg_messages_enforce_update_invariants` / `private._messages_before_update_guard()`):**
     - `BEFORE UPDATE ON public.messages FOR EACH ROW` enforces:
       - Reject any change to `id`, `conversation_id`, `sender_user_id`, `body_text`, `client_message_id`, `created_at` (`RAISE EXCEPTION 'MESSAGE_IMMUTABLE: ...' USING ERRCODE = '42501'`).
       - Reject clearing or modifying an already-set `deleted_at` (`OLD.deleted_at IS NOT NULL AND NEW.deleted_at IS DISTINCT FROM OLD.deleted_at` -> `RAISE EXCEPTION 'MESSAGE_DELETE_IMMUTABLE: ...' USING ERRCODE = '42501'`).
       - Reject setting `deleted_at` (`OLD.deleted_at IS NULL AND NEW.deleted_at IS NOT NULL`) unless the parent conversation has `status = 'active'` and its allocation is in `('reserved', 'meeting_proposed', 'meeting_confirmed', 'in_progress')`.
  3. **Harden `delete_my_exchange_message(UUID)`:**
     - Lock `conversations` (`SELECT ... FOR UPDATE`) and verify `conversations.status = 'active'`, `match_allocations.status IN ('reserved', 'meeting_proposed', 'meeting_confirmed', 'in_progress')`, and `conversation_participants` membership.
     - Preserve idempotency when `v_msg.deleted_at IS NOT NULL` (if already deleted while active, wait: if `v_conv.status <> 'active'`, reject `42501 CONVERSATION_UNAVAILABLE`; if active and already deleted, return the redacted JSONB without re-updating).
     - When transitioning `deleted_at` from `NULL` to `v_now`, bump `public.conversations.updated_at = v_now` (driving Realtime refresh) and redact the paired `notification_events` row (`dedup_key = 'new_message:' || v_msg.id::text || ':' || v_counterparty_id::text`).
- **Evidence & Moderator Access Preservation:**
  - `get_moderator_dispute_detail(UUID)` (`20261216170000`) continues returning `messages` (up to `200` with `messages_truncated`, `messages_limit`, `returned_message_count`), sender roles/public IDs, and `is_deleted` under existing `aal2`, self-exclusion, and `assigned_moderator_id` enforcement.
  - Because `body_text` remains physically stored on `public.messages` (while redacted to `NULL` in `get_conversation_messages` and `get_moderator_dispute_detail` when `deleted_at IS NOT NULL`), pre-dispute deleted messages stay masked in all client/moderator RPCs while post-dispute messages are locked against deletion.

### Finding C — Deleted Message Privacy (`WARNING`)

#### Evaluation of Alternatives

| Alternative | Security | Compatibility | Complexity | Performance | Verdict |
|---|---|---|---|---|---|
| **1. Revoke `authenticated` `SELECT` on `public.messages` + RPC projections (`get_conversation_messages`, `get_my_conversations`, `get_moderator_dispute_detail`)** | **Strongest for REST:** Closes `GET /rest/v1/messages` exposure of deleted `body_text` and raw `sender_user_id` UUID. Must pair with Alt 3 because Supabase Realtime RLS relies on `SELECT` access. | **100% Flutter compatible** (0 `.from('messages')` queries in `lib/`). Requires updating 4 SQL tests + 1 HTTP test that directly query `public.messages` as `authenticated`. | **Low** (1 `REVOKE`, 1 `DROP POLICY`, test updates). | **Best:** No extra views or triggers on reads; uses existing indexed RPCs (`idx_messages_conv_created_asc`, `idx_messages_conversation_created`). | **Recommended (paired with Alt 3)** |
| **2. Sanitized view (e.g., `messages_redacted`) with `SELECT` revoked on base table** | **Weak/Tricky:** `security_invoker = true` breaks when base-table `SELECT` is revoked; `security_invoker = false` bypasses RLS and forces duplicate participant + M6-A moderator SQL logic inside the view. **Does NOT fix Realtime** (views cannot be added to `supabase_realtime`). | Unused by Flutter; still breaks tests querying `public.messages` directly. | **High** (view + duplicate RLS predicates + still needs Alt 3). | Neutral/worse (adds view layer over unused REST endpoint). | **Rejected** |
| **3. Remove `public.messages` from `supabase_realtime` and use safe invalidation/refetch (`conversations` `UPDATE` or Broadcast)** | **Strongest for Realtime:** Eliminates WAL row broadcasts containing unmasked `body_text` and `sender_user_id` UUIDs. Keeping only `public.conversations` broadcasts only `id, allocation_id, status, created_at, updated_at` under M6-A `conversations_select_participant_or_reported_mod` RLS. | **Sub-option 3a (`conversations` `UPDATE`):** Immediately compatible with existing Flutter `subscribeToConversation` (which already listens to `conversations` `UPDATE` and calls `onChanged()`!). **Sub-option 3b (`realtime.send`):** Requires rewriting Flutter `ChatRepository` + `realtime.messages` RLS. | **Very Low** for 3a (`DROP TABLE` from publication + 1 `UPDATE conversations` in `delete_my_exchange_message`). | **Excellent:** Lightweight single-row `conversations` WAL event; Flutter already debounces/coalesces reloads (`_realtimeReloadInFlight`). | **Recommended (Sub-option 3a)** |
| **4. Physically scrub `body_text = '[deleted]'` in `delete_my_exchange_message` (with or without keeping direct `SELECT`)** | **Incomplete alone:** Without Alt 1 + 3, still leaks raw `sender_user_id` UUIDs and live `body_text` on `INSERT` Realtime/REST events. **Breaks idempotency:** `send_exchange_message` compares `v_existing.body_text <> v_body` and would falsely throw `23505 IDEMPOTENCY_CONFLICT` on retry of a deleted message unless hashed/redesigned. Destroys forensic evidence. | Breaks `send_exchange_message` idempotent replay semantics for deleted messages. | **Medium-High** (requires body hash column or idempotency redesign). | Neutral. | **Rejected as primary fix** |

#### Residual Privacy Vector Identified: `notification_events.body`
- [20261220150000_day3_conversations_and_chat_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql#L1164-L1178) inserts `pg_catalog.left(v_body, 100)` into `public.notification_events.body` with `dedup_key = 'new_message:' || v_inserted.id::text || ':' || v_counterparty_id::text`.
- Because `authenticated` has `SELECT` on `notification_events` for `recipient_user_id = current_platform_user_id()`, the recipient could read the first 100 characters of a soft-deleted message from `notification_events` unless handled.
- **Recommended handling (Owner Decision #1):** Either (a) update `notification_events.body = 'Message deleted'` by `dedup_key` inside `delete_my_exchange_message`, or (b) change `send_exchange_message` to emit a generic notification body (`'You have a new exchange chat message.'`) so plaintext chat text is never copied to `notification_events`.

### Finding D — Realtime Privacy (`WARNING`)

- **Flutter Verification ([chat_repository.dart](file:///C:/Projects/LocalExchange/lib/features/chat/data/chat_repository.dart#L290-L317), [chat_provider.dart](file:///C:/Projects/LocalExchange/lib/features/chat/presentation/chat_provider.dart#L313-L355)):**
  - `subscribeToConversation` opens channel `exchange_chat:$conversationId` with two `.onPostgresChanges` handlers:
    1. `event: PostgresChangeEvent.all`, `table: 'messages'`, `filter: conversation_id=eq.$conversationId`, `callback: (_) => onChanged()`
    2. `event: PostgresChangeEvent.update`, `table: 'conversations'`, `filter: id=eq.$conversationId`, `callback: (_) => onChanged()`
  - Both handlers ignore the Realtime payload completely (`(_) => onChanged()`) and trigger `ChatThreadNotifier._reloadRealtimeLoop`, which calls `get_conversation_messages` RPC.
- **Publication Analysis:**
  - **`public.conversations`:** Contains only `id`, `allocation_id`, `status`, `created_at`, `updated_at`. No message body, no sender UUID, no PII. Protected by `conversations_select_participant_or_reported_mod` (`M6-A`). **Keep in `supabase_realtime`.**
  - **`public.messages`:** Contains `body_text` and `sender_user_id`. Even with `REPLICA IDENTITY DEFAULT`, `INSERT` and `UPDATE` payloads deliver the full `record` (including unmasked `body_text` on soft-delete and raw `sender_user_id`) to any subscribed participant or assigned AAL2 moderator. **Remove from `supabase_realtime`.**
- **Completing the Realtime Signal Without `public.messages`:**
  - `send_exchange_message` already executes `UPDATE public.conversations SET updated_at = v_now WHERE id = v_conv.id;` (firing a `conversations` `UPDATE` event).
  - `open_exchange_dispute`, `resolve_exchange_dispute`, `confirm_exchange_completion`, `cancel_allocation`, and `_run_lifecycle_expiry` already update `public.conversations.status` (firing a `conversations` `UPDATE` event).
  - Adding `UPDATE public.conversations SET updated_at = v_now WHERE id = v_msg.conversation_id;` inside `delete_my_exchange_message` (when `v_msg.deleted_at IS NULL`) ensures soft-deletes also emit a `conversations` `UPDATE` event.
  - **Flutter follow-up cleanup:** After database remediation, remove the dead `.onPostgresChanges(..., table: 'messages', ...)` listener from `SupabaseChatRepository.subscribeToConversation` so the client does not subscribe to an unpublished table (while keeping `conversations` `UPDATE` subscription intact). Note: `ConversationsNotifier` (inbox list) currently does not subscribe to Realtime and refreshes via manual pull/action or when `ChatThreadNotifier` calls `upsertSummary`.

---

## 3. Comprehensive Inventory of Functions, Grants, Policies & Tests

### A. Database Functions Touching `public.messages` or `public.conversations`

| Object | Migration | Reads / Writes `messages` | Reads / Writes `conversations` | Impact of Remediation |
|---|---|---|---|---|
| `_ensure_allocation_conversation(UUID)` | `20261220150000` | None | Inserts `conversations` & `conversation_participants` | **Compatible (unchanged)** (`SECURITY DEFINER`) |
| `_build_conversation_summary(UUID, UUID)` | `20261220150000` | Reads `messages`, masks `deleted_at IS NOT NULL` to `'Message deleted'` | Reads `conversations` | **Compatible (unchanged)** (`SECURITY DEFINER`) |
| `_build_my_match_request_payload(UUID, UUID)` | `20261220150000` | Counts unread non-deleted `messages` | Left-joins `conversations` | **Compatible (unchanged)** (`SECURITY DEFINER`) |
| `ensure_exchange_conversation(UUID)` | `20261220150000` | Via `_build_conversation_summary` | Via `_ensure_allocation_conversation` | **Compatible (unchanged)** (`SECURITY DEFINER`) |
| `get_my_conversations()` | `20261220150000` | Reads `MAX(created_at)` + `_build_conversation_summary` | Reads `conversations` | **Compatible (unchanged)** (`SECURITY DEFINER`) |
| `get_conversation_messages(UUID, TIMESTAMPTZ, INT)` | `20261220150000` | Reads `messages`, masks `deleted_at IS NOT NULL` to `NULL`, projects `sender_public_id` + `is_mine` | Reads `conversations` | **Compatible (unchanged)** (`SECURITY DEFINER`) |
| `send_exchange_message(UUID, TEXT, UUID)` | `20261220150000` | Inserts `messages`, checks idempotency | Locks `conversations FOR UPDATE`, updates `updated_at` | **Compatible (unchanged)** (`SECURITY DEFINER`); optional `notification_events.body` decision |
| `delete_my_exchange_message(UUID)` | `20261220150000` | Updates `messages.deleted_at` | Reads `conversations` | **Replace in remediation:** Lock `conversations FOR UPDATE`, check `alloc.status` + participant membership, bump `conversations.updated_at`, optionally redact `notification_events` |
| `mark_conversation_read(UUID)` | `20261220150000` | None | Updates `conversation_participants.last_read_at` | **Compatible (unchanged)** (`SECURITY DEFINER`) |
| `get_moderator_dispute_detail(UUID)` | `20261216170000` | Reads up to 200 `messages`, masks `deleted_at IS NOT NULL` to `NULL`, sets `is_deleted` | Reads `conversations` | **Compatible (unchanged)** (`SECURITY DEFINER`, `aal2` + assigned moderator) |
| Lifecycle RPCs (`_run_lifecycle_expiry`, `cancel_allocation`, `confirm_exchange_completion`, `open_exchange_dispute`, `resolve_exchange_dispute`) | `202612020003`–`20261216150000` | None | Updates `conversations.status = 'read_only'` | **Compatible (unchanged)** (`SECURITY DEFINER`) |
| `is_conversation_pair_unblocked(UUID)` | `20261218000000` | None (was used by `messages_insert_active_non_blocked`) | Reads `conversations` + `conversation_participants` | **Retain** for `F-CLD-03` test compatibility |
| `is_assigned_dispute_moderator_for_conversation(UUID)` | `20261211120000` | None (was used by `messages_select_participant`) | Still used by `conversations_select_participant_or_reported_mod` | **Retain** |

### B. Flutter Application Usage Audit (`lib/`)

- **Direct PostgREST `.from('messages')` / `.from('conversations')` queries:** **0** across all Dart files in `lib/`.
- **Chat RPCs (`lib/features/chat/data/chat_repository.dart`):** Calls only `get_my_conversations`, `ensure_exchange_conversation`, `get_conversation_messages`, `send_exchange_message`, `delete_my_exchange_message`, `mark_conversation_read`.
- **Chat UI & Providers (`chat_provider.dart`, `exchange_chat_screen.dart`, `conversations_screen.dart`):**
  - `ExchangeChatScreen` uses `conv.isActive` / `conv.isReadOnly`, disables composer when read-only, shows delete icon only when `conv.isActive && msg.isMine && !msg.isDeleted && !msg.hasFailed`, and displays `'Message deleted'` when `msg.isDeleted`.
  - `ChatThreadNotifier` reuses `IdempotencyKeyManager` (`clientMessageId`) on network retry.
- **Moderation (`lib/features/moderation/data/moderation_repository.dart`, `moderator_dispute_detail.dart`):** Uses `get_moderator_dispute_detail` RPC only; expects `messages`, `messages_truncated`, `messages_limit`, `returned_message_count`, `body_text` (`NULL` when `is_deleted == true`).
- **Required Flutter change:** Optional (recommended) cleanup in `SupabaseChatRepository.subscribeToConversation` to drop `.onPostgresChanges(..., table: 'messages', ...)` and keep `.onPostgresChanges(event: PostgresChangeEvent.update, table: 'conversations', ...)`. Even before that Dart edit, keeping `conversations` in `supabase_realtime` and bumping `conversations.updated_at` in `delete_my_exchange_message` preserves live chat refresh.

### C. Existing Tests Requiring Updates After Revoking Direct `public.messages` Access

| Test File | Current Dependency on Direct `public.messages` Access | Required Update |
|---|---|---|
| [verify_stage4_3_f_cld_03_blocked_pair.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_3_f_cld_03_blocked_pair.sql#L343-L395) | Runs `INSERT INTO public.messages` as `authenticated` `U2` (unblocked, blocked, read-only). | Switch positive/blocked/read-only send tests to `public.send_exchange_message` and add explicit assertion that direct `INSERT INTO public.messages` fails with `42501` (`insufficient_privilege`). Keep `is_conversation_pair_unblocked` assertions. |
| [verify_stage4_13_a_fixtures.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql#L254-L496) | Runs direct `INSERT`, `SELECT`, `UPDATE (deleted_at)` on `public.messages` as `authenticated` (`A`, `B`, `C`, `MOD-1`, `MOD-2`). | Switch functional send/read/delete/moderator checks to `send_exchange_message`, `get_conversation_messages`, `delete_my_exchange_message`, `get_moderator_dispute_detail`; assert direct `SELECT/INSERT/UPDATE` on `public.messages` raise `42501`. |
| [verify_stage4_13_a_http_and_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_http_and_aal2.ps1#L287-L348) | Sends HTTP `POST /messages`, `GET /messages`, `PATCH /messages` as `A`, `B`, `C`, `M2`. | Switch functional tests to `/rpc/send_exchange_message`, `/rpc/get_conversation_messages`, `/rpc/delete_my_exchange_message`, `/rpc/get_moderator_dispute_detail`, and assert HTTP `403` (`42501`) on direct `GET/POST/PATCH /messages`. |
| [verify_stage4_45_m1_moderator_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m1_moderator_hardening.sql#L358-L471) | Queries `SELECT count(*) FROM public.messages` as `Mod A`, `Mod B`, `U1` and `INSERT INTO public.messages` as `Mod A`. | Update to assert direct `SELECT/INSERT` on `public.messages` fail with `42501` for `Mod A`, `Mod B`, and `U1`, and verify scoping via `get_moderator_dispute_detail` / `get_conversation_messages`. |
| [verify_stage4_45_m6_a_authorization_remediation.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_a_authorization_remediation.sql#L460-L462) | Checks `(SELECT count(*) FROM public.messages ... ) <> 0` as `Mod B`. | Update to assert `42501` on direct `SELECT` from `public.messages` as `Mod B` and `DISPUTE_ACCESS_DENIED` on `get_moderator_dispute_detail`. |
| [verify_stage4_39_batch2_disputes.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_39_batch2_disputes.sql#L250-L423) | Line 250 runs `INSERT INTO public.messages` as `authenticated` `U1`. | Switch line 250 to `public.send_exchange_message` (or `RESET ROLE` seed); line 419 negative check (`42501`) still passes and can add `delete_my_exchange_message` freeze check. |
| [verify_day3_conversations_and_chat.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_day3_conversations_and_chat.sql#L158) | Tests spoofed `INSERT INTO public.messages` (`42501`). | Already compatible (`42501`); expand with direct `SELECT`/`UPDATE` denial, frozen delete/un-delete denial, and deleted-body masking assertions. |
| Flutter tests (`test/features/chat/*`, `test/features/moderation/*`) | Use `FakeChatRepository` / `rpcCaller` / mocked `ModerationRepository`. | Pass without changes; optionally add a test asserting `subscribeToConversation` listens only to `conversations` once Dart cleanup is applied. |

---

## 4. Proposed Remediation Migration Outline (Not Created Yet)

- **Recommended Filename:** `supabase/migrations/20261221120000_day3_messages_security_remediation.sql` *(must sort strictly after `20261220150000_day3_conversations_and_chat_rpcs.sql`)*.
- **Exact Objects Changed:**
  1. **Privileges on `public.messages`:**
     ```sql
     REVOKE ALL ON TABLE public.messages FROM PUBLIC, anon, authenticated;
     ```
     *(Retains `ENABLE ROW LEVEL SECURITY`; `postgres` and `service_role` keep table access.)*
  2. **Policies dropped on `public.messages`:**
     - `DROP POLICY IF EXISTS messages_select_participant ON public.messages;`
     - `DROP POLICY IF EXISTS messages_insert_active_non_blocked ON public.messages;`
     - `DROP POLICY IF EXISTS messages_update_soft_delete_own ON public.messages;`
  3. **Trigger function & trigger on `public.messages`:**
     - `CREATE OR REPLACE FUNCTION private._messages_before_update_guard() RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, extensions AS $$ ... $$;` (revoked from `PUBLIC, anon, authenticated`; enforces immutability of `id, conversation_id, sender_user_id, body_text, client_message_id, created_at`, forbids clearing/altering non-null `deleted_at`, and forbids setting `deleted_at` unless `conversations.status = 'active'` and allocation status is active).
     - `DROP TRIGGER IF EXISTS trg_messages_before_update_guard ON public.messages;`
     - `CREATE TRIGGER trg_messages_before_update_guard BEFORE UPDATE ON public.messages FOR EACH ROW EXECUTE FUNCTION private._messages_before_update_guard();`
  4. **Replace `public.delete_my_exchange_message(UUID)`:**
     - Pin `SET search_path = pg_catalog, public, extensions` (`SECURITY DEFINER`).
     - Lock `public.conversations` `FOR UPDATE`, verify `v_conv.status = 'active'`, verify `match_allocations` membership + open status `('reserved', 'meeting_proposed', 'meeting_confirmed', 'in_progress')`, and verify `conversation_participants` membership.
     - If `v_msg.deleted_at IS NULL`, update `public.messages SET deleted_at = v_now`, update `public.conversations SET updated_at = v_now WHERE id = v_conv.id`, and (subject to Owner Decision #1) redact `public.notification_events`.
     - If `v_msg.deleted_at IS NOT NULL`, return the already-deleted redacted JSONB idempotently without violating `trg_messages_before_update_guard`.
     - Preserve `REVOKE ALL ... FROM PUBLIC, anon; GRANT EXECUTE ... TO authenticated, service_role;`.
  5. **Realtime Publication Cleanup (`DO $$` guarded):**
     ```sql
     DO $$
     BEGIN
         IF EXISTS (
             SELECT 1 FROM pg_publication_tables
             WHERE pubname = 'supabase_realtime'
               AND schemaname = 'public'
               AND tablename = 'messages'
         ) THEN
             ALTER PUBLICATION supabase_realtime DROP TABLE public.messages;
         END IF;
     END;
     $$;
     ```
     *(Keep `public.conversations` in `supabase_realtime`.)*

### Migration-Order & Compatibility Risks
- **Cloud baseline (`odfnltinkpjwsafvjbon`):** Currently at `30` migrations (`20261220150000` is unapplied). Deploying `20261220150000` and `20261221120000` together ensures Cloud is never live with direct `messages` write/Realtime exposure.
- **Test Compatibility:** Because `20261221120000` intentionally revokes `SELECT, INSERT, UPDATE` on `public.messages` from `authenticated`, the 6 SQL/HTTP regression suites listed in Section 3C must be updated alongside or immediately after creating the remediation migration before running the full PG 17.12 verification sweep.

### Rollback & Recovery Considerations
- **Pre-deployment:** Capture a fresh Cloud `pg_dump` before any authorized `supabase db push`.
- **Compensating SQL rollback (if needed post-deploy):**
  - Drop trigger `trg_messages_before_update_guard` and `private._messages_before_update_guard()`, restore `delete_my_exchange_message` from `20261220150000`, re-add `GRANT SELECT` (or tightened RLS) only if an emergency fallback is required—never restore the vulnerable `messages_update_soft_delete_own` policy without the `status = 'active'` and `deleted_at IS NULL` guards.

---

## 5. Regression Test Plan

| Test ID | Scope / Assertion | Execution Environment |
|---|---|---|
| `REM-SQL-01` | Direct `INSERT`, `UPDATE (deleted_at)`, `DELETE`, and `SELECT` on `public.messages` denied (`42501`) for `anon`, participants `A`/`B`, outsider `C`, and moderators `M1`/`M2`. | Local isolated PG `17.12` (`BEGIN ... ROLLBACK`) |
| `REM-SQL-02` | `delete_my_exchange_message` denied (`42501`) after `open_exchange_dispute`, `confirm_exchange_completion`, `cancel_allocation`, or `_run_lifecycle_expiry` freezes `conversations.status = 'read_only'`. | Local isolated PG `17.12` |
| `REM-SQL-03` | Sender cannot undelete (`deleted_at = NULL`) or alter `body_text` even via privileged update attempt (blocked by `trg_messages_before_update_guard`), and idempotent re-call to `delete_my_exchange_message` while active returns masked payload cleanly. | Local isolated PG `17.12` |
| `REM-SQL-04` | Blocked-pair (`F-CLD-03`) and non-participant checks reject `send_exchange_message`, `get_conversation_messages`, `delete_my_exchange_message`, and `ensure_exchange_conversation` with uniform `42501`/`P0002`. | Local isolated PG `17.12` |
| `REM-SQL-05` | Deleted `body_text` is `NULL` / `'Message deleted'` across `get_conversation_messages`, `get_my_conversations`, `delete_my_exchange_message`, `send_exchange_message` replay, and `get_moderator_dispute_detail` (plus `notification_events` check per Owner Decision #1). | Local isolated PG `17.12` |
| `REM-SQL-06` | `pg_publication_tables` confirms `public.conversations` is in `supabase_realtime` and `public.messages` is absent; `delete_my_exchange_message` updates `conversations.updated_at`. | Local isolated PG `17.12` |
| `REM-HTTP-01` | Over real GoTrue + PostgREST (`verify_stage4_13_a_http_and_aal2.ps1`), `GET/POST/PATCH /rest/v1/messages` return `403`, while RPC send/read/delete/idempotency/unread/read-cursor and AAL2 assigned-moderator `get_moderator_dispute_detail` return `200` (unassigned/AAL1 denied `403`). | Local isolated PG `17.12` + GoTrue + PostgREST stack |
| `REM-RT-01` | Authenticated Supabase Realtime WebSocket subscription receives `conversations` `UPDATE` events on send, soft-delete, and dispute freeze (payload has no `body_text` or `sender_user_id`), and receives **zero** `public.messages` row events. | Local full Supabase stack or **owner-approved** Cloud staging with two OTP fixtures |
| `REM-FL-01` | `flutter analyze --no-pub` and `flutter test --no-pub --no-test-assets -j 1` (including `chat_repository_and_provider_test.dart`, `chat_ui_and_routing_test.dart`, moderation M6-C/M6-D suites). | Local Flutter SDK |

---

## 6. Architectural Decisions Requiring Owner Approval

1. **Owner Decision #1 — `notification_events.body` Handling for `new_message`:**
   - **Option 1A (Recommended — Minimal & Preserves Notification Previews):** Inside `delete_my_exchange_message`, redact the counterparty's notification row (`UPDATE public.notification_events SET body = 'Message deleted' WHERE dedup_key = 'new_message:' || v_msg.id::text || ':' || v_counterparty_id::text;`).
   - **Option 1B (Strictest Zero-Body-Copy):** Change `send_exchange_message` so `notification_events.body` is always `'You received a new message in your exchange chat.'` (never storing chat body text outside `public.messages`).
2. **Owner Decision #2 — Coordinated Flutter Listener Cleanup (`chat_repository.dart`):**
   - Confirm whether to remove the redundant `.onPostgresChanges(..., table: 'messages', ...)` listener in [chat_repository.dart](file:///C:/Projects/LocalExchange/lib/features/chat/data/chat_repository.dart#L301-L307) alongside the remediation migration (leaving only the `conversations` `UPDATE` listener).
3. **Owner Decision #3 — Approve Updating Legacy Direct-Table SQL/HTTP Tests:**
   - Authorize updating the 6 existing test scripts listed in Section 3C so they assert `42501`/`403` on direct `public.messages` table access and run functional flows through Day 3 RPCs.
4. **Owner Decision #4 — Cloud Deployment Sequencing:**
   - Confirm that `20261220150000_day3_conversations_and_chat_rpcs.sql` and the new remediation migration will be deployed together only after local PG `17.12` + GoTrue/PostgREST verification passes and a fresh Cloud `pg_dump` backup is captured.

---

## 7. Final Verdict

**`READY WITH DESIGN CONDITIONS`**

The design closes every `BLOCKER` and `WARNING` in [stage4_day3_predeployment_security_review.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day3_predeployment_security_review.md) with minimal schema surface, zero breaking changes to Flutter chat or moderation RPCs, and strong defense-in-depth (`REVOKE ALL`, `BEFORE UPDATE` trigger, hardened `delete_my_exchange_message`, and `conversations`-only Realtime invalidation). Implementation is ready to proceed once the owner approves the four decisions in Section 6.
