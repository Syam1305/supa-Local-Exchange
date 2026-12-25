# LocalExchange — Stage 4 Day 6–7 Phase 1 Regression Failure Investigation

**Date:** 2026-12-22  
**Workspace:** `C:\Projects\LocalExchange`  
**Target Failing Test:** [verify_day3_conversations_and_chat.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_day3_conversations_and_chat.sql)  
**Status:** Investigation Complete — **Awaiting Owner Approval Before Implementing Any Correction** (zero source files or migrations modified; all disposable PG `17.12` containers/networks cleaned up; protected databases untouched).

---

## 1. Executive Summary & Root Cause Classification

| Question | Finding |
|---|---|
| **Failing Assertion** | [verify_day3_conversations_and_chat.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_day3_conversations_and_chat.sql#L331-L337) (`DO` block ending at line `341`, PL/pgSQL `inline_code_block line 319`) raises `ERROR: Moderator dispute detail message evidence mismatch: [...]` |
| **Root Cause** | **Test nondeterminism** caused by sending two messages inside a single atomic `BEGIN ... ROLLBACK` transaction (so `pg_catalog.now()` gives both messages the exact same `created_at` timestamp), while asserting fixed positional array indices (`messages->0` = deleted `v_msg_id`, `messages->1` = `'Confirming 4pm'` `v_msg_id_2`) against `get_moderator_dispute_detail`'s `(created_at ASC, id ASC)` tie-breaker on random UUIDv4 primary keys (`gen_random_uuid()`). |
| **Caused by Migration #33?** | **No.** Migration #33 ([20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql)) does not modify `public.messages`, `send_exchange_message`, or `get_moderator_dispute_detail`. The exact same ~50% failure reproduces at `32` migrations (before migration #33: `3/6` failed) and at `33` migrations (`10/16` passed, `6/16` failed across 3 fresh disposable PG `17.12` runs). |
| **Is `get_moderator_dispute_detail` Defective?** | **No.** Given `public.messages`'s schema (`created_at TIMESTAMPTZ`, `id UUID DEFAULT gen_random_uuid()`, no sequence column), `ORDER BY msg.created_at ASC, msg.id ASC` (backed by `idx_messages_conv_created_asc`) is deterministic and consistent with `get_conversation_messages` and `_build_conversation_summary`. |
| **Is the Test's Expected Result Logically Correct?** | **Partially — content expectations are right, positional assumption is invalid.** Logically, `v_msg_id` was sent before `v_msg_id_2`, so a user expects `v_msg_id` first chronologically. However, because `public.messages` has no monotonic sequence field and `send_exchange_message` uses transaction-level `pg_catalog.now()`, both test messages share an identical `created_at`; under equal timestamps, UUIDv4 `id ASC` ordering is a ~50/50 coin flip, not chronological order. |
| **Product Defect Exists?** | **No regression or RPC defect in `get_moderator_dispute_detail`.** *(Architectural observation recorded in Section 5: `public.messages` has no monotonic sequence column and `send_exchange_message` uses `pg_catalog.now()` rather than `clock_timestamp()`, which is fine for separate-transaction production RPC calls serialized by `FOR UPDATE` on `conversations`, but means same-transaction or same-microsecond inserts fall back to random UUIDv4 order.)* |

---

## 2. Exact Failing Assertion & Test Execution Flow

In [verify_day3_conversations_and_chat.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_day3_conversations_and_chat.sql):

1. **Single Atomic Transaction (`lines 6–343`):**
   - Line `6` opens `BEGIN;`, line `18` opens `DO $$ ... $$;` (closing at line `341`), and line `343` executes `ROLLBACK;`.
2. **Message 1 Sent & Soft-Deleted (`lines 170, 239`):**
   - Line `170`: `v_payload := public.send_exchange_message(v_conv_id, 'Meet at Metro Gate?', v_msg_idem);` -> `v_msg_id`
   - Line `239`: `v_payload := public.delete_my_exchange_message(v_msg_id);`
3. **Message 2 Sent (`line 273`):**
   - Line `273`: `v_msg_id_2 := (public.send_exchange_message(v_conv_id, 'Confirming 4pm', gen_random_uuid())->>'id')::uuid;`
4. **Failing Assertion (`lines 331–337`):**
   ```sql
   v_payload := public.get_moderator_dispute_detail(v_disp_id);
   IF jsonb_array_length(v_payload->'messages') <> 2
      OR (v_payload->'messages'->0->>'body_text') IS NOT NULL
      OR (v_payload->'messages'->0->>'is_deleted')::boolean IS NOT TRUE
      OR (v_payload->'messages'->1->>'body_text') <> 'Confirming 4pm' THEN
       RAISE EXCEPTION 'Moderator dispute detail message evidence mismatch: %', v_payload->'messages';
   END IF;
   ```

When `v_msg_id_2 < v_msg_id` (approximately 50% of runs), `messages->0` holds `'Confirming 4pm'` (`is_deleted = false`) and `messages->1` holds the soft-deleted message (`body_text = null`, `is_deleted = true`), failing the hardcoded index check at line `336` (reported by `psql` at statement end line `341` / PL/pgSQL `inline_code_block line 319`).

---

## 3. `get_moderator_dispute_detail`, Schema & Message Ordering Analysis

### 3.1 `public.get_moderator_dispute_detail(UUID)`
Defined currently in [20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql#L177-L228) (superseding [20261211130000_stage_4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211130000_stage_4_45_m2_moderator_rpcs.sql#L496-L528)):
- `bounded_messages` CTE (`lines 178–190`) selects `msg.id, msg.sender_user_id, msg.body_text, msg.deleted_at, msg.created_at` with:
  - `row_number() OVER (ORDER BY msg.created_at ASC, msg.id ASC) AS rn` (`line 185`)
  - `ORDER BY msg.created_at ASC, msg.id ASC LIMIT 201` (`lines 188–189`), backed by `idx_messages_conv_created_asc` (`(conversation_id, created_at ASC, id ASC)`, created in `20261211130000` lines `29–30`).
- Aggregation (`line 219`) orders the JSON array with `ORDER BY pm.created_at ASC, pm.id ASC`.

### 3.2 `public.messages` Schema & Other Ordering Fields
Verified from [202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql#L36-L48) and live `\d+ public.messages` on PostgreSQL `17.12`:

| Column | Type | Default | Ordering Role |
|---|---|---|---|
| `id` | `uuid` (`PRIMARY KEY`) | `gen_random_uuid()` | Random UUIDv4; used solely as a deterministic index tie-breaker |
| `conversation_id` | `uuid` | — | Partition key |
| `sender_user_id` | `uuid` | — | Sender FK |
| `body_text` | `text` | — | Message content |
| `client_message_id` | `uuid` | — | Client idempotency UUIDv4 |
| `deleted_at` | `timestamptz` | `NULL` | Soft-delete timestamp |
| `created_at` | `timestamptz` | `now()` | Primary chronological timestamp |

- **No other ordering column exists:** There is no `BIGSERIAL`, `GENERATED ... AS IDENTITY`, monotonic `seq_no`, or UUIDv7 column anywhere on `public.messages`, nor in Flutter domain models (`ChatMessage` in [chat_message.dart](file:///C:/Projects/LocalExchange/lib/features/chat/domain/chat_message.dart#L35-L76), `ModeratorChatMessage` in [moderator_dispute_detail.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/domain/moderator_dispute_detail.dart#L275-L304)).
- **Consistent RPC Tie-Breaking Across Codebase:**
  - `get_conversation_messages` ([20261220150000](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql#L969-L993)): `ORDER BY m.created_at DESC, m.id DESC` then `ORDER BY b.created_at ASC, b.id ASC`.
  - `_build_conversation_summary` ([20261222120000](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L735)): `ORDER BY m.created_at DESC, m.id DESC LIMIT 1`.
- **Why Timestamps Collide in `verify_day3_conversations_and_chat.sql`:**
  - `send_exchange_message` ([20261221120000](file:///C:/Projects/LocalExchange/supabase/migrations/20261221120000_day3_messages_security_remediation.sql#L144), [L258](file:///C:/Projects/LocalExchange/supabase/migrations/20261221120000_day3_messages_security_remediation.sql#L258)) sets `v_now TIMESTAMPTZ := pg_catalog.now();` and inserts `created_at = v_now`.
  - In PostgreSQL, `pg_catalog.now()` equals `transaction_timestamp()` (constant for the entire `BEGIN ... ROLLBACK` transaction).
  - Additionally, `private._messages_before_update_guard()` ([20261221120000](file:///C:/Projects/LocalExchange/supabase/migrations/20261221120000_day3_messages_security_remediation.sql#L80-L88)) forbids `UPDATE` on `created_at` even as `postgres`, so a test cannot adjust `created_at` post-insert via `UPDATE`.
- **Sibling Tests Already Guard Against Single-Tx Ties:**
  - [verify_stage4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m2_moderator_rpcs.sql#L238-L243) explicitly notes: `-- Distinct created_at timestamps so cursor ordering is deterministic inside one tx`.
  - [verify_stage4_45_m6_c_detail_truncation_metadata.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_c_detail_truncation_metadata.sql#L157-L164) explicitly seeds distinct `created_at` timestamps (`v_base_ts + (v_i || ' seconds')::interval`).

### 3.3 Migration #33 Impact Check
Inspected all `977` lines of [20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql):
- Touches only `user_blocks` indexes/RLS/trigger, `user_reports` indexes, the 5 new trust RPCs, `_build_conversation_summary` (`is_counterparty_blocked_by_me`), and `_build_my_match_request_payload` (`is_counterparty_blocked_by_me`).
- Makes **zero** changes to `public.messages`, `send_exchange_message`, `delete_my_exchange_message`, `get_conversation_messages`, or `get_moderator_dispute_detail`.

---

## 4. Disposable PostgreSQL 17.12 Reproduction Evidence

Executed on isolated internal-only Docker containers (`public.ecr.aws/supabase/postgres:17.12.0.002`, `server_version_num = 170012`, `--internal` bridge network, `0` host ports published, GoTrue `v2.199.0` runtime `auth.*` alignment, starting from `public_tables = 0`, `auth_users = 0`):

### 4.1 Multi-Run Pass/Fail Reproduction Across Fresh Disposable Databases

| Disposable PG 17.12 Instance | Migration State | Runs | Passed | Failed | Exact Failure |
|---|---|---:|---:|---:|---|
| `lex_inv_pg17_1` (before #33) | `32 / 32` | `6` | `3` (runs 1, 3, 4) | `3` (runs 2, 5, 6) | `ERROR: Moderator dispute detail message ...` at `line 341` / `inline_code_block line 319` |
| `lex_inv_pg17_1` (after #33) | `33 / 33` | `6` | `3` (runs 1, 2, 4) | `3` (runs 3, 5, 6) | `ERROR: Moderator dispute detail message ...` at `line 341` / `inline_code_block line 319` |
| `lex_inv_pg17_2` (fresh DB #2) | `33 / 33` | `5` | `3` (runs 1, 4, 5) | `2` (runs 2, 3) | `ERROR: Moderator dispute detail message ...` at `line 341` / `inline_code_block line 319` |
| `lex_inv_pg17_3` (fresh DB #3) | `33 / 33` | `5` | `3` (runs 2, 3, 4) | `2` (runs 1, 5) | `ERROR: Moderator dispute detail message ...` at `line 341` / `inline_code_block line 319` |
| `lex_inv_pg17_diag` (error capture) | `33 / 33` | `2` | `1` (run 1) | `1` (run 2) | Full untruncated JSON mismatch captured (below) |

### 4.2 Captured Failing Payload (`lex_inv_pg17_diag`, Run 2)

```text
psql:/lex_supabase/tests/verify_day3_conversations_and_chat.sql:341: ERROR:  Moderator dispute detail message evidence mismatch: [
  {"id": "2bd1c087-b636-4ed5-bf7e-bc5237375f63", "body_text": "Confirming 4pm", "created_at": "2026-12-22T09:07:51.718898+00:00", "is_deleted": false, "sender_role": "cash_provider", "sender_public_id": "LEX-WXF4JD"},
  {"id": "4295925b-6262-4ffc-9858-04dd2968bbb3", "body_text": null, "created_at": "2026-12-22T09:07:51.718898+00:00", "is_deleted": true, "sender_role": "cash_provider", "sender_public_id": "LEX-WXF4JD"}
]
CONTEXT:  PL/pgSQL function inline_code_block line 319 at RAISE
```

Both rows have the **exact same** `created_at` (`2026-12-22T09:07:51.718898+00:00`), and `"2bd1c087-..." < "4295925b-..."`, placing `'Confirming 4pm'` at index `0` and the soft-deleted message at index `1`.

### 4.3 Diagnostic Timestamp & UUID Ordering Samples (`lex_inv_pg17_diag`, 6 Rolled-Back Samples)

| Sample | `m1_id` (deleted) | `m2_id` (`Confirming 4pm`) | `m1_ts = m2_ts` | `m1_id < m2_id` | Returned `idx[0]` | Outcome vs Test Assertion |
|---|---|---|---|---|---|---|
| `1` | `709e9816-c8d3-4916-892d-88055fe198cd` | `b82779ae-17b7-4fa8-942c-da44f8265fff` | `true` (`2026-12-22T09:07:52.239347Z`) | `true` | `709e9816-...` (`is_deleted=true`) | **PASS** |
| `2` | `c4d23c50-0a5e-4196-a308-d521cd4b317e` | `f9bab1de-2764-439e-bd00-d243eae4c8f0` | `true` (`2026-12-22T09:07:52.804278Z`) | `true` | `c4d23c50-...` (`is_deleted=true`) | **PASS** |
| `3` | `7d2fd1f2-9b4b-4e3f-af46-7a7e7dff63bf` | `11bd326b-31bf-4d7d-a4a0-c590810214a5` | `true` (`2026-12-22T09:07:53.259504Z`) | `false` | `11bd326b-...` (`is_deleted=false`) | **FAIL** |
| `4` | `760e4168-b89a-4d37-9af5-b3b39d493abc` | `b40910e2-d19f-4190-9ae5-1684d60a2234` | `true` (`2026-12-22T09:07:53.695558Z`) | `true` | `760e4168-...` (`is_deleted=true`) | **PASS** |
| `5` | `7c0491bf-d88e-42dd-b5b7-ecfc4e1372dd` | `56a4487d-c0d3-4ec5-ab94-d5be014d9ab4` | `true` (`2026-12-22T09:07:54.151387Z`) | `false` | `56a4487d-...` (`is_deleted=false`) | **FAIL** |
| `6` | `e2335997-dd9b-44a0-9bdc-9432520e23c6` | `08682bb5-a1a2-4250-8347-c51981a03d1d` | `true` (`2026-12-22T09:07:54.584071Z`) | `false` | `08682bb5-...` (`is_deleted=false`) | **FAIL** |

---

## 5. Product Defect Assessment

- **Is there an RPC or Migration #33 defect?** **No.**
  - `get_moderator_dispute_detail` correctly executes `ORDER BY msg.created_at ASC, msg.id ASC`, returns both messages, masks the deleted message's `body_text` to `NULL` with `is_deleted = true`, and returns `'Confirming 4pm'` with `is_deleted = false`.
  - Migration #33 has zero involvement.
- **Architectural Note on Production Chronological Ordering (No Immediate Blocker):**
  - In live production, each `send_exchange_message` RPC call executes over PostgREST in its own PostgreSQL transaction, and `send_exchange_message` acquires `FOR UPDATE` on the parent `conversations` row (`20261221120000` line `192`), serializing concurrent messages on the same conversation across distinct transactions so `pg_catalog.now()` normally advances between messages.
  - Because `public.messages` lacks a monotonic sequence column (e.g., `BIGINT GENERATED ALWAYS AS IDENTITY`) and `send_exchange_message` uses `pg_catalog.now()` instead of `pg_catalog.clock_timestamp()`, any two messages that ever share an identical microsecond `created_at` (e.g., single-transaction SQL suites) tie-break by random UUIDv4 (`id ASC`), not chronological send order.
  - Since this does not reflect a broken RPC contract and the test's single-transaction assumption is what triggers the 50% flake, a schema/RPC migration is **not** required to resolve the Phase 1 regression failure (though adding a monotonic sequence or `clock_timestamp()` could be considered in a separate future hardening ticket if intra-transaction/sub-microsecond message ordering is ever required).

---

## 6. Recommended Minimal Correction (Pending Owner Approval)

Apply the **smallest deterministic test correction** in [verify_day3_conversations_and_chat.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_day3_conversations_and_chat.sql#L331-L337) only, leaving all migrations (`1–33`) and RPCs untouched and preserving every security, masking, and ordering check:

Replace lines `332–337`:
```sql
    IF jsonb_array_length(v_payload->'messages') <> 2
       OR (v_payload->'messages'->0->>'body_text') IS NOT NULL
       OR (v_payload->'messages'->0->>'is_deleted')::boolean IS NOT TRUE
       OR (v_payload->'messages'->1->>'body_text') <> 'Confirming 4pm' THEN
        RAISE EXCEPTION 'Moderator dispute detail message evidence mismatch: %', v_payload->'messages';
    END IF;
```
with deterministic ID-scoped evidence checks **plus** explicit verification of the RPC's `(created_at ASC, id ASC)` tie-breaker order:
```sql
    IF jsonb_array_length(v_payload->'messages') <> 2
       OR NOT EXISTS (
           SELECT 1
           FROM jsonb_array_elements(v_payload->'messages') AS elem
           WHERE (elem->>'id')::uuid = v_msg_id
             AND (elem->>'body_text') IS NULL
             AND (elem->>'is_deleted')::boolean IS TRUE
       )
       OR NOT EXISTS (
           SELECT 1
           FROM jsonb_array_elements(v_payload->'messages') AS elem
           WHERE (elem->>'id')::uuid = v_msg_id_2
             AND (elem->>'body_text') = 'Confirming 4pm'
             AND (elem->>'is_deleted')::boolean IS FALSE
       )
       OR (v_payload->'messages'->0->>'id')::uuid <> CASE
           WHEN v_msg_id < v_msg_id_2 THEN v_msg_id
           ELSE v_msg_id_2
       END
       OR (v_payload->'messages'->1->>'id')::uuid <> CASE
           WHEN v_msg_id < v_msg_id_2 THEN v_msg_id_2
           ELSE v_msg_id
       END THEN
        RAISE EXCEPTION 'Moderator dispute detail message evidence mismatch: %', v_payload->'messages';
    END IF;
```

**Why this option:**
- Keeps both messages created via `public.send_exchange_message(...)` (full RPC + trigger + notification coverage).
- Does not weaken or bypass `private._messages_before_update_guard()` (which prohibits `UPDATE public.messages SET created_at = ...`).
- Still verifies exact message count (`2`), deleted-message masking (`body_text IS NULL`, `is_deleted = true`), intact non-deleted evidence (`'Confirming 4pm'`), and exact RPC `(created_at ASC, id ASC)` ordering determinism regardless of random UUIDv4 draw.
- Zero changes to accepted Day 3 migrations or Migration #33.

---

## 7. Verification Plan (After Owner Approval)

1. Apply the approved minimal edit to [verify_day3_conversations_and_chat.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_day3_conversations_and_chat.sql).
2. Spin up a fresh disposable isolated `PostgreSQL 17.12` (`public.ecr.aws/supabase/postgres:17.12.0.002`) + `GoTrue v2.199.0` stack on an `--internal` Docker network (`0` host ports), replay all `33 / 33` migrations, and run:
   - `verify_day3_conversations_and_chat.sql` for `20` consecutive runs (covering both `v_msg_id < v_msg_id_2` and `v_msg_id_2 < v_msg_id` outcomes) -> expect `20 / 20 PASS` (`exit 0`).
   - Full regression sweep of all `24 / 24` `.sql` suites (`supabase/tests/*.sql`) -> expect `24 / 24 PASS`.
3. Clean up all disposable Docker containers/network and confirm `supabase_db_local_exchange` (`29` migrations), `postgresql-x64-18`, and Cloud (`odfnltinkpjwsafvjbon`) remain untouched.
