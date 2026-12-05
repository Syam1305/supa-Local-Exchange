# ADR-007: Integer Paise (`BIGINT`) Monetary Representation

**Status:** Proposed (Confirmed Stack Baseline — Pending Stage 0.1 Audit)  
**Date:** 2026-11-26

## Context
Partial allocations (`₹2,000 + ₹3,000 = ₹5,000`) require exact arithmetic across PostgreSQL, Edge Functions, and Flutter with zero floating-point rounding drift.

## Decision
Store and compute all monetary values strictly as **integer paise** using PostgreSQL `BIGINT` (`1 INR = 100 paise`, `₹5,000 = 500000`) and integer arithmetic in Dart and TypeScript. Floating-point types are strictly banned for money.

## Alternatives
- **`NUMERIC(12,2)` / Decimal strings:** Safe in SQL, but error-prone when serialized to JSON numbers and parsed as `double` in Dart/JS.
- **Floating-point (`DOUBLE PRECISION` / `double`):** Unacceptable rounding errors (`0.1 + 0.2 != 0.3`).

## Consequences
- Exact integer comparisons and `CHECK` constraints; unambiguous JSON integer payloads.

## Risks
- Display formatting bugs if UI forgets `/ 100` conversion; mitigated by a single tested `MoneyFormatter` utility in `lib/core/constants/`.
