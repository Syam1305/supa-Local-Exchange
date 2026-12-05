# ADR-002: Supabase Serverless Backend Platform

**Status:** Proposed (Confirmed Stack Baseline — Pending Stage 0.1 Audit)  
**Date:** 2026-11-26

## Context
LocalExchange needs Phone OTP auth, relational ACID transactions, PostGIS geospatial queries, realtime messaging, and server-side Edge Functions without maintaining a separate Node.js backend cluster.

## Decision
Use **Supabase** (Auth, PostgreSQL, PostGIS, PostgREST, Realtime, Edge Functions, Supavisor) as the sole backend platform. No separate Node.js backend is introduced.

## Alternatives
- **Custom Node.js/NestJS + AWS RDS:** Full flexibility but duplicates auth/realtime plumbing, increases DevOps overhead, and delays MVP.
- **Firebase / Firestore:** Lacks native relational ACID multi-row `SELECT ... FOR UPDATE` transactions and PostGIS spatial queries.

## Consequences
- Rapid MVP velocity with unified JWT auth across database RLS, Realtime, and Edge Functions.
- Production requires Supabase **Pro ($25/mo)** to prevent 7-day Free-tier inactivity pausing and enable daily backups (plus PITR add-on consideration).

## Risks
- Vendor lock-in to Supabase Auth/Realtime conventions; mitigated by keeping core business logic in standard PostgreSQL PL/pgSQL.
