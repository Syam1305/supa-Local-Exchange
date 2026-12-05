# Testing Strategy — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)

---

## 1. Testing Pyramid & Coverage Scope

| Layer | Tooling / Approach | Target Coverage |
|---|---|---|
| **Database & Constraint Unit Tests** | `pgTAP` / SQL test scripts | All 25 tables, CHECK constraints, `generated` `remaining_amount_paise`, trigger invariants |
| **RLS Authorization Tests** | `pgTAP` switching JWT `request.jwt.claims` (`anon`, user A, user B, unmatched user C, blocked user, `moderator`, `admin`) | Every cell in `RLS_POLICIES.md` |
| **Concurrency & Partial Allocation Tests** | Parallel Postgres connections (`Promise.all` / async pg workers) | Simultaneous reservation races, deadlock-free dual-intent locking, idempotency retries |
| **Edge Function Tests** | Deno test runner + mocked/staging Secrets | `create-call-token`, `send-sms-otp-hook`, `dispatch-push-notification`, `admin-moderate-action`, `request-account-deletion` |
| **Geospatial & Privacy Tests** | SQL + RPC payload inspection | `ST_DWithin` accuracy, grid snapping, absence of exact coordinates in discovery JSON, live-share expiry/revocation |
| **Realtime & Voice Authorization Tests** | Supabase Realtime client + JWT tests | Non-participant subscription rejection, blocked user send rejection, LiveKit 5-min TTL & opaque identity |
| **Flutter Unit Tests** | `flutter_test` | `PaiseFormatter`, error mappers, Riverpod notifiers, idempotency key lifecycle |
| **Flutter Widget & Accessibility Tests** | `flutter_test` + semantics checks | All 15 screens' loading/empty/error states, font scaling 200%, 48dp touch targets, semantic labels |
| **Integration & E2E Tests** | Flutter `integration_test` against local/staging Supabase | End-to-end registration → partial split → meetup → dual confirm |
| **Security & Performance Tests** | Static lint, secret scanner, k6/pgbench discovery/allocation load | Zero `service_role` in client, query p95 < 200 ms, discovery rate-limit enforcement |

---

## 2. Mandatory Partial-Allocation & Concurrency Test Matrix

Every implementation of Stage 7 MUST pass all 9 deterministic scenarios below against real PostgreSQL transactions:

| # | Scenario | Initial State | Action(s) | Expected Database Result |
|---|---|---|---|---|
| 1 | Reserve ₹2,000 from ₹5,000 | `req=500000`, `res=0`, `comp=0` | Accept `200000` paise | `res=200000`, `rem=300000`, status=`partially_allocated` |
| 2 | Reserve another ₹3,000 | `req=500000`, `res=200000`, `comp=0` | Accept `300000` paise | `res=500000`, `rem=0`, status=`fully_allocated` |
| 3 | Attempt another ₹1 (`100` paise) | `rem=0` | Request/accept `100` (or `10000`) | Rejected (`INSUFFICIENT_REMAINING_LIQUIDITY`), balances unchanged |
| 4 | Cancel ₹2,000 reservation | `res=500000`, `rem=0` | `cancel_allocation` on ₹2,000 slice | `res=300000`, `rem=200000`, intent=`partially_allocated`, ₹3,000 slice unaffected |
| 5 | Expire an allocation | `res=300000`, `rem=200000`, past `reservation_expires_at` | Run `expire_stale_allocations` | Allocation=`expired`, `res=0`, `rem=500000`, intent=`active` |
| 6 | Complete ₹2,000 exchange | `res=200000`, `comp=0` | Cash confirms, then UPI confirms | After 1st: `res=200000`, `comp=0`; after 2nd: `res=0`, `comp=200000`, `reputation_events` written |
| 7 | Two simultaneous requests exceed remaining | `rem=300000` | Concurrent TX-1 (`accept 300000`) & TX-2 (`accept 300000`) | Exactly **one** succeeds; second fails cleanly with `409`; `res + comp <= req` preserved |
| 8 | Retry same request / acceptance | `idempotency_key = K` | Send identical RPC twice | Single `match_requests` / `match_allocations` created; second call returns existing ID |
| 9 | Disputed allocation | `res=200000`, `status='in_progress'` | `open_dispute` | Allocation=`disputed`, `res=200000` frozen; no auto-completion and no auto-release |
