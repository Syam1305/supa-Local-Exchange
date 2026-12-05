# Documentation Validation & Partial Allocation Scenario Verification — LocalExchange

**Audit Date:** 2026-11-26  
**Note:** Stage 0.1 prohibits creating SQL migrations or application code. Automated checks below validated documentation integrity, schema consistency, and Mermaid syntax; database concurrency scenarios were verified by dry-run walkthrough against the corrected SQL constraints and RPC transaction rules.

---

## 1. Automated Documentation Checks Performed

| Check | Scope | Result | Notes |
|---|---|---|---|
| **File & Non-Empty Check** | All workspace `.md` files | **PASS** (41 Stage 0 files + 8 audit files = 49 total, 0 empty files) | Verified via PowerShell / Python inventory script. |
| **Broken Internal Markdown Links** | All `.md` files | **PASS** (`BROKEN_LINKS = 0`) | Every relative markdown link resolves to an existing file on disk. |
| **Table Count & Name Reconciliation** | `DATABASE_DESIGN.md`, `RLS_POLICIES.md`, `ARCHITECTURE_DIAGRAMS.md` | **PASS** (25 == 25 == 25) | Inventory table, detailed headings, RLS matrix rows, and ERD entity blocks match 1:1. |
| **Mermaid Block & Syntax Validation** | `ARCHITECTURE_DIAGRAMS.md` (11 diagrams) | **PASS** | Verified balanced Mermaid fences, valid headers (`flowchart TB`, `erDiagram`, `sequenceDiagram`, `stateDiagram-v2`), and all 25 entities represented. |
| **Cross-Document Term & Version Scan** | All `.md` files | **PASS** | Zero remaining `23-table` / `26-table`, `10.2.0`, `public_lex_id`, `create_call_token`, or `pg_temp` contradictions. |
| **Git Integrity Check** | Workspace root | **Verified (Not a Git Repo)** | `git status` confirms no `.git`; left untouched per Stage 0.1 rules. |

---

## 2. Partial Allocation Scenario Walkthrough Verification (Design Level)

*Status: Design-verified against `DATABASE_DESIGN.md` & `API_SPECIFICATION.md`. Live execution against PostgreSQL (`pgTAP` + parallel workers) is scheduled for Stage 7.*

| # | Scenario | Transaction & Lock Rule Verified | Expected Outcome Confirmed |
|---|---|---|---|
| **PA-01** | Reserve ₹2,000 (`200000`) from ₹5,000 (`500000`) | `respond_to_match_request` locks both intents `ORDER BY id ASC FOR UPDATE`; `0 + 0 + 200000 <= 500000`. | `reserved=200000`, `remaining=300000` (generated), intent=`partially_allocated`. |
| **PA-02** | Reserve another ₹3,000 (`300000`) | Locks both intents; `200000 + 0 + 300000 <= 500000`. | `reserved=500000`, `remaining=0`, intent=`fully_allocated`, 2nd independent allocation created. |
| **PA-03** | Attempt another ₹1 (`100`) | `create_match_request` rejects `< 10000` paise; `respond_to_match_request` also rejects `remaining < proposed`. | Rejected (`400`/`409 INSUFFICIENT_REMAINING_LIQUIDITY`); invariant intact. |
| **PA-04** | Cancel ₹2,000 reservation | `cancel_allocation` locks allocation + intents (`id ASC`), decrements `reserved` by `200000`. | `reserved=300000`, `remaining=200000`, intent=`partially_allocated`. |
| **PA-05** | Expire an allocation | `expire-stale-allocations` expires `reserved`/`meeting_proposed` past `reservation_expires_at` & abandoned `meeting_confirmed` past `scheduled_meet_at + 4h`. | Reservation released back to `remaining_amount_paise`. |
| **PA-06** | Complete ₹2,000 exchange | `confirm_exchange_completion` requires both `cash_provider_confirmed_at` and `upi_provider_confirmed_at` non-NULL. | Only on 2nd confirmation: `reserved -= 200000`, `completed += 200000`, `reputation_events` written. |
| **PA-07** | Two simultaneous requests exceed remaining | PostgreSQL `SELECT ... FOR UPDATE` serializes concurrent TX-1 and TX-2 on same `liquidity_intents` row. | TX-1 succeeds; TX-2 re-reads updated `reserved`, fails `CHECK` / guard with `409`. |
| **PA-08** | Retry same request (`idempotency_key`) | `idempotency_keys` (`PK (user_id, operation_name, idempotency_key)`) returns stored `response_payload` on replay. | Zero duplicate intents, requests, allocations, cancellations, or completions. |
| **PA-09** | Disputed allocation | `open_dispute` sets allocation `status='disputed'`; excluded from `expire-stale-allocations` and `cancel_allocation`. | Capacity stays frozen in `reserved_amount_paise` until moderator resolves via `admin-moderation-action`. |
