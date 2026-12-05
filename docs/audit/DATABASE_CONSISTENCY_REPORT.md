# Database Consistency Report — LocalExchange

**Audit Date:** 2026-11-26  
**Authoritative Schema Version:** 1.1 (**25 Tables** across 7 Domains: `3 + 2 + 3 + 3 + 5 + 5 + 4 = 25`)

---

## 1. Table Count Reconciliation

| Source | Stage 0 Claim | Audit Finding | Post-Audit State |
|---|---|---|---|
| `DATABASE_DESIGN.md` & `RLS_POLICIES.md` | 23 tables | Missing `idempotency_keys` and `appeals` needed by API & Trust workflows | Updated to **25 tables** |
| `ADR-003` & `ADR-009` | 26 tables | Drifted from `DATABASE_DESIGN.md` (included legacy names) | Updated to **25 tables** |
| `ARCHITECTURE_DIAGRAMS.md` ERD | 23 tables | Missing `idempotency_keys` & `appeals` blocks/relations | Updated to **25 tables** |

---

## 2. Authoritative 25-Table Inventory & Verification Summary

| # | Domain | Table | PK | Key Foreign Keys | Retention Summary |
|---|---|---|---|---|---|
| 1 | Identity | `platform_users` | `id (UUID)` | `auth_user_id -> auth.users(id) RESTRICT` | Anonymized on DPDP deletion; audit stub retained if disputed |
| 2 | Identity | `user_profiles` | `user_id (UUID)` | `user_id -> platform_users(id) CASCADE` | Anonymized (`'Deleted User'`, `bio = NULL`) on deletion |
| 3 | Identity | `verification_records` | `id (UUID)` | `user_id -> platform_users(id) CASCADE` | Purged/anonymized on deletion |
| 4 | Liquidity | `liquidity_intents` | `id (UUID)` | `owner_user_id -> platform_users(id) RESTRICT` | 180d post-terminal; `approx_location` nulled/purged |
| 5 | Liquidity | `intent_status_history` | `id (UUID)` | `intent_id -> liquidity_intents(id) CASCADE` | Tied to `liquidity_intents` |
| 6 | Matching | `match_requests` | `id (UUID)` | `requester_intent_id`, `target_intent_id -> liquidity_intents(id)` | Retained with intent history |
| 7 | Matching | `match_allocations` | `id (UUID)` | `match_request_id`, `cash_provider_intent_id`, `upi_provider_intent_id` | Retained for dispute/audit window |
| 8 | Matching | `match_events` | `id (UUID)` | `match_request_id`, `allocation_id` | Tied to `match_allocations` |
| 9 | Coordination | `exchange_sessions` | `id (UUID)` | `allocation_id -> match_allocations(id) CASCADE`, `agreed_location_proposal_id` | Tied to `match_allocations` |
| 10 | Coordination | `location_proposals` | `id (UUID)` | `exchange_session_id -> exchange_sessions(id) CASCADE` | `exact_point` nulled 30d after session closes |
| 11 | Coordination | `temporary_location_shares` | `id (UUID)` | `exchange_session_id -> exchange_sessions(id) CASCADE` | `current_point` nulled immediately on revoke/expiry; purged <=24h |
| 12 | Communication | `conversations` | `id (UUID)` | `allocation_id -> match_allocations(id) CASCADE` | Read-only on close; linked to message retention |
| 13 | Communication | `conversation_participants` | `(conversation_id, user_id)` | `conversation_id`, `user_id` | Tied to `conversations` |
| 14 | Communication | `messages` | `id (UUID)` | `conversation_id`, `sender_user_id` | Purged 90d after terminal non-disputed allocation |
| 15 | Communication | `call_sessions` | `id (UUID)` | `allocation_id`, `conversation_id` | Metadata retained 90d; zero audio recordings stored |
| 16 | Communication | `call_participants` | `id (UUID)` | `call_session_id`, `user_id` | Tied to `call_sessions` |
| 17 | Trust & Safety | `reputation_events` | `id (UUID)` | `user_id`, `allocation_id` | Immutable ledger (reversals appended) |
| 18 | Trust & Safety | `user_blocks` | `id (UUID)` | `blocker_user_id`, `blocked_user_id` | Active until unblocked or deleted |
| 19 | Trust & Safety | `user_reports` | `id (UUID)` | `reporter_user_id`, `reported_user_id`, `allocation_id` | Retained for safety/moderation integrity |
| 20 | Trust & Safety | `disputes` | `id (UUID)` | `allocation_id UNIQUE`, `opened_by_user_id` | Retained for dispute/legal resolution |
| 21 | Trust & Safety | `appeals` | `id (UUID)` | `user_id`, `reviewed_by_admin_id` | Retained for moderation/audit integrity |
| 22 | Ops & Audit | `device_tokens` | `id (UUID)` | `user_id -> platform_users(id) CASCADE` | Deactivated on logout; deleted on account deletion |
| 23 | Ops & Audit | `notification_events` | `id (UUID)` | `recipient_user_id -> platform_users(id) CASCADE` | Purged after 30–90d |
| 24 | Ops & Audit | `idempotency_keys` | `(user_id, operation_name, idempotency_key)` | `user_id -> platform_users(id) CASCADE` | Purged 24–72h after `expires_at` |
| 25 | Ops & Audit | `audit_logs` | `id (UUID)` | `actor_user_id` | Append-only; retained 1–3+ yrs (`LEGAL REVIEW REQUIRED`) |

---

## 3. Additional Schema Fixes Verified

- **Dead state removed:** `accepted_by_target` removed from `match_requests.status`.
- **Missing state added:** `cancelled_by_system` added to `match_allocations.status` for pre-confirmation user suspension containment.
- **Meeting timestamp & approval uniqueness:** `proposed_meet_at TIMESTAMPTZ NOT NULL` and `UNIQUE(exchange_session_id) WHERE status = 'approved'` added to `location_proposals`.
- **Identity separation:** Phone number stays strictly in `auth.users.phone`; three-tier ID (`auth.users.id`, `platform_users.id`, `platform_users.public_id`) preserved everywhere.
