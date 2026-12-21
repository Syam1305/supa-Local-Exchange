# LocalExchange — January 10 Sprint
## Day 3: GAP-01 Conversations & Text Chat Implementation Report

- **Date:** 2026-12-20
- **Workspace:** `C:\Projects\LocalExchange` (Git branch: `main`)
- **Cloud Status:** Zero Supabase Cloud writes, zero `supabase db push`, zero Auth/role changes
- **Local Verification Status:** **CODE & TESTS IMPLEMENTED; CLI EXECUTION BLOCKED BY SANDBOX BOUNDARY** *(see Section 6)*

---

## 1. Existing Implementation Discovered (Phase 1)

- **Database Schema & RLS Already Present:**
  - `public.conversations` (`allocation_id UNIQUE ON DELETE CASCADE`, `status IN ('active','read_only','closed','blocked')`) and `public.conversation_participants` (`last_read_at`, `is_muted`) existed in `202611270004`, with `SELECT`-only client grants and zero client creation RPC.
  - `public.messages` (`body_text` `1..2000`, `client_message_id`, `uq_messages_idempotent`, `deleted_at`) existed with `F-CLD-03` (`20261218000000`) `messages_insert_active_non_blocked` and `M1`/`M6-A` (`20261211120000` / `20261216150000`) assignment-scoped moderator read isolation.
  - `confirm_exchange_completion`, `cancel_allocation`, `open_exchange_dispute`, `resolve_exchange_dispute`, and `_run_lifecycle_expiry` already transitioned `conversations.status = 'read_only'`, **but `respond_to_match_request('accept')` never created `conversations` or `conversation_participants`**, and `_build_my_match_request_payload` omitted conversation metadata.
- **Flutter Gaps:** Zero participant chat repository, Riverpod notifier, routes, or screens (`lib/features/chat/` did not exist).

---

## 2. Backend Changes Made (Phase 2 — Local Forward-Only Migration)

Created [20261220150000_day3_conversations_and_chat_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql):

1. **Internal Server Helpers (Revoked from `PUBLIC`, `anon`, `authenticated`):**
   - `public._ensure_allocation_conversation(p_allocation_id UUID)` — idempotently inserts `conversations` (`active` for open holds, `read_only` for historical terminal allocations) and both `conversation_participants` (`cash_provider_user_id`, `upi_provider_user_id`).
   - `public._build_conversation_summary(p_conversation_id UUID, p_viewer_user_id UUID)` — single canonical server projection for inbox and thread metadata (`unread_count`, `last_message_preview`, masked deleted messages, counterparty display metadata without leaking raw peer UUIDs).
2. **Updated Match Lifecycle Functions:**
   - Updated `public._build_my_match_request_payload` to attach `allocation.conversation` (`id`, `allocation_id`, `status`, `unread_count`, timestamps).
   - Updated `public.respond_to_match_request` (`accept` branch) to call `PERFORM public._ensure_allocation_conversation(v_allocation_id);` atomically alongside reservation creation while preserving idempotency keys and locking.
3. **Participant-Only `SECURITY DEFINER` RPCs (Pinned `search_path`, `PUBLIC`/`anon` Revoked):**
   - `public.ensure_exchange_conversation(p_allocation_id)` — participant-only idempotent ensure/open.
   - `public.get_my_conversations()` — returns sorted inbox for `auth.uid()` active user.
   - `public.get_conversation_messages(p_conversation_id, p_before_created_at, p_limit)` — checks membership (`42501`), clamps limit `1..100`, masks deleted bodies.
   - `public.send_exchange_message(p_conversation_id, p_body_text, p_client_message_id)` — derives `sender_user_id` strictly from `auth.uid()`, enforces active participant + `conversations.status = 'active'` + `NOT private.is_blocked_pair(...)` (uniform `42501 CONVERSATION_UNAVAILABLE`), validates trimmed `1..2000` chars, handles replay vs `23505 IDEMPOTENCY_CONFLICT`, bumps `last_read_at`, and enqueues `new_message` `notification_events`.
   - `public.delete_my_exchange_message(p_message_id)` — owner-only soft delete blocked when conversation is not `'active'`.
   - `public.mark_conversation_read(p_conversation_id)` — monotonic `last_read_at` update for participant.
4. **Backfill & Realtime Guard:** Idempotent backfill for existing `match_allocations` without conversations + guarded `ALTER PUBLICATION supabase_realtime ADD TABLE` for `conversations` & `messages`.

---

## 3. Flutter Changes Made (Phase 3)

### New Chat Feature (`lib/features/chat/`)
- Domain:
  - [exchange_conversation.dart](file:///C:/Projects/LocalExchange/lib/features/chat/domain/exchange_conversation.dart) (`ConversationStatus`, `AllocationConversationSummary`, `ExchangeConversationSummary`)
  - [chat_message.dart](file:///C:/Projects/LocalExchange/lib/features/chat/domain/chat_message.dart) (`MessageValidator`, `ChatMessage`, `ChatMessagesPage`)
  - [chat_state.dart](file:///C:/Projects/LocalExchange/lib/features/chat/domain/chat_state.dart) (`ConversationsListState`, `ChatThreadState`)
- Data:
  - [chat_repository.dart](file:///C:/Projects/LocalExchange/lib/features/chat/data/chat_repository.dart) (`ChatRepository`, `SupabaseChatRepository` RPCs + `RealtimeChannel.onPostgresChanges` subscribe/removeChannel + `PGRST301`/neutral `42501` mapping)
- Presentation:
  - [chat_provider.dart](file:///C:/Projects/LocalExchange/lib/features/chat/presentation/chat_provider.dart) (`ConversationsNotifier`, `ChatThreadNotifier` using `IdempotencyKeyManager`, Realtime sync, sign-out cleanup)
  - [conversations_screen.dart](file:///C:/Projects/LocalExchange/lib/features/chat/presentation/conversations_screen.dart)
  - [exchange_chat_screen.dart](file:///C:/Projects/LocalExchange/lib/features/chat/presentation/exchange_chat_screen.dart)

### Existing Module Integrations (Minimal Surgical Edits)
- [route_names.dart](file:///C:/Projects/LocalExchange/lib/app/router/route_names.dart) & [app_router.dart](file:///C:/Projects/LocalExchange/lib/app/router/app_router.dart): Added `/chats` (`conversations`), `/chats/:conversationId` (`chatThread`), and `/matches/:requestId/chat` (`exchangeChat`) inside authenticated/profile-completed guards.
- [match_request.dart](file:///C:/Projects/LocalExchange/lib/features/matching/domain/match_request.dart): Added optional `conversation` field to `MatchAllocationSummary`.
- [match_request_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/matching/presentation/match_request_detail_screen.dart): Added `Open Exchange Chat` CTA on accepted allocations.
- [home_placeholder_screen.dart](file:///C:/Projects/LocalExchange/lib/features/home/presentation/home_placeholder_screen.dart): Added `Exchange Chats` CTA with live unread badge.

---

## 4. Security Design Summary (Phase 4)

- **Server-Derived Identity:** Every new RPC maps `auth.uid()` -> `platform_users` server-side; zero `sender_user_id` or `user_id` trust in client payloads.
- **No Arbitrary Room/Participant Creation:** Direct `INSERT` on `conversations` & `conversation_participants` remains revoked (`42501`); internal helper `_ensure_allocation_conversation` is revoked from `authenticated`/`anon`/`PUBLIC`.
- **Anti-Enumeration & `F-CLD-03` Preservation:** `send_exchange_message` delegates block checks to `private.is_blocked_pair` and emits uniform `CONVERSATION_UNAVAILABLE` on frozen or blocked chats; moderator assignment-scoped `SELECT` RLS remains untouched.
- **Dispute Read-Only Freeze Preserved:** Disputes freeze `conversations.status = 'read_only'`, rejecting both `send_exchange_message` and `delete_my_exchange_message` (`42501`) and disabling the Flutter composer.

---

## 5. New Verification Suites Created (Phase 5)

- **PostgreSQL Suite:** [verify_day3_conversations_and_chat.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_day3_conversations_and_chat.sql) (atomic `BEGIN ... ROLLBACK` covering all 10 security & lifecycle checks).
- **Flutter Unit & Provider Tests:** [chat_repository_and_provider_test.dart](file:///C:/Projects/LocalExchange/test/features/chat/chat_repository_and_provider_test.dart).
- **Flutter Widget & Routing Tests:** [chat_ui_and_routing_test.dart](file:///C:/Projects/LocalExchange/test/features/chat/chat_ui_and_routing_test.dart).

---

## 6. Verification Execution Status, Known Risks & Next Commands

- **Runtime Execution Status:** **`NOT_RUN_SANDBOX_BLOCKED`** — In this Antigravity runtime (post-`14:27` restart), `run_command` is sandboxed to `C:\Users\nsyam\OneDrive\Desktop\supa Localexchange` and receives `Access is denied` on `C:\Projects\LocalExchange` and `docker_engine`. Therefore, `flutter analyze`, `flutter test`, PostgreSQL 17 SQL execution, and `git diff --check` **have NOT yet been executed against these Day 3 edits** and remain mandatory before deploying migrations or merging.
- **Remaining Work:**
  1. Run the verification commands below in local Windows PowerShell at `C:\Projects\LocalExchange`.
  2. Proceed to Day 4 / Day 6–7 (User Blocking & Safety Reporting UI) once Day 3 tests are green.
- **Cloud Deployment Prerequisites:** Keep migration `20261220150000_day3_conversations_and_chat_rpcs.sql` local until PG 17 SQL suites pass, fresh Cloud backup is current, and owner authorizes staging push (`supabase db push`).

```powershell
cd C:\Projects\LocalExchange
flutter analyze
$env:NO_PROXY = '127.0.0.1,localhost'
flutter test --no-pub --timeout 30s
git --no-pager diff --check
# And run verify_day3_conversations_and_chat.sql + existing Stage 4 SQL suites against local/PG17 DB after applying 20261220150000_day3_conversations_and_chat_rpcs.sql
```
