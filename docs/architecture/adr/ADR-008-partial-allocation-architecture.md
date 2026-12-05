# ADR-008: Partial Allocation & Row-Level Locking Architecture

**Status:** Proposed (Confirmed Stack Baseline — Pending Stage 0.1 Audit)  
**Date:** 2026-11-26

## Context
One liquidity intent (e.g., `₹5,000`) must safely accept multiple independent counterparties (`₹2,000` + `₹3,000`) concurrently without over-reservation, double-spending on retries, or deadlocks.

## Decision
Implement partial allocations via separate `match_requests` (pre-acceptance, zero reservation) and `match_allocations` (post-acceptance reservation) tables. All capacity mutations execute inside `SECURITY DEFINER` PostgreSQL transactions using:
1. `CHECK (reserved_amount_paise + completed_amount_paise <= requested_amount_paise)`.
2. `SELECT ... FOR UPDATE` row locks acquired in ascending UUID order (`id ASC`).
3. `idempotency_keys` table keyed by `(user_id, operation_name, idempotency_key)`.

## Alternatives
- **Optimistic concurrency only (`version` column retries):** Forces application-level retry loops under contention and complicates multi-intent reservations.
- **Client-side validation:** Unsafe against concurrent requests or modified clients.

## Consequences
- Provable serializability of overlapping allocation requests; independent chat/meeting/completion/dispute lifecycles per allocation.

## Risks
- Lock contention if an extremely popular intent receives dozens of simultaneous accepts; mitigated because only the single intent owner can accept requests for their intent.
