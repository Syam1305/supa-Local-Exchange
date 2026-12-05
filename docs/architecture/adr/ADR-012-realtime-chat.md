# ADR-012: Text-Only Chat via Supabase Realtime

**Status:** Proposed (Confirmed Stack Baseline — Pending Stage 0.1 Audit)  
**Date:** 2026-11-26

## Context
Matched users need immediate coordination messaging without sharing personal phone numbers or opening WhatsApp/Telegram.

## Decision
Use **Supabase Realtime** (Postgres Changes over `messages`) scoped to per-allocation `conversations` gated by RLS (`conversation_participants`), restricted strictly to **text-only** messages (`1–2000` chars in `body_text`) for MVP.

## Alternatives
- **External chat SaaS (Stream / Sendbird):** Adds per-MAU vendor cost and duplicates user/block/moderation authorization outside PostgreSQL RLS.
- **Supporting images/files in MVP:** Introduces Supabase Storage costs, EXIF coordinate leakage, and media moderation risk.

## Consequences
- Zero extra chat vendor cost within Supabase Pro (5M messages / 500 concurrent connections); unified RLS enforcement on block/suspension.

## Risks
- Scaling beyond 500 concurrent Realtime connections incurs $10 per 1,000 additional peak connections; mitigated by subscribing only while chat/allocation screens are active and relying on FCM when backgrounded.
