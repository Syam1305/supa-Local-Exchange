# Security Architecture — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)

---

## 1. Security Design Principles

1. **Zero Client Trust:** Flutter performs UX validation only. All authorization, monetary invariants, state transitions, and call eligibility checks execute inside PostgreSQL (`RLS` + `SECURITY DEFINER` RPCs) or authenticated Edge Functions.
2. **Defense in Depth:** Enabling RLS is mandatory on all 25 tables, **and** direct table DML is denied where multi-table invariants apply, forcing callers through validated RPCs.
3. **Least Privilege & Secret Isolation:**
   - Flutter embeds only `SUPABASE_URL` and `SUPABASE_ANON_KEY`.
   - `SUPABASE_SERVICE_ROLE_KEY`, `LIVEKIT_API_SECRET`, `MSG91_API_KEY`, and `FCM_SERVICE_ACCOUNT_JSON` exist solely in Supabase Edge Function Secrets.
4. **PII & Telecom Minimization:** Phone numbers remain isolated inside `auth.users`. Public surfaces use `LEX-XXXXXX` (`platform_users.public_id`). Exact coordinates are never disclosed to unmatched users.

---

## 2. Authentication & Session Security

- **Method:** Supabase Phone OTP only in MVP.
- **Abuse Controls:** Rate limits on OTP requests (per phone and IP), CAPTCHA protection on sign-in/OTP endpoints, short-lived access JWTs with refresh token rotation.
- **Role Integrity:** `platform_users.role` (`user`, `moderator`, `admin`) is immutable from client requests (`REVOKE UPDATE (role)` / RPC-blocked). Never store roles in user-editable `auth.users.raw_user_meta_data`.

---

## 3. Hardened `SECURITY DEFINER` Function Standards

Every `SECURITY DEFINER` PostgreSQL function MUST enforce all seven controls below:

1. **Fixed `search_path`:** Declare `SET search_path = pg_catalog, public, extensions;` (never include `pg_temp`, and schema-qualify object references inside function bodies) to prevent object-shadowing attacks.
2. **Least-Privilege Ownership & Grants:** Owned by a dedicated migration/service role; `REVOKE ALL ON FUNCTION ... FROM PUBLIC, anon; GRANT EXECUTE ON FUNCTION ... TO authenticated;` (and internal cron/batch functions granted only to `service_role`).
3. **Caller Identity Verification:** Resolve `v_auth_uid := auth.uid()` (fail closed if `NULL`), map to `platform_users.id`, and verify `account_status = 'active'`.
4. **Explicit Authorization Checks:** Verify intent ownership, match target ownership, or active allocation participation before reading or mutating any row.
5. **Input Validation & Bounds:** Validate non-null parameters, integer paise `>= 10000` and within platform caps, valid enums, and text length bounds.
6. **Atomic Concurrency & Idempotency:** Lock dual-intent rows via `ORDER BY id ASC FOR UPDATE` and enforce `idempotency_key` deduplication.
7. **Audit Logging:** Write immutable entries to `audit_logs`, `intent_status_history`, or `match_events` inside the same transaction.

---

## 4. Communication & Voice Call Security

- **Chat:** Text-only (`1..2000` chars), sanitized/rendered as plain text (no HTML/Markdown link execution), RLS-scoped to `conversation_participants`, blocked immediately upon `user_blocks` insert.
- **LiveKit Voice Calls:**
  - Server Edge Function (`create-call-token`) checks active non-blocked allocation membership and enforces a per-allocation call rate limit (`<= 5` tokens/hour).
  - Token TTL is **300 seconds (5 minutes)**, scoped to a single `livekit_room_name`, `video: false`, `identity = platform_users.public_id`.
  - No PSTN caller ID or mobile number is ever exchanged.
