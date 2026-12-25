# LocalExchange — Stage 4 Day 3 Conditional Security Verification Report (`SEC-03` & `SEC-07`)

**Verification Date:** 2026-12-22  
**Workspace:** `C:\Projects\LocalExchange` (`main` @ `4874f3c4e004257d938a66eba182c94e96ad567a`)  
**Scope:** Executed ONLY the two remaining conditional verification items identified in [stage4_day3_security_independent_review.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day3_security_independent_review.md):
- **TASK 1 (`SEC-03`):** Multi-connection delete vs. dispute-freeze concurrency (both transaction orderings)
- **TASK 2 (`SEC-07`):** Live WebSocket Realtime verification across PostgreSQL `17.12` + GoTrue + Supabase Realtime `v2.181.0` + PostgREST + Kong

**Local Conditional Verification Verdict:** **`PASS`** (`SEC-03`: **`PASS`** · `SEC-07`: **`PASS`** · `0` failed · `0` skipped · `0` defects exposed; staging Cloud deployment remains **`BLOCKED`** pending explicit owner authorization).

---

## 1. Isolated Environment Architecture & Cleanup

All containers ran in a fresh disposable internal Docker network (`lex_cond_net`, `Internal = true`, **`0` published host ports**):

| Service | Container | Image | Network Ports |
|---|---|---|---|
| **PostgreSQL 17.12 (`wal_level=logical`)** | `lex_cond_pg17` | `public.ecr.aws/supabase/postgres:17.12.0.002` | `{"5432/tcp":null}` (`0` host) |
| **GoTrue** | `lex_cond_gotrue` | `public.ecr.aws/supabase/gotrue:v2.199.0` | `{}` (`0` host) |
| **PostgREST** | `lex_cond_rest` | `public.ecr.aws/supabase/postgrest:v16.6` | `{"3000/tcp":null}` (`0` host) |
| **Realtime (`realtime-dev`)** | `lex_cond_realtime` | `public.ecr.aws/supabase/realtime:v2.181.0` | `{}` (`0` host) |
| **Kong** | `lex_cond_kong` | `public.ecr.aws/supabase/kong:2.8.1` | `0` host mappings |
| **Node v22.23.5 WebSocket Client** | `lex_cond_node` | `public.ecr.aws/supabase/postgres-meta:v1.1.0` | `{"8080/tcp":null}` (`0` host) |

- **Migrations Replayed:** **`32 / 32` PASS** (ending with `20261221120000_day3_messages_security_remediation.sql`).
- **Gateway Health Probe:** `CONN_RT_OK|gt=200|rest=200|rt=200|kws=UPGRADE:101`.
- **PostgreSQL Logical Decoding Config:** `wal_level = logical`, `output_plugin_libraries = 'pgoutput,test_decoding,wal2json'`.
- **Post-Run Cleanup:** All `6` temporary containers and `lex_cond_net` removed (`true`); `0` `lex_*` containers or networks remain. Protected `supabase_db_local_exchange` preserved untouched (`29` schema migrations, `37` `auth.users`).

---

## 2. TASK 1 — `SEC-03`: Delete vs. Dispute-Freeze Concurrency — **`PASS`**

Two genuinely independent `psql` connections (distinct `pg_backend_pid()` processes) contended concurrently against the same conversation, message, and allocation in **both** transaction orderings with **`0` deadlocks (`40P01`)**.

### 2.1 Ordering A — `open_exchange_dispute` Holds Lock First, Concurrent `delete_my_exchange_message` Contends

- **Fixtures:** Allocation `AL1 = 114a90a0-2f6e-4f73-aeea-311423e95e20`, pre-dispute message `M1 = 402d0903-88a4-48e4-9385-9182130a32fa` (`"SEC03 OrderA Original Evidence"`).
- **Connection 1 (`PID 650`, User B `c3000002-...`):**
  - Started `2026-12-22 06:16:43.254471+00`; called `public.open_exchange_dispute(AL1, 'counterparty_no_show', ...)`, creating dispute `039ca23e-27c3-411f-803b-381ee9a0f8d3` and locking `match_allocations`, `exchange_sessions`, and `conversations` (`status = 'read_only'`).
  - Held transaction open with `pg_sleep(1.2)` until `BEFORE_COMMIT = 06:16:44.53981+00`; committed at **`2026-12-22 06:16:44.553243+00`** (total duration `2899 ms`).
- **Connection 2 (`PID 664`, User A `c3000001-...`):**
  - Started `2026-12-22 06:16:44.103724+00` while Connection 1 held row locks; called `public.delete_my_exchange_message(M1)`.
  - Blocked cleanly on Connection 1's `conversations` lock (~`451 ms`) and resolved immediately after Connection 1 committed at **`2026-12-22 06:16:44.555073+00`** with:
    `SQLSTATE=42501 | ERR=CONVERSATION_UNAVAILABLE: Messages cannot be deleted when conversation is frozen`.
- **Evidence & State Preservation Verified:**
  - `m1_deleted_at = NULL | m1_body = SEC03 OrderA Original Evidence | c1_status = read_only | al1_status = disputed`
  - Assigned AAL2 moderator (`claim_exchange_dispute` + `get_moderator_dispute_detail`) returned `[{"id": "402d0903-88a4-48e4-9385-9182130a32fa", "body_text": "SEC03 OrderA Original Evidence", "is_deleted": false, "sender_role": "cash_provider", "sender_public_id": "LEX-Q9CW4J"}]`.

### 2.2 Ordering B — `delete_my_exchange_message` Holds `conversations` Lock First, Concurrent `open_exchange_dispute` Serializes & Freezes

- **Fixtures:** Allocation `AL2 = a6c63f0d-e6b1-4f91-8247-f8bad7b4cf18`, pre-dispute messages `M2A = 9a13675b-f479-4af3-8620-52f9299f299f` and `M2B = 10cefc04-ee69-4e5f-94d5-8c4f5aa3c301`.
- **Connection 1 (`PID 701`, User A `c3000001-...`):**
  - Started `2026-12-22 06:16:51.049467+00`; called `public.delete_my_exchange_message(M2A)` (`deleted_at = 2026-12-22T06:16:51.046731+00:00`), holding `FOR UPDATE` locks on `conversations` and `messages` (and leaving `conversations.status = 'active'` while bumping `updated_at`).
  - Held transaction open with `pg_sleep(1.2)` until `BEFORE_COMMIT = 06:16:52.261426+00`; committed at **`2026-12-22 06:16:52.287703+00`**.
- **Connection 2 (`PID 708`, User B `c3000002-...`):**
  - Started `2026-12-22 06:16:51.903967+00` while Connection 1 held `conversations FOR UPDATE`; called `public.open_exchange_dispute(AL2, 'amount_mismatch', ...)`.
  - Acquired `match_allocations` -> `exchange_sessions` with **zero lock inversion / zero deadlock**, blocked cleanly on Connection 1's `conversations` lock until commit, then completed `UPDATE public.conversations SET status = 'read_only' WHERE allocation_id = ... AND status = 'active'` at **`2026-12-22 06:16:52.364835+00`** (`DISP_OK = 558e7fd9-39cc-4a4e-a667-79a268568836 | CONV_STATUS = read_only`).
- **Evidence & Post-Freeze Protection Verified:**
  - `m2a_del = true | m2a_raw_body = SEC03 OrderB PreFreeze Delete Target | m2b_del = false | c2_status = read_only`
  - Post-freeze call to `public.delete_my_exchange_message(M2B)` failed immediately with **`42501:CONVERSATION_UNAVAILABLE: Messages cannot be deleted when conversation is frozen`**.
  - Assigned AAL2 moderator `get_moderator_dispute_detail` returned both messages in chronological order: `M2B` (`is_deleted: false`, `"body_text": "SEC03 OrderB Preserved Evidence"`) and `M2A` (`is_deleted: true`, `"body_text": null`).

---

## 3. TASK 2 — `SEC-07`: Live Realtime WebSocket Verification — **`PASS`**

Executed using Node `v22.23.5` native `WebSocket` clients over `ws://kong:8000/realtime/v1/websocket?apikey=...&vsn=1.0.0` backed by `GoTrue v2.199.0`, `PostgREST v16.6`, and `Realtime v2.181.0` (`realtime-dev`) on PG `17.12`.

### Verified Live WebSocket & Flutter Compatibility Matrix

| Check | Measured Result | Status |
|---|---|---|
| **Flutter-equivalent `conversations` subscription (`User B`)** | Joined `realtime:exchange_chat:c2eee7a8-40fb-4943-bf7c-56acecd1cdf2` listening solely to `public.conversations` `UPDATE` (`id=eq.<convId>`); confirmed `system status: ok`. | **`PASS`** |
| **Attempted `public.messages` WS subscription rejection** | Subscribing to `event: *, schema: public, table: messages` on `realtime:probe_messages:<convId>` returned `system status: error` (`Unable to subscribe to changes with given parameters`), proving `public.messages` is unpublished. | **`PASS`** |
| **WS delivery on `send_exchange_message` + refetch** | `User A` sent canary `"[RT-CANARY-99123] Gate 2 meetup text"` -> `User B` received WS event #1 (`table: "conversations"`, `type: "UPDATE"`, `keys: ["id","status","created_at","updated_at","allocation_id"]`, `status: "active"`). Subsequent `User B` call to `POST /rpc/get_conversation_messages` returned the canary message with `is_mine: false`. | **`PASS`** |
| **WS delivery on `delete_my_exchange_message` + masked refetch** | `User A` called `/rpc/delete_my_exchange_message` -> `User B` received WS event #2 (`table: "conversations"`, `type: "UPDATE"`, `status: "active"`). `User B` refetch via `/rpc/get_conversation_messages` observed `deleted_at != null` and `body_text === null`. | **`PASS`** |
| **WS delivery on `open_exchange_dispute` freeze** | `User A` agreed meeting & opened dispute -> `User B` received WS event #3 (`table: "conversations"`, `type: "UPDATE"`, `status: "read_only"`), matching Flutter's `ExchangeChatScreen` read-only banner trigger. | **`PASS`** |
| **No raw message records / body / internal UUID leaks** | Across all raw WS frames captured by `User B`: `userB_msg_events = 0`, `canary_or_uuid_in_ws_frames = false` (neither `[RT-CANARY-99123]` nor internal `platform_users.id` UUIDs appeared in any frame). | **`PASS`** |
| **Unauthorized subscriber isolation (`Outsider C` & `anon`)** | `Outsider C` (authenticated non-participant JWT) and `anon` subscribed to the exact same `conversations` channel before updates; both received **`0`** events (`outsiderC_event_count = 0`, `anon_event_count = 0`). | **`PASS`** |

---

## 4. Updated Matrix & Remaining Scope Status

Updated [stage4_day3_security_remediation_execution_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day3_security_remediation_execution_matrix.json):
- `SEC-03-CONC`: **`PASS`**
- `REM-RT-01` (`SEC-07`): **`PASS`** (promoted from `NOT VERIFIED`)
- `CLOUD-DEPLOY-DAY3`: **`BLOCKED`** (unauthorized in this local-only stage; Supabase Cloud `odfnltinkpjwsafvjbon` remains untouched at `30` migrations)
- **Updated Summary Counts:** **`PASS: 10, FAIL: 0, BLOCKED: 1, NOT VERIFIED: 0`**.

All local Day 3 conditional security verification items are now **verified and passing** with zero source, migration, or protected database modifications.
