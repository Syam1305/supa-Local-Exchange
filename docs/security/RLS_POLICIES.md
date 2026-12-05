# Row Level Security (RLS) Policy Matrix — LocalExchange

**Document Version:** 1.1 (Stage 0.1 Audited Baseline)  
**Scope:** All **25 Authoritative Tables** (`3 + 2 + 3 + 3 + 5 + 5 + 4 = 25`)

RLS is **ENABLED** (`ALTER TABLE ... ENABLE ROW LEVEL SECURITY; ALTER TABLE ... FORCE ROW LEVEL SECURITY;` where appropriate) on every table below. Helper function `current_platform_user_id()` resolves `SELECT id FROM public.platform_users WHERE auth_user_id = auth.uid()` (`STABLE SECURITY DEFINER SET search_path = pg_catalog, public, extensions`). Anonymous (`anon`) users have **zero** access to all 25 tables.

---

## Complete 25-Table RLS Policy Matrix

| # | Table | RLS | SELECT | INSERT | UPDATE | DELETE | Private Columns / Server-Only Notes |
|---|---|---|---|---|---|---|---|
| 1 | `platform_users` | ON | Own row (`auth_user_id = auth.uid()`) or `mod/admin` | Denied to clients (RPC `provision_user` / trigger) | Denied to clients (`role`/`account_status` admin-only) | Denied (soft delete via Edge Function) | `auth_user_id`, `suspension_reason` private; other users read public fields via RPC only |
| 2 | `user_profiles` | ON | Own row (`user_id = current_platform_user_id()`) or `mod/admin`; counterparties & discovery read **only** via column-safe `SECURITY DEFINER` RPCs | Denied to clients (`provision_user`) | Own row via `update_my_profile` RPC (cannot update `completed_exchanges_count`, `reliability_tier`, `basic_verification_status`) | Denied (`CASCADE` from `platform_users`) | Direct table `SELECT` denied to counterparties so `terms_accepted_at`, `privacy_accepted_at`, and `preferred_language` never leak over PostgREST |
| 3 | `verification_records` | ON | Own rows (`user_id = current_platform_user_id()`) or `admin` | Denied (server-only) | Denied (server-only) | Denied | `metadata_jsonb` confidential |
| 4 | `liquidity_intents` | ON | Own rows (`owner_user_id = current_platform_user_id()`); unmatched discovery **only** via `discover_compatible_intents` RPC; matched counterparties read sanitized intent summary via RPC | Via `create_liquidity_intent` RPC (`owner_user_id = current_platform_user_id()`) | Via `update_liquidity_intent` / `pause_or_resume_intent` RPC; monetary fields (`reserved_amount_paise`, `completed_amount_paise`) **server-only** | Denied (use `cancel_liquidity_intent`) | Raw `approx_location` protected from PostgREST scraping by restricting direct table `SELECT` to owner only |
| 5 | `intent_status_history` | ON | Intent owner (`EXISTS` on `liquidity_intents`) or `mod/admin` | Denied (triggers/RPCs only) | Denied (immutable) | Denied (immutable) | Append-only audit trail |
| 6 | `match_requests` | ON | `requester_user_id = me OR target_user_id = me` | Via `create_match_request` RPC (`requester_user_id = me`) | Via `respond_to_match_request` RPC | Denied | No third-party visibility |
| 7 | `match_allocations` | ON | `cash_provider_user_id = me OR upi_provider_user_id = me` or `mod/admin` | Denied (only via `respond_to_match_request` atomic RPC) | Via `cancel_allocation` / `confirm_exchange_completion` / `open_dispute` / `admin_moderate_action` RPCs only | Denied | Confirmation timestamps & status server-controlled |
| 8 | `match_events` | ON | Participant of linked `match_request` or `match_allocation` or `mod/admin` | Denied (RPCs/triggers only) | Denied (immutable) | Denied | Immutable lifecycle log |
| 9 | `exchange_sessions` | ON | Participant of linked `match_allocation` or `mod/admin` | Denied (created atomically with allocation) | Via coordination/completion RPCs only | Denied | Coordination state server-controlled |
| 10 | `location_proposals` | ON | Participant of linked `exchange_session` or `mod/admin` | Via `propose_meeting_point` RPC (participant only) | Via `respond_to_meeting_proposal` RPC (`proposed_by_user_id <> me`) | Denied | Exact meeting venue coordinates hidden from non-participants |
| 11 | `temporary_location_shares` | ON | `sharer_user_id = me OR (recipient_user_id = me AND status = 'active' AND expires_at > now() AND revoked_at IS NULL)` | Via `start_temporary_location_share` RPC (sharer only, active session) | Via `update_temporary_location_share` / `revoke_temporary_location_share` RPC (sharer only) | Denied (coords nulled on expiry/revoke) | Live GPS `current_point` invisible once expired/revoked |
| 12 | `conversations` | ON | `EXISTS` in `conversation_participants` for `me` (or `mod/admin` when linked report/dispute open) | Denied (created with allocation) | Denied (triggers/RPCs only) | Denied | Non-participants cannot enumerate conversations |
| 13 | `conversation_participants` | ON | Participants in same `conversation_id` | Denied (server-only) | Own `last_read_at` / `is_muted` only | Denied | Membership immutable to clients |
| 14 | `messages` | ON | `EXISTS` in `conversation_participants` for `me` | `sender_user_id = me` AND `EXISTS` participant AND `conversations.status = 'active'` AND no `user_blocks` | Soft-delete own message (`deleted_at`) if allowed, else denied (`body_text` immutable) | Denied | Protected from non-participants & blocked users |
| 15 | `call_sessions` | ON | Participant of linked `match_allocation` | Denied (`create-call-token` Edge Function only) | Denied (Edge Function / webhook only) | Denied | Prevents unauthorized call creation |
| 16 | `call_participants` | ON | Own row or fellow participant in same `call_session` | Denied (`create-call-token` Edge Function only) | Denied (Edge Function / webhook only) | Denied | `livekit_identity` is opaque `public_id` |
| 17 | `reputation_events` | ON | Own events (`user_id = me`) or `mod/admin`; public sees only aggregated counts on `user_profiles` via safe RPC | Denied (server triggers/RPCs only) | Denied (immutable; reversals append new row) | Denied | Prevents self-inflation or arbitrary tampering |
| 18 | `user_blocks` | ON | `blocker_user_id = me` (**never** reveal block list to blocked user via table SELECT) | `blocker_user_id = me` (`blocker <> blocked`) | Denied | `blocker_user_id = me` (unblock) | Counterparty never receives raw block reason |
| 19 | `user_reports` | ON | `reporter_user_id = me` or `mod/admin` (**reported user cannot read reporter identity/text!**) | `reporter_user_id = me` | `mod/admin` only (via audited Edge Function) | Denied | Strictly confidential |
| 20 | `disputes` | ON | Participant of linked `match_allocation` or `mod/admin` | Via `open_dispute` RPC (participant only) | `mod/admin` via `admin-moderation-action` | Denied | Resolution strictly server-gated |
| 21 | `appeals` | ON | Appellant (`user_id = me`) or `mod/admin` | Via `submit_appeal` RPC (`user_id = me`) | `mod/admin` via `admin-moderation-action` | Denied | Confidential appeal review |
| 22 | `device_tokens` | ON | `user_id = me` | Via `register_device_token` RPC (`user_id = me`) | Via `register/unregister_device_token` (`user_id = me`) | `user_id = me` | FCM tokens strictly private; never readable by other users or Edge clients |
| 23 | `notification_events` | ON | `recipient_user_id = me` | Denied (server triggers/Edge Function only) | Own `read_at` only | Denied | Notification metadata private to recipient |
| 24 | `idempotency_keys` | ON | Denied (server `SECURITY DEFINER` / `service_role` only) | Denied | Denied | Denied | Zero direct client access; prevents tampering with cached idempotent responses |
| 25 | `audit_logs` | ON | `admin` (and scoped `moderator` read-only) | Denied (`service_role` / `SECURITY DEFINER` triggers only) | Denied (append-only) | Denied (immutable) | Never exposed to standard users |

---

## Critical Policy Verification Notes

1. **Preventing Discovery Table Scraping:** Direct `SELECT` on `liquidity_intents` is restricted strictly to `owner_user_id = current_platform_user_id()` (and `mod/admin` via audited RPC). Unmatched discovery and matched counterparty intent summaries run exclusively through `SECURITY DEFINER` RPCs (`discover_compatible_intents`, `get_allocation_detail`), preventing `approx_location` scraping over PostgREST.
2. **Preventing Realtime Subscription Leaks:** Supabase Realtime Postgres Changes respects RLS. Because `messages`, `match_allocations`, and `temporary_location_shares` strictly enforce participant/recipient `SELECT` policies, unauthorized clients cannot subscribe to another user's channel events.
