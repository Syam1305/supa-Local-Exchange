# LocalExchange — Self-Service Account Deletion & Anonymization Design (`CLS-02 Part 1`)

**Date:** 2026-12-24  
**Requirements Traced:** `S4-REQ-03` (`DEVELOPMENT_ROADMAP.md` Stage 4, `MVP_SCOPE.md` #20, `PRD.md` FR-10, `ACCEPTANCE_CRITERIA.md` §5)  
**Legal Caveat:** Engineering privacy-by-design specification only. All statutory retention/deletion timelines and DPDP exemptions require formal review by qualified Indian privacy counsel prior to public release.

---

## 1. Account Deletion Lifecycle & State Machine

```text
  [active / suspended]
         │  request_account_deletion('DELETE', reason, idempotency_key)
         │  + fresh auth verification (<= 15 min)
         ▼
  ┌──────────────────────────────────────────────────────────┐
  │ Evaluate blockers:                                       │
  │  1) Unresolved allocations (reserved/meeting/in_progress)│
  │  2) Open disputes (open/under_review/appealed)           │
  │  3) Open safety reports (submitted/under_review/appealed)│
  │  4) Open appeals (submitted/under_review)                │
  └──────┬────────────────────────────────────────┬──────────┘
         │ blockers > 0                           │ blockers = 0
         ▼                                        ▼
  platform_users: 'pending_deletion'       platform_users: 'deleted'
  request.status: 'pending_retention'      request.status: 'anonymized_pending_auth'
   │   (active intents/requests/tokens/     │   (PII wiped, public_id rotated,
   │    shares cancelled/scrubbed;          │    ledger anchor preserved)
   │    marketplace access frozen)          │
   ├─► user cancels ──► 'cancelled'         │ Edge Function calls GoTrue
   │   (restores previous_account_status)   │ admin.deleteUser(auth_uid)
   │                                        ▼
   └─► blockers close ──► process_pending  request.status: 'completed'
       ──► 'anonymized_pending_auth'       platform_users.auth_user_id = NULL
```

### Confirmation & Cancellation Window Decision
1. **No Unapproved Arbitrary Delay:** No statutory retention/cool-off window (such as 7 or 30 days) is invented without counsel approval.
2. **Pre-Execution Safeguard (DEF-01):** Irreversible anonymization requires (a) explicit typed confirmation (`DELETE`) inside Settings and (b) **challenge-bound fresh OTP reauthentication** (`<= 900 seconds`). Ordinary initial logins (even seconds old), refreshed sessions (`refresh_token`), or malformed/missing claims NEVER qualify: the user must trigger `start_account_deletion_reauth()` and complete a fresh Phone OTP verification minting a distinct new GoTrue session (`session_id <> initial_session_id`) with matching server-recorded `auth.sessions` and `auth.mfa_amr_claims` (`otp`) timestamps `>= challenge.issued_at`.
3. **Cancellation Policy & Consistency (DEF-04 — Hybrid Safe Restoration):**
   - Users whose requests enter `pending_retention` (held due to an active exchange, dispute, safety report, or appeal) may cancel via `cancel_my_account_deletion_request()`, which restores `previous_account_status` (preserving `'suspended'` if previously suspended) **and preserves `public.user_profiles` intact** (`display_name`, `preferred_city`, `bio`, `profile_completed` are NOT wiped until irreversible anonymization begins). Cancelling never leaves an unexpectedly broken or un-onboarded `'Account Closing'` profile.
   - However, safety-critical and counterparty-facing surfaces stopped immediately at deletion request (`temporary_location_shares`, `device_tokens`, `notification_events`, cancelled open unallocated `liquidity_intents`, and withdrawn/declined pending `match_requests`) **are NOT automatically restored** upon cancellation; users are explicitly warned both before submission and in the cancellation confirmation dialog.
   - Once irreversible anonymization begins (`anonymized_pending_auth` / `completed`), deletion cannot be cancelled.

---

## 2. Complete Data-Category Retention, Deletion & Anonymization Matrix

| Table / Store | Contains Counterparty Data? | Action on Deletion Request (`pending_retention`) | Action on Final Deletion (`deleted` / `completed`) | Access After Completion | Delay Trigger (`pending_retention`) |
|---|---|---|---|---|---|
| `auth.users`, `auth.sessions`, `auth.identities`, `auth.mfa_factors` | No | Preserved until retention blockers resolve (`last_sign_in_at` checked) | Sessions revoked; `admin.deleteUser(uid, false)` hard-deletes Auth row (`ON DELETE SET NULL`) | None (unauthenticated) | Delayed if any blocker active |
| `public.platform_users` | Referenced by ledger ID | `account_status = 'pending_deletion'`; frozen from discovery/matching/chat | `account_status = 'deleted'`, `deleted_at = now()`, `role = 'user'`, `suspension_* = NULL`, `public_id` rotated to new random `LEX-XXXXXX`, `auth_user_id = NULL` | Internal ledger joins only (no client login) | Final anonymization delayed until blockers close |
| `public.user_profiles` | No (public peer label) | **Preserved intact** while in retention (discovery/matching frozen by `account_status = 'pending_deletion'`; supports clean cancellation) | `display_name = 'Deleted User'`, `preferred_city = ''`, `preferred_language = 'en'`, `bio = NULL`, `profile_completed = false`, `basic_verification_status = 'unverified'`, `terms/privacy_accepted_at = NULL` | Counterparties/moderators see `'Deleted User'` only | Cleared at anonymization |
| `public.device_tokens` | No | **Deleted immediately** | **Deleted** | None | None |
| `public.temporary_location_shares` | Pair participant GPS | **Revoked immediately** (`status = 'revoked'`, `current_point = NULL`, `accuracy_meters = NULL`) | Kept revoked & coordinates NULL (or cascaded if session absent) | None (policy denies expired/revoked) | None |
| `public.notification_events` | Summary event ref | **Deleted immediately** (`recipient_user_id = caller`) | **Deleted** | None | None |
| `public.verification_records` | No | Preserved if pending review | **Deleted** (`user_id = caller`) | None | Cleared at anonymization |
| `public.idempotency_keys` | Request cache | Preserved transiently | **Deleted** (`user_id = caller`) | None | Cleared at anonymization |
| `public.user_blocks` | Blocker/blocked pair | Preserved while in retention | **Deleted** (`blocker_user_id = caller OR blocked_user_id = caller`) to remove free-text `reason` | None | Cleared at anonymization |
| `public.liquidity_intents` & `intent_status_history` | No (if unmatched) | Open unallocated intents (`active`/`paused`) **cancelled** | Unmatched intents **deleted**; matched historical intents have `notes = NULL`, `area_label = 'Withdrawn Area'` | Counterparty allocation reference only (no notes/user link) | Active allocated intents untouched until allocation closes |
| `public.match_requests` | Requester & target | Pending requests **cancelled** | Historical accepted requests kept only as immutable allocation parent with anonymized counterparty | Participants of allocation / assigned mod | None |
| `public.match_allocations`, `exchange_sessions`, `location_proposals` | **Yes (Counterparty)** | Frozen from new edits if account `pending_deletion`; unresolved allocations (`reserved`, `meeting_proposed`, `meeting_confirmed`, `in_progress`, `disputed`) hold completion | **Retained (anonymized party)** for non-custodial exchange ledger & paise accountability | Counterparty & assigned AAL2 dispute moderator only | Unresolved (`reserved`, `meeting_proposed`, `meeting_confirmed`, `in_progress`, `disputed`) delays deletion |
| `public.conversations` & `public.messages` | **Yes (Counterparty)** | Send blocked (`account_status <> 'active'`); direct table access remains revoked | **Retained (RPC-only)** under existing participant/dispute-evidence rules; direct `messages` table stays 100% locked | Counterparty (existing read) & assigned AAL2 moderator during dispute accountability | Open dispute/investigation delays completion |
| `public.disputes` & `dispute_assignment_history` | **Yes (Counterparty & Mod)** | Open disputes hold completion in `pending_retention` | **Retained** for dispute/fraud accountability | Allocation participants & AAL2 moderator/admin | Open (`open`, `under_review`, `appealed`) delays deletion |
| `public.user_reports` | **Yes (Reporter/Reported)** | Open investigations hold completion in `pending_retention` | **Retained** for safety/fraud accountability (`ON DELETE RESTRICT`) | Reporter (`reporter_user_id`) or AAL2 admin only; never leaked to counterparties | Open (`submitted`, `under_review`, `appealed`) delays deletion |
| `public.appeals` | Yes (Reviewer) | Open appeals hold completion | **Retained** under appellant/admin RLS | Admin (AAL2) only once deleted | Open (`submitted`, `under_review`) delays deletion |
| `public.reputation_events` | Allocation link | Preserved cleanly | Free-text `notes = NULL` wiped; structural event counts preserved anonymously | Own account deleted; admin/assigned dispute only | Cleared at anonymization |
| `public.audit_logs` | Security audit | Immutable log `'account.deletion_deferred'` / `'account.deletion_cancelled'` (internal `platform_user_id` + `request_id`; zero direct PII) | Immutable log `'account.anonymized'` (`target_id = platform_user_id`), `'account.auth_cleanup_retry_pending'`, `'account.deletion_completed'` (`target_id = request_id`) | Admin (AAL2) / internal ops (joinable internally via `platform_users.id` / `request_id` for accountability; zero phone/email/name/auth UID/old `public_id`) | Never deleted (immutable) |
| `public.account_deletion_requests` | No | Tracks status, `previous_account_status`, and sanitized blocker counts | `status = 'completed'`, `auth_user_id_snapshot = NULL` | Owner (via RPC) before Auth deletion; `service_role` only after | Operational tracking |

---

## 3. Identifier Classification & Privacy Model (DEF-06)

To avoid overclaiming "complete unlinkability" across internal operational ledgers, LocalExchange classifies deletion-related data into four explicit identifier tiers:

1. **Direct Personal Information (Erased / Anonymized):** Phone numbers (`auth.users.phone`), email addresses, `user_profiles.display_name` (set to `'Deleted User'`), `preferred_city`, `bio`, verification records, push `device_tokens`, free-text deletion `reason`, live `temporary_location_shares` GPS coordinates, and intent/reputation free-text notes are erased or overwritten. Never written to `audit_logs`.
2. **Authentication Identifiers (Hard-Deleted & Unlinked):** `auth.users.id`, `auth.sessions.id`, `auth.identities`, `auth.mfa_factors`, `platform_users.auth_user_id` (set `NULL`), and `account_deletion_requests.auth_user_id_snapshot` (set `NULL` on completion) are removed. Never written to `audit_logs`.
3. **Internal Pseudonymous Platform & Request Identifiers (Retained & Joinable Internally):** `platform_users.id` and `account_deletion_requests.id` are internal UUIDs retained in `account_deletion_requests` (`platform_user_id`), `audit_logs` (`actor_user_id` prior to anonymization, `target_id = platform_user_id` on `account.anonymized`, `target_id = request_id` and `metadata_jsonb.request_id` on lifecycle events). Because `account_deletion_requests` stores `(id, platform_user_id)`, deletion audit logs remain **joinable internally** by AAL2 admins / `service_role` back to the anonymized `platform_users` row. Prior user-facing public handles (`public_id`, e.g., `LEX-XXXXXX`) are rotated to a fresh random value and excluded from `audit_logs`.
4. **Ledger & Safety Accountability References (Retained Pseudonymously):** Historical `match_allocations`, `disputes`, `user_reports`, `appeals`, `conversations`, `messages`, and numeric `reputation_events` remain linked to the anonymized `platform_users.id` (`'Deleted User'`) under existing participant/AAL2-moderator/admin RLS controls.

---

## 4. Atomicity, Concurrency & Failure Recovery (DEF-02, DEF-03, DEF-04)

1. **Canonical Lock Hierarchy (`DEF-04`):** All five deletion mutation RPCs (`start_account_deletion_reauth`, `request_account_deletion`, `cancel_my_account_deletion_request`, `process_pending_account_deletion`, `complete_account_deletion_auth_cleanup`) follow one invariant lock order:
   - Non-locking lookup of `v_pu_id` (`platform_user_id`),
   - `pg_advisory_xact_lock(hashtextextended('account_deletion_user:' || v_pu_id::text, 0))`,
   - Row lock #1: `public.platform_users` (`FOR UPDATE`),
   - Row lock #2: `public.account_deletion_requests` (`FOR UPDATE`),
   - Row lock #3: `public.account_deletion_reauth_challenges` (`FOR UPDATE`).
   Enforces mutual exclusion between user cancellation and background retention processing, eliminating lock-order deadlocks and rejecting cancellation (`DELETION_ALREADY_FINALIZED`) as soon as `account_status = 'deleted'` or request status enters `anonymized_pending_auth` / `completed`.
2. **DB-First Irreversible Boundary:** DB anonymization runs in a single ACID transaction (`anonymized_pending_auth`, `account_status = 'deleted'`), *before* `supabaseAdmin.auth.admin.deleteUser(...)` executes in `request-account-deletion`.
3. **Checked Finalization RPC (`DEF-02`):** `request-account-deletion` inspects the response of `complete_account_deletion_auth_cleanup()`. If finalization fails after Auth deletion succeeds, the function refuses to return `completed` and instead emits HTTP `503` (`code: 'auth_cleanup_finalization_pending'`, `retry_pending: true`, `auth_deleted: true`).
4. **JWT-Independent Recovery Worker (`DEF-03`):** `reconcile-account-deletions` (authenticated exclusively with `SUPABASE_SERVICE_ROLE_KEY`, zero user JWT dependency) acquires a short-TTL distributed lease (`acquire_account_deletion_worker_lease`), processes eligible `pending_retention` requests via `list_pending_retention_account_deletions()` + `process_pending_account_deletion()`, and reconciles `anonymized_pending_auth` requests via `admin.getUserById()` -> `admin.deleteUser()` -> `complete_account_deletion_auth_cleanup()`.

---

## 5. Automatic Recovery Scheduler Architecture, Deployment & Monitoring (`DEF-03`)

### 5.1 Two Supported Automatic Triggers (Zero Committed Secrets)
1. **Recommended Scheduled External Trigger (GitHub Actions — [reconcile_account_deletions.yml](file:///C:/Projects/LocalExchange/.github/workflows/reconcile_account_deletions.yml)):**
   - Schedule: `*/5 * * * *` (plus `workflow_dispatch`), with workflow-level `concurrency` (`cancel-in-progress: false`).
   - Authentication: reads `${{ secrets.SUPABASE_URL }}` and `${{ secrets.SUPABASE_SERVICE_ROLE_KEY }}` solely from encrypted CI secrets; fails if secrets are unset, HTTP status != `200`, or response `ok != true`.
2. **Database-Native `pg_cron` + `pg_net` + Supabase Vault Bridge (`invoke_account_deletion_reconcile_edge_worker()`):**
   - Defined in Migration `#39`; reads `local_exchange_supabase_url` and `local_exchange_service_role_key` from `vault.decrypted_secrets` at runtime (`pg_net` `net.http_post`) only when both extensions and Vault secrets are configured by an operator.
   - Never hardcodes credentials in SQL migrations and returns a sanitized `{ dispatched: false, reason }` payload if prerequisites are absent.

### 5.2 Overlap & Concurrency Safety
- Distributed lease row in `public.account_deletion_worker_leases` (`holder_run_id`, `expires_at`, default TTL `120s`, clamped `15s..900s`) prevents concurrent scheduler ticks from double-scanning; overlapping invocations exit cleanly with `200 { skipped: true, reason: "worker_lease_active" }`.
- Lease release in `finally` is strictly scoped (`WHERE job_name = ... AND holder_run_id = p_run_id`), and worker crash auto-recovers at TTL expiry.
- Per-user canonical advisory/row locks prevent race corruption even between a slow worker and an active user's cancellation or retry.

### 5.3 Deployment Checklist & Operational Monitoring
1. Apply Migration `#39` (`20261225120000_phase4_2_def03_def04_remediation.sql`) after review.
2. Deploy Edge Function: `supabase functions deploy reconcile-account-deletions --no-verify-jwt` *(function performs constant-time `SUPABASE_SERVICE_ROLE_KEY` verification internally; clients without the key receive `401`)*.
3. Configure secrets in GitHub Environment/Repo Secrets (`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`) **and/or** insert Vault secrets (`local_exchange_supabase_url`, `local_exchange_service_role_key`) and schedule `cron.schedule('lex_reconcile_account_deletions', '*/5 * * * *', $$SELECT public.invoke_account_deletion_reconcile_edge_worker();$$)`.
4. Verify via one manual trigger (`workflow_dispatch` or authorized `POST`), inspect non-PII worker output, and monitor:
   - Workflow exit status / HTTP `207` partial-failure alerts (`failed > 0` or `retention_failed > 0`).
   - SQL operational query (`service_role`/DBA only): check aged `anonymized_pending_auth` rows (`auth_cleanup_attempts >= 3` or age `> 15 minutes`) and `last_auth_cleanup_error`.
   - Confirm zero PII/tokens/credentials appear in CI logs or `audit_logs`.
