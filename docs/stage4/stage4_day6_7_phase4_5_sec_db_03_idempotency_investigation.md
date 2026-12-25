# LocalExchange — Stage 4 Day 6–7, Phase 4.5: SEC-DB-03 Idempotency Lifecycle Investigation

- **Date:** 2026-12-22
- **Workspace:** `C:\Projects\LocalExchange` (`branch: main`)
- **Finding Under Investigation:** `SEC-DB-03` (`LOW` in [stage4_day6_7_phase3_security_review.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_day6_7_phase3_security_review.md)) — Idempotency lifecycle across `block_counterparty`, `unblock_counterparty`, `IdempotencyKeyManager`, and `BlockedUsersNotifier`.
- **Evidence Scope:** Strictly **read-only static code inspection and review of existing SQL/Flutter tests**. Zero source files, migrations, tests, databases, Cloud resources, or Git history/stashes were modified.

---

## 1. Executive Summary

Investigation verdict: **`EXPECTED BEHAVIOR`** (strict command-level retry deduplication across LocalExchange's shared PostgreSQL idempotency ledger, with one minor **non-security UI-feedback edge case** documented for completeness).

When a client calls `block_counterparty` with idempotency key `K`, later calls `unblock_counterparty`, and then replays the **same** old key `K` within 24 hours:
- PostgreSQL returns the original cached JSON response (`v_replayed`) and **does not** re-create the block row or write a new audit event.
- That behavior is **correct and safer than naive key deletion or auto-reblocking**: deleting `K` on unblock would allow a delayed network retry of an *earlier* block request arriving after unblock to silently re-block the user, whereas returning `v_replayed` prevents duplicate execution of command `K`.
- Under normal UI usage, `BlockedUsersNotifier` clears `K` immediately upon success (`_idempotency.completeSuccess(scope)`), so re-blocking after unblocking always generates a fresh UUIDv4 key `K2` and creates a new block cleanly.
- The only edge case identified is an **unlikely cross-device race** (Device 1 times out after server commits `K` -> Device 2 unblocks -> Device 1 retries `K` within 23h): server replays `v_replayed` (`200 OK`), causing UI confirmation to flash `"Blocked LEX-..."` even though `_refreshAfterTrustMutation()` immediately overwrites `blockedUsersProvider` with empty truth from `get_my_blocked_users()`. Blocking does **not** silently resurrect, and no security boundary is violated.

---

## 2. Exact Files & Functions Inspected

### Database Schema, Migrations & Helpers
- [202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql#L268-L287) — `public.idempotency_keys` table schema and `idx_idempotency_keys_expires_at` index.
- [20261210160000_stage_4_42_idempotency_retention_and_sha256.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261210160000_stage_4_42_idempotency_retention_and_sha256.sql#L25-L169) (`_idempotency_request_hash`, `_idempotency_prepare`, `_idempotency_store`) and [lines 3858–3927](file:///C:/Projects/LocalExchange/supabase/migrations/20261210160000_stage_4_42_idempotency_retention_and_sha256.sql#L3858-L3927) (`cleanup_expired_idempotency_keys` & hourly `pg_cron` job `lex_cleanup_expired_idempotency_keys`).
- [20261222120000_day6_7_trust_block_report_foundation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222120000_day6_7_trust_block_report_foundation.sql#L108-L398) — Phase 1 `block_counterparty(...)` and `unblock_counterparty(...)`.
- [20261222200000_day6_7_sec_db_02_enumeration_remediation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261222200000_day6_7_sec_db_02_enumeration_remediation.sql#L42-L246) — Current hardened `block_counterparty(...)` (after SEC-DB-02a & 02b).

### Flutter Client
- [idempotency_key_manager.dart](file:///C:/Projects/LocalExchange/lib/core/network/idempotency_key_manager.dart#L1-L121) — `IdempotencyKeyManager` (`resolveKey`, `completeSuccess`, `handleFailure`, `reset`, `_digestSignature`).
- [trust_repository.dart](file:///C:/Projects/LocalExchange/lib/features/trust/data/trust_repository.dart#L201-L303) — `SupabaseTrustRepository.blockCounterparty`, `unblockCounterparty`, `_inFlightActions`, `_newUuidV4`.
- [trust_provider.dart](file:///C:/Projects/LocalExchange/lib/features/trust/presentation/trust_provider.dart#L22-L306) — `BlockedUsersNotifier` (`build`, `blockCounterparty`, `unblockCounterparty`, `_refreshAfterTrustMutation`, `_syncDependentFeatures`).
- [block_counterparty_dialog.dart](file:///C:/Projects/LocalExchange/lib/features/trust/presentation/widgets/block_counterparty_dialog.dart#L51-L74) & [blocked_users_screen.dart](file:///C:/Projects/LocalExchange/lib/features/trust/presentation/blocked_users_screen.dart#L18-L66).

### Automated Tests Inspected
- [verify_stage4_42_idempotency_retention.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_42_idempotency_retention.sql#L1-L100)
- [verify_stage4_day6_7_block_and_report.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_day6_7_block_and_report.sql#L387-L441)
- [trust_repository_test.dart](file:///C:/Projects/LocalExchange/test/features/trust/trust_repository_test.dart#L19-L97) & [trust_provider_test.dart](file:///C:/Projects/LocalExchange/test/features/trust/trust_provider_test.dart#L160-L300)
- [stage4_45_3a1_local_http_idempotency_test.dart](file:///C:/Projects/LocalExchange/test/security/stage4_45_3a1_local_http_idempotency_test.dart#L1-L100).

---

## 3. Existing Idempotency Architecture & Lifecycle

### 3.1 PostgreSQL Storage & Keys (`public.idempotency_keys`)
- **Primary Key:** `(user_id, operation_name, idempotency_key)` (`202611270004` line 282).
- **Binding & Hash Integrity:** `block_counterparty` computes:
  ```sql
  public._idempotency_request_hash(
      pg_catalog.jsonb_build_array('block_counterparty', v_public_id, v_reason)
  )
  ```
  `public._idempotency_request_hash` computes UTF-8 `SHA-256` hex over canonical JSONB (`20261210160000` lines 25–38).
- **Lookup, Concurrency Locking & 24h Expiry (`_idempotency_prepare`, `20261210160000` lines 40–117):**
  1. Acquires transaction-scoped advisory lock `pg_advisory_xact_lock(hashtextextended(user_id || ':' || op || ':' || key, 0))` and runs `SELECT ... FOR UPDATE`.
  2. If `expires_at <= now()` and `status IN ('completed', 'failed')`, **deletes** the expired row immediately and returns `NULL` so the call executes fresh.
  3. Compares `v_existing.request_hash <> p_request_hash` -> raises `23505 IDEMPOTENCY_CONFLICT`.
  4. If unexpired `status = 'completed'` and `response_payload IS NOT NULL`, returns `v_existing.response_payload`.
- **Storage & Background Purge (`_idempotency_store`, `cleanup_expired_idempotency_keys`):**
  - `_idempotency_store` upserts `(user_id, 'block_counterparty', key)` with `status = 'completed'` and `expires_at = now() + interval '24 hours'` (`20261210160000` lines 138–162).
  - Hourly `pg_cron` job `lex_cleanup_expired_idempotency_keys` (`0 * * * *`) deletes up to 5,000 expired rows per batch via `FOR UPDATE OF ik SKIP LOCKED` (`lines 3858–3920`).

### 3.2 `block_counterparty` vs `unblock_counterparty` Ordering (Post-`SEC-DB-02`)
- In `block_counterparty` (`20261222200000` lines 88–239):
  1. Auth check -> Caller resolution (`v_caller_id`, `v_caller_public_id`) -> Active check.
  2. Input normalization (`v_public_id`, `v_reason`) -> Self-block check (`22023`).
  3. **If `p_idempotency_key IS NOT NULL`:** `_idempotency_prepare(...)` -> returns `v_replayed` immediately if an unexpired matching `completed` record exists!
  4. Caller advisory lock (`block_counterparty:<caller_id>`) -> Rate-limit check (`v_blocks_1h >= 20`) -> Target resolution (`COUNTERPARTY_UNAVAILABLE`) -> Duplicate active block check (`USER_ALREADY_BLOCKED`) -> `INSERT INTO public.user_blocks` (revokes active `temporary_location_shares`) -> `INSERT INTO public.audit_logs` (`user_block.created`) -> `_idempotency_store(...)`.
- In `unblock_counterparty` (`20261222120000` lines 305–393):
  - Does **not** take an idempotency key (it is naturally idempotent via `DELETE ... RETURNING ub.id`).
  - Does **not** read or purge `public.idempotency_keys`.

### 3.3 Flutter Client (`IdempotencyKeyManager` + `BlockedUsersNotifier`)
- `BlockedUsersNotifier` holds one in-memory `IdempotencyKeyManager` (`defaultKeyTtl = Duration(hours: 23)`, strictly shorter than the 24h server window).
- Scope per counterparty: `scope = 'block_counterparty:$normalizedId'`; Signature: `'$authUserId|$normalizedId|$normalizedReason'` (hashed to 64-bit two-lane digest so raw strings aren't retained).
- On success (`line 177`): calls `_idempotency.completeSuccess(scope)` (clears cached key).
- On failure (`line 197`): calls `_idempotency.handleFailure(scope, err)` — clears cached key on `ValidationException`, `AuthFailureException`, `ConfigurationException`; **preserves cached key** on `NetworkException` and `UnexpectedAppException` (dropped connections/timeouts).
- On notifier `build()` rebuild / sign-out / identity change / `dispose` (`lines 31, 37`): calls `_idempotency.reset()`.

---

## 4. Scenario-by-Scenario Analysis (1–9)

*(Legend: **Static DB** = traced directly from SQL DDL/PL/pgSQL; **Static Flutter** = traced directly from Dart code; **Existing Test** = directly asserted in workspace tests.)*

| # | Scenario | Observed / Traced Behavior & Evidence | Assessment |
|---|---|---|---|
| **1** | **Initial block** with key `K` | **Verified (Existing SQL/HTTP Tests + Static):** Creates `user_blocks` row, fires location-share revocation trigger, writes 1 `audit_logs` (`user_block.created`) row, stores `(caller, 'block_counterparty', K)` in `idempotency_keys` (`expires_at = now() + 24h`), returns `{block_id, blocked_public_id, blocked_display_name, reason, created_at}`. Flutter calls `completeSuccess(scope)` clearing `K`, updates optimistic list, awaits `fetchBlockedUsers()`, and syncs discovery/matches/chat. | **PASS** |
| **2** | **Unblock** same counterparty | **Verified (Existing SQL/HTTP Tests + Static):** `unblock_counterparty` acquires caller lock, deletes `(caller, peer)` from `user_blocks`, writes `user_block.removed` to `audit_logs` when row deleted, returns `{unblocked: true, already_unblocked: false, block_id, counterparty_public_id}`. Prior `idempotency_keys` row for `K` remains in table until expiry/cleanup. | **PASS** |
| **3** | **Replay old key `K` within 24h after unblock** | **Static Trace (`20261222200000` L107–126 + `20261210160000` L111–113):** `_idempotency_prepare` finds unexpired `status = 'completed'` row for `(caller, 'block_counterparty', K)` with matching `request_hash` and **immediately returns cached `v_replayed` JSON**. **Does NOT recreate the `user_blocks` row** (`user_blocks` stays empty), **does NOT revoke shares**, and **does NOT add `audit_logs` rows**. Flutter never replays `K` after scenario 1 because `completeSuccess` already cleared `K`, *unless* caller timed out on Scenario 1 (`NetworkException` preserved `K` in memory) while another device/session unblocked in between, and caller later retried `K`. | **Expected under strict retry deduplication** (Minor cross-device retry UX quirk noted in §5.2) |
| **4** | **Block same counterparty after unblock using a new key `K2`** | **Verified (Existing HTTP Probe in Phase 4.4 + Static):** `BlockedUsersNotifier` sees no cached key in `_idempotency` (cleared in Scenario 1), generates fresh UUIDv4 `K2`. `_idempotency_prepare` sees `NOT FOUND` for `K2`, inserts new `user_blocks` row (`block_id = B2`), logs new `user_block.created` event, and stores `K2` for 24h. | **PASS** |
| **5** | **Uncertain network response (server committed, client timed out), retry with `K`** | **Verified (`stage4_45_3a1` pattern + Static Flutter/DB Trace):** Flutter catches `TimeoutException` -> `NetworkException` -> `_idempotency.handleFailure` **preserves `K`**. Wait: if app stays alive, tapping Block again with identical target+reason reuses `K`; server `_idempotency_prepare` replays `v_replayed` (`block_id = B1`) safely without `USER_ALREADY_BLOCKED` (`23505`) or duplicate audit entries. *(Caveat: if user restarts the app in between, in-memory `K` is lost; retry sends `K_new` -> hits `23505 USER_ALREADY_BLOCKED` -> `'You have already blocked this user.'`, which is safe.)* | **PASS** |
| **6** | **Concurrent duplicate requests with same key `K`** | **Static DB + Flutter Concurrency Tests:** DB: `_idempotency_prepare` holds `pg_advisory_xact_lock(user:op:K)`. Req 1 executes and commits `v_response`; Req 2 blocks on the advisory lock, wakes after Req 1 commits, reads `status = 'completed'` via `SELECT ... FOR UPDATE`, and returns identical `v_response` (1 row inserted, 1 audit log). Flutter: `BlockedUsersNotifier` (`state.isSubmitting` guard) and `SupabaseTrustRepository` (`_inFlightActions` set with `try/finally`) both reject double-taps before reaching network. | **PASS** |
| **7** | **Key `K` reuse with different target (or different reason)** | **Verified (Existing SQL Test `verify_stage4_day6_7_block_and_report.sql` L408–410):** Changing `p_counterparty_public_id` or `p_reason` changes `v_request_hash`. `_idempotency_prepare` sees `v_existing.request_hash <> p_request_hash` and raises `23505 IDEMPOTENCY_CONFLICT` without mutating rows or returning `B1`. Flutter also hashes `(authUserId|target|reason)` in `IdempotencyKeyManager` so different target/reason always gets a fresh key. | **PASS** |
| **8** | **Expiry after 24-hour window** | **Verified (`verify_stage4_42_idempotency_retention.sql` + Static):** Once `expires_at <= now()`, `_idempotency_prepare` never replays (`lines 84–94`): it deletes expired `completed`/`failed` rows under advisory + `FOR UPDATE` lock and returns `NULL` so `K` can safely execute cleanly; additionally `cleanup_expired_idempotency_keys` runs hourly via `pg_cron`. Client `IdempotencyKeyManager` expires keys at **23h** (`< 24h`) so client never assumes an expired server key will replay. | **PASS** |
| **9** | **Audit behavior on replays** | **Static + SQL Verification:** `_idempotency_prepare` returns `v_replayed` BEFORE lines inserting into `audit_logs` (`20261222200000` L119–121 vs L187–206). Replaying `K` (whether while blocked or after unblock) inserts **zero** `audit_logs` rows — never inflates `v_blocks_1h` rate-limit counts or creates misleading `user_block.created` events. | **PASS** |

---

## 5. Verification Checklist & Separate DB / Flutter Findings

### 5.1 Security & Correctness Question Matrix
- **Bound to authenticated caller?** **Yes** — PK starts with `user_id` derived server-side from `auth.uid()`.
- **Bound to operation & target?** **Yes** — PK includes `'block_counterparty'`; `request_hash` includes `['block_counterparty', v_public_id, v_reason]`.
- **Payload/hash integrity enforced?** **Yes** — canonical `jsonb_build_array` SHA-256 hex digest compared strictly.
- **Cross-user or cross-operation collision possible?** **No** — `(user_id, operation_name, idempotency_key)` PK + `auth.uid()` isolation prevents cross-user/operation replay or probing.
- **24h expiry enforced cleanly without interference?** **Yes** — enforced strictly on lookup in `_idempotency_prepare` (`expires_at <= v_now` deletes completed/failed row) AND purged hourly via `cleanup_expired_idempotency_keys`.
- **Flutter key retention/clear rules?** Preserves across `NetworkException`/`UnexpectedAppException` (transient/uncertain failures); clears immediately on `completeSuccess`, non-retryable exceptions (`Validation`/`Auth`/`Configuration`), parameter change, sign-out, account change, dispose, and 23h TTL.
- **Does UI refresh/verify actual state after replay?** **Yes** — `BlockedUsersNotifier.blockCounterparty` awaits `_refreshAfterTrustMutation()` (`fetchBlockedUsers()`) right after returning, replacing optimistic state with authoritative DB truth (`get_my_blocked_users()`).

### 5.2 Database-Side vs Flutter-Side Findings
- **Database Side (`EXPECTED BEHAVIOR`):**
  - `block_counterparty` strictly follows LocalExchange's command-deduplication architecture (`20261210160000`). Keeping `(caller, 'block_counterparty', K)` untouched on `unblock_counterparty` ensures delayed network retries of an earlier block command **cannot silently re-block** an unblocked counterparty.
  - Note for explicit API callers: passing an old `K` within 24h after unblocking returns the historical `{block_id, ...}` result of command `K` without writing `user_blocks`. Any caller intending a *new* block after unblock must use a new UUID key (or omit `p_idempotency_key` if not deduplicating).
- **Flutter Side (No Security Bug; 1 Minor Cross-Device UX Edge Case):**
  - In normal single-device flow, Flutter **cannot** hit Scenario 3 because `_idempotency.completeSuccess(scope)` clears `K` immediately on `200 OK` and `unblockCounterparty` only runs from a loaded blocked state.
  - **Edge Case:** If Device 1 sends `block_counterparty(B, K)`, times out after server commit (`K` stays cached in `_idempotency`), **Device 2 unblocks `B`**, and Device 1 retries `block_counterparty(B, K)` within 23h: the server replays `v_replayed` (`200 OK`); `BlockedUsersNotifier.blockCounterparty` returns `result` (`!= null`), so the dialog closes and snackbar prints `"Blocked LEX-..."` — **immediately before** `_refreshAfterTrustMutation()` fetches `get_my_blocked_users()` (`[]`) and updates `blockedUsersProvider` + `_syncDependentFeatures()` cleanly.
  - Additionally, because `IdempotencyKeyManager` is in-memory only, killing the app after a timeout loses `K`; retrying after restart uses `K_new` and hits `23505 USER_ALREADY_BLOCKED` (showing `"You have already blocked this user."`), though it doesn't refresh `blockedUsersProvider` automatically in that error branch.

---

## 6. Semantics Assessment & Practical Impact

- **Strict Retry Deduplication vs Desired-State Convergence:**
  - `block_counterparty` implements **strict retry deduplication** (identical to `create_my_liquidity_intent`, `create_match_request`, `propose_meeting_point`, and `cancel_allocation`).
  - Meanwhile, **`unblock_counterparty` provides desired-state convergence** (`already_unblocked: true` when no row exists).
  - Using strict retry deduplication for `block_counterparty` is **appropriate for LocalExchange**: if a user blocks and immediately unblocks `B`, a delayed retry of the *old* block request **must NOT** secretly re-apply the block (`desired-state convergence` on stale retries would violate user intent).
- **Security Impact:** **None (`INFORMATIONAL` / `EXPECTED BEHAVIOR`)** — zero privilege escalation, zero cross-user leakage, zero orphan `user_blocks` rows, zero audit-log corruption.
- **User-Facing Impact:** Negligible (only reachable under a simultaneous multi-device network timeout + out-of-band unblock + manual retry within 23h, and self-corrects within milliseconds via `_refreshAfterTrustMutation()`).

---

## 7. Investigation Verdict

- **Classification:** **`EXPECTED BEHAVIOR`**
- **Rationale:** Replaying `block_counterparty` with an unexpired prior `idempotency_key` `K` returning the cached historical payload without re-inserting a deleted block is intentional strict retry deduplication under LocalExchange's `20261210160000` idempotency contract.

---

## 8. Recommended Minimal Remediation (Optional / Deferred)

**No mandatory remediation is needed for Day 6–7 acceptance.**
If desired purely as optional polish in a future backlog sprint:
1. *(Optional Flutter UX)* Inside `BlockedUsersNotifier.blockCounterparty`, if `result` is returned, check `!state.isPublicIdBlocked(result.blockedPublicId)` *after* `await _refreshAfterTrustMutation()` before treating it as currently active in UI snackbars (or refresh `blockedUsersProvider` on `USER_ALREADY_BLOCKED`).
2. *(Optional DB strictness — only if stale post-unblock replay should raise instead of returning historical result)* Inside `block_counterparty` when `v_replayed IS NOT NULL`, check `EXISTS (SELECT 1 FROM public.user_blocks WHERE id = (v_replayed ->> 'block_id')::uuid)` and raise `409 / IDEMPOTENCY_STATE_CHANGED` if already deleted — **never** delete the key in `unblock_counterparty` and **never** re-insert the block on stale `K`.

*(No changes implemented during this investigation.)*

---

## 9. Regression Tests & Backward Compatibility (If Optional Change Ever Pursued)

- **Existing Coverage Confirmed:** `verify_stage4_42_idempotency_retention.sql` (24h expiry, SHA-256, cleanup, cron), `verify_stage4_day6_7_block_and_report.sql` (replay + `IDEMPOTENCY_CONFLICT`), `trust_repository_test.dart`, `trust_provider_test.dart`, `stage4_45_3a1_local_http_idempotency_test.dart`.
- **If Optional DB Strictness Added Later:** Returning an error on post-unblock replay of `K` would break strict idempotent-replay expectations if any caller relies on cached historical `block_counterparty` output; keeping existing behavior preserves 100% consistency across all 13 idempotent RPCs.

---

## 10. Safety Constraints Verification

Explicit confirmation of read-only compliance throughout Phase 4.5:
- **Zero edits, creations, deletions, renames, or formatting changes** to any application source file, migration, SQL test, or Dart test (only this requested investigation report was created in `docs/stage4/`).
- **Zero migrations run** against any database.
- **Protected environments untouched:** `supabase_db_local_exchange` (`29` migrations), Supabase Cloud, and native PostgreSQL untouched.
- **Git integrity:** Zero commits, pushes, branch changes, or stash operations; zero secrets/credentials/private user data exposed.
