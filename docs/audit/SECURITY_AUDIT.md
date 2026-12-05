# Security & RLS Audit Report — LocalExchange

**Audit Date:** 2026-11-26  
**Scope:** [SECURITY_ARCHITECTURE.md](../security/SECURITY_ARCHITECTURE.md), [RLS_POLICIES.md](../security/RLS_POLICIES.md), [LOCATION_PRIVACY.md](../security/LOCATION_PRIVACY.md), [THREAT_MODEL.md](../security/THREAT_MODEL.md), [API_SPECIFICATION.md](../architecture/API_SPECIFICATION.md)

---

## 1. Security Findings & Corrections Verified

| Area | Stage 0 Finding | Risk | Correction Applied |
|---|---|---|---|
| **`SECURITY DEFINER` `search_path`** | `RLS_POLICIES.md` used `SET search_path = public` and `SECURITY_ARCHITECTURE.md` allowed `pg_temp` last. | **CRITICAL** | Mandated `SET search_path = pg_catalog, public, extensions;` (never `pg_temp`) across all security & rule docs. |
| **Table-level `SELECT` on `user_profiles` & `liquidity_intents`** | `RLS_POLICIES.md` allowed counterparty `SELECT` on `user_profiles` and matched `liquidity_intents`, exposing consent timestamps / raw `approx_location` via PostgREST. | **HIGH** | Restricted direct `SELECT` on `user_profiles` and `liquidity_intents` to row owner only; counterparty summaries and discovery run strictly through column-projected `SECURITY DEFINER` RPCs. |
| **Account Deletion Check** | `request-account-deletion` only blocked `in_progress` allocations & open disputes, overlooking `reserved`, `meeting_proposed`, and `meeting_confirmed` allocations. | **MEDIUM** | Expanded deletion block to all unclosed `match_allocations` (`reserved`, `meeting_proposed`, `meeting_confirmed`, `in_progress`, `disputed`). |
| **Replay / Idempotency Table** | `idempotency_keys` was missing from schema/RLS despite RPCs accepting `idempotency_key`. | **CRITICAL** | Added table #24 `idempotency_keys` with RLS enabled and zero direct client access. |

---

## 2. Specific Security Questions Audited

- **Reading others' private data / phone numbers:** Phone numbers exist solely in `auth.users.phone`; zero client-readable public tables store phone numbers.
- **Editing another user's liquidity intent / unauthorized allocation / unauthorized match acceptance:** Direct `INSERT`/`UPDATE`/`DELETE` on `liquidity_intents`, `match_requests`, and `match_allocations` are denied by RLS; RPCs verify `auth.uid()` ownership (`owner_user_id` / `target_user_id`).
- **Conversation & message access without participation:** `conversations` and `messages` require `EXISTS` in `conversation_participants` AND `conversations.status = 'active'` AND no `user_blocks` entry.
- **Unauthorized call token generation:** `create-call-token` Edge Function verifies JWT, active non-blocked allocation membership, non-suspended status, and rate limits (`<= 5` calls/hr/allocation); mints 300s audio-only JWT with `identity = public_id`.
- **Location disclosure to unmatched users:** `discover_compatible_intents` returns snapped grid points + quantized distance bands (`< 1 km`, `1–2 km`, etc.); `location_proposals.exact_point` is accessible only to the 2 session participants; `temporary_location_shares.current_point` is immediately nulled on revoke/expiry.
- **Unauthorized reputation modification & report confidentiality:** `reputation_events` is server-insert-only; `user_reports` `SELECT` denies access to `reported_user_id`; `user_blocks` `SELECT` denies access to `blocked_user_id`.
- **Device-token privacy & Admin/Support access:** `device_tokens` is owner-only; `service_role` never enters Flutter; moderator/admin RPCs verify `platform_users.role IN ('moderator','admin')` server-side and log to immutable `audit_logs`.
