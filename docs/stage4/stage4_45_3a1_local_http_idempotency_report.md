# LocalExchange — Stage 4.45 Batch 3A.1 Report
## Local HTTP Idempotency Replay Verification

**Date (UTC):** 2026-12-11
**Stage:** 4.45 — Batch 3A.1 (Local HTTP Interception & Replay Testing)
**Workspace:** `C:\Projects\LocalExchange`
**Git HEAD:** `4874f3c4e004257d938a66eba182c94e96ad567a` (unchanged)
**Verification Scope:** Strictly local offline HTTP simulation (`dart:io` loopback `HttpServer` + `SupabaseClient`). **Zero Supabase Cloud requests or database writes performed.**

---

## 1. Test Architecture & Interception Setup

No existing `package:http` dependency is declared in `pubspec.yaml` (`package:flutter_lints` enforces `depend_on_referenced_packages`), and no production code (`lib/`) or package dependencies were modified.

Instead, test-only HTTP interception lives exclusively in [stage4_45_3a1_local_http_idempotency_test.dart](file:///C:/Projects/LocalExchange/test/security/stage4_45_3a1_local_http_idempotency_test.dart):

- **Transport injection:** Real `SupabaseClient('http://127.0.0.1:<port>', <unsigned-test-jwt>)` injected via `supabaseBootstrapProvider.overrideWithValue(...)` with `_RealHttpOverrides` enabled inside `HttpOverrides.runWithHttpOverrides`.
- **Real client stack exercised:** `IntentsNotifier` -> `IdempotencyKeyManager` -> `SupabaseIntentRepository` -> `SupabaseClient` PostgREST JSON serializer/deserializer over real loopback TCP HTTP, plus `SupabaseMatchingRepository` over the same loopback HTTP server.
- **Offline PostgREST idempotency simulator (`_SimulatedPostgrestIdempotencyServer`):**
  - Captures every HTTP method, `/rest/v1/rpc/<rpc>` path, JSON payload, and `p_idempotency_key`.
  - Computes canonical sorted argument JSON excluding `p_idempotency_key` (preserving SQL `null` vs `''` vs integers vs booleans).
  - Applies **one** logical mutation per unique `(rpcName, p_idempotency_key)` and stores the HTTP 200 JSON payload in an in-memory ledger.
  - Replays the stored HTTP 200 payload on matching `(rpcName, p_idempotency_key, canonicalPayload)` without re-executing the mutation.
  - Rejects `(rpcName, p_idempotency_key)` reuse with changed payload using HTTP `409` + PostgreSQL code `23505` + `IDEMPOTENCY_CONFLICT` message matching [20261210160000_stage_4_42_idempotency_retention_and_sha256.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261210160000_stage_4_42_idempotency_retention_and_sha256.sql).
  - Simulates post-commit dropped HTTP 200 responses by executing and caching the mutation server-side first, then calling `detachSocket(writeHeaders: false)` + `socket.destroy()` before headers reach the client (`ClientException: Connection closed before full header was received`).

---

## 2. Scenario Results (Tests A–E)

| Scenario | Test Coverage & Exercised Components | Result | Observed Evidence |
|---|---|---|---|
| **Test A — Same key, same payload** | `SupabaseIntentRepository.updateIntent` (`update_my_liquidity_intent`) + `SupabaseMatchingRepository.createMatchRequest` (`create_match_request`) | **PASS** | 2 HTTP calls per RPC with identical `p_idempotency_key` and canonical payload; `logicalMutationCount == 2`, `replayHitCount == 2`; returned `version`, amounts, and timestamps identical. |
| **Test B — Dropped HTTP 200 response** | `IntentsNotifier.updateIntent` -> `IdempotencyKeyManager` -> `SupabaseIntentRepository` -> TCP drop after server commit -> manual retry | **PASS** | Request #1 committed (`logicalMutationCount == 1`, `version == 2`) then dropped TCP (`droppedResponseCount == 1`); client cleared `isSubmitting`, caught failure, and kept UUIDv4 key; Retry #2 reused identical `p_idempotency_key` and canonical payload, received cached HTTP 200 (`replayHitCount == 1`), and left `logicalMutationCount == 1`. |
| **Test C — Same key, different payload** | `SupabaseIntentRepository.createIntent` (`requestedAmountPaise: 400000` vs `850000`) & `SupabaseMatchingRepository.createMatchRequest` (`150000` vs `250000`) | **PASS** | Reusing explicit key with modified payload triggered HTTP `409` `23505 IDEMPOTENCY_CONFLICT`, mapped by both repositories to `ValidationException(code: 'idempotency_conflict')`; `conflictCount == 2`; original mutation (`logicalMutationCount == 2`) remained intact and still replayed cleanly for the original payload. |
| **Test D — Retry & error boundary behavior** | Definitive `400 P0001 INVALID_AMOUNT`, concurrent double-tap `togglePause`, and dropped `cancel_my_liquidity_intent` | **PASS** | Validation error sent 1 HTTP call (no background auto-retry) and cleared rejected key so next submit got a fresh UUIDv4; concurrent double-tap while `isSubmitting == true` sent 1 HTTP call; dropped cancel TCP hit server once (`1` HTTP call) and explicit retry replayed cleanly with the preserved key. |
| **Test E — Key lifecycle & TTL boundary** | Sequential updates, dropped failure followed by edited parameters, and `IdempotencyKeyManager` 23h vs 24h TTL | **PASS** | 4 `update_my_liquidity_intent` calls produced 4 distinct UUIDv4 keys (`conflictCount == 0`); `IdempotencyKeyManager.defaultKeyTtl` remains `Duration(hours: 23)` (< 24h server window); `22h59m` retry retains key while `23h01m` rotates to a new UUIDv4 without production edits. |

---

## 3. Command & Regression Summary

All commands executed locally with proxy variables cleared (`NO_PROXY=127.0.0.1,localhost`):

| Check | Command | Exit Code | Result |
|---|---|---|---|
| **Batch 3A.1 HTTP suite** | `flutter test test/security/stage4_45_3a1_local_http_idempotency_test.dart` | `0` | **5/5 passed** |
| **Prior idempotency suites** | `flutter test test/security/stage4_42_idempotency_compatibility_test.dart test/security/stage4_40_intent_idempotency_test.dart` | `0` | **7/7 passed** |
| **Matching suites** | `flutter test test/features/matching/matching_repository_auth_error_test.dart test/features/matching/exchange_dispute_test.dart test/features/matching/matching_provider_and_flow_test.dart test/features/matching/exchange_session_lifecycle_test.dart` | `0` | **28/28 passed** |
| **Intent provider suite** | `flutter test test/features/intents/intents_provider_and_flow_test.dart` | `0` | **1/1 passed** |
| **Static analyzer** | `flutter analyze` | `0` | **0 issues found** |
| **Full Flutter test suite** | `flutter test` | `0` | **125/125 passed** (up from 120 baseline; 0 skipped) |
| **Whitespace/diff integrity** | `git diff --check` | `0` | Clean |

---

## 4. Verification Boundary: Local Simulation vs. Live Cloud

| Layer | Status | Scope & Notes |
|---|---|---|
| **Flutter client (`IdempotencyKeyManager`, `IntentsNotifier`, `SupabaseIntentRepository`, `SupabaseMatchingRepository`, `SupabaseClient` HTTP/JSON stack)** | **PASS (Verified locally)** | Real client code paths exercised end-to-end against loopback PostgREST HTTP transport and simulated error/drop responses. |
| **PostgreSQL RPCs, `public.idempotency_keys` SHA-256 hashing, advisory locks, and 24h pruning on live Cloud (`odfnltinkpjwsafvjbon`)** | **NOT VERIFIED in Batch 3A.1** | Deliberately excluded by strict zero-Cloud-write rule; SQL semantics were previously verified locally (`verify_stage4_42_idempotency_retention.sql`) and schema/functions verified deployed in Stage 4.44. Simulated responses in this suite prove client behavior and client/server wire contracts, not live Cloud DB execution. |

---

## 5. Files Created / Modified & Preservation Checks

- **Created:**
  - [stage4_45_3a1_local_http_idempotency_test.dart](file:///C:/Projects/LocalExchange/test/security/stage4_45_3a1_local_http_idempotency_test.dart) (test-only HTTP interceptor + 5 scenarios A–E)
  - [stage4_45_3a1_local_http_idempotency_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_45_3a1_local_http_idempotency_report.md) (this report)
- **Production code (`lib/`), `pubspec.yaml`, migrations, `supabase/config.toml`, Cloud DB, Git history:** **Untouched**.
- **Preservation checks (verified after final test edit):**
  - `git rev-parse HEAD`: `4874f3c4e004257d938a66eba182c94e96ad567a`
  - `supabase/config.toml` SHA-256: `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A`
  - Local migration `.sql` count: `24`
  - Production code defects requiring fixes: **None discovered** (`IDEMPOTENCY_CONFLICT` already mapped to `ValidationException(code: 'idempotency_conflict')` in both repositories; dropped TCP responses properly retain retry keys cleanly).
