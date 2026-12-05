# ADR-010: Strict Non-Custodial Product Boundary

**Status:** Proposed (Confirmed Baseline — Pending Pre-Launch Legal Review)  
**Date:** 2026-11-26

## Context
Operating a payment system, escrow, wallet, or Payment Aggregator in India triggers RBI authorization requirements under the Payment and Settlement Systems Act, 2007 and heavy AML/KYC mandates.

## Decision
Architect LocalExchange strictly as a **non-custodial liquidity discovery, communication, and meeting-coordination platform**. Prohibit wallets, escrow, fund pooling, payment gateway integration, `upi://` initiation, balance verification claims, and automated settlement proofs across all tables, APIs, and UI copy.

## Alternatives
- **Escrow / Payment Aggregator integration:** Requires RBI PA authorization, scheduled bank escrow accounts, and full KYC/PMLA compliance—prohibitive for MVP.

## Consequences
- Dual independent confirmation records only user-declared coordination completion, never verified financial settlement.
- Disputed allocations require human moderation review rather than automated financial reversal.

## Risks
- Regulators could still scrutinize offline cash/UPI coordination under PSS Act / PMLA / Income-tax 269ST (`LEGAL REVIEW REQUIRED` gates `REG-01`–`REG-03`).
