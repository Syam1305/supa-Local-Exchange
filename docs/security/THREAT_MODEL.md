# Threat Model (STRIDE) — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)

---

## 1. Key Assets to Protect
1. **User Identity & PII:** Phone numbers (`auth.users`), real identities, device tokens.
2. **Monetary Capacity Integrity:** `liquidity_intents` (`requested`, `reserved`, `completed`, `remaining` paise).
3. **Location Privacy:** User home/current coordinates and meetup timing.
4. **Private Communications:** Chat messages and LiveKit voice rooms.
5. **Trust & Moderation Records:** Confidential `user_reports`, `disputes`, and `audit_logs`.

---

## 2. STRIDE Analysis & Mitigations

| Threat Category | Concrete Attack Scenario | Impact | Mitigation in Stage 0 Architecture |
|---|---|---|---|
| **Spoofing** | Attacker uses someone else's `LEX-XXXXXX` ID to call APIs or impersonate a user | High | `LEX-XXXXXX` is non-credential; all auth relies strictly on verified Supabase Phone OTP JWT (`auth.uid()`); `livekit_identity` minted server-side only |
| **Tampering** | Malicious Flutter client sends modified `reserved_amount_paise`, negative amounts, or double-submits allocation acceptance | Critical | Client cannot `UPDATE` monetary fields directly (RLS); `BIGINT CHECK` constraints; `ORDER BY id ASC FOR UPDATE` locking; `idempotency_key` deduplication |
| **Tampering (Race)** | Two counterparties simultaneously accept/reserve the last ₹3,000 of a ₹5,000 intent | Critical | Serialized row lock (`FOR UPDATE`) in `respond_to_match_request` forces second transaction to wait and reject with `409 INSUFFICIENT_REMAINING_LIQUIDITY` |
| **Repudiation** | User claims they never confirmed completion or claims moderator altered reputation arbitrarily | High | Dual independent confirmation timestamps (`cash_provider_confirmed_at`, `upi_provider_confirmed_at`), immutable `match_events`, `reputation_events`, and `audit_logs` |
| **Information Disclosure (Geo)** | Attacker scrapes `liquidity_intents` via PostgREST or trilaterates users carrying cash | Critical | Direct broad `SELECT` denied by RLS; rate-limited `discover_compatible_intents` RPC returns grid-snapped points and coarse distance bands |
| **Information Disclosure (PII)** | Counterparty extracts victim's phone number from profile, LiveKit token, or report | High | Phone number isolated in `auth.users`; LiveKit uses `public_id` opaque identity; `user_reports` unreadable by reported user |
| **Information Disclosure (Chat/Calls)** | Non-participant subscribes to Supabase Realtime or requests a LiveKit room token | High | RLS on `messages` requires `conversation_participants` membership; `create-call-token` Edge Function verifies active non-blocked allocation + issues 5-min single-room JWT |
| **Denial of Service (SMS/DB)** | Attacker spams Phone OTP requests (SMS billing spike) or floods `match_requests` | High | Supabase Auth rate limits + CAPTCHA; max active intents (10) and unique pending request constraint per intent pair; discovery rate limiting |
| **Elevation of Privilege** | Standard user modifies `role` to `'admin'` or exploits `SECURITY DEFINER` `search_path` | Critical | `platform_users.role` immutable to clients; `SECURITY DEFINER` functions enforce `SET search_path = pg_catalog, public, extensions` (never `pg_temp`) and explicit `auth.uid()` checks |
| **Physical / Offline Safety** | Luring a cash holder to a private residence or coercing completion confirmation | Critical | Mandatory public-venue attestation (`is_public_place_attested = true`), mutual venue approval, dual independent confirmation, and non-custodial safety warnings |
