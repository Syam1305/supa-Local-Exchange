# LocalExchange — Stage 4.45 Batch 3A: Cloud-Staging Reliability & Idempotency Preflight

**Date:** 2026-12-11  
**Workspace:** `C:\Projects\LocalExchange`  
**Cloud Project Ref:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · labeled `production` in Supabase, targeted by `APP_ENV=staging`)  
**Previous Milestone:** Stage 4.45 Batch 2 (2A + 2B + 2C) — **PASS** (`120/120` Flutter tests, `flutter analyze` exit `0`)  
**Scope:** Strictly read-only preflight audit. Zero Cloud writes, zero new intents, zero source/test modifications, zero Git or `supabase/config.toml` changes.

---

## 1. Executive Summary

- **Preflight Finding:** Live Cloud database `odfnltinkpjwsafvjbon` currently holds **zero** eligible, non-terminal, allocation-free liquidity intents (`intents_cnt = 2`: one `'cancelled'` and one `'completed'`, both linked to historical completed allocation `846bb90c`).
- **HTTP Interception:** Purely local HTTP interception (both offline simulated dropped-200 tests and a gated live drop-after-commit wrapper) is **feasible inside `test/` without modifying any production `lib/` code**, because `SupabaseClient` / `Supabase.initialize` natively accepts an injectable `http.Client? httpClient` (`supabase_flutter ^2.18.3`).
- **Recommendation:** **DO NOT PROCEED** against existing Cloud data (zero safe existing candidates); **PROCEED WITH CONDITIONS** only if split cleanly into (1) **local `http.Client` dropped-response replay verification in `test/`** (zero Cloud writes, `SAFE`), and (2) **live Cloud replay ONLY upon explicit user approval** to create and cleanly cancel a dedicated throwaway test intent on `odfnltinkpjwsafvjbon`.

---

## 2. Cloud Environment & Workspace Verification

| Verification Item | Observed Value | Status |
|---|---|---|
| Workspace Path | `C:\Projects\LocalExchange` (`exists = True`) | **PASS** |
| `env.cloud.local.json` Profile | `APP_ENV = staging`, `APP_NAME = LocalExchange`, `SUPABASE_HOST = odfnltinkpjwsafvjbon.supabase.co`, `HasAnonKey = True` *(no keys/secrets printed)* | **PASS** |
| Production-Link Risk | Supabase CLI target environment is `production`; every Cloud write is treated as production-impacting | **ACKNOWLEDGED** |
| Git `HEAD` | `4874f3c4e004257d938a66eba182c94e96ad567a` | **PASS** |
| `git diff --check` | Exit code `0` | **PASS** |
| `supabase/config.toml` SHA-256 | `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A` | **PASS** |
| Cloud PostgreSQL Version | `PostgreSQL 17.12` | **PASS** |
| Migration Counts | Local `.sql` files: `24` / Cloud `schema_migrations`: `24` (`latest = 20261210160000`) | **PASS** |
| Cloud Accounts & Roles | `auth_cnt = 2`, `pu_cnt = 2` (`2` active `'user'`, `mod_cnt = 0`) | **PASS** |
| Cloud Domain Baseline | `intents_cnt = 2`, `mr_cnt = 1`, `alloc_cnt = 1`, `sess_cnt = 1`, `disp_cnt = 0`, `idem_cnt = 13` | **PASS** |

---

## 3. Idempotency Implementation Findings

### Backend (`20261210160000_stage_4_42_idempotency_retention_and_sha256.sql`)
- **SHA-256 Canonical Hashing:** `_idempotency_request_hash(pg_catalog.jsonb_build_array(...))` encodes UTF-8 canonical JSONB via built-in `pg_catalog.sha256` into 64-char hex. Preserves SQL `NULL`, empty strings, normalized text, numeric values, UTC timestamps, and booleans (`all 13` live Cloud `idempotency_keys` rows have `min_hash_len = max_hash_len = 64` and `all_ttl_valid = true`).
- **Transaction Serialization:** `_idempotency_prepare` acquires `pg_advisory_xact_lock(hashtextextended(user_id || ':' || operation_name || ':' || idempotency_key, 0))` and locks any matching `idempotency_keys` row `FOR UPDATE` before checking expiry and hash equality.
- **Same-Key / Same-Payload Replay:** Returns stored `response_payload` cleanly when `status = 'completed'` and `expires_at > now()`, skipping all state mutations, version bumps, status history rows, and audit logs.
- **Same-Key / Different-Payload Rejection:** Raises `IDEMPOTENCY_CONFLICT` (`ERRCODE = '23505'`) without modifying domain tables.
- **Expiry & Cleanup:** Requests past 24h (`expires_at <= now()`) never replay; terminal expired rows are deleted under lock in `_idempotency_prepare` and hourly in batches of `5000` (`FOR UPDATE OF ik SKIP LOCKED`) via `cleanup_expired_idempotency_keys(5000)` (`pg_cron` job #2).

### Client (`lib/core/network/idempotency_key_manager.dart`, `intents_provider.dart`, `matches_provider.dart`)
- **In-Session Retry Behavior:** `IdempotencyKeyManager` generates UUIDv4 keys (`defaultKeyTtl = 23 hours <= 24h server window`), hashes request signatures with non-reversible 64-bit two-lane digest `_digestSignature`, keeps the key across `NetworkException`, `TimeoutException`, and `UnexpectedAppException`, and clears it on `completeSuccess` or definitive `ValidationException` / `AuthFailureException` / `ConfigurationException` and on sign-out / disposal.
- **Process Restart Limitation (`IDM-01`):** `_activeKeys` is in-memory only. OS process termination drops pending keys cleanly on retry.

---

## 4. Safe Test Candidate Assessment

Live Cloud inspection of `public.liquidity_intents` returned all `2` existing rows (`0` active/paused/draft candidates):

| Intent Prefix | Owner Public ID | Direction | Requested / Reserved / Completed / Remaining (paise) | Status | Version | Linked Allocations | Safely Cancellable? | Replay Target Verdict |
|---|---|---|---|---|---|---|---|---|
| `d2270723` | `LEX-MFD6BB` | `cash -> upi` | `20000` / `0` / `10000` / `10000` | `cancelled` | `5` | `1` (`846bb90c`) | No (already terminal `'cancelled'`) | **Ineligible / Unsafe** — terminal and linked to historical completed allocation `846bb90c` |
| `9f381781` | `LEX-RJM9SD` | `upi -> cash` | `10000` / `0` / `10000` / `0` | `completed` | `6` | `1` (`846bb90c`) | No (terminal `'completed'`) | **Ineligible / Unsafe** — terminal and linked to historical completed allocation `846bb90c` |

**Conclusion:** **Zero** existing eligible intents can be used without creating new data or touching prohibited historical records (`846bb90c`). No other user has active workflows today (`2` test accounts total).

---

## 5. Proposed Replay Test Procedure (Contingency Design)

### Plan A — Same Idempotency Key + Same Payload (Dropped-Response Retry)
1. **Target Prerequisite:** Run ONLY locally against a simulated PostgREST HTTP transport, OR (if explicitly approved by user) create one temporary `₹100` intent (`p_status = 'active'`) using test account `LEX-MFD6BB`, OR use its initial creation / pause step cleanly.
2. **Request #1 (Dropped Response):** `DropAfterCommitHttpClient` forwards the real `POST /rest/v1/rpc/...` with client UUID `K1`, waits for HTTP `200 OK` (server commits & writes `idempotency_keys`), then throws `SocketException('Simulated drop after commit')` before `PostgrestClient` parses the response.
3. **Verify Client State:** Confirm `IdempotencyKeyManager` still holds `K1` and UI surfaces `NetworkException`.
4. **Request #2 (Retry with `K1` + identical parameters):** Clear simulated drop, retry the exact same action cleanly through `IntentsNotifier` (`pause` / `update` / `create`).
5. **Assertions:** Client sends the exact same `K1` header/param; server returns identical payload; intent `version`, `audit_logs` count, `intent_status_history` count, and `idempotency_keys` row count do **not** increment on retry.
6. **Cleanup:** Cancel the temporary test intent via normal `cancel_my_liquidity_intent` RPC (if run against Cloud).

### Plan B — Same Idempotency Key + Different Payload (Conflict Rejection)
1. **Reuse `K1` with Mutated Parameters:** Invoke the same operation name with the same UUID `K1` and changed amount/notes/pause flag within 24h.
2. **Assertions:** Server rejects with `ERRCODE 23505` (`IDEMPOTENCY_CONFLICT`); repository maps to `ValidationException(code: 'idempotency_conflict')`; intent `version`, balances, and `idempotency_keys.response_payload` remain unmodified.

### Plan C — Client Retry Key Lifecycle
1. **In-Session Retry:** Verified via Plan A HTTP drop wrapper (`K1` retained after `SocketException` / `TimeoutException`, cleared upon `200 OK` `completeSuccess`, cleared upon `ValidationException` / `AuthFailureException` / sign-out).
2. **Process Restart Behavior:** Documented architectural limitation (`IDM-01`): key clears across OS kill; persistent storage is out of scope and intentionally excluded.

---

## 6. HTTP Interception Feasibility

- **Mechanism Confirmed:** In `supabase_flutter ^2.18.3` (`supabase.dart:87`, `supabase_client.dart:131`), both `Supabase.initialize(..., httpClient: customClient)` and `SupabaseClient(url, anonKey, httpClient: customClient)` route PostgREST/RPC traffic through the injected `http.Client`.
- **100% Test-Only Injection (Zero `lib/` Production Hooks Needed):**
  - `lib/services/supabase_bootstrap.dart:117` exposes `supabaseBootstrapProvider`.
  - A test under `test/` can override `supabaseBootstrapProvider` with `SupabaseBootstrapResult(status: SupabaseBootstrapStatus.initialized, client: SupabaseClient(..., httpClient: DropAfterCommitHttpClient(...)))`, hitting real `SupabaseIntentRepository` and `SupabaseMatchingRepository` PostgREST JSON serialization/error parsing end-to-end without touching `lib/`.
  - **Local Mode (`SAFE`):** Back `httpClient` with `http/testing.dart` `MockClient` to replay real PostgREST HTTP `200`, simulated post-commit `SocketException` drops, `23505 IDEMPOTENCY_CONFLICT` JSON bodies, and `PGRST301` responses completely offline.
  - **Cloud Mode (`SAFE WITH EXPLICIT APPROVAL`):** Back `httpClient` with a `DelegatingHttpClient` forwarding to Cloud and throwing after commit on request #1 — ONLY if explicit approval is granted to create and cancel a throwaway intent on `odfnltinkpjwsafvjbon`.

---

## 7. Safety & Risk Classification Matrix

| Test Candidate / Mode | Classification | Rationale & Side Effects |
|---|---|---|
| **Local `http.Client` dropped-response replay & conflict (`test/` offline `MockClient`)** | **SAFE** | Exercises full `SupabaseClient` + `PostgrestClient` + repositories + notifiers + `IdempotencyKeyManager` with zero Cloud writes, zero prod risk, and zero `lib/` test hooks. |
| **Live Cloud Plan A (Same key + payload replay) on a newly created temporary intent** | **SAFE WITH EXPLICIT APPROVAL** | Technical risk is low (`₹100` test intent, isolated user), **but** Cloud project `odfnltinkpjwsafvjbon` is production-linked (`intents_cnt = 2` -> `3`, permanent audit/idempotency/cancelled-intent records remain, cannot be rolled back without DBA SQL). |
| **Live Cloud Plan B (Same key + different payload conflict) on a newly created temporary intent** | **SAFE WITH EXPLICIT APPROVAL** | Same prerequisite as Plan A; rejection itself causes zero extra domain writes (`ERRCODE 23505`), but setup writes permanent intent/audit rows. |
| **Live Cloud retry on existing intents (`d2270723` / `9f381781`)** | **UNSAFE** | Both existing intents are terminal (`cancelled` / `completed`) and linked to historical completed allocation `846bb90c`; mutating or reusing them violates test isolation rules and fails `INTENT_IMMUTABLE`. |
| **Live Cloud `open_exchange_dispute` replay** | **UNSAFE / BLOCKED** | Leaves a permanently frozen `disputed` allocation on Cloud because `mod_cnt = 0` prevents `resolve_exchange_dispute`. |
| **Live client retry key persistence across OS process kill** | **NOT FEASIBLE** | In-memory `IdempotencyKeyManager` design clears on process death; adding persistent storage requires architectural change outside Batch 3A. |

---

## 8. Explicit Blockers & Limitations

1. **Zero Eligible Pre-Existing Cloud Intents:** `d2270723` (`cancelled`) and `9f381781` (`completed`) are both terminal and bound to historical allocation `846bb90c`.
2. **Production-Linked Cloud Environment (`odfnltinkpjwsafvjbon`):** Even `APP_ENV=staging` builds write directly to this project; permanent `liquidity_intents`, `intent_status_history`, `audit_logs`, and `idempotency_keys` rows persist (`cleanup_expired_idempotency_keys` only prunes expired idempotency rows after 24h).
3. **Moderator Account Absence (`mod_cnt = 0`):** Dispute replay/resolution testing on Cloud remains blocked.

---

## 9. Workspace Preservation Verification

- **Git `HEAD`:** `4874f3c4e004257d938a66eba182c94e96ad567a` (unchanged)
- **`supabase/config.toml` SHA-256:** `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A` (unchanged)
- **`git diff --check`:** exited `0`
- **Local / Cloud Migrations:** `24` / `24` (unchanged)
- **Cloud Database / Auth / Roles:** Read-only queries only; zero writes performed.

---

## 10. Recommendation

**Recommendation:** **DO NOT PROCEED** with live Cloud mutation against existing records (stop rather than touch `d2270723`, `9f381781`, or `846bb90c`); **PROCEED WITH CONDITIONS** as follows:
1. **Approve Local HTTP Replay Verification (`SAFE`, Immediate):** Add a `test/`-only `MockClient` + `SupabaseClient(httpClient: ...)` dropped-HTTP-200 & `IDEMPOTENCY_CONFLICT` integration test suite verifying `SupabaseIntentRepository` + `SupabaseMatchingRepository` + notifiers end-to-end with zero Cloud impact.
2. **Optional Live Cloud Verification (Only with Explicit Approval):** Only run live Cloud Plan A & Plan B if you explicitly approve creating one fresh temporary `₹100` intent on `LEX-MFD6BB`, accepting the permanent cancelled intent + audit log trail on `odfnltinkpjwsafvjbon`. Otherwise, stop live Cloud idempotency mutation here (all 12 RPCs' SHA-256 hashing & replay semantics are already verified in local PostgreSQL concurrency/regression suites and observed working on Cloud via Stage 4.44.1's `13` SHA-256 rows and offline->online retry).
