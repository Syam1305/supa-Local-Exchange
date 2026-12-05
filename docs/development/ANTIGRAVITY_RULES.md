# Antigravity Development Rules — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)

These engineering rules govern all future implementation stages (Stages 1–11):

1. **Strict Stage Gating:** Never implement application code, install packages, or provision cloud infrastructure until the preceding stage gate (including Stage 0.1 Audit) is explicitly approved by the user.
2. **Preserve the Non-Custodial Boundary:** Never add custodial balances, escrow tables, UPI deep-link settlement flows, or balance-verification claims.
3. **Integer Paise Everywhere:** Never use `float`, `double`, `real`, or `num` for currency in PostgreSQL, Edge Functions, or Flutter. Suffix all monetary fields with `_paise`.
4. **Database Is Source of Truth for Concurrency:** Never rely on Flutter client checks for capacity limits. All allocation mutations must execute inside atomic PostgreSQL transactions using deterministic `ORDER BY id ASC FOR UPDATE` locking and `idempotency_key`.
5. **RLS & `SECURITY DEFINER` Discipline:** Every new table requires RLS enabled and concrete `pgTAP` tests before merging. Every `SECURITY DEFINER` function must set `SET search_path = pg_catalog, public, extensions;` (never `pg_temp`), revoke `PUBLIC`/`anon`, validate `auth.uid()`, and log critical mutations.
6. **Secret Hygiene:** Never place `SUPABASE_SERVICE_ROLE_KEY`, LiveKit secrets, FCM service account JSON, or SMS API keys in Flutter code, assets, or client-side env files.
7. **Location & Telecom Privacy:** Never expose `auth.users.phone`, raw GPS home locations, or LiveKit raw identities outside authorized server scopes.
8. **Documentation Synchronization:** Any schema, API, or ADR change during Stages 1–11 must update the corresponding `docs/` specification in the same change set.
