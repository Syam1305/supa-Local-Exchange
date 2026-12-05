# ADR-009: PostgreSQL RLS & Hardened `SECURITY DEFINER` RPCs

**Status:** Proposed (Confirmed Stack Baseline — Pending Stage 0.1 Audit)  
**Date:** 2026-11-26

## Context
PostgREST exposes PostgreSQL tables directly to authenticated JWTs holding the public `anon` key. Relying on client-side filtering or naive RLS policies risks coordinate scraping, privilege escalation, and cross-user balance tampering.

## Decision
Enable RLS (`ENABLE ROW LEVEL SECURITY`) on **all 25 tables** with default-deny for `anon` and strict ownership/participant policies for `authenticated`. Restrict all cross-user state transitions, counter updates, and privacy-projected discovery queries (`discover_compatible_intents`) to hardened `SECURITY DEFINER` RPCs (`SET search_path = pg_catalog, public, extensions`, explicit `auth.uid()` and `account_status` checks).

## Alternatives
- **Permissive client `INSERT`/`UPDATE` RLS policies on intents and allocations:** Vulnerable to field tampering (`reserved_amount_paise`, `role`, `approx_location` scraping).
- **Routing every read through Edge Functions:** Adds cold-start latency and bypasses native Supabase Realtime Postgres Changes integration.

## Consequences
- Strong defense-in-depth; zero raw `approx_location` exposure over PostgREST.

## Risks
- Misconfigured `SECURITY DEFINER` function without fixed `search_path` or missing authorization check creates privilege escalation; mitigated by mandatory pgTAP negative RLS/RPC tests in Stage 2–10.
