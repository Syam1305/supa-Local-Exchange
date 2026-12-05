# ADR-003: PostgreSQL Relational Database

**Status:** Proposed (Confirmed Stack Baseline — Pending Stage 0.1 Audit)  
**Date:** 2026-11-26

## Context
Partial allocations, dual exchange confirmations, idempotency guarantees, and strict audit trails require ACID transactions, strong check constraints, and foreign-key integrity.

## Decision
Use **Supabase PostgreSQL** as the single authoritative data store across a normalized **25-table schema** enforcing domain constraints (`CHECK`, `UNIQUE`, `FOREIGN KEY`) at the database level.

## Alternatives
- **NoSQL Document Stores (Firestore / MongoDB):** Cannot enforce cross-document `reserved + completed <= requested` invariants natively with SQL `CHECK` constraints and row-level `FOR UPDATE` locks.

## Consequences
- Zero client-side validation reliance for monetary capacity invariants.
- Strict schema migrations required from Stage 2 onward.

## Risks
- Connection exhaustion under bursty serverless/mobile traffic; mitigated by routing via **Supavisor** transaction pooling (`port 6543`).
